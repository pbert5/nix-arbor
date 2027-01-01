{
  pkgs,
  grafana,
  host,
  registry,
  webSSO ? false,
}:
let
  inherit (registry) pages;
  html = pkgs.replaceVars ./index.html {
    inherit host;
    inherit (pages) registry coordination;
    dashboard = registry.path;
  };
in
import ../grafana-pages.nix {
  inherit grafana webSSO html;
  inherit (registry) uid;
  name = "registry";
  access = "/arbor/access";
  pagePaths = [
    pages.registry
    pages.coordination
  ];
  scriptPath = "/arbor/status.js";
  script = ./status.js;
}
