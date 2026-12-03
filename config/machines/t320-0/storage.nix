{
  config,
  lib,
  pkgs,
  ...
}:
let
  backupLxdRoot = "big/backup/r640-0/mypool/lxd";
in
{
  networking.hostId = "21f0da5a";
  boot.supportedFilesystems = [ "zfs" ];
  # The root filesystem is ext4; never force-import a root pool.
  boot.zfs.forceImportRoot = false;
  # small is historically FAULTED/UNAVAIL: do not auto-import or repair it.
  boot.zfs.extraPools = [
    "big"
    "fast"
  ];
  services.lvm.enable = false;

  # Preserve the LAN bridge: Desktop's Ethernet traffic passes through T320.
  networking.networkmanager.ensureProfiles.profiles = {
    lan-bridge = {
      connection = {
        id = "lan-bridge";
        type = "bridge";
        interface-name = "br0";
        autoconnect = true;
        autoconnect-priority = 200;
      };
      bridge.stp = false;
      ipv4.method = "auto";
      ipv6.method = "auto";
    };

    lan-bridge-eno1 = {
      connection = {
        id = "lan-bridge-eno1";
        type = "ethernet";
        interface-name = "eno1";
        controller = "br0";
        port-type = "bridge";
        autoconnect = true;
      };
      ipv4.method = "disabled";
      ipv6.method = "disabled";
    };

    lan-bridge-eno2 = {
      connection = {
        id = "lan-bridge-eno2";
        type = "ethernet";
        interface-name = "eno2";
        controller = "br0";
        port-type = "bridge";
        autoconnect = true;
      };
      ipv4.method = "disabled";
      ipv6.method = "disabled";
    };
  };

  # Replicated backup datasets from the old TrueNAS layout inherit read-only
  # parents under /big/backup. Mark the nested LXD datasets as `noauto` before
  # zfs-mount runs so activation does not try to create child mountpoints inside
  # a read-only backup tree.
  systemd.services.zfs-mount.serviceConfig.ExecStartPre = [
    "${pkgs.writeShellScript "t320-0-zfs-mount-pre" ''
      set -euo pipefail

      if ! ${config.boot.zfs.package}/sbin/zfs list -H ${lib.escapeShellArg backupLxdRoot} >/dev/null 2>&1; then
        exit 0
      fi

      ${config.boot.zfs.package}/sbin/zfs list -H -r -t filesystem -o name ${lib.escapeShellArg backupLxdRoot} \
        | ${pkgs.gnused}/bin/sed 1d \
        | while IFS= read -r dataset; do
          [ -n "$dataset" ] || continue

          if [ "$(${config.boot.zfs.package}/sbin/zfs get -H -o value canmount "$dataset")" != "noauto" ]; then
            ${config.boot.zfs.package}/sbin/zfs set canmount=noauto "$dataset"
          fi
        done
    ''}"
  ];

  # Persistent device names from the pinned inventory; no LTFS services.
  environment.etc."t320-0/tape-devices.json".text = builtins.toJSON {
    changer = "/dev/tape/by-id/scsi-1IBM_3573-TL_00X2U78E2376_LL0-changer";
    drives = [
      "/dev/tape/by-id/scsi-10WT024746-nst"
      "/dev/tape/by-id/scsi-10WT036939-nst"
    ];
  };
  users.groups.tape = { };
  users.users.ash.extraGroups = [ "tape" ];
}
