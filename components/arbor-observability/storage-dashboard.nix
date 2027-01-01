{
  lib,
  ui,
  datasource,
  filesystems,
  storageMap,
  storageMapQueries,
  storageTreemap,
}:
let
  inherit (ui) host chart;
  node = ''job="node",instance=~"$machine"'';
  # Keep OS-visible drives, including RAID logical drives. Do not count their
  # device-mapper layers, ZFS volumes, RAM devices or optical drives again.
  drives = ''${node},device!~"loop.*|ram.*|dm-.*|zd.*|sr[0-9]+|zram.*|md[0-9]+|fd[0-9]+"'';
  disk = ''${drives},device=~"$drive"'';
  mounts = ''${filesystems},instance=~"$machine",mountpoint!~"/nix/store|.*/zfs/graph/.*"'';
  fs = ''${mounts},mountpoint=~"$mount"'';
  driveName = "{{instance}} · {{device}}";
  mountName = "{{instance}} · {{mountpoint}}";
  variable = name: label: query: {
    inherit
      name
      label
      datasource
      query
      ;
    type = "query";
    refresh = 1;
    sort = 1;
    includeAll = true;
    multi = true;
    allValue = ".*";
    current = {
      text = "All";
      value = "$__all";
    };
  };

  size = "node_filesystem_size_bytes{${fs}}";
  avail = "node_filesystem_avail_bytes{${fs}}";
  used = "${size} - node_filesystem_free_bytes{${fs}}";
  pressure = "100 * (1 - ${avail} / (${size} > 0))";
  writable = "(node_filesystem_readonly{${fs}} == 0)";
  # Pin the ranking at the end of the selected interval so the graph
  # follows a consistent set of filesystems across the whole range.
  fullest = builtins.replaceStrings [ "}" ] [ "} @ end()" ] "topk(5, ${pressure} and ${writable})";
  files = "node_filesystem_files{${fs}}";
  identity = expr: "max by(instance,device,model,rotational,revision) (${expr})";
  info = identity "node_disk_info{${disk}}";
  recent = identity "present_over_time(node_disk_info{${disk}}[24h])";
  presence = ''
    ${info} or on(instance,device)
    (0 * ${recent} and on(instance) (up{${node}} == 1))
  '';
  rate = metric: "rate(node_disk_${metric}_total{${disk}}[5m])";
  reads = rate "reads_completed";
  writes = rate "writes_completed";
  readBytes = rate "read_bytes";
  writeBytes = rate "written_bytes";
  busy = "100 * ${rate "io_time_seconds"}";
  # A drive that disappeared still has rate samples. Only show activity in
  # the inventory when this drive is in the latest successful scrape.
  current = expr: "(${expr}) and on(instance,device) ${info}";

  field = name: settings: {
    matcher = {
      id = "byName";
      options = name;
    };
    properties = lib.mapAttrsToList (id: value: { inherit id value; }) settings;
  };
  percentBar = {
    unit = "percent";
    min = 0;
    max = 100;
    decimals = 1;
    "custom.cellOptions" = {
      type = "gauge";
      mode = "basic";
    };
    "custom.width" = 150;
    color.mode = "thresholds";
    thresholds = {
      mode = "absolute";
      steps = [
        {
          color = "#39BFAD";
          value = null;
        }
        {
          color = "orange";
          value = 80;
        }
        {
          color = "red";
          value = 90;
        }
      ];
    };
  };
  # All queries are instant vectors with the same timestamp. Merge on their
  # shared labels (including instance), then name and order the columns.
  table =
    title: description: labels: metrics: overrides: sortBy:
    let
      columns =
        labels
        ++ map (m: {
          key = "Value #" + m.refId;
          inherit (m) name;
        }) metrics;
    in
    {
      inherit title datasource description;
      type = "table";
      targets = map (m: {
        inherit datasource;
        inherit (m) refId;
        # Remove __name__ before merging. Different metric names would
        # otherwise split one filesystem into multiple table rows.
        expr = "(${m.expr}) * 1";
        format = "table";
        instant = true;
        range = false;
      }) metrics;
      transformations = [
        {
          id = "merge";
          options = { };
        }
        {
          id = "organize";
          options = {
            excludeByName = {
              Time = true;
              __name__ = true;
              job = true;
              device_error = true;
            };
            indexByName = builtins.listToAttrs (lib.imap0 (i: c: lib.nameValuePair c.key i) columns);
            renameByName = builtins.listToAttrs (map (c: lib.nameValuePair c.key c.name) columns);
          };
        }
      ];
      fieldConfig = {
        defaults = {
          noValue = "—";
          custom.minWidth = 70;
        };
        inherit overrides;
      };
      options = {
        inherit sortBy;
        cellHeight = "sm";
      };
    };
  column = key: name: { inherit key name; };
  metric = refId: name: expr: { inherit refId name expr; };
  machine = column "instance" "Machine";
  width = name: pixels: field name { "custom.width" = pixels; };
  machineWidth = width "Machine" 92;
  inventory =
    table "Drives · current activity"
      "Missing means a drive name was seen in the last 24 hours but is absent from a reporting machine. Names can be reused after a reboot. RAID controllers may present a logical disk. Read, write, IOPS and busy time use five-minute averages. In flight is the latest sample. Busy time measures time with I/O in progress, not maximum throughput."
      [
        machine
        (column "device" "Drive")
        (column "model" "Model")
        (column "rotational" "Rotating")
        (column "revision" "Firmware")
      ]
      [
        (metric "A" "Status" presence)
        (metric "B" "Read" (current readBytes))
        (metric "C" "Write" (current writeBytes))
        (metric "D" "IOPS" (current "(${reads} + ${writes})"))
        (metric "E" "Busy" (current busy))
        (metric "F" "In flight" (current "node_disk_io_now{${disk}}"))
      ]
      [
        machineWidth
        (width "Drive" 94)
        (field "Status" {
          "custom.width" = 95;
          "custom.cellOptions".type = "color-text";
          mappings = [
            {
              type = "value";
              options = {
                "0" = {
                  text = "Missing";
                  color = "red";
                };
                "1" = {
                  text = "Seen";
                  color = "#39BFAD";
                };
              };
            }
          ];
        })
        (width "Model" 270)
        (field "Rotating" {
          "custom.width" = 100;
          mappings = [
            {
              type = "value";
              options = {
                "0".text = "No";
                "1".text = "Yes";
              };
            }
          ];
        })
        (width "Firmware" 98)
        (field "Read" {
          unit = "Bps";
          "custom.width" = 110;
        })
        (field "Write" {
          unit = "Bps";
          "custom.width" = 110;
        })
        (field "IOPS" {
          decimals = 1;
          "custom.width" = 85;
        })
        (field "Busy" percentBar)
        (width "In flight" 85)
      ]
      [
        {
          displayName = "Machine";
          desc = false;
        }
      ];
  capacity =
    table "Filesystems · capacity and availability"
      "Used excludes free blocks reserved for the system. Available is space left for ordinary writes. Full includes reserved blocks. ZFS datasets can share free space and have individual quotas. Never add their sizes or free space together. The mount filter is independent of the drive filter."
      [
        machine
        (column "mountpoint" "Mount")
        (column "device" "Source")
        (column "fstype" "Type")
      ]
      [
        (metric "A" "Full" pressure)
        (metric "B" "Size" size)
        (metric "C" "Used" used)
        (metric "D" "Available" avail)
        (metric "E" "Access" "node_filesystem_readonly{${fs}}")
        (metric "F" "Inodes" "100 * (1 - node_filesystem_files_free{${fs}} / (${files} > 0))")
      ]
      [
        machineWidth
        (width "Mount" 245)
        (width "Source" 180)
        (width "Type" 72)
        (field "Full" percentBar)
        (field "Size" {
          unit = "bytes";
          "custom.width" = 105;
        })
        (field "Used" {
          unit = "bytes";
          "custom.width" = 105;
        })
        (field "Available" {
          unit = "bytes";
          "custom.width" = 120;
        })
        (field "Access" {
          "custom.width" = 110;
          mappings = [
            {
              type = "value";
              options = {
                "0".text = "Writable";
                "1".text = "Read only";
              };
            }
          ];
        })
        (field "Inodes" {
          decimals = 1;
          unit = "percent";
          "custom.width" = 90;
        })
      ]
      [
        {
          displayName = "Full";
          desc = true;
        }
      ];
  history =
    name: unit: expr:
    lib.recursiveUpdate (chart name unit expr driveName) {
      options.legend = {
        displayMode = "table";
        placement = "right";
        calcs = [ "last" ];
      };
    };
  latency =
    op: count: history "Average ${op} latency" "s" "${rate "${op}_time_seconds"} / (${count} > 0)";
  # Attach rounded GB labels only to the instant overview. Each count is
  # one, so the joins preserve the percentage that drives the tile colors.
  gbLabel = name: expr: ''
    count_values by (instance, device, mountpoint) ("${name}", round((${expr}) / 1e7) / 100)
  '';
  overview = ''
    sort_desc(
      topk(6, ${pressure} and ${writable})
      * on(instance, device, mountpoint) group_left(usedGB) ${gbLabel "usedGB" used}
      * on(instance, device, mountpoint) group_left(totalGB) ${gbLabel "totalGB" size}
    )
  '';
  # One panel per selected machine. Each tile is a mount, with a fixed
  # footprint because dataset capacities can overlap.
  tiles =
    lib.recursiveUpdate
      (ui.value "$machine · writable mounts · used / total GB" "percent" overview
        "{{mountpoint}} · {{usedGB}} / {{totalGB}} GB"
      )
      {
        repeat = "machine";
        repeatDirection = "h";
        maxPerRow = 2;
        description = "Six fullest writable mounts on this machine. GB shows used / total. The percentage also includes reserved space. Amber starts at 80%, red at 90%.";
        fieldConfig.defaults = {
          decimals = 1;
          color.mode = "thresholds";
          thresholds = percentBar.thresholds // {
            steps = [
              {
                color = "#204263";
                value = null;
              }
              {
                color = "#126D70";
                value = 40;
              }
              {
                color = "#945B15";
                value = 80;
              }
              {
                color = "#A23349";
                value = 90;
              }
            ];
          };
        };
        options = {
          colorMode = "background";
          justifyMode = "center";
          text = {
            titleSize = 12;
            valueSize = 28;
          };
        };
      };
  # A text panel can interpolate variables, but cannot render data frames.
  # Refresh with the time range and never accept map readings from the URL.
  mapVariable = name: expr: {
    inherit name datasource;
    type = "query";
    hide = 2;
    refresh = 2;
    skipUrlSync = true;
    # Grafana's classic query_result parser matches a single line.
    query = "query_result(" + lib.replaceStrings [ "\n" ] [ " " ] expr + ")";
    regex = ''/display="(?<value>[0-9.]+);(?<text>[^"]+)"/'';
  };
  layout = {
    type = "text";
    title = "Physical layout · select a group or drive for live I/O";
    description = "Bars show mounted filesystem usage at the end of the selected time range. Full includes reserved space. ZFS datasets share space. Drive cards show surveyed disk sizes, including logical RAID volumes. Verify device names in the live inventory below.";
    options = {
      mode = "html";
      content = storageMap;
    };
  };
  gauge = ui.meter 100 80 90;
  pools =
    lib.recursiveUpdate
      (ui.state "ZFS · online" ''node_zfs_zpool_state{${node},state="online"}''
        "{{instance}} · {{zpool}}"
      )
      {
        options.text.valueSize = 20;
        fieldConfig.defaults.mappings = [
          {
            type = "value";
            options = {
              "0" = {
                text = "Check";
                color = "red";
              };
              "1" = {
                text = "Online";
                color = "#39B7A0";
              };
            };
          }
        ];
      };
