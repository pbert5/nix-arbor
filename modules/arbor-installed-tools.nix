{ manager }:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.arbor.installedTools;
  registry = config.cluster.registry.runtime or { };
  registryEnabled = registry.enable or false;
  cli = manager.packages.${pkgs.stdenv.hostPlatform.system}.default;
  installedCommand =
    name: mode:
    pkgs.writeShellApplication {
      inherit name;
      text = ''
        exec ${cli}/bin/arbor-manager tui ${mode} "$@"
      '';
    };
  publicInventory = lib.mapAttrs (
    _: machine:
    builtins.intersectAttrs {
      system = null;
      state = null;
      parents = null;
      children = null;
    } machine
  ) cfg.inventory;
  names = builtins.attrNames publicInventory;
  inventory = manager.lib.snapshot.exportDeployment {
    source = "arbor-installed-inventory";
    plan.snapshot = {
      nodes = publicInventory;
      roots = names;
      selected = names;
      excluded = [ ];
    };
  };
  adapter = "${registry.runtimePackage}/bin/arbor-registry-manager-adapter";
  pinnedAdapter = "${pkgs.coreutils}/bin/env -i LANG=C ${adapter} --config /etc/arbor-registry/config.json";
  authorizedAdapter = pkgs.writeScript "arbor-tui-authorized-adapter" ''
    #!${pkgs.bash}/bin/bash -p
    (( $# == 0 )) || exit 2
    cd /
    ${pinnedAdapter} || exit 70
  '';
  authenticate = pkgs.writeShellScript "arbor-tui-authenticate" ''
    (( $# == 0 )) || exit 2
    exec ${config.security.wrapperDir}/sudo -u arbor-registry -- ${authorizedAdapter}
  '';
  publicAdapter = pkgs.writeShellScript "arbor-tui-public-adapter" ''
    (( $# == 0 )) || exit 2
    cd /
    exec ${pinnedAdapter}
  '';
in
{
  options.arbor.installedTools = {
    enable = lib.mkEnableOption "the offline Arbor administration and Explorer interfaces";
    revision = lib.mkOption {
      type = lib.types.str;
      description = "Revision of the build that supplied the public inventory.";
    };
    inventory = lib.mkOption {
      type = lib.types.attrsOf lib.types.attrs;
      default = {
        ${config.networking.hostName}.system = pkgs.stdenv.hostPlatform.system;
      };
      description = "Static machine records. Explorer receives only platform, state and declared topology.";
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        environment.systemPackages = [
          (installedCommand "arbor-admin" "--admin --installed")
          (installedCommand "arbor-admin-registry" "--admin --installed")
          (installedCommand "arbor-explorer" "--installed")
          (installedCommand "arbor-admin-demo" "--admin --demo")
          (installedCommand "arbor-explorer-demo" "--demo")
        ];
        environment.etc = {
          "arbor/tui/inventory.json".text = inventory;
          "arbor/tui/revision".text = cfg.revision + "\n";
        };
      }
      (lib.mkIf registryEnabled {
        assertions = [
          {
            assertion = config.security.sudo.enable;
            message = "The Arbor installed Admin requires the standard sudo wrapper for the Registry service account.";
          }
        ];
        environment.etc = {
          "arbor/tui/public-adapter".source = publicAdapter;
          "arbor/tui/authenticate".source = authenticate;
        };
        users.groups.arbor-operators = { };
        security.sudo.extraRules = [
          {
            groups = [ "arbor-operators" ];
            runAs = "arbor-registry";
            commands = [
              {
                command = ''${authorizedAdapter} ""'';
                options = [
                  "PASSWD"
                  "NOSETENV"
                  "NOLOG_INPUT"
                  "NOLOG_OUTPUT"
                ];
              }
            ];
          }
        ];
      })
    ]
  );
}
