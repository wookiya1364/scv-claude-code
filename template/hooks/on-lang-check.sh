#!/usr/bin/env bash
# on-lang-check.sh — host hook template (SCV Core, 0.79.0+, 계획 lang-enforce-079).
#
# Purpose: 설정 언어(SCV_LANG)가 korean 인데 도구 사이 중간 보고가 다른 언어로 흐르면, 그 턴 안에서 바로 교정한다.
# 도구가 끝날 때마다 지난 검사 뒤에 새로 쓴 어시스턴트 글만 보고(lib/lang-enforce.sh scv_lang_new_text), 다른 언어 줄을
# 세어(lib/help-state.sh scv_lint_lang_turn) 있으면 교정 문구 한 줄을 모델에게 덧붙인다. 이미 화면에 나간 글은 되돌리지 못한다 —
# 다음 글부터 바로잡는다. 최종 답은 종료 훅(on-stop.sh)이 막는다.
#
# Contract (see docs/wrapper-integration.md §6 "Hook seam" in scv-core):
#   - Registration is WRAPPER-OWNED: register this template for the event that fires after every tool call
#     (for a host with hook events per tool, the post-tool event with no tool filter) and that accepts extra
#     context for the model in its output. A host without such an event registers nothing — the stop hook and
#     the per-turn rule line still apply.
#   - stdin carries ONE JSON object; `transcript_path`, `session_id` and `agent_id` (present only inside a
#     subagent — then nothing is done) are read. The output, when there is one, is one JSON object:
#     {"hookSpecificOutput":{"hookEventName":"PostToolUse","additionalContext":"<교정 문구>"}}.
#   - 지난 검사 위치는 이번 턴 폴더의 .help-lang-seen 한 줄(마지막으로 본 글 id)에 남긴다.
#
# 막지 않는다: 깨진 입력 · jq 없음 · 원본 없음 · 설정 없음 · scv/ 없음이면 아무것도 내지 않고 exit 0.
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
command -v jq >/dev/null 2>&1 || exit 0
for _scv_f in settings.sh help-state.sh lang-enforce.sh turn-stream.sh; do
  [[ -f "$_scv_core/scripts/lib/$_scv_f" ]] || exit 0
  # shellcheck disable=SC1090
  source "$_scv_core/scripts/lib/$_scv_f" 2>/dev/null || exit 0
done

_scv_lang="$(settings_get SCV_LANG 2>/dev/null | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]' || true)"
# 0.99.0+ — 글자로 가를 수 있는 설정 언어면 모두 본다(한국어 · 일본어 · 중국어, 계획 lang-follow-setting).
[[ -n "$(scv_lang_script "$_scv_lang")" ]] || exit 0
_scv_lint="$(settings_get SCV_ANSWER_LINT 2>/dev/null | tr -d '"[:space:]' | tr '[:upper:]' '[:lower:]' || true)"
[[ "$_scv_lint" == off ]] && exit 0

INPUT="$(head -c 1048576 2>/dev/null || true)"
[[ -n "$INPUT" ]] || exit 0
[[ -z "$(printf '%s' "$INPUT" | jq -r 'try (.agent_id // empty)' 2>/dev/null)" ]] || exit 0
TRANSCRIPT="$(printf '%s' "$INPUT" | jq -r 'try (.transcript_path // empty)' 2>/dev/null || true)"
[[ -n "$TRANSCRIPT" && -f "$TRANSCRIPT" ]] || exit 0
_scv_sess="$(printf '%s' "$INPUT" | jq -r 'try (.session_id // empty)' 2>/dev/null | head -c 256 | LC_ALL=C tr -d '\n\r\037' || true)"

# 이번 턴 폴더 — 종료 훅과 같은 자리(model-prompting.sh session). 못 구하면 저널 폴더.
_scv_tdir="${SCV_JOURNAL_DIR:-scv/journal}"
_scv_mp="$_scv_core/scripts/model-prompting.sh"
if [[ -f "$_scv_mp" ]]; then
  if [[ -n "$_scv_sess" ]]; then _scv_so="$(bash "$_scv_mp" session --session "$_scv_sess" 2>/dev/null || true)"
  else _scv_so="$(bash "$_scv_mp" session 2>/dev/null || true)"; fi
  [[ "$(printf '%s\n' "$_scv_so" | sed -n 's/^HUMAN: //p' | head -n 1)" == "0" ]] && exit 0
  _scv_d="$(printf '%s\n' "$_scv_so" | sed -n 's/^TURN_DIR: //p' | head -n 1)"; [[ -n "$_scv_d" ]] && _scv_tdir="$_scv_d"
