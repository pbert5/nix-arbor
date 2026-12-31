# Run before Docker/Podman DNAT, which can bypass INPUT. Identity mode
# also blocks retired direct listeners on every external interface, including LAN.
{
  lib,
  tcp,
  udp,
  blocked ? [ ],
}:
let
  ports = list: lib.concatMapStringsSep ", " toString list;
  drop =
    protocol: list:
    lib.optionalString (list != [ ]) ''
      ip daddr { 100.64.0.0/10, 127.0.0.0/8 } ${protocol} dport { ${ports list} } counter drop
      ip6 daddr { fd7a:115c:a1e0::/48, ::1 } ${protocol} dport { ${ports list} } counter drop
    '';
in
''
  destroy table inet arbor_services
  table inet arbor_services {
    chain ingress {
      type filter hook prerouting priority raw; policy accept;
      ${lib.optionalString (
        blocked != [ ]
      ) "iifname != \"lo\" fib daddr type local tcp dport { ${ports blocked} } counter drop"}
      iifname { "lo", "tailscale0" } return
      fib daddr type != local return
      ${drop "tcp" tcp}
      ${drop "udp" udp}
    }
  }
''
