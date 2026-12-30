{
  lib,
  address,
  remote,
}:
let
  systemctl = pkgs: lib.getExe' pkgs.systemd "systemctl";
  active = pkgs: unit: "${systemctl pkgs} --quiet is-active ${unit} || exit 1";
  nft = pkgs: lib.getExe pkgs.nftables;
  hasDropRule = pkgs: table: ''
    set -o pipefail
    ${nft pkgs} -j list chain inet ${table} ingress |
      ${lib.getExe pkgs.jq} -e 'any(.nftables[].rule?.expr[]?; has("drop"))' >/dev/null || exit 1
  '';
  recentOneshot =
    unit: hours:
    { pkgs, ... }:
    ''
      ${active pkgs "${unit}.timer"}
      properties="$(
        ${systemctl pkgs} show ${unit}.service \
          -p LoadState -p ActiveState -p Result -p ExecMainExitTimestampMonotonic
      )" || exit 2
      while IFS='=' read -r name value; do
        case "$name" in
          LoadState) load="$value" ;;
          ActiveState) state="$value" ;;
          Result) result="$value" ;;
          ExecMainExitTimestampMonotonic) finished="$value" ;;
        esac
      done <<< "$properties"
      [[ "$load" == loaded ]] || exit 1
      # While a scan or update is running, systemd resets its previous result.
      [[ "$state" == inactive || "$state" == failed ]] || exit 2
      [[ -n "$result" ]] || exit 2
      [[ "$result" == success ]] || exit 1
      [[ "$finished" =~ ^[1-9][0-9]*$ ]] || exit 2
      read -r uptime _ </proc/uptime || exit 2
      age=$(( ''${uptime%%.*} - finished / 1000000 ))
      (( age >= 0 )) || exit 2
      (( age <= ${toString (hours * 3600)} ))
    '';
in
{
  host-firewall = { config, pkgs, ... }: ''
    ${active pkgs "firewall.service"}
    ${lib.getExe' config.networking.firewall.package "iptables"} -C INPUT -j nixos-fw || exit 1
    ${lib.optionalString config.networking.enableIPv6 ''
      ${lib.getExe' config.networking.firewall.package "ip6tables"} -C INPUT -j nixos-fw || exit 1
    ''}
  '';
  arbor-ingress-guard = { pkgs, ... }: hasDropRule pkgs "arbor_services";
  tailscale = { pkgs, ... }: ''
    ${active pkgs "tailscaled.service"}
    address="$(
      ${lib.getExe' pkgs.iproute2 "ip"} -4 -o address show dev tailscale0 to ${address}/32
    )" || exit 1
    [[ -n "$address" ]]
  '';
  ssh-key-only = { config, pkgs, ... }: ''
    ${active pkgs "sshd.service"}
    settings="$(
      ${lib.getExe' config.services.openssh.package "sshd"} -T -f /etc/ssh/sshd_config
    )" || exit 2
    grep=${lib.getExe pkgs.gnugrep}
    "$grep" -Fxq 'pubkeyauthentication yes' <<< "$settings" &&
      "$grep" -Fxq 'passwordauthentication no' <<< "$settings" &&
      "$grep" -Fxq 'kbdinteractiveauthentication no' <<< "$settings" &&
      "$grep" -Exq 'permitrootlogin (prohibit-password|without-password|no)' <<< "$settings"
  '';
  fail2ban-sshd = { config, pkgs, ... }: ''
    ${active pkgs "fail2ban.service"}
      ${lib.getExe' config.services.fail2ban.package "fail2ban-client"} status sshd || exit 1
  '';
  crowdsec = { config, pkgs, ... }: ''
    ${active pkgs "crowdsec.service"}
    ${lib.getExe pkgs.curl} -fsS --max-time 3 --output /dev/null \
      http://127.0.0.1:${toString config.services.crowdsec.settings.config.prometheus.listen_port}/metrics || exit 1
  '';
  clamav-update = recentOneshot "clamav-freshclam" 4;
  clamav-staging-scan = recentOneshot "clamav-staging-scan" 36;
}
// lib.optionalAttrs remote {
  node-exporter-ingress-guard = { pkgs, ... }: ''
    ${active pkgs "arbor-node-exporter-firewall.service"}
    ${hasDropRule pkgs "arbor_node_exporter"}
  '';
}
