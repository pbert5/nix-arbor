{ lib, pkgs }:
let
  systemd = pkgs.writeShellScriptBin "systemctl" ''
    if [[ "$1" == "--quiet" ]]; then
      exit "$TIMER_STATUS"
    fi
    now="$(${lib.getExe' pkgs.coreutils "date"} '+%a %Y-%m-%d %H:%M:%S %Z')"
    if [[ "$2" == *.timer ]]; then
      printf '%s\n' "${"$"}{TIMER_ENABLED-$now}"
      exit
    fi
    printf '%s\n' "LoadState=loaded" "ActiveState=$SCAN_STATE" \
      "Result=$SCAN_RESULT" "ExecMainExitTimestamp=${"$"}{EXIT_TIMESTAMP-$now}" \
      "StateChangeTimestamp=${"$"}{STATE_CHANGED-$now}"
  '';
  scripts = import ../../config/services/observability-security.nix {
    inherit lib;
    address = "100.64.0.1";
    remote = false;
  };
  fixture =
    name:
    pkgs.writeShellScript "arbor-test-${name}" (
      scripts.${name} {
        pkgs = pkgs // {
          inherit systemd;
        };
      }
    );
in
pkgs.runCommand "arbor-observability-eval" { } ''
  expected_exit() {
    local expected="$1" command="$2" actual=0
    "$command" || actual="$?"
    if [[ "$actual" != "$expected" ]]; then
      echo "Expected $command to exit $expected but got $actual" >&2
      exit 1
    fi
  }
  for check in ${fixture "clamav-update"} ${fixture "clamav-staging-scan"}; do
    export TIMER_STATUS=0 SCAN_STATE=inactive SCAN_RESULT=success
    expected_exit 0 "$check"
    EXIT_TIMESTAMP="" expected_exit 3 "$check"
    case "$check" in
      *-clamav-update) elapsed='70 minutes ago' ;;
      *-clamav-staging-scan) elapsed='25 hours ago' ;;
    esac
    enabled="$(LC_ALL=C TZ=UTC date --date="$elapsed" '+%a %Y-%m-%d %H:%M:%S %Z')"
    EXIT_TIMESTAMP="" TIMER_ENABLED="$enabled" expected_exit 3 "$check"
    EXIT_TIMESTAMP="" TIMER_ENABLED='2000-01-01 00:00:00 UTC' expected_exit 2 "$check"
    EXIT_TIMESTAMP='2099-01-01 00:00:00 UTC' expected_exit 2 "$check"
    EXIT_TIMESTAMP='2000-01-01 00:00:00 UTC' expected_exit 1 "$check"
    SCAN_STATE=activating expected_exit 3 "$check"
    SCAN_STATE=activating STATE_CHANGED='2000-01-01 00:00:00 UTC' expected_exit 1 "$check"
    SCAN_STATE=failed SCAN_RESULT=exit-code expected_exit 1 "$check"
    TIMER_STATUS=3 expected_exit 1 "$check"
  done
  touch "$out"
''
