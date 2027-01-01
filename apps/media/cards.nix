# Gateway groups come from grants.nix. Keep display names out of authorization.
{
  Media = {
    plex = "Plex";
    jellyfin = "Jellyfin";
    audiobookshelf = "Audiobookshelf";
    kavita = "Kavita";
  };
  Requests.seerr = "Seerr";
  MediaAdmin = {
    sonarr = "Sonarr";
    radarr = "Radarr";
    lidarr = "Lidarr";
    prowlarr = "Prowlarr";
    bazarr = "Bazarr";
    qbittorrent = "qBittorrent";
    sabnzbd = "SABnzbd";
    tautulli = "Tautulli";
    tdarr = "Tdarr";
    recyclarr = "Recyclarr";
  };
  PrivateMedia = {
    whisparr = "Whisparr";
    privatequeue = "Private queue";
  };
}
