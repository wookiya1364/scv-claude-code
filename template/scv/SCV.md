# scv/SCV.md — SCV workflow index

> **This file is the index and rules for the SCV workflow.** Project-root
> instruction files are **never touched by SCV** and remain user-owned.
> Everything SCV needs is under `scv/`.

## Hydrate — one path

- `bash hydrate.sh init .`
- Seeds only the SCV workflow files (this index, `PROMOTE.md`, `REPORTING.md`, `raw/`, `promote/`, `archive/`). There is no standard-doc scaffolding step — `action:promote` and `action:work` are usable immediately, on new and existing projects alike.
- External docs (Confluence etc.) hook in via `refs:` in PLAN.md frontmatter. Facts the model can derive from the codebase are not pre-documented; decisions worth keeping go to `scv/DECISIONS.md`.

## Top-level rules (immutable)

These seven clauses are the highest layer of every SCV rule. Each clause summarizes a
rule that already exists elsewhere and points at it — the clause is the authority, the
pointer is the provenance. No document below this section may contradict a clause, and
no document invents its own precedence: it refers here instead (a supersede declaration under
order (4) below is a reference, not its own precedence).

1. **Ask at the start, don't guess** — what only the person can decide (what is wanted, the
   outline of the plan) is asked before the work builds on it, in one batch, and the person
   confirms it once. After that the work runs to the end without asking: a decision that comes
   up on the way takes the recommended option and is listed in the end report, and the person
   checks the result at the end (`core/contracts/choices.md`, "Ask only at the ends";
   `SCV_ASK_MODE=every` asks each decision as it comes up). What is not known is never made up —
   it is found in the conversation or the repository, or it is asked at the start.
   Source: this section since 1.0 (formerly "No speculation" + "One at a time"); the two ends
   since 0.107.0.
2. **The archive is immutable** — never edit the body of any document a person wrote under
   `scv/archive/` (PLAN.md, TESTS.md, ARCHIVED_AT.md and the like); obsoleting a plan touches
   only three frontmatter fields on its PLAN.md. Files a script regenerates from those
   documents — the archive index, a plan's deck HTML — are not records and may be rebuilt.
   Source: the work, regression and sync protocols ("Never" lists).
3. **No write without a receipt** — creating a plan file, or writing outside `scv/`,
   requires a host-issued action receipt. Source: `core/contracts/guard.md`.
4. **One demand, one place** — a requirement is written in exactly one document; any
   second place only refers to the first. Source: the per-turn hook's routing comment
   (`core/template/hooks/on-user-prompt.sh`).
5. **No completion without evidence** — say what was verified, what is estimated and what
   is unverified, and what you decided for the user, and never mix them. A turn that used
   tools ends its final report with those lines, checked against the evidence list the stop
   hook builds from this turn's tool calls. Source: `core/contracts/finish-report.md` (0.82.0+),
   with the writing contract's "Facts and estimates never mix" (`core/contracts/writing.md` 11).
6. **Pure functions in a pipeline** — every plan is designed and implemented as pure steps
   composed left to right, with side effects only at the ends. Source: the promote
   protocol's `## 순수함수 · 파이프라인` requirement, the work protocol's implementation
   principles, and `core/contracts/purity.md`.
7. **Yield to the user** — when an SCV rule contradicts an explicit instruction from the
   user, the SCV rule yields, and the answer says so in one line. One exception the user set
   in advance: a requested change measured to be harmful, or to have no effect, is not put in
   as asked — it is asked about once (choice tool, else one text question; with no one to ask,
   the real cause is fixed instead) even when the user said not to ask, and the user's pick,
   "as requested anyway" included, stands (`core/contracts/rewrite-principle.md`).
   Source: this section (rule-constitution plan, 2026-09).

**Resolution order.** When two rules disagree, decide in this order: (1) a clause above;
(2) the rule with the narrower scope; (3) the step rule of the action being executed,
over any always-on text (hooks, per-turn guidance); (4) the later rule, only when it
declares that it supersedes the earlier one. Two rules that disagree with no such
declaration are a conflict and are treated as a bug: follow one, say which in one line,
and record it. This paragraph is the only place the resolution order is stated — every
other document refers to "Top-level rules" instead of restating it.

## How SCV talks to you

- **You don't have to type commands.** With `scv/scv_settings.json`
  `SCV_ALWAYS_ON` absent or `on` (default), a per-turn hook prepares free
  conversation — it asks for the request to be rewritten for the answering
  model and registered, and carries the project diagnosis; the turn-end hook
  records the turn. The help action is not called every turn.
  `off` limits SCV to explicit commands. A turn already running an SCV action
  is never hijacked. One more switch on the same hook:
  `SCV_DELEGATE_EFFORT` (default `off`; `on` sends deep questions to a
  background investigator when the host ships one — the session's effort is
  never changed).
- **SCV can be switched off in one project** (v0.138.0+, on by default): the
  switch in the SCV pane, or `bash "<core>/scripts/power.sh" off` — only when
  the person asks for it. From the next message everything SCV does by itself
  here stops: rule texts, checks, records, and the refusal of an agent's push,
  PR or deletion. An SCV action the person calls still runs and says in one
  line that SCV is off. Only this project on this computer is off — teammates
  keep theirs. `power.sh on` brings it back.
- **Answers lead plain.** A bold topic line, the result first in a short lead
  without a bullet, then bullets (connected reasoning as one short paragraph); code
  values only when asked.
  Switch: `SCV_PLAIN_LANGUAGE=off` (no sentence or length count).
