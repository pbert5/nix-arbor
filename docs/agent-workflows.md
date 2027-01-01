# Agent-first workflows

The default is one task, branch, and worktree. New worktrees live in the
actual main checkout's Git-ignored `.worktrees/` directory. Explicit user or issue authorization may
select an existing checkout and task branch after checking its state and
ownership; preserve committed, uncommitted, and unpublished work.

## Starting work

## Worktree location

Create new worktrees under `<actual-main-checkout>/.worktrees/<task-slug>`.
Identify the actual main checkout with `git worktree list --porcelain`; do not
treat an existing linked worktree's `git rev-parse --show-toplevel` as the main
checkout or nest another `.worktrees/` inside it. Before creation, verify
`git -C "$MAIN_CHECKOUT" check-ignore -q .worktrees/probe` succeeds. Add
`/.worktrees/` to that main checkout's `.gitignore` if missing, then verify
again. One mutation owner per task, branch, and worktree.

This is the standard for new worktrees, not permission to relocate or delete
existing worktrees. Preserve active, dirty, and unpublished work in place;
migration or cleanup requires separate coordination.

The legacy `scripts/agent-worktree new` still creates worktrees in its older
location. Use native Git for new worktrees; the existing helper remains useful
for inspecting its legacy worktrees. Do not move them automatically.

Run this from the identified main checkout, after inspecting ownership and
branch names:

```sh
MAIN_CHECKOUT="$PWD" # Must be the actual main checkout, not a linked worktree.
git -C "$MAIN_CHECKOUT" check-ignore -q .worktrees/probe &&
  git -C "$MAIN_CHECKOUT" worktree add -b agent/terra/my-task \
    "$MAIN_CHECKOUT/.worktrees/agent-terra-my-task" HEAD
# Continue only after successful creation.
cd "$MAIN_CHECKOUT/.worktrees/agent-terra-my-task"
git submodule update --init
nix develop
```

Start Codex or Claude only after entering that worktree:

```sh
codex
claude
```

## PROMPT_READY launch contract

Before implementation, a design/approach is approved and recorded in the
tracking issue or workstream issue. Mark it `PROMPT_READY` only when the issue
contains all of the following:

- objective and design/approach;
- parent/tracking issue, base branch and SHA, dependencies, and integration
  target;
- ownership: may modify, may read, and must not modify;
- shared resources and interfaces;
- acceptance, test, and review contracts; and
- human-stop boundaries.

The prompt-loader may retrieve broad history and then pass compact current
facts rather than raw logs. A PROMPT_READY owner executes the approved
contract; fresh evidence that invalidates it is reported for resolution rather
than silently re-planned.

