{
  config,
  lib,
  pkgs,
  ...
}:
let
  identity = config.arbor.services.identity;
  # Leave null for a fresh, persistent library. See README.md before switching.
  library = config.arbor.apps.hydrus.library;
  database = if library == null then "/var/lib/arbor-hydrus/db" else library.directory;
  gateway = "/run/arbor-hydrus";
  hydrui = pkgs.callPackage ./package.nix { };
  grants = pkgs.writeText "hydrus-grants.py" (
    builtins.readFile ../authentik/claims.py + "\n" + builtins.readFile ./grants.py
  );
in
{
  options.arbor.apps.hydrus.library = lib.mkOption {
    default = null;
    type = lib.types.nullOr (
      lib.types.submodule {
        options = {
          mount = lib.mkOption { type = lib.types.str; };
          directory = lib.mkOption { type = lib.types.str; };
        };
      }
    );
    description = "Existing local disk mount and absolute directory containing client.db.";
  };

  config = lib.mkIf (identity.enable && identity.webSSO && !identity.homepageOnly) {
    assertions = [
      {
        assertion =
          library == null
          || (
            lib.hasPrefix "/" library.mount
            && library.mount != "/"
            && (database == library.mount || lib.hasPrefix "${library.mount}/" database)
            && !lib.hasInfix "," database
            && !lib.hasInfix "\"" database
          );
        message = "Hydrus needs an absolute library directory on its selected mount.";
      }
    ];
    virtualisation.oci-containers.containers.arbor-hydrus = {
      image = "ghcr.io/hydrusnetwork/hydrus@sha256:f90a7d92a96a6ba20ca57470c3eb6640e9e7461669baa6b608c5f35afe8c8adc";
      entrypoint = "/bin/sh";
      cmd = [ "/start.sh" ];
      volumes = [
        "${./start.sh}:/start.sh:ro"
        "${gateway}:/gateway"
        "${gateway}/web:/web"
        "${lib.getExe hydrui}:/hydrui-server:ro"
        "${./web.sh}:/web.sh:ro"
        "${./provision.py}:/opt/hydrus/hydrus/client/ArborHydrui.py:ro"
      ];
      extraOptions = [
        "--mount=type=bind,source=${database},target=/opt/hydrus/db"
        "--shm-size=512m"
        "--stop-timeout=140"
        "--security-opt=no-new-privileges:true"
      ];
    };
    systemd.services.arbor-hydrus-grants = {
      description = "Verify the Hydrus owner and built-in administrator";
      requires = [ "arbor-authentik-homepage.service" ];
      after = [ "arbor-authentik-homepage.service" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        ${pkgs.docker}/bin/docker exec -i arbor-authentik-worker ak shell < ${grants}
      '';
    };
    systemd.services.docker-arbor-hydrus = {
      requires = [ "arbor-hydrus-grants.service" ];
      after = [ "arbor-hydrus-grants.service" ];
      # systemd splits RequiresMountsFor on whitespace and expands % specifiers.
      unitConfig.RequiresMountsFor = [
        (lib.replaceStrings [ "%" ] [ "%%" ] (builtins.toJSON database))
      ];
      serviceConfig.TimeoutStopSec = lib.mkForce 160;
      path = [
        pkgs.coreutils
        pkgs.util-linux
      ];
      preStart = lib.mkBefore ''
        set -eu
        install -d -m 2750 -o root -g ${config.services.nginx.group} ${gateway}
        install -d -m 2750 -o 1000 -g ${config.services.nginx.group} ${gateway}/web
        ${
          if library == null then
            ''
              install -d -m 0700 -o 1000 -g 1000 ${database}
            ''
          else
            ''
              ${pkgs.bash}/bin/bash ${./check-library.sh} ${
                lib.escapeShellArgs [
                  library.mount
                  database
                ]
              }
            ''
        }
      '';
    };
  };
}
