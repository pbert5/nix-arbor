{
  config,
  inputs,
  lib,
  ...
}:
{
  imports = [
    ../../services/participant.nix
    ../../access/module.nix
    ../../env.nix
    ../../users/default.nix
    inputs.sops-nix.nixosModules.sops
    ./storage.nix
    ../../../apps/media/sockets.nix
    ../../../apps/romm/romm.nix
    ./natalie.nix
    ./annex-tools.nix
  ];
  arbor.services.identity.rommOIDC = lib.mkDefault (
    config.arbor.services.identity.enable
    && config.arbor.services.identity.webSSO
    && !config.arbor.services.identity.homepageOnly
  );
  # Preserve persisted service defaults from the original host.
  system.stateVersion = lib.mkForce "25.11";
  home-manager.users.ash.home.stateVersion = lib.mkForce "25.11";
  home-manager.users.ash.programs.zsh.shellAliases = {
    th = "$HOME/tape-helper";
    TH = "$HOME/tape-helper";
  };
  home-manager.users.ash.programs.zsh.initContent = lib.mkAfter ''
    if [[ -r "''${TAPE_REPO:-$HOME/documents/tape}/tools/th-completion.zsh" ]]; then
      source "''${TAPE_REPO:-$HOME/documents/tape}/tools/th-completion.zsh"
    fi
  '';
  home-manager.users.madeline.home.stateVersion = lib.mkForce "25.11";
  arbor.access.authorizedKeySets = [
    "operator"
    "deployment"
    "r640EvolverDeployer"
  ];
  users.users.root.openssh.authorizedKeys.keys = (import ../../access).r640EvolverDeployerKeys;
  boot.loader.grub.enable = lib.mkForce false;
  boot.loader.systemd-boot.enable = true;
  boot.loader.systemd-boot.configurationLimit = 10;
  # Preserve the fallback EFI boot path without writing the full NVRAM store.
  # The deployment guide contradicts the old override's `true`; see README.
  boot.loader.efi.canTouchEfiVariables = false;
  networking.networkmanager.enable = true;
  services.tailscale.enable = true;
  services.tailscale.extraSetFlags = [ "--accept-dns=false" ];
  virtualisation.docker.enable = true;
  home-manager.backupFileExtension = "nix-arbor-backup";
  home-manager.users.ash.programs.btop.settings.disks_filter = lib.mkForce "/ /boot /big /fast";
  # Avoid opening tape contents just by highlighting an entry in Yazi.
  home-manager.users.ash.xdg.configFile."yazi/yazi.toml".text = ''
    [[plugin.prepend_previewers]]
    url = "/home/ash/tape-mounts/**"
    run = "noop"

    [[plugin.prepend_preloaders]]
    url = "/home/ash/tape-mounts/**"
    run = "noop"
  '';
  systemd.services.NetworkManager-wait-online.enable = lib.mkForce false;
}
