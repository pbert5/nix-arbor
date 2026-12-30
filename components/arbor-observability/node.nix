{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.arbor.observability.node;
  inherit (lib)
    mkEnableOption
    mkIf
    mkOption
    types
    ;
  remote = cfg.remote;
  exporter = "prometheus-node-exporter";
  firewall = "arbor-node-exporter-firewall";
  port = toString cfg.port;
  nft = lib.getExe pkgs.nftables;
  tailAddress = types.strMatching "100\\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])(\\.([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])){2}";
  rules = pkgs.writeText "arbor-node-exporter.nft" ''
    destroy table inet arbor_node_exporter
    table inet arbor_node_exporter {
      chain ingress {
        type filter hook prerouting priority raw; policy accept;
        ip daddr ${remote.address} tcp dport ${port} iifname "tailscale0" ip saddr ${remote.collectorAddress} return
        ip daddr ${remote.address} tcp dport ${port} counter drop
      }
    }
  '';
in
{
  imports = [ ./security-node.nix ];

  options.arbor.observability.node = {
    enable = mkEnableOption "Arbor node metrics";
    port = mkOption {
      type = types.port;
      default = 9100;
      description = "Node Exporter HTTP port.";
    };
    remote = mkOption {
      default = null;
      description = "Expose metrics to one peer via Tailscale. Null binds the exporter to loopback.";
      type = types.nullOr (
        types.submodule {
          options = {
            address = mkOption {
              type = tailAddress;
              description = "Monitored node's Tailscale IPv4 address.";
            };
            collectorAddress = mkOption {
              type = tailAddress;
              description = "Central Prometheus node's Tailscale IPv4 address.";
            };
          };
        }
      );
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.port > 0;
        message = "Arbor Node Exporter requires a nonzero port.";
      }
      {
        assertion =
          remote == null || (config.networking.firewall.enable && remote.address != remote.collectorAddress);
        message = "Remote Arbor node metrics require a firewall and distinct node and collector addresses.";
      }
      {
        assertion =
          remote == null || !config.networking.nftables.enable || !config.networking.nftables.flushRuleset;
        message = "Remote Arbor node metrics require networking.nftables.flushRuleset to be false on nftables hosts.";
      }
    ];

    services.prometheus.exporters.node = {
      enable = true;
      inherit (cfg) port;
      listenAddress = if remote == null then "127.0.0.1" else remote.address;
      openFirewall = false;
    };

    networking.firewall.interfaces.tailscale0.allowedTCPPorts = mkIf (remote != null) [ cfg.port ];

    systemd.services = mkIf (remote != null) {
      ${firewall} = {
        description = "Restrict Arbor node metrics before Tailscale and container firewall rules";
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${nft} -f ${rules}";
          ExecStop = "${nft} destroy table inet arbor_node_exporter";
        };
      };
      ${exporter} = {
        after = [
          "${firewall}.service"
          "tailscaled.service"
        ];
        bindsTo = [ "${firewall}.service" ];
        partOf = [ "${firewall}.service" ];
        # The address can arrive after boot or after tailscaled is restarted.
        startLimitIntervalSec = 0;
        serviceConfig.RestartSec = "10s";
      };
    };
  };
}
