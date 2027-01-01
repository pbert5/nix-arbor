{ lib, ... }:
{
  nix.enable = false;
  networking.useDHCP = false;
  virtualisation = {
    vlans = [ 1 ];
    # Keep only the test driver's VDE device. Remove QEMU user-mode NAT,
    # host gateway, DNS proxy and port forwarding before guest startup.
    qemu.networkingOptions = lib.mkForce [ ];
    restrictNetwork = true;
    memorySize = lib.mkDefault 768;
  };
}
