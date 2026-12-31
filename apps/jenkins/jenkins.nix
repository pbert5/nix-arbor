{
  config,
  lib,
  pkgs,
  ...
}:
{
  options.arbor.apps.jenkins.enable = lib.mkEnableOption "private Jenkins on R640";

  config = lib.mkIf config.arbor.apps.jenkins.enable {
    services.jenkins = {
      enable = true;
      listenAddress = "127.0.0.1";
      port = 9481;
      packages = [ pkgs.git ];
      # Inbound agents can use WebSocket over the same loopback HTTP listener.
      extraJavaOptions = [
        "-Djenkins.model.Jenkins.slaveAgentPort=-1"
        "-Djenkins.model.Jenkins.slaveAgentPortEnforce=true"
      ];
    };
  };
}
