{
  config,
  pkgs,
  lib,
}:
let
  media = import ../../apps/media/grants.nix;
  mediaNames = builtins.attrNames media;
  mediaConfig =
    host: enabled:
    (config.flake.nixosConfigurations.${host}.extendModules {
      modules = [ { arbor.services.identity.mediaAccess = enabled; } ];
    }).config;
  checkMedia =
    host: enabled: c:
    let
      s = c.arbor.services.snapshot;
      sites = c.services.nginx.virtualHosts;
      mounts = c.virtualisation.oci-containers.containers.arbor-authentik-worker.volumes;
    in
    (host != "r640-0" || (lib.any (lib.hasSuffix ":/blueprints/arbor-media.yaml:ro") mounts) == enabled)
    && lib.all (
      name:
      let
        fqdn = "${name}.${s.zone}";
      in
      (s.records.${fqdn} or null) == (if enabled then [ s.hosts.t320-0 ] else null)
      && (
        if host == "r640-0" then
          (builtins.elem fqdn sites."t320-0.${s.zone}".serverAliases) == enabled
        else
          (sites ? ${fqdn}) == enabled && (c.systemd.sockets ? ${"arbor-media-" + name}) == enabled
      )
    ) mediaNames;
  annexSockets = c: lib.filter (lib.hasPrefix "arbor-annex") (builtins.attrNames c.systemd.sockets);
  stagedLogin =
    host: option:
    (config.flake.nixosConfigurations.${host}.extendModules {
      modules = [ { arbor.services.identity.${option} = true; } ];
    }).config;
  dashboard = config.flake.nixosConfigurations.r640-0.config;
  hydrus = dashboard.virtualisation.oci-containers.containers.arbor-hydrus;
  oauth = dashboard.services.grafana.settings."auth.generic_oauth";
  game = stagedLogin "t320-0" "rommOIDC";
  container = game.virtualisation.oci-containers.containers;
  secure =
    host:
    (config.flake.nixosConfigurations.${host}.extendModules {
      modules = [
        {
          arbor.services.identity = {
            enable = true;
            homepageOnly = false;
            webSSO = false;
          };
        }
      ];
    }).config;
  fixture =
    host:
    let
      c = secure host;
      s = c.arbor.services.snapshot;
      tcp = c.networking.firewall.interfaces.tailscale0.allowedTCPPorts;
    in
    assert annexSockets c == [ ];
    assert builtins.elem 443 tcp;
    assert lib.all (port: !(builtins.elem port tcp)) [
      8095
      9000
      19095
      19096
      19097
      19099
    ];
    assert s.records."auth.arbor.home.arpa" == [ s.hosts.r640-0 ];
    assert lib.all (app: !app.direct && lib.hasPrefix "https://" app.url) (
      builtins.attrValues s.services
    );
    assert
      host != "r640-0"
      || (
        c.virtualisation.oci-containers.containers.arbor-authentik-server.ports == [ "127.0.0.1:9000:9000" ]
        && c.services.grafana.settings.server.root_url == "https://grafana.arbor.home.arpa"
        && lib.all (
          p: p.route == "proxy" && lib.hasPrefix "https://" p.url
        ) c.arbor.observability.central.probes
      );
    assert
      host != "r640-0" || c.systemd.services.homepage-dashboard.environment.HOSTNAME == "127.0.0.1";
    {
      nginx = c.environment.etc."nginx/nginx.conf".source;
      guard = c.environment.etc."arbor/services/ingress.nft".source;
      ip = s.hosts.${host};
    };
  staged = pkgs.writeText "homepage-only.json" (
    builtins.toJSON (
      lib.genAttrs [ "r640-0" "t320-0" ] (
        host:
        let
          c =
            (config.flake.nixosConfigurations.${host}.extendModules {
              modules = [ { arbor.services.identity.homepageOnly = true; } ];
            }).config;
          s = c.arbor.services.snapshot;
        in
        assert c.arbor.services.identity.enable && c.arbor.services.identity.homepageOnly;
        assert builtins.elem 443 c.networking.firewall.interfaces.tailscale0.allowedTCPPorts;
        assert annexSockets c == [ ];
        assert s.services.depot.port == 19096 && s.services.romm.direct;
        assert s.services.auth.url == "https://auth.arbor.home.arpa";
        assert s.services.romm.url == "http://romm.arbor.home.arpa";
        assert !(c.systemd.services ? arbor-depot-key);
        assert host != "t320-0" || (c.systemd.sockets ? romm-direct);
        {
          nginx = c.environment.etc."nginx/nginx.conf".source;
          guard = c.environment.etc."arbor/services/ingress.nft".source;
          ip = s.hosts.${host};
        }
      )
    )
  );
  web = pkgs.writeText "web.json" (
    builtins.toJSON (
      lib.genAttrs [ "r640-0" "t320-0" ] (
        host:
        let
          c = mediaConfig host true;
          s = c.arbor.services.snapshot;
        in
        assert checkMedia host true c;
        assert checkMedia host false (mediaConfig host false);
        assert c.services.homepage-dashboard.enable == (host == "r640-0");
        assert c.services.coredns.enable && c.services.nginx.enable;
        assert c.arbor.services.identity.webSSO && !c.arbor.services.identity.homepageOnly;
        assert
          annexSockets c == (
            if host == "r640-0" then
              [ "arbor-annex-local" ]
            else
              [
                "arbor-annex-big"
                "arbor-annex-fast"
              ]
          );
        assert lib.all (
          unit:
          let
            sock = c.systemd.sockets.${unit}.socketConfig;
            svc = c.systemd.services.${unit}.serviceConfig;
          in
          sock.SocketMode == "0600"
          && sock.SocketUser == c.services.nginx.user
          && svc.PrivateDevices
          && svc.PrivatePIDs
          && svc.NonBlocking
          && svc.ProtectSystem == "strict"
          && svc.RootDirectory == "/run/${unit}-root"
        ) (annexSockets c);
        assert s.services.depot.upstreamUrl == "http://127.0.0.1:19099";
        assert s.infrastructure.depotLegacy == 19096 && !(c.systemd.services ? arbor-depot-key);
        assert lib.all (app: !app.direct && lib.hasPrefix "https://" app.url) (
          builtins.attrValues s.services
        );
        assert !(c.systemd.sockets ? romm-direct);
        assert
          host != "t320-0"
          || (
            c.virtualisation.oci-containers.containers.romm.environment.ROMM_BASE_URL == s.services.romm.url
            && c.virtualisation.oci-containers.containers.romm.environment.OIDC_ENABLED == "true"
            && c.virtualisation.oci-containers.containers.romm.environment.DISABLE_USERPASS_LOGIN == "false"
          );
        {
          inherit media;
          annex = "${c.system.build.arborAnnex}/bin";
          start = ../../config/services/annex-start.sh;
          repos = (import ../../config/services/annex-inventory.nix).${host};
          nginx = c.environment.etc."nginx/nginx.conf".source;
          guard = c.environment.etc."arbor/services/ingress.nft".source;
          ip = s.hosts.${host};
        }
      )
    )
  );
  fixtures = pkgs.writeText "identity.json" (
    builtins.toJSON (lib.genAttrs [ "r640-0" "t320-0" ] fixture)
  );
