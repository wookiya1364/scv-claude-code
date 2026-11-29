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
channel
ask-mode
catalog-source
gear
words
```

Six of these (`update`, `set-models`, `mods`, `mods-install`, `mods-remove`, `channel`) have `entrypoint: null` in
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
| help | 64 (`settings-set.sh`) | no — the settings write *is* the first script call |
| catalog-source | 46 | no — its writes (settings, catalog, the moved code) are made by the minting script itself |
| gear | 49 | no — the list call comes first; a tooth body or a gear text is edited only after `gear.sh new` created it |
| words | 50 | no — the list call comes first, and its only write (the dictionary file) is made by the minting script itself |
| ask-mode | 45 | no — its only write (the settings file) is made by the minting script itself |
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
| channel | — | adapter-owned; Core ships no write |

`help` was the one real ordering hole: its language setting was written before
any script ran, so on a mint-from-script host the first interaction in a fresh
project had no receipt yet. Routing it through `scripts/settings-set.sh` closed it, and
the fix is self-reinforcing — the write and the mint are now the same call.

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

The guard is inert where SCV is not adopted: resolve the workflow root by walking
up from the payload's working directory, and allow immediately when there is
none. Do not test for a directory relative to the current directory — a caller
one level down would silently disable the guard.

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

## Rule H — a person's turn calls help before any other tool (v0.80.0+)

The per-turn hook asks for the help action first, and asking alone did not hold: in one long working
session the model went straight to the enforced registration and skipped help for more than ten turns,
so the conversation record stopped. Rule H moves the requirement to the first tool call, before any
answer is written.

- A new mode, `gate-any`, is registered by the wrapper on every tool the host can gate. It never mints and
  never checks paths. It passes the help call itself — an SCV skill call, or a shell command that runs an
  SCV action's entry script from an SCV install (`…scv…/help.sh`, `work.sh`, `promote-helper.sh`, …; a
  project's own `help.sh` does not count) — and records that this turn called help. It passes the tool names
  the wrapper lists in `SCV_HELP_FIRST_ALLOW` (host tools; core names none). Every other tool is refused
  until the turn is marked, with a reason that names the help action.
- `mint` mode (an SCV action starting) and `gate-bash` on an action entry script record the same mark, so
  a turn that carries another SCV action the person typed is treated as having called help.
- The decision and the record live in `scripts/model-prompting.sh` (`help-gate`, `helped`). No opinion —
  the tool passes — when no turn token exists, on an automatic-input turn, in a session that never received
  a person's message, inside a subagent, when `SCV_ALWAYS_ON=off` or `SCV_FORCE_HELP=off`, or on any failure.
- A turn that uses no tool at all has no place to be stopped before its text; the Stop hook blocks that
  turn once (`help` in the once-per-turn record).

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
- The rule is checked before the `SCV_HELP_FIRST_ALLOW` list, because wrappers list the summary tool there.
- Core names no tool and no field. Without `SCV_SUMMARY_ASK`, or with a malformed value, nothing changes.

## Rule Q — a question in the middle of the work is refused once (v0.107.0+)

Under the default ask mode (`contracts/choices.md`, "Ask only at the ends"), a call to the choice tool made
after this request has already changed a file is a mid-work question. One real session asked 56 times in three days while the rule against it lived in
text only. The guard refuses that call once, before anything is shown to the person, and says the way on:
take the recommended option, keep working, list it in the end report. The same question sent again
passes — the end check and an act that cannot be undone are never blocked.

- What counts as "changed a file": a file this session wrote in this request that the turn-end check
  counts as work (record folders and host settings paths do not) — `scripts/turn-check.sh ask`.
- The decision is a pure function (`scv_ask_midwork` in `scripts/lib/choices.sh`): deny only when the
  mode is `ends`, the count is above zero and nothing was refused yet in this request.
- No opinion — the call passes — when the host names no choice tool, the mode is `every`, the turn has
  no state, or anything fails.
- Off: environment `SCV_GUARD_RULE_Q=off`.

## Rule W — long work runs in the background, not behind a foreground wait (v0.104.0+)

While the model sits in a long foreground wait, a new message from the person interrupts the work, and a plan
does not reach its end (one real session, 2026-11-25: a 200-second wait was cut off). The turn-end check would
see it only after the wait is over, so the call is refused before it runs.

- In `gate-any` mode, a tool call is refused when its input carries a wait of 60 seconds or more (the field
  `wait_for_output_ms`), or when its shell command is not sent to the background (the field
  `run_in_background`) and waits by sleeping — one sleep of 30 seconds or more, or a sleep inside an
  `until` / `while` loop of any length. A command sent to the background is never refused.
- The reason tells the model to run the work in the background and read the result when its notice comes.
  The decision and the text are pure functions: `lib/wait-gate.sh` (`scv_wait_kind`, `scv_wait_reason`).
- A wrapper whose host names the two fields differently sets `SCV_WAIT_FIELD` and `SCV_BACKGROUND_FIELD`.
  Core names no tool.
- Off: the project setting or the environment value `SCV_BACKGROUND_FIRST=off`.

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
