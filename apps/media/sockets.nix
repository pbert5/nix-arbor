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
  imports = [
    ./bootstrap.nix
    ./auto-import.nix
  ];
  # Ingress through a filesystem socket never gives an offline app a route.
  # This command only prepares or installs a signed leaf on explicit invocation.
  # It must be available before turning ingress on.
  config.environment.systemPackages = [
    (pkgs.writeShellApplication {
      name = "arbor-media-certificate";
      runtimeInputs = with pkgs; [
        openssl
        util-linux
        coreutils
        gnused
        systemd
      ];
      text = ''
        test "$EUID" -eq 0
        exec ${pkgs.bash}/bin/bash ${../../config/services/identity-renew.sh} /var/lib/arbor-identity t320-0 ${lib.escapeShellArgs (builtins.attrNames ports)}
      '';
    })
  ];
  config.systemd =
    lib.mkIf (identity.enable && identity.webSSO && !identity.homepageOnly && identity.mediaAccess)
      {
        sockets = units (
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
        services = units (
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
                # Pin this namespace before forwarding the activation socket.
                exec ${pkgs.util-linux}/bin/nsenter --no-fork -t "$pid" -n -- \
                  ${pkgs.util-linux}/bin/setpriv --reuid=nobody --regid=nogroup --clear-groups \
                  ${pkgs.systemd}/lib/systemd/systemd-socket-proxyd --exit-idle-time=15s 127.0.0.1:${toString port}
              '';
            };
          }
        );
      };
}