fi
_scv_seen_file="$_scv_tdir/.help-lang-seen"
_scv_seen=""
[[ -f "$_scv_seen_file" && ! -L "$_scv_seen_file" ]] && _scv_seen="$(head -c 256 "$_scv_seen_file" 2>/dev/null | head -n 1)"

_scv_list="$(_scv_turn_texts 400 | tail -c 65536)"
# 0.99.0+ — 쓰기 전에 막기: 이번 턴에 아직 글이 없거나 마지막 글이 설정 언어로 판정되지 않으면 짧은 알림을 싣는다(교정할 새 글이 없을 때).
#   쓴 뒤에 고치는 교정만으로는 한 세션에서 약 99번 경고하고도 영어가 다시 나왔다(2026-11-22, 계획 lang-follow-setting).
_scv_remind() {
  [[ "$(scv_lang_user_other "$(_scv_turn_prompt_wide)")" == 1 ]] && return 0
  local _l="" _r _n
  [[ -n "$_scv_list" ]] && { _l="$(printf '%s\n' "$_scv_list" | tail -n 1)"; _l="${_l#*$'\x1f'}"; _l="${_l//$'\x1e'/$'\n'}"; }
  [[ "$(scv_lang_text_ok "$_l" "$_scv_lang")" == 1 ]] && return 0
  # 0.99.1+ — 마지막으로 쓴 묶음(글 · 생각 항목)에 설정 언어 항목이 하나라도 있으면 싣지 않는다: 이 환경은 도구 사이 중간 보고를 생각
  #   항목으로 남겨, 글 항목만 보면 한국어 중간 보고 뒤에도 알림이 붙었다(2026-11-22, 계획 lang-remind-progress-notes). 묶음만으로 판정하지
  #   않는 까닭: 묶음에는 사용자에게 안 보이는 영어 생각도 섞여, 그것만 보면 알림이 오히려 늘었다(재생 19% → 38%).
  while IFS= read -r _n; do
    [[ -n "$_n" && "$(scv_lang_text_ok "${_n//$'\x1e'/$'\n'}" "$_scv_lang")" == 1 ]] && return 0
  done <<<"$(scv_lang_last_notes "$(_scv_turn_events 400 | tail -c 65536)")"
  _r="$(scv_lang_remind_line "$_scv_lang")"; [[ -n "$_r" ]] || return 0
  jq -cn --arg c "$_r" '{hookSpecificOutput:{hookEventName:"PostToolUse",additionalContext:$c}}' 2>/dev/null || true
}
[[ -n "$_scv_list" ]] || { _scv_remind; exit 0; }
_scv_new="$(scv_lang_new_text "$_scv_list" "$_scv_seen")"
[[ -n "$_scv_new" ]] || { _scv_remind; exit 0; }
_scv_lastid="${_scv_new%%$'\x1f'*}"; _scv_text="${_scv_new#*$'\x1f'}"
if [[ "$_scv_lastid" != "$_scv_seen" && ! -L "$_scv_seen_file" ]] && mkdir -p "$_scv_tdir" 2>/dev/null; then
  printf '%s\n' "$_scv_lastid" > "$_scv_seen_file" 2>/dev/null || true
fi
[[ "$_scv_text" == *[![:space:]]* ]] || { _scv_remind; exit 0; }

_scv_n="$(scv_lint_lang_turn "" "$_scv_text" "$_scv_lang" | sed -n 's/^lang-mismatch-lines=//p')"
[[ "${_scv_n:-0}" =~ ^[1-9][0-9]*$ ]] || { _scv_remind; exit 0; }
# 사용자가 이 턴에 다른 언어를 요청했거나 다른 언어로 썼으면 교정하지 않는다(SCV.md Top-level rules 7조).
# 어긋난 줄이 있을 때만 찾는다 — 긴 턴에서 넓혀 찾는 비용은 이때만 든다(0.81.2+).
[[ "$(scv_lang_user_other "$(_scv_turn_prompt_wide)")" == 1 ]] && exit 0
# 걸린 줄 하나를 함께 싣는다(0.82.0+) — 줄 수만 말하면 모델이 헛경고로 여기고 넘긴다.
_scv_note="$(scv_lang_fix_note "$_scv_lang" "${_scv_n:-0}" mid "$(scv_lang_first_other "$_scv_text" "$_scv_lang")")"
[[ -n "$_scv_note" ]] || exit 0
jq -cn --arg c "$_scv_note" '{hookSpecificOutput:{hookEventName:"PostToolUse",additionalContext:$c}}' 2>/dev/null || true
exit 0