- Hosts without that hook: add this line to your project-root instruction file
  so casual conversation still finds SCV:
  ```
  > This project uses SCV — see `scv/SCV.md` for workflow details.
  ```

## Workflow documents

| Document | Role |
|---|---|
| `scv/PROMOTE.md` | raw → promote → archive convention. Folder names, PLAN/TESTS, Related Documents. |
| `scv/REPORTING.md` | Collab-tool mapping (Slack/Discord) — read by `action:report`. |

## Project directory layout

```
project-root/
├── <project instructions>        # User-owned (SCV doesn't touch) — optional
├── scv/
│   ├── SCV.md PROMOTE.md REPORTING.md
│   ├── readpath.json             # raw change-tracking (auto-updated)
│   ├── promote/<YYYYMMDD>-<author>-<slug>/   # PLAN.md + TESTS.md + extras
│   ├── archive/<slug>/           # done work + ARCHIVED_AT.md (auto)
│   ├── raw/                      # free-input space; consumed → raw/stale/
│   ├── scv_settings.json         # settings (auto-created, committed)
│   └── scv_settings.secret.json  # tokens (auto-created, git-ignored)
└── (project code: src/, apps/, …)
```

**The big picture**: drop material into `scv/raw/` (or just talk) →
`action:promote` refines it into `scv/promote/<slug>/` → `action:work <slug>`
implements + tests → on pass, moves to `scv/archive/` and joins regression.

## Settings

Two files under `scv/`, and nowhere else — the project's `.env` is **not read**.

| File | Holds | Committed? |
|---|---|---|
| `scv/scv_settings.json` | language, always-on / plain-language switches, notifier, PR platform, attachment and GIF options — 27 keys | yes |
| `scv/scv_settings.secret.json` | bot tokens, repo tokens, channel IDs — 13 keys | **no** (git-ignored) |

**The file creates itself.** When an action starts and the file is missing,
SCV writes it with every key present — real defaults and a `_doc` description
per key. The secret file is created only where its git-ignore is guaranteed.
Nothing breaks without a settings file — SCV runs on defaults.

**Always write settings through the script** — it routes each key to the right
file, so a token cannot land in the committed one:

```bash
bash "<core>/scripts/settings-set.sh" SCV_LANG=korean
bash "<core>/scripts/settings-set.sh" SLACK_BOT_TOKEN=xoxb-...   # → secret file
```

Coming from `.env`? `bash "<core>/scripts/settings-migrate.sh"` once — it
copies only the keys SCV knows and never touches your `.env`. SCV warns once
only when a `.env` SCV value differs from the settings file.

**Updates never overwrite your values** — sync adds only missing keys.

## Four places things get written — and which is which

| Where | What lives there | Who writes it |
|---|---|---|
| `scv/conversations/` | An idea still being shaped; grows across turns, becomes a plan. | you, deliberately |
| `scv/promote/` · `scv/archive/` | The plan itself, and what actually happened. | the promote and work actions |
| `scv/DECISIONS.md` | The decision — what won, why, what was discarded. Append-only. | **automatic**, at plan approval / archive / obsolete |
| `scv/journal/` | Every turn, verbatim (redaction-filtered). | the hooks, always |

One line: **a conversation is a draft of something not yet decided; a decision
is the thing once it is.** The journal is the raw tape underneath both.

Useful commands on top of these records:

```bash
bash "<core>/scripts/record-read.sh" --key <name>     # read one decision back
bash "<core>/scripts/recap.sh"                        # after clearing context: in-flight, recent decisions, blockers — writes nothing
bash "<core>/scripts/journal-append.sh" --mark blocker --key <name> "…"   # mark a turn yourself (blocker | pivot | plan)
```

## Work procedure

1. Understand the requirement → read the plan under `scv/promote/` (and its Related Documents).
2. Implement → test → fix loop (`action:work <slug>`, or `action:codegen <slug>` for TDD-first).
3. On phase completion, `action:report "<phase>" <status>` → send to the collab tool.

## Promoted documents

<!-- This section points to documents under `scv/promote/`. Add manual links as needed. -->

## Project-specific — SCV-scope rules

<!-- PROJECT:LOCAL START -->
<!-- This block is never overwritten by action:sync. -->
<!-- Put project-specific rules tailored to the SCV workflow here -->
<!-- (e.g., promote slug prefix policy, mandatory TESTS.md sections, Phase naming, etc.). -->
<!-- Project-wide rules belong in the root instruction file — not here. -->
<!-- PROJECT:LOCAL END -->

## SCV workspace (multi-repo nesting)

<!-- SCV:WORKSPACE START -->
<!-- EMPTY = single-repo mode (default). SCV behaves exactly as standalone. -->
<!-- A child repo joins a workspace via:  action:sync --join <root-scv-git-url>  (fills the fields below). -->
<!-- Detaching = clearing `root:` (or removing this block) restores single-repo behavior with zero migration. -->
```yaml
repo_id:
role:
root:
workspace:
```
<!-- SCV:WORKSPACE END -->

## SCV template metadata

- Template version: <!-- STANDARD:VERSION -->2.0.0<!-- /STANDARD:VERSION -->
- Last sync: <!-- STANDARD:SYNCED_AT -->UNSET<!-- /STANDARD:SYNCED_AT -->
- Template digest: <!-- STANDARD:DIGEST -->UNSET<!-- /STANDARD:DIGEST -->
- Collab tool: `scv/scv_settings.json`'s `NOTIFIER_PROVIDER` (slack | discord)
