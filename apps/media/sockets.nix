{
  config,
  lib,
  pkgs,
  ...
}:
let
  identity = config.arbor.services.identity;
  ports = import ./ports.nix;
  units = f: lib.mapAttrs' (name: port: lib.nameValuePair "arbor-media-${name}" (f name port)) ports;
in
{
  # Ingress through a filesystem socket never gives an offline app a route.
  config =
    lib.mkIf (identity.enable && identity.webSSO && !identity.homepageOnly && identity.mediaAccess)
      {
        systemd.sockets = units (
          name: _: {
            wantedBy = [ "sockets.target" ];
            socketConfig = {
              ListenStream = "/run/arbor-media/${name}.sock";
              SocketMode = "0660";
              SocketGroup = config.services.nginx.group;
              RemoveOnStop = true;
            };
          }
        );
        systemd.services = units (
          name: port: {
            after = [ "docker.service" ];
            serviceConfig = {
              NoNewPrivileges = true;
              ProtectSystem = "strict";
              ProtectHome = true;
              PrivateTmp = true;
              ExecStart = pkgs.writeShellScript "media-${name}-proxy" ''
                set -eu
                pid=$(${pkgs.docker}/bin/docker inspect --type container --format '{{.State.Pid}}' arbor-media-${name}-1)
                test "$pid" -gt 1
                # Pin this namespace before dropping privilege and forwarding stdin.
                exec ${pkgs.util-linux}/bin/nsenter --no-fork -t "$pid" -n -- \
                  ${pkgs.util-linux}/bin/setpriv --reuid=nobody --regid=nogroup --clear-groups \
                  ${pkgs.systemd}/lib/systemd/systemd-socket-proxyd --exit-idle-time=15s 127.0.0.1:${toString port}
              '';
            };
          }
        );
      };
}
