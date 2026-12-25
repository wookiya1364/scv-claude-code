#!/usr/bin/env bash
# on-choice-answer.sh — host hook template (SCV Core, v0.65.0+).
#
# Purpose: the user just answered the host's choice tool (contracts/choices.md) in
# the middle of a turn. An answer can change what the turn is about, so the
# rewritten request registered before it may be stale. Record that the answer came
# after the turn's last registration; the write gate (guard Rule P) then asks for a
# fresh registration — or a one-line `register --keep` when the scope is unchanged —
# before the next editor write.
#
# Contract (see docs/wrapper-integration.md §6 "Hook seam" in scv-core):
#   - Registration is WRAPPER-OWNED: register this template for the event that
#     fires after the host's choice tool returns the user's answer (for a host
#     with hook events per tool, the post-tool event matched to that tool). A host
#     without a choice tool registers nothing — the gate then never asks for this.
#   - stdin carries ONE JSON object; `session_id` (whose turn), `agent_id`
#     (present only inside a subagent — ignored), the questions and the answers are
#     read, and the plan names the asker wrote for them (contracts/choices.md 11:
#     `tool_input.metadata.source`, or the same call in the transcript, found by
#     `transcript_path` and `tool_use_id`, when the host dropped that field).
#   - The wrapper should export SCV_CORE_ROOT; without it, the template falls back
#     to its in-payload location.
#
# NON-BLOCKING GUARANTEE: this hook never fails or blocks the session — invalid
# JSON, missing jq, no turn, switch off, or an un-hydrated project → exit 0 with
# nothing written and nothing printed.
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
_scv_mp="${SCV_CORE_ROOT:-$SCRIPT_DIR/../..}/scripts/model-prompting.sh"
[[ -f "$_scv_mp" ]] || exit 0
command -v jq >/dev/null 2>&1 || exit 0

INPUT="$(head -c 1048576 2>/dev/null || true)"
[[ -n "$INPUT" ]] || exit 0
# 뒤의 셋은 묻는 쪽이 적어 둔 계획 이름과 그것을 찾을 자리다(아래 '적을 계획') — 답한 사람이 기다리는 때라 jq 를 한 번만 띄운다.
{ IFS= read -r _scv_sid; IFS= read -r _scv_agent; IFS= read -r _scv_src; IFS= read -r _scv_call; IFS= read -r _scv_tp; } <<< "$(printf '%s' "$INPUT" | jq -r '
    .session_id, .agent_id, (try .tool_input.metadata.source catch null), .tool_use_id, .transcript_path
    | if type == "string" then (split("\n") | join(" ")) else "" end' 2>/dev/null || true)"
[[ -z "$_scv_agent" ]] || exit 0

if [[ -n "$_scv_sid" ]]; then
  bash "$_scv_mp" answered --session "$_scv_sid" >/dev/null 2>&1 || true
else
  bash "$_scv_mp" answered >/dev/null 2>&1 || true
fi