in
assert dashboard.arbor.services.identity.webSSO && game.arbor.services.identity.webSSO;
assert !(dashboard.systemd.services ? arbor-depot-key);
assert hydrus.ports == [ ] && !(container ? arbor-hydrus);
assert builtins.elem "arbor-hydrus-grants.service"
  dashboard.systemd.services.docker-arbor-hydrus.requires;
assert !((secure "r640-0").virtualisation.oci-containers.containers ? arbor-hydrus);
assert builtins.elem "--mount=type=bind,source=/var/lib/arbor-hydrus/db,target=/opt/hydrus/db"
  hydrus.extraOptions;
assert dashboard.systemd.services.grafana.environment.SSL_CERT_DIR == "/run/arbor-grafana-ca";
assert dashboard.arbor.services.identity.grafanaOIDC;
assert dashboard.systemd.services.arbor-authentik-homepage.serviceConfig.RemainAfterExit;
assert builtins.elem dashboard.system.build.arborEnrollment dashboard.environment.systemPackages;
assert !(game.system.build ? arborEnrollment);
assert builtins.elem "arbor-authentik-homepage.service" dashboard.systemd.services.grafana.after;
assert builtins.elem "arbor-authentik-homepage.service" dashboard.systemd.services.grafana.wants;
assert builtins.elem "arbor-grafana-credentials.service"
  dashboard.systemd.services.arbor-authentik-homepage.after;
assert lib.hasInfix (builtins.unsafeDiscardStringContext (
  toString dashboard.system.build.arborAuthentikBootstrap
)) dashboard.systemd.services.arbor-authentik-homepage.script;
assert oauth.enabled && oauth.validate_id_token && oauth.use_pkce && !oauth.auto_login;
assert oauth.role_attribute_path == "\"arbor_web_admin == `true` && 'GrafanaAdmin' || 'Viewer'\"";
assert oauth.jwk_set_url == "https://auth.arbor.home.arpa/application/o/grafana/jwks/";
assert oauth.client_secret == "$__file{/run/credentials/grafana.service/oidc-secret}";
assert builtins.elem "oidc-secret:/var/lib/arbor-observability/grafana-oidc-secret"
  dashboard.systemd.services.grafana.serviceConfig.LoadCredential;
