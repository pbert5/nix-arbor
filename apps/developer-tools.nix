{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.arbor.apps;
  loopback = "127.0.0.1";
  giteaPort = 9480;
  jenkinsPort = 9481;
  giteaSshPort = 9482;
in
{
  options.arbor.apps = {
    gitea.enable = lib.mkEnableOption "private Gitea on R640";
    jenkins.enable = lib.mkEnableOption "private Jenkins on R640";
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.gitea.enable {
      services.gitea = {
        enable = true;
        lfs.enable = true;
        settings = {
          server = {
            HTTP_ADDR = loopback;
            HTTP_PORT = giteaPort;
            ROOT_URL = "http://${loopback}:${toString giteaPort}/";
            LANDING_PAGE = "login";
            START_SSH_SERVER = true;
            SSH_LISTEN_HOST = loopback;
            SSH_LISTEN_PORT = giteaSshPort;
            SSH_PORT = giteaSshPort;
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
    })

    (lib.mkIf cfg.jenkins.enable {
      services.jenkins = {
        enable = true;
        listenAddress = loopback;
        port = jenkinsPort;
        packages = [ pkgs.git ];
        # Inbound agents can use WebSocket over the same loopback HTTP listener.
        extraJavaOptions = [
          "-Djenkins.model.Jenkins.slaveAgentPort=-1"
          "-Djenkins.model.Jenkins.slaveAgentPortEnforce=true"
        ];
      };
    })
  ];
}
