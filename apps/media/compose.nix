{
  settings ? import ./settings.nix,
}:
let
  inherit (settings)
    downloads
    privateDownloads
    data
    state
    timezone
    ;
  images = builtins.fromJSON (builtins.readFile ./images.json);
  ports = import ./ports.nix;
  bind = source: target: {
    type = "bind";
    inherit source target;
    bind.create_host_path = false;
  };
  library = bind "${data}/public/library" "/data/library";
  shared = bind "${data}/public" "/data";
  queueInit = [
    "/bin/bash"
    "-c"
    (builtins.replaceStrings [ "$" ] [ "$$" ] (builtins.readFile ./queue-init.sh))
  ];
  media = {
    plex = {
      environment = {
        PLEX_UID = "34760";
        PLEX_GID = "34760";
      };
      volumes = [
        library
        (bind "${state}/plex-transcode" "/transcode")
      ];
    };
    seerr = {
      configPath = "/app/config";
      init = true;
      user = "34760:34760";
    };
    sonarr.volumes = [ shared ];
    radarr.volumes = [ shared ];
    prowlarr = { };
    bazarr.volumes = [ library ];
    qbittorrent = {
      entrypoint = queueInit;
      environment.WEBUI_PORT = toString ports.qbittorrent;
      volumes = [ (bind "${data}/public/downloads" "/data/downloads") ];
    };
    privatequeue = {
      entrypoint = queueInit;
      environment.WEBUI_PORT = toString ports.privatequeue;
      volumes = [ (bind "${data}/private/downloads" "/data/downloads") ];
    };
    tautulli = { };
    lidarr.volumes = [ shared ];
    sabnzbd.entrypoint = queueInit;
    sabnzbd.volumes = [ (bind "${data}/public/downloads" "/data/downloads") ];
    jellyfin.volumes = [ library ];
    whisparr.volumes = [ (bind "${data}/private" "/data") ];
    recyclarr = {
      user = "34760:34760";
      environment = {
        RECYCLARR_AUTH_USERNAME = "admin";
        RECYCLARR_API_KEY_FILE = "/run/secrets/api";
        RECYCLARR_AUTH_PASSWORD_FILE = "/run/secrets/password";
      };
      volumes = [
        ((bind "/var/lib/arbor-media/recyclarr-secrets" "/run/secrets") // { read_only = true; })
      ]
      ++ (
        if downloads then
          [ ]
        else
          [
            ((bind "./recyclarr-guides" "/arbor-guides") // { read_only = true; })
            ((bind "./recyclarr-offline.yml" "/config/settings.yml") // { read_only = true; })
          ]
      );
    };
    kometa.user = "34760:34760";
    tdarr = {
      configPath = "/app/configs";
      environment = {
        internalNode = "true";
        serverIP = "127.0.0.1";
        webUIPort = toString ports.tdarr;
      };
      volumes = [
        library
        (bind "${state}/tdarr-server" "/app/server")
        (bind "${state}/tdarr-logs" "/app/logs")
        (bind "${state}/tdarr-cache" "/temp")
      ];
    };
    audiobookshelf = {
      user = "34760:34760";
      environment.NODE_OPTIONS = "--require=/arbor/abs.cjs";
      volumes = [
        ((bind "./bootstrap/abs.cjs" "/arbor/abs.cjs") // { read_only = true; })
        (bind "${state}/audiobookshelf-metadata" "/metadata")
        (bind "${data}/public/library/audiobooks" "/audiobooks")
        (bind "${data}/public/library/podcasts" "/podcasts")
      ];
    };
    kavita = {
      user = "34760:34760";
      # The stock first start tries to remove a root-owned file after moving it.
      command = [
        "-ec"
        "if [ ! -e config/appsettings.json ]; then cp appsettings-init.json config/appsettings.json; fi; exec /bin/bash /entrypoint.sh"
      ];
      configPath = "/kavita/config";
      volumes = [ (bind "${data}/public/library/books" "/books") ];
    };
  };
  service =
    name: app:
    let
      private = name == "whisparr" || name == "privatequeue";
      uid = if private then "34761" else "34760";
      online = if private then privateDownloads else downloads;
      useR640 =
        settings.r640Library
        && builtins.elem name [
          "plex"
          "jellyfin"
          "audiobookshelf"
          "kavita"
          "sonarr"
          "radarr"
          "lidarr"
          "bazarr"
          "tdarr"
        ];
      gateway = if private then "gluetun-private" else "gluetun";
    in
    (removeAttrs app [ "configPath" ])
    // {
      image = if name == "privatequeue" then images.qbittorrent else images.${name};
      network_mode = if online then "service:${gateway}" else "none";
      # Never let Docker restart clients independently of a healthy tunnel.
      restart = if online || useR640 then "no" else "unless-stopped";
      cap_drop = [ "NET_RAW" ];
      security_opt = [ "no-new-privileges:true" ];
      environment = {
        TZ = timezone;
        PUID = uid;
        PGID = uid;
        UMASK = "007";
      }
      // (app.environment or { })
      // (
        if name == "qbittorrent" || name == "privatequeue" then
          { ARBOR_OFFLINE = if online then "0" else "1"; }
        else
          { }
      );
      volumes = [
        (bind "${state}/${name}" (app.configPath or "/config"))
      ]
      ++ (app.volumes or [ ])
      ++ (if useR640 then [ (bind "/mnt/arbor-r640-media" "/data/r640") ] else [ ]);
      logging = {
        driver = "local";
      };
    }
    // (if online then { depends_on.${gateway}.condition = "service_healthy"; } else { });
  vpn = name: {
    image = images.gluetun;
    restart = "no";
    cap_add = [ "NET_ADMIN" ];
    devices = [ "/dev/net/tun:/dev/net/tun" ];
    network_mode = "bridge";
    environment = {
      VPN_SERVICE_PROVIDER = "custom";
      VPN_TYPE = "wireguard";
      FIREWALL_ENABLED_DISABLING_IT_SHOOTS_YOU_IN_YOUR_FOOT = "on";
      TZ = timezone;
    };
    volumes = [
      ((bind "/etc/arbor-media/${name}.conf" "/gluetun/wireguard/wg0.conf") // { read_only = true; })
    ];
  };
in
assert builtins.isBool downloads && builtins.isBool privateDownloads;
{
  name = "arbor-media";
  services =
    builtins.mapAttrs service media
    // (if downloads then { gluetun = vpn "gluetun"; } else { })
    // (if privateDownloads then { gluetun-private = vpn "gluetun-private"; } else { });
}
