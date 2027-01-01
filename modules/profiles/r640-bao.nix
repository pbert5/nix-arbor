{
  config,
  inputs,
  pkgs,
  ...
}:
let
  slot = "arbor-bao-proof";
  witness = "/run/arbor-clock/trusted";
  verifier = "/run/arbor-bao-proof/htpasswd";
in
{
  imports = [ inputs.self.nixosModules.arborBaoDelivery ];

  assertions = [
    {
      assertion = config.networking.hostName == "r640-0" && config.swapDevices == [ ];
      message = "The R640 Bao profile requires its dedicated host and disabled swap.";
    }
    {
      assertion = builtins.elem "wheel" config.users.users.ash.extraGroups;
      message = "Retain Ash's existing full sudo access alongside the installed Registry adapter.";
    }
  ];

  environment.systemPackages = [
    pkgs.age
    pkgs.apacheHttpd
    (pkgs.writeShellApplication {
      name = "arbor-bao-init-custody";
      runtimeInputs = [
        config.cluster.registry.runtime.runtimePackage
        pkgs.age
        pkgs.coreutils
        pkgs.jq
      ];
      text = ''
        set +x
        umask 077
        ulimit -c 0
        if (( EUID != 0 || $# != 4 )); then
          echo "Run as root with four distinct public age recipients for shares 1–3 and bootstrap." >&2
          exit 2
        fi
        for recipient in "$@"; do
          [[ $recipient =~ ^age1[a-z0-9]+$ ]]
          age -r "$recipient" </dev/null >/dev/null
        done
        test "$(printf '%s\n' "$@" | sort -u | wc -l)" = 4
        test ! -e /var/lib/arbor-bao-local/ready
        arbor-bao-local health | jq -e '.state == "absent"' >/dev/null
        cd /run
        mkdir -m 0700 arbor-bao-custody
        cd arbor-bao-custody
        # The init response crosses a pipe into this shell only. Retain
        # independently encrypted envelopes in tmpfs even on interruption.
        unset custody
        custody=$(arbor-bao-local init 3>&1 >/dev/null)
        encrypt_field() {
          printf '%s' "$custody" | jq -er "$1 | strings | select(length > 0)" | age -r "$2" > "$3.age"
        }
        encrypt_field '.keys_base64[0]' "$1" share-1
        encrypt_field '.keys_base64[1]' "$2" share-2
        encrypt_field '.keys_base64[2]' "$3" share-3
        encrypt_field '.root_token' "$4" bootstrap
        unset custody
        echo "Deliver each encrypted envelope in /run/arbor-bao-custody to its assigned custodian before reboot."
      '';
    })
  ];

  # Local commissioning only. The paired delivery engine requires the
  # *other* peer as issuer, so no peer can issue into this slot.
  cluster.baoLocal.slots = [ slot ];
  cluster.baoDelivery = {
    slots.${slot} = "r640-0";
    notifySlots = [ slot ];
    clockWitness = witness;
  };

  # The verifier is staged manually for a generated proof source only.
  # Never claim issuer verification for arbitrary Registry credentials.
  users = {
    users.ash.extraGroups = [ "arbor-operators" ];
    groups.${slot} = { };
    users.${slot} = {
      isSystemUser = true;
      group = slot;
    };
  };
  systemd = {
    tmpfiles.rules = [ "d /run/arbor-bao-proof 0750 root ${slot} -" ];
    services.${slot} = {
      unitConfig.ConditionFileNotEmpty = verifier;
      serviceConfig = {
        Type = "notify";
        NotifyAccess = "all";
        User = slot;
        Group = slot;
        TimeoutStartSec = "10s";
        PrivateNetwork = true;
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        LimitCORE = 0;
        StandardOutput = "null";
        StandardError = "null";
      };
      script = ''
        ${pkgs.apacheHttpd}/bin/htpasswd -vi ${verifier} proof < "$CREDENTIALS_DIRECTORY/arbor"
        ${pkgs.systemd}/bin/systemd-notify --ready
        exec ${pkgs.coreutils}/bin/sleep infinity
      '';
    };

    # Observe independent authenticated UTC samples. Keep the host's
    # timesyncd configuration and never step its clock from this service.
    services.arbor-clock = {
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      serviceConfig = {
        Type = "oneshot";
        RuntimeDirectory = "arbor-clock";
        RuntimeDirectoryPreserve = true;
        TimeoutStartSec = "40s";
        CapabilityBoundingSet = "";
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        ProtectClock = true;
        PrivateTmp = true;
      };
      script = ''
        set -euo pipefail
        check_source() {
          ${pkgs.chrony}/bin/chronyd -Q -d -t 15 "server $1 nts iburst" "maxdistance 3" 2>&1 |
            ${pkgs.gawk}/bin/awk '
              $2 == "System" && $3 == "clock" && $4 == "wrong" && $5 == "by" &&
              $6 ~ /^-?[0-9]+[.][0-9]+$/ && $6 > -5 && $6 < 5 && $7 == "seconds" { ok = 1 }
              END { exit !ok }
            '
        }
        if check_source time.cloudflare.com && check_source sth1.nts.netnod.se; then
          ${pkgs.coreutils}/bin/touch ${witness}
        else
          ${pkgs.coreutils}/bin/rm -f ${witness}
          echo "Arbor delivery suspended until both NTS sources verify UTC." >&2
        fi
      '';
    };
    timers.arbor-clock = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "30s";
        OnClockChange = true;
        OnUnitInactiveSec = "5min";
        AccuracySec = "1s";
      };
    };
  };
}
