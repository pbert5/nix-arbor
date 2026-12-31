{
  config,
  lib,
  pkgs,
}:
let
  machines = config.flake.nixosConfigurations;
  central = machines.r640-0.config;
  remote = machines.t320-0.config;
  units = central.systemd.services;
  restore = units.arbor-authentik-restore-drill.serviceConfig;
  allTimers = [
    "arbor-authentik-backup"
    "arbor-authentik-restore-drill"
    "arbor-identity-metrics"
    "arbor-identity-renew"
  ];
  rules = lib.findFirst (
    file: lib.hasSuffix "arbor-alert-rules.yml" (toString file)
  ) (throw "Missing Arbor Prometheus rules") central.services.prometheus.ruleFiles;
  dashboard =
    (lib.findFirst (entry: entry.name == "Arbor") (throw "Missing Arbor Grafana provisioning")
      central.services.grafana.provision.dashboards.settings.providers
    ).options.path;
in
assert lib.all (timer: central.systemd.timers.${timer}.wantedBy == [ "timers.target" ]) allTimers;
assert !(remote.systemd.services ? arbor-authentik-backup);
assert remote.systemd.timers.arbor-identity-renew.wantedBy == [ "timers.target" ];
assert restore.PrivateNetwork && restore.User == "arbor-authentik-drill";
assert restore.RestrictAddressFamilies == [ "AF_UNIX" ];
assert builtins.elem "/var/lib/arbor-identity" restore.InaccessiblePaths;
pkgs.runCommand "arbor-identity-resilience"
  {
    nativeBuildInputs = with pkgs; [
      age
      bash
      coreutils
      gnutar
      jq
      openssl
      postgresql_16
      prometheus.cli
      util-linux
    ];
  }
  ''
    bash ${./identity-resilience.sh} \
      ${../../config/services/identity-renew.sh} \
      ${../../config/services/authentik-restore-drill.sh} \
      ${rules} ${dashboard}/identity.json ${../../config/services/authentik-backup.sh}
    touch "$out"
  ''
