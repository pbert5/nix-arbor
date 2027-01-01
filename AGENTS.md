# Nix Arbor agent guide

Nix Arbor is a small composition flake for independently versioned Nix
components. Keep the root flake focused on composition; large components
belong in independent flakes and repositories.

## Workspace rules

- Give the built-in Authentik administrator `akadmin` access to every Arbor
  application and Homepage destination by default. Provision the verified
  account through application groups and test it after each rollout. Preserve
  group checks for everyone else, MFA, app-native credentials and the separate
  controls for downloads and other automation. Never trust a username header
  supplied by a client.

- When creating or changing an Authentik group, document who it is for, what
  access it grants, and any additional requirements in plain language in
  `apps/authentik/group-notes`. After provisioning, run that command and
  verify the note in Authentik under **Directory → Groups**.

- Preserve the full functionality of the requested tool. Never replace it
  with a read-only viewer, remove features or restrict what authorized users
  can do unless the operator explicitly requests that change. Enforce access
  through the requested identity and group controls. When the operator asks
  to prevent automatic actions, control those triggers while keeping manual
  operations available. If full functionality conflicts with a constraint,
  explain the conflict and ask before substituting a reduced tool.

- Default to one task, branch, and worktree. An explicit user or issue
  authorization may select an existing checkout and task branch; first check
  ownership and preserve committed, uncommitted, and unpublished work.
- Use `agent/<agent-or-role>/<task-slug>` for agent branches. Put new
  worktrees in the actual main checkout's Git-ignored `.worktrees/` directory.
  The legacy helper has an older creation path; use native Git as documented
  in `docs/agent-workflows.md` until the helper supports this location.
- Read the closest `AGENTS.md` before changing a subtree. `packages/` contains
  active component checkouts; `references/` contains material for inspection,
  not dependencies to modify casually.
- Before proposing or implementing a feature, use `git submodule status --recursive`
  to identify relevant submodules and inspect their pinned code, including
  reference implementations. Trace any existing feature through the root
  flake to see whether it already works or still needs integration.
- Keep changes scoped to the request. Do not silently change architecture or
  port whole subsystems from a reference repository.

## Visualizations

The operator prefers polished graphical renderings alongside the underlying
data. Prefer compact, nested boxes or top-down pyramid layouts that show
physical tiers, such as machine → pool or RAID group → drives. Use node
graphs for relationships that cross tiers when the links add clarity.
Use [Grafana’s physical storage map](config/services/grafana-storage-map.nix)
as the preferred model for physical layouts. Give each machine a distinct
outline, group related hardware inside it, and make individual device cards
selectable for live details. Use area-weighted treemaps for comparing space
consumption. Show used and total sizes alongside percentages. Keep exact
values accessible, label connections, use color purposefully, and check the
rendered result on desktop and narrow screens.

## Codex role selection

Follow the current task's explicit settings and preserve accepted choices on
resume, including older runs. Keep the interactive leader's model unchanged.
Use the Prompt Writer 1.3 launcher's role assignments when supplied. For new
work without explicit assignments use these defaults at every depth. Select
only useful roles and pass both model and effort when spawning.

| Responsibility | Normal | High burn |
| --- | --- | --- |
| New dedicated coordinator | Sol low | Sol medium |
| Prompt loader | Luna high | Luna high |
| Repository scout | Luna high | Sol medium |
| Implementation owner or worker | Sol medium | Sol high |
| Complex owner, architecture adviser or difficult integration | Astra medium | Astra high |
| Routine test execution | Luna high | Terra medium |
| Visual or browser checks | Terra high | Terra high |
| Independent code review | Sol high | Astra medium |

Use `gpt-6.2-sol`, `gpt-6.3-astra`, `gpt-6.1-terra` and `gpt-6-luna` for
Sol, Astra, Terra and Luna respectively. Choose the mapping by responsibility.
For example, a Nix specialist tracing inputs can scout while a specialist
resolving a module design conflict advises. Check actual support and personal
role pins. Disclose substitutions and flag any unmet required selection.

