# Adapted from flake-devbox c9aec10's RomM module. Retain Podman container
# names, network, paths and credentials; host Docker is for CLI/devcontainers.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  # Standalone defaults survive removal of the discovery module.
  romm = config.arbor.services.snapshot.services.romm or { };
  cfg = config.arbor.services.identity or { };
  identity =
    (config.arbor.services.identity.enable or false)
    && !(config.arbor.services.identity.homepageOnly or false)
    && (cfg.rommOIDC or false || !(cfg.webSSO or false));
  direct = !identity && (romm.direct or false);
  snapshot = config.arbor.services.snapshot;
  authHost = "auth.${snapshot.zone}";
  origin = "https://${romm.fqdn}";
  ca = "/var/lib/arbor-identity/ca.pem";
  oidc = "${state}/secrets/oidc.env";
  port = romm.port or 8095;
  state = "/var/lib/romm";
  runtime = "${state}/secrets/runtime.env";
  providers = "${state}/secrets/providers.env";
in
{
  virtualisation.podman.enable = true;
  virtualisation.oci-containers.backend = "podman";
  # Accept direct traffic independently of HTTP ingress. FreeBind permits
  # either startup order without making RomM wait for tailnet enrollment.
  systemd.sockets.romm-direct = lib.mkIf direct {
    wantedBy = [ "sockets.target" ];
    listenStreams = [ "${config.arbor.services.snapshot.hosts.${romm.host}}:${toString port}" ];
    socketConfig.FreeBind = true;
  };
  systemd.services.romm-direct = lib.mkIf direct {
    requires = [ "romm-direct.socket" ];
    after = [ "romm-direct.socket" ];
    serviceConfig = {
      DynamicUser = true;
      NoNewPrivileges = true;
      ExecStart = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd 127.0.0.1:${toString port}";
    };
  };
  # Existing RomM library only. Never point a scanner at the unsorted drop.
  systemd.services.romm-incoming = {
    description = "Prepare the manual game inbox outside RomM's platform folders";
    wantedBy = [ "multi-user.target" ];
    after = [ "zfs-mount.service" ];
    unitConfig.RequiresMountsFor = [ "/fast/GameLibrary" ];
    serviceConfig = {
      Type = "oneshot";
      User = "ash";
      RemainAfterExit = true;
      ProtectSystem = "strict";
      ReadWritePaths = [ "/fast/GameLibrary" ];
      NoNewPrivileges = true;
    };
    path = [
      pkgs.coreutils
      pkgs.util-linux
    ];
    script = ''
      set -euo pipefail
      cd -P /fast/GameLibrary
      [[ $PWD == /fast/GameLibrary && $(findmnt -rn --nofsroot -T . -t zfs -o SOURCE) == fast ]]
      for dir in incoming manual; do
        [[ ! -L $dir ]]
        mkdir -p "$dir"
        cd -P "$dir"
      done
      [[ $PWD == /fast/GameLibrary/incoming/manual && -w . ]]
      for platform in /fast/GameLibrary/roms/*; do
        name=$(basename "$platform")
        [[ -d $platform && ! -L $platform && $name =~ ^[a-z0-9][a-z0-9-]*$ ]] || continue
        [[ ! -L $name ]]
        mkdir -p -- "$name"
      done
    '';
  };
  systemd.services.romm-state = {
    description = "Require existing RomM state (never initialize or generate secrets)";
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    unitConfig.RequiresMountsFor = [
      state
      "/fast/GameLibrary"
    ];
    path = [
      pkgs.coreutils
      pkgs.util-linux
    ];
    script = ''
      set -euo pipefail
      mountpoint -q /fast
      test -d /fast/GameLibrary
      test -d ${state}/mariadb/mysql
      for directory in assets config resources; do
        test -d "${state}/$directory"
      done
      test -s ${runtime}
      test -f ${providers}
      test "$(stat -c %u ${state}/mariadb)" = 999
    '';
  };
  systemd.services.romm-podman-network = {
    description = "Retain the RomM Podman network";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    path = [ pkgs.podman ];
    script = ''
      podman network exists romm || podman network create romm
    '';
  };
  virtualisation.oci-containers.containers = {
    romm-db = {
      image = "docker.io/library/mariadb:latest";
      # Reuse installed images; do not upgrade a live database via mutable tags.
      pull = "never";
      environment = {
        MARIADB_DATABASE = "romm";
        MARIADB_USER = "romm-user";
      };
      environmentFiles = [ runtime ];
      volumes = [ "${state}/mariadb:/var/lib/mysql" ];
      networks = [ "romm" ];
      extraOptions = [
        "--network-alias=romm-db"
        "--health-cmd=healthcheck.sh --connect --innodb_initialized"
        "--health-start-period=30s"
        "--health-interval=10s"
        "--health-timeout=5s"
        "--health-retries=5"
      ];
    };
    romm = {
      image = "localhost/arbor-romm:managed";
      pull = "never";
      dependsOn = [ "romm-db" ];
      environment = {
        DB_HOST = "romm-db";
        DB_NAME = "romm";
        DB_USER = "romm-user";
        ROMM_PORT = "8080";
        ROMM_BASE_URL = if identity then origin else romm.url or "http://t320-0:${toString port}";
        SCAN_WORKERS = "10";
        TZ = config.time.timeZone;
      }
      // lib.optionalAttrs identity {
        OIDC_ENABLED = "true";
        OIDC_PROVIDER = "authentik";
        # Preserve existing local roles. New users receive Viewer.
        OIDC_CLAIM_ROLES = "";
        OIDC_SERVER_APPLICATION_URL = "https://${authHost}/application/o/romm";
        OIDC_REDIRECT_URI = "${origin}/api/oauth/openid";
        OIDC_TLS_CACERTFILE = "/etc/arbor-ca.pem";
        # Keep the existing local admin available during provider outages.
        DISABLE_USERPASS_LOGIN = "false";
      };
      environmentFiles = [
        runtime
        providers
      ]
      ++ lib.optional identity oidc;
      # A wildcard Podman publish can bypass the host INPUT firewall via DNAT.
      ports = [ "127.0.0.1:${toString port}:8080" ];
      volumes = [
        "${state}/resources:/romm/resources"
        "/fast/GameLibrary:/romm/library"
        "${state}/assets:/romm/assets"
        "${state}/config:/romm/config"
      ]
      ++ lib.optional identity "${ca}:/etc/arbor-ca.pem:ro";
      networks = [ "romm" ];
      # The T320 uses --accept-dns=false and Podman has its own resolver.
      extraOptions = [
        "--network-alias=romm"
      ]
      ++ lib.optional identity "--add-host=${authHost}:${snapshot.hosts.r640-0}";
    };
  };
  systemd.services.podman-romm-db = {
    requires = [
      "romm-state.service"
      "romm-podman-network.service"
    ];
    after = [
      "romm-state.service"
      "romm-podman-network.service"
    ];
    unitConfig.RequiresMountsFor = [ state ];
  };
  systemd.services.podman-romm = {
    # Only the application needs these inputs. Keep MariaDB independent.
    serviceConfig.ExecStartPre = lib.mkIf identity (
      lib.mkBefore [
        (pkgs.writeShellScript "romm-check-oidc" ''
          set -eu
          test -s ${ca}
          test -f ${oidc}
          test ! -L ${oidc}
          test "$(${pkgs.coreutils}/bin/stat -c '%u:%g:%a' ${oidc})" = 0:0:600
          ${pkgs.gawk}/bin/awk '
            /^OIDC_CLIENT_ID=arbor-romm$/ { id++; next }
            /^OIDC_CLIENT_SECRET=[^[:space:]]+$/ { secret++; next }
            { invalid = 1 }
            END { exit (invalid || id != 1 || secret != 1) }
          ' ${oidc}
        '')
      ]
    );
    requires = [
      "romm-state.service"
      "romm-podman-network.service"
    ];
    after = [
      "romm-state.service"
      "romm-podman-network.service"
      "podman-romm-db.service"
    ];
    unitConfig.RequiresMountsFor = [
      state
      "/fast/GameLibrary"
    ];
  };
}
