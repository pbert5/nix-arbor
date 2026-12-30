{
  description = "Composable NixOS host metrics, HTTP probes and alerts";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { nixpkgs, ... }:
    {
      lib.dashboards = import ./dashboard-catalog.nix;

      nixosModules = {
        default = {
          imports = [
            ./node.nix
            ./central.nix
          ];
        };
        node = ./node.nix;
        central = ./central.nix;
      };

      checks.x86_64-linux.vm = nixpkgs.legacyPackages.x86_64-linux.testers.runNixOSTest (
        import ./tests/vm.nix
      );
    };
}
