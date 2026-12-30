{
  lib,
  pkgs,
  snapshot,
  host,
}:
let
  inherit (snapshot)
    hosts
    ttl
    zone
    records
    infrastructure
    ;
  fqdn = name: "${name}.${zone}.";
  zoneFile = pkgs.writeText "arbor.zone" ''
    $ORIGIN ${zone}.
    $TTL ${toString ttl}
    @ IN SOA ${fqdn (builtins.head (builtins.attrNames hosts))} hostmaster.${zone}. ( 1 60 60 3600 ${toString ttl} )
    ${lib.concatMapStringsSep "\n" (name: "@ IN NS ${fqdn name}") (builtins.attrNames hosts)}
    ${lib.concatStringsSep "\n" (
      lib.mapAttrsToList (
        name: addresses: lib.concatMapStringsSep "\n" (ip: "${name}. IN A ${ip}") addresses
      ) records
    )}
  '';
in
''
  ${zone}:${toString infrastructure.dns} {
      bind ${hosts.${host}}
      acl {
          allow net 100.64.0.0/10
          block
      }
      file ${zoneFile} {
          reload 0
      }
      errors
  }
''
