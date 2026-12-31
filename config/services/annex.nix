{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.arbor.services;
  inherit (cfg) identity;
  host = config.networking.hostName;
  # ls-files can read an external index without loading the repository's
  # hooks, remotes, fsmonitor command or other local Git configuration.
  empty = pkgs.runCommand "arbor-annex-empty" { } ''
    mkdir -p "$out"/{refs,objects}
    echo 'ref: refs/heads/main' > "$out/HEAD"
  '';
  repos = pkgs.writeText "annex-repositories.json" (builtins.toJSON cfg.annex.repositories);
in
{
  options.arbor.services.annex.repositories = lib.mkOption {
    type = lib.types.attrsOf (lib.types.strMatching "/[^\n]+");
    default = { };
    description = "Named existing Git-annex working trees to show on this host. No discovery.";
  };

  config = lib.mkIf (identity.enable && identity.webSSO && !identity.homepageOnly) {
    systemd.sockets.arbor-annex = {
      description = "Private Git-annex index socket for nginx";
      wantedBy = [ "sockets.target" ];
      socketConfig = {
        ListenStream = "/run/arbor-annex.sock";
        SocketUser = config.services.nginx.user;
        SocketMode = "0600";
        RemoveOnStop = true;
      };
    };
    systemd.services.arbor-annex = {
      description = "Read-only Git-annex repository index";
      requires = [ "arbor-annex.socket" ];
      after = [ "arbor-annex.socket" ];
      environment = {
        GIT_DIR = "${empty}";
        GIT_CONFIG_NOSYSTEM = "1";
        GIT_CONFIG_GLOBAL = "/dev/null";
        GIT_OPTIONAL_LOCKS = "0";
        GIT_NO_LAZY_FETCH = "1";
      };
      path = [ pkgs.git ];
      serviceConfig = {
        ExecStart = "${pkgs.python3}/bin/python3 -I ${./annex.py} ${host} ${repos} ${pkgs.git-annex.version}";
        DynamicUser = true;
        NoNewPrivileges = true;
        PrivateNetwork = true;
        RestrictAddressFamilies = [ "AF_UNIX" ];
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateDevices = true;
        MemoryMax = "512M";
        UMask = "0077";
      };
    };
  };
}
