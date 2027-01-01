{ inputs, ... }:
{
  imports = [ inputs.arbor-registry.nixosModules.bao-local ];
  cluster.baoLocal.enable = true;
}