The first-order owner owns its issue, worktree, branch, implementation,
debugging, local verification, independent review/repair, durable checkpoints,
and terminal packet. It may use bounded depth-2 specialists when the task
contract and live runtime allow it. Use the task's model and effort assignments
and the [repository defaults](../AGENTS.md#codex-role-selection) for gaps.
Keep investigation questions independent and resolve interfaces before
parallel writes. The owner keeps the local repair loop and requests a fresh
reviewer for independent assessment. Probe actual capabilities. Do not reserve
nested capacity or root-owned stream-local reviewer/checker slots.

The primary executor is bookkeeping-only. It tracks the approved DAG,
dependencies, owner lifecycle, worktree/branch provenance, and compact terminal
packets. It does not implement, debug, review diffs, interpret findings, repair,
or validate product claims. Owners close/reclaim their specialists and finish
required review/repair before returning. Supervise passive-first and intervene
only for a concrete unblock, changed constraint, safety issue, requested
clarification, or scope/resource conflict; routine status pings are forbidden.

Codex Cloud environments can select `scripts/codex-setup` as their supported
setup script. It initializes direct submodules and evaluates the dev shell
non-interactively; the cloud image must provide Nix. Run non-interactive
checks such as `nix flake check`; authentication and personal settings stay
outside the repository. Submodules are explicit: `git submodule update --init`.
If a child repository has its own valid
`.gitmodules`, initialize that child recursively with
`git -C packages/<component> submodule update --init --recursive`.

## Project roles and delegation

Stable, reusable Codex roles (including prompt loaders, executors, owners,
implementers, verifiers, and reviewers) belong in personal Codex configuration.
The project registers three read-only roles for Nix semantics, integration
checks and CI discrepancies. Use the same role files in both modes. For older
launchers, use the ordinary Nix or integration role in place of its suffixed
variant, and the available personal or built-in role for research, scoped
implementation or review. Preserve the original instructions, model, effort
and permissions on resume. Report any unavailable required role.

Use delegation only when the task contract and live client support it. Treat
the current runtime concurrency and depth as capabilities to observe, not
limits to infer from repository configuration. Keep concurrent mutable work
isolated to separate branches and worktrees unless
the explicit authorization supplies another safe boundary. A shared checkout
has one mutation owner at a time. Use separate durable Codex sessions for
distinct substantial workstreams when practical; serialize ownership and hand
off exact SHAs. Use only proven nonmutating checks for read-only roles. Their
instructions are behavioral boundaries, not a separate OS sandbox; subagents
inherit parent sandbox and approval settings. A remote repository configuration
only applies where that configuration is actually loaded, not automatically to
a desktop session issuing remote commands.

A handoff records issue/PR, branch/worktree, base and final commit, summary,
exact validation, review outcome and stable finding IDs, blockers, follow-ups,
trust audit, and exact next action. Independent review is required by the
contract: report `PASS`, `PASS_WITH_FOLLOWUPS`, or `CHANGES_REQUIRED` against an
exact head SHA. The owner records findings durably, repairs blocking findings,
and obtains re-review before returning a terminal packet. Use authenticated
REST if `gh` GraphQL fails; distinguish token readiness from DNS/network
failure, never expose token values, and read back GitHub mutations. Record
pending CI once without polling; the authorized merge owner performs any
required one-shot gate. Multi-issue work includes a read-only native GitHub
relationship audit.

### High-burn session option

High burn applies only to an explicitly selected run. For each job, use the
[high burn column](../AGENTS.md#codex-role-selection), including nested work.
For instance, assign a routine implementation to Sol high and its independent
review to Astra medium. Keep loaders on Luna high. Avoid a single model override
for every child. Model selection never grants write access or waives review.

Within the live runtime limits,
start useful independent work as soon as its inputs are ready. Reclaim finished
agents promptly and defer new owners if needed for review or repair. Use one
observer for a shared wait. Preserve current permissions and the user's chosen
interactive model, service speed and global settings.

Check [Codex role precedence](https://learn.chatgpt.com/docs/agent-configuration/subagents)
if the requested model differs from what runs. An explicit role-file setting
can override a spawn choice. Report mismatches and preserve mandatory gates.

### Component ownership and pins

`packages/arbor-manager` and `packages/arbor-registry` are Git submodules
backed by their standalone repositories. Change implementation only in a
child-repository branch/worktree, then update the parent gitlink. Root `main`
pins component `main`; root `arbor-infra-dev` pins component `arbor-infra-dev`.
Remote flake inputs remain authoritative for normal builds; initialized
submodules are selected locally only with `--override-input`.

## Lifecycle and supervision

Track the lifecycle states needed by the active workstream. Record blockers
with evidence and name the authority or dependency needed to resolve them;
repository guidance does not prescribe a universal state machine.

Supervision is passive-first: observe lifecycle and status, read already
available output, inspect GitHub/PR/CI/artifacts, and wait. Do not send routine
status pings or steer an active owner. Intervene only to unblock concretely,
apply a changed constraint, address safety, answer a requested clarification,
or resolve a scope/resource conflict.

## Review and terminal handoff

Independent review reports `PASS`, `PASS_WITH_FOLLOWUPS`, or
`CHANGES_REQUIRED`. Every substantive finding has a stable ID (for example
`RF-001`) and records blocking rationale, evidence, scope, affected SHA,
disposition, and verification. Review history is durable; do not silently
rewrite or erase findings.

The owner’s terminal packet is compact and always includes:

- branch/worktree and base/head SHAs;
- draft PR (or explicit absence), completed scope, and validation evidence;
- open finding IDs/follow-ups and blockers;
- exact next state; and
- a trust audit: confidence band, least-trusted claims, untested paths,
  possible misunderstandings, and the next evidence that would reduce
  uncertainty most.

Publish a meaningful issue checkpoint during substantial work and an
end-of-session handoff to the issue/PR. The executor consumes packets, not
local transcripts. A designated integration session must run a bounded,
read-only relationship audit before completing a substantial multi-issue
effort, comparing intended issue/PR relationships with native GitHub state.

## Completion and merge

The user or the issue contract can authorize a local merge. When the user
says “land in main”, merge the validated task into local `main` once required
checks and reviews pass. Do not ask for confirmation or require the issue
to repeat that authorization. Apply the same rule to other named local
branches. Pushing requires a separate explicit request.

Explicit user or issue authorization may select an existing checkout and task
branch for one mutation owner. Inspect the actual branch and state first; do not
assume `main` or a clean checkout. Check that no other writer owns the touched
files and preserve unrelated worktrees, branches, commits, and user changes:

```text
isolated worktree -> implement -> validate -> commit -> review/check
    -> merge into intended base -> verify the merged base -> clean up
```

After integration, verify `git status`, inspect a recent graph with
`git log --graph --decorate --oneline`, and rerun the relevant checks against
the merged base. For Nix Arbor this normally includes `nix flake check` and
the focused component checks. A successful `git merge` exit code alone is not
completion.

Follow the [default deployment rule](../AGENTS.md#deploy-requested-changes-by-default).
Deploy requested changes as soon as required checks and review pass unless
the operator opts out or asks to wait. Verify the live result.

Changes to protected or default branches, publishing (including releases),
destructive migrations and physical actuation still require explicit authorization.
An early draft PR is the normal durable handoff. Do not merge when
validation fails, the task is incomplete, conflicts remain,
another agent is changing the same integration area, review was explicitly
requested first, the base is unclear, or the merge could discard newer work.
In those cases commit a handoff and report the reason.

Resolve conflicts semantically: inspect both sides and preserve independent
entries. Never select whole-file `ours` or `theirs` merely to make a conflict
disappear. Take extra care with `flake.nix`, `flake.lock`, `.gitmodules`,
integration modules, `DEV.md`, `AGENTS.md`, `CLAUDE.md`, `Justfile`, and
`.vscode/tasks.json`.

## Worktree lifecycle and safe cleanup

```sh
./scripts/agent-worktree list
./scripts/agent-worktree status
./scripts/agent-worktree remove my-task
./scripts/agent-worktree cleanup-merged
./scripts/agent-worktree prune
```

The helper refuses to remove a dirty or unmerged agent branch by default and
never runs `git reset --hard` or `git clean`. A clean agent branch whose
commits are ancestors of the configured base is a candidate for
`cleanup-merged`: the helper removes its worktree, prunes its metadata, and
deletes only the merged local branch. It never deletes remote branches.
Inspect `git worktree list` and `agent-worktree status` first; leave branches
that are dirty, unmerged, or still needed by another active effort in place.
`--force` is available only on an explicitly named `remove` command. Bulk
cleanup never accepts force.

The launch directory is not sacred: owners deliberately enter their assigned
worktree before mutation. Preserve unrelated worktrees, branches, user
changes, and uncommitted state. One concurrently mutating workstream owns one
worktree/branch. Native commands remain useful when the helper is unavailable:

```sh
git -C "$MAIN_CHECKOUT" check-ignore -q .worktrees/probe &&
  git -C "$MAIN_CHECKOUT" worktree add -b agent/name/task "$MAIN_CHECKOUT/.worktrees/agent-name-task" origin/main
git worktree list
git worktree remove "$MAIN_CHECKOUT/.worktrees/agent-name-task"
git worktree prune
git branch --merged main
```

`packages/` child repositories have independent branches and worktrees; this
helper manages Nix Arbor only. The `references/flake-devbox` submodule is
legacy/reference material: inspect it, but do not normally modify it or make
new code depend on it.
