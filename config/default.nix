{ inputs, ... }:
let
  networkPolicy = import ./networks.nix;
  serviceSnapshot = import ./services/snapshot.nix {
    inherit (inputs.nixpkgs) lib;
    inventory = import ./services/inventory.nix;
  };
  observability = import ./services/observability.nix {
    inherit (inputs.nixpkgs) lib;
    inherit (machines) machines;
    snapshot = serviceSnapshot;
    component = inputs.arbor-observability;
  };
  sshAgent = import ./modules/ssh-agent.nix;
  r640Users = import ./users;
  r640Env = import ./env.nix;
  vscodeRemoteModule = import ./modules/vscode-remote.nix;
  vscodeRemote = [ vscodeRemoteModule ];
  serverTools =
    { pkgs, ... }:
    {
      environment.systemPackages = with pkgs; [
        git
        gh
        curl
        wget
        devcontainer
        jq
        yq-go
        ripgrep
        fd
        fzf
        tmux
        btop
        vim
        neovim
        rsync
        openssh
        nixfmt
        nil
        nix-tree
        nh
        tailscale
        zfs
        inputs.codex-nixpkgs.legacyPackages.${pkgs.stdenv.hostPlatform.system}.codex
        inputs.codex-switch.packages.${pkgs.stdenv.hostPlatform.system}.codex-switch
        (import ../modules/rtk.nix {
          inherit inputs;
          system = pkgs.stdenv.hostPlatform.system;
        })
      ];
    };
  desktop = [
    (import ./access/madeline.nix)
    (import ./access/extra-keys.nix)
    networkPolicy
    inputs.home-manager.nixosModules.home-manager
    inputs.sops-nix.nixosModules.sops
    inputs.tilingDesktop.nixosModules.default
    inputs.ashes-desktop-apps.nixosModules.default
    sshAgent
    (import ./access/module.nix)
    r640Env
    (
      { config, pkgs, ... }:
      {
        nix.settings.experimental-features = [
          "nix-command"
          "flakes"
        ];
        nixpkgs.config.allowUnfree = true;
        system.stateVersion = "26.05";
        services.openssh.enable = true;
        services.openssh.settings = {
          PasswordAuthentication = false;
          KbdInteractiveAuthentication = false;
          PermitRootLogin = "prohibit-password";
        };
        users.users.ash = {
          isNormalUser = true;
          description = "Ash";
          extraGroups = [
            "networkmanager"
            "wheel"
          ];
        };
        home-manager.useGlobalPkgs = true;
        home-manager.useUserPackages = true;
        home-manager.users.madeline.home.packages = [
          inputs.codex-nixpkgs.legacyPackages.${pkgs.stdenv.hostPlatform.system}.codex
          inputs.codex-switch.packages.${pkgs.stdenv.hostPlatform.system}.codex-switch
        ];
        home-manager.users.ash = {
          imports = [
            inputs.ashzsh.homeModules.default
            ../modules/fastfetch-arbor.nix
            inputs.tilingDesktop.homeModules.hyprland
            inputs.ashes-desktop-apps.homeModules.default
          ];
          home.stateVersion = "26.05";
          home.username = "ash";
          home.homeDirectory = "/home/ash";
          ashesDesktopApps = {
            enable = true;
            sets = [ "desktop.core" ];
          };
          programs.ssh = {
            enable = true;
            enableDefaultConfig = false;
            settings = import ./modules/ssh-settings.nix config.arbor.environment.public.sshHosts;
          };
        };

        # The r640 machine identity is a narrowly scoped public grant.  The
        # matching private identity remains runtime-only on the source host.
        arbor.access.authorizedKeySets = [ "r640EvolverDeployer" ];
        users.users.ash.openssh.authorizedKeys.keys = (import ./access).r640EvolverDeployerKeys;
      }
    )
  ];
  server = [
    (import ./access/madeline.nix)
    (import ./access/extra-keys.nix)
    networkPolicy
    inputs.home-manager.nixosModules.home-manager
    {
      nix.settings.experimental-features = [
        "nix-command"
        "flakes"
      ];
      system.stateVersion = "26.05";
      services.openssh.enable = true;
      services.openssh.settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "prohibit-password";
      };
      home-manager.useGlobalPkgs = true;
      home-manager.useUserPackages = true;
    }
  ];
  r640 = [
    (import ./access/module.nix)
    {
      arbor.access.authorizedKeySets = [
        "operator"
        "deployment"
      ];
    }
    inputs.sops-nix.nixosModules.sops
    sshAgent
    { virtualisation.docker.enable = true; }
    r640Users
    r640Env
    vscodeRemoteModule
    serverTools
    (import ./machines/r640-0/storage.nix)
    (import ./machines/r640-0/management.nix)
    ../apps/authentik/developer-apps.nix
    ../apps/gitea/gitea.nix
    ../apps/jenkins/jenkins.nix
  ];
  arborParticipant = [
    ../apps/registry-admin
    inputs.arbor-registry.nixosModules.default
    # The Bao profile supplies its matching service contract exactly once.
    ({ machine, ... }: {
      imports = [
        (
          if machine.name == "r640-0" && inputs.self.nixosModules ? arborBaoDelivery then
            ../modules/profiles/r640-bao.nix
          else
            inputs.arbor-registry.nixosModules.service-contract
        )
      ];
    })
    (
      { lib, ... }:
      {
        cluster.registry.enable = true;
        cluster.registry.runtime = {
          enable = true;
          stateDirectory = "arbor-registry-canary-v1";
          transportStateDirectory = "arbor-registry-transport-canary-v1";
          bootstrapAuthoritiesFile = "/var/lib/arbor-registry-canary-v1/bootstrap-authorities.json";
          transportRealmId = "nix-arbor-live-v1";
          transportProtocolEpoch = 1;
          transportListen = [ ];
          transportBootstrapPeers = [ ];
        };

        # The pinned status probe exposes the socket token in its process arguments.
        systemd.services.arbor-runtime-status = {
          enable = false;
          wantedBy = lib.mkForce [ ];
        };
        systemd.timers.arbor-runtime-status = {
          enable = false;
          wantedBy = lib.mkForce [ ];
        };
      }
    )
  ];
  privateYggParticipant = [
    inputs.yggdrasil-private.nixosModules.default
    (
      { config, pkgs, ... }:
      {
        # The provider module stays dormant until it can consume runtime enrollment.
        _module.args = {
          hostName = config.networking.hostName;
          hostInventory.dendrites = [ "network/yggdrasil-private" ];
          site.networks.privateYggdrasil.networkManager = {
            enable = true;
            package = inputs.arbor-network-manager.packages.${pkgs.stdenv.hostPlatform.system}.default;
            socket = "/run/arbor/ygg-provider.sock";
          };
        };
      }
    )
  ];
  machines = inputs.arbor-manager.lib.mkMachines {
    inherit inputs;
    machinesPath = ./machines;
    extraModules = [
      ./modules/shell-tools.nix
      ./modules/crowdsec.nix
      ./modules/security-audits.nix
      { time.timeZone = "America/Chicago"; }
      ({ config, pkgs, ... }: {
        environment.systemPackages = [
          pkgs.git-annex
          pkgs.vulnix
        ];
        services.clamav.updater.enable = true;
        systemd.tmpfiles.rules = [ "d /var/lib/download-staging 0755 root root - -" ];
        systemd.services.clamav-staging-scan = {
          description = "Scan download staging with ClamAV";
          after = [ "clamav-freshclam.service" ];
          requires = [ "clamav-freshclam.service" ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${pkgs.util-linux}/bin/unshare --mount --propagation private ${pkgs.writeShellScript "clamav-staging-scan" ''
              set -eu
              ${pkgs.util-linux}/bin/findmnt --raw --noheadings --output TARGET > "$RUNTIME_DIRECTORY/mounts"
              if ${pkgs.gnugrep}/bin/grep -Eq '^/var/lib/download-staging(/|$)' "$RUNTIME_DIRECTORY/mounts"; then
                echo "Refusing to scan mounted content under download staging" >&2
                exit 1
              fi
              exec ${pkgs.clamav}/bin/clamscan --recursive --infected --cross-fs=no --follow-dir-symlinks=0 --follow-file-symlinks=0 /var/lib/download-staging
            ''}";
            RuntimeDirectory = "clamav-staging-scan";
            Nice = 15;
            IOSchedulingClass = "idle";
          };
        };
        systemd.timers.clamav-staging-scan = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = "*-*-* 03:30:00";
            Persistent = true;
            RandomizedDelaySec = "45m";
          };
        };
        services.fail2ban.enable = config.services.openssh.enable;
      })
    ];
    profiles = {
      cli = [ serverTools ];
      inherit (observability) observabilityCentral observabilityNode;
      inherit
        arborParticipant
        desktop
        privateYggParticipant
        server
        r640
        vscodeRemote
        ;
    };
  };
in
{
  flake.lib.serviceInventory = machines.configurations.r640-0.config.arbor.services.snapshot;
  flake.nixosConfigurations = machines.configurations // {
    # Temporary test-only output for the captured eVolver generation 10 baseline.
    # See docs/registry-canary.md for mandatory access and state preflight.
    eVolver-registry-canary = machines.configurations.eVolver.extendModules {
      modules = [
        ({ lib, pkgs, ... }: {
          users.users.madeline.openssh.authorizedKeys.keys = lib.mkForce [ ];
          home-manager.users.madeline = lib.mkForce {
            home.username = "madeline";
            home.homeDirectory = "/home/madeline";
            home.stateVersion = "26.05";
          };
          systemd.services.home-manager-madeline = {
            restartIfChanged = false;
            serviceConfig.ExecStart = lib.mkForce "${pkgs.coreutils}/bin/true";
          };
        })
      ];
    };
  };
}
