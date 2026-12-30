{ pkgs }:
pkgs.testers.runNixOSTest {
  name = "arbor-grafana-credentials";
  globalTimeout = 300;
  nodes.machine = {
    imports = [ ../../components/arbor-observability/central.nix ];
    virtualisation.memorySize = 2048;
    arbor.observability.central = {
      enable = true;
      nodeTargets.machine = "127.0.0.1:9100";
    };
    specialisation.provision.configuration.imports = [ ../../config/services/grafana-credentials.nix ];
  };
  testScript = ''
    machine.start()
    machine.wait_until_succeeds("systemctl is-failed grafana.service")
    machine.succeed("test ! -e /var/lib/arbor-observability")
    machine.succeed("/run/current-system/specialisation/provision/bin/switch-to-configuration test")
    health = "curl -fsS http://127.0.0.1:3200/api/health | grep ok"
    machine.wait_until_succeeds(health, timeout=60)
    machine.succeed("cp -a /var/lib/arbor-observability /root/saved")
    machine.succeed("systemctl restart grafana")
    machine.wait_until_succeeds(health, timeout=60)
    machine.succeed("diff -qr /root/saved /var/lib/arbor-observability")
    machine.succeed("systemctl stop grafana; rm /var/lib/arbor-observability/grafana-secret-key")
    machine.fail("systemctl start grafana")
    machine.succeed("test ! -e /var/lib/arbor-observability/grafana-secret-key")
  '';
}
