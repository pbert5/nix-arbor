# WS5 integration review checkpoint

Checkpoint: 2026-09-18 UTC; state=REVIEWING
Branch/worktree: `agent/ws5/ws5-integration-review`; `/home/ash/documents/nix-arbor/worktrees/agent-ws5-ws5-integration-review`
Base/head: `main @ 9c391650c6da4ecfffdc453389ebca2912756250`; local integration head `3280a451c7001093484eb8e2d1374402fb8fbe07`
Integrated heads: WS1 `00f7202d8e5290a4d12b987ba060fd35f235dd55`; WS2 `3781733aaf8c3c6045a39c40692db9440464bf3f`; WS3 `85ee4a9aac79ba039bf8d2e2c4eac150242ee7df`; WS4 `a1913fe493c5a8bb282759ce244a2a560314117b`
PR: local validation merge only; no merge or push to `main`

## Findings recorded before repair

- **RF-001 — role-template README contradicts template contents.** The README says reusable templates contain no sandbox policy, but `adviser.toml`, `prompt-loader.toml`, `reviewer.toml`, and `verifier.toml` set `sandbox_mode`. A repair contract must either narrow the README claim to exclude role execution boundaries or remove those per-role settings after confirming Codex role semantics. Affected SHA: `3280a451c7001093484eb8e2d1374402fb8fbe07`. Status: open, non-blocking documentation/config-boundary follow-up.
- **RF-002 — recursive submodule readiness remains environment-sensitive.** Direct `scripts/codex-setup` succeeds, while `git submodule update --init --recursive` exits 128 because the pre-existing `references/flake-devbox` tree contains `docs/plans/dendritic/dendritic` without a mapping in its `.gitmodules`. The helper intentionally initializes direct submodules only. A repair contract is not requested unless the project wants recursive reference-submodule readiness to be a gate. Affected SHA: `3280a451c7001093484eb8e2d1374402fb8fbe07`. Status: documented follow-up/limitation.
- **RF-004 — preflight masks recursive submodule-status errors.** `scripts/codex-preflight` captures `git submodule status --recursive` with `|| true` and can therefore report `submodules: READY` after the command exits nonzero for the malformed `references/flake-devbox` nested mapping. This weakens the required NOT_READY/recommendation safety signal. Affected SHA: `3280a451c7001093484eb8e2d1374402fb8fbe07`; observed again at final checkpoint head `86caaf1a666da0206aafce8686f7280e5014ff2c`. Status: open, blocking final acceptance until repaired and retested.
- **RF-003 — live GitHub authentication became unavailable during the audit.** The initial issue read succeeded, but later `gh auth status` reported an invalid token and direct `git ls-remote` could not resolve GitHub. No token was printed or stored; live relationship conclusions are limited to the successful issue snapshot plus the bounded auditor's public-page evidence. Status: environment limitation, not an implementation repair.
- **RLA-001 — WS5 dependency is prose-only.** The relationship auditor found issue #1 says WS5 depends on integrated WS1–WS4 heads, while no native dependency/blocked-by relationship is observable. WS1–WS5 issue numbers were not guessed. Status: follow-up for relationship reconciliation.

No repair has been applied. This checkpoint is an append-only review artifact for the local validation branch.

## WS5 independent re-review — round 2

Checkpoint: 2026-09-18 UTC; state=PASS_WITH_FOLLOWUPS
Branch/worktree: `agent/ws5/ws5-integration-review`; `/home/ash/documents/nix-arbor/worktrees/agent-ws5-ws5-integration-review`
Integrated head: `8c9a1d00c5021bc20d33f0e922b1c1da23337848` (local merge of WS4 repair `731758f901fa5f1c8ab5a09ed76449b4e45d59b1`)
Default main: unchanged at `9c391650c6da4ecfffdc453389ebca2912756250`; human-stop boundary preserved

Evidence: forced recursive probe exit 47 produced `NOT_READY` and process exit 1; real recursive probe exit 128 produced `NOT_READY` and process exit 1; controlled successful probe produced `READY_WITH_RECOMMENDATIONS` and exit 0. `bash -n`, all Codex TOML parsing, strict Codex smoke, `nix develop --command true`, `nix flake check --no-update-lock-file`, `scripts/codex-setup` controlled success, `git diff --check`, and worktree safety checks passed. Real `scripts/codex-setup` safely stopped with `NOT_READY` on the malformed pre-existing recursive submodule mapping.

Disposition: RF-001 remains open non-blocking (README/template sandbox-policy wording mismatch). RF-002 remains an environment follow-up. RF-003 remains an auth/network limitation. RF-004 is FIXED and independently verified; no fall-through to READY remains. RLA-001 is unchanged: current native issue state still has no parent, sub-issues, blocked-by, blocking, or closed-by-PR relationships, matching the prior read-only auditor evidence; no ambiguous relationships were inferred.

Trust audit: confidence=high for RF-004 repair behavior and local acceptance checks; least-trusted claims are native GitHub rendering/permissions and the controlled success shim versus a fresh network-backed recursive fixture; untested path is a real multi-level initialized submodule checkout; next evidence is an agreed RF-001 wording repair and native relationship reconciliation if concrete workstream issue IDs are created.
