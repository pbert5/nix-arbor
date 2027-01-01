{
  config,
  lib,
  pkgs,
  ...
}:
let
  loopback = "127.0.0.1";
  httpPort = 9480;
  sshPort = 9482;
  issuer = "${config.arbor.services.snapshot.services.auth.url}/application/o/gitea/";
in
{
  options.arbor.apps.gitea.enable = lib.mkEnableOption "private Gitea on R640";

  config = lib.mkIf config.arbor.apps.gitea.enable {
    services.gitea = {
      enable = true;
      lfs.enable = true;
      settings = {
        server = {
          HTTP_ADDR = loopback;
          HTTP_PORT = httpPort;
          ROOT_URL = "http://${loopback}:${toString httpPort}/";
          LANDING_PAGE = "login";
          START_SSH_SERVER = true;
          SSH_LISTEN_HOST = loopback;
          SSH_LISTEN_PORT = sshPort;
          SSH_PORT = sshPort;
          SSH_CREATE_AUTHORIZED_KEYS_FILE = false;
        };
        service = {
          DISABLE_REGISTRATION = true;
          REQUIRE_SIGNIN_VIEW = true;
          ENABLE_BASIC_AUTHENTICATION = false;
          ENABLE_PASSWORD_SIGNIN_FORM = false;
          ENABLE_PASSKEY_AUTHENTICATION = false;
        };
        openid.ENABLE_OPENID_SIGNIN = false;
        oauth2_client = {
          ENABLE_AUTO_REGISTRATION = true;
          ACCOUNT_LINKING = "disabled";
          USERNAME = "preferred_username";
        };
        repository.DEFAULT_PRIVATE = "private";
      };
    };
    systemd.services.gitea = {
      requires = [ "arbor-developer-app-identities.service" ];
      after = [ "arbor-developer-app-identities.service" ];
      environment.SSL_CERT_DIR = "/run/arbor-gitea-ca:/etc/ssl/certs";
      serviceConfig = {
        BindReadOnlyPaths = [ "/var/lib/arbor-identity/ca.pem:/run/arbor-gitea-ca/ca.pem" ];
        LoadCredential = [
          "oidc-secret:/var/lib/arbor-developer-app-identities/gitea-secret"
          "oidc-owner:/var/lib/arbor-developer-app-identities/gitea-owner"
        ];
      };
      preStart = lib.mkAfter ''
        ${pkgs.python3}/bin/python3 -I ${./stage-oidc.py} \
          ${lib.escapeShellArg config.services.gitea.database.path} \
          ${lib.escapeShellArg issuer}
      '';
    };
    environment.systemPackages = [ config.services.gitea.package ];
  };
}
