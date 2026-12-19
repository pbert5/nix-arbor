{ inputs, lib, ... }:
let
  registry = inputs.arbor-registry;
  manager = inputs.arbor-manager;
  # Keep older published inputs usable during component-first publication.
  ready =
    registry.nixosModules ? bao-local
    && builtins.pathExists (registry.outPath + "/modules/delivery.nix")
    && builtins.pathExists (manager.outPath + "/tests/fixtures/installed-runtime-v1.json");
  profile =
    { pkgs, ... }:
    let
      packages = registry.packages.${pkgs.stdenv.hostPlatform.system};
    in
    {
      imports = [
        (import ./profiles/bao-local.nix { inherit inputs; })
        registry.nixosModules.service-contract
        (registry.outPath + "/modules/delivery.nix")
        (import ./arbor-installed-tools.nix { inherit manager; })
      ];
      cluster.registry.runtime = {
        enable = true;
        runtimePackage = packages.default;
        transportPackage = packages.arbor-registry-transport;
      };
      cluster.baoDelivery.enable = true;
      arbor.installedTools = {
        enable = true;
        revision = lib.mkDefault (inputs.self.rev or inputs.self.dirtyRev or "local");
      };
    };
in
{
  flake.nixosModules = lib.optionalAttrs ready { arborBaoDelivery = profile; };
  perSystem = { pkgs, system, ... }: {
    checks = lib.optionalAttrs (ready && system == "x86_64-linux") {
      arbor-offline = import ../tests/arbor-offline {
        inherit
          pkgs
          manager
          registry
          profile
          ;
      };
    };
  };
}
