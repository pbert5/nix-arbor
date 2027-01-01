{
  host,
  lib,
  pkgs,
}:
let
  withApps =
    gitea: jenkins:
    (host.extendModules {
      modules = [
        {
          arbor.apps.gitea.enable = lib.mkForce gitea;
          arbor.apps.jenkins.enable = lib.mkForce jenkins;
        }
      ];
    }).config;
  neither = withApps false false;
  giteaOnly = withApps true false;
  jenkinsOnly = withApps false true;
  both = withApps true true;
  gitea = host.config.services.gitea;
  jenkins = host.config.services.jenkins;
  firewall = host.config.networking.firewall;
  appPorts = [
    gitea.settings.server.HTTP_PORT
    jenkins.port
    gitea.settings.server.SSH_LISTEN_PORT
  ];
  portsClosed =
    rules:
    lib.all (
      port:
      !(lib.elem port rules.allowedTCPPorts)
      && !(lib.any (range: range.from <= port && port <= range.to) rules.allowedTCPPortRanges)
    ) appPorts;
in
assert !(neither.services.gitea.enable || neither.services.jenkins.enable);
assert giteaOnly.services.gitea.enable && !giteaOnly.services.jenkins.enable;
assert jenkinsOnly.services.jenkins.enable && !jenkinsOnly.services.gitea.enable;
assert both.services.gitea.enable && both.services.jenkins.enable;
assert gitea.enable && jenkins.enable;
assert gitea.settings.server.HTTP_ADDR == "127.0.0.1";
assert gitea.settings.server.ROOT_URL == "http://127.0.0.1:9480/";
assert gitea.settings.server.LANDING_PAGE == "login";
assert gitea.settings.server.HTTP_PORT == 9480;
assert gitea.settings.server.START_SSH_SERVER && !gitea.settings.server.DISABLE_SSH;
assert gitea.settings.server.SSH_LISTEN_HOST == "127.0.0.1";
assert gitea.settings.server.SSH_LISTEN_PORT == 9482;
assert gitea.settings.server.SSH_PORT == 9482;
assert gitea.settings.service.DISABLE_REGISTRATION && gitea.settings.service.REQUIRE_SIGNIN_VIEW;
assert !gitea.settings.service.ENABLE_PASSWORD_SIGNIN_FORM;
assert !gitea.settings.service.ENABLE_BASIC_AUTHENTICATION;
assert gitea.settings.oauth2_client.ENABLE_AUTO_REGISTRATION;
assert gitea.settings.oauth2_client.ACCOUNT_LINKING == "disabled";
assert gitea.settings.repository.DEFAULT_PRIVATE == "private";
assert jenkins.listenAddress == "127.0.0.1" && jenkins.port == 9481;
assert lib.elem "-Djenkins.model.Jenkins.slaveAgentPort=-1" jenkins.extraJavaOptions;
assert lib.elem "-Djenkins.model.Jenkins.slaveAgentPortEnforce=true" jenkins.extraJavaOptions;
assert lib.elem "-Djenkins.install.runSetupWizard=false" jenkins.extraJavaOptions;
assert jenkins.extraGroups == [ ];
assert lib.all
  (
    name:
    lib.elem "arbor-developer-app-identities.service" host.config.systemd.services.${name}.requires
  )
  [
    "gitea"
    "jenkins"
  ];
assert
  builtins.fromJSON host.config.systemd.services.arbor-developer-app-identities.environment.ARBOR_DEVELOPER_APPS
  == {
    gitea = "http://127.0.0.1:9480/user/oauth2/Authentik/callback";
    jenkins = "http://127.0.0.1:9481/securityRealm/finishLogin";
  };
assert portsClosed firewall && lib.all portsClosed (lib.attrValues firewall.interfaces);
pkgs.runCommand "arbor-developer-apps" { } ''
  ${pkgs.python3}/bin/python3 -I ${./developer-gitea.py} ${../../apps/gitea/stage-oidc.py}
  touch "$out"
''
