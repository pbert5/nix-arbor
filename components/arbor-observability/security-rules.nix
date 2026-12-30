{ lib, expected }:
let
  expectedChecks = lib.concatLists (
    lib.mapAttrsToList (
      instance:
      map (check: {
        record = "arbor_security_check_expected";
        expr = "vector(1)";
        labels = { inherit instance check; };
      })
    ) expected
  );
in
{
  name = "arbor-security";
  rules = expectedChecks ++ [
    {
      record = "arbor_security_check_state";
      expr = ''
        max by(instance, check) (
          arbor_security_check_success{job="node"}
          and on(instance, check) (time() - arbor_security_check_timestamp_seconds{job="node"} < 180)
          and on(instance, check) (time() - arbor_security_check_timestamp_seconds{job="node"} > -60)
          and on(instance, check) arbor_security_check_expected
        )
        or on(instance, check) (arbor_security_check_expected * -1)
      '';
    }
    {
      alert = "SecurityControlFailed";
      expr = "arbor_security_check_state == 0";
      "for" = "5m";
      labels.severity = "warning";
      annotations.summary = "{{ $labels.instance }} security check {{ $labels.check }} is failing";
      annotations.description = "Inspect the matching control in the Arbor observability runbook.";
    }
    {
      alert = "SecurityTelemetryMissing";
      expr = "arbor_security_check_state == -1";
      "for" = "5m";
      labels.severity = "warning";
      annotations.summary = "{{ $labels.instance }} has no fresh result for {{ $labels.check }}";
      annotations.description = "Check the node target, its Arbor security sampler, and whether the control has run.";
    }
  ];
}
