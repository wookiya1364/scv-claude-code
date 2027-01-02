---
name: guard
version: 1.0.0
status: active
last_updated: 2026-08-12
standard_version: 1.0.0
merge_policy: overwrite
---

# Workspace guard contract

The guard is a `PreToolUse` hook that denies two things: creating a plan file
without a receipt, and writing outside the workflow directory without a receipt.
This file is the single declaration both the guard and
`tests/test-guard-consistency.sh` read, so a rule and the documents describing it
cannot drift apart silently.

A **receipt** is minted when the host itself reports that an SCV action is
running. The model cannot fabricate a host event, which is what makes the receipt
worth keying on — unlike any marker written into the project, which the model
could write itself.

## Guarded path classes

```guard:guarded
plan-create   <scv_root>/promote/*/PLAN.md
plan-create   <scv_root>/promote/*/TESTS.md
plan-create   <scv_root>/promote/*/WRAPUP.md
plan-create   <scv_root>/promote/*/FEATURE_ARCHITECTURE.md
outside-write **
```

`plan-create` matches creation only. Editing a plan file that already exists is
always allowed — filling in `<TODO>` spots and transitioning `status:` are normal
steps, and denying them would break the very actions the guard protects.

`outside-write` means any path in the project working tree that is neither under
`<scv_root>` nor in the exempt list below.

## Exempt path classes

```guard:exempt
*.md
.gitignore
.gitattributes
LICENSE
<host_config>
```

This list is duplicated by the CI provenance gate on purpose, and
`core/tests/test-guard.sh` (T21) asserts the two agree. If they diverge, the
product states two different definitions of "a code change".

`<host_config>` is the host's own settings file (for example a runtime config
under a dotted host directory). It is host configuration, not project code, and
its keys are negotiated with the user at runtime, so no fixed script can write it
generically.

The settings files are deliberately **not** exempt. A project's settings file is content
worth watching; the sanctioned writes go through `scripts/settings-set.sh`, which is a
shell invocation and therefore never reaches an editor-tool rule at all.

## Receipt-minting actions

Every action in `core/actions.json` mints. The set is declared here so adding a
new action fails CI until someone records a guard decision for it.

```guard:mint
help
status
promote
work
codegen
deck
update
regression
report
sync
install-deps
workspace
handoff
set-models
routine
mods
mods-install
mods-remove
ask-mode
catalog-source
gear
words
install
```

Five of these (`update`, `set-models`, `mods`, `mods-install`, `mods-remove`) have `entrypoint: null` in
`core/actions.json` — Core ships no executable for them. On a host that mints from
a script invocation, they mint from the wrapper adapter's own scripts instead, so
an adapter script directory must be part of the mint allowlist.
`SCV_GUARD_SCRIPTS` accepts a colon-separated list of directories for exactly
this reason — the vendored Core scripts and the adapter's own scripts are two
places, and with a single value the adapter-owned actions could never mint.
Each entry keeps the fixed-string match; the list adds no globs and no regex.
Entries must be absolute paths — anything else (including whitespace fragments
from a hand-wrapped list) is dropped rather than matched, because a relative
fragment is a substring almost every command contains.

The match itself is a substring test on the command text: a command that
merely NAMES a listed directory mints, without executing anything from it.
That is a known and accepted limit — the guard closes the accidental path,
and an adapter adding a directory to the list should know it is also handing
the model a phrase that unlocks the session.

Narrowing this set was tried and rejected. With only `{work, codegen}` minting,
five protocol-instructed writes are denied while an action is legitimately
running — which is worse than a passive document sanctioning a bypass, because
the protocol is telling the model to do the denied thing.

The cost of the wide set is stated plainly: one read-only action unlocks the
session. What the guard enforces is "an SCV action ran in this session", not
"this write belongs to planned work". The second property is enforced by the CI
provenance gate at merge time. The two layers do different jobs and must not be
described as if they did the same one.