assert builtins.length dashboard.services.homepage-dashboard.services == 1;
assert lib.all (
  entry:
  let
    card = builtins.head (builtins.attrValues entry);
  in
  !(card ? widget) && lib.hasPrefix "https://auth.arbor.home.arpa/" card.href
) (builtins.head dashboard.services.homepage-dashboard.services).Services;
assert lib.any
  (card: card."My Account".href or null == "https://auth.arbor.home.arpa/if/user/settings")
  (
    lib.concatMap builtins.head (map builtins.attrValues dashboard.services.homepage-dashboard.services)
  );
assert container.romm.environment.OIDC_ENABLED == "true";
assert builtins.elem "/var/lib/romm/secrets/oidc.env" container.romm.environmentFiles;
assert !(builtins.elem "/var/lib/romm/secrets/oidc.env" container.romm-db.environmentFiles);
assert !(game.systemd.sockets ? romm-direct);
assert import ./romm-identity.nix config.flake.nixosConfigurations.t320-0;
pkgs.runCommand "arbor-identity"
  {
    nativeBuildInputs = with pkgs; [
      bash
      openssl
      diffutils
      git
      lsof
      rsync
      nginx
      python3
    ];
  }
  ''
    bash ${../../scripts/arbor-identity-ca} "$PWD/pki" ${lib.escapeShellArgs mediaNames}
    bootstrap() {
      bash ${../../config/services/identity-bootstrap.sh} "$PWD/$1" "$2" "$PWD/pki" ${../../tools/arbor}/trust-ca "$(id -un)"
    }
    bootstrap central r640-0
    bootstrap remote t320-0
    if bash ${../../config/services/identity-bootstrap.sh} "$PWD/remote" t320-0 "$PWD/pki" unused "$(id -un)" missing.arbor.home.arpa; then exit 1; fi
    # Use the service PATH, which contains the renewal tools but no Bash.
    stage_homelable() {
      PATH=${
        lib.makeBinPath (
          with pkgs;
          [
            coreutils
            diffutils
            gnused
            openssl
            systemd
            util-linux
          ]
        )
      } \
        ${pkgs.bash}/bin/bash ${../../apps/homelable/enroll-tls} "$PWD/$1" \
        "$PWD/enrollment-publish" ${../../config/services/identity-renew.sh}
    }
    mkdir app-enrollment enrollment-publish
    cp central/{ca.pem,key.pem} app-enrollment/
    openssl x509 -req -in pki/r640-0/request.pem -CA pki/ca.pem -CAkey pki/signing-key.pem \
      -passin file:pki/signing-password -days 180 -out app-enrollment/fullchain.pem \
      -extfile <(echo 'subjectAltName=DNS:r640-0.arbor.home.arpa')
    stage_homelable app-enrollment
    test -s app-enrollment/homelable-enrollment/request.pem
    test ! -e enrollment-publish/fullchain.pem
    stage_homelable central
    cmp central/fullchain.pem enrollment-publish/fullchain.pem
    test -s central/public/index.html
    test ! -e remote/authentik
    test "$(stat -c %a central/authentik/bootstrap.env)" = 600
    sha256sum central/authentik/*.env central/key.pem > before
    bootstrap central r640-0
    sha256sum --check before
    mv central/authentik/postgres.env saved
    if bootstrap central r640-0; then exit 1; fi
    mv saved central/authentik/postgres.env
    sha256sum --check before
    # Use a synthetic mount point for non-root library validation.
    check_library() {
      bash ${../../apps/hydrus/check-library.sh} "$PWD" "$PWD/library"
    }
    mkdir -p library/client_files
    for db in client{,.master,.mappings,.caches}.db; do echo fixture > "library/$db"; done
    mountpoint() { return 1; }
    export -f mountpoint
    if check_library; then exit 1; fi
    mountpoint() { return 0; }
    check_library
    mv library/client.master.db saved.db
    if check_library; then exit 1; fi
    ln -s ../saved.db library/client.master.db
    if check_library; then exit 1; fi
    unset -f mountpoint
    bash ${./authentik-provision.sh} ${../../apps/authentik/authentik-provision.sh}
    bash ${./authentik-enroll.sh} ${../../apps/authentik/enroll}
    ${
      pkgs.python3.withPackages (ps: [
        ps.pillow
        ps.zxing-cpp
      ])
    }/bin/python3 ${./enrollment-qr.py} ${dashboard.system.build.arborEnrollmentQR}
    bash ${./grafana-stage.sh} ${../../apps/grafana/stage-oidc}
    bash ${./romm-migration.sh} ${../../apps/romm/check-claims}
    python3 ${./hydrui.py} ${../../apps/hydrus/provision.py}
    python3 ${./seed-users.py} ${../../apps/authentik/seed-users.py} ${../../apps/authentik/oidc.py}
    python3 -B ${../../apps/homelable}/test_map.py
    python3 ${./trust-ca.py} ${../../tools/arbor}/trust-ca
    python3 ${./identity.py} ${fixtures}
    python3 ${./identity.py} ${staged} homepage-only
    PYTHONPATH=${../../apps/registry-admin} python3 ${./identity.py} ${web} web
    touch "$out"
  ''
