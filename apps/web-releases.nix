{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  central = config.networking.hostName == "r640-0";
  remote = config.networking.hostName == "t320-0";
  secure = config.arbor.services.identity.enable;
  nginx = config.services.nginx;
  grafana = config.services.grafana;
  # App links select immutable data. Executables, credentials and privileged
  # command lines are supplied only by the activated system generation.
  releases = {
    romm = {
      enabled = remote;
      units = [ "podman-romm.service" ];
      verbs = [ "restart" ];
      bundle = pkgs.runCommand "arbor-romm" { } ''
        mkdir "$out"
        cp ${./romm/image} "$out/image"
      '';
    };
    nginx = {
      enabled =
        nginx.enable
        && secure
        && (
          central || (config.arbor.services.identity.webSSO && !config.arbor.services.identity.homepageOnly)
        );
      units = [ "nginx.service" ];
      verbs = [
        "reload"
        "restart"
      ];
      bundle = pkgs.linkFarm "arbor-nginx" [
        {
          name = "nginx.conf";
          path = config.environment.etc."nginx/nginx.conf".source;
        }
      ];
    };
    grafana = {
      enabled = central && grafana.enable;
      units = [ "grafana.service" ];
      verbs = [ "restart" ];
      bundle = pkgs.linkFarm "arbor-grafana" [
        {
          name = "provisioning";
          path = grafana.settings.paths.provisioning;
        }
        {
          name = "dashboards";
          path =
            (lib.findFirst (
              p: p.name == "Arbor"
            ) (throw "missing Arbor dashboard provider") grafana.provision.dashboards.settings.providers)
            .options.path;
        }
      ];
    };
    authentik = {
      enabled = central && secure;
      units = [
        "docker-arbor-authentik-server.service"
        "docker-arbor-authentik-worker.service"
      ];
      verbs = [ "restart" ];
      bundle = pkgs.runCommand "arbor-authentik" { } ''
        mkdir "$out"
        cp ${./authentik/image} "$out/image"
      '';
    };
  };
  # A schema-affecting host upgrade starts a separate release history.
  version = "2026.11.1";
  rommRevision = "3e629ba6998ac8badf6cadd71ae8b46c9c85b17f";
  epochs = {
    authentik = version;
    romm = rommRevision;
  };
  apps = lib.filterAttrs (_: app: app.enabled) releases;
  state = name: "/var/lib/arbor-${name}" + lib.optionalString (epochs ? ${name}) "-${epochs.${name}}";
  select = name: ''
    release=${releases.${name}.bundle}
    if [[ -L ${state name}/current ]]; then
      release=$(${pkgs.coreutils}/bin/realpath -e ${state name}/current)
      [[ $release =~ ^/nix/store/[a-z0-9]{32}-arbor-${name}$ ]] || exit 1
    fi
  '';
  nginxAction = pkgs.writeShellScript "arbor-nginx" ''
    set -eu
    ${select "nginx"}
    exec ${pkgs.bash}/bin/bash ${./nginx/activate} "$release" ${nginx.package}/bin/nginx ${pkgs.procps}/bin/pgrep "$@"
  '';
  # RomM has no useful version label. Permit preloaded rebuilds of the
  # deployed source revision, without pulling tags or upgrading MariaDB.
  prepareRomm = pkgs.writeShellScript "prepare-romm" ''
    set -eu
    ${select "romm"}
    [[ -f "$release/image" && ! -L "$release/image" ]] || exit 1
    read -r image < "$release/image"
    [[ $image =~ ^docker\.io/rommapp/romm@sha256:[a-f0-9]{64}$ ]] || exit 1
    revision=$(podman image inspect --format '{{index .Labels "org.opencontainers.image.revision"}}' "$image")
    [[ $revision == '${rommRevision}' ]] || exit 1
    id=$(podman image inspect --format '{{.Id}}' "$image")
    podman tag "$id" localhost/arbor-romm:managed
    echo "$release" > /run/arbor-romm/active
    ${pkgs.coreutils}/bin/chmod 0644 /run/arbor-romm/active
  '';
  authUnit =
    role:
    let
      tag = "arbor-authentik-${role}:managed";
      prepare = pkgs.writeShellScript "prepare-authentik-${role}" ''
        set -eu
        ${select "authentik"}
        # Never source operator input or pass it as Docker options.
        [[ -f "$release/image" && ! -L "$release/image" ]] || exit 1
        read -r image < "$release/image"
        [[ $image =~ ^ghcr\.io/goauthentik/server:[0-9]+\.[0-9]+\.[0-9]+@sha256:[a-f0-9]{64}$ ]] || exit 1
        docker image inspect "$image" >/dev/null 2>&1 || docker pull "$image"
        [[ $(docker image inspect --format '{{index .Config.Labels "org.opencontainers.image.version"}}' "$image") == "${version}" ]] || exit 1
        id=$(docker image inspect --format '{{.Id}}' "$image")
        docker tag "$id" ${tag}
      '';
    in
    {
      serviceConfig.ExecStartPre = lib.mkBefore [ "${prepare}" ];
    };
in
{
  config = lib.mkIf (central || remote) (
    lib.mkMerge [
      {
        system.build.arborWebApps = lib.mapAttrs (_: app: app.bundle) apps;
        assertions = [
          {
            assertion =
              !central
              || lib.hasPrefix "ghcr.io/goauthentik/server:${version}@sha256:" (
                builtins.readFile ./authentik/image
              );
            message = "Review database compatibility and the host release version before upgrading Authentik.";
          }
        ];
        environment.etc = {
          "arbor/web-apps".text =
            lib.concatStringsSep "\n" (
              lib.optional config.services.homepage-dashboard.enable "homepage"
              ++ builtins.filter (name: apps ? ${name}) [
                "grafana"
                "authentik"
                "romm"
                "nginx"
              ]
            )
            + "\n";
        }
        // lib.mapAttrs' (
          name: app:
          lib.nameValuePair "arbor/${name}-base" {
            text = (inputs.self.rev or "dirty") + " ${app.bundle} ${epochs.${name} or ""}\n";
          }
        ) apps;
        systemd.tmpfiles.rules = [
          "d /var/lib/arbor-web 0755 root root - -"
        ]
        ++ lib.mapAttrsToList (name: _: "d ${state name} 0755 ash users - -") apps;
        security.polkit.extraConfig = lib.concatMapStrings (app: ''
          polkit.addRule(function(action, subject) {
            if (subject.user === "ash" &&
                action.id === "org.freedesktop.systemd1.manage-units" &&
                ${builtins.toJSON app.units}.indexOf(action.lookup("unit")) !== -1 &&
                ${builtins.toJSON app.verbs}.indexOf(action.lookup("verb")) !== -1) {
              return polkit.Result.YES;
            }
          });
        '') (builtins.attrValues apps);
      }
      (lib.mkIf releases.nginx.enabled {
        systemd.tmpfiles.rules = [ "d /run/arbor-nginx 0755 ${nginx.user} ${nginx.group} - -" ];
        systemd.services.nginx.serviceConfig = {
          ReadWritePaths = [ "/run/arbor-nginx" ];
          ExecStart = lib.mkForce "${nginxAction} start";
          ExecReload = lib.mkForce [ "${nginxAction} reload $MAINPID" ];
        };
      })
      (lib.mkIf releases.grafana.enabled {
        systemd.services.grafana = {
          environment.GF_PATHS_PROVISIONING = "/run/grafana/arbor-provisioning";
          preStart = lib.mkAfter ''
            ${select "grafana"}
            ${pkgs.coreutils}/bin/ln -sfn "$release/provisioning" /run/grafana/arbor-provisioning
            echo "$release" > /run/grafana/arbor-active
            ${pkgs.coreutils}/bin/chmod 0644 /run/grafana/arbor-active
          '';
        };
      })
      (lib.mkIf remote {
        systemd.services.podman-romm.serviceConfig = {
          RuntimeDirectory = [ "arbor-romm" ];
          ExecStartPre = lib.mkBefore [ "${prepareRomm}" ];
        };
      })
      (lib.mkIf releases.authentik.enabled {
        systemd.services.docker-arbor-authentik-worker = authUnit "worker";
        systemd.services.docker-arbor-authentik-server = authUnit "server";
      })
    ]
  );
}