A third gate, `check-vendor-provenance.sh`, sits beside the provenance one and
answers a different question again: not what produced a change, but who moved
the pinned Core. It is not part of this contract and never denies a tool call —
it is named here only so the three are not mistaken for one.

## Self-block audit

Every protocol that writes a guarded path must run an action script before that
write, or the guard blocks the action it exists to protect. Verified by hand on
2026-08-12; a regex cannot express the ordering relation reliably.

| Protocol | First mint | Guarded write before it? |
|---|---|---|
| codegen | 47 | no |
| deck | 75 | no |
| handoff | 62 | no — its writes target a temp dir, outside the working tree |
| help | 16 | no — help writes nothing; it only runs its read-only script |
| catalog-source | 46 | no — its writes (settings, catalog, the moved code) are made by the minting script itself |
| gear | 49 | no — the list call comes first; a tooth body or a gear text is edited only after `gear.sh new` created it |
| words | 50 | no — the list call comes first, and its only write (the dictionary file) is made by the minting script itself |
| ask-mode | 45 | no — its only write (the settings file) is made by the minting script itself |
| install | 43 | no — the read-only plan call comes first, and its writes (the seeded workflow files, the settings file) are made by the minting script itself |
| install-deps | 36 | no |
| promote | 12 | no |
| regression | 45 | no |
| report | 18 | no |
| routine | 45 | no |
| status | 28 | no |
| sync | 40 | no |
| work | 32 | no |
| workspace | 36 | no |
| mods | — | adapter-owned; Core ships no write |
| mods-install | — | adapter-owned; Core ships no write |
| mods-remove | — | adapter-owned; Core ships no write |
| set-models | — | adapter-owned; Core ships no write |
| update | — | adapter-owned; Core ships no write |

`help` was once the one real ordering hole: its language setting was written before
any script ran, so on a mint-from-script host the first interaction in a fresh
project had no receipt yet. Routing it through `scripts/settings-set.sh` closed it.
Help no longer writes anything — first-time setup, the language included, is
`install`, whose writes are made by its own minting script.

## Sanctioned exceptions

Phrases that read like a bypass but are not, anchored to a phrase unique to the
excused line so an excuse cannot outlive the text it excuses — and cannot go
stale when the file above it gets shorter (0.57.0; line numbers did exactly that).
`tests/test-guard-consistency.sh` fails when a phrase vanishes, matches more than
one line, or sits on a line that no longer needs excusing.

```guard:exceptions
core/protocols/deck.md:"Never edit generated output" — forbids hand-editing generated output; the opposite of a sanction
core/integrations/loop-runner.md:"사용자가 자유 형식으로 직접 작성" — the subject is the user writing their own loop prompt, not the agent authoring a plan
core/template/scv/raw/README.md:"계획 폴더를 손으로 만들지 마세요" — forbids hand-creating a plan folder and says why
core/protocols/promote.md:"Raw originals under" — forbids moving raw originals by hand
core/protocols/promote.md:"never by hand-editing the settings file" — forbids hand-editing the settings file; routes the write to a script instead
core/protocols/promote.md:"confirm the user actually said this project has design tokens" — about mockup colour values, unrelated to workflow artefacts
```

## Failure behavior

Two inputs fail **open**, and only those two. An empty payload — nothing arrived
on stdin, so there is no write to judge. No JSON reader on the machine — with
neither `jq` nor `python3` the guard cannot see a path at all. Both print one line
to stderr and allow.

A payload that arrives but does not parse also allows, by a different route and
without the stderr line: no target path can be read out of it, so neither rule
finds anything to match.

Failing open on unreadable input is deliberate and it is not a strength trade
worth reversing. The hosts already proceed when a hook script is missing or times
out, so an adversary deletes the script rather than corrupting its logic — closing
on unreadable input buys almost nothing against that, while a single guard bug
would deny every write in every project at once. Make the failure loud, not fatal.

