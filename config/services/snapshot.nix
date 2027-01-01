# Compile a static inventory into a network-specific, credential-free snapshot.
{
  lib,
  inventory,
  secure ? false,
  homepageOnly ? false,
  network ? "tailscale",
  mediaNames ? [ ],
}:
let
  inherit (lib)
    types
    mkOption
    mapAttrs
    mapAttrsToList
    filterAttrs
    ;
  scheme = if secure then "https" else "http";
  label = types.strMatching "[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?";
  port = types.addCheck types.port (p: p > 0);
  option = type: default: mkOption { inherit type default; };
  service = { name, ... }: {
    options = {
      enable = lib.mkEnableOption "service";
      project = option label name;
      host = mkOption { type = types.enum (builtins.attrNames inventory.hosts); };
      port = mkOption { type = port; };
      protocol = option (types.enum [
        "http"
        "https"
      ]) "http";
      networks = option (types.listOf (
        types.enum [
          "tailscale"
          "lan"
          "privateYgg"
        ]
      )) [ ];
      direct = lib.mkEnableOption "direct access";
      upstream = option (types.strMatching "[a-zA-Z0-9.-]+") "127.0.0.1";
      healthPath = option (types.strMatching "/[^[:space:]]*") "/";
      dns.enable = lib.mkEnableOption "DNS";
      dns.label = option label name;
      proxy = {
        enable = lib.mkEnableOption "reverse proxy";
        hostLabel = option (types.nullOr label) null;
        port = option (types.nullOr port) null;
        websockets = lib.mkEnableOption "WebSockets";
        uploadMiB = option types.ints.positive 512;
        timeoutSeconds = option types.ints.positive 3600;
      };
      homepage = {
        enable = lib.mkEnableOption "dashboard listing";
        name = option types.nonEmptyStr name;
        group = option types.nonEmptyStr "Services";
        icon = option types.nonEmptyStr "mdi-application";
        description = option types.str "";
      };
    };
  };
  schema = {
    options = {
      services = mkOption { type = types.attrsOf (types.submodule service); };
      infrastructure = mkOption { type = types.attrsOf port; };
      homepageHost = mkOption { type = types.nonEmptyStr; };
      ttl = mkOption { type = types.ints.positive; };
      zone = mkOption { type = types.strMatching "[a-z0-9.-]+"; };
      hosts = mkOption { type = types.attrsOf (types.attrsOf types.nonEmptyStr); };
    };
  };
  cfg =
    (lib.evalModules {
      modules = [
        schema
        { config = inventory; }
      ];
    }).config;
  inherit (cfg)
    zone
    services
    infrastructure
    ttl
    ;
  octet = "([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])";
  hosts = mapAttrs (_: addresses: addresses.${network}) cfg.hosts;
  names = builtins.attrNames;
  values = builtins.attrValues;
  labels = [ "home" ] ++ mediaNames ++ names hosts ++ mapAttrsToList (_: s: s.dns.label) services;
  dedicatedProxies = filterAttrs (_: s: s.proxy.enable && s.proxy.port != null) services;
  ports =
    infrastructure
    // mapAttrs (_: s: s.port) services
    // lib.mapAttrs' (name: s: lib.nameValuePair "${name}-ingress" s.proxy.port) dedicatedProxies;
  eligible = filterAttrs (_: s: s.enable && builtins.elem network s.networks) services;
  published = mapAttrs (
    name: s:
    let
      appScheme = if homepageOnly && name != "auth" then "http" else scheme;
      fqdn = "${s.dns.label}.${zone}";
      proxyHost = "${if s.proxy.hostLabel == null then s.dns.label else s.proxy.hostLabel}.${zone}";
      proxyPort = lib.optionalString (s.proxy.port != null) ":${toString s.proxy.port}";
      endpoint = address: "${s.protocol}://${address}:${toString s.port}";
      directUrl = endpoint hosts.${s.host};
      url =
        if s.dns.enable && s.proxy.enable then
          "${appScheme}://${proxyHost}${proxyPort}"
        else if s.dns.enable then
          endpoint fqdn
        else
          directUrl;
    in
    s
    // {
      inherit name url;
      appScheme = if homepageOnly && name != "auth" then "http" else scheme;
      fqdn = if s.dns.enable then fqdn else null;
      proxyHost = if s.proxy.enable then proxyHost else null;
      directUrl = if s.direct then directUrl else null;
      healthUrl =
        (
          if s.direct then
            directUrl
          else if s.proxy.enable then
            url
          else
            "${appScheme}://${fqdn}"
        )
        + s.healthPath;
      upstreamUrl = endpoint s.upstream;
    }
  ) eligible;
  homepages = mapAttrs (host: _: {
    fqdn = "${host}.${zone}";
    url = "${scheme}://${host}.${zone}";
  }) (filterAttrs (name: _: name == cfg.homepageHost) hosts);
  records = {
    ${zone} = [ hosts.${cfg.homepageHost} ];
    "home.${zone}" = [ hosts.${cfg.homepageHost} ];
  }
  // lib.genAttrs (map (name: "${name}.${zone}") mediaNames) (_: [ hosts.t320-0 ])
  // lib.mapAttrs' (host: ip: lib.nameValuePair "${host}.${zone}" [ ip ]) hosts
  // lib.mapAttrs' (_: s: lib.nameValuePair s.fqdn [ hosts.${s.host} ]) (
    filterAttrs (_: s: s.dns.enable) published
  );
  valid = condition: message: if condition then true else throw "Arbor services: ${message}";
in
assert valid (lib.all label.check (
  labels ++ names services ++ lib.splitString "." zone
)) "invalid DNS label";
assert valid (lib.allUnique labels) "duplicate DNS name";
assert valid (
  lib.allUnique (names infrastructure ++ names services) && lib.allUnique (values ports)
) "duplicate port reservation";
assert valid (hosts ? ${cfg.homepageHost}) "unknown Homepage host";
assert valid (lib.all
  (
    s:
    s.proxy.hostLabel == null
    || (s.proxy.port != null && (records.${s.proxyHost} or null) == [ hosts.${s.host} ])
  )
  (values published)
) "alternate ingress hostname must resolve to the service host and have a dedicated port";
assert valid (lib.allUnique (values hosts)) "duplicate host address";
assert valid (
  network != "tailscale"
  || lib.all (
    ip: builtins.match "100\\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\\.${octet}\\.${octet}" ip != null
  ) (values hosts)
) "expected Tailscale IPv4 addresses";
assert valid (lib.all (s: !(s.homepage.enable && !s.direct && !(s.proxy.enable && s.dns.enable))) (
  values services
)) "dashboard entry lacks a usable link";
assert valid (lib.all (
  s: s.project != "warhammer" || (s.networks == [ "tailscale" ] && s.upstream == "127.0.0.1")
) (values services)) "Warhammer requires Tailscale and loopback upstreams";
builtins.deepSeq cfg {
  inherit
    zone
    ttl
    hosts
    network
    ports
    infrastructure
    records
    homepages
    ;
  services = published;
}
