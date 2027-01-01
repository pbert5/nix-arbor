{ config, ... }:
let
  grafana = config.arbor.services.snapshot.services.grafana;
  path = "/arbor/treemap";
in
{
  arbor.observability.central.grafana.storageTreemap = path;
  services.nginx.virtualHosts.${grafana.proxyHost}.locations = import ../grafana-pages.nix {
    inherit grafana;
    webSSO = with config.arbor.services.identity; enable && !homepageOnly && webSSO;
    uid = "arbor-disks";
    name = "treemap";
    access = "/arbor/treemap-access";
    pagePaths = [ path ];
    html = ./index.html;
    scriptPath = "/arbor/treemap.js";
    script = ./treemap.js;
  };
}
