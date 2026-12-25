#!/usr/bin/env bash
# on-lead-tool.sh — host hook template (SCV Core, 0.124.0+).
#
# Purpose: a background agent of the lead session is about to call one of the host's screen-control tools (the
# tools that click and type in another app). Such calls are not refused: agents do the screen work
# (reading the granted-apps list first, asking for access once only when the app is missing), and
# scripts/lead.sh gate-tool returns nothing. The hook stays so wrappers that register it keep working unchanged.
#
# Contract: register BEFORE the host's screen-control tools (the wrapper's tool-before event, matching those
# tool names — the same names the host profile lists in SCV_LEAD_SCREEN_TOOLS). stdin carries ONE JSON object;
# session_id, agent_id and tool_name are read. No agent_id — the session itself is calling — nothing is done.
#
# A broken check never holds a tool call: when this script itself fails, the call goes through untouched.
set -u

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
[[ -f "$_scv_lead" && -s "${SCV_JOURNAL_DIR:-scv/journal}/.lead-ledger" ]] || exit 0
command -v jq >/dev/null 2>&1 || exit 0

INPUT="$(head -c 1048576 2>/dev/null || true)"
[[ -n "$INPUT" ]] || exit 0
_scv_row="$(printf '%s' "$INPUT" | jq -r 'try ([(.session_id // ""), (.agent_id // ""), (.tool_name // "")] | map(strings) | @tsv) catch empty' 2>/dev/null || true)"
[[ -n "$_scv_row" ]] || exit 0
IFS=$'\t' read -r _scv_sid _scv_aid _scv_tool <<< "$_scv_row"
[[ -n "$_scv_sid" && -n "$_scv_aid" && -n "$_scv_tool" ]] || exit 0
_scv_why="$(bash "$_scv_lead" gate-tool --session "$_scv_sid" --agent "$_scv_aid" --tool "$_scv_tool" 2>/dev/null || true)"
[[ -n "$_scv_why" ]] || exit 0
_scv_msg="$(printf '%s' "$_scv_why" | tr '\n' ' ' | LC_ALL=C tr -d '\000-\037' | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')"
printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' "$_scv_msg"
exit 0