**An unusable receipt store fails closed — and says so.** This is the exception
to everything above. Closing is deliberate: the receipt's absence is what
denies, and a shell tool can chmod the store, so failing open here would let one
command switch the guard off. The closed posture belongs to the two write
rules — gate-bash still allows a command that calls into a listed script
directory, receipt or not, because bricking the very actions that mint would
leave no way out. What used to be wrong was the silence. `mint` was
best-effort and mute, `has_receipt` stayed false for the whole session, both
rules refused everything, and the deny message said "run an action" — which
mints into the same broken store and cannot help. Now the failure is loud at
both ends: a mint that cannot record prints one stderr line naming the store,
and a gate that denies because the store is unusable swaps its reason for one
that names the store path and points at `SCV_GUARD_STATE`, instead of blaming
the workflow.

**A hook that runs out of time also lets the write through** — the host cuts it (5 seconds in both
wrappers) and proceeds. So nothing slow may stand in front of a refusal. The turn-plan check takes a
photo of every uncommitted file before a shell command, and its cost grows with the repository;
since v0.138.0 it runs last, from `allow`, after every rule has had its say, and a refused command is
not photographed at all. The one place where it still runs first is `gate-any` on a tool that is not
a shell command: Rules Q and F count the files the previous command changed. When two hooks see the
same call, the call id decides and only the first takes the photo.

The guard is inert where SCV is not adopted: resolve the workflow root by walking
up from the payload's working directory, and allow immediately when there is
none. Do not test for a directory relative to the current directory — a caller
one level down would silently disable the guard.

## The project switch (v0.138.0+)

A person can switch SCV off for one project (`scripts/power.sh off`). While it is off this hook has no opinion in
any mode: no rule refuses, and `mint` records nothing. `SCV_GUARD=off` stays a process value; this is the one value
the guard takes from a file, because it is a person's decision about one project on one computer. The file sits in
the repository's `.git/scv-off/`, so it is never committed.

- **It never frees the turn it was used in.** The value is read once per message and kept for that turn. Switched
  off in the middle of a turn, the rules hold until the next message; switched on in the middle of a turn, they come
  back with the next message. A subagent follows the session that started it.
- **A subagent does not switch it off.** `gate-bash` refuses a subagent's command that runs `power.sh … off`: it
  would lift the gates that stop that agent from pushing, opening a PR or deleting. Reading the value, switching on
  and reading the script pass. The main session is not refused — the person can ask for it there.
- **A session SCV never spoke to** has nothing to finish: it is let through as soon as the switch is off.
- Limit: a command that writes into `scv-off/` by itself, without the script, is not watched.
- While on, the check is one look for that folder: no program starts.

## Rule P — this turn's request must be registered first (v0.62.0+)

In `gate-write` mode only, before Rule A, the guard asks `scripts/model-prompting.sh gate` whether
this turn's user message has been rewritten and registered (0.88.0+: two lines, `scope` and
`rewrite` — no requirement list). The script prints a deny reason (with the exact `register` command) or
nothing. It has no opinion — and the guard falls through to Rules A and B — when the host ships no
prompting guides, when no turn token exists (the prompt hook did not run), when `SCV_MODEL_PROMPTING=off`,
or on any failure. `SCV_GUARD_RULE_P=off` disables this rule alone. Shell commands are not gated by
Rule P; the Stop hook's once-per-turn block is the net for a turn that never registered.

Since v0.65.0 the guard passes three facts from the payload: the session id (each session is judged by
its own turn and registration — another session's registration neither unlocks nor blocks it), the
subagent id (a write from inside a subagent is never refused for a missing registration — that agent received
no person's message), and whether any target is a project file outside the workflow tree. With them the script
also refuses the first write after a choice-tool answer that came after the turn's last registration (register
again; `register --keep` when the scope is unchanged), and a project-file write while the last
registration's `scope` cell opens with a whole-turn no-change phrase (`변경 없음 — …` and the listed
equivalents; a cell naming an exception is never refused). A subagent's write follows these two checks of the
session that delegated it, with a reason that hands the edit back to the lead. Writes inside the workflow tree
(the records) are never refused for the scope.

