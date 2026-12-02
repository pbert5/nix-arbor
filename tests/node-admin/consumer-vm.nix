{
  inputs,
  pkgs,
  nodeAdmin,
}:
let
  fixture = "${pkgs.python3}/bin/python3 ${./fixture.py}";
  pythonTty = pkgs.python3.withPackages (ps: [ ps.pyte ]);
  disconnectedWriter = pkgs.writeShellScript "disconnected-writer" "exec ${fixture} disconnect";
  assertVersion = pkgs.writeShellScript "verify-applied-version" ''exec ${fixture} check "$@"'';
  runtime = inputs.arbor-registry.packages.${pkgs.stdenv.hostPlatform.system}.arbor-registry-runtime;
in
pkgs.testers.nixosTest {
  name = "arbor-node-admin-consumer";
  nodes.machine = { ... }: {
    imports = [
      nodeAdmin
      inputs.arbor-registry.nixosModules.vault-runtime
    ];
    networking.hostName = "node-admin-vm";
    virtualisation.memorySize = 1536;
    services.arbor-node-admin = {
      enable = true;
      standaloneOpenBao = {
        enable = true;
        uid = 23001;
      };
      bindings.demo = {
        consumer = "example-api";
        mount = "secret";
        path = "demo";
        field = "password";
        providerReceipt = "/run/arbor-provider-receipts/demo/receipt.json";
        consumerReceipt = "/run/example-api/receipt.json";
        consumerUid = 23002;
      };
    };
    cluster.vault.runtime = {
      enable = true;
      runtimePackage = runtime;
      refreshInterval = 1;
      providers.local.command = [
        (toString (pkgs.writeShellScript "node-admin-read-fixture" "exec ${fixture} provider"))
      ];
      providers.local.authMethod = "unix";
      requirements.password = {
        provider = "local";
        path = "secret/data/demo";
        field = "password";
        credentialName = "password";
      };
      bindings.demo = {
        requirement = "password";
        service = "example-api";
        versionedCredentialName = "versioned";
        receiptGroup = "node-operator";
      };
    };
    users.groups.node-operator = { };
    users.users.node-operator = {
      isSystemUser = true;
      group = "node-operator";
      extraGroups = [ "arbor-node-openbao" ];
    };
    users.groups.example-api = { };
    users.users.example-api = {
      isSystemUser = true;
      uid = 23002;
      group = "example-api";
    };
    systemd.services = {
      node-admin-seed = {
        requires = [ "arbor-node-openbao.service" ];
        after = [
          "arbor-node-openbao.service"
          "systemd-tmpfiles-setup.service"
        ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${fixture} seed";
        };
      };
      arbor-vault-runtime-demo-init = {
        requires = [ "node-admin-seed.service" ];
        after = [ "node-admin-seed.service" ];
      };
      node-admin-verifier = {
        requires = [ "node-admin-seed.service" ];
        after = [ "node-admin-seed.service" ];
        serviceConfig = {
          RuntimeDirectory = "node-admin-verifier";
          ExecStart = "${fixture} verify";
        };
      };
      example-api = {
        wantedBy = [ "multi-user.target" ];
        requires = [ "node-admin-verifier.service" ];
        after = [ "node-admin-verifier.service" ];
        serviceConfig = {
          User = "example-api";
          Group = "example-api";
          Type = "oneshot";
          RemainAfterExit = true;
          RuntimeDirectory = "example-api";
          ExecStart = "${fixture} apply";
        };
      };
    };
  };
  testScript = ''
    from datetime import timedelta
    start_all()
    machine.wait_for_unit("example-api.service")
    machine.wait_until_succeeds("test -f /run/arbor-node-admin/authority.json")
    machine.succeed("${fixture} check 1")
    machine.succeed("stat -c '%a %u %g %n' /run/arbor-node-openbao /run/arbor-node-openbao/api.sock /run/arbor-node-admin/authority.json /etc/arbor-manager/node-admin.json >&2; id node-operator >&2; runuser -u node-operator -- ${pkgs.curl}/bin/curl --unix-socket /run/arbor-node-openbao/api.sock -fsS http://localhost/v1/sys/health >/dev/null")
    machine.succeed("NODE_ADMIN_DISCONNECTED_WRITER=${disconnectedWriter} NODE_ADMIN_FIXTURE_CHECK=${assertVersion} ${pythonTty}/bin/python3 ${./terminal.py}", timeout=timedelta(seconds=180))
  '';
}
