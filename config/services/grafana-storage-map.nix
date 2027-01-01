# Physical topology is a survey, separate from the live Node Exporter
# inventory. Recheck lsblk -bd and zpool status -LP after hardware changes.
# Keep controller internals, serial numbers and WWNs out of the dashboard.
{ lib }:
let
  drive = device: model: capacity: { inherit device model capacity; };
  group = readings: name: kind: disks: {
    inherit
      name
      kind
      disks
      readings
      ;
  };
  system =
    device: model: capacity:
    group (map
      (part: {
        key = "system${part.number}";
        selector = ''device="/dev/${device}${part.number}",mountpoint="${part.path}"'';
        rank = 1;
      })
      [
        {
          number = "2";
          path = "/";
        }
        {
          number = "1";
          path = "/boot";
        }
      ]
    ) "System" "/ and /boot" [ (drive device model capacity) ];
  pool =
    count: name:
    group (map (rank: {
      key = "${name}${toString rank}";
      selector = ''fstype="zfs",device=~"${name}(/.*)?",mountpoint!~"/nix/store|.*/zfs/graph/.*"'';
      inherit rank;
    }) (lib.range 1 count)) name;

  # Rank within the physical group, independent of drill-down filters.
  # Never add dataset capacities or assign shared space to individual drives.
  reading =
    host:
    { selector, rank, ... }:
    let
      fs = ''job="node",instance="${host}",${selector}'';
      size = "node_filesystem_size_bytes{${fs}}";
      free = "node_filesystem_free_bytes{${fs}}";
      avail = "node_filesystem_avail_bytes{${fs}}";
      used = ''
        (
          (${size} - ${free} >= 0)
          and (${size} > 0) and (${avail} >= 0) and (${avail} <= ${free})
          and on(instance) (up{job="node",instance="${host}"} == 1)
        )
      '';
      # A bind mount can expose the same dataset at multiple paths.
      top = n: "topk(${toString n}, topk by (device) (1, ${used}))";
      selected = top rank + lib.optionalString (rank > 1) " unless ${top (rank - 1)}";
      field = label: expr: ''count_values by (mountpoint) ("${label}", ${expr})'';
      fields = ''
        ${field "usedGB" "round((${selected}) / 1e7) / 100"}
        * on(mountpoint) group_left(totalGB) ${field "totalGB" "round(${size} / 1e7) / 100"}
        * on(mountpoint) group_left(pct) ${field "pct" "round(1000 * (1 - ${avail} / (${size} > 0))) / 10"}
      '';
    in
    # The numeric prefix drives the bar. Only plain paths and numbers can
    # enter its caption. A missing rank or offline exporter clears the bar.
    ''
      label_replace(
        label_join(
          label_replace(
            label_replace(${fields}, "caption", "Other mount", "", ""),
            "caption", "$1", "mountpoint", "([a-zA-Z0-9_./ -]+)"
          ), "row", "|", "caption", "usedGB", "totalGB", "pct"
        ),
        "display", "$4;$1 · $2 / $3 GB · $4%", "row",
        "([a-zA-Z0-9_./ -]+)[|]([0-9.]+)[|]([0-9.]+)[|]([0-9.]+)"
      ) or on() label_replace(vector(0), "display", "0;No reading", "", "")
    '';
  machine =
    host: accent: groups:
    let
      variable = r: "map_" + builtins.replaceStrings [ "-" ] [ "_" ] host + "_" + r.key;
      bar =
        r:
        let
          name = variable r;
        in
        ''
          <div style="margin-top:7px;color:#e7eef7;font-size:12px">
            ''${${name}:text}
            <div style="display:flex;height:6px;background:#34455a;border-radius:4px;margin-top:3px">
              <div style="height:6px;border-radius:4px;background:${accent};width:''${${name}:raw}%"></div>
            </div>
          </div>
        '';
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
        <div style="flex-grow:${toString (builtins.length g.disks)};min-width:${
          if g.readings == [ ] then "112" else "190"
        }px;border:1px solid #3b536b;border-radius:8px;padding:7px;background:#131e2b">
          <a href="${link g.disks}" style="color:${accent}"><b>${g.name}</b></a>
          <div style="font-size:12px;color:#c5d1e1;margin-bottom:6px">${g.kind}</div>
          <div style="display:flex;flex-wrap:wrap;justify-content:center;gap:5px">${lib.concatMapStrings tile g.disks}</div>
          ${lib.concatMapStrings bar g.readings}
        </div>
      '';
    in
    {
      queries = lib.concatMap (
        g: map (r: lib.nameValuePair (variable r) (reading host r)) g.readings
      ) groups;
      html = ''
        <div style="border:1px solid ${accent};border-radius:10px;padding:9px;background:#101824;margin-bottom:9px">
          <div style="text-align:center;margin-bottom:7px;color:${accent};font-size:16px"><b>${host}</b></div>
          <div style="display:flex;flex-wrap:wrap;justify-content:center;gap:7px">${lib.concatMapStrings box groups}</div>
        </div>
      '';
    };
  machines = [
    (machine "r640-0" "#65ded2" [
      (pool 3 "mypool" "ZFS · 4 single-drive vdevs" [
        (drive "nvme0n1" "PM961" "256 GB")
        (drive "nvme1n1" "BC711" "256 GB")
        (drive "nvme2n1" "BC511" "256 GB")
        (drive "nvme3n1" "KXG60" "256 GB")
      ])
      (system "sdc" "Dell BOSS" "240 GB")
      (group [ ] "Other drives" "No mounted filesystem" [
        (drive "sda" "MX100" "512 GB")
        (drive "sdb" "ST1200" "1.2 TB")
        (drive "sdd" "IDSDM" "64 GB")
      ])
    ])
    (machine "t320-0" "#bfa6ff" [
      (pool 3 "big" "ZFS · mirror" [
        (drive "sda" "ST12000" "12 TB")
        (drive "sdb" "WD121K" "12 TB")
      ])
      (pool 1 "fast" "ZFS · 2 single-drive vdevs" [
        (drive "sdc" "MX500" "1 TB")
        (drive "sdf" "M500" "480 GB")
      ])
      (system "sdd" "PERC H310" "199 GB")
      (group [ ] "Other drive" "No mount" [ (drive "sde" "ST3000" "3 TB") ])
    ])
  ];
in
{
  storageMap =
    ''<div style="text-align:center;margin-bottom:6px">Used / total GB · Largest mounted datasets by usage · Hardware surveyed 1 Jan 2027</div>''
    + lib.concatMapStrings (m: m.html) machines;
  storageMapQueries = builtins.listToAttrs (lib.concatMap (m: m.queries) machines);
}
