{
  inputs,
  lib,
  pkgs,
  ...
}:
{
  users.users.natalie = {
    isNormalUser = true;
    description = "Natalie (guest)";
    shell = pkgs.zsh;
    linger = true;
    openssh.authorizedKeys.keyFiles = [ ./natalie.pub ];
  };

  home-manager.users.natalie = {
    imports = [
      inputs.ashzsh.homeModules.default
      ../../../modules/fastfetch-arbor.nix
    ];
    home.stateVersion = "26.05";
    home.packages = [ pkgs.git-annex ];
    home.sessionVariables.DOCKER_HOST = "unix://$XDG_RUNTIME_DIR/docker.sock";
    programs.git.enable = true;
  };

  virtualisation.docker.rootless = {
    enable = true;
    setSocketVariable = false;
  };
  systemd.user.services.docker.unitConfig.ConditionUser = lib.mkForce "natalie";
  services.openssh.settings.LogLevel = "VERBOSE";
}