# ---------- turn plan check (0.87.0+) ----------------------------------------
# 선택 답을 계획의 `## 변경 이력` 에 적는다(질문 · 답) — 폰에서도 계획 파일과 대시보드로 결정이 보이게.
# 적을 계획은 묻는 쪽이 질문 차례대로 적어 둔 이름이고(contracts/choices.md 11), 적지 않았으면 이번 턴이 다룬 계획이다.
# 다룬 계획이 아직 없으면 턴 검사가 들고 있다가 턴 끝에 적거나 턴 기록에 남긴다(계획 20261124-wookiya1364-choice-record-right-plan) — 그래서 세션을 넘긴다.
# 답은 tool_response.answers({질문: 답}) 에서, 없으면 글 모양 '"질문"="답"' 에서 꺼낸다. SCV_TURN_PLAN_CHECK=off 면 적지 않는다.
# 답의 차례는 고른 차례라 질문의 차례와 다를 수 있다 — 질문 글로 몇째 질문인지 찾아 함께 넘긴다(모르면 0).
# 같은 호출이 그 질문 · 답을 이 턴의 턴 폴더에도 남긴다 — 턴 끝 훅이 대화 기록의 턴 블록에 싣는다(검사를 꺼 두어도 남긴다).
_scv_tc_sh="${SCV_CORE_ROOT:-$SCRIPT_DIR/../..}/scripts/turn-check.sh"
if [[ -f "$_scv_tc_sh" ]]; then
  _scv_qa="$(printf '%s' "$INPUT" | jq -r '
      (try [.tool_input.questions[].question] catch []) as $qs |
      try (
        (.tool_response | if type == "object" then (.answers // {}) else {} end | to_entries[]
          | .key as $q | ["\((($qs | index([$q])) // -1) + 1)/\($qs | length)", $q, (.value | tostring)])
      ) catch empty | @tsv' 2>/dev/null || true)"
  if [[ -z "$_scv_qa" ]]; then
    _scv_qa="$(printf '%s' "$INPUT" | jq -r 'try (.tool_response | if type == "string" then . elif type == "array" then (map(.text? // "") | join("")) else "" end) catch ""' 2>/dev/null \
      | sed -n 's/.*"\(.*\)"="\([^"]*\)".*/0\/0	\1	\2/p' | head -n 4 || true)"
  fi
  # 적을 계획 — 이름은 도구 입력의 사용자에게 보이지 않는 칸에 있다. 답만 돌려주는 화면(데스크톱 앱)은 그 칸을 빼고 보내므로, 없으면 대화 기록의
  # 끝 1 ~ 2MB 에서 같은 부름을 찾아 읽는다 — 부름은 답 바로 앞에 적힌다(2026-12-25 실제 세션의 186번 모두 22KB 안, 874MB 기록에서 약 40ms).
  if [[ -n "$_scv_qa" && -z "$_scv_src" && -n "$_scv_call" && -f "$_scv_tp" && -r "$_scv_tp" ]]; then
    _scv_mb="$(wc -c < "$_scv_tp" 2>/dev/null | tr -d '[:space:]')"; [[ "$_scv_mb" =~ ^[0-9]+$ ]] || _scv_mb=0
    _scv_mb=$(( _scv_mb / 1048576 - 1 )); (( _scv_mb > 0 )) || _scv_mb=0
    _scv_src="$(dd if="$_scv_tp" bs=1048576 skip="$_scv_mb" 2>/dev/null \
      | LC_ALL=C grep -F -- "$_scv_call" | LC_ALL=C grep -F -- '"tool_use"' | head -n 1 \
      | jq -r --arg id "$_scv_call" 'try (.message.content[] | select(.id == $id) | .input.metadata.source | strings) catch empty' 2>/dev/null | head -n 1 || true)"
  fi
  while IFS=$'\t' read -r _scv_n _scv_q _scv_a; do
    [[ -n "$_scv_q$_scv_a" ]] || continue
    if [[ -n "$_scv_sid" ]]; then
      bash "$_scv_tc_sh" choice --session "$_scv_sid" --question "$_scv_q" --answer "$_scv_a" --plans "$_scv_src" --nth "$_scv_n" >/dev/null 2>&1 || true
    else
      bash "$_scv_tc_sh" choice --question "$_scv_q" --answer "$_scv_a" --plans "$_scv_src" --nth "$_scv_n" >/dev/null 2>&1 || true
    fi
  done <<< "$_scv_qa"
fi

# ---------- recommended effort (0.89.2+) --------------------------------------
# 이번 턴에 effort 요청 줄이 실렸고 그 질문을 선택 창으로 물었으면 '물었다'로 적는다 — 질문 글만 넘기고 판단은 코어가 한다.
# 실린 줄이 없으면(대부분의 턴) 아무 일도 없다.
_scv_eq="$(printf '%s' "$INPUT" | jq -r 'try ([.tool_input.questions[]?.question // empty] | join("\n")) catch ""' 2>/dev/null || true)"
[[ -n "$_scv_eq" ]] || _scv_eq="$(printf '%s' "${_scv_qa:-}" | cut -f2)"
if [[ -n "$_scv_eq" ]]; then
  if [[ -n "$_scv_sid" ]]; then printf '%s' "$_scv_eq" | bash "$_scv_mp" effort-seen --session "$_scv_sid" >/dev/null 2>&1 || true
  else printf '%s' "$_scv_eq" | bash "$_scv_mp" effort-seen >/dev/null 2>&1 || true; fi
fi
exit 0
