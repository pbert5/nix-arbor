{ lib, ... }:
{
  imports = [
    ../../services/participant.nix
    ../../../apps/hydrus
  ];
  arbor.apps = {
    gitea.enable = true;
    jenkins.enable = true;
  };
  arbor.services.depotProtection.enable = true;
  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];
  boot.loader.systemd-boot.enable = true;
  boot.loader.systemd-boot.configurationLimit = 10;
  boot.loader.efi.canTouchEfiVariables = lib.mkDefault true;
  services.lvm.enable = false;
}
