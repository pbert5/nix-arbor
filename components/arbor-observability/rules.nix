{
  groups = [
    {
      name = "arbor";
      rules = [
        {
          alert = "NodeExporterDown";
          expr = ''up{job="node"} == 0'';
          "for" = "5m";
          labels.severity = "warning";
          annotations.summary = "{{ $labels.instance }} node metrics are unreachable";
        }
        {
          alert = "ServiceProbeFailed";
          expr = ''probe_success{job="http-probe"} == 0'';
          "for" = "5m";
          labels.severity = "warning";
          annotations.summary = "{{ $labels.service }} {{ $labels.route }} probe failed on {{ $labels.host }}";
        }
        {
          alert = "BlackboxProbeUnavailable";
          expr = ''up{job="http-probe"} == 0'';
          "for" = "5m";
          labels.severity = "warning";
          annotations.summary = "Cannot collect {{ $labels.service }} {{ $labels.route }} probe metrics";
        }
        {
          alert = "MonitoringComponentDown";
          expr = ''up{job="arbor-monitoring"} == 0'';
          "for" = "5m";
          labels.severity = "warning";
          annotations.summary = "Cannot collect metrics from {{ $labels.instance }}";
        }
        {
          alert = "NodeFilesystemLow";
          expr = ''
            (node_filesystem_avail_bytes{job="node",fstype!~"tmpfs|devtmpfs|overlay|squashfs|ramfs|autofs"}
              / node_filesystem_size_bytes{job="node"} < 0.1)
            and on(instance, device, mountpoint) (node_filesystem_readonly{job="node"} == 0)
          '';
          "for" = "15m";
          labels.severity = "warning";
          annotations.summary = "{{ $labels.instance }} {{ $labels.mountpoint }} has less than 10% available";
        }
      ];
    }
  ];
}
