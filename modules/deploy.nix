{ inputs, self, ... }:
let
  node =
    name: hostname: sshUser:
    let
      machine = self.nixosConfigurations.${name};
      system = machine.pkgs.stdenv.hostPlatform.system;
    in
    assert machine.config.networking.hostName == name;
    {
      inherit hostname sshUser;
      interactiveSudo = sshUser != "root";
      remoteBuild = true;
      profiles.system = {
        user = "root";
        path = inputs.deploy-rs.lib.${system}.activate.nixos machine;
      };
    };
in
{
  # Only real machines with an established remote access route.
  flake.deploy.nodes = {
    eVolver = node "eVolver" "root-evolver" "root";
    r640-0 = node "r640-0" "r640-0" "ash";
    t320-0 = node "t320-0" "t320-0" "ash";
  };

  perSystem = { system, ... }: {
    packages.deploy-rs = inputs.deploy-rs.packages.${system}.deploy-rs;
  };
}
