# Physical topology is a survey, separate from the live Node Exporter
# inventory. Recheck lsblk -bd and zpool status -LP after hardware changes.
# Keep controller internals, serial numbers and WWNs out of the dashboard.
let
  drive = device: model: capacity: { inherit device model capacity; };
  group = name: kind: disks: { inherit name kind disks; };
  machine =
    host: accent: groups:
    let
      link =
        devices:
        "/d/arbor-disks/disks-storage?var-machine=${host}"
        + builtins.concatStringsSep "" (map (d: "&amp;var-drive=${d.device}") devices)
        + "&amp;$__url_time_range";
      tile = d: ''
        <a href="${link [ d ]}" style="display:block;flex-grow:1;min-width:96px;background:#202c3b;border:1px solid #415268;border-radius:6px;padding:6px;text-align:center;color:#f1f5fa">
          <b style="color:${accent}">${d.device}</b><br>
          <span style="font-size:12px">${d.model}</span><br>
          <b>${d.capacity}</b>
        </a>
      '';
      box = g: ''
        <div style="flex-grow:${toString (builtins.length g.disks)};min-width:112px;border:1px solid #3b536b;border-radius:8px;padding:7px;background:#131e2b">
          <a href="${link g.disks}" style="color:${accent}"><b>${g.name}</b></a>
          <div style="font-size:12px;color:#c5d1e1;margin-bottom:6px">${g.kind}</div>
          <div style="display:flex;flex-wrap:wrap;justify-content:center;gap:5px">${builtins.concatStringsSep "" (map tile g.disks)}</div>
        </div>
      '';
    in
    ''
      <div style="border:1px solid ${accent};border-radius:10px;padding:9px;background:#101824;margin-bottom:9px">
        <div style="text-align:center;margin-bottom:7px;color:${accent};font-size:16px"><b>${host}</b></div>
        <div style="display:flex;flex-wrap:wrap;justify-content:center;gap:7px">${builtins.concatStringsSep "" (map box groups)}</div>
      </div>
    '';
in
''<div style="text-align:center;margin-bottom:6px">Surveyed 1 Jan 2027 · Validate device names against the live inventory after hardware changes.</div>''
+ machine "r640-0" "#65ded2" [
  (group "mypool" "ZFS · 4 single-drive vdevs" [
    (drive "nvme0n1" "PM961" "256 GB")
    (drive "nvme1n1" "BC711" "256 GB")
    (drive "nvme2n1" "BC511" "256 GB")
    (drive "nvme3n1" "KXG60" "256 GB")
  ])
  (group "System" "/ and /boot" [ (drive "sdc" "Dell BOSS" "240 GB") ])
  (group "Other drives" "No mounted filesystem" [
    (drive "sda" "MX100" "512 GB")
    (drive "sdb" "ST1200" "1.2 TB")
    (drive "sdd" "IDSDM" "64 GB")
  ])
]
+ machine "t320-0" "#bfa6ff" [
  (group "big" "ZFS · mirror" [
    (drive "sda" "ST12000" "12 TB")
    (drive "sdb" "WD121K" "12 TB")
  ])
  (group "fast" "ZFS · 2 single-drive vdevs" [
    (drive "sdc" "MX500" "1 TB")
    (drive "sdf" "M500" "480 GB")
  ])
  (group "System" "/ and /boot" [ (drive "sdd" "PERC H310" "199 GB") ])
  (group "Other drive" "No mount" [ (drive "sde" "ST3000" "3 TB") ])
]
