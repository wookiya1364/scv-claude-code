# SCV Core

[한국어](README.ko.md) · [日本語](README.ja.md)

SCV Core is the host-neutral source of truth shared by the SCV wrappers for
Claude Code and Codex. It contains the workflow protocols, scripts, project
template, DeckUI, assets, and shared regression suite. A wrapper pins an
immutable Core release, materializes a validated host profile, and adds only
the runtime-specific adapter.

Versions live in files, so this page never goes stale:

| Contract | File | Meaning |
|---|---|---|
| SCV Core | [`VERSION`](VERSION) | Shared behavior and release payload |
| Core API | [`CORE_API`](CORE_API) | Wrapper/core integration contract |
| Template | [`TEMPLATE_VERSION`](TEMPLATE_VERSION) | Hydrated project-template schema |

The latest published Core is on the
[releases page](https://github.com/wookiya1364/scv-core/releases/latest).
The installable plugins live in:

- [SCV for Claude Code](https://github.com/wookiya1364/scv-claude-code)
- [SCV for Codex](https://github.com/wookiya1364/scv-codex)

## Design

```mermaid
%%{init: {'theme':'base', 'themeVariables': {'primaryColor':'#1e1e1e','primaryTextColor':'#fff','primaryBorderColor':'#9096a8','lineColor':'#e7e9f0','secondaryColor':'#2d2d2d','tertiaryColor':'#1e1e1e','background':'#171922','edgeLabelBackground':'#171922'}}}%%
flowchart LR
  Core["SCV Core<br>protocols · scripts · hooks · template"]
  CC["Claude Code wrapper<br>(/scv:…)"]
  CX["Codex wrapper<br>($scv:…)"]
  Mods["SCV mods marketplace<br>scv-dashboard pane"]
  Proj["Your project<br>scv/ plans · tests · records"]
  Core -->|"release tarball<br>+ SHA-256"| CC
  Core -->|"release tarball<br>+ SHA-256"| CX
  CC -->|"action:mods"| Mods
  CC -->|"runs locally, no runtime fetch"| Proj
  CX -->|"runs locally, no runtime fetch"| Proj
  classDef key fill:#FFE082,stroke:#F57C00,stroke-width:2px,color:#000
  class Core key
```

Core owns 18 of the 23 SCV actions. `update`, `set-models`, `mods`,
`mods-install`, and `mods-remove` are deliberately adapter-owned
because installation, model selection, and plugin commands depend on the host.

Canonical protocols use `action:<name>` and `{{SCV_ARGS}}`; wrapper syntax and
argument transport are supplied only through a validated host profile.
`scv/SCV.md` opens with the top-level rules and the order in which conflicting
rules are resolved; every protocol defers to it.


### Actions at a glance

| Action | What it does | Owner |
|---|---|---|
| `action:help` | Rewrite a request for the answering model · short overview | Core |
| `action:status` | What's in flight: raw changes, active plans, epics, handoffs | Core |
| `action:promote` | Materials → plan folder (`PLAN.md` + `TESTS.md` + diagrams) | Core |
| `action:work` | Implement · run tests · archive · PR with evidence | Core |
| `action:codegen` | TDD-first variant: tests drive the code, Red → Green | Core |
| `action:deck` | Plan → numbered screen spec; any markdown → doc / slides | Core |
| `action:update` | Plugin update guide | wrapper |
| `action:regression` | Run every archived plan's tests as one suite | Core |
| `action:report` | Post a phase result to Slack/Discord with artifacts | Core |
| `action:sync` | Refresh SCV templates + detect code↔plan drift | Core |
| `action:install-deps` | OS-specific install commands for the CLIs SCV uses | Core |
| `action:workspace` | Multi-repo umbrella setup | Core |
| `action:handoff` | Declare work another repo must do | Core |
| `action:set-models` | Pick the model policy per action | wrapper |
| `action:routine` | Run a one-file maintenance routine | Core |
| `action:mods` | Update installed SCV mods + list them | wrapper |
| `action:mods-install` | Install one SCV mod | wrapper |
| `action:mods-remove` | Remove one SCV mod | wrapper |
| `action:ask-mode` | Ask only at the start and the end, or everywhere | Core |
| `action:catalog-source` | No comments in code — the catalog is the source | Core |
| `action:gear` | Run or make gears — reusable work units in `scv/gears/` | Core |
| `action:words` | Word dictionary — say B instead of A, inflections included | Core |
| `action:install` | First-time setup: project files, settings, language, tools | Core |

### The loop

Behind the conversation, one loop runs everything. Each plan's tests join the
regression suite when it is archived, so every later change is checked against
all of them.

```mermaid
%%{init: {'theme':'base', 'themeVariables': {'primaryColor':'#1e1e1e','primaryTextColor':'#fff','primaryBorderColor':'#9096a8','lineColor':'#e7e9f0','secondaryColor':'#2d2d2d','tertiaryColor':'#1e1e1e','background':'#171922','edgeLabelBackground':'#171922'}}}%%
flowchart LR
  Talk["Conversation<br>(just talk — every turn is rewritten and recorded)"]
  Promote["Plan + tests<br>action:promote"]
  Work["Implement + run tests<br>action:work"]
  Archive["scv/archive/"]
  Regression["Regression<br>every archived test"]
  Talk -->|"plan ready"| Promote
  Promote --> Work
  Work -->|"tests pass + approval"| Archive
  Archive --> Regression
  Regression -.->|"safety net for the next change"| Promote
  classDef key fill:#FFE082,stroke:#F57C00,stroke-width:2px,color:#000
  class Promote,Regression key
```

### Every turn

Commands are not the only entrance. A per-turn hook prepares free conversation
(`SCV_ALWAYS_ON`, default on): it asks the model to rewrite and register the
request, and injects a short project diagnosis, so the model starts from the
real state instead of asking for it. That registration is the turn's only
preparation step — the help action is not called every turn (it rewrites a
request when you type it yourself), and the turn-end hook writes the
conversation record. The rules text is carried once per context and again
when an answer breaks the answer shape.

- **Plain language** — answers lead with a bold topic line, then short
  bullets with the result first, and show code values only when asked
  (`SCV_PLAIN_LANGUAGE`). The stop hook checks the
  answer's shape (`SCV_ANSWER_LINT`).
- **Per-model prompting** — when a wrapper ships a model's official prompting
  guide (a verbatim offline copy), the model reads it once per context and rewrites
  the request as the best prompt for that model — the guide alone decides how
  the rewrite is written (a model with no guide of its own reads the common
  guide). Every turn, the rewritten request and the turn's scope are
  registered. File writes before the turn is registered are refused, and a
  turn that ends without the registration or the rewritten-request quote is
  blocked once (`SCV_MODEL_PROMPTING`).
- **Resume recap** — after compaction, `/clear`, or a resume, a session-start
  hook re-injects the active plans, recent decisions, open items, and the
  active conversation (`SCV_RESUME_RECAP`); one record expands by name with
  `core/scripts/record-read.sh --key <name>`. It needs a session-start hook
  from the host.
- **Show the real thing** — when a turn changes the deliverable, the first
  time it runs the model runs the smallest real thing and shows its actual
  output (command output, screen, function result), then asks continue or fix
  with the host's choice tool; a turn that changes nothing says so and asks
  nothing (`SCV_SHOW_REAL`, [contract](core/contracts/show-real.md)).
- **Background investigation** — with `SCV_DELEGATE_EFFORT=on` (default off),
  a deep question goes to a background investigator whose report lands in
  `scv/raw/`. The session's model and effort are never changed. It needs an
  agent from the host.

Project settings live in `scv/scv_settings.json` (+ a git-ignored secret file),
created automatically with every key documented; the project `.env` is not
read. Every key and its default:
[`core/template/scv/scv_settings.example.json`](core/template/scv/scv_settings.example.json).

### Plans, evidence, and history

- **Plans as pictures** — every plan carries a pure-function pipeline section,
  and the deck action renders a plan's picture doc (`FEATURE_ARCHITECTURE.md`)
  as a numbered screen spec: one big picture with numbered markers, the detail
  for each number beside it, and a validation table, with `PLAN.md` and
  `TESTS.md` as source tabs.
- **Pure-function catalog** — every function marked `@pure` or `@deterministic`
  carries a role, a kind, and examples beside the code, and
  `core/scripts/pure-catalog.sh build` turns them into a catalog (a contents
  page plus one file per kind). `check` refuses an empty field, an example that
  does not run as written, two functions with the same output for the same
  input, and a stale catalog.
- **Catalog reuse** — Work and codegen read the catalog before writing
  a new pure function, so an existing one is reused instead of rewritten.
  `build --project` does the same for any project and language, knowing only
  comment prefixes ([the purity contract](core/contracts/purity.md)).
- **Composition checklist** — pure steps are the base; how they are composed
  decides speed and memory. Every plan answers the composition questions with
  evidence, again from the code before archiving, and `deck` warns about a
  missing table or an answer without evidence
  ([the composition contract](core/contracts/composition.md)).
- **Measuring pure functions** — `core/scripts/pure-bench.sh` measures a
  function (or one shell command) for time, memory, GPU and programs called,
  and how time grows at 4x input. A changed function that got slower than the
  code before the work stops the turn, and you decide with the real numbers.
- **Choosing how steps are composed** — `core/scripts/pipe-arrange.sh` takes
  a list of line-stream steps and a sample input, measures each step once, and
  computes a faster order instead of trying every order. It runs the chosen
  order once to check the answer is the same, and shows a table; you decide.
- **SCV's own graph** — docs links, archived plans → files, decision
  references, and files that change together, rebuilt automatically by
  promote and work with bash and jq, no install (`SCV_GRAPH`). Graft is
  optional: when it is installed, plan and work headers also list code
  candidates and change impact (`SCV_GRAFT`); SCV never installs it.
- **Past work** — the model looks in the archived plans (`scv/archive/`), the
  active plans and the decision log directly; the once-per-context rules text
  tells it to. There is no search command.
- **Decisions** — `scv/DECISIONS.md` is append-only and written at plan
  approval, archive, and obsolete, plus lessons learned along the way.
- **Process metrics** — `core/scripts/metrics.sh` reads the project's own
  records (archive index, plans, conversations, decisions) and reports the
  process as numbers. It writes nothing. `--signals` gives three lines, also at
  the end of `action:status`: how many plans were reworked (and whether that is
  rising), how long replies waited, and how many plans are open.
- **Several drafts** — with `SCV_VARIANTS=on`, `action:work` builds a plan as
  several drafts side by side (`SCV_VARIANT_COUNT`, 3 by default).
  `core/scripts/fan-out.sh` runs the plan's checks on each draft, puts the ones
  that pass on one page, and records in the decision log why the others were
  dropped once you pick one. Off by default: tokens grow with the number of drafts.
- **Lead session** — on a host with background agents, `action:work` hands a
  plan's steps to a worker in the background, and the session you talk to only
  receives and routes: a message sent mid-work no longer cuts the work. A
  worker's "finished" is checked against its evidence and shown to you first;
  a PR, a push, a release or a delete waits for your yes. On by default
  (`SCV_LEAD=off` turns it off); each worker costs about 70,000 tokens.
- **Evidence** — PR attachments follow the recorded test run rather than file
  names, one PR per branch, and the same evidence can go to the team channel.

### State index and DeckUI cache

The shared state index is always `scv/SCV.md`. During the transition from older
wrappers, readers may fall back to `CLAUDE.md` or `CODEX.md` only when
`SCV.md` is absent. A mutating sync fails closed if independent state indexes
diverge. Core owns the single resolver and pointer finalizer used by both
wrappers; compatibility pointers are recognized only by the exact
`SCV:HOST-POINTER target=SCV.md` marker.

DeckUI source is immutable in installed wrappers. Dependencies, generated
decks, and build output live in a cache keyed by the canonical Core payload
hash, so Claude Code and Codex reuse the same runtime without writing into
either plugin. `SCV_DECK_CACHE_DIR` may override the default user cache.

Cache initialization and legacy migration never replace a destination that
appears concurrently, never follow destination-ancestor links, and reject
cache/legacy overlap before writing.
The cache base, payload namespace, runtime target, lock, staging, installation,
and cleanup all remain anchored to verified open directory descriptors. A
concurrent path or ancestor replacement therefore fails closed without
redirecting writes or deletions.

Legacy migration is strict by default: a pre-existing cached value that
differs from its source is a collision.

Persistent legacy sources may
explicitly use `migrate --from PATH --reuse-existing`. After preflighting every
eligible entry, one differing pre-existing destination makes the current cache
authoritative and skips the whole legacy source—equal and missing entries are
not copied.

With no mismatch, migration remains additive; a late collision
still fails closed. Ephemeral existing-vendor recovery must remain strict
because that source may be removed after a wrapper swap.

### Guard and merge-time gates

Core also ships the checks that keep this workflow honest. A workspace guard
runs as a `PreToolUse` hook and refuses two things: creating a plan file, and
writing outside the workflow directory — unless the host has reported, anywhere
in this session, that an SCV action is running. That report is the one signal
the model cannot fabricate, which is why the guard keys on it.

A third rule
refuses file writes until the current turn's rewritten request is registered
(per-model prompting, above). The guard fails open on an
empty payload and where no JSON reader exists, rather than blocking every
project; a receipt store it cannot write is the one failure that closes. It
stays inert where SCV was never adopted.

Registering it is the wrapper's job:
the wrapper passes `SCV_GUARD_MODE` per hook entry, so the script never names a
host. The rules live in [the guard contract](core/contracts/guard.md).

Two merge-time gates cover what a hook cannot see.
`core/scripts/check-provenance.sh` denies a pull request that changes code but
adds no archived plan under `scv/archive/<slug>/PLAN.md`; a diff that touches
nothing but prose and the workflow directory is not a code change.

`core/scripts/check-vendor-provenance.sh` denies a pull request that rewrites a
wrapper's `vendor/scv-core/` on a branch that is not the sync bot's — the bot
resolves the published release artifact and records both the canonical and the
materialized hash, while a hand copy records whatever the working tree happened
to hold.

Both exempt the bot's own `chore/core-*` branch, and both accept a declared
exception in the pull request title: `[no-plan: <reason>]` and
`[manual-vendor: <reason>]`. The reason is required; an empty marker is refused.
No target branch is exempt — a pull request into `main` is checked like any other.

Core's own CI runs the provenance gate;
the vendor gate ships for the wrappers, which are the repositories that carry a
vendored Core.

A third gate guards privacy. `core/scripts/check-privacy.sh` refuses a pull
request whose commit messages or added lines carry a local home path, a session
id or session link, or a word from a private list kept outside the repository
(`SCV_PRIVACY_TERMS`); author name and email are checked only with
`SCV_PRIVACY_EMAILS=on`. Core's CI runs it on every pull request, and
`tools/privacy-audit.sh` sweeps the whole repository.

See [Architecture](docs/architecture.md),
[Wrapper integration](docs/wrapper-integration.md), and the
[Core and wrapper ownership guide](docs/core-wrapper-ownership.ko.md) (Korean)
for the complete boundary.

## Verify and test

```bash
bash tests/run.sh
bash core/tests/run-dry.sh
for test_file in core/tests/test-*.sh; do bash "$test_file"; done
```

`tests/run.sh` also checks this page against the repository with
`tools/check-readme.sh` — every setting, action, and link it names must exist,
and the three language editions must match.

DeckUI source-checkout development additionally requires Node.js and pnpm:

```bash
pnpm -C core/DeckUI install --frozen-lockfile
pnpm -C core/DeckUI typecheck
pnpm -C core/DeckUI build:deck
```

## Export and vendor

Create a verified host-neutral export:

```bash
tools/export-core.sh --output /tmp/scv-core-export
```

Materialize it for a wrapper from a local checkout:

```bash
tools/vendor-core.sh \
  --source /path/to/scv-core \
  --target /path/to/wrapper/vendor/scv-core \
  --profile /path/to/wrapper/adapter/host-profile.env
```

Vendoring records source and materialized hashes in `core.lock.json`.
Development dependencies, build output, caches, links, and special files are
excluded from exports.

## Release

```bash
tools/release-artifact.sh --output-dir dist
```

For version `X.Y.Z`, this creates:

- `scv-core-vX.Y.Z.tar.gz`
- `scv-core-vX.Y.Z.tar.gz.sha256`

Merging into `main` releases nothing. A release goes out when a person starts
the release workflow (`gh workflow run release.yml`, or the Actions tab): it
reads `VERSION` on `main` and, only when that version has no tag yet, runs the
checks, creates the `vX.Y.Z` tag, publishes those files and then notifies both
wrappers with a Core-sync event.

The cross-repository token is required: a release that cannot notify them is
marked failed, though the published assets are unaffected. Both wrappers also
poll daily, so a failed notification delays propagation rather than losing it.

Wrapper automation verifies the checksum, regenerates its
host-specific projection, runs regression tests, and opens a PR to `main`.
When its checks pass, the wrapper merges that PR and publishes its own
release. See [Release and integrity](docs/release.md).

## Contributing

The only permanent branch is `main`. Work branches merge into it by pull
request, and a release goes out only when the release workflow is started. See
[the branch policy](.github/BRANCHING.md).
