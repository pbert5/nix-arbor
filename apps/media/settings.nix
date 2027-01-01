{
  # Each domain needs its own WireGuard key and endpoint. No direct mode.
  downloads = false;
  privateDownloads = false;
  # Enable only when the separate R640 media filesystem is mounted on T320.
  r640Library = false;
  data = "/big/arbor-media";
  state = "/fast/arbor-media";
  timezone = "America/Chicago";
}
