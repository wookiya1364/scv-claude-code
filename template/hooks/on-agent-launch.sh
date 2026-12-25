#!/usr/bin/env bash
# on-agent-launch.sh — host hook template (SCV Core, 0.124.0+).
#
# Purpose: the lead session just started a background agent. Write its launch row into the lead ledger
# (scv/journal/.lead-ledger) so the SCV pane shows the agent even when the model forgot `lead.sh row launch`.
# The plan and the step bundle are read from the agent's prompt (scripts/lead.sh auto-launch).
#
# Contract: register for the event after the host's agent tool returns (the wrapper names the event and
# matches the agent tool's name). stdin carries ONE JSON object; session_id, agent_id (inside a subagent — ignored),
# tool_input.prompt, tool_input.description and tool_response.agentId with status async_launched are read.
#
# Silent by design: an unreadable input or a ledger that cannot be written ends this hook quietly, with success.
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
[[ -f "$_scv_lead" && -d scv/promote ]] || exit 0
command -v jq >/dev/null 2>&1 || exit 0

INPUT="$(head -c 1048576 2>/dev/null || true)"
[[ -n "$INPUT" ]] || exit 0
_scv_row="$(printf '%s' "$INPUT" | jq -r 'try (
    select((.agent_id // "") == "")
    | select((.tool_response | type) == "object" and (.tool_response.status // "") == "async_launched")
    | [(.session_id // ""), (.tool_response.agentId // ""), (.tool_input.description // "")] | @tsv) catch empty' 2>/dev/null || true)"
[[ -n "$_scv_row" ]] || exit 0
IFS=$'\t' read -r _scv_sid _scv_aid _scv_desc <<< "$_scv_row"
[[ -n "$_scv_sid" && -n "$_scv_aid" ]] || exit 0
printf '%s' "$INPUT" | jq -r 'try (.tool_input.prompt // "") catch ""' 2>/dev/null \
  | bash "$_scv_lead" auto-launch --session "$_scv_sid" --agent "$_scv_aid" --scope "$_scv_desc" >/dev/null 2>&1 || true
# Plan-record start (plan 20261222-wookiya1364-plan-code-match): the file picture the agent's end is compared with.
_scv_rec="$(dirname "$_scv_lead")/record.sh"
if [[ "${SCV_RECORD_CHECK:-on}" != "off" && -f "$_scv_rec" ]]; then
  # the receipt first: it is quick, and the picture of a project with gigabytes of uncommitted files is not
  bash "$_scv_rec" receipt --session "$_scv_sid" --agent "$_scv_aid" --note "$_scv_desc" >/dev/null 2>&1 || true
  bash "$_scv_rec" snap --session "$_scv_sid" --agent "$_scv_aid" >/dev/null 2>&1 || true
fi
exit 0
