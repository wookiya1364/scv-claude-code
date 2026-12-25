# choices — how SCV asks the user to choose

This file is the only place this rule is written (`scv/SCV.md` Top-level rules, clause 4). Protocols,
hooks and the rewrite principle point here instead of restating it.

## When the host names a choice tool

The wrapper's host profile may name the host's tool that shows the user selectable options
(`SCV_CHOICE_TOOL`, `contracts/host-profile.md`). When it does, every decision SCV puts to the
user goes through that tool — in any turn, inside or outside an action, automatic-notification
turns included:

1. One decision is one question. The recommended option comes first and is marked as recommended.
2. Each option's description says what choosing it does, including how it avoids the problems it
   would cause. Problems are not listed on their own — the options carry their fixes.
3. More questions than the tool takes in one call (four today): ask in consecutive calls, the most
   important first.
4. More options than one question takes (four today): ask in two steps — first a group, then a
   choice inside it — so that every option stays reachable.
5. A free answer, such as a name or a title: offer one or two recommended values as options; the user
   types anything else in the tool's own free-text choice.
6. Cancelled or unanswered: do not go ahead on the recommendation. Say so in one line and stop,
   without ending on a question.
7. Never end a turn by asking in text. An offer of more detail is a decision too — ask it with the
   tool, or state it without a question; a remaining open point is stated, not asked. The stop hook
   blocks a final message that asks the user something or asks for an answer by number — once per
   turn for this rule, even when another stop check (registration, principle) blocked earlier in the
   turn: each stop check gets its own one block per turn, and checks that fire at the same stop share
   one block with their reasons together (v0.64.2+). Once this rule's reason has gone out in the turn,
   a later violation leaves a warning for the next turn instead — and so does a continuing stop for
   which the hook holds no record of this turn's checks (another hook made the turn continue first, a
   host that passes no session id, no turn token, or a record it cannot read back as this session's).
   Rare limit: when the turn's first stop can neither clear nor write that record, the rule may block
   once more in the turn — never more than twice. A project can turn the rule off with the setting
   `SCV_CHOICE_GATE=off`.
8. What to do next is not, by itself, a decision. While the work the user asked for has a clear next
   step and nothing blocks it, take that step without asking — after a step finishes, after a
   background job reports back, in automatic-notification turns alike. When the asked work is done,
   state the recommended next step in one line, without a question, and end the turn. Ask only a real
   decision: a step that is hard to reverse or reaches outside (deleting, pushing, publishing,
   sending), a choice of taste or scope that only the user can make, a point where the work cannot
   go on without the user's input, or the one first-run check of `contracts/show-real.md` (shown
   once, at the first runnable result; after it, the work runs on). (2026-10-21: in real use, one week-long session raised 225
   windows, 115 of them right after a background job reported back, mostly "what next?".)

9. The question stands on its own. Text written before the tool call in the same message may not reach
   the user (a remote or phone client shows the window, not that text — 2026-11-02, the user saw an
   empty window and answered "안보여"). Put what the decision rests on — the result, in a line or two —
   into the question or the options' descriptions.
10. A host that also offers an end-of-turn summary box (a desktop app's next-step box) gets the
    summary there, never the question: the decision still goes through the choice tool — also when the
    host's own box offers a question and buttons (2026-11-08: the rule review found this pair the one
    place two instruction sources disagree; this rule wins). A question written into the box or the
    final text is a text ask (7) — also when the host itself says to ask in
    text (a remote client; 2026-11-03, the model followed that host note and the stop hook blocked it).
    Since 0.102.0 the guard refuses a call to that summary tool while its question field is filled
    (`contracts/guard.md` Rule S, where the wrapper names the tool): the model asks through the choice
    tool first and calls the summary tool again with the recap alone. That refusal comes before the
    closing text, so the choice is never shown late. In one real session 33 of 134 turns had put a
    decision into the box.
