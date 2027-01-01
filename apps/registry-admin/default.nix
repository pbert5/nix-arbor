{
  config,
  lib,
  pkgs,
  ...
}:
let
  identity = config.arbor.services.identity;
  user = "arbor-registry-web";
  registry = config.cluster.registry.runtime;
  python = pkgs.python3.withPackages (p: [ p.pynacl ]);
  runtime = pkgs.applyPatches {
    src = registry.runtimePackage.src;
    patches = [ ./runtime.patch ];
    patchFlags = [
      "-p1"
      "--fuzz=0"
    ];
  };
  app = ./.;
  # The lifecycle tools locate the running daemon's matching Manager
  # adapter next to its ExecStart executable.
  launcher = pkgs.writeShellScript "arbor-registryd" ''
    export PYTHONPATH=${runtime}
    exec ${python}/bin/python3 -B ${app}/admin_daemon.py "$@"
  '';
  daemon = pkgs.runCommand "arbor-registry-admin-runtime" { } ''
    mkdir -p "$out/bin"
    ln -s ${launcher} "$out/bin/arbor-registryd"
    ln -s ${registry.runtimePackage}/bin/arbor-registry-manager-adapter "$out/bin/arbor-registry-manager-adapter"
  '';
  base = {
    NoNewPrivileges = true;
    ProtectSystem = "strict";
    ProtectHome = true;
    PrivateTmp = true;
    PrivateDevices = true;
    RestrictAddressFamilies = [ "AF_UNIX" ];
    UMask = "0077";
    LimitCORE = 0;
    TasksMax = 32;
  };
  socket = name: owner: accept: {
    wantedBy = [ "sockets.target" ];
    socketConfig = {
      ListenStream = "/run/arbor-registry-${name}.sock";
      SocketUser = owner;
      SocketMode = "0600";
      Accept = accept;
      RemoveOnStop = true;
    }
    // lib.optionalAttrs accept { MaxConnections = 8; };
  };
  helper = account: command: {
    serviceConfig = base // {
      User = account;
      StandardInput = "socket";
      StandardOutput = "socket";
      StandardError = "null";
      RuntimeMaxSec = 150;
      ExecStart = command;
    };
  };
in
{
  config = lib.mkMerge [
    (lib.mkIf (config.cluster.registry.runtime.enable or false) {
      environment.systemPackages = [
        (pkgs.writeShellScriptBin "arbor-pair-peer" ''
          export PYTHONPATH=${runtime}
          exec ${python}/bin/python3 -B ${app}/pair_peer.py "$@"
        '')
      ];
      systemd.services.arbor-registry = {
        environment.PYTHONPATH = "${runtime}";
        serviceConfig.ExecStart = lib.mkForce "${daemon}/bin/arbor-registryd --config=/etc/arbor-registry/config.json";
      };
    })
    (lib.mkIf
      (
        config.networking.hostName == "r640-0"
        && identity.enable
        && identity.webSSO
        && !identity.homepageOnly
        && (config.cluster.baoDelivery.enable or false)
      )
      {
        users.groups.${user} = { };
        users.users.${user} = {
          isSystemUser = true;
          group = user;
        };
        systemd.sockets = {
          arbor-registry-web = socket "web" "nginx" false;
          arbor-registry-verify = socket "verify" user true;
          arbor-registry-health = socket "health" user true;
          arbor-registry-broker = socket "broker" user true;
        };
        systemd.services = {
          arbor-registry-web = {
            serviceConfig = base // {
              User = user;
              StateDirectory = user;
              StateDirectoryMode = "0700";
              ExecStart = "${pkgs.python3}/bin/python3 -I ${app}/server.py";
              Restart = "on-failure";
            };
          };
          "arbor-registry-verify@" = helper "root" (
            "${pkgs.python3}/bin/python3 -I ${./verify.py} ${pkgs.docker}/bin/docker ${../authentik/check-admin.py}"
          );
          # The fixed health command joins Bao's network namespace. No general
          # root command or Docker socket is available to the HTTP process.
          "arbor-registry-health@" =
            lib.recursiveUpdate
              (helper "root" "${pkgs.python3}/bin/python3 -I ${./health.py} ${registry.runtimePackage}/bin/arbor-bao-local")
              {
                serviceConfig.RestrictAddressFamilies = [
                  "AF_UNIX"
                  "AF_INET"
                ];
              };
          "arbor-registry-broker@" =
            (helper "arbor-registry" "${python}/bin/python3 -B ${app}/broker.py")
            // {
              environment.PYTHONPATH = "${runtime}";
            };
        };
      }
    )
  ];
}
