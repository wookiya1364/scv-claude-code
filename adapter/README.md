# Claude Code adapter

This directory is the hand-written Claude Code boundary around the pinned SCV
Core payload in `vendor/scv-core/`.

Adapter-owned behavior:

- `.claude-plugin/` marketplace and plugin manifests
- `skills/<action>/SKILL.md` frontmatter (`name`, `description`, `argument-hint`,
  `allowed-tools`), including per-command
  `model:` metadata
- `/scv:<action>` invocation syntax and `CLAUDE_PLUGIN_ROOT`
- Claude Code language, skill-discovery, question, install, reload, and update UX
- `scripts/apply-model-policy.sh`, `scripts/update.sh`, and the thin
  `scripts/hydrate.sh`/`scripts/sync.sh` state adapters
- the `adapter/scripts/state-index.sh` delegation shim
- `scripts/show-real-judge.sh` — the real-use report's judge command (Core
  0.68.0+, profile key `SCV_JUDGE_COMMAND`): it reads the question on stdin,
  asks Sonnet once (`claude -p`, no tools, no MCP servers, this plugin
  disabled, none of the calling session's Claude Code environment, at most
  `SCV_JUDGE_TIMEOUT` seconds, default 300) and prints only the answer text;
  any failure exits non-zero with no output, and the report counts that batch
  as undecided. The profile's `SCV_CHOICE_REJECTED_PREFIX=<tool_use_error>`
  marks a choice-tool call Claude Code rejected before the user saw it