11. Say which plan each question is about, in the tool's own field for the source of a question that
    the user does not see (`metadata.source`): one entry per question, in order, separated by commas;
    two plans joined with `+`; `-` for a question that belongs to no plan —
    `login-fix+new-menu,login-fix,-`. The date and author in front of a plan folder's name may be left
    off; one single entry stands for every question of the call. The answers then go into exactly those
    plans' histories (`-`: the turn log only), whatever other plan was written last. Leave the field out
    while the plan is not made yet. Without it — or when none of its names is an open plan, or the
    entries do not match the questions — an answer goes to the plan this turn worked on, as before.
    (2026-12-25: three questions sent in one call belonged to two plans, one plan and none, and a
    background agent's record landed just before another question — the answers went to whichever plan
    was written last.)

Information is not a decision. Tables that report — the solution table of the rewrite principle, result
tables, the help item table — stay as text.

## Ask only at the ends (the default since 0.107.0; `SCV_ASK_MODE=ends`, 0.97.0+)

A person does two things in a piece of work: says what is wanted at the start, and checks the result at
the end. Everything between is the agent's. This is the default — a settings file with no value, or with
`ends`, or with the `all` that 0.97–0.106 wrote there as their default, asks this way. `SCV_ASK_MODE=every`
(settings file or environment) asks every decision where it comes up, as before 0.107.0.

| Place | Asked? | How |
|---|---|---|
| Start — requirements, the plan outline, an input the work cannot go on without | yes | **one call**, before the first edit, carrying every open question (up to four per call). Ask only what changes the result; what the conversation or the repository answers is not asked |
| End — the result to verify, and every act that reaches outside or cannot be undone (PR, push, release, deploy, deleting the person's data, sending something out) | yes | **one call**, when the work is ready to be checked. The archive follows the person's "it is right" |
| Anything else — mid-work choices, the first-run check, each `Question:` block of a protocol that is not one of the two above, the questions a hook suggests (keeping a correction as a check, making a gear) | no | take the recommended option, go on, list it in the end report under the decisions made on the person's behalf |

- **The plan is shown before it is built.** A confirmed requirement is not a confirmed plan. The outline — the goal,
  what is left out, the steps, how the result will be checked — goes to the person before the plan's first file is
  written, also when the requirements were confirmed earlier: with the open requirement questions when both are ready,
  alone otherwise. After that yes the work runs to the end question.
- **A mid-work question is refused once.** A choice-tool call made after the request has changed a file is
  refused by the guard with this rule; the same question sent again passes, so the end question and an
  irreversible act are never blocked (`contracts/guard.md`, Rule Q).
- **A question from the person gets an answer, not a question.** "What is this value?" · "what are you
  doing now?" is answered in text and the turn ends — never with the choice tool.
- **The smallest way is always among the options, and it is the recommendation** unless it fails the
  request: the way that meets what was asked with the least change. One real session offered three ways to
  "make these numbers easier to read" and none of them was "divide them on the screen only".
- **Nothing is added to the request.** Work the person did not ask for — a wider measurement, a neighbouring
  fix, a refactor — is not done; it is named in the end report as not done, for the person to decide.

The per-turn line says so in this mode.

## When the host names none

Nothing changes: a decision is asked as before — a numbered table with a recommendation on every row,
answered by number. A run in which the host offers no choice tool counts as naming none — the host profile
says how to recognize it (`SCV_CHOICE_OFF_WHEN`, e.g. a headless run where no person can answer): the
per-turn hook adds no line and the stop hook does not block.

## What this rule replaces

The answer shape states this rule in its Decisions slot (`contracts/writing.md` 11, slot 6 — the
section's lock was renewed with that wording on 2026-10-01, when it still lived in the help protocol). Where the host names a choice
tool, this rule also replaces the numbered Decisions table and the one dependent question of that
part, the one
decisions table of regression triage (`protocols/regression.md`, Step 2), the gap question of
`help/prompt-refine.md` step 3, the push ask of `protocols/handoff.md`, and the text rendering of every `Question: … options:` block in
the protocols. It is the narrower rule — it applies only when the host has the tool, and only to
decisions — and it declares here that it supersedes those texts (Top-level rules, resolution order 2
and 4).