High burn requires explicit opt-in for this run. Start useful independent
READY work within live runtime capacity.
Keep review, repair and integration able to progress. Do not infer opt-in
from quota, change global defaults or require a model trial.
See [session guidance](docs/agent-workflows.md#high-burn-session-option).

## Execution contract

Substantial work starts from a `PROMPT_READY` issue/workstream contract. It
names the objective and approved approach, parent, base SHA, dependencies,
ownership boundaries, shared resources and interfaces, acceptance/test/review
contracts, integration target, and human stops. Do not re-plan an approved
contract unless fresh evidence invalidates it.

The default is one task, branch, and worktree. When the user or issue explicitly
authorizes an existing checkout, inspect its actual branch, state, and ownership
first. Use one mutation owner at a time and preserve unrelated worktrees,
branches, commits, and user changes; do not assume a clean `main` branch.
Use separate durable Codex sessions for distinct substantial workstreams when
practical to protect context. Serialize shared-checkout ownership and hand off
exact SHAs between sessions; separate sessions do not permit concurrent writers.

The first-order workstream owner owns implementation, debugging, local
verification, independent review and repair, durable checkpoints, and the
terminal handoff. The owner may use bounded depth-2 specialists when the live
runtime and contract support them.
Split independent investigations by question. Keep the edit,
test and repair loop with one writer. If a repair fails without narrowing
the cause, give a read-only adviser the reproduction, evidence, failed
hypothesis and open question. Obtain an independent assessment against
the contract and diff before comparing with the author's diagnosis.
Do not centralize stream-local checker or reviewer routing.

The primary executor is bookkeeping-only: it tracks approved DAG readiness,
dependencies, owner lifecycle, worktree/branch provenance, and compact terminal
packets. It does not implement, debug, review diffs, interpret findings, repair,
or validate product claims. Owners return one compact terminal packet and
trust audit; raw transcripts are not executor state. The runtime thread
ceiling is a ceiling, not a task quota or reason to reserve nested capacity
centrally.

Supervision is passive-first: observe lifecycle/status, read existing output,
inspect GitHub/PR/CI/artifacts, and wait. Do not send routine status pings.
Intervene only for a concrete unblock, changed constraint, safety issue,
requested clarification, or scope/resource conflict. Owners close/reclaim
short-lived specialists after consuming their result and complete any required
review/repair loop before returning.

GitHub handoffs are durable and evidence-based. Record issue/PR, branch and
worktree, base/head SHAs, completed scope, exact validation, independent review
disposition and stable finding IDs, blockers/follow-ups, exact next action, and
a trust audit. Use authenticated REST when `gh` GraphQL compatibility fails;
diagnose token readiness separately from DNS/network capability and never
print/store token values. After GitHub mutations, perform authenticated
readback. Record pending CI once; do not poll or hold owners open for it. A
designated merge owner performs any required fresh one-shot CI gate. Bounded
multi-issue efforts include a read-only audit of native GitHub issue, PR, and
dependency relationships.

Use `/goal` for a persistent verified end state when the task warrants it.
Complete it only after acceptance evidence and required review/integration
conditions are satisfied; otherwise record the exact blocker and next action.
An explicit user instruction such as “land in main” or “merge into main”
authorizes the local merge into `main` for that task. Once required checks
and reviews pass, merge and verify without asking again. The same applies
to any other named local target. An issue contract can also grant merge
authority. An open PR or pending human review is not itself a failure.

## Deploy requested changes by default

When the operator requests a deployable change, that request authorizes
deployment unless the operator opts out or asks to wait. Deploy the requested
change as soon as required checks and review pass, without asking again.
Treat rollout and live verification as part of completion. Inventory every
affected host and app, including separately selected web releases. Use each
guarded workflow, reconcile the apps after host activation, and compare the
running version and behavior with the intended revision. A successful build,
merge or host switch alone does not prove the change is live.

For a full rollout, cover every configured target and pending release on the
integration branch. Preserve unrelated work in progress. If one target is
blocked, continue the independent deployments, fix recoverable failures and
retry. Report the verified results and list each remaining target with the
exact blocker and next action. Never silently leave a release pending.

A normal Switch commissions application prerequisites from the selected
revision and the host's existing managed identity. Generate missing runtime
state and reconcile app settings during activation. Routine app releases use
the existing ingress trust and require no operator-staged files. If an app
cannot commission, report that app's blocker and continue independent work.

Keep deployment scoped to the request. Git pushes, publishing releases,
destructive migrations, credential or account changes and physical actuation
still require separate authorization.

## Change and handoff expectations

- When the operator explicitly names an action and its targets, avoid
  asking “are you sure?” or making them retype a target. Prefer automatic
  preflight checks and clear errors. Keep required authorization and
  authentication steps, including SSH and sudo.

- Prefer native Nix and Git commands. Run the narrowest useful checks, then
  `nix flake check` when the flake or shared tooling changes.
- Format changed Nix files with `nix fmt` and make coherent local commits.
- Do not use `git reset --hard`, `git clean -fdx`, force-push, or destructive
  cleanup as shortcuts. Agents do not push unless explicitly asked.
- A normal completed task merges its validated commit into the identified base
  branch, verifies the merged base, then removes its clean worktree and stale
  merged local agent branch. Stop at a committed handoff instead when
  validation fails, work is incomplete, conflicts remain, coordination or
  review is required, the base is unclear, or the merge could overwrite
  newer work.
- After merging, inspect `git status` and a recent `git log --graph`, then rerun
  the relevant validation against the merged base. Never treat a successful
  merge exit code as sufficient.
- Resolve conflicts semantically by inspecting both sides; do not choose whole
  files with `ours` or `theirs` as a shortcut. Preserve independent entries in
  sensitive integration and workflow files.
- A handoff names the branch and worktree, commit SHA(s), summary, changed
  files, validation, known issues, and review readiness. See
  `docs/agent-workflows.md`.

## Delegation and project roles

- Follow the live task contract for delegation, concurrency, model, and depth;
  repository files do not promise runtime capabilities or impose a fixed task
  graph. Use the role selection above for missing assignments.
- Keep reusable roles in personal Codex configuration. Project roles cover
  Nix semantics, integration checks and isolated CI discrepancy analysis.
- Use delegation only when the active agent runtime supports it and the task
  contract permits it. Every concurrent mutable task gets its own
  `agent/<agent-or-role>/<task-slug>` branch and worktree unless an explicit
  authorization provides another safe boundary. Read-only reviewers
  may inspect the assigned branch without editing it.
- Preserve the assigned worktree boundary for any check that can change
  checkout state, caches, submodules, or generated files.

Nix teaching material belongs in `cheats/` and `docs/`, not in this durable
repository policy.

## Output-aware shell commands

`RTK.md` provides optional guidance for Rust Token Killer (RTK). Agents may
prefer `rtk` wrappers for high-output read-only commands such as Git, search,
tests, and Nix checks when the compact output remains sufficient. Use the
native command, or `rtk proxy`, whenever complete diagnostic evidence matters;
RTK never changes the repository's workflow or safety policy.

## CI/local test discrepancies

When GitHub Actions tests fail while comparable local tests pass, and there is
no obvious runner deficiency, use the isolated read-only
`ci-discrepancy-consultant` role with the adviser selection above. Obvious missing
tools, dependencies, services, or runner setup problems stay with the normal
owner. Confirm the exact failing SHA and local test comparability first.

Give the consultant the workflow/job links, relevant logs, local commands and
results, and known environment differences. It returns verified facts,
hypotheses, and a bounded fix/reproduction contract; the existing writer keeps
implementation and verification ownership. Reuse one consultant for the same
failure episode, not one per status poll. Its read-only instructions prohibit
repository, runner, credential, or runtime changes. They are behavioral limits,
not a separate security sandbox. This narrow escalation leaves other model
defaults and burn tiers unchanged.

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


## Application releases

Read [apps/README.md](apps/README.md). Use `tools/arbor/apps status` and
the guarded build/deploy commands on R640. Preserve the shared checkout
and its runtime data. Never force a submodule checkout over live sources
or bypass ancestry checks with raw Docker. The private app gitlink is
optional for flake evaluation. Read each child repository's guidance.
