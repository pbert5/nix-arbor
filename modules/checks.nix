{
  config,
  inputs,
  lib,
  ...
}:
let
  eVolver = config.flake.nixosConfigurations.eVolver.config;
  packageNames = map (
    package: package.pname or package.name or ""
  ) eVolver.environment.systemPackages;
  requiredPackageNames = [
    "codex"
    "codex-switch"
    "docker-compose"
    "devcontainer"
    "gh"
    "git"
    "nodejs"
    "rtk"
    "uv"
  ];
in
{
  perSystem =
    { pkgs, system, ... }:
    let
      src = ../.;
    in
    {
      checks = {
        ${
          if (inputs.arbor-manager.lib.nodeAdminProfileVersion or 0) == 1 then
            "node-admin-consumer-vm"
          else
            null
        } =
          import ../tests/node-admin/consumer-vm.nix {
            inherit inputs;
            pkgs = inputs.arbor-registry.inputs.nixpkgs.legacyPackages.${system};
            nodeAdmin = config.flake.nixosModules.arborNodeAdmin;
          };
        fastfetch-status =
          pkgs.runCommand "nix-arbor-fastfetch-status"
            {
              nativeBuildInputs = [
                pkgs.bash
                pkgs.coreutils
                pkgs.jq
              ];
            }
            ''
              cd ${src}
              bash tests/fastfetch-status.sh
              touch $out
            '';
        free-rtk = import ./rtk-check.nix {
          inherit
            config
            inputs
            pkgs
            system
            ;
        };
        host-security = import ./security-check.nix { inherit config lib pkgs; };
        evolver-developer-tools =
          assert lib.all (name: lib.elem name packageNames) requiredPackageNames;
          assert eVolver.virtualisation.docker.enable;
          pkgs.runCommand "nix-arbor-evolver-developer-tools" { } ''
            touch $out
          '';

        nixfmt = pkgs.runCommand "nix-arbor-nixfmt" { } ''
          { find ${src}/config ${src}/modules -type f -name '*.nix' -print0; printf '%s\\0' ${src}/flake.nix; } \
            | xargs -0 ${pkgs.nixfmt}/bin/nixfmt --check
          touch $out
        '';

        statix = pkgs.runCommand "nix-arbor-statix" { } ''
          ${pkgs.statix}/bin/statix check ${../modules}
          touch $out
        '';

        deadnix = pkgs.runCommand "nix-arbor-deadnix" { } ''
          ${pkgs.deadnix}/bin/deadnix --fail ${../flake.nix} ${../modules}
          touch $out
        '';
      };
    };
}