Since v0.129.0 a subagent's shell command that calls `model-prompting.sh mark` or `register` is refused, in
`gate-bash`, with one line that says no registration is needed and the work goes on without it: what the
subagent read is in the subagent's own transcript, so the call could only be refused as "not read", or — if
accepted — overwrite the registration of the session that delegated the work. Reading the script, its `status`,
and text that only mentions the command are not touched; `SCV_GUARD_RULE_P=off` switches this off too.

## Rule H — removed (was: a person's turn calls help before any other tool, v0.80.0 – 0.109.0)

Removed: it refused every tool until the turn had called help, because the model wrote the conversation record
inside help and a session that skipped help stopped recording. The turn-end hook writes that record now
(`contracts/recording.md`), so nothing depends on help being called; Rule P and the Stop hook's block for a
turn that never registered are unchanged.

The hook mode it introduced stays: `gate-any` is registered by the wrapper on every tool the host can gate,
never mints and never checks paths, and carries the rules that look at a tool call itself (Rules S, Q and W
below). A wrapper may still set `SCV_HELP_FIRST_ALLOW`, the tool names Rule H let through — it is accepted
and ignored.

## Rule S — a question goes to the choice tool, not the closing-summary tool (v0.102.0+)

Some hosts give the model a closing-summary tool that can carry a question and reply buttons. In one real
session 12 of 134 turns ended by asking the user in text; in 10 of them the model had put that question into
the summary tool instead of the choice tool, so the person answered by typing. The turn-end check saw all 12,
but it only leaves a note for the next turn (holding the turn there would show the choice 10–40 seconds late).

- In `gate-any` mode, when the wrapper sets `SCV_SUMMARY_ASK="<tool>=<field>"` and the tool being called is
  `<tool>` and its input field `<field>` is not blank, the call is refused. The reason tells the model to ask
  through the choice tool first and to call the summary tool again without a question. This is before the
  closing text exists, so nothing is shown late and nothing is written twice.
- The reason comes from `scripts/choice-gate.sh summary` (`scv_summary_ask_reason`). It is empty — and the
  call passes — when this run has no choice tool: the host names none, the project sets
  `SCV_CHOICE_GATE=off`, or the host's unattended condition holds.
- Core names no tool and no field. Without `SCV_SUMMARY_ASK`, or with a malformed value, nothing changes.

## The choice tool is never refused

A call to the host's choice tool always reaches the person. Two rules used to refuse it once and let the same
question through when it was sent again: Rule Q (0.107.0, a question in the middle of the work) and Rule F (0.120.0,
an end question without a replay page). The model did send it again, so the person saw a refused question and then the
same question once more, and the guard could not tell an end question from any other. Both rules are gone.

- Asking only at the ends is guidance in the per-turn text (`contracts/choices.md`), not a check.
- A missing replay page still holds the **archive** (`scripts/work.sh`), and only when the project setting
  `SCV_REVIEW_VISUAL` is `replay` now and the plan carries `review_visual: replay`.
- A new rule must not refuse a choice-tool call. The environment value `SCV_GUARD_RULE_Q` does nothing any more.

## Rule W — long work runs in the background, not behind a foreground wait (v0.104.0+)

While the model sits in a long foreground wait, a new message from the person interrupts the work, and a plan
does not reach its end (one real session, 2026-11-25: a 200-second wait was cut off). The turn-end check would
see it only after the wait is over, so the call is refused before it runs.

- In `gate-any` mode, a tool call is refused when its input carries a wait of 60 seconds or more (the field
  `wait_for_output_ms`), or when its shell command is not sent to the background (the field
  `run_in_background`) and waits by sleeping. A command sent to the background is never refused.
