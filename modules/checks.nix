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
        arbor-security-metrics = import ../tests/observability/securitydata.nix { inherit pkgs; };
        arbor-registry-metrics = pkgs.runCommand "arbor-registry-metrics-test" { } ''
          ${pkgs.python3}/bin/python3 -I ${../tests/observability/registry.py} ${../config/services/registry/collect.py}
          ${pkgs.nodejs}/bin/node ${../tests/observability/registry-ui.cjs} ${../config/services/registry/status.js}
          touch "$out"
        '';
        arbor-appdata = pkgs.runCommand "arbor-appdata-test" { } ''
          ${pkgs.python3}/bin/python3 -I ${../.}/tests/observability/grafana-appdata.py
          touch "$out"
        '';
        arbor-media = import ../tests/services/media.nix { inherit lib pkgs; };
        arbor-services = import ../tests/services { inherit config lib pkgs; };
        arbor-identity = import ../tests/services/identity.nix { inherit config lib pkgs; };
        arbor-identity-resilience = import ../tests/services/identity-resilience.nix {
          inherit config lib pkgs;
        };
        web-protection = import ../tests/web-protection { inherit pkgs; };
        arbor-observability = import ../tests/observability { inherit config lib pkgs; };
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
          { find ${src}/config ${src}/modules ${src}/components ${src}/tests/observability -type f -name '*.nix' -print0; printf '%s\\0' ${src}/flake.nix; } \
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
      }
      // lib.optionalAttrs (system == "x86_64-linux") {
        arbor-developer-apps = import ../tests/services/developer-apps.nix {
          inherit lib pkgs;
          host = config.flake.nixosConfigurations.r640-0;
        };
        arbor-annex-vm = import ../tests/services/annex-vm.nix { inherit pkgs; };
        arbor-observability-vm = inputs.arbor-observability.checks.${system}.vm;
        arbor-crowdsec-vm = import ../tests/observability/crowdsec.nix { inherit pkgs; };
        grafana-credentials-vm = import ../tests/observability/grafana-credentials.nix { inherit pkgs; };
        security-audits-vm = import ../tests/observability/security-audits.nix { inherit pkgs; };
      };
    };
}
