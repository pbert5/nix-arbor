{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  state = "/var/lib/arbor-homepage";
  app = config.services.homepage-dashboard;
  files = lib.filterAttrs (name: _: lib.hasPrefix "homepage-dashboard/" name) config.environment.etc;
  bundle = pkgs.linkFarm "arbor-homepage" (
    [
      {
        name = "bin/homepage";
        path = lib.getExe app.package;
      }
    ]
    ++ lib.mapAttrsToList (name: file: {
      name = "config/" + lib.removePrefix "homepage-dashboard/" name;
      path = file.source;
    }) files
  );
  # Resolve once at startup. A running process must never mix two releases.
  start = pkgs.writeShellScript "start-arbor-homepage" ''
    set -eu
    release=${bundle}
    if test -L ${state}/current; then
      release=$(${pkgs.coreutils}/bin/realpath -e ${state}/current)
      [[ $release =~ ^/nix/store/[a-z0-9]{32}-arbor-homepage$ ]] || exit 1
    fi
    export HOMEPAGE_CONFIG_DIR="$release/config"
    printf '%s\n' "$release" > "$RUNTIME_DIRECTORY/active"
    ${pkgs.coreutils}/bin/chmod 0644 "$RUNTIME_DIRECTORY/active"
    exec "$release/bin/homepage"
  '';
in
{
  config = lib.mkIf (config.networking.hostName == "r640-0" && app.enable) {
    system.build.arborHomepage = bundle;
    environment.etc."arbor/homepage-base".text = (inputs.self.rev or "dirty") + " ${bundle}\n";
    systemd.tmpfiles.rules = [ "d ${state} 0755 ash users - -" ];
    systemd.services.homepage-dashboard.serviceConfig = {
      ExecStart = lib.mkForce start;
      RuntimeDirectory = "arbor-homepage";
    };
    security.polkit.extraConfig = ''
      polkit.addRule(function(action, subject) {
        if (subject.user === "ash" &&
            action.id === "org.freedesktop.systemd1.manage-units" &&
            action.lookup("unit") === "homepage-dashboard.service" &&
            action.lookup("verb") === "restart") {
          return polkit.Result.YES;
        }
      });
    '';
  };
}
