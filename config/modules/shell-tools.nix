{ pkgs, ... }:
{
  environment.systemPackages = [
    pkgs.yazi
    pkgs.mc
  ];
}
