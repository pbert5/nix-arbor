{ lib, pkgs }:
let
  render = import ../../apps/media/compose.nix;
  settings = import ../../apps/media/settings.nix;
  ports = import ../../apps/media/ports.nix;
  grants = import ../../apps/media/grants.nix;
  images = builtins.fromJSON (builtins.readFile ../../apps/media/images.json);
  expected = builtins.attrNames (removeAttrs images [ "gluetun" ]);
  check =
    downloads: privateDownloads:
    let
      inherit
        (render {
          settings = settings // {
            inherit downloads privateDownloads;
          };
        })
        services
        ;
      valid =
        name:
        let
          app = services.${name};
          private = name == "whisparr";
          online = if private then privateDownloads else downloads;
          gateway = if private then "gluetun-private" else "gluetun";
        in
        app.image == images.${name}
        && !(app ? ports || app ? networks || app ? devices || app ? cap_add || app ? privileged)
        && lib.all (
          v:
          v.bind.create_host_path == false
          && (
            (name == "recyclarr" && v.source == "/var/lib/arbor-media/recyclarr-secrets" && v.read_only)
            || lib.hasPrefix "${settings.state}/" v.source
            || lib.hasPrefix "${settings.data}/${if private then "private" else "public"}" v.source
          )
        ) app.volumes
        && (
          if online then
            app.network_mode == "service:${gateway}"
            && app.restart == "no"
            && app.depends_on.${gateway}.condition == "service_healthy"
            && services.${gateway}.environment.FIREWALL == "on"
            && services.${gateway}.image == images.gluetun
          else
            app.network_mode == "none" && !(app ? depends_on)
        );
    in
    (services ? gluetun) == downloads
    && (services ? gluetun-private) == privateDownloads
    && lib.all valid expected;
in
assert lib.all (ref: builtins.match ".+@sha256:[a-f0-9]{64}" ref != null) (
  builtins.attrValues images
);
assert builtins.length expected == 17;
assert builtins.attrNames ports == builtins.attrNames grants;
assert lib.allUnique (builtins.attrValues ports);
assert
  builtins.attrNames (
    removeAttrs images [
      "gluetun"
      "kometa"
    ]
  ) == builtins.attrNames grants;
assert
  grants.whisparr == "whisparr" && lib.count (x: x == "whisparr") (builtins.attrValues grants) == 1;
assert check false false && check true false && check false true && check true true;
pkgs.runCommand "arbor-media" { } ''
  for script in ${../../apps/media}/{arbor-app,init-recyclarr,release,verify}; do
    ${pkgs.bash}/bin/bash -n "$script"
  done
  touch "$out"
''
