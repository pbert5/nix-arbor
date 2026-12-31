{ pkgs }:
let
  node = host: { lib, ... }: {
    imports = [ ../../config/services/annex.nix ];
    options.arbor.services.identity = lib.mkOption {
      default = {
        enable = true;
        webSSO = true;
        homepageOnly = false;
      };
    };
    config = {
      networking.hostName = host;
      virtualisation.memorySize = 2048;
      users.groups = {
        nginx = { };
        home-share = { };
      };
      users.users.nginx = {
        isSystemUser = true;
        group = "nginx";
      };
      users.users.ash = {
        isNormalUser = true;
        extraGroups = [ "home-share" ];
      };
      environment.systemPackages = [
        pkgs.git
        pkgs.git-annex
        pkgs.curl
      ];
    };
  };
in
pkgs.testers.runNixOSTest {
  name = "arbor-annex";
  globalTimeout = 300;
  nodes = {
    central = node "r640-0";
    disks = node "t320-0";
  };
  testScript = ''
    start_all()
    for vm in (central, disks):
        vm.wait_for_unit("multi-user.target")
    central.fail("test -e /var/lib/arbor-annex-local/archive")
    disks.succeed("mkdir -p /fast /big/GameLibrary && mount -t tmpfs tmpfs /fast && mount -t tmpfs tmpfs /big/GameLibrary")
    for root, uuid in [("/big/GameLibrary", "e9499233-30e9-491f-9ead-b4a6d85fde0f"), ("/fast/GameLibrary", "63765ae8-0b81-4196-bfe8-29f0b3ae667e")]:
        disks.succeed(f"mkdir -p {root}; chown ash:home-share {root}")
        disks.succeed(f"cd {root} && su ash -c 'git init -q && git -c user.name=test -c user.email=test@example.org annex init demo && git config annex.uuid {uuid} && touch untracked'")
    disks.succeed("mkdir -p /home/ash/tape-mounts /mnt/ibmle /big/GameLibrary/nested; mount -t tmpfs tmpfs /big/GameLibrary/nested; touch /big/GameLibrary/nested/hidden /run/docker.sock")
    for vm, name in [(central, "local"), (disks, "big"), (disks, "fast")]:
        unit = "arbor-annex-" + name
        vm.wait_for_unit(unit + ".socket")
        sock = "/run/" + unit + ".sock"
        vm.succeed(f"test $(stat -c %U:%a {sock}) = nginx:600")
        vm.succeed(f"curl -fsS --max-time 30 --unix-socket {sock} http://localhost/ -o /dev/null -w '%{{redirect_url}}' >/tmp/url")
        vm.succeed(f'curl -fsS --max-time 30 --unix-socket {sock} "http://localhost/?$(cut -d? -f2 /tmp/url)" -o /tmp/response && grep -q "Background automation is paused" /tmp/response')
        pid = vm.succeed(f"systemctl show {unit}.service -p MainPID --value").strip()
        assert int(pid) > 1
        for path in ["/run/docker.sock", "/mnt/ibmle", "/home/ash/tape-mounts", "/big/GameLibrary/nested/hidden", "/dev/tape"]:
            vm.fail(f"test -e /proc/{pid}/root{path}")
    disks.succeed("test -f /fast/GameLibrary/untracked && test -f /big/GameLibrary/untracked")
    disks.succeed("systemctl stop arbor-annex-fast.service && test $(systemctl show arbor-annex-fast.service -p Result --value) = success", timeout=15)
    disks.succeed("su ash -c 'git -C /fast/GameLibrary config annex.uuid wrong'")
    disks.succeed("systemctl stop arbor-annex-big.service")
    disks.fail("systemctl start arbor-annex-big.service && sleep 2 && systemctl is-active arbor-annex-big.service")
    disks.fail("systemctl start arbor-annex-fast.service && sleep 2 && systemctl is-active arbor-annex-fast.service")
    disks.succeed("su ash -c 'test $(git -C /fast/GameLibrary config annex.uuid) = wrong'")
  '';
}