- The sleeping is asked in two steps. First a cheap question about the text: one sleep of 30 seconds or more,
  or a sleep inside an `until` / `while` loop. Only when that says yes, `scripts/shell-waits.py` reads the
  command in order and adds up the seconds it can sleep in the foreground. It is refused at 60 seconds or
  more, and when the time is not known (a loop with no limit written in the command, no python). Parts sent
  to the background with `&` and text only written to a file do not count (v0.140.0+; before it the first
  question alone decided, and 57 of 77 refusals in one real project were waits under 60 seconds).
- A call whose own time limit (the field `timeout`, `SCV_TIMEOUT_FIELD`) is under 60 seconds is not refused
  for sleeping, nor is a tool that always runs in the background (`SCV_BACKGROUND_TOOLS`, names separated by
  spaces; `Monitor` when not set).
- The reason tells the model to run the work in the background and read the result when its notice comes.
  The decision and the text are pure functions: `lib/wait-gate.sh` (`scv_wait_kind`, `scv_wait_reason`).
- A wrapper whose host names the two fields differently sets `SCV_WAIT_FIELD` and `SCV_BACKGROUND_FIELD`.
- Off: the project setting or the environment value `SCV_BACKGROUND_FIRST=off`.

## Rule L — the lead session hands work over instead of doing it (v0.128.0+)

While this session works with tools the person waits. Where the host has a background agent tool
(`SCV_LEAD_AGENT_TOOL`) and the project setting `SCV_LEAD` is not `off`, the per-turn text tells the session to
hand every tool-using job to a background agent and end its turn. This rule is the check behind that text.

- In `gate-any` mode each tool use of the main session leaves one mark in the turn's folder: `handed` (an agent or
  a dedicated session was started, or a running agent was told more), `shell`, `wrote` or `call`. Asking the
  person, reading the prompting guides, the host's bookkeeping tools and the screen-control tools leave none. An
  agent started in the foreground keeps the session busy and is not a hand-over.
- The third working tool of a turn without a `handed` mark is refused **once**, with the way on: hand it over with
  what was learned so far. The same call sent again passes.
- A subagent's tools are neither marked nor refused, the transcript is never read, and a session nobody attends is
  left alone, and so is a gear turn (this session drives the gear itself). Any failure means no opinion: the call passes.
- The kinds, the limit and the text are pure functions (`lib/lead.sh`); `scripts/lead.sh mark` writes the marks.
- Limit: the project setting `SCV_LEAD_STOP_AT` (default 3; `0` only marks). Off: `SCV_LEAD=off`.

A turn that only handed work over owes no registration, quote or finish report — the agent that does the work owes
them. Its turn-end hook scans no files: it leaves the end mark, the conversation record and the journal line, so the
person can send the next message at once. A turn in which this session wrote a file or ran a command gets every
check as before.

## Rule D — every function declares pure or effect (v0.81.0+)

In `gate-write` mode the guard rebuilds the target as it will be after the edit (a Write's content, an Edit or
MultiEdit applied to the current file, a patch's added file) and asks `scripts/pure-declare.sh gate` whether the
edit adds a named function that carries neither `@pure`/`@deterministic` nor `@effect`. If it does, the write is
refused with the function names. A file whose old functions are undeclared can still be edited as long as the
edit adds no new undeclared one. No opinion for a language it cannot read (sh, ts/js, py and go are read), for a
test file or an excluded folder, when `SCV_PURE_DECLARE=off`, when the payload cannot be rebuilt (a patch that
updates a file), or when `python3` is missing. It applies inside subagents too. `SCV_GUARD_RULE_D=off`
disables this rule alone. Full rule: `contracts/purity.md`.

In a project whose catalog is the source (v0.98.0+, `scv/core/catalog/pure/SOURCE` exists), the same rebuilt
before/after pair is checked twice: `scripts/code-comments.py gate` refuses an edit that adds comment lines (strings,
regular expressions and here-documents are not comments), and `pure-declare.sh gate` asks whether each new function
has a catalog entry for that file and name (rust functions included) instead of a comment marker.
