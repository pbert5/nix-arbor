{
  config,
  lib,
  pkgs,
  ...
}:
let
  server = builtins.elem "server" config.arbor.machine.profiles;
  timer = calendar: {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = calendar;
      Persistent = true;
      RandomizedDelaySec = "2h";
    };
  };
  scan = name: {
    Type = "oneshot";
    StateDirectory = "arbor-${name}";
    StateDirectoryMode = "0700";
    UMask = "0077";
    PrivateTmp = true;
    NoNewPrivileges = true;
    Nice = 10;
    TimeoutStartSec = "2h";
    StandardOutput = "null";
  };
in
{
  environment.systemPackages = [ pkgs.lynis ];

  security.auditd = lib.mkIf server {
    enable = true;
    settings = {
      max_log_file = 32;
      num_logs = 5;
      max_log_file_action = "ROTATE";
    };
  };
  security.audit = lib.mkIf server {
    enable = true;
    # Include both legacy and modern UID calls on 32-bit x86.
    rules =
      lib.concatMap
        (
          arch:
          let
            rule = "-a always,exit -F arch=${arch}";
            uidCalls =
              "setuid,setreuid,setresuid" + lib.optionalString (arch == "b32") ",setuid32,setreuid32,setresuid32";
          in
          [
            "${rule} -F path=/etc/passwd -F perm=wa -k arbor-identity"
            "${rule} -F path=/etc/group -F perm=wa -k arbor-identity"
            "${rule} -F path=/etc/shadow -F perm=wa -k arbor-identity"
            "${rule} -F dir=/etc/ssh -F perm=wa -k arbor-ssh"
            "${rule} -S ${uidCalls} -F auid>=1000 -F auid!=unset -F euid=0 -F success=1 -k arbor-privilege"
          ]
        )
        [
          "b64"
          "b32"
        ];
  };

  systemd.timers.arbor-lynis = timer "monthly";
  systemd.services.arbor-lynis = {
    description = "Audit local host configuration with Lynis";
    serviceConfig = scan "lynis";
    script = ''
      export PATH="/run/current-system/sw/bin:$PATH"
      cd "$STATE_DIRECTORY"
      touch incomplete
      rm -f report.new
      ${pkgs.lynis}/bin/lynis audit system --cronjob --log-file "$PWD/lynis.log" --report-file "$PWD/report.new"
      grep -q '^report_datetime_end=.' report.new
      ${pkgs.gawk}/bin/awk '/^warning\[\]=/ { n++ } END { print n+0 }' report.new > count.new
      mv -f report.new report
      mv -f count.new count
      rm incomplete
    '';
  };

  systemd.timers.arbor-vulnix = timer "weekly";
  systemd.services.arbor-vulnix = {
    description = "Check the active NixOS closure against NVD";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    serviceConfig = scan "vulnix" // {
      DynamicUser = true;
      CacheDirectory = "arbor-vulnix";
      CacheDirectoryMode = "0700";
      ProtectHome = true;
    };
    path = [ config.nix.package ];
    script = ''
      cd "$STATE_DIRECTORY"
      touch incomplete
      status=0
      ${pkgs.vulnix}/bin/vulnix --system --json --cache-dir "$CACHE_DIRECTORY" > report.new || status=$?
      # 2 can mean either findings or an error. Publish only a complete result.
      ${lib.getExe pkgs.jq} -es --argjson status "$status" '
        length == 1 and (.[0] | type == "array" and
          (if $status == 0 then length == 0
           else $status == 2 and length > 0 and
             all(.[]; .affected_by | type == "array" and length > 0)
           end))' report.new
      ${lib.getExe pkgs.jq} 'length' report.new > count.new
      mv -f report.new report
      mv -f count.new count
      rm incomplete
    '';
  };
}
