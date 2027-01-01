{ lib, pkgs }:
let
  python = pkgs.python3.withPackages (ps: [ ps.pyyaml ]);
  render = import ../../apps/media/compose.nix;
  settings = import ../../apps/media/settings.nix;
  ports = import ../../apps/media/ports.nix;
  grants = import ../../apps/media/grants.nix;
  images = builtins.fromJSON (builtins.readFile ../../apps/media/images.json);
  servicesByImage = images // {
    privatequeue = images.qbittorrent;
  };
  expected = builtins.attrNames (removeAttrs servicesByImage [ "gluetun" ]);
  check =
    downloads: privateDownloads: r640Library:
    let
      inherit
        (render {
          settings = settings // {
            inherit downloads privateDownloads r640Library;
          };
        })
        services
        ;
      valid =
        name:
        let
          app = services.${name};
          private = name == "whisparr" || name == "privatequeue";
          online = if private then privateDownloads else downloads;
          gateway = if private then "gluetun-private" else "gluetun";
        in
        app.image == servicesByImage.${name}
        && !(app ? ports || app ? networks || app ? devices || app ? cap_add || app ? privileged)
        && lib.all (
          v:
          v.bind.create_host_path == false
          && (
            (
              name == "audiobookshelf"
              && v.source == "./bootstrap/abs.cjs"
              && v.target == "/arbor/abs.cjs"
              && v.read_only
            )
            || (name == "recyclarr" && v.source == "/var/lib/arbor-media/recyclarr-secrets" && v.read_only)
            || (
              name == "recyclarr"
              && !online
              && (v.read_only or false)
              && builtins.elem v.source [
                "./recyclarr-guides"
                "./recyclarr-offline.yml"
              ]
            )
            || (r640Library && !private && v.source == "/mnt/arbor-r640-media" && v.target == "/data/r640")
            || lib.hasPrefix "${settings.state}/" v.source
            || lib.hasPrefix "${settings.data}/${if private then "private" else "public"}" v.source
          )
        ) app.volumes
        && (
          if online then
            app.network_mode == "service:${gateway}"
            && app.restart == "no"
            && app.depends_on.${gateway}.condition == "service_healthy"
            && services.${gateway}.environment.FIREWALL_ENABLED_DISABLING_IT_SHOOTS_YOU_IN_YOUR_FOOT == "on"
            && services.${gateway}.image == images.gluetun
          else
            app.network_mode == "none" && !(app ? depends_on)
        );
    in
    (services ? gluetun) == downloads
    && (services ? gluetun-private) == privateDownloads
    && (lib.any (v: v.target == "/data/r640") services.plex.volumes) == r640Library
    && (lib.any (v: v.target == "/arbor-guides") services.recyclarr.volumes) == (!downloads)
    && lib.all valid expected;
in
assert lib.all (ref: builtins.match ".+@sha256:[a-f0-9]{64}" ref != null) (
  builtins.attrValues images
);
assert builtins.length expected == 18;
assert builtins.attrNames ports == builtins.attrNames grants;
assert lib.allUnique (builtins.attrValues ports);
assert
  builtins.attrNames (
    removeAttrs servicesByImage [
      "gluetun"
      "kometa"
    ]
  ) == builtins.attrNames grants;
assert
  (builtins.attrNames (lib.filterAttrs (_: group: group == "whisparr") grants)) == [
    "privatequeue"
    "whisparr"
  ];
assert lib.all
  (
    extra:
    check false false extra && check true false extra && check false true extra && check true true extra
  )
  [
    true
    false
  ];
pkgs.runCommand "arbor-media" { } ''
  for script in ${../../apps/media}/{arbor-app,import,test-import,backup-state,init-recyclarr,switch,authorize-switch,release,verify,test-sockets,queue-init.sh}; do
    ${pkgs.bash}/bin/bash -n "$script"
  done
  PATH=${pkgs.bash}/bin:$PATH ${pkgs.bash}/bin/bash ${../../apps/media}/test-import
  for test in ${../../apps/media/bootstrap}/*_test.py; do
    ${python}/bin/python3 -B "$test"
  done
  # Replay first start and upgrade using only disposable app directories.
  sed -e "s|/config/|$PWD/config/|g; s|/defaults/|$PWD/defaults/|g; /^exec \/init/d" ${../../apps/media/queue-init.sh} > queue
  mkdir config defaults
  printf '%s\n' '[misc]' 'local_ranges = ,' 'host_whitelist = old,' 'inet_exposure = 0' \
    'download_dir = Downloads/incomplete' 'complete_dir = Downloads/complete' >config/sabnzbd.ini
  bash queue
  cp config/sabnzbd.ini first
  bash queue
  cmp first config/sabnzbd.ini
  grep -Fx 'local_ranges = 100.64.0.0/10,' first
  grep -Fx 'host_whitelist = sabnzbd.arbor.home.arpa, old,' first
  grep -Fx 'inet_exposure = 0' first
  grep -Fx 'complete_dir = /data/downloads/complete' first
  printf '%s\n' '[Preferences]' 'Downloads\SavePath=/downloads/' 'Downloads\TempPath=/downloads/incomplete/' >defaults/qBittorrent.conf
  bash queue
  grep -Fx 'Downloads\SavePath=/data/downloads/' config/qBittorrent/qBittorrent.conf
  grep -Fx 'Downloads\TempPath=/data/downloads/incomplete/' config/qBittorrent/qBittorrent.conf
  touch "$out"
''
