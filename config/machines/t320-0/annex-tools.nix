{ pkgs, ... }:
let
  irohUpstream = pkgs.fetchurl {
    url = "https://git-annex.branchable.com/special_remotes/p2p/git-annex-p2p-iroh";
    sha256 = "fdddfb42f7fea4b59076bc80dc0692797e57c712d734883a070d5a8c80f97ca5";
  };
  iroh = pkgs.runCommand "git-annex-p2p-iroh" { } ''
    mkdir -p "$out/bin"
    echo '#!${pkgs.runtimeShell}' > "$out/bin/git-annex-p2p-iroh"
    tail -n +2 "${irohUpstream}" | sed 's@> \$iroh_secret_file@> "$iroh_secret_file"@' >> "$out/bin/git-annex-p2p-iroh"
    chmod 755 "$out/bin/git-annex-p2p-iroh"
  '';
  ga = pkgs.writeShellScriptBin "ga" (builtins.readFile ./ga.sh);
  peer = pkgs.writeShellScriptBin "annex-peer" (builtins.readFile ./annex-peer.sh);
in
{
  environment.systemPackages = with pkgs; [
    (haskell.lib.appendPatch git-annex ./git-annex-info-ignore.patch)
    git-lfs
    ga
    peer
    iroh
    dumbpipe
    tor
    magic-wormhole
    gnupg
    curl
    openssh
    rsync
    aria2
    yt-dlp
    rclone
    git-annex-remote-rclone
    datalad
  ];
}
