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
  registryPkgs = registry.inputs.nixpkgs.legacyPackages.x86_64-linux;
  replayPython = registryPkgs.python3.withPackages (ps: [ ps.pynacl ]);
  replay = pkgs.writeShellScriptBin "replay-after-restore" ''
    export PYTHONPATH=${registry.packages.x86_64-linux.default}/${registryPkgs.python3.sitePackages}
    exec ${replayPython}/bin/python -B ${./replay.py}
  '';
  auth = "${pkgs.python3}/bin/python3 ${./auth.py}";
  node = peer: {
    imports = [ profile ];
    arbor.installedTools.inventory = pkgs.lib.genAttrs [ "alpha" "beta" "gamma" ] (_: {
      system = "x86_64-linux";
    });
    system.stateVersion = "25.05";
    virtualisation.memorySize = 2048;
    networking.firewall.allowedTCPPorts = [
      4600
      4601
    ];
    environment.systemPackages = [
      pkgs.jq
      replay
      terminal
      pkgs.age
    ];
    systemd.services.arbor-registry-transport.serviceConfig.EnvironmentFile = "-/var/lib/test-route";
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
    security.sudo.extraConfig = ''
      Defaults passprompt="[arbor-test] Password: "
    '';
    users.users.viewer.isNormalUser = true;
    users.users.operator = {
      isNormalUser = true;
      extraGroups = [ "arbor-operators" ];
    };
    environment.etc."installed-closure".source = "${
      pkgs.closureInfo {
        rootPaths = [
          manager.packages.x86_64-linux.default
          registry.packages.x86_64-linux.default
          registry.packages.x86_64-linux.arbor-registry-transport
        ];
      }
    }/store-paths";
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
    omega = { lib, ... }: {
      system.stateVersion = "25.05";
      virtualisation.vlans = lib.mkForce [ ];
      virtualisation.qemu.options = [ "-nic none" ];
      environment.systemPackages = [
        pkgs.age
        pkgs.jq
      ];
      environment.etc."restore.sh".source = ./restore.sh;
    };
    alpha =
      let
        guarded = {
          unitConfig.ConditionPathExists = "!/var/lib/recovery-pending";
        };
      in
      {
        imports = [ (node "beta") ];
        systemd.services = pkgs.lib.genAttrs [
          "arbor-registry"
          "arbor-registry-transport"
          "arbor-bao-refresh"
          "auth"
        ] (_: guarded);
        systemd.sockets.arbor-bao-delivery = guarded;
        systemd.timers.arbor-bao-refresh = guarded;
        systemd.timers.arbor-runtime-status = guarded;
      };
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
