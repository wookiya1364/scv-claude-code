# SCV Core integration

`scv-claude-code` is the Claude Code adapter for the host-neutral
[`scv-core`](https://github.com/wookiya1364/scv-core) workflow engine.

## Release flow

```text
scv-core vX.Y.Z release
        │
        ▼
core-sync workflow (Core's release notice, the daily poll, or a manual start)
        │  verify release SHA-256
        │  materialize adapter/claude-code.env
        │  set the wrapper version, write the release notes
        ▼
chore/core-vX.Y.Z → main PR
        │  core lock + adapter + regression checks
        ▼
merged by the same run → tag → wrapper release
```

Merging into `main` releases nothing by itself. Only the sync run's own pull
request is released without a person; every other release starts from the
release button (`release.yml`). See [Releasing](../RELEASING.md).

The wrapper vendors an immutable payload rather than resolving `main` or
downloading code when a command runs. `core.lock` records both the original
source payload digest and the Claude-materialized payload digest.

Root `VERSION`, `.claude-plugin/plugin.json`, and the `scv` marketplace entry
are one adapter-release unit and must agree with each other. The sync run sets
them to the Core version it carries (`scripts/set-wrapper-version.sh`); a
wrapper-only release sets its own number by hand. The vendored `VERSION` and
`core.lock` identify the Core pin.
`TEMPLATE_VERSION` follows Core because it tracks the schema stamped into
hydrated project state. The wrapper and the Core pin recorded in `core.lock`
can therefore advance on different release schedules.

The digest fields are intentionally distinct:

- `source_payload_sha256`: canonical, host-neutral exported payload
- `payload_sha256`: payload after the Claude profile is materialized
- `artifact_sha256`: downloaded release tarball (`null` for a local checkout)
- `source_commit`: exact commit from which core was exported

## Ownership boundary

Core owns workflow semantics, shared helpers, templates, DeckUI, assets, and
common tests. The Claude adapter owns command discovery/frontmatter, slash
syntax, tools and questions, per-command model metadata, plugin installation,
self-update guidance, and host-specific paths.

Core protocols use neutral argument tokens. The Claude profile declares
`SCV_ARGUMENT_STYLE=template-string`, so user text is exposed to the model as
Claude Code's `$ARGUMENTS`; Codex uses its argv-array style in the sibling
wrapper. Materialized Claude protocols never place `$ARGUMENTS` inside a
pre-model ```` ```! ```` shell block. Claude first parses the prompt data, then
calls an allowed helper through the Bash tool with separately quoted arguments.
The wrapper contract scans every generated command and protocol for violations.

Newly hydrated projects keep canonical workflow state only in `scv/SCV.md`;
Claude and Codex hydrate the same byte-identical tree. Readers accept legacy
`scv/CLAUDE.md` or `scv/CODEX.md` state without mutating it, so an existing
project is immediately usable when Claude Code and Codex alternate on the same
repo. Migration is an explicit sync operation. Only a legacy file that already
exists is backed up and replaced by a small pointer to `SCV.md`; absent host
pointers are never created. Conflicting canonical and legacy state must stop
instead of silently choosing one.

State inspection and migration are resolved once in the pinned Core
`core/scripts/state-index.sh`; wrapper adapters only preserve argv and delegate.
Pointers are recognized solely by the exact line
`<!-- SCV:HOST-POINTER target=SCV.md -->`, independent of host-specific header
prose. A readable canonical or active legacy index together with `PROMOTE.md`
(the hydration marker since Core Template 2.0.0 retired the seven standard
docs, `INTAKE.md` included) remains hydrated even when divergent active
indexes cause an rc 4 conflict.
A pointer without its canonical target remains broken and unhydrated.

Root-level `scripts/`, `template/`, and `assets/` remain for
backwards compatibility with existing `${CLAUDE_PLUGIN_ROOT}` command paths.
The deck engine is not projected (Core 0.72.2+): the host profile's
`SCV_DECKUI_DIR=vendor/scv-core/core/DeckUI` points the deck runtime at the
vendored copy, so the plugin carries one engine.
`protocols/` and the common portion of `tests/` are projected for shared
regression. They are regenerated from `vendor/scv-core/core/` and checked by
`scripts/verify-core.sh`; edits belong in `scv-core`, not in the projection.

## Transaction and local-data boundary

`scripts/sync-core.sh` takes a repository-local owner lock, rejects unfinished
transactions, validates the worktree, and verifies all provenance before its
first live rename. Release sync binds the requested tag to payload `VERSION`,
repository, exact source commit, artifact SHA-256, and both canonical and
materialized manifest/payload digests.

The candidate and backup are staged on the repository filesystem so every
install step is a rename. An EXIT/error/signal handler restores paths in
reverse order. If any restore fails, the transaction directory is retained
and its recovery path is printed instead of deleting the only backup.

Up to wrapper 0.72.1 the wrapper also carried a projected top-level `DeckUI/`,
whose untracked runtime files the sync inventoried and migrated. That copy is
gone; a leftover untracked `DeckUI/` in an old checkout is outside every
projected path and is left alone (the deck runtime reinstalls into its cache).

Core-owned dirty files and local-only files under wholesale replacement paths
fail closed. The projection writer itself can
write only to an authorized transaction-stage descendant; direct writes to
the live wrapper are rejected, as are symlinks anywhere in that stage tree.
Core-owned live files are compared directly with stage-0 index blobs using
Git's clean-filter semantics, so stat-cache/racy-clean shortcuts cannot hide
content changes. Repository-relocating Git environment variables and Deck
cache paths overlapping the repository, temporary download, transaction, or
legacy migration tree fail closed. The transaction suite runs on Linux and
macOS.

## Maintainer commands

```bash
# Test a local core checkout without changing the pin
./scripts/sync-core.sh --source ../scv-core --dry-run

# Pin and project a local core checkout
./scripts/sync-core.sh --source ../scv-core

# Pin an immutable public release
./scripts/sync-core.sh --version X.Y.Z

# Verify lock, checksums, API compatibility, profile, and projection
./scripts/verify-core.sh
```

The workflow runs nightly, can be started manually, and accepts a
`scv-core-released` repository dispatch whose `client_payload.version` is the
released version. The nightly schedule remains the secret-free fallback if
the core repository cannot send dispatch events.

The workflow uses the built-in `GITHUB_TOKEN` by default. Repository settings
must allow GitHub Actions to create pull requests. A fine-grained
`SCV_CORE_SYNC_TOKEN` with repository **Contents: write** and **Pull requests:
write** access can be configured instead; it also allows the pushed branch and
PR events to trigger normal downstream workflows. The workflow emits an
actionable error when branch push or PR creation is denied. It runs the full
cross-platform smoke preflight before proposing a change; the downstream PR
is the single source of merge-gating checks.

## CI lanes

Normal pull requests run the same fast contract, shell, state-adapter, and
shared regression smoke on Ubuntu and macOS. Each automatic job has a hard
six-minute execution limit — macOS runs this suite at roughly twice Ubuntu's
pace, so the cap has to clear the slower lane with room to spare or a clock
starts looking like a regression. When updater or atomic-swap paths change in a
pull request into `main`, Ubuntu additionally runs one representative
source-mode dry-run and late live-swap rollback smoke. Merge pushes do not
repeat checks that already passed on the PR.

The 2,000-line adversarial sync suite is deliberately not a GitHub Actions
job. It creates dozens of full wrapper fixtures and exercises every
transaction, race, provenance, and rollback fault, so it is a maintainer
preflight rather than an interactive CI gate:

```bash
bash tests/test-sync-core-atomicity.sh
```

Ubuntu and macOS fast checks remain because they cover GNU/BSD and filesystem
differences in parallel. The Windows model-policy job covers Git Bash and
CRLF behavior. Concurrency cancels stale runs when a PR head changes, and
every workflow job is bounded by `timeout-minutes: 6` (the macOS contract lane:
10), except `core-sync.yml`, which is 120 because it waits for the Core release
files and then for its own pull request's checks.
