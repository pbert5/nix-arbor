{
  config,
  lib,
  pkgs,
  ...
}:
let
  state = "/var/lib/arbor-identity/authentik";
  network = "arbor-authentik";
  inherit (config.arbor.services.snapshot) zone services;
  homepageOnly = config.arbor.services.identity.homepageOnly or false;
  webSSO = !homepageOnly && config.arbor.services.identity.webSSO;
  media = lib.optionalAttrs (webSSO && config.arbor.services.identity.mediaAccess) (
    import ../media/grants.nix
  );
  homepage = {
    home = "homepage";
    r640-0 = "homepage";
  };
  games = {
    depot = "warhammer";
    launcher = "warhammer";
    munda = "warhammer";
  };
  annex = {
    t320-0 = "annex";
  };
  webApps = games // {
    grafana = "grafana";
    romm = "romm";
  };
  users = lib.filterAttrs (_: user: user.isNormalUser) config.users.users;
  # ak shell accepts one stdin script. Keep the initial account setup and the
  # existing provider bootstrap inside the same locked database transaction.
  workerFor =
    name: files:
    pkgs.writeText name (
      lib.concatMapStringsSep "\n" builtins.readFile (
        [
          ./seed-users.py
          ./passkeys.py
          ./recovery.py
          ./claims.py
        ]
        ++ files
      )
    );
  worker = workerFor "arbor-authentik.py" [
    ./oidc.py
    ./authentik-homepage.py
  ];
  accountWorker = workerFor "arbor-account.py" [ ./account.py ];
  enrollmentQR = pkgs.writeShellScript "arbor-enrollment-qr" ''
    exec ${pkgs.python3.withPackages (ps: [ ps.qrcode ])}/bin/python3 -I ${./enrollment-qr.py}
  '';
  enroll = pkgs.writeShellScriptBin "arbor-enroll" ''
    export ARBOR_RENDER=${enrollmentQR}
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.hostname
        pkgs.docker
        pkgs.gnused
      ]
    }
    exec ${pkgs.bash}/bin/bash ${./enroll} ${accountWorker} "$@"
  '';
  provision = pkgs.writeShellScript "arbor-authentik-bootstrap" ''
    export PATH=${
      lib.makeBinPath [
        pkgs.docker
        pkgs.coreutils
      ]
    }
    export ARBOR_WEB_APPS=${
      lib.escapeShellArg (builtins.toJSON (lib.optionalAttrs webSSO (webApps // annex // homelable)))
    }
    ${lib.optionalString webSSO "export ARBOR_HOMELABLE_URL=${lib.escapeShellArg services.homelable.url}"}
    export ARBOR_MEDIA_APPS=${lib.escapeShellArg (builtins.toJSON media)}
    # The standalone bootstrap also works before a host upgrade mounts this blueprint.
    ${lib.optionalString (media != { }) "export ARBOR_MEDIA_BLUEPRINT=$(cat ${mediaBlueprint})"}
    export ARBOR_USERS=${
      lib.escapeShellArg (
        builtins.toJSON (lib.mapAttrs' (_: user: lib.nameValuePair user.name user.description) users)
      )
    }
    set -e
    ${pkgs.bash}/bin/bash ${./authentik-provision.sh} ${worker}
    ${lib.optionalString webSSO "${enroll}/bin/arbor-enroll --status"}
  '';
  grafanaOIDC = webSSO && config.arbor.services.identity.grafanaOIDC;
  blueprintFor =
    file: applications: groups: withPasskey:
    pkgs.writeText file ''
      version: 1
      metadata:
        name: Arbor applications
        labels:
          blueprints.goauthentik.io/instantiate: "false"
      entries:
      ${lib.optionalString withPasskey ''
        - model: authentik_flows.flow
          id: passkey-flow
          identifiers:
            slug: arbor-passkey
          attrs:
            name: Arbor passkey
            title: Sign in to Arbor
            designation: authentication
            authentication: require_unauthenticated
        - model: authentik_stages_authenticator_validate.authenticatorvalidatestage
          id: passkey-validation
          identifiers:
            name: arbor-passkey-validation
          attrs:
            device_classes: [webauthn]
            not_configured_action: deny
            webauthn_user_verification: required
            last_auth_threshold: seconds=0
        - model: authentik_flows.flowstagebinding
          identifiers:
            target: !KeyOf passkey-flow
            stage: !KeyOf passkey-validation
            order: 10
        - model: authentik_flows.flowstagebinding
          identifiers:
            target: !KeyOf passkey-flow
            stage: !Find [authentik_stages_user_login.userloginstage, [name, default-authentication-login]]
            order: 20
      ''}
      ${lib.concatMapStrings (group: ''
        - model: authentik_core.group
          id: group-${group}
          identifiers:
            name: arbor-${group}
          state: created
      '') groups}
      ${lib.concatStrings (
        lib.mapAttrsToList (name: group: ''
          - model: authentik_providers_proxy.proxyprovider
            id: provider-${name}
            identifiers:
              name: arbor-${name}
            attrs:
              authorization_flow: !Find [authentik_flows.flow, [slug, default-provider-authorization-implicit-consent]]
              invalidation_flow: !Find [authentik_flows.flow, [slug, default-provider-invalidation-flow]]
              mode: forward_single
              external_host: ${
                if name == "homelable" then
                  services.homelable.url
                else
                  "https://${lib.optionalString (name != "home") "${name}."}${zone}"
              }
              intercept_header_auth: false
              skip_path_regex: ""
          - model: authentik_core.application
            id: app-${name}
            identifiers:
              slug: arbor-${name}
            attrs:
              name: Arbor ${name}
              provider: !KeyOf provider-${name}
              policy_engine_mode: all
          - model: authentik_policies.policybinding
            identifiers:
              target: !KeyOf app-${name}
              group: !KeyOf group-${group}
              order: 0
            attrs:
              enabled: true
              negate: false
        '') applications
      )}
    '';
  blueprint =
    blueprintFor "arbor.yaml" (homepage // lib.optionalAttrs (!homepageOnly && !webSSO) games)
      (
        [ "homepage" ]
        ++ lib.optionals (!homepageOnly && !webSSO) [
          "warhammer"
          "romm"
        ]
      )
      true;
  webBlueprint = blueprintFor "arbor-web.yaml" webApps (lib.unique (
    builtins.attrValues webApps
  )) false;
  mediaBlueprint = blueprintFor "arbor-media.yaml" media (lib.unique (
    builtins.attrValues media
  )) false;
  homelable = {
    homelable = "homelable";
  };
  homelableBlueprint = blueprintFor "arbor-homelable.yaml" homelable [ "homelable" ] false;
  annexBlueprint = blueprintFor "arbor-annex.yaml" annex [ "annex" ] false;
  shared = {
    environment = {
      AUTHENTIK_WEB__BASE_URL = "https://auth.${zone}";
      AUTHENTIK_POSTGRESQL__HOST = "arbor-authentik-db";
      AUTHENTIK_POSTGRESQL__NAME = "authentik";
      AUTHENTIK_POSTGRESQL__USER = "authentik";
    };
    environmentFiles = [ "${state}/authentik.env" ];
    networks = [ network ];
    volumes = [ "${state}/data:/data" ];
    extraOptions = [
      "--shm-size=512m"
      "--security-opt=no-new-privileges:true"
    ];
    dependsOn = [ "arbor-authentik-db" ];
  };
in
{
  config =
    lib.mkIf (config.arbor.services.identity.enable && config.networking.hostName == "r640-0")
      {
        virtualisation.oci-containers = {
          backend = "docker";
          containers = {
            arbor-authentik-db = {
              image = "docker.io/library/postgres:16-alpine@sha256:e7642ac3e515e24afb33f63eb6a21f3326e4c0ae6110129f5ef206ee48502c93";
              networks = [ network ];
              environment = {
                POSTGRES_DB = "authentik";
                POSTGRES_USER = "authentik";
              };
              environmentFiles = [ "${state}/postgres.env" ];
              volumes = [ "${state}/postgres:/var/lib/postgresql/data" ];
            };
            arbor-authentik-worker = shared // {
              image = "arbor-authentik-worker:managed";
              pull = "never";
              cmd = [ "worker" ];
              environmentFiles = shared.environmentFiles ++ [ "${state}/bootstrap.env" ];
              volumes =
                shared.volumes
                ++ [ "${blueprint}:/blueprints/arbor.yaml:ro" ]
                ++ lib.optionals webSSO [
                  "${homelableBlueprint}:/blueprints/arbor-homelable.yaml:ro"
                  "${webBlueprint}:/blueprints/arbor-web.yaml:ro"
                  "${annexBlueprint}:/blueprints/arbor-annex.yaml:ro"
                ]
                ++ lib.optional (media != { }) "${mediaBlueprint}:/blueprints/arbor-media.yaml:ro";
            };
            arbor-authentik-server = shared // {
              image = "arbor-authentik-server:managed";
              pull = "never";
              cmd = [ "server" ];
              dependsOn = shared.dependsOn ++ [ "arbor-authentik-worker" ];
              ports = [ "127.0.0.1:9000:9000" ];
            };
          };
        };
        environment.systemPackages = lib.optional webSSO enroll;
        system.build.arborEnrollment = lib.mkIf webSSO enroll;
        system.build.arborEnrollmentQR = lib.mkIf webSSO enrollmentQR;
        system.build.arborAuthentikBootstrap = lib.mkIf webSSO provision;
        systemd.services.arbor-authentik-homepage = lib.mkIf (homepageOnly || webSSO) {
          description = "Bootstrap Arbor accounts, sign-in and application providers";
          wantedBy = [ "multi-user.target" ];
          after = [
            "arbor-identity-bootstrap.service"
            "docker-arbor-authentik-worker.service"
            "docker-arbor-authentik-server.service"
          ]
          ++ lib.optional grafanaOIDC "arbor-grafana-credentials.service";
          wants = [
            "docker-arbor-authentik-worker.service"
            "docker-arbor-authentik-server.service"
          ];
          requires = [
            "arbor-identity-bootstrap.service"
          ]
          ++ lib.optional grafanaOIDC "arbor-grafana-credentials.service";
          unitConfig.ConditionPathExists = lib.optionals homepageOnly [
            "${state}/first-install"
            "!${state}/homepage-installed"
          ];
          path = [
            pkgs.docker
            pkgs.coreutils
            pkgs.gawk
            pkgs.gnused
            pkgs.diffutils
            pkgs.hostname
          ];
          serviceConfig = {
            Type = "oneshot";
            # Independent Grafana restarts must not replay the database bootstrap.
            RemainAfterExit = true;
            TimeoutStartSec = "12min";
            Restart = "on-failure";
            RestartSec = "30s";
          };
          script = ''
            ${provision}
            touch ${state}/homepage-installed
            ${lib.optionalString grafanaOIDC "${pkgs.bash}/bin/bash ${../grafana/stage-oidc}"}
          '';
        };
        systemd.services.docker-arbor-authentik-db = {
          requires = [ "docker.service" ];
          unitConfig.RequiresMountsFor = [ state ];
          path = [
            pkgs.coreutils
            pkgs.gnugrep
          ];
          preStart = ''
            set -euo pipefail
            cd ${state}
            test "$(stat -c '%u:%a' .)" = 0:700
            for file in postgres.env authentik.env bootstrap.env; do
              test "$(stat -c '%u:%a' "$file")" = 0:600
            done
            grep -q '^POSTGRES_PASSWORD=.' postgres.env
            grep -q '^AUTHENTIK_POSTGRESQL__PASSWORD=.' authentik.env
            grep -q '^AUTHENTIK_SECRET_KEY=.' authentik.env
            test -d data
            test -d postgres
            if ! test -s postgres/PG_VERSION; then
              test -f first-install
              grep -q '^AUTHENTIK_BOOTSTRAP_PASSWORD=.' bootstrap.env
            fi
            docker network inspect ${network} >/dev/null || docker network create ${network}
          '';
        };
      };
}
