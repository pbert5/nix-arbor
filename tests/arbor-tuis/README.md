# Installed terminal acceptance

The NixOS test in this directory uses a **simulated Registry adapter**. It
exercises the packaged commands, sudo policy, separate helper PTY, launcher
resolution, error handling and redaction. It does not exercise Registry or
OpenBao authorization. Build it against the current root nixpkgs and the exact
candidate Manager checkout. Supply absolute paths to both checkout inputs in
the evaluation environment.

```sh
NIX_ARBOR_TEST_ROOT="$root" NIX_ARBOR_TEST_MANAGER="$manager" nix build \
  --impure --no-link --expr '
    let
      root = builtins.getFlake ("git+file://" + builtins.getEnv "NIX_ARBOR_TEST_ROOT");
      manager = builtins.getFlake ("git+file://" + builtins.getEnv "NIX_ARBOR_TEST_MANAGER");
      pkgs = root.inputs.nixpkgs.legacyPackages.x86_64-linux;
    in import (root.outPath + "/tests/arbor-tuis") { inherit pkgs manager; }
  '
```

## Real backend sequence for the offline integration VM

1. Start all isolated backends with the real adapter and a disposable
   credential slot. Block GitHub and public network access. Start each TUI
   as the test user from a fresh empty directory. Assert the Admin UI UID;
   prove the protected helper runs as the Registry service account. Verify
   Explorer with a user outside the operator group.
2. In Explorer, record the installed build and all configured machines.
   Open the Nodes tab and inspect an observed identity and a configured but
   unobserved identity. Use the Registry and Delivery tabs before any
   pairing or grant; confirm their evidence agrees with the daemon.
3. In Admin, inspect both identities. If the two independent roots have
   not yet been commissioned, initialize them separately. Inspect their
   fingerprints and verify the Registry still holds separate identities.
   Open step 8 on both systems. Compare the paired identities with the
   other operator. Use Offer and Accept in parallel PTYs, entering the
   pairing code only in the fixed helper. Use Confirm on both systems
   after completing the helper prompts. Compare the active digests.
   Cancel a second preview and show that the relationship state stays fixed.
4. In Admin step 9, generate one synthetic source or import it through
   the protected helper. Test import with a unique synthetic marker. List
   and inspect the credential. Open Grant, check issuer and recipient
   fingerprints, scope, slot, expiry, effect and revision. Cancel once.
   Prepare another preview and advance the underlying revision before
   applying it. Expect a refresh requirement and prove the prior preview
   made no change. Open a fresh preview and apply the intended grant.
5. Use Explorer with the normal account to inspect the accepted grant and
   stages. Correlate Activated with the actual consumer service. Retry an
   authorized transient delivery failure and verify receipt readback.
   Visit the unrelated node and unrelated service and confirm neither can
   access the value. Repeat with Rotate and Revoke. Trace the new version
   and withdrawal separately, including pending issuer invalidation.
   Disconnect the recipient before the issuer records denial. Compare an
   ordinary stale activation with an unconfirmed withdrawal in Explorer.
   Check that the old activation remains available as the last receipt and
   cannot authorize a delivery. Exercise key retirement and restart while
   disconnected. Reconnect, verify the matching signed withdrawal and
   confirm the grant summary changes to withdrawn. A receipt for a different
   release or stale revision must leave withdrawal unconfirmed.
6. Attempt a protected action as a denied user and with an expired
   operator authentication outside an interactive terminal. Test a
   daemon/adapter version mismatch. Verify installed commands reject
   executable/config/projection overrides. Test matching recovery by a
   fresh interactive authentication and a fresh inspection.
7. Scan PTY results, errors and persisted UI overrides for the synthetic
   value. Store assertions and public metadata instead of transcripts
   containing pairing codes or passwords. Check process arguments,
   system journals and the packaged public inventory for value leakage.

The Manager fixture in `tests/fixtures/installed-runtime-v1.json` documents
public fields. Integration should use backend acceptance results for the
lifecycle and file scans. A successful simulation only verifies terminal
behavior across the installed boundary.
