{ pkgs, ... }:
{
  environment.systemPackages = [
    pkgs.yazi
    pkgs.mc
    pkgs.rclone
    (import ../../tools/rclone-tui.nix { inherit pkgs; })
  ];
}
