{
  config,
  pkgs,
  lib,
  inputs,
  ...
}:
let
  identity = config.arbor.services.identity;
  python = pkgs.python3.withPackages (ps: [ ps.pyyaml ]);
  settings = import ./settings.nix;
  revision = inputs.self.rev or "dirty";
  grants = pkgs.writeText "arbor-media-grants.json" (builtins.toJSON (import ./grants.nix));
  compose = (import ./compose.nix) { inherit settings; };
  jsonFile = name: value: pkgs.writeText name (builtins.toJSON value);
  guides = import ./recyclarr-guides.nix;
  payload = pkgs.runCommand "arbor-media-release" { } ''
    mkdir "$out"
    cp ${jsonFile "compose.json" compose} "$out/compose.json"
    cp ${jsonFile "settings.json" settings} "$out/settings.json"
    cp ${jsonFile "ports.json" (import ./ports.nix)} "$out/ports.json"
    cp -R ${./.}/{bootstrap,release,verify,init-recyclarr,kometa.yml,images.json} "$out/"
    echo ${lib.escapeShellArg revision} >"$out/revision"
    ${lib.optionalString (!settings.downloads) ''
      cp ${./recyclarr-offline.yml} "$out/recyclarr-offline.yml"
      mkdir -p "$out/recyclarr-guides/docs"/{Radarr,Sonarr}
      cd ${guides}
      cp --parents -R LICENSE metadata.json docs/json \
        docs/Radarr/Radarr-collection-of-custom-formats.md \
        docs/Sonarr/sonarr-collection-of-custom-formats.md "$out/recyclarr-guides/"
    ''}
  '';
  account = "arbor-media-identity";
  apps = [
    "jellyfin"
    "audiobookshelf"
    "kavita"
    "seerr"
    "tautulli"
    "tdarr"
    "recyclarr"
  ];
  sockets = map (name: "arbor-media-${name}.socket") apps;
in
{
  config =
    lib.mkIf (identity.enable && identity.webSSO && !identity.homepageOnly && identity.mediaAccess)
      {
        users.groups.${account} = { };
        users.users.${account} = {
          isSystemUser = true;
          group = account;
        };
        environment.systemPackages = [ python ];
        systemd.sockets =
          lib.genAttrs (map (name: "arbor-media-${name}") apps) (_: {
            socketConfig.SocketUser = account;
          })
          // {
            arbor-media-identity = {
              wantedBy = [ "sockets.target" ];
              socketConfig = {
                ListenStream = "/run/arbor-media-identity.sock";
                SocketGroup = config.services.nginx.group;
                SocketMode = "0660";
                RemoveOnStop = true;
              };
            };
          };
        # Even an unchanged switch should repair stopped containers or missing defaults.
        system.activationScripts.arbor-media-reconcile.text = ''
          if [ -e /run/current-system ]; then
            echo arbor-media-bootstrap.service >> /run/nixos/activation-restart-list
          fi
        '';
        systemd.services.arbor-media-bootstrap = {
          description = "Converge the pinned Arbor media stack and native application setup";
          wantedBy = [ "multi-user.target" ];
          after = [
            "docker.service"
            "network-online.target"
            "zfs-mount.service"
          ]
          ++ sockets;
          requires = [ "docker.service" ] ++ sockets;
          wants = [ "network-online.target" ];
          # systemd retains live socket inodes on a SocketUser-only upgrade.
          preStart = ''
            ${lib.concatMapStringsSep "\n" (
              name: "chown --no-dereference ${account} /run/arbor-media/${name}.sock"
            ) apps}
          '';
          unitConfig.RequiresMountsFor = [
            settings.data
            settings.state
          ];
          path = with pkgs; [
            acl
            bash
            coreutils
            hostname
            util-linux
            git
            jq
            gnugrep
            gnused
            iproute2
            curl
            python
            systemd
            config.virtualisation.docker.package
          ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            TimeoutStartSec = "20min";
            ExecStart = "${pkgs.bash}/bin/bash ${./switch} ${payload}";
          };
        };
        systemd.services.arbor-media-identity = {
          description = "Arbor media session issuer";
          requires = [
            "arbor-media-identity.socket"
            "arbor-media-bootstrap.service"
          ];
          after = [ "arbor-media-bootstrap.service" ];
          partOf = [ "arbor-media-bootstrap.service" ];
          serviceConfig = {
            ExecStart = "${pkgs.python3}/bin/python3 -B ${./bootstrap}/broker.py ${grants}";
            User = account;
            Group = account;
            StateDirectory = account;
            StateDirectoryMode = "0700";
            LoadCredential = "recyclarr-password:/var/lib/arbor-media/recyclarr-secrets/password";
            UMask = "0077";
            PrivateTmp = true;
            PrivateNetwork = true;
            PrivateDevices = true;
            ProtectHome = true;
            ProtectSystem = "strict";
            RestrictAddressFamilies = [ "AF_UNIX" ];
            NoNewPrivileges = true;
            CapabilityBoundingSet = "";
            Restart = "on-failure";
          };
        };
      };
}
