# Codex development

This repository keeps shared MCP defaults in [.codex/config.toml](../.codex/config.toml).
The file is project-local and loaded only for trusted projects. It contains no
credentials. Nix Arbor enables only its existing optional Playwright and
Context7 integrations; it does not import Simple Evolver's domain-specific
roles or MCP services.

Use the repository helper to inspect or change only the `enabled` flags:

```sh
./scripts/codex-mcp list
./scripts/codex-mcp enable playwright
./scripts/codex-mcp disable context7
./scripts/codex-mcp all disable
./scripts/codex-mcp all enable
```

Changes are made to committed config, so review or revert them like any other
repository change. Restart Codex after changing a server. Do not put tokens in
this repository. Verify availability with `codex mcp list` or the Codex MCP
UI, and stop any temporary server process after manual checks.

## RTK

RTK is an optional output-reduction wrapper, not a repository policy layer.
Use it when convenient (`rtk read`, `rtk git`, or `rtk err`), while preserving
the commands and safety requirements in `AGENTS.md`. Do not run `rtk init` as
part of setup: it changes user-level assistant hooks and is outside this
repository's scope.

## Execution roles and `/goal`

For substantial work, start from the current issue contract and closest
`AGENTS.md`. Keep the working context to the objective, approved design,
dependencies, ownership/shared-resource boundaries, interfaces,
acceptance/test/review contracts, integration target, and human stops. Read
broader history only when needed; avoid dumping issue histories, logs, or
transcripts into context.

For new sessions, pass each delegated job its model and reasoning effort.
Use the [role table](../AGENTS.md#codex-role-selection) when the launcher
leaves an assignment open. Role files define responsibilities and limits.
They deliberately omit model and effort pins, which can override spawn
settings. Project roles cover Nix, integration checks and CI discrepancies.

### Personal role migration

The four generic templates in `codex/roles/` install into
`$CODEX_HOME/agents` (default `~/.codex/agents`). Run these commands on each
machine where you installed them. Updating the checkout alone cannot update
an existing personal copy.

```sh
scripts/codex-roles --check
# For a fresh install, use --install. For stock older templates, use:
scripts/codex-roles --migrate
scripts/codex-roles --check
```

The check is read-only and returns nonzero for missing or differing roles.
Both write modes install missing files. Only `--migrate` replaces known,
byte-identical previous templates. It first saves those originals outside
the agents directory and prints the backup path. To roll back, compare the
saved files with the installed versions before restoring the originals.
Both modes refuse custom differences and symlinks before making changes.
Review conflicts manually and keep intentional personal overrides. Start a
new session to pick up changes. Leave running sessions alone.

### Execution and verification

`PROMPT_READY` is the design-before-prompt gate. Do not launch implementation
from an ambiguous issue or re-plan an approved contract without fresh evidence.
The primary executor handles bookkeeping only: approved DAG readiness,
dependencies, owner lifecycle, branch/worktree provenance, and compact
terminal packets. The owner implements, debugs, verifies, obtains independent
review, repairs findings, and returns a compact terminal packet with trust
audit. Do not centralize stream-local review/check/repair or reserve nested
capacity at the root. Owners close/reclaim short-lived specialists after
consuming their results.

Use Codex `/goal` for a persistent verified end state when the task warrants
it. Complete it only after acceptance evidence and required review/integration
conditions are satisfied; otherwise record the exact blocker and next action.
Keep GitHub issues and Session handoffs as the durable project ledger.

## Supervision, GitHub and safety

Supervision is passive-first. Observe lifecycle/status, read existing output,
inspect GitHub/PR/CI/artifacts, and wait. Send input only for a concrete
unblock, changed constraint, safety issue, requested clarification, or
scope/resource conflict. Do not send routine status pings.

Credentials are readiness signals only: never print, store, or include tokens
in capsules, logs, commits, or handoffs. If a high-level GitHub query fails due
to GraphQL compatibility, use authenticated REST; distinguish token readiness
from DNS/network failures and read back mutations. Record pending CI once,
without polling. Bounded multi-issue efforts include a read-only audit of
native GitHub issue/PR relationships.

Every handoff names issue/PR, branch/worktree, base/head, scope, exact checks,
independent review disposition and stable finding IDs, follow-ups, blockers,
exact next state, and a trust audit covering confidence, least-trusted claims,
untested paths, possible misunderstandings, and highest-value next evidence.
Protected/default branches, publishing, deployment, destructive migrations,
account changes, and physical actuation remain human stops unless explicitly
authorized.

## R640 operator entrypoint

The reviewed operator tool is `./tools/r640/switch`. Run it only from a clean
primary `main` checkout on the R640 host. `--check` performs preflight without
sudo or activation; `--dry-run` builds the exact `r640-0` flake output without
activating it. A normal invocation prompts for sudo, records rollback state,
switches that checkout's `#r640-0`, and verifies Codex afterward. See the
script's `--help` and [R640 switch guide](r640-switch.md). Codex and
codex-switch use reproducible Nix packages; do not use global npm installation
or curl-pipe shell commands.
