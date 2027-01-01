{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.jenkins;
  issuer = "${config.arbor.services.snapshot.services.auth.url}/application/o/jenkins/";
  plugins = lib.mapAttrs (_: plugin: pkgs.fetchurl { inherit (plugin) url hash; }) (
    builtins.fromJSON (builtins.readFile ./plugins.json)
  );
  # Groovy hooks normally log exceptions and keep starting. Abort startup
  # instead, including if a required plugin failed to load.
  init = pkgs.writeText "arbor-jenkins-oidc-init.groovy" ''
    try {
      evaluate(new File("${./oidc.groovy}"))
    } catch (Throwable failure) {
      System.err.println("Arbor Jenkins OIDC setup failed: " + failure.class.simpleName)
      Runtime.getRuntime().halt(1)
    }
  '';
in
{
  options.arbor.apps.jenkins.enable = lib.mkEnableOption "private Jenkins on R640";

  config = lib.mkIf config.arbor.apps.jenkins.enable {
    services.jenkins = {
      enable = true;
      listenAddress = "127.0.0.1";
      port = 9481;
      packages = [
        pkgs.git
        pkgs.openssh
      ];
      # Inbound agents can use WebSocket over the same loopback HTTP listener.
      extraJavaOptions = [
        "-Djenkins.model.Jenkins.slaveAgentPort=-1"
        "-Djenkins.model.Jenkins.slaveAgentPortEnforce=true"
        "-Djenkins.install.runSetupWizard=false"
        "-Djavax.net.ssl.trustStore=/run/jenkins/arbor-cacerts"
        "-Djavax.net.ssl.trustStorePassword=changeit"
      ];
    };
    systemd.services.jenkins = {
      requires = [ "arbor-developer-app-identities.service" ];
      after = [ "arbor-developer-app-identities.service" ];
      environment.ARBOR_JENKINS_ISSUER = issuer;
      serviceConfig.LoadCredential = [
        "oidc-secret:/var/lib/arbor-developer-app-identities/jenkins-secret"
        "oidc-owner:/var/lib/arbor-developer-app-identities/jenkins-owner"
        "arbor-ca:/var/lib/arbor-identity/ca.pem"
      ];
      preStart = lib.mkAfter ''
        ${pkgs.bash}/bin/bash ${./stage-oidc.sh} ${./bootstrap.xml} ${cfg.javaPackage}
        install -d -m 0700 "$JENKINS_HOME/plugins" "$JENKINS_HOME/init.groovy.d"
        ${lib.concatStringsSep "\n" (
          lib.mapAttrsToList (
            name: plugin: ''install -m 0600 "${plugin}" "$JENKINS_HOME/plugins/${name}.jpi"''
          ) plugins
        )}
        ln -sfn ${init} "$JENKINS_HOME/init.groovy.d/00-arbor-oidc.groovy"
      '';
    };
  };
}
