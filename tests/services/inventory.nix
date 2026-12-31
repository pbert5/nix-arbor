{ lib }:
let
  inventory = import ../../config/services/inventory.nix;
  compile = inventory: import ../../config/services/snapshot.nix { inherit lib inventory; };
  snapshot = compile inventory;
  change = override: compile (lib.recursiveUpdate inventory { services.romm = override; });
  fails = value: !(builtins.tryEval (builtins.deepSeq value true)).success;
in
assert builtins.attrNames snapshot.homepages == [ "r640-0" ];
assert snapshot.records."arbor.home.arpa" == [ snapshot.hosts.r640-0 ];
assert snapshot.records."home.arbor.home.arpa" == [ snapshot.hosts.r640-0 ];
assert snapshot.records."t320-0.arbor.home.arpa" == [ snapshot.hosts.t320-0 ];
assert snapshot.records."romm.arbor.home.arpa" == [ snapshot.hosts.t320-0 ];
assert fails (compile (inventory // { homepageHost = "missing"; }));
assert snapshot.services.romm.url == "http://romm.arbor.home.arpa";
assert snapshot.services.launcher.fqdn == null;
assert snapshot.services.launcher.directUrl == "http://100.110.27.100:19095";
assert snapshot.services.depot.project == snapshot.services.munda.project;
assert fails (change {
  port = 19096;
});
assert fails (change {
  port = 443;
  enable = false;
});
assert fails (change {
  dns.label = "home";
});
assert fails (change {
  dns.label = "depot";
});
assert fails (change {
  dns.label = "t320-0";
});
assert fails (change {
  host = "missing";
});
assert fails (change {
  networks = [ "publicYggPeering" ];
});
assert fails (compile (lib.recursiveUpdate inventory { services.depot.networks = [ "lan" ]; }));
assert !((change { enable = false; }).services ? romm);
assert !((change { networks = [ "lan" ]; }).records ? "romm.arbor.home.arpa");
assert !((change { dns.enable = false; }).records ? "romm.arbor.home.arpa");
assert (change { proxy.enable = false; }).services.romm.url == "http://romm.arbor.home.arpa:8095";
true
