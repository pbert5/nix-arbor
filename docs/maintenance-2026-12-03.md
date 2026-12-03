# Repository maintenance — 2026-12-03

Authorized maintenance on `r640-0`, using only
`/home/ash/worktrees/nix-maintenance-20261203-010612` on
`agent/codex/nix-maintenance-20261203-010612`.
Base: `c46565abb3f6daa2a2a43fd71a0a05a6d76baf49`.
Implementation commit: `0c465c26f7dc0ad9726b32624bdcb1130f54d53e`.
Integration target: a branch PR into `main`, with human review/merge.

## Inventory and approach

The parent tracks one Nix lock, `flake.lock`, containing 36 locked nodes.
The seven component/reference gitlinks were uninitialized and left unchanged.
Matching immutable component flake sources were read from Nix's store; the
reference flake's pinned source was inspected through authenticated GitHub
REST after anonymous requests returned 404. Component-owned locks are not
parent-owned maintenance targets. No child repository was edited.

Existing conventions are targeted `nix flake update` and
`tools/software/update/codex`. Codex uses an exact independent Nixpkgs pin;
the updater resolves immutable metadata with Nix, evaluates the configured
R640 package in a candidate checkout, and publishes only the flake changes.
No updater or packaging mechanism was replaced.

Yazi was introduced in commit `4873241` and moved from the explicit devshell
list into AshesTools in `2623393`. The pinned AshesTools `shell-core` already
contains Yazi, inherited by `nix-workstation`. Host profiles omitted it.
`config/modules/shell-tools.nix`, imported once through
`mkMachines.extraModules`, now physically shares `pkgs.yazi` across all
machine profiles. The development shell retains its existing package set.
All previously selected system-package names remain present on every host.

## Updated locks

Normal Nix updates refreshed 18 input paths. Every original selector and
`follows` edge is unchanged except the authorized exact Codex revision.
Each changed revision has a changed NAR hash and a nondecreasing source date.
The table uses input paths, avoiding generated lock-node names.

| Input | Before revision | After revision |
| --- | --- | --- |
| arbor-manager | `a7a365dded1350e3c6ee55b7dcf70ac00f0c0a8d` | `389dbc98e9e8ff5d5d470817cd0da73f3e99aa38` |
| arbor-manager/arbor-network-manager/nixpkgs | `56c02bc00adcf003215cc4bd996d6efaf4cff188` | `c555305170f8bdcc9d420912c04cdf3d6d61d08c` |
| arbor-manager/nixpkgs | `56c02bc00adcf003215cc4bd996d6efaf4cff188` | `c555305170f8bdcc9d420912c04cdf3d6d61d08c` |
| arbor-network-manager/nixpkgs | `56c02bc00adcf003215cc4bd996d6efaf4cff188` | `c555305170f8bdcc9d420912c04cdf3d6d61d08c` |
| arbor-registry/systemd-vaultd | `0460f262d28903f05192d8a9768782fb34fe8384` | `7cfd544194b06b3dc2b502bef9631051c18f95d6` |
| arbor-registry/systemd-vaultd/treefmt-nix | `27b3b12a8e6375f28ebe122f07d230ca5459bbfa` | `36bb2486e0426bb2b4bee60f62378aa45f8a74e2` |
| ashes-desktop-apps/flake-parts | `427bf4bd9435fdf21321c8cc628c24efc14c0f7a` | `63bf28d1422cb81de4e64a29cb4c7b92ca5d97fc` |
| ashes-desktop-apps/nixpkgs-unstable | `2c423e03bbafcff28bfadc6781a4a8257f205cb5` | `c555305170f8bdcc9d420912c04cdf3d6d61d08c` |
| ashes-tools/awesome-nix-sets/flake-parts | `427bf4bd9435fdf21321c8cc628c24efc14c0f7a` | `63bf28d1422cb81de4e64a29cb4c7b92ca5d97fc` |
| ashes-tools/flake-parts | `427bf4bd9435fdf21321c8cc628c24efc14c0f7a` | `63bf28d1422cb81de4e64a29cb4c7b92ca5d97fc` |
| codex-nixpkgs | `63540c6f9fe6d8bd93905a9865b60974390d6473` | `9297f0f756d42657e8436bde39aeeff5341622af` |
| flake-parts | `31729ca8cbdb4fa927b34e5f4353e6a83f39e993` | `63bf28d1422cb81de4e64a29cb4c7b92ca5d97fc` |
| home-manager | `fe48612c5321a2cc09b0f563757a9c9733d641f8` | `143473a3f5ea6e53c3b3160ea2fa1bf0d57c2440` |
| nixos-raspberrypi/nixpkgs | `c56a87d8e41ce69bd2af57eb35dcc117a9dfca33` | `8c5f4a7eea85fbc561588082cbc4da65305f3cda` |
| nixpkgs | `3ec636362e1816bc2f0888fa0fa2c69f1bc9e504` | `c555305170f8bdcc9d420912c04cdf3d6d61d08c` |
| sops-nix | `13616fff713a9f94055c66f15687ebdc17a335df` | `d5abe5e53200ad48254e8e6bd95e6cef94e66577` |
| yggdrasil-private/arbor-network-manager/nixpkgs | `56c02bc00adcf003215cc4bd996d6efaf4cff188` | `c555305170f8bdcc9d420912c04cdf3d6d61d08c` |
| yggdrasil-private/nixpkgs | `597283ad8aa0b331c788e97c4c262d58877074ef` | `8c5f4a7eea85fbc561588082cbc4da65305f3cda` |

