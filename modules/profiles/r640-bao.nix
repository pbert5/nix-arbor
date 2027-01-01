{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  slot = "arbor-bao-proof";
  witness = "/run/arbor-clock/trusted";
  verifier = "/var/lib/arbor-bao-proof/verifier.json";
  python = pkgs.python3.withPackages (p: [ p.pynacl ]);
  proof = pkgs.writeShellScript "arbor-bao-proof-issuer" ''
    exec ${python}/bin/python3 -B ${./bao-proof.py} "$@"
  '';
  registry = inputs.arbor-registry;
  runtime =
    assert registry.rev == "4729ef26f99c826e8c915217c9d2ae3ff279e72b";
    registry.packages.${pkgs.stdenv.hostPlatform.system}.default.overrideAttrs (old: {
      src = pkgs.applyPatches {
        name = "arbor-registry-local-issuers";
        inherit (old) src;
        patches = [ ./registry-local-issuers.patch ];
      };
    });
in
{
  imports = [
    inputs.self.nixosModules.arborBaoDelivery
    {
      options.arbor.bao.issuerHooks = lib.mkOption {
        type = lib.types.attrsOf lib.types.path;
        default = { };
        description = "Fixed local issuer programs by exact Registry credential alias.";
      };
    }
  ];
  arbor.bao.issuerHooks.arbor-proof = proof;
  environment.etc."arbor-issuer-hooks.json".text = builtins.toJSON config.arbor.bao.issuerHooks;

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
    (lib.hiPrio runtime)
    (pkgs.writeShellApplication {
      name = "arbor-bao-export-custody";
      runtimeInputs = [
        runtime
        pkgs.systemd
        pkgs.age
        pkgs.coreutils
        pkgs.jq
        pkgs.util-linux
      ];
      text = ''
        set +x
        umask 077
        ulimit -c 0
        (( EUID == 0 && $# == 3 ))
        test "$(findmnt -no FSTYPE -T /run)" = tmpfs
        test "$(wc -l < /proc/swaps)" = 1
        exec 9>/run/arbor-bao-bootstrap.lock
        flock -x 9
        arbor-bao-local health | jq -e '.state == "ready"' >/dev/null
        file=/var/lib/arbor-bao-custody/vault.cred
        test "$(sha256sum "$file" | cut -d' ' -f1)" = "$(< /var/lib/arbor-bao-local/host-custody)"
        for recipient in "$@"; do
          [[ $recipient =~ ^age1[a-z0-9]+$ ]]
          age -r "$recipient" </dev/null >/dev/null
        done
        test "$(printf '%s\n' "$@" | sort -u | wc -l)" = 3
        dir=$(mktemp -d /run/arbor-bao-export.XXXXXX)
        i=0
        for recipient in "$@"; do
          systemd-creds decrypt --name=arbor-bao-vault "$file" - |
            jq -er --argjson i "$i" 'select(keys == ["keys_base64"]) | .keys_base64[$i] | strings | select(length > 0)' |
            age -r "$recipient" > "$dir/share-$((i+1)).age"
          i=$((i+1))
        done
        echo "$dir"
      '';
    })
    (pkgs.writeShellApplication {
      name = "arbor-bao-init-custody";
      runtimeInputs = [
        config.cluster.registry.runtime.runtimePackage
        pkgs.age
        pkgs.coreutils
        pkgs.jq
        pkgs.util-linux
      ];
      text = ''
        set +x
        umask 077
        ulimit -c 0
        (( EUID == 0 ))
        test "$(findmnt --noheadings --output FSTYPE --target /run)" = tmpfs
        test "$(wc -l < /proc/swaps)" = 1
        cd /run
        if [[ ''${1:-} == --resume ]]; then
          (( $# == 1 ))
          cd arbor-bao-custody
          test "$(stat -c '%u:%a' .)" = 0:700
          exec 9>lock
          flock -n 9
          test "$(stat -c '%u:%a' pending)" = 0:600
          mapfile -t recipients < recipients
          set -- "''${recipients[@]}"
          resume=1
        else
          resume=0
        fi
        if (( $# != 4 )); then
          echo "Run as root with four distinct public age recipients for shares 1–3 and bootstrap." >&2
          exit 2
        fi
        for recipient in "$@"; do
          [[ $recipient =~ ^age1[a-z0-9]+$ ]]
          age -r "$recipient" </dev/null >/dev/null
        done
        test "$(printf '%s\n' "$@" | sort -u | wc -l)" = 4
        if (( ! resume )); then
          test ! -e /var/lib/arbor-bao-local/ready
          arbor-bao-local health | jq -e '.state == "absent"' >/dev/null
          mkdir -m 0700 arbor-bao-custody
          cd arbor-bao-custody
          exec 9>lock
          flock -n 9
          printf '%s\n' "$@" > recipients
          # Preserve the response across an interrupted encryption pass.
          # Never run init on resume, even if the response is incomplete.
          trap "" HUP INT TERM
          arbor-bao-local init 3>pending
          trap - HUP INT TERM
        fi
        jq -e '(.keys_base64|length) == 3 and (.root_token|length) > 0' pending >/dev/null
        encrypt_field() {
          jq -er "$1 | strings | select(length > 0)" pending | age -r "$2" > "$3.tmp"
          mv -T "$3.tmp" "$3.age"
        }
        encrypt_field '.keys_base64[0]' "$1" share-1
        encrypt_field '.keys_base64[1]' "$2" share-2
        encrypt_field '.keys_base64[2]' "$3" share-3
        encrypt_field '.root_token' "$4" bootstrap
        unlink pending
        echo "Deliver each encrypted envelope in /run/arbor-bao-custody to its assigned custodian before reboot."
      '';
    })
  ];

  # Local commissioning only. The paired delivery engine requires the
  # *other* peer as issuer, so no peer can issue into this slot.
  cluster = {
    registry.runtime.runtimePackage = lib.mkForce runtime;
    baoLocal.slots = [ slot ];
    baoDelivery = {
      slots.${slot} = "r640-0";
      notifySlots = [ slot ];
      clockWitness = witness;
    };
  };

  # Only the explicit arbor-proof source updates this local verifier.
  # Never claim issuer verification for arbitrary Registry credentials.
  users = {
    users.ash.extraGroups = [ "arbor-operators" ];
    groups.${slot} = { };
    users.${slot} = {
      isSystemUser = true;
      group = slot;
    };
  };
  # Authorize first initialization only during a real switch. Also run on
  # unchanged generations, where NixOS normally skips unchanged oneshots.
  system.activationScripts.arbor-bao-bootstrap.text = ''
    if [ "''${NIXOS_ACTION:-}" = switch ]; then
      # Bind authorization to the lifetime of this switch process.
      printf '%s %s\n' "$PPID" "$(cut -d ' ' -f 22 /proc/$PPID/stat)" > /run/arbor-bao-switch
      echo arbor-bao-bootstrap.service >> /run/nixos/activation-restart-list
    fi
  '';
  systemd = {
    tmpfiles.rules = [ "d /var/lib/arbor-bao-proof 0750 root ${slot} -" ];
    services = {
      arbor-bao-bootstrap = {
        description = "Commission or reopen the R640 OpenBao vault";
        wantedBy = [
          "multi-user.target"
          "arbor-bao.service"
        ];
        requires = [ "arbor-bao.service" ];
        after = [ "arbor-bao.service" ];
        partOf = [ "arbor-bao.service" ];
        path = [
          runtime
          pkgs.systemd
          pkgs.util-linux
          pkgs.bash
        ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          StateDirectory = "arbor-bao-custody";
          StateDirectoryMode = "0700";
          UMask = "0077";
          LimitCORE = 0;
          ProtectHome = true;
          ProtectSystem = "strict";
          ReadWritePaths = [
            "/var/lib/arbor-bao-local"
            "/var/lib/systemd"
            "/run"
          ];
          PrivateTmp = true;
          NoNewPrivileges = true;
          TimeoutStartSec = "240s";
          ExecStart = "${pkgs.python3}/bin/python3 -I ${./bao-bootstrap.py}";
        };
      };
      ${slot} = {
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
          ${proof} check < "$CREDENTIALS_DIRECTORY/arbor"
          ${pkgs.systemd}/bin/systemd-notify --ready
          exec ${pkgs.coreutils}/bin/sleep infinity
        '';
      };

      # Observe independent authenticated UTC samples. Keep the host's
      # timesyncd configuration and never step its clock from this service.
      arbor-clock = {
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
