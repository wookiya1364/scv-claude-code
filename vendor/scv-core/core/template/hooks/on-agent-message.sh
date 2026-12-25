#!/usr/bin/env bash
# on-agent-message.sh — host hook template (SCV Core, 0.130.0+).
#
# Purpose: the lead session just sent a message to an agent it had started. A message wakes an agent that had ended,
# so write a resume row into the lead ledger (scv/journal/.lead-ledger): the SCV pane and the per-turn text show that
# agent as running again, and the pane counts what was handed on (scripts/lead.sh auto-message).
#
# Contract: register for the event after the host's message tool returns (the wrapper names the event and matches the
# tool's name). stdin carries ONE JSON object; session_id, agent_id (inside a subagent — ignored), tool_input.to,
# tool_input.summary, tool_input.message and tool_response.success / resumedAgentId / revivedAgentId / pin.id are read.
# A message that was not delivered, or one to somebody the ledger does not name, writes nothing.
#
# The message itself is never held: whatever goes wrong here, this hook prints nothing and leaves with code 0.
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
_scv_core="${SCV_CORE_ROOT:-$SCRIPT_DIR/../..}"
[[ -f "$_scv_core/scripts/lead.sh" && -s "${SCV_JOURNAL_DIR:-scv/journal}/.lead-ledger" ]] || exit 0
command -v jq >/dev/null 2>&1 || exit 0

INPUT="$(head -c 1048576 2>/dev/null || true)"
[[ -n "$INPUT" ]] || exit 0
# One value per line, newlines inside a value turned to blanks: an empty middle value must stay an empty line.
_scv_vals="$(printf '%s' "$INPUT" | jq -r 'try (
    select((.agent_id // "") == "")
    | select((.tool_response | type) == "object" and (.tool_input | type) == "object")
    | [ (.session_id // ""), ((.tool_response.success // false) | tostring),
        (.tool_response.resumedAgentId // .tool_response.revivedAgentId // .tool_response.pin.id // ""),
        (.tool_input.to // ""),
        (if (.tool_response.resumedAgentId // .tool_response.revivedAgentId // "") == "" then "" else "yes" end),
        (.tool_input.summary // ""),
        (if (.tool_input.message | type) == "string" then .tool_input.message[0:2000] else "" end) ]
    | .[] | tostring | gsub("[\\n\\r\\t]"; " ")) catch empty' 2>/dev/null || true)"
[[ -n "$_scv_vals" ]] || exit 0
{ read -r _scv_sid; read -r _scv_ok; read -r _scv_aid; read -r _scv_to; read -r _scv_woke; read -r _scv_title; read -r _scv_text; } <<< "$_scv_vals"
[[ -n "$_scv_sid" ]] || exit 0
# shellcheck source=../../scripts/lib/lead.sh
SCV_LEAD_LIGHT=1 source "$_scv_core/scripts/lib/lead.sh" 2>/dev/null || exit 0
_scv_fact="$(scv_lead_message_fact "$_scv_ok" "$_scv_aid" "$_scv_to" "$_scv_woke" "$_scv_text" "$_scv_title" 2>/dev/null || true)"
[[ -n "$_scv_fact" ]] || exit 0
IFS=$'\t' read -r _scv_aid _scv_way _scv_note <<< "$_scv_fact"
bash "$_scv_core/scripts/lead.sh" auto-message --session "$_scv_sid" --agent "$_scv_aid" --kind "$_scv_way" --note "$_scv_note" >/dev/null 2>&1 || true
# Plan-record start (plan 20261222-wookiya1364-plan-code-match): more work begins — take the file picture its end is compared with
# and write the message into the plan as a receipt line. Quick, quiet, never blocks the lead session.
# The old picture stays when the agent was still running (--live) or its earlier edits have not passed the end check yet:
# a new picture would hide those edits.
if [[ "${SCV_RECORD_CHECK:-on}" != "off" && -f "$_scv_core/scripts/record.sh" ]]; then
  _scv_live=yes; [[ -z "$_scv_woke" ]] || _scv_live=""
  # the receipt first: it is quick, and the picture of a project with gigabytes of uncommitted files is not
  bash "$_scv_core/scripts/record.sh" receipt --session "$_scv_sid" --agent "$_scv_aid" --note "$_scv_text" >/dev/null 2>&1 || true
  bash "$_scv_core/scripts/record.sh" snap --session "$_scv_sid" --agent "$_scv_aid" --live "$_scv_live" >/dev/null 2>&1 || true
fi
exit 0