The root and nested unstable package sources remain on `nixos-unstable`;
Pi and private Yggdrasil package sources remain on `nixos-26.05`.
The Arbor Manager update changes only its CI workflow, confirmed by upstream
comparison; its library interface is unchanged.

## Retained pins and unchanged inputs

- `arbor-registry`: exact component revision
  `6147dd3a40c1787d1385d23617884499aeb5302d`.
- `arbor-registry/nixpkgs`: exact upstream-declared revision
  `685f399bbe297bdc8dc1712c69b88a2d9df1ea6b`. Refreshing this package source
  requires a deliberate component pin change; its closure remains outside
  this maintenance refresh. No claim is made about OpenBao advisory coverage.
- `rtk-nixpkgs`: exact `55bfb4d7437bd4e09ab7cba58a43bd68eb310044`, preserving
  free RTK 0.50.0. Its package source still selects OpenSSL 3.5.8. This is
  residual dependency debt; applicability of OpenSSL advisories to RTK's use
  has not been established. See the existing
  [security note](october-2026-security.md) and
  [OpenSSL's advisory list](https://openssl-library.org/news/vulnerabilities-3.5/).
- `ashzsh`: explicit short commit selector `b693b17`, resolving to
  `b693b17a0f69bbb5d6fee00f41a8b1d9a8cb9247`.
- `nixos-raspberrypi`: release tag `v1.20261108.0`, resolving to
  `295ad113f4f39a968d5dd3a9aa2cd2292bef4888`; its nested package source was refreshed.

The following floating inputs were requested for refresh and resolved to
unchanged revisions: AshesTools, AshDesktopApps, TilingDesktop,
AwesomeNixSets and awesome-nix, codex-switch, private Yggdrasil, all three
Arbor Network Manager instances, and the Pi's argononed, flake-compat and
nixos-images. Their source dates remain old; successful resolution is not
an assertion of active upstream maintenance. No lock update was blocked by
network/authentication. `codex-switch` remains on its existing direct Git
transport. Anonymous GitHub API visibility is insufficient for some private
repositories; authenticated reference inspection and normal Nix/Git fetches worked.

## Codex provenance and versions

The [official latest stable release](https://github.com/openai/codex/releases/tag/rust-v0.173.0)
was `rust-v0.173.0`, published 2026-12-02, with prerelease/draft both false.
Its annotated tag targets commit
`fcff6f6317b59220fa4a928b10c8f75cc706960d`, matching `buildCommit` in
[Nixpkgs' 0.173.0 update](https://github.com/NixOS/nixpkgs/commit/9297f0f756d42657e8436bde39aeeff5341622af).

The existing package builds source; it does not install the release binary.
Nix fetched the source successfully, and `nix hash path` independently returned
`sha256-zkDGLrm3Axi1raJlliepPzeS9PU2VwnlddFnrSr63x4=`, matching the package's
fixed-output source hash. Source Cargo metadata reports 0.173.0.

The official `codex-x86_64-unknown-linux-musl.tar.gz` was separately downloaded
and hashed. SHA-256
`9f2e6e3cc1979d74c262aab702db9c1140d3c7480594e7bc02955544ccd24619`
matches the official release API asset digest. It was not installed. This is
checksum verification, not an independent signature/attestation audit.

Configured versions after maintenance:

| Configuration | Yazi system package | Codex |
| --- | --- | --- |
| r640-0 | 26.9.1 | 0.173.0, dedicated pin |
| t320-0 | 26.9.1 | 0.173.0, dedicated pin |
| raspberry-evolver | 26.9.1 | 0.173.0, dedicated pin |
| eVolver | 26.9.1 | 0.172.0, refreshed host Nixpkgs |
| eVolver-registry-canary | 26.9.1 | 0.172.0, refreshed host Nixpkgs |
| desktoptoodle | 26.9.1 | 0.173.0 in Madeline's existing Home Manager package list |
| development shell, x86_64-linux | 26.9.1 | 0.173.0, dedicated pin |

The dedicated CLI advances from 0.169.0. eVolver advances from 0.163.0 to
0.172.0: its existing updater deliberately targets shared host Nixpkgs, and
latest `nixos-unstable` selected 0.172.0. It was not silently rerouted to the
dedicated input. Full 0.173.0 coverage there remains a follow-up when the
channel catches up or that packaging policy is explicitly changed.

## Security evidence and limits

The host source advances Nix 2.34.9 → 2.35.6, OpenSSH 10.6p1 → 10.6p2,
curl 8.22.0 → 8.23.0, and Git 2.56.0 → 2.56.1. Host OpenSSL remains 3.5.9
and cacert remains 3.131.1.

The [official OpenSSH 10.6p2 notes](https://www.openssh.com/txt/release-10.6p2)
describe a workaround for password-authentication bypass on some Linux builds
with musl and PAM disabled. This is exact patch/version evidence; it does
not establish exposure of these glibc/PAM NixOS configurations. The existing
host-security check still validates the reviewed Nix release lines and CA
bundle rejection fixtures. No blanket CVE-remediation claim is made.

## Verification

All commands below completed successfully on r640-0 unless qualified.

- `nix fmt -- flake.nix config/default.nix config/modules/shell-tools.nix config/machines/eVolver/configuration.nix`
  and `nix fmt -- modules/rtk-check.nix`: formatting clean.
- `nix flake check --no-update-lock-file -L`: all native checks passed,
  including host-security, free-rtk, formatting/lints, developer tools,
  Fastfetch and 31 + 2 Raspberry Evolver tests; all six NixOS outputs evaluated.
- `nix flake check --no-update-lock-file --all-systems --no-build`:
  x86_64-linux and aarch64-linux outputs/check derivations evaluated.
- `tools/test/fast`: entry point, mocked runner/Registry and SSH contracts pass.
- `bash tests/software-update/contract.sh`: passes. It initially failed
  because it assumed the root package input was generated node nixpkgs_5;
  it now resolves the node from the root input. The updater itself was unchanged.
- The initial flake check exposed a stale assertion that upstream RTK must
  fail evaluation. Current upstream RTK is a free 1.2.1 package. Removing
  that ambient assumption preserves all assertions enforcing the selected
  free RTK 0.50.0 and exact devshell/server package derivation paths.
- `nix flake metadata --json --no-update-lock-file`: final lock resolves.
  A path-based before/after audit proves all 36 input paths and follows
  edges retained, 18 revisions refreshed, all hashes changed appropriately,
  and only the authorized Codex original selector changed.
- All-host package evaluation asserts Yazi occurs exactly once in every
  system package list. Before/after package-name comparison finds no removed
  tools. The final Codex/Yazi version table above was evaluated directly;
  desktop Home Manager and devshell nativeBuildInputs were checked separately.
- `nix build --no-link --no-update-lock-file --max-jobs 0 --builders ''`
  with the dedicated Codex and configured R640 Yazi package expressions
  fetched their Nix closures successfully. Absolute store-path
  `codex --version` reports `codex-cli 0.173.0`; `yazi --version` reports
  26.9.1. Neither command installs a live CLI or activates a profile.
- Nix successfully fetched Codex's fixed-output source; `nix hash path`
  matched the source hash above. `sha256sum` of the official Linux release
  artifact matched the release API digest above.
- `git diff --check`: clean. Final diff inspected; gitlinks unchanged.

Representative package expressions used with `--impure --expr`:

`let f = builtins.getFlake "git+file:///home/ash/worktrees/nix-maintenance-20261203-010612"; in f.inputs.codex-nixpkgs.legacyPackages.x86_64-linux.codex`

`let f = builtins.getFlake "git+file:///home/ash/worktrees/nix-maintenance-20261203-010612"; in builtins.head (builtins.filter (p: (p.pname or "") == "yazi") f.nixosConfigurations.r640-0.config.environment.systemPackages)`

The Codex updater invocation was
`tools/software/update/codex update --host r640-0 --revision 9297f0f756d42657e8436bde39aeeff5341622af`.
Root floating inputs and all floating nested package/library inputs were
refreshed with targeted `nix flake update <input-path> ...` commands;
the exact selectors listed above were retained deliberately.

## Review and handoff

Independent read-only review: **PASS_WITH_FOLLOWUPS** for
`0c465c26f7dc0ad9726b32624bdcb1130f54d53e` against the base above.
No actionable implementation findings or deferred review nits. The reviewer
independently compared the exact-commit lock graphs, inspected shared-module
composition, package selection and test repairs, and examined existing logs.
Heavy tests were not repeated by the reviewer. Follow-ups are the retained-pin,
eVolver-version and Pi build limitations documented here.

Trust audit: one mutation owner in the supplied isolated worktree; one bounded
read-only review agent, no implementation delegation. Original branch was
clean, base/upstream and all gitlinks recorded, all changes scoped to the root
lock/Codex selector, shared Yazi composition, two stale test assumptions and
this report. Only the scoped agent branch is authorized for publication;
main and all other branches/worktrees are preserved. Final publication SHA
and PR URL are recorded in the PR handoff and final response.

Warnings/limits: the Pi kernel identity changed with the stable package refresh,
so the existing signed-cache optimization correctly falls back to a source
build. Its cache pins were not changed. Full host closures, the Pi image,
aarch64 execution, VM/boot tests and deployments were not performed. No live
CLI, service, credentials, activation or system profile was changed. No sudo,
merge or direct-main push was used, and no existing worktree was modified.

Next action: review the scoped PR, address retained-pin debt separately, and
let an authorized human decide merge and later host deployment. Local logs,
release metadata, package snapshots and audit scripts are retained under
`.agent-state/maintenance-20261203/` in this worktree (ignored, not PR contents).
