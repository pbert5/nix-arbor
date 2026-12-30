{
  system = "x86_64-linux";
  hostname = "t320-0";
  profiles = [
    "server"
    "observabilityNode"
    "cli"
    "vscodeRemote"
  ];
  hardware.snapshot = {
    format = "arbor/hardware";
    version = 1;
    facts = {
      bootMode = "uefi";
      bootFilesystem = "vfat";
      cpu = "intel-xeon-e5-2470-v2";
      product = "Dell PowerEdge T320";
      rootFilesystem = "ext4";
    };
  };
  metadata.migration = {
    source = "references/flake-devbox/config/hosts.json";
    disposition = "migrated-machine";
  };
}
