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
    unit: intervalHours: freshnessHours:
    { pkgs, ... }:
    ''
      export LC_ALL=C TZ=UTC
      ${active pkgs "${unit}.timer"}
      date=${lib.getExe' pkgs.coreutils "date"}
      age_at() {
        local observed now
        [[ -n "$1" ]] || return 2
        observed="$("$date" --date="$1" +%s)" || return 2
        now="$("$date" +%s)" || return 2
        age=$(( now - observed ))
        (( age >= 0 )) || return 2
      }
      properties="$(
        ${systemctl pkgs} show ${unit}.service \
          -p LoadState -p ActiveState -p Result -p ExecMainExitTimestamp -p StateChangeTimestamp
      )" || exit 2
      while IFS='=' read -r name value; do
        case "$name" in
          LoadState) load="$value" ;;
          ActiveState) state="$value" ;;
          Result) result="$value" ;;
          ExecMainExitTimestamp) finished="$value" ;;
          StateChangeTimestamp) changed="$value" ;;
        esac
      done <<< "$properties"
      [[ "$load" == loaded ]] || exit 1
      # systemd clears the previous result when a new oneshot starts.
      if [[ "$state" == activating ]]; then
        age_at "$changed" || exit 2
        (( age <= ${toString (intervalHours * 3600)} )) && exit 3
        exit 1
      fi
      [[ "$state" == inactive || "$state" == failed ]] || exit 2
      [[ -n "$result" ]] || exit 2
      [[ "$result" == success ]] || exit 1
      # Long-interval reports survive a reboot, unlike systemd's exit timestamp.
      ${lib.optionalString (lib.hasPrefix "arbor-" unit) ''
        directory=/var/lib/${unit}
        [[ ! -e "$directory/incomplete" ]] || exit 1
        if [[ -f "$directory/report" && -f "$directory/count" ]]; then
          [[ ! -L "$directory/count" ]] || exit 1
          read -r -n 12 count < "$directory/count" || exit 1
          [[ "$count" =~ ^[0-9]{1,10}$ ]] || exit 1
          finished="$("$date" -r "$directory/report" --iso-8601=seconds)" || exit 2
        elif [[ -n "$finished" ]]; then
          exit 1
        fi
      ''}
      if [[ -z "$finished" ]]; then
        enabled="$(${systemctl pkgs} show ${unit}.timer -p ActiveEnterTimestamp --value)" || exit 2
        age_at "$enabled" || exit 2
        (( age <= ${toString (freshnessHours * 3600)} )) && exit 3
        exit 2
      fi
      age_at "$finished" || exit 2
      (( age <= ${toString (freshnessHours * 3600)} ))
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
  auditd = { pkgs, ... }: ''
    ${active pkgs "auditd.service"}
    ${active pkgs "audit-rules-nixos.service"}
    rules="$(${lib.getExe' pkgs.audit "auditctl"} -l)" || exit 2
    for key in arbor-identity arbor-ssh arbor-privilege; do
      [[ "$rules" == *"$key"* ]] || exit 1
    done
  '';
  lynis = recentOneshot "arbor-lynis" 2 (33 * 24);
  vulnix = recentOneshot "arbor-vulnix" 2 (8 * 24);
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
    "$grep" -Fixq 'pubkeyauthentication yes' <<< "$settings" &&
      "$grep" -Fixq 'passwordauthentication no' <<< "$settings" &&
      "$grep" -Fixq 'kbdinteractiveauthentication no' <<< "$settings" &&
      "$grep" -Eixq 'permitrootlogin (prohibit-password|without-password|no)' <<< "$settings"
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
  clamav-update = recentOneshot "clamav-freshclam" 1 4;
  clamav-staging-scan = recentOneshot "clamav-staging-scan" 24 36;
}
// lib.optionalAttrs remote {
  node-exporter-ingress-guard = { pkgs, ... }: ''
    ${active pkgs "arbor-node-exporter-firewall.service"}
    ${hasDropRule pkgs "arbor_node_exporter"}
  '';
}
