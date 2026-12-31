{
  config,
  lib,
  ...
}:
let
  loopback = "127.0.0.1";
  httpPort = 9480;
  sshPort = 9482;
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
        };
        repository.DEFAULT_PRIVATE = "private";
      };
    };
    environment.systemPackages = [ config.services.gitea.package ];
  };
}