- `scripts/relay.sh` — the relay that lets open sessions run the newest
  installed version without `/reload-plugins`. Claude Code reads a plugin's
  hook list and skill texts when a session starts and keeps using that
  version's folder after an update. So every command in `hooks/hooks.json`
  is `sh "${CLAUDE_PLUGIN_ROOT}/scripts/relay.sh" hook [--turn] NAME="value" … -- <script>`:
  the relay (plain `sh`, no other program on a turn's later hooks) reads
  `plugins/installed_plugins.json`, picks the highest version folder of the
  same install place that also has a relay, turns each value that starts with
  `@/` into a path under that folder, sets `CLAUDE_PLUGIN_ROOT` to it and
  becomes the real hook (`exec`). `--turn` (on `UserPromptSubmit` and
  `UserPromptExpansion`) writes the pick to `<config>/scv-live/.turn/<session>`;
  the turn's other hooks read that file, so one turn never mixes two
  versions. Anything unreadable, a dev checkout, or no newer version means
  the session's own folder — today's behaviour. Each generated
  `skills/<action>/SKILL.md` carries one line,
  `` !`sh "${CLAUDE_PLUGIN_ROOT}/scripts/relay.sh" skill <action>` `` (placed by
  `project-core.sh`, allowed by a frontmatter line): it prints nothing in a
  session that loaded the newest version, and in an older session a notice
  that tells Claude to follow the newest text — inline up to about 24,000
  characters (Claude Code replaces a longer command output with a preview),
  otherwise as a file under `<config>/scv-live/.body/<version>/` to read
  first. Adapter-owned actions (`update`, `set-models`, `mods*`) are not
  relayed. `relay.sh verdict <old> <new>` compares what a session reads at
  start (hook list, skill frontmatter without `model:`, agents, plugin
  manifest without the version) and `update.sh apply` prints the answer as
  `RELAY: same | changed | none` — only `same` reaches open sessions with no
  reload; a new skill, a changed description or a changed hook list still
  needs one. Bump `RELAY_CONTRACT` in the script when the relay's own
  arguments change. `scripts/live.sh` is the matching piece for mods: it
  keeps a mod in a fixed folder Claude Code watches
  (`CLAUDE_CODE_PLUGIN_DIRS` + `CLAUDE_CODE_PLUGIN_DIR_WATCH` in the user
  settings), and `mods.sh update` writes the new files there
- `scripts/dashboard-move.sh` — keeps exactly one SCV pane (`scv-dashboard`).
  Since 0.123.3 the scv marketplace lists `scv-dashboard` (a `git-subdir`
  entry pinned to a scv-mods release tag) and `plugin.json` names it in
  `dependencies`, so installing scv installs the pane. Someone who installed
  the pane earlier from scv-mods would get two copies after an update (an
  update does not install a new dependency, and the engine keeps both), so
  the script installs the scv-list copy first and uninstalls the scv-mods
  copy only after that install worked; with only the new copy it runs no
  install or uninstall. `mods.sh update` runs it (`apply`), and so does
  `relay.sh verdict` (`move`) — the one new-version script an older
  `update.sh` runs. `bump-ref <marketplace.json> <version>` moves the pinned
  tag after a pane release
- `hooks/hooks.json` — journal-capture hook registration (Core 0.22.0 hook
  seam, `docs/wrapper-integration.md` §6 in scv-core): binds Claude Code's
  `UserPromptSubmit`/`Stop` events to the vendored templates
  `vendor/scv-core/core/template/hooks/on-user-prompt.sh` /
  `on-stop.sh`, exporting `SCV_CORE_ROOT`. The templates themselves (and
  the `journal-append.sh` redaction path they call) are core-owned;
  the journal registration must stay non-blocking and must never write to
  `scv/journal/` directly. The `SessionStart` registration (Core 0.47.0+,
  matcher `compact|clear|resume` — never `startup`) binds
  `vendor/scv-core/core/template/hooks/on-session-start.sh`, which prints
  the resume recap (active plans, recent decisions, the active conversation)
  to stdout right after a context reset; it writes nothing, exits 0 on every
  failure, and honors `SCV_RESUME_RECAP=off`. The `PreToolUse` / `UserPromptExpansion`
  registrations are a separate seam and are deliberately blocking: they
  point at `template/hooks/guard.sh`, which denies writes no SCV action
  accounts for. Non-blocking is a property of the journal templates, not of
  hooks as a category — see `vendor/scv-core/core/contracts/guard.md`. The `PostToolUse` registration (Core 0.65.0+, matcher = the
  profile's `SCV_CHOICE_TOOL`, `AskUserQuestion`) binds
  `vendor/scv-core/core/template/hooks/on-choice-answer.sh`: after the user
  answers, it records that the turn's registration predates the answer so the
  guard asks for a fresh registration (or `register --keep`) before the next
  editor write. It prints nothing and never blocks. A second `PostToolUse`
  registration (Core 0.79.0+, no matcher) binds
  `vendor/scv-core/core/template/hooks/on-lang-check.sh`: with `SCV_LANG=korean`
  it adds one correction line when text written since the last check drifted
  into another language, and never blocks. A `PreToolUse` entry with no
  matcher (Core 0.80.0+) runs `guard.sh` in `gate-any` mode: in a person's
  turn every tool is refused until help has been called, except the help
  call itself and `SCV_HELP_FIRST_ALLOW` (tool search, the task list, the
  app's plan and wrap-up tools). The same entry sets
  `SCV_SUMMARY_ASK="mcp__ccd_turn__wrap_up=ask"` (Core 0.102.0+, Rule S): a
  wrap-up call whose `ask` field is filled is refused, so a decision goes
  through `AskUserQuestion` before the closing text is written. Rule W
  (Core 0.104.0+) rides the same entry with no extra variable: the entry has
  no matcher, so the guard sees every tool, and its default field names are
  Claude Code's own — `wait_for_output_ms` (the desktop app's
  `mcp__terminal__read_terminal`) and `run_in_background` (`Bash`). A wait
  value of 60 seconds or more, or a `Bash` command not sent to the
  background that sleeps 30 seconds or more or sleeps inside an
  `until`/`while` loop, is refused before it runs; the project setting
  `SCV_BACKGROUND_FIRST=off` turns it off. `SCV_WAIT_FIELD` and
  `SCV_BACKGROUND_FIELD` stay unset on purpose — set them only if Claude
  Code renames those fields

Core-owned behavior:

- action protocols other than the update and model-policy adapters
- workflow shell helpers, templates, the deck engine (DeckUI, read in place from the vendored Core via `SCV_DECKUI_DIR`), and assets
- host-neutral state inspection, conflict/hydration reporting, and pointer
  finalization in `core/scripts/state-index.sh`
- shared fixtures and regression behavior

New hydrate output is host-neutral: it contains `scv/SCV.md` and no
`scv/CLAUDE.md` or `scv/CODEX.md`. A compatibility pointer is created only
when an approved sync migrates an already-existing legacy index, and only at
that file's existing path. The Claude shim preserves argv and delegates this
contract directly to the pinned Core resolver; it has no second pointer or
conflict implementation.

`scripts/sync-core.sh` materializes a checksummed immutable core release with
`adapter/claude-code.env`, pins it in `core.lock`, and refreshes the legacy
root paths used by existing Claude commands plus the test-facing `protocols/`
projection and the `contracts/` projection that root-level scripts read (the
catalog check reads `contracts/purity.md` beside `scripts/`). Those root paths are generated compatibility projections, not
independent sources of truth. Wrapper and Core releases are independently
versioned: the sync leaves root `VERSION`, the Claude plugin manifest, and the
marketplace catalog entry unchanged. `TEMPLATE_VERSION` is independently
versioned project-state schema.

SCV never fetches core at plugin runtime. Network access is limited to the
maintainer-only sync workflow or an explicit `scripts/sync-core.sh --version`
invocation.