in
{
  uid = "arbor-disks";
  title = "Disks & storage";
  pages = lib.optionalAttrs (storageTreemap != null) { treemap = storageTreemap; };
  variables = [
    (variable "machine" "Machine" ''label_values(up{job="node"}, instance)'')
    (variable "drive" "Drive · I/O" "label_values(node_disk_info{${drives}}, device)")
    (variable "mount" "Mount · capacity"
      "label_values(node_filesystem_size_bytes{${mounts}}, mountpoint)"
    )
  ]
  ++ lib.mapAttrsToList mapVariable storageMapQueries;
  panels = ui.rows (
    [
      [
        4
        [
          4
          (ui.state "Reporting" "up{${node}}" host)
        ]
        [
          4
          (ui.value "Drives" "short" "count by(instance) (${info})" host)
        ]
        [
          9
          pools
        ]
        [
          7
          (ui.value "Free on fullest writable mount" "bytes"
            "${avail} and topk by(instance) (1, ${pressure} and ${writable})"
            mountName
          )
        ]
      ]
    ]
    ++ lib.optional (storageMap != "") [
      (if storageMapQueries == { } then 14 else 20)
      [
        24
        layout
      ]
    ]
    ++ [
      [
        7
        [
          24
          tiles
        ]
      ]
      [
        16
        [
          24
          inventory
        ]
      ]
      [
        9
        [
          12
          (gauge (
            chart "Fullest writable mounts · top 8" "percent" "sort_desc(topk(8, ${pressure} and ${writable}))"
              mountName
          ))
        ]
        [
          12
          (gauge (chart "Busiest drives · top 8" "percent" "sort_desc(topk(8, ${current busy}))" driveName))
        ]
      ]
      [
        15
        [
          24
          capacity
        ]
      ]
      [
        9
        [
          12
          (chart "Available space · 5 fullest writable mounts" "bytes"
            "(${avail} and ${writable}) and ${fullest}"
            mountName
          )
        ]
        [
          12
          (history "Drive busy time" "percent" busy)
        ]
      ]
      [
        9
        [
          12
          (history "Read throughput" "Bps" readBytes)
        ]
        [
          12
          (history "Write throughput" "Bps" writeBytes)
        ]
      ]
      [
        9
        [
          12
          (history "Read operations" "iops" reads)
        ]
        [
          12
          (history "Write operations" "iops" writes)
        ]
      ]
      [
        9
        [
          12
          (latency "read" reads)
        ]
        [
          12
          (latency "write" writes)
        ]
      ]
      [
        9
        [
          12
          (history "Average queue depth" "short" (rate "io_time_weighted_seconds"))
        ]
        [
          12
          (ui.stepped (chart "Visible drives over time" "short" "count by(instance) (${info})" host))
        ]
      ]
    ]
  );
}
