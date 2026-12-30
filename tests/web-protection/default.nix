{ pkgs }:
let
  observe = import ../../config/services/depot-protection.nix { inherit pkgs; };
  block = import ../../config/services/depot-protection.nix {
    inherit pkgs;
    enforce = true;
  };
in
pkgs.runCommand "arbor-web-protection"
  {
    nativeBuildInputs = [
      pkgs.python3
      observe.nginx
    ];
  }
  ''
    python3 ${./check.py} ${observe.conf} ${block.conf}
    touch "$out"
  ''
