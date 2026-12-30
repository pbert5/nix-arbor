{ lib, ... }:
{
  imports = [ ../../services/participant.nix ];
  arbor.services.depotProtection.enable = true;
  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];
  boot.loader.systemd-boot.enable = true;
  boot.loader.systemd-boot.configurationLimit = 10;
  boot.loader.efi.canTouchEfiVariables = lib.mkDefault true;
  services.lvm.enable = false;
}
