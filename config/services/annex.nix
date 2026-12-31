{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.arbor.services) identity;
  host = config.networking.hostName;
  repos = (import ./annex-inventory.nix).${host};
  package = pkgs.haskell.lib.appendPatch pkgs.git-annex ./annex-webapp.patch;
  start = pkgs.writeShellScript "start-arbor-annex" (builtins.readFile ./annex-start.sh);
  writers = pkgs.writeScript "annex-writers" ''
    #!${pkgs.python3}/bin/python3 -I
    ${builtins.readFile ./annex-writers.py}
  '';
  units = f: lib.mapAttrs' (name: repo: lib.nameValuePair "arbor-annex-${name}" (f name repo)) repos;
  disks = lib.filterAttrs (_: r: r ? uuid) repos;
  bind = path: "${path}:${path}:norbind";
in
{
  config = lib.mkIf (identity.enable && identity.webSSO && !identity.homepageOnly) {
    system.build.arborAnnex = package;
    systemd.sockets = units (
      name: _: {
        description = "Git-annex ${name} webapp socket for nginx";
        wantedBy = [ "sockets.target" ];
        socketConfig = {
          ListenStream = "/run/arbor-annex-${name}.sock";
          SocketUser = config.services.nginx.user;
          SocketMode = "0600";
          RemoveOnStop = true;
        };
      }
    );
    systemd.services = units (
      name: repo:
      let
        unit = "arbor-annex-${name}";
        state = "/var/lib/${unit}";
        peers = lib.mapAttrsToList (_: r: "${r.path} ${r.uuid}") (removeAttrs disks [ name ]);
      in
      {
        description = "Git-annex webapp for ${repo.title}";
        requires = [ "${unit}.socket" ];
        after = [ "${unit}.socket" ];
        unitConfig = lib.optionalAttrs (disks != { }) {
          ConditionPathIsMountPoint = lib.mapAttrsToList (_: r: r.mount) disks;
          ConditionPathIsDirectory = lib.mapAttrsToList (_: r: "${r.path}/.git/annex") disks;
        };
        environment = {
          HOME = state;
          GIT_AUTHOR_NAME = "Arbor Git-annex";
          GIT_AUTHOR_EMAIL = "annex@${host}.arbor.home.arpa";
          GIT_COMMITTER_NAME = "Arbor Git-annex";
          GIT_COMMITTER_EMAIL = "annex@${host}.arbor.home.arpa";
          ARBOR_ANNEX_WRITERS = toString writers;
          ARBOR_ANNEX_PRESENT = lib.concatStringsSep " " (lib.mapAttrsToList (_: r: r.uuid) disks);
        };
        path = with pkgs; [
          package
          git
          lsof
          openssh
          rsync
          gnupg
          magic-wormhole
        ];
        serviceConfig = {
          ExecStart = "${start} ${name} ${repo.path} ${repo.uuid or "new"} ${lib.concatStringsSep " " peers}";
          NonBlocking = true;
          User = if repo.create or false then "arbor-annex" else "ash";
          Group = if repo.create or false then "arbor-annex" else "home-share";
          StateDirectory = unit;
          StateDirectoryMode = "0700";
          # Minimal filesystem with only the disk repositories and private
          # service state writable. Never inherit nested mounts or Ash's home.
          RootDirectory = "/run/${unit}-root";
          BindReadOnlyPaths = [
            "/nix/store"
            "/bin/sh"
            "/usr/bin/env"
            "/etc/passwd"
            "/etc/group"
            "/etc/hosts"
            "/etc/resolv.conf"
            "/etc/ssl/certs"
          ];
          BindPaths =
            lib.mapAttrsToList (_: r: bind r.path) disks
            # big's existing fast_ssd remote uses this host alias.
            ++ lib.optional (disks ? fast) "${disks.fast.path}:/home/ash/fast/GameLibrary:norbind";
          PrivateDevices = true;
          PrivatePIDs = true;
          PrivateTmp = true;
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          CapabilityBoundingSet = "";
          RestrictNamespaces = true;
          UMask = "0027";
          StandardOutput = "null";
        };
      }
    );
    systemd.tmpfiles.rules = lib.mapAttrsToList (
      name: _: "d /run/arbor-annex-${name}-root 0755 root root -"
    ) repos;
    users.groups.arbor-annex = lib.mkIf (host == "r640-0") { };
    users.users.arbor-annex = lib.mkIf (host == "r640-0") {
      isSystemUser = true;
      group = "arbor-annex";
    };
  };
}
