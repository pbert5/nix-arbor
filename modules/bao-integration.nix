{ inputs, lib, ... }:
let
  registry = inputs.arbor-registry;
  manager = inputs.arbor-manager;
  # Keep older published inputs usable during component-first publication.
  ready =
    registry.nixosModules ? bao-local
    && builtins.pathExists (registry.outPath + "/modules/delivery.nix")
    && builtins.pathExists (manager.outPath + "/bin/arbor_manager_runtime.py");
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
        inventory = lib.mkDefault (
          lib.mapAttrs (name: _: {
            inherit (import (../config/machines + "/${name}")) system;
          }) (lib.filterAttrs (_: type: type == "directory") (builtins.readDir ../config/machines))
        );
        revision = lib.mkDefault (inputs.self.rev or inputs.self.dirtyRev or "local");
      };
    };
in
{
  flake.nixosModules = lib.optionalAttrs ready { arborBaoDelivery = profile; };
  perSystem = { pkgs, system, ... }: {
    checks = lib.optionalAttrs (ready && system == "x86_64-linux") {
      arbor-registry-admin =
        pkgs.runCommand "arbor-registry-admin"
          {
            nativeBuildInputs = [ (pkgs.python3.withPackages (p: [ p.pynacl ])) ];
            PYTHONPATH =
              inputs.self.nixosConfigurations.r640-0.config.systemd.services.arbor-registry.environment.PYTHONPATH;
          }
          ''
            cd ${../apps/registry-admin}
            python3 -B -m unittest -v test_broker test_server
            touch "$out"
          '';
      arbor-registry-web = import ../tests/registry-admin { inherit pkgs inputs; };
      arbor-r640-bao = import ../tests/arbor-offline/r640.nix { inherit pkgs inputs; };
      arbor-installed-tuis = import ../tests/arbor-tuis { inherit pkgs manager; };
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
