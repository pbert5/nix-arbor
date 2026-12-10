ashzsh:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  base = import "${ashzsh}/modules/zsh.nix" { inherit config lib pkgs; };
  zsh = base.programs.zsh;
in
base
// {
  home = base.home // {
    packages = builtins.filter (pkg: pkg != pkgs.carapace) base.home.packages;
  };
  programs.zsh = zsh // {
    autosuggestion.enable = false;
    # Keep ordinary Zsh tab completion; omit the Carapace bridge.
    initContent = lib.concatStringsSep "\n" (
      builtins.filter (
        line: !(lib.hasInfix "CARAPACE_BRIDGES" line || lib.hasInfix "/bin/carapace" line)
      ) (lib.splitString "\n" zsh.initContent)
    );
  };
}
