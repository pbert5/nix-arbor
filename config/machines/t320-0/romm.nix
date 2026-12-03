# Adapted from flake-devbox c9aec10's RomM module. Retain Podman container
# names, network, paths and credentials; host Docker is for CLI/devcontainers.
{ config, pkgs, ... }:
let
  state = "/var/lib/romm";
  runtime = "${state}/secrets/runtime.env";
  providers = "${state}/secrets/providers.env";
in
{
  # Retain private operator access without restoring the old proxy stack.
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 8095 ];
  virtualisation.podman.enable = true;
  virtualisation.oci-containers.backend = "podman";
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
      image = "docker.io/rommapp/romm:latest";
      pull = "never";
      dependsOn = [ "romm-db" ];
      environment = {
        DB_HOST = "romm-db";
        DB_NAME = "romm";
        DB_USER = "romm-user";
        ROMM_PORT = "8080";
        ROMM_BASE_URL = "http://t320-0:8095";
        SCAN_WORKERS = "10";
        TZ = config.time.timeZone;
      };
      environmentFiles = [
        runtime
        providers
      ];
      ports = [ "0.0.0.0:8095:8080" ];
      volumes = [
        "${state}/resources:/romm/resources"
        "/fast/GameLibrary:/romm/library"
        "${state}/assets:/romm/assets"
        "${state}/config:/romm/config"
      ];
      networks = [ "romm" ];
      extraOptions = [ "--network-alias=romm" ];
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
