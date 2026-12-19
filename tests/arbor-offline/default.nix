{
  pkgs,
  manager,
  registry,
  profile,
}:
let
  mailbox = registry.inputs.nixpkgs.legacyPackages.x86_64-linux.python3.withPackages (ps: [
    ps.magic-wormhole-mailbox-server
  ]);
  terminal = manager.inputs.nixpkgs.legacyPackages.x86_64-linux.python3.withPackages (ps: [
    ps.pyte
  ]);
  auth = "${pkgs.python3}/bin/python3 ${./auth.py}";
  node = peer: {
    imports = [ profile ];
    system.stateVersion = "25.05";
    virtualisation.memorySize = 2048;
    networking.firewall.allowedTCPPorts = [
      4600
      4601
    ];
    environment.systemPackages = [
      pkgs.jq
      terminal
      pkgs.age
    ];
    cluster.registry.runtime = {
      transportRealmId = "test";
      pairingRelayUrl = "ws://192.168.1.3:4000/v1";
      syncInterval = 2;
      syncMaxBackoff = 4;
    };
    cluster.baoLocal.slots = [ "demo" ];
    cluster.baoDelivery = {
      slots.demo = peer;
      notifySlots = [ "demo" ];
      issuer = pkgs.writeShellScript "issue" "exec ${auth} issue localhost \"$@\"";
      clockWitness = "/run/trusted-time";
    };
    systemd.services.auth = {
      wantedBy = [ "multi-user.target" ];
      serviceConfig.ExecStart = "${auth} server";
    };
    systemd.services.demo = {
      unitConfig.StartLimitIntervalSec = 0;
      serviceConfig = {
        DynamicUser = true;
        Type = "notify";
        NotifyAccess = "all";
      };
      script = ''
        test ! -e /run/fail
        ${auth} consume ${peer}
        ${pkgs.systemd}/bin/systemd-notify --ready
        exec sleep infinity
      '';
    };
    security.sudo.extraConfig = ''Defaults passprompt="[arbor-test] Password: "'';
    users.users.viewer.isNormalUser = true;
    users.users.operator = {
      isNormalUser = true;
      extraGroups = [ "arbor-operators" ];
    };
    environment.etc."audit.py".source = ./audit.py;
    systemd.services.test-operator = {
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        UMask = "0077";
      };
      script = ''
        head -c 24 /dev/urandom | base64 > /run/test-operator
        { printf "operator:"; cat /run/test-operator; } | ${pkgs.shadow}/bin/chpasswd
        chown operator /run/test-operator
      '';
    };
    environment.etc."rpc.py".source = registry.outPath + "/tests/delivery-rpc.py";
    environment.etc."pty-test.py".source = ./pty-test.py;
    environment.etc."restore.sh".source = ./restore.sh;
  };
in
pkgs.testers.runNixOSTest {
  name = "arbor-offline";
  defaults = import ./offline.nix;
  nodes = {
    alpha = node "beta";
    beta = {
      imports = [ (node "alpha") ];
      networking.firewall.allowedTCPPorts = [ 4011 ];
    };
    gamma = {
      imports = [ (node "alpha") ];
      networking.firewall.allowedTCPPorts = [ 4000 ];
      systemd.services.mailbox = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${mailbox}/bin/python -m twisted wormhole-mailbox --port tcp:4000:interface=0.0.0.0";
      };
    };
  };
  testScript =
    builtins.readFile ./pair.py
    + builtins.readFile ./restore.py
    + "\nstart_all()\n"
    + builtins.readFile ./preflight.py
    + builtins.readFile ./lifecycle.py;
}
