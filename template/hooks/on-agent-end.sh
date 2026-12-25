#!/usr/bin/env bash
# on-agent-end.sh — host hook template (SCV Core, 0.124.0+).
#
# Purpose: a background agent of the lead session just ended — with an end report, or cut off. Write its end row
# into the lead ledger (scv/journal/.lead-ledger) so the SCV pane and the per-turn text stop showing it as running
# (scripts/lead.sh auto-end). Any agent the ledger holds a launch row for gets one row per end (0.130.0+): an agent
# that was sent another message, or woken by its own background work, ends again. The same end heard twice is one row.
#
# Contract: register for the event the host sends when a subagent stops (the wrapper names the event). stdin carries
# ONE JSON object; session_id, agent_id and last_assistant_message are read.
#
# The agent's stop is never held: whatever goes wrong here, this hook prints nothing and leaves with code 0.
#
# The end row comes after the plan-record check: an agent the check turns back has not ended. The host cuts this hook
# off at its own limit (10 s in the wrapper), and then no end row is written — so the check's own 7 s are counted from
# the start of this hook. An end that is cut off all the same is written later (lead.sh fill-ends, behind the turn hooks).
set -u
SECONDS=0

# >>> scv-project-root — keep these lines the same in every hook (tests/test-hooks-subfolder.sh checks it)
# The session's working directory may sit in a subfolder of the project (a `cd` that stayed there). Testing
# `-d scv` against it alone silently switched this hook off: no turn record, no per-turn rules. Walk up to the
# nearest folder that holds scv/ and run from it; stop at a repository's top (.git) or at /. None → exit 0.
_scv_root="$PWD"
while [[ ! -d "$_scv_root/scv" ]]; do
  [[ -n "$_scv_root" && "$_scv_root" != "/" && ! -e "$_scv_root/.git" ]] || exit 0
  _scv_root="${_scv_root%/*}"
done
cd "${_scv_root:-/}" 2>/dev/null || exit 0
# <<< scv-project-root
# >>> scv-power — keep these lines the same in every hook (tests/test-power.sh checks it; only the last word of the call differs)
# A person can switch SCV off for this one project (scripts/power.sh). The switch is read once per message and kept for that turn:
# quiet → this hook does nothing; loose (switched off in the middle of the turn) → it works as before but never holds the turn.
SCV_POWER=run
# shellcheck disable=SC1090
source "${SCV_CORE_ROOT:-${BASH_SOURCE[0]%/*}/../..}/scripts/lib/power.sh" 2>/dev/null && scv_power_gate turn
[[ "$SCV_POWER" != quiet ]] || exit 0
# <<< scv-power
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" 2>/dev/null && pwd )" || exit 0
_scv_lead="${SCV_CORE_ROOT:-$SCRIPT_DIR/../..}/scripts/lead.sh"
# An agent that works in another git worktree of this project may end there: that checkout has no lead ledger, so this
# hook used to leave without a word. The ledger and the plans live in the main checkout — run from there.
if [[ ! -e "${SCV_JOURNAL_DIR:-scv/journal}/.lead-ledger" ]] && _scv_git="$(git rev-parse --git-common-dir --show-prefix 2>/dev/null)"; then
  _scv_main="${_scv_git%%$'\n'*}"; _scv_pre=""; [[ "$_scv_git" != *$'\n'* ]] || _scv_pre="${_scv_git#*$'\n'}"
  if [[ "$_scv_main" == /*/.git && -d "${_scv_main%/.git}/${_scv_pre}scv" ]]; then cd "${_scv_main%/.git}/$_scv_pre" 2>/dev/null || exit 0; fi
fi
[[ -f "$_scv_lead" && -s "${SCV_JOURNAL_DIR:-scv/journal}/.lead-ledger" ]] || exit 0
command -v jq >/dev/null 2>&1 || exit 0

INPUT="$(head -c 1048576 2>/dev/null || true)"
[[ -n "$INPUT" ]] || exit 0
_scv_row="$(printf '%s' "$INPUT" | jq -r 'try ([(.session_id // ""), (.agent_id // "")] | @tsv) catch empty' 2>/dev/null || true)"
[[ -n "$_scv_row" ]] || exit 0
IFS=$'\t' read -r _scv_sid _scv_aid <<< "$_scv_row"
[[ -n "$_scv_sid" && -n "$_scv_aid" ]] || exit 0
# The agent's last words (their first line) go into the end row as the reason it ended — the pane shows it at the
# foot of that agent's box. Of a long message the head and the tail are passed on: what it still waits for or asks is
# often said last, and an agent that asks has not finished. None → the row says "auto" as before.
_scv_last="$(printf '%s' "$INPUT" | jq -r 'try ((.last_assistant_message // "") | strings | if length > 2000 then .[0:1000] + "\n" + .[-1000:] else . end) catch empty' 2>/dev/null || true)"
# Plan-record check (plan 20261222-wookiya1364-plan-code-match): an agent that changed files must have a plan record naming them and
# another agent's check before it may end. scripts/record.sh prints the reason to turn the agent back (empty = may end). Any failure
# there lets the agent end (never trap it). A turned-back agent has not ended, so no end row is written.
_scv_rec="$(dirname "$_scv_lead")/record.sh"
if [[ "${SCV_RECORD_CHECK:-on}" != "off" && "$SCV_POWER" != loose && -f "$_scv_rec" ]]; then
  _scv_tp="$(printf '%s' "$INPUT" | jq -r 'try (.agent_transcript_path // "" | strings) catch empty' 2>/dev/null || true)"
  _scv_why="$(SCV_RECORD_SPENT="$SECONDS" bash "$_scv_rec" stop-check --session "$_scv_sid" --agent "$_scv_aid" --last "$_scv_last" --transcript "$_scv_tp" 2>/dev/null | head -c 6000 || true)"
  if [[ -n "${_scv_why//[[:space:]]/}" ]]; then
    jq -cn --arg r "$_scv_why" '{decision:"block",reason:$r}' 2>/dev/null || true
    exit 0
  fi
fi
bash "$_scv_lead" auto-end --session "$_scv_sid" --agent "$_scv_aid" --note "$_scv_last" >/dev/null 2>&1 || true
exit 0
