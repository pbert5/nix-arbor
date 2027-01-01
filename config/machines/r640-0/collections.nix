{
  lib,
  pkgs,
  utils,
  ...
}:
let
  # Opt in only after reviewing the old contents read-only (ro,noload)
  # and testing "sudo systemctl start arbor-collections.service" manually.
  startAtBoot = false;
  # R640-0 ST1200MM0088 W401V77Y, existing ext4 partition.
  disk = "/dev/disk/by-id/wwn-0x5000c500a17f241f-part1";
  uuid = "31b7a73f-7a2a-4d50-87ad-ef7455035e70";
  destination = "/srv/arbor-collections";
  mount = "${utils.escapeSystemdPath destination}.mount";
  device = "${utils.escapeSystemdPath disk}.device";
  guard = "arbor-collections-check.service";
  check = ''
    set -eu
    test -b ${disk}
    test ${disk} -ef /dev/disk/by-uuid/${uuid}
    test "$(${pkgs.util-linux}/bin/blkid -p -s UUID -o value ${disk})" = "${uuid}"
    test "$(${pkgs.util-linux}/bin/blkid -p -s TYPE -o value ${disk})" = ext4
  '';
in
{
  systemd.services.arbor-collections-check = {
    description = "Verify the ST1200 before mounting it for Arbor collections";
    requires = [ device ];
    after = [ device ];
    serviceConfig.Type = "oneshot";
    script = check + ''
      test ! -L /srv
      test ! -L ${destination}
      if test -e ${destination}; then
        test -d ${destination}
        contents=$(${pkgs.findutils}/bin/find ${destination} -mindepth 1 -print -quit)
        test -z "$contents"
      fi
      if ${pkgs.util-linux}/bin/findmnt -rn -S ${disk}; then
        echo "Unmount the ST1200 review mount first" >&2
        exit 1
      fi
    '';
  };

  # No fstab entry, fsck, automount or local-fs.target dependency.
  systemd.mounts = [
    {
      what = disk;
      where = destination;
      type = "ext4";
      options = "nodev,nosuid,noexec,nofail";
      requires = [ guard ];
      after = [ guard ];
      unitConfig = {
        StopWhenUnneeded = true;
        DefaultDependencies = false;
        Conflicts = "umount.target";
        Before = "umount.target";
      };
    }
  ];

  systemd.services.arbor-collections = {
    description = "Prepare the local ST1200 Arbor collection directories";
    wantedBy = lib.optional startAtBoot "multi-user.target";
    bindsTo = [ mount ];
    after = [ mount ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = check + ''
      ${pkgs.util-linux}/bin/findmnt -rn -M ${destination} -S ${disk} -t ext4 -O rw
      exec ${pkgs.python3}/bin/python3 -I ${./prepare_collections.py} ${disk} ${destination}
    '';
  };
}
