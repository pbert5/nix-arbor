{
  config,
  lib,
  pkgs,
  ...
}:
{
  # Replace the pinned AshZsh alias so the executable receives subcommands.
  programs.zsh.shellAliases.mox = lib.mkForce "command mox";

  home.packages = [
    (pkgs.writeShellApplication {
      name = "mox";
      runtimeInputs = [ config.programs.tmux.package ];
      text = lib.removePrefix "#!/usr/bin/env bash\nset -euo pipefail\n" (builtins.readFile ../tools/mox);
    })
  ];
}
