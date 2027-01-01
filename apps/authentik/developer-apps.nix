{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.arbor;
  identity = cfg.services.identity;
  clients =
    lib.optionalAttrs cfg.apps.gitea.enable {
      gitea = "http://127.0.0.1:9480/user/oauth2/Authentik/callback";
    }
    // lib.optionalAttrs cfg.apps.jenkins.enable {
      jenkins = "http://127.0.0.1:9481/securityRealm/finishLogin";
    };
  worker = pkgs.writeText "arbor-developer-apps-authentik.py" (
    builtins.readFile ./claims.py + "\n" + builtins.readFile ./developer-apps.py
  );
  bootstrap = "arbor-authentik-homepage.service";
in
{
  config = lib.mkIf (clients != { }) {
    assertions = [
      {
        assertion = identity.enable && identity.webSSO && !identity.homepageOnly;
        message = "The R640 developer apps require the Arbor Authentik web gateway.";
      }
    ];

    networking.hosts = lib.mkIf (!identity.grafanaOIDC) {
      ${cfg.services.snapshot.hosts.r640-0} = [ cfg.services.snapshot.services.auth.fqdn ];
    };

    systemd.services.arbor-developer-app-identities = {
      description = "Prepare Authentik grants for the R640 developer apps";
      requires = [ bootstrap ];
      after = [
        bootstrap
        "nginx.service"
      ];
      environment.ARBOR_DEVELOPER_APPS = builtins.toJSON clients;
      path = with pkgs; [
        coreutils
        diffutils
        docker
        gnused
        jq
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        StateDirectory = "arbor-developer-app-identities";
        StateDirectoryMode = "0700";
        UMask = "0077";
        ExecStart = "${pkgs.bash}/bin/bash ${./stage-developer-apps.sh} ${worker}";
      };
    };
  };
}
