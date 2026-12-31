{
  config,
  lib,
  pkgs,
  ...
}:
let
  identity = config.arbor.services.identity;
  host = config.networking.hostName;
  central = host == "r640-0";
  state = "/var/lib/arbor-identity";
  policy = "${state}/backup-policy";
  backup = "/mypool/arbor-authentik-backup";
  offsite = "/mnt/arbor-identity-backup";
  drill = "/var/lib/arbor-authentik-drill";
  image = lib.removeSuffix "\n" (builtins.readFile ../../apps/authentik/image);
  releaseVersion = builtins.elemAt (builtins.match ".+:(.+)@sha256:.+" image) 0;
  currentRelease = "/var/lib/arbor-authentik-${releaseVersion}/current";
  backupGroup = "arbor-authentik-drill";
  script = file: "${pkgs.bash}/bin/bash ${file}";
  timer = params: {
    wantedBy = [ "timers.target" ];
    timerConfig = params;
  };
  isolated = {
    Type = "oneshot";
    PrivateNetwork = true;
    ProtectSystem = "strict";
    ProtectHome = true;
    NoNewPrivileges = true;
    RestrictAddressFamilies = [ "AF_UNIX" ];
    UMask = "0077";
  };
in
{
  config = lib.mkIf identity.enable (
    lib.mkMerge [
      {
        services.prometheus.exporters.node.extraFlags =
          lib.mkIf config.services.prometheus.exporters.node.enable
            [
              "--collector.textfile.directory=/run/arbor-identity-metrics"
            ];

        systemd.services.arbor-identity-metrics = {
          description = "Publish Arbor certificate and Authentik recovery metrics";
          path = with pkgs; [
            coreutils
            openssl
            util-linux
          ];
          serviceConfig = isolated // {
            RuntimeDirectory = "arbor-identity-metrics";
            RuntimeDirectoryPreserve = "yes";
            ExecStart = "${script ./identity-metrics.sh} ${state} ${host} ${backup} ${drill} ${offsite}";
          };
        };
        systemd.timers.arbor-identity-metrics = timer {
          OnActiveSec = "30s";
          OnUnitActiveSec = "5min";
        };

        systemd.services.arbor-identity-renew = {
          description = "Install a signed Arbor leaf certificate or prepare its offline signing request";
          after = [ "arbor-identity-bootstrap.service" ];
          unitConfig.ConditionPathExists = "${state}/fullchain.pem";
          path = with pkgs; [
            coreutils
            diffutils
            gnused
            openssl
            systemd
            util-linux
          ];
          serviceConfig = isolated // {
            ReadWritePaths = [ state ];
            TimeoutStartSec = "2min";
            ExecStart = "${script ./identity-renew.sh} ${state} ${host}";
          };
        };
        systemd.timers.arbor-identity-renew = timer {
          OnActiveSec = "3min";
          OnUnitActiveSec = "1h";
        };
      }
      (lib.mkIf central {
        users.users.${backupGroup} = {
          isSystemUser = true;
          group = backupGroup;
        };
        users.groups.${backupGroup} = { };

        systemd.tmpfiles.rules = [ "d ${policy} 0700 root root - -" ];
        systemd.services.mypool-storage-directories.postStart = ''
          set -eu
          ${pkgs.util-linux}/bin/mountpoint -q /mypool
          if test -e ${backup} || test -L ${backup}; then
            test -d ${backup}
            test ! -L ${backup}
            test "$(${pkgs.coreutils}/bin/stat -c %u:%a:%G ${backup})" = 0:750:${backupGroup}
          else
            ${pkgs.coreutils}/bin/install -d -o root -g ${backupGroup} -m 0750 ${backup}
          fi
        '';

        systemd.services.arbor-authentik-backup = {
          description = "Encrypt an Authentik PostgreSQL and filesystem backup";
          after = [
            "docker-arbor-authentik-server.service"
            "mypool-storage-directories.service"
          ];
          requires = [ "mypool-storage-directories.service" ];
          unitConfig.RequiresMountsFor = [ backup ];
          path = with pkgs; [
            age
            coreutils
            diffutils
            docker
            findutils
            gnused
            gnutar
            util-linux
          ];
          serviceConfig = isolated // {
            RuntimeDirectory = "arbor-authentik-backup";
            RuntimeDirectoryMode = "0700";
            ReadWritePaths = [
              "${policy}"
              "${backup}"
              "-${offsite}"
            ];
            TimeoutStartSec = "30min";
            ExecStart = "${script ./authentik-backup.sh} ${state} ${backup} ${offsite} ${policy} ${config.system.build.arborWebApps.authentik} ${currentRelease}";
          };
        };
        systemd.timers.arbor-authentik-backup = timer {
          OnActiveSec = "10min";
          OnCalendar = "*-*-* 02:30:00";
          Persistent = true;
        };

        systemd.services.arbor-authentik-restore-drill = {
          description = "Replay an encrypted Authentik backup into a private PostgreSQL instance";
          after = [ "arbor-authentik-backup.service" ];
          unitConfig.RequiresMountsFor = [ backup ];
          path = with pkgs; [
            age
            coreutils
            gnugrep
            gnused
            gnutar
            postgresql_16
            util-linux
          ];
          serviceConfig = isolated // {
            User = backupGroup;
            RuntimeDirectory = "arbor-authentik-drill";
            RuntimeDirectoryMode = "0700";
            StateDirectory = "arbor-authentik-drill";
            StateDirectoryMode = "0755";
            InaccessiblePaths = [
              state
              "-/run/docker.sock"
              "-/run/postgresql"
              "-/var/lib/docker"
            ];
            LoadCredential = "age-key:${policy}/drill.agekey";
            TimeoutStartSec = "45min";
          };
          script = ''
            set -euo pipefail
            mountpoint -q ${dirOf backup} || { echo "Authentik restore drill requires the backup filesystem" >&2; exit 1; }
            shopt -s nullglob
            export LC_ALL=C
            archives=(${backup}/authentik-????????T??????Z.tar.age)
            (( ''${#archives[@]} )) || { echo "No Authentik backup to restore" >&2; exit 1; }
            exec ${script ./authentik-restore-drill.sh} "''${archives[-1]}" "${drill}/last-success" "$CREDENTIALS_DIRECTORY/age-key"
          '';
        };
        systemd.timers.arbor-authentik-restore-drill = timer {
          OnActiveSec = "20min";
          OnCalendar = "Sun *-*-* 03:30:00";
          Persistent = true;
        };
      })
    ]
  );
}
