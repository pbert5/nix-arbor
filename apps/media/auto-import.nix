{
  config,
  lib,
  pkgs,
  ...
}:
let
  identity = config.arbor.services.identity;
  settings = import ./settings.nix;
  names = [
    "public"
    "private"
    "roms"
  ];
  units =
    f:
    lib.listToAttrs (map (domain: lib.nameValuePair "arbor-media-import-${domain}" (f domain)) names);
  sandbox = {
    Type = "oneshot";
    PrivateNetwork = true;
    PrivateTmp = true;
    PrivateDevices = true;
    ProtectHome = true;
    ProtectSystem = "strict";
    NoNewPrivileges = true;
    CapabilityBoundingSet = "";
  };
in
{
  config =
    lib.mkIf
      (
        identity.enable
        && identity.webSSO
        && !identity.homepageOnly
        && identity.mediaAccess
        && settings.autoImport
      )
      {
        systemd.timers = units (_: {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = "minutely";
            AccuracySec = "5s";
          };
        });
        systemd.services =
          units (
            domain:
            let
              roms = domain == "roms";
              private = domain == "private";
              public = domain == "public";
              ready = if roms then "romm-incoming.service" else "arbor-media-bootstrap.service";
              # The private container UID has no host login. Drop credentials
              # before Python starts, retaining only the read-lease capability.
              receiver = lib.optionalString private "${pkgs.util-linux}/bin/setpriv --reuid=34761 --regid=34761 --clear-groups --bounding-set=-all,+lease --inh-caps=+lease --ambient-caps=+lease ";
              root = if roms then "/fast/GameLibrary" else settings.data;
            in
            {
              description = "Sort settled Arbor ${domain} uploads";
              after = [ ready ] ++ lib.optional private "arbor-media-prepare-private.service";
              requires = lib.optional private "arbor-media-prepare-private.service";
              requisite = [ ready ];
              onSuccess = lib.optional public "arbor-media-refresh.service";
              path = [
                pkgs.util-linux
                pkgs.acl
              ];
              serviceConfig =
                sandbox
                // {
                  ExecStart = "${receiver}${pkgs.python3}/bin/python3 -B ${./bootstrap}/sort_inbox.py ${domain}";
                  # Keep both sides of renameat2 on one mount. No host or app sockets.
                  ReadWritePaths = [ (if public then "${root}/public" else root) ];
                  SystemCallFilter = [ "~@network-io" ];
                  SystemCallErrorNumber = "EPERM";
                  InaccessiblePaths = [ "/run" ];
                }
                # Explicit User=root blocks setresuid in the sandbox on T320.
                # Only the private unit uses systemd's default credentials
                # to execute setpriv, which drops them before the sorter.
                // lib.optionalAttrs (!private) {
                  User = "ash";
                  Group = "users";
                }
                // lib.optionalAttrs private {
                  # Private SFTP uploads belong to ash. Check for writers as the
                  # isolated library UID without overriding file access permissions.
                  CapabilityBoundingSet = "CAP_LEASE CAP_SETUID CAP_SETGID CAP_SETPCAP";
                }
                // lib.optionalAttrs public {
                  StateDirectory = "arbor-media-import-public";
                  StateDirectoryMode = "0755";
                };
            }
          )
          // {
            arbor-media-prepare-private = {
              description = "Unmask receiver access on restrictive operator uploads";
              after = [ "arbor-media-bootstrap.service" ];
              requisite = [ "arbor-media-bootstrap.service" ];
              path = [ pkgs.acl ];
              serviceConfig = sandbox // {
                User = "ash";
                ExecStart = "${pkgs.python3}/bin/python3 -B ${./bootstrap}/prepare_drop.py";
                ReadWritePaths = [ "${settings.data}/drop/private" ];
                SystemCallFilter = [ "~@network-io" ];
                SystemCallErrorNumber = "EPERM";
                InaccessiblePaths = [ "/run" ];
              };
            };
            arbor-media-refresh = {
              description = "Refresh Jellyfin after household imports over its local socket";
              after = [ "arbor-media-bootstrap.service" ];
              serviceConfig = sandbox // {
                User = "arbor-media-identity";
                Group = "arbor-media-identity";
                StateDirectory = "arbor-media-refresh";
                StateDirectoryMode = "0700";
                RestrictAddressFamilies = [ "AF_UNIX" ];
                ExecStart = "${pkgs.python3}/bin/python3 -B ${./bootstrap}/refresh.py";
              };
            };
          };
      };
}
