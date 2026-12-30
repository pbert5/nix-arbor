{
  config,
  lib,
  pkgs,
  ...
}:
let
  checks = config.arbor.observability.node.securityChecks;
  directory = "arbor-security-observability";
in
{
  options.arbor.observability.node.securityChecks = lib.mkOption {
    type = lib.types.attrsOf lib.types.package;
    default = { };
    description = ''
      Executable checks sampled locally by a root-owned systemd unit. Exit zero
      for healthy, one for failing, three for awaiting a known expected result,
      and any other status for unknown. Only check names, results and sample
      timestamps are exported.
    '';
  };

  config = lib.mkIf (config.arbor.observability.node.enable && checks != { }) {
    assertions = [
      {
        assertion = lib.all (name: builtins.match "[a-z][a-z0-9-]*" name != null) (
          builtins.attrNames checks
        );
        message = "Arbor security check names must be lowercase labels.";
      }
    ];
    services.prometheus.exporters.node.extraFlags = [
      "--collector.textfile.directory=/run/${directory}"
    ];
    systemd.services.${directory} = {
      description = "Sample Arbor security controls for Node Exporter";
      path = [ pkgs.coreutils ];
      serviceConfig = {
        Type = "oneshot";
        RuntimeDirectory = directory;
        RuntimeDirectoryMode = "0755";
        RuntimeDirectoryPreserve = "yes";
        ProtectHome = true;
        ProtectSystem = "strict";
        PrivateTmp = true;
        NoNewPrivileges = true;
      };
      script = ''
        sample="$(mktemp "$RUNTIME_DIRECTORY/.security.XXXXXX")"
        trap 'rm -f "$sample"' EXIT
        check() {
          local label="$1" command="$2" result
          if timeout 5s "$command" >/dev/null 2>&1; then
            result=1
          else
            case $? in
              1) result=0 ;;
              3) result=2 ;;
              *) return 0 ;;
            esac
          fi
          printf 'arbor_security_check_result{check="%s"} %s\n' "$label" "$result"
          printf 'arbor_security_check_timestamp_seconds{check="%s"} %s\n' "$label" "$(date +%s)"
        }
        {
          ${lib.concatMapAttrsStringSep "\n" (
            label: command: "check ${lib.escapeShellArg label} ${lib.escapeShellArg (toString command)}"
          ) checks}
        } > "$sample"
        chmod 0644 "$sample"
        mv -f "$sample" "$RUNTIME_DIRECTORY/security.prom"
      '';
    };
    systemd.timers.${directory} = {
      description = "Refresh Arbor security telemetry every minute";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "15s";
        OnUnitActiveSec = "1min";
        AccuracySec = "5s";
      };
    };
  };
}
