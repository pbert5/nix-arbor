{
  lib,
  panel,
  snapshot,
  timeline,
  status,
  securityState,
}:
let
  # A row is a height and a list of [ width panel ] cells. Reject overflow at evaluation.
  rows =
    specs:
    let
      row =
        acc: spec:
        let
          h = builtins.head spec;
          cell =
            line: pair:
            let
              w = builtins.head pair;
              entry = builtins.elemAt pair 1;
            in
            {
              x = line.x + w;
              panels = line.panels ++ [
                (
                  entry
                  // {
                    gridPos = {
                      inherit w h;
                      inherit (line) x;
                      inherit (acc) y;
                    };
                  }
                )
              ];
            };
          result = lib.foldl' cell {
            x = 0;
            panels = [ ];
          } (builtins.tail spec);
        in
        assert result.x == 24;
        {
          y = acc.y + h;
          panels = acc.panels ++ result.panels;
        };
    in
    (lib.foldl' row {
      y = 0;
      panels = [ ];
    } specs).panels;
  host = "{{instance}}";
  colors = {
    "r640-0" = "#45CADA";
    "t320-0" = "#AD90FF";
    direct = "#45CADA";
    proxy = "#AD90FF";
    saves = "#45CADA";
    states = "#AD90FF";
    ROMs = "#45CADA";
    Gangs = "#EFB35A";
    Campaigns = "#AD90FF";
    firing = "#FF7085";
    resolved = "#56C6A0";
    "200" = "#56C6A0";
    "404" = "#FFBE58";
    "500" = "#FA667A";
  };
  overrides = lib.mapAttrsToList (name: color: {
    matcher = {
      id = "byName";
      options = name;
    };
    properties = [
      {
        id = "color";
        value = {
          mode = "fixed";
          fixedColor = color;
        };
      }
    ];
  }) colors;
  chart =
    title: unit: expr: legend:
    (panel title unit expr legend)
    // {
      fieldConfig = {
        inherit overrides;
        defaults = {
          inherit unit;
          color.mode = "palette-classic";
          custom = {
            lineWidth = 2;
            fillOpacity = 18;
            gradientMode = "opacity";
            showPoints = "never";
            spanNulls = false;
            axisBorderShow = false;
          };
        };
      };
      options = {
        legend = {
          displayMode = "list";
          placement = "bottom";
          showLegend = true;
        };
        tooltip = {
          mode = "multi";
          sort = "desc";
        };
      };
    };
  stepped =
    entry: lib.recursiveUpdate entry { fieldConfig.defaults.custom.lineInterpolation = "stepAfter"; };
  bars =
    entry:
    lib.recursiveUpdate entry {
      fieldConfig.defaults.custom = {
        drawStyle = "bars";
        stacking = {
          mode = "normal";
          group = "A";
        };
        fillOpacity = 80;
        lineWidth = 0;
        gradientMode = "none";
      };
    };
  value =
    title: unit: expr: legend:
    snapshot (panel title unit expr legend);
  # A range stat uses the final sample, never lastNotNull across an outage.
  spark =
    title: unit: expr: legend:
    (chart title unit expr legend)
    // {
      type = "stat";
      options = {
        graphMode = "area";
        wideLayout = false;
        text = {
          titleSize = 13;
          valueSize = 29;
        };
        colorMode = "value";
        textMode = "value_and_name";
        reduceOptions = {
          calcs = [ "last" ];
          fields = "";
          values = false;
        };
      };
    };
  binary =
    title: expr: legend:
    status "Failed" "OK" (panel title "short" expr legend);
  state =
    title: expr: legend:
    snapshot (binary title expr legend);
  strip =
    title: expr: legend:
    timeline (binary title expr legend);
  explain = description: entry: entry // { inherit description; };
  meter =
    max: orange: red: entry:
    lib.recursiveUpdate (snapshot entry) {
      type = "bargauge";
      fieldConfig.overrides = [ ];
      options = {
        orientation = "horizontal";
        displayMode = "basic";
        showUnfilled = true;
      };
      fieldConfig.defaults = {
        min = 0;
        inherit max;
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
              value = orange;
            }
            {
              color = "red";
              value = red;
            }
          ];
        };
      };
    };
in
{
  inherit
    rows
    panel
    chart
    snapshot
    value
    spark
    stepped
    bars
    state
    strip
    timeline
    securityState
    host
    explain
    meter
    ;
}
