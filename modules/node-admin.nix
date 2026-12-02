{ managerInput, baoPackages }:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    mkEnableOption
    mkIf
    mkOption
    types
    ;
  cfg = config.services.arbor-node-admin;
  id = types.strMatching "[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}";
  segment = "[A-Za-z0-9][A-Za-z0-9_.-]{0,127}";
  path = types.strMatching "${segment}(/${segment})*";
  runtimePath = types.strMatching "/run/${segment}(/${segment})+";
  socket = mkOption { type = runtimePath; };
  peerUid = mkOption { type = types.ints.unsigned; };
  bao = cfg.standaloneOpenBao;
  baoBinary = "${baoPackages.${pkgs.stdenv.hostPlatform.system}.openbao}/bin/bao";
  service = types.submodule { options = { inherit socket peerUid; }; };
  bindings = lib.mapAttrsToList (
    name: value: lib.filterAttrs (_: v: v != null) (value // { id = name; })
  ) cfg.bindings;
  publicProfile = lib.filterAttrs (_: value: value != null) {
    inherit (cfg) deploymentPlan sessionOverride;
    version = 1;
    inherit (cfg) nodeId namespace realm;
    inherit bindings;
    providers = lib.genAttrs cfg.providers (_: { });
    services =
      cfg.services
      // lib.optionalAttrs bao.enable {
        openbao = {
          socket = "/run/arbor-node-openbao/api.sock";
          peerUid = bao.uid;
          authorityFile = "/run/arbor-node-admin/authority.json";
        };
      };
  };
  serverConfig = pkgs.writeText "arbor-node-openbao.hcl" ''
    api_addr = "http://127.0.0.1:8200"
    cluster_addr = "https://127.0.0.1:8201"
    storage "raft" {
      path = "/var/lib/arbor-node-openbao"
      node_id = "${cfg.nodeId}"
    }
    # Raft needs a cluster listener. Both TCP sockets exist only in this unit's private network namespace.
    listener "tcp" {
      address = "127.0.0.1:8200"
      cluster_address = "127.0.0.1:8201"
      tls_disable = true
    }
    listener "unix" {
      address = "/run/arbor-node-openbao/api.sock"
      socket_mode = "0660"
      socket_user = "arbor-node-openbao"
      socket_group = "arbor-node-openbao"
      tls_disable = true
    }
  '';
in
{
  options.services.arbor-node-admin = {
    enable = mkEnableOption "the on-node Arbor Manager terminal";
    package = mkOption {
      type = types.package;
      default = managerInput.packages.${pkgs.stdenv.hostPlatform.system}.arbor-manager;
    };
    nodeId = mkOption {
      type = id;
      default = config.networking.hostName;
    };
    namespace = mkOption {
      type = types.strMatching "|${segment}(/${segment})*";
      default = "";
    };
    realm = mkOption {
      type = id;
      default = config.networking.hostName;
    };
    deploymentPlan = mkOption {
      type = types.nullOr runtimePath;
      default = null;
      description = "Root-owned local deployment snapshot for plan inspection.";
    };
    sessionOverride = mkOption {
      type = types.nullOr runtimePath;
      default = null;
      description = "Private local Manager override document.";
    };
    services = mkOption {
      type = types.attrsOf service;
      default = { };
      description = "Explicit local Registry, Network Manager or Yggdrasil operator sockets and their service UIDs.";
    };
    providers = mkOption {
      type = types.listOf id;
      default = [ ];
    };
    bindings = mkOption {
      default = { };
      description = "Authorized public KV v2 references and optional local delivery evidence.";
      type = types.attrsOf (
        types.submodule {
          options = {
            consumer = mkOption { type = id; };
            mount = mkOption { type = path; };
            path = mkOption { type = path; };
            field = mkOption { type = types.strMatching segment; };
            providerReceipt = mkOption {
              type = types.nullOr runtimePath;
              default = null;
            };
            consumerReceipt = mkOption {
              type = types.nullOr runtimePath;
              default = null;
            };
            providerUid = mkOption {
              type = types.ints.unsigned;
              default = 0;
            };
            consumerUid = mkOption {
              type = types.ints.unsigned;
              default = 0;
            };
          };
        }
      );
    };
    standaloneOpenBao = {
      enable = mkEnableOption "a dedicated OpenBao Raft server with a local Unix operator socket";
      uid = mkOption {
        type = types.ints.positive;
        description = "Reserved static UID of this node's dedicated OpenBao service user.";
      };
    };
  };
  config = mkIf cfg.enable (
    lib.mkMerge [
      {
        assertions = [
          {
            assertion = (managerInput.lib.nodeAdminProfileVersion or 0) == 1;
            message = "The selected arbor-manager flake must support v1 live node administration.";
          }
          {
            assertion = lib.all (
              name:
              lib.elem name [
                "registry"
                "registry-maintenance"
                "network"
                "yggdrasil"
                "custody"
              ]
            ) (lib.attrNames cfg.services);
            message = "arbor-node-admin accepts only named local component services.";
          }
          {
            assertion = lib.all (name: builtins.match "[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}" name != null) (
              lib.attrNames cfg.bindings
            );
            message = "arbor-node-admin requires public binding identifiers.";
          }
        ];
        environment.systemPackages = [ cfg.package ];
        environment.etc."arbor-manager/node-admin.json" = {
          text = builtins.toJSON publicProfile;
          mode = "0444";
        };
      }
      (mkIf bao.enable {
        users.groups.arbor-node-openbao = { };
        users.users.arbor-node-openbao = {
          inherit (bao) uid;
          isSystemUser = true;
          group = "arbor-node-openbao";
        };
        systemd = {
          tmpfiles.rules = [
            "d /run/arbor-node-admin 0755 root root -"
            "d /var/lib/arbor-node-custody 0700 root root -"
          ];
          services.arbor-node-openbao = {
            description = "Standalone node OpenBao with an isolated Raft transport";
            wantedBy = [ "multi-user.target" ];
            serviceConfig = {
              User = "arbor-node-openbao";
              Group = "arbor-node-openbao";
              RuntimeDirectory = "arbor-node-openbao";
              RuntimeDirectoryMode = "0755";
              StateDirectory = "arbor-node-openbao";
              StateDirectoryMode = "0700";
              UMask = "0077";
              PrivateNetwork = true;
              RestrictAddressFamilies = [
                "AF_UNIX"
                "AF_INET"
                "AF_INET6"
              ];
              ProtectSystem = "strict";
              ProtectHome = true;
              NoNewPrivileges = true;
              ExecStart = "${baoBinary} server -config ${serverConfig}";
              Restart = "on-failure";
            };
          };
          services.arbor-node-authority = {
            description = "Observe this node's OpenBao custody and local Raft member";
            after = [ "arbor-node-openbao.service" ];
            serviceConfig = {
              Type = "oneshot";
              ExecStart = "${pkgs.python3}/bin/python3 ${./node-admin-authority.py} ${cfg.nodeId} ${toString bao.uid} ${pkgs.util-linux}/bin/findmnt ${baoBinary} ${serverConfig} ${pkgs.systemd}/bin/systemctl";
              ProtectSystem = "strict";
              ReadWritePaths = [ "/run/arbor-node-admin" ];
              ProtectHome = true;
              NoNewPrivileges = true;
              RestrictAddressFamilies = [ "AF_UNIX" ];
            };
          };
          timers.arbor-node-authority = {
            wantedBy = [ "timers.target" ];
            timerConfig = {
              OnBootSec = "2s";
              OnUnitInactiveSec = "5s";
              AccuracySec = "1s";
            };
          };
        };
      })
    ]
  );
}
