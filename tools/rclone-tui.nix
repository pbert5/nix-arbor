{ pkgs }:
pkgs.writeShellApplication {
  name = "rclone-tui";
  runtimeInputs = [
    pkgs.fzf
    pkgs.rclone
  ];
  text = ''
    exec ${pkgs.python3}/bin/python3 -I ${./rclone-tui.py} "$@"
  '';
}
