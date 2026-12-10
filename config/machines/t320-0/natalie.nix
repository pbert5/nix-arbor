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
    disabledModules = [ "${inputs.ashzsh}/modules/zsh.nix" ];
    imports = [
      inputs.ashzsh.homeModules.default
      (import ./natalie-zsh.nix inputs.ashzsh)
      ../../../modules/fastfetch-arbor.nix
    ];
    home.stateVersion = "26.05";
    home.sessionVariables.DOCKER_HOST = "unix://$XDG_RUNTIME_DIR/docker.sock";
    programs.git.enable = true;
    programs.atuin.enable = lib.mkForce false;
    # Trust these Ash-owned shared repositories only for Natalie.
    programs.git.settings.safe.directory = [
      "/big/GameLibrary"
      "/fast/GameLibrary"
    ];
  };

  virtualisation.docker.rootless = {
    enable = true;
    setSocketVariable = false;
  };
  systemd.user.services.docker.unitConfig.ConditionUser = lib.mkForce "natalie";
  services.openssh.settings.LogLevel = "VERBOSE";
}
