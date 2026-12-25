#!/usr/bin/env bash
# on-stop.sh — host hook template (SCV Core, v0.22.0+).
#
# Purpose: when the host agent finishes responding (the stop / session-end hook
# event, e.g. the event named `Stop`), summarize the assistant's response into
# the committed team journal, and append this turn to the session's
# conversation record under scv/conversations/ (the model writes no record).
#
# Contract (see docs/wrapper-integration.md §6 "Hook seam" in scv-core):
#   - stdin carries ONE JSON object containing a `transcript_path` field — a
#     JSONL transcript file whose exact schema is host-version dependent.
#   - This template defensively extracts the latest assistant text blocks and
#     appends a bounded tail via journal-append.sh (redaction runs before any
#     write). Transcript formats it cannot parse are quietly skipped.
#   - The turn record (scripts/turn-record.sh) takes the answer from the
#     `last_assistant_message` field, the user's text and the rewritten request
#     from the turn folder, and writes one Turn block through the same
#     redaction filter. A stop that blocks only holds the answer; the block is
#     written when the turn ends. A turn it could not write leaves one note the
#     next prompt hook prints once.
#   - Registration/installation is WRAPPER-OWNED — Core ships only this
#     template and the contract. The wrapper should export SCV_CORE_ROOT.
#
# NON-BLOCKING GUARANTEE: recording failure must never block a session — ANY
# failure (bad JSON, unreadable/unknown transcript, missing jq) → exit 0, no
# write. Wrappers copying this template must preserve that guarantee.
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
JOURNAL_APPEND="${SCV_CORE_ROOT:-$SCRIPT_DIR/../..}/scripts/journal-append.sh"
[[ -f "$JOURNAL_APPEND" ]] || exit 0

INPUT="$(cat 2>/dev/null || true)"
[[ -n "$INPUT" ]] || exit 0

TRANSCRIPT=""
if command -v jq >/dev/null 2>&1; then
  TRANSCRIPT="$(printf '%s' "$INPUT" | jq -r 'try (.transcript_path // empty)' 2>/dev/null || true)"
elif command -v python3 >/dev/null 2>&1; then
  TRANSCRIPT="$(printf '%s' "$INPUT" | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
    p = d.get("transcript_path", "")
    sys.stdout.write(p if isinstance(p, str) else "")
except Exception:
    pass' 2>/dev/null || true)"
fi
[[ -n "$TRANSCRIPT" && -f "$TRANSCRIPT" ]] || exit 0

# Transcript scan needs jq's tolerant per-line parse (fromjson?). Without jq,
# skip quietly — journaling is best-effort by contract.
command -v jq >/dev/null 2>&1 || exit 0

SUMMARY="$(tail -n 200 "$TRANSCRIPT" 2>/dev/null \
  | jq -Rr 'fromjson? | select(.type? == "assistant")
            | (.message.content[]? | select(.type? == "text") | .text) // empty' 2>/dev/null \
  | tail -n 40 | tail -c 4000 || true)"
# The byte cap above can land inside a multibyte character (Korean, Japanese,
# emoji are 3–4 bytes each), leaving the tail of one character — up to three
# continuation bytes (0x80–0xBF) — at the head of the entry; one such byte is
# enough to make an editor misread the whole journal file. Strip them with
# POSIX tools only (head/tail/od), so every host behaves the same; iconv -c is
# a second, optional pass where it exists (GNU iconv exits 1 when it drops
# bytes and BSD iconv may emit nothing on invalid input — so judge by output).
for _ in 1 2 3; do
  _scv_b="$(printf '%s' "$SUMMARY" | head -c1 | od -An -tu1 2>/dev/null | tr -d ' \n')"
  [[ -n "$_scv_b" && "$_scv_b" -ge 128 && "$_scv_b" -le 191 ]] || break
  SUMMARY="$(printf '%s' "$SUMMARY" | tail -c +2)"
done
if command -v iconv >/dev/null 2>&1; then
  _scv_clean="$(printf '%s' "$SUMMARY" | iconv -c -f UTF-8 -t UTF-8 2>/dev/null || true)"
  [[ "$_scv_clean" == *[![:space:]]* ]] && SUMMARY="$_scv_clean"
fi
if command -v python3 >/dev/null 2>&1; then
  _scv_clean="$(printf '%s' "$SUMMARY" | python3 -c 'import sys; sys.stdout.buffer.write(sys.stdin.buffer.read().decode("utf-8","ignore").encode("utf-8"))' 2>/dev/null || true)"
  [[ "$_scv_clean" == *[![:space:]]* ]] && SUMMARY="$_scv_clean"
fi
# ---------- drift check (v0.50.0+, 본문 출처 v0.51.0+) -----------------------
# 답 모양 린트. 직전 답의 골격이 답 모양 계약 안인지를 표식 스크립트가 판정한다 — 흐려졌으면 표식을
# protocol=0 으로 되돌리고 다음 턴 훅이 실을 경고 한 줄을 예약한다. 답을 막거나 고치지 않는다. 어떤 실패도 exit 0.
# (0.109.0 까지는 이번 턴 대화 기록의 규약 지문 줄도 견줬다 — 대화 기록을 이 훅이 쓰게 되어 그 검사는 없다.)
# 린트가 볼 본문의 출처(v0.51.0+): (1) 호스트가 stdin 에 넘긴 `last_assistant_message` — 공식 문서가
# "원본은 비동기로 적혀 늦을 수 있으니 이 값을 쓰라" 고 명시한다. (2) 그 값이 없는 호스트에서는 원본에서
# 마지막 사람 프롬프트 이후의 어시스턴트 텍스트만 보고, 아직 안 적혔으면 짧게(4회 × 250ms) 다시 읽는다.
# (3) 그래도 없으면 이번 턴 린트를 생략한다 — 낡은 답(한 턴 전)을 보느니 안 본다.
# 원본 → 턴 스트림 함수(_scv_turn_stream · _scv_turn_stream_wide)는 lib/turn-stream.sh 에 있다(0.79.0+ — 도구 뒤 언어 검사 훅과 함께 쓴다).
# shellcheck disable=SC1090
source "${SCV_CORE_ROOT:-$SCRIPT_DIR/../..}/scripts/lib/turn-stream.sh" 2>/dev/null || true
_scv_core="${SCV_CORE_ROOT:-$SCRIPT_DIR/../..}"
# ---------- session (v0.65.0+) -----------------------------------------------
# 이번 턴 상태는 세션마다 따로 있다(model-prompting.sh 머리말). 자리와 "이 세션이 사람 메시지를 받았나" 는 그 명령이 정한다.
# 사람 메시지를 받지 않은 세션(팀원 · 하위 에이전트 — 리드가 일을 맡긴 세션)은 등록 · 원칙 · 선택지 검사와 답 모양 검사를 하지
# 않는다: 그 세션의 답은 사람이 아니라 리드가 읽고, 리드의 등록 · 막기 기록 · 경고를 건드리면 안 된다(2026-10-03 실측: 분석
# 에이전트 6개 중 5개가 리드의 등록 때문에 막혔다). 세션 id 가 없으면 이 기능 전과 같다(가장 최근 사람 턴의 자리, 검사 모두).
_scv_sess="$(printf '%s' "$INPUT" | jq -r 'try (.session_id // empty)' 2>/dev/null | head -c 256 | LC_ALL=C tr -d '\n\r\037' 2>/dev/null || true)"
_scv_jdir="${SCV_JOURNAL_DIR:-scv/journal}"
_scv_tdir="$_scv_jdir"; _scv_human=1
_scv_mp="$_scv_core/scripts/model-prompting.sh"
if [[ -f "$_scv_mp" ]]; then
  if [[ -n "$_scv_sess" ]]; then _scv_so="$(bash "$_scv_mp" session --session "$_scv_sess" 2>/dev/null || true)"
  else _scv_so="$(bash "$_scv_mp" session 2>/dev/null || true)"; fi
  _scv_d="$(printf '%s\n' "$_scv_so" | sed -n 's/^TURN_DIR: //p' | head -n 1)"; [[ -n "$_scv_d" ]] && _scv_tdir="$_scv_d"
  [[ "$(printf '%s\n' "$_scv_so" | sed -n 's/^HUMAN: //p' | head -n 1)" == "0" ]] && _scv_human=0
fi
# 하위 에이전트 안의 멈춤(훅 입력의 에이전트 id)도 하위 세션이다 — 지금 래퍼는 그 사건을 걸지 않지만, 걸려도 리드의 검사를 하지 않게.
[[ -n "$(printf '%s' "$INPUT" | jq -r 'try (.agent_id // empty)' 2>/dev/null)" ]] && _scv_human=0
# 0.103.0+ — 기어 턴(계획 gear-direct-light-turn): 매 턴 훅이 이 턴을 기어 턴으로 표시했으면(.gear-turn — 기어 이름 한 줄) 가벼운 길이다.
# 답 모양 · 그림 알림 · 등록과 인용 · 끝 보고 검사를 하지 않고, 계획 기록 검사는 막지 않는다.
# 선택지 · 원칙 · 언어 검사와 저널 · 대화 기록은 그대로 돈다. 표시는 사람 턴에서만 본다.
_scv_gt=""
if [[ "$_scv_human" == 1 && -f "$_scv_tdir/.gear-turn" && ! -L "$_scv_tdir/.gear-turn" ]]; then
  _scv_gt="$(head -c 128 "$_scv_tdir/.gear-turn" 2>/dev/null | head -n 1 | LC_ALL=C tr -cd 'a-z0-9-')"
fi
# 0.107.0+ — 가벼운 턴(계획 20261129-wookiya1364-one-shot-loop): 매 턴 훅이 질문 · 진행 확인으로 표시한 턴(.light-turn)은 등록과 인용
# 검사를 받지 않는다. 계획 기록 검사 · 끝 보고 · 선택지 · 언어 검사는 그대로 돈다 — 파일을 바꿨으면 그대로 잡힌다.
_scv_lt=""
[[ "$_scv_human" == 1 && -f "$_scv_tdir/.light-turn" && ! -L "$_scv_tdir/.light-turn" ]] && _scv_lt=1
# 맡긴 턴(계획 20261217-wookiya1364-host-hands-over-at-once): 이 턴에 본 세션이 에이전트에게 맡겼고 스스로 바꾼 파일이 없으면 등록 · 인용 ·
# 끝 보고를 요구하지 않는다 — 그 일은 맡은 에이전트가 한다. 도구 앞 훅이 남긴 표시(.lead-marks)로 본다. 본 세션이 파일을 썼으면 맡긴 턴이
# 아니다. 명령을 돌린 턴은 아래 계획 기록 검사가 바뀐 파일을 센 뒤에 다시 본다. 표시가 없으면 아무것도 띄우지 않는다.
_scv_ht=""; _scv_hm="$_scv_tdir/.lead-marks"; _scv_lead_sh="$_scv_core/scripts/lead.sh"
if [[ "$_scv_human" == 1 && -f "$_scv_hm" && ! -L "$_scv_hm" && -f "$_scv_lead_sh" ]] && grep -qx handed "$_scv_hm" 2>/dev/null; then
  [[ "$(bash "$_scv_lead_sh" handed --session "$_scv_sess" --changed 1 2>/dev/null)" == 1 ]] && _scv_ht=1
else _scv_hm=""; fi
# 끝 훅이 끊겨 끝 줄이 빠진 에이전트를 뒤에서 채운다 — 이 훅은 기다리지 않는다. 에이전트가 끝나 저절로 열린 턴도 여기서 끝난다.
[[ -n "$_scv_sess" && -s "$_scv_jdir/.lead-ledger" && -f "$_scv_lead_sh" ]] \
  && { bash "$_scv_lead_sh" fill-ends --session "$_scv_sess" --transcript "$TRANSCRIPT" </dev/null >/dev/null 2>&1 & }
# ---------- turn record (계획 20261130-wookiya1364-help-rewrite-only) -----------
# 대화 기록(scv/conversations/ 의 Turn 블록)은 이 훅이 쓴다 — 모델은 쓰지 않는다. 재료는 이미 있다: 턴 시작 때 저장된 사용자 글,
# 등록이 저장한 다시 쓴 요청, 선택 답, 호스트가 넘긴 마지막 답. 판단은 순수 함수(lib/turn-record.sh), 읽기 · 가리기 · 쓰기는
# scripts/turn-record.sh. 막는 멈춤은 답만 맡겨 두고(stash — 턴이 이어진다), 턴이 끝나는 멈춤에서 블록 하나를 쓴다(write).
# 사람 메시지를 받지 않은 세션(하위 세션)은 기록하지 않는다. 어떤 실패도 막지 않는다 — 못 쓴 턴은 다음 턴에 한 줄로 알린다.
_scv_rec_sh="$_scv_core/scripts/turn-record.sh"
_scv_rec_mode="write"
# @effect _scv_rec
# 이유: 이번 멈춤의 마지막 답을 대화 기록 스크립트에 넘긴다 — 그 스크립트가 턴 폴더를 읽고 기록 파일에 쓴다
_scv_rec() {  # <stash|write>
  [[ "$_scv_human" == 1 && -f "$_scv_rec_sh" ]] || return 0
  local _a _auto=0 _t
  _a="$(printf '%s' "$INPUT" | jq -r 'try (.last_assistant_message // empty)' 2>/dev/null || true)"
  # 호스트가 마지막 답을 넘기지 않으면 이 훅이 대화 기록에서 읽은 이번 턴의 글을 쓴다(답 모양 검사가 고른 본문, 없으면 지금 읽는다).
  [[ "$_a" == *[![:space:]]* ]] || _a="${_scv_last:-}"
  if [[ "$_a" != *[![:space:]]* ]] && declare -F scv_turn_slice >/dev/null 2>&1 && declare -F _scv_turn_stream_wide >/dev/null 2>&1; then
    _a="$(scv_turn_slice "$(_scv_turn_stream_wide)" | head -c 262144)"
  fi
  # 자동 알림 턴(매 턴 훅이 남긴 표시 = 지금 턴 표) · 다른 세션의 메시지로 열린 턴은 사람의 글이 없는 턴이다.
  _t="$(head -c 4096 "$_scv_tdir/.help-turn" 2>/dev/null | head -n 1)"
  [[ -n "$_t" && "$(head -c 4096 "$_scv_tdir/.help-turn-auto" 2>/dev/null | head -n 1)" == "$_t" ]] && _auto=1
  [[ "${_scv_open:-0}" == 1 ]] && _auto=1
  printf '%s' "$_a" | bash "$_scv_rec_sh" "$1" --dir "$_scv_tdir" --session "$_scv_sess" --transcript "$TRANSCRIPT" --auto "$_auto" >/dev/null 2>&1 || true
  return 0
}
# ---------- /turn record ------------------------------------------------------
# @effect _scv_journal
# 이유: 이번 답의 끝 글을 저널 스크립트에 넘겨 오늘 저널에 한 칸을 쓴다 — 대화 기록에서 답한 모델을 읽는다
# v0.59.0+ — 답한 모델을 화자 이름에 붙인다 (계기판의 모델별 답 수). 대화 기록의 마지막 답 메시지에
# 모델 id 가 있을 때만: "assistant · <id>". 없으면 이전과 같은 "assistant". 이름을 만드는 판단은 순수부.
_scv_journal() {
  local _scv_speaker="assistant" _scv_mplib="$_scv_core/scripts/lib/model-prompting.sh" _scv_model
  # shellcheck disable=SC1090
  if [[ -f "$_scv_mplib" ]] && source "$_scv_mplib" 2>/dev/null; then
    _scv_model="$(tail -n 200 "$TRANSCRIPT" 2>/dev/null \
      | jq -Rr 'fromjson? | select(.type? == "assistant") | (.message.model // empty) | strings' 2>/dev/null \
      | tail -n 1 || true)"
    _scv_speaker="$(scv_mp_speaker_label "$_scv_model")"
  fi
  printf '%s\n' "$SUMMARY" | bash "$JOURNAL_APPEND" --speaker "$_scv_speaker" >/dev/null 2>&1 || true
}
# ---------- handed-over turn (계획 20261217-wookiya1364-host-hands-over-at-once) ------------------------------
# 본 세션이 명령도 쓰기도 없이 맡기기만 한 턴이면 여기서 끝낸다. 이 훅이 도는 동안 사람은 다음 말을 하지 못한다 — 커밋하지 않은 파일을
# 모두 훑는 계획 기록 검사와 답 검사는 바꾼 것도 보고도 없는 턴에 볼 것이 없다. 턴의 끝 표시 · 대화 기록 · 저널은 그대로 남긴다.
# 이 턴의 도중에 SCV 를 껐을 때(loose)도 여기서 끝낸다 — 켜진 채 시작한 턴이라 기록은 남기되, 껐는데도 붙잡지는 않는다.
if [[ "$SCV_POWER" == loose && "$_scv_human" != 1 ]]; then exit 0; fi
if [[ "$SCV_POWER" == loose || ( "$_scv_ht" == 1 && -z "$_scv_gt" ) ]]; then
  [[ -f "$_scv_core/scripts/turn-check.sh" ]] && { bash "$_scv_core/scripts/turn-check.sh" handed --dir "$_scv_tdir" >/dev/null 2>&1 || true; }
  _scv_rec write
  [[ "$SUMMARY" == *[![:space:]]* ]] && _scv_journal
  exit 0
fi
# ---------- /handed-over turn -------------------------------------------------
# ---------- turn plan check (0.87.0+) ---------------------------------------
# 이번 턴에 파일을 바꿨는데 계획 기록(plan-link progress · append · pause · exempt)이 없으면 막는다 — SCV_STOP_MODE 와 따로,
# SCV_TURN_PLAN_CHECK=on(기본)이면 늘 막는다(사용자 결정 2026-11-09). 2번 막히면 turn-check.sh 가 통과시키고 '기록 없음'을 남긴다.
# 사람 턴만 본다. 판단할 수 없으면(스크립트 · jq 없음) 막지 않는다.
_scv_tc_sh="$_scv_core/scripts/turn-check.sh"
if [[ "$_scv_human" == 1 && -f "$_scv_tc_sh" ]]; then
  # '멈춤 시작' 표시를 판정보다 먼저 남긴다 — 이 훅이 한도 시간에 끊겨도 다음 말이 새 턴으로 열린다(계획 turn-check-fast-end).
  bash "$_scv_tc_sh" stop-begin --dir "$_scv_tdir" >/dev/null 2>&1 || true
  # 대화 기록 자리도 넘긴다(0.93.2) — 단계 보고 도구에 도구 앞 훅이 닿지 않는 호스트에서, 막을 참일 때만 그 호출을 대화 기록에서 센다.
  _scv_tco="$(SCV_TC_GEAR_TURN="${_scv_gt:-${_scv_ht:+lead}}" bash "$_scv_tc_sh" end --dir "$_scv_tdir" ${TRANSCRIPT:+--transcript "$TRANSCRIPT"} 2>/dev/null || true)"
  if grep -qx 'TURN_PLAN: block' <<<"$_scv_tco"; then
    _scv_tcr="$(sed -n 's/^TURN_PLAN_REASON: //p' <<<"$_scv_tco" | head -n 1)"
    _scv_tcf="$(sed -n 's/^TURN_PLAN_FILES: //p' <<<"$_scv_tco" | head -n 1)"
    _scv_rec stash   # 막힌 턴은 이어진다 — 지금 답은 맡겨 두고, 턴이 끝날 때 대화 기록에 함께 적는다
    jq -cn --arg r "$_scv_tcr"$'\n'"바뀐 파일: $_scv_tcf"$'\n'"[SCV] 앞 답은 이미 사용자 화면에 있다 — 기록 명령만 실행하고 한 줄로 끝내라." '{decision:"block",reason:$r}' 2>/dev/null || true
    exit 0
  fi
fi
if [[ -n "$_scv_hm" && -z "$_scv_ht" ]]; then   # 명령을 돌리고 맡긴 턴 — 방금 센 바뀐 파일이 0개면 맡긴 턴이다
  [[ "$(bash "$_scv_lead_sh" handed --session "$_scv_sess" --changed "$(grep -c . "$_scv_tdir/.turn-plan/changed" 2>/dev/null || true)" 2>/dev/null)" == 1 ]] && _scv_ht=1
fi
# ---------- /turn plan check -------------------------------------------------
# ---------- pure bench gate (0.91.0+) ---------------------------------------
# 이번 턴에 순수함수(사전에 오른 함수)를 고쳤으면, 고치기 전보다 한도를 넘어 느려졌는지 빠르게 본다 — 시간 1.2배 ·
# 다른 프로그램을 부른 횟수 · 메모리(사용자 결정 2026-11-11). 사전 함수를 고치지 않은 턴은 아무것도 재지 않는다.
# 넘으면 막고, 모델이 선택 창으로 실제 값을 넣어 묻는다. 끄기: SCV_PURE_BENCH=off.
_scv_pb_sh="$_scv_core/scripts/pure-bench.sh"
_scv_pb_cat="scv/core/catalog/pure"
# 값싼 앞 검사(과정 둘): 고친 파일 가운데 사전 함수가 사는 파일이 있을 때만 재는 명령을 띄운다.
if [[ "$_scv_human" == 1 && -f "$_scv_pb_sh" && -d "$_scv_pb_cat" && -s "$_scv_tdir/.turn-plan/changed" ]] \
   && grep -q -F -f <(awk '{ print "- 위치: " $0 " · "; if (sub(/^core\//, "")) print "- 위치: " $0 " · " }' "$_scv_tdir/.turn-plan/changed" 2>/dev/null) \
        "$_scv_pb_cat"/*.md 2>/dev/null; then
  _scv_pbo="$(bash "$_scv_pb_sh" turn-end --dir "$_scv_tdir" 2>/dev/null || true)"
  if grep -qx 'PURE_BENCH: block' <<<"$_scv_pbo"; then
    _scv_pbr="$(sed -n 's/^PURE_BENCH_REASON: //p' <<<"$_scv_pbo" | head -n 1)"
    _scv_rec stash
    jq -cn --arg r "$_scv_pbr" '{decision:"block",reason:$r}' 2>/dev/null || true
    exit 0
  fi
fi
# ---------- /pure bench gate -------------------------------------------------
_scv_sarg=(); [[ -n "$_scv_sess" ]] && _scv_sarg=(--session "$_scv_sess")
# ---------- /session ---------------------------------------------------------
_scv_hs="$_scv_core/scripts/help-state.sh"
_scv_hslib="$_scv_core/scripts/lib/help-state.sh"
if [[ "$_scv_human" == 1 && -f "$_scv_hs" && -f "$_scv_hslib" ]]; then
  _scv_settings_lib="$_scv_core/scripts/lib/settings.sh"
  # shellcheck disable=SC1090
  [[ -f "$_scv_settings_lib" ]] && source "$_scv_settings_lib" 2>/dev/null || true
  # shellcheck disable=SC1090
  source "$_scv_hslib" 2>/dev/null || true
  _scv_get() { declare -F settings_get >/dev/null 2>&1 || return 0; settings_get "$1" 2>/dev/null || true; }
  _scv_sw() { local v; v="$(printf '%s' "${1:-}" | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]')"; [[ "$v" == "off" ]] && printf 'off' || printf 'on'; }
  _scv_lint="$(_scv_sw "$(_scv_get SCV_ANSWER_LINT)")"
  # 0.101.0+ 글 대신 그림 알림(끄기: 설정 SCV_PICTURE_NOTICE=off). 기본 켜짐 — 실제 세션 기록 808턴에서 11번 떴고 그중 3번이
  # 틀린 알림이었다(2026-11-24 잼, 사용자 결정). 틀려도 다음 턴의 한 줄이고 규칙 전문은 다시 싣지 않는다.
  # 답 모양 검사를 끈 프로젝트(SCV_ANSWER_LINT=off)에서는 그림 알림도 끈다 — 그 스위치의 약속은 "답 글을 읽지 않는다"이다.
  _scv_pic="$(_scv_sw "$(_scv_get SCV_PICTURE_NOTICE)")"; [[ "$_scv_lint" == "on" ]] || _scv_pic="off"
  if [[ -z "$_scv_gt" ]] && [[ "$_scv_lint" == "on" || "$_scv_pic" == "on" ]]; then   # 둘 다 off 면 읽지도 쓰지도 않는다 (0.49 와 같음)
    _scv_cap=0   # 0.96.0+ — 문장 수 상한 없음(숫자로 박은 길이 규칙은 글을 뚝뚝 끊는다 — 계획 rules-once-no-caps)
    _scv_last=""; _scv_src="none"
    if [[ "$_scv_lint" == "on" || "$_scv_pic" == "on" ]] && declare -F scv_turn_slice >/dev/null 2>&1 && declare -F scv_stop_pick_source >/dev/null 2>&1; then
      _scv_host="$(printf '%s' "$INPUT" | jq -r 'try (.last_assistant_message // empty)' 2>/dev/null | head -c 65536 || true)"
      _scv_turn=""
      if [[ "$_scv_host" != *[![:space:]]* ]]; then
        for _scv_try in 1 2 3 4; do
          _scv_stream="$(_scv_turn_stream_wide)"
          _scv_turn="$(scv_turn_slice "$_scv_stream" | head -c 65536)"
          [[ "$_scv_turn" == *[![:space:]]* ]] && break
          [[ "$_scv_stream" == "N" ]] && break   # 이 형식이 아닌 원본 — 다시 읽어도 같다
          [[ "$_scv_try" -lt 4 ]] && sleep 0.25
        done
      fi
      _scv_pick="$(scv_stop_pick_source "$_scv_host" "$_scv_turn")"
      _scv_src="${_scv_pick%%$'\x1f'*}"; _scv_last="${_scv_pick#*$'\x1f'}"
    fi
    _scv_lang="$(printf '%s' "$(_scv_get SCV_LANG)" | tr -d '"[:space:]')"
    # 0.79.0+ — 사용자가 이 턴에 다른 언어를 요청했거나 다른 언어로 썼으면 언어 검사를 하지 않는다(SCV.md Top-level rules 7조).
    _scv_ll="${SCV_CORE_ROOT:-$SCRIPT_DIR/../..}/scripts/lib/lang-enforce.sh"
    # shellcheck disable=SC1090
    if [[ -n "$_scv_lang" && -f "$_scv_ll" ]] && source "$_scv_ll" 2>/dev/null && declare -F _scv_turn_prompt_wide >/dev/null 2>&1; then
      [[ "$(scv_lang_user_other "$(_scv_turn_prompt_wide)")" == 1 ]] && _scv_lang=""
    fi
    # 0.78.0+ — 언어 검사는 중간 보고까지 본다: 이번 턴 글 전체를 파일로 넘긴다(한국어 설정일 때만 원본을 더 읽는다).
    _scv_ltf=""
    if [[ "$_scv_lint" == "on" && ( "$_scv_lang" == korean || "$_scv_lang" == ko ) ]] && declare -F scv_turn_slice >/dev/null 2>&1; then
      [[ "${_scv_turn:-}" == *[![:space:]]* ]] || _scv_turn="$(scv_turn_slice "$(_scv_turn_stream_wide)" | head -c 65536)"
      if [[ "$_scv_turn" == *[![:space:]]* ]]; then
        _scv_ltf="$(mktemp "${TMPDIR:-/tmp}/scv-turn.XXXXXX" 2>/dev/null)" && printf '%s' "$_scv_turn" > "$_scv_ltf" 2>/dev/null || _scv_ltf=""
      fi
    fi
    # 그림 도구(호스트 프로필 SCV_DRAW_TOOL)가 있으면 이번 턴에 부른 횟수를 대화 기록에서 세고(못 세면 빈 값 — 잡지 않는다), 없으면 0.
    _scv_dc=""
    if [[ "$_scv_pic" == "on" ]]; then
      _scv_dt="$( source "$_scv_core/scripts/lib/host-profile.sh" 2>/dev/null; printf '%s' "${SCV_DRAW_TOOL:-}" )"
      if [[ -z "$_scv_dt" ]]; then _scv_dc=0
      elif declare -F _scv_turn_tool_count >/dev/null 2>&1; then _scv_dc="$(_scv_turn_tool_count "$_scv_dt")"; fi
    fi
    # 0.103.0+ — 이 세션이 그림 도구를 쓴 적이 있는가(그 도구가 있다는 증거). 이번 턴에 썼으면 표시를 남기고, 아니면 답에 화살표가
    # 둘 이상 있을 때만 표시나 대화 기록에서 찾는다(첫 줄에서 멈추는 글자 찾기 — 찾으면 표시를 남겨 다음부터 기록을 열지 않는다).
    _scv_dk=""
    if [[ "$_scv_pic" == "on" && -n "${_scv_dt:-}" && ! -L "$_scv_tdir" && ! -L "$_scv_tdir/.draw-known" ]]; then
      if [[ "${_scv_dc:-}" =~ ^[1-9] ]]; then mkdir -p "$_scv_tdir" 2>/dev/null && : > "$_scv_tdir/.draw-known" 2>/dev/null || true
      elif [[ "${_scv_dc:-}" == 0 ]] && { [[ "$_scv_last" == *→*→* ]] || [[ "$_scv_last" == *'->'*'->'* ]]; }; then
        if [[ -f "$_scv_tdir/.draw-known" ]]; then _scv_dk=yes
        elif LC_ALL=C grep -m 1 -qF "\"name\":\"$_scv_dt\"" "$TRANSCRIPT" 2>/dev/null; then
          _scv_dk=yes; mkdir -p "$_scv_tdir" 2>/dev/null && : > "$_scv_tdir/.draw-known" 2>/dev/null || true
        fi
      fi
    fi
    printf '%s' "$_scv_last" | bash "$_scv_hs" stop --lint "$_scv_lint" --cap "$_scv_cap" --lang "$_scv_lang" ${_scv_ltf:+--lang-text "$_scv_ltf"} --src "$_scv_src" --turn-dir "$_scv_tdir" --picture "$_scv_pic" --draw-calls "$_scv_dc" --draw-known "$_scv_dk" >/dev/null 2>&1 || true
    [[ -n "$_scv_ltf" ]] && rm -f "$_scv_ltf" 2>/dev/null
  fi
fi
# ---------- /drift check -----------------------------------------------------

# v0.60.0+ — 모델별 가이드를 결과로 판정한다. 도움말 스크립트가 이번 턴에 가이드를 냈을 때만(.help-guide-turn) 읽음 표시와
# 답의 인용을 보고, 어긋나면 다음 턴 경고를 덧붙인다. 답 본문은 위 드리프트 검사가 고른 것을 그대로 쓴다(없으면 빈 값 —
# 그러면 "보였나" 는 판정하지 않는다). 어떤 실패도 막지 않는다.
# v0.62.0+ — 매 턴 등록 판정도 같은 호출이 한다: 이번 턴 요청을 등록하지 않았거나 다시 쓴 요청을 답에 보이지 않았으면
# 끝내기를 막고 계속하게 한다. 막는 출력은 저널 기록을 마친 뒤, 훅이 끝날 때 한 번 낸다.
# v0.64.2+ — 검사마다 한 턴에 한 번(계획 stop-gates-each-once). 규칙은 contracts/choices.md 7항 한 곳, '이미 전달' 판단은
# lib/stop-gates.sh(순수 — 그 머리말이 경우를 모두 적는다). 여기는 효과만: 훅 입력 · 턴 표 · 이번 턴 전달 기록(.help-turn-gates)을
# 읽고, 막을 때만 기록을 쓰고, 첫 멈춤에서 같은 세션의 지난 기록을 지우고, 계속 중인 멈춤은 쓴 기록을 다시 읽어 확인했을 때만
# 막는다(못 남겼으면 다음 턴 경고). 0.64.1 까지는 막을 기회가 턴 전체에 하나뿐이라, 등록 판정이 먼저 막은 턴에는 선택지 · 원칙
# 판정이 차례를 받지 못했다(2026-10-02 설치본 대화형 재현).
_scv_sgl="${SCV_CORE_ROOT:-$SCRIPT_DIR/../..}/scripts/lib/stop-gates.sh"
_scv_active=0
[[ "$(printf '%s' "$INPUT" | jq -r 'try (.stop_hook_active // false)' 2>/dev/null)" == "true" ]] && _scv_active=1
_scv_line1() { [[ -f "$1" && ! -L "$1" ]] && head -c 4096 "$1" 2>/dev/null | head -1 || printf ''; }
_scv_tok="$(_scv_line1 "$_scv_tdir/.help-turn")"; _scv_grec="$(_scv_line1 "$_scv_tdir/.help-turn-gates")"
_scv_d_prompt="$_scv_active"; _scv_d_principle="$_scv_active"; _scv_d_choice="$_scv_active"   # 순수부가 없으면 이 기능 전과 같다
# shellcheck disable=SC1090
if [[ -f "$_scv_sgl" ]] && source "$_scv_sgl" 2>/dev/null; then
  _scv_d_prompt="$(scv_gates_delivered prompt "$_scv_active" "$_scv_sess" "$_scv_tok" "$_scv_grec")"
  _scv_d_principle="$(scv_gates_delivered principle "$_scv_active" "$_scv_sess" "$_scv_tok" "$_scv_grec")"
  _scv_d_choice="$(scv_gates_delivered choice "$_scv_active" "$_scv_sess" "$_scv_tok" "$_scv_grec")"
fi
_scv_r_prompt=""; _scv_r_principle=""; _scv_r_choice=""
_scv_block_reason=""
if [[ "$_scv_human" == 1 && -z "$_scv_gt$_scv_lt$_scv_ht" && -f "$_scv_mp" ]]; then
  _scv_ans="${_scv_last:-}"   # 린트가 꺼져 본문을 안 골랐으면 호스트가 준 답만 본다
  [[ "$_scv_ans" == *[![:space:]]* ]] || _scv_ans="$(printf '%s' "$INPUT" | jq -r 'try (.last_assistant_message // empty)' 2>/dev/null | head -c 65536 || true)"
  # 호스트가 준 답은 마지막 메시지뿐이다 — 도구를 부르기 전 첫 메시지에 인용을 보였을 수 있으니, 원본에서 이번 턴의
  # 답 텍스트 전부도 덧붙여 본다(이미 적힌 앞 메시지만 필요하므로 다시 읽기는 하지 않는다).
  _scv_tstream=""
  if declare -F scv_turn_slice >/dev/null 2>&1; then
    _scv_tstream="$(_scv_turn_stream_wide)"
    if [[ -z "$_scv_tstream" ]]; then   # v0.64.0+ — 40000 줄 안에 사람 프롬프트가 없다: 판정 기록에 한 번 남긴다
      _scv_jd="${SCV_JOURNAL_DIR:-scv/journal}"
      mkdir -p "$_scv_jd" 2>/dev/null && [[ ! -L "$_scv_jd/.help-drift" ]] \
        && printf '%s turn-boundary=not-found lines=%s\n' "$(date -Iseconds 2>/dev/null || date +%Y-%m-%dT%H:%M:%S)" \
             "$(wc -l < "$TRANSCRIPT" 2>/dev/null | tr -d ' ')" >> "$_scv_jd/.help-drift" 2>/dev/null
    fi
    _scv_all="$(scv_turn_slice "$_scv_tstream" | head -c 65536)"
    # 0.76.0+ — 둘 사이에 구분 줄(\x1d 한 글자)을 둔다: '다시 쓴 요청이 맨 위' 판정이 마지막 메시지의 맨 위와 이번 턴 첫 메시지의
    # 맨 위를 따로 본다. 다른 판정은 글 전체를 훑어 이 줄의 영향이 없다.
    [[ "$_scv_all" == *[![:space:]]* ]] && _scv_ans="$(printf '%s\n\035\n%s' "$_scv_ans" "$_scv_all")"
  fi
  # v0.64.2+ — 이번 턴의 앞선 글을 못 보는 원본(코덱스 모양 "N" · 경계를 못 찾음 · 자르기 함수 없음)에서는 앞에서 보인 인용을
  # 확인할 수 없다 — 계속 중일 때 등록 검사는 '이미 전달'로 본다(이 기능 전과 같음). 끝 메시지에 인용을 다시 쓰지 않은 답을 막지
  # 않는다(독립 검토 2026-10-02: 원칙에 막힌 뒤 표만 고친 코덱스 답이 "인용을 보이지 않았다"로 새로 막혔다).
  if [[ "$_scv_active" == 1 && ( -z "$_scv_tstream" || "$_scv_tstream" == "N" ) ]]; then _scv_d_prompt=1; fi
  # v0.65.0+ — 이 턴을 연 입력: 매 턴 훅을 거치지 않는 자동 입력(다른 세션이 보낸 메시지)은 원본에서만 보인다. 마지막 사람 모양 입력이
  # 자동 입력으로 판별되면(호스트 프로필의 태그 · 머리 · 끝 안내문) 판정 명령이 그 턴을 자동 턴으로 본다(지난 사람 턴이 끝났을 때만).
  _scv_open=0
  _scv_opener="$(tail -n 400 "$TRANSCRIPT" 2>/dev/null | jq -Rr 'fromjson? | select(.type? == "user") | select((.isMeta? != true) and (.sourceToolUseID? == null))
      | (.message.content) as $c
      | if ($c|type) == "string" then $c elif ($c|type) == "array" then ([$c[]? | select(.type? == "text") | .text] | join("\n")) else empty end
      | select(length > 0) | @json' 2>/dev/null | tail -n 1 | jq -r '. // empty' 2>/dev/null | head -c 65536 || true)"
  if [[ -n "$_scv_opener" ]] && [[ "$(printf '%s' "$_scv_opener" | bash "$_scv_mp" kind 2>/dev/null)" == auto ]]; then _scv_open=1; fi
  _scv_gate="$(printf '%s' "$_scv_ans" | bash "$_scv_mp" stop --active "$_scv_d_prompt" --opened-auto "$_scv_open" ${_scv_sarg[@]+"${_scv_sarg[@]}"} 2>/dev/null || true)"
  if grep -qx 'STOP_GATE: block' <<<"$_scv_gate"; then
    _scv_r_prompt="$(grep -m1 '^STOP_REASON: ' <<<"$_scv_gate" | sed 's/^STOP_REASON: //')"
    [[ -n "$_scv_r_prompt" ]] || _scv_r_prompt="[SCV 프롬프트] 이번 턴 요청을 비교 · 등록하고 다시 쓴 요청을 보여라."
  fi
fi
# v0.64.0+ — 답의 끝 메시지 판정 둘: (1) SCV 원칙 — 문제 표 · '생길 수 있는 문제' 칸(model-prompting.sh principle-gate,
# 원칙이 실리는 곳에서만), (2) 고르게 할 때 규칙(contracts/choices.md) — 호스트 설정에 선택지 도구가 있을 때, 글로 묻거나 번호로
# 고르게 하면서 끝남(choice-gate.sh). 자동 알림 턴에도 적용된다. 마지막 메시지만 본다 — 앞에서 선택지로 물었어도 끝을 글
# 질문으로 맺으면 막는다. 판정할 것이 없으면(원칙이 안 실림 · 도구 없음 · 끝 메시지를 못 받음) 이 기능 전과 같다.
# v0.64.2+ — 등록 판정이 막았어도 끝 메시지를 읽고 둘 다 판정한다(검사마다 한 턴에 한 번 — 위 설명).
_scv_cg="${SCV_CORE_ROOT:-$SCRIPT_DIR/../..}/scripts/choice-gate.sh"
# 끝 메시지는 호스트가 준 것만 본다 — 원본에서 고르면 아직 안 적힌 끝 메시지 대신 도구 호출 전의 글을 볼 수 있다(그때는 판정하지
# 않는다 — 막지 않는 쪽).
# v0.65.0+ — 검사마다 필요한 쪽을 본다(64KB 를 넘는 답도 판정한다): 선택지 검사는 답의 끝(뒤 64KB — 질문은 끝에 있다),
# 원칙 검사는 답 전체(문제 표는 어디에나 있을 수 있다 — 그 명령이 표 줄만 골라 본다). 0.64 까지는 둘 다 앞 64KB 였다.
_scv_lastmsg=""; _scv_win_end=""
if [[ "$_scv_human" == 1 ]] && [[ -f "$_scv_mp" || -f "$_scv_cg" ]]; then
  _scv_lastmsg="$(printf '%s' "$INPUT" | jq -r 'try (.last_assistant_message // empty)' 2>/dev/null || true)"
fi
[[ "$_scv_lastmsg" == *[![:space:]]* ]] || _scv_lastmsg=""
if [[ -n "$_scv_lastmsg" ]]; then
  _scv_lmb="$(printf '%s' "$_scv_lastmsg" | wc -c | tr -d '[:space:]')"; [[ "$_scv_lmb" =~ ^[0-9]+$ ]] || _scv_lmb=0
  if (( _scv_lmb <= 65536 )); then _scv_win_end="$_scv_lastmsg"
  else
    _scv_win_end="$(printf '%s' "$_scv_lastmsg" | tail -c 65536)"
    # 창이 코드 블록 안에서 시작하면 블록 경계가 뒤집힌다 — 잘라 낸 앞부분의 경계 줄 수가 홀수면 창 맨 앞에 경계 한 줄을 더한다(독립 검토).
    _scv_fc="$(printf '%s' "$_scv_lastmsg" | head -c "$(( _scv_lmb - 65536 ))" | LC_ALL=C grep -c '^[[:space:]]*```' 2>/dev/null || true)"
    [[ "$_scv_fc" =~ ^[0-9]+$ ]] && (( _scv_fc % 2 == 1 )) && _scv_win_end='```'$'\n'"$_scv_win_end"
  fi
fi
if [[ -n "$_scv_lastmsg" && -f "$_scv_mp" ]]; then
  _scv_pgo="$(printf '%s' "$_scv_lastmsg" | bash "$_scv_mp" principle-gate --active "$_scv_d_principle" ${_scv_sarg[@]+"${_scv_sarg[@]}"} 2>/dev/null || true)"
  if grep -qx 'PRINCIPLE_GATE: block' <<<"$_scv_pgo"; then
    _scv_r_principle="$(grep -m1 '^PRINCIPLE_REASON: ' <<<"$_scv_pgo" | sed 's/^PRINCIPLE_REASON: //')"
    [[ -n "$_scv_r_principle" ]] || _scv_r_principle="[SCV 원칙] 문제 표 · 문제 칸 없이, 해결책 안에서 막아 다시 써라."
  fi
fi
if [[ -n "$_scv_lastmsg" && -f "$_scv_cg" ]]; then
  _scv_cgo="$(printf '%s' "$_scv_win_end" | bash "$_scv_cg" stop --active "$_scv_d_choice" --turn-dir "$_scv_tdir" 2>/dev/null || true)"
  if grep -qx 'CHOICE_GATE: block' <<<"$_scv_cgo"; then
    _scv_r_choice="$(grep -m1 '^CHOICE_REASON: ' <<<"$_scv_cgo" | sed 's/^CHOICE_REASON: //')"
    [[ -n "$_scv_r_choice" ]] || _scv_r_choice="[SCV 선택지] 고를 것은 선택지 도구로 다시 물어라(contracts/choices.md)."
  fi
fi
# 0.79.0+ — 설정 언어 검사(계획 lang-enforce-079): 끝 메시지(최종 답)에 설정 언어가 아닌 줄이 있으면 한 턴에 한 번 막고 그 줄만
# 고쳐 쓰게 한다. 중간 보고만 어긋났으면 막지 않는다 — 도구 뒤 훅이 그 자리에서 교정했고, 위 드리프트 검사가 다음 턴 경고를 남긴다.
_scv_r_lang=""
_scv_langlib="${SCV_CORE_ROOT:-$SCRIPT_DIR/../..}/scripts/lib/lang-enforce.sh"
if [[ -n "$_scv_lastmsg" && "${_scv_lint:-on}" == on && -f "$_scv_langlib" ]] && declare -F scv_lint_lang_turn >/dev/null 2>&1 \
   && declare -F settings_get >/dev/null 2>&1; then
  # shellcheck disable=SC1090
  if source "$_scv_langlib" 2>/dev/null; then
    _scv_lg="$(settings_get SCV_LANG 2>/dev/null | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]' || true)"
    _scv_ln="$(scv_lint_lang_turn "$_scv_win_end" "" "$_scv_lg" | sed -n 's/^lang-mismatch-lines=//p')"
    # 사용자가 이 턴에 다른 언어를 요청했거나 다른 언어로 썼으면 막지 않는다(SCV.md Top-level rules 7조 — 사용자에게 양보).
    [[ "$(scv_lang_user_other "${_scv_opener:-$(_scv_turn_prompt_wide)}")" == 1 ]] && _scv_ln=0
    _scv_d_lang="$_scv_active"
    declare -F scv_gates_delivered >/dev/null 2>&1 && _scv_d_lang="$(scv_gates_delivered lang "$_scv_active" "$_scv_sess" "$_scv_tok" "$_scv_grec")"
    [[ "$(scv_lang_stop_decide "${_scv_ln:-0}" "$_scv_d_lang")" == block ]] \
      && _scv_r_lang="$(scv_lang_fix_note "$_scv_lg" "$_scv_ln" final "$(scv_lang_first_other "$_scv_win_end" "$_scv_lg")")"
  fi
fi
# 0.82.0+ — 끝 보고 확인 범위(계획 finish-report-evidence, 본문 contracts/finish-report.md): 이번 턴 도구 기록으로 근거 목록을 만들고,
# 끝 답에 확인한 것 · 확인 못 한 것 · 제가 대신 정한 것(SCV 기록 · 질문만 쓴 턴은 '확인 범위' 한 줄)이 없거나, '없음'에 이유가 없거나,
# '확인한 것'이 근거 목록에 없는 실행을 말하거나, 바꾼 시험의 실패를 못 봤는데 밝히지 않으면 한 턴에 한 번 막는다(다른 검사와 묶어서).
# 근거 목록은 첫 멈춤에서 가림 필터를 거쳐 이 세션의 기록 자리(evidence.md)에 남긴다. 다른 세션이 보낸 메시지로 열린 턴 · 원본에서
# 도구 호출을 못 찾는 원본(다른 호스트 모양)은 보지 않는다. 끄기: 설정 SCV_FINISH_REPORT=off — 이 구간 전과 같다.
_scv_r_finish=""
_scv_frlib="$_scv_core/scripts/lib/finish-report.sh"
if [[ "$_scv_human" == 1 && -z "$_scv_gt$_scv_ht" && "${_scv_open:-0}" != 1 && -n "$_scv_lastmsg" && -f "$_scv_frlib" && -f "${TRANSCRIPT:-}" ]] \
   && declare -F settings_get >/dev/null 2>&1; then
  _scv_fon="$(settings_get SCV_FINISH_REPORT 2>/dev/null | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]' || true)"
  # shellcheck disable=SC1090
  if [[ "${_scv_fon:-on}" != off ]] && source "$_scv_frlib" 2>/dev/null; then
    _scv_fsz="$(wc -c < "$TRANSCRIPT" 2>/dev/null | tr -d '[:space:]')"; [[ "$_scv_fsz" =~ ^[0-9]+$ ]] || _scv_fsz=0
    if (( _scv_fsz > 4194304 )); then _scv_fwin="$(tail -c 4194304 "$TRANSCRIPT" 2>/dev/null | sed 1d)"
    else _scv_fwin="$(cat "$TRANSCRIPT" 2>/dev/null)"; fi
    _scv_fled="$(scv_evidence_build "$(scv_turn_group "$_scv_fwin")")"
    _scv_fneed="$(scv_finish_needed "$_scv_fled")"
    if [[ "$_scv_fneed" != none ]]; then
      _scv_flg="$(settings_get SCV_LANG 2>/dev/null | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]' || true)"
      _scv_fchk="$(scv_finish_check "$(scv_finish_scan "$_scv_win_end" "$_scv_flg")" "$_scv_fled" "$(scv_evidence_test_first "$_scv_fled")" "$_scv_fneed")"
      _scv_d_finish="$_scv_active"
      declare -F scv_gates_delivered >/dev/null 2>&1 && _scv_d_finish="$(scv_gates_delivered finish "$_scv_active" "$_scv_sess" "$_scv_tok" "$_scv_grec")"
      [[ -n "$_scv_fchk" && "$_scv_d_finish" != 1 ]] && _scv_r_finish="$(scv_finish_note "$_scv_fchk" "$_scv_flg")"
      # 근거 목록 기록: 첫 멈춤에서만(막혀 이어진 멈춤은 같은 턴), 가림 필터를 거쳐, 링크가 아닌 자리에만.
      _scv_fev="$_scv_tdir/evidence.md"; _scv_fred="$_scv_core/scripts/journal-append.sh"
      if [[ "$_scv_active" != 1 && -f "$_scv_fred" && ! -L "$_scv_fev" ]] && [[ "$_scv_tdir" == "$_scv_jdir" || ( ! -L "$_scv_jdir/.help-turns" && ! -L "$_scv_tdir" ) ]] \
         && mkdir -p "$_scv_tdir" 2>/dev/null; then
        { printf '\n## %s\n\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"; scv_evidence_render "$_scv_fled" "$_scv_flg"; printf '\n'; } \
          | bash "$_scv_fred" --redact-only >> "$_scv_fev" 2>/dev/null || true
      fi
    fi
  fi
fi
# ---------- words ------------------------------------------------------------
# 낱말 사전(계획 20261125-wookiya1364-words): 직전 답(끝 메시지)에 사전의 피할 말이 있으면 다음 턴 안내(.help-warn)에 한 줄을 남긴다.
# 턴을 막지 않고, 답을 다시 쓰라고 하지 않는다 — 이미 보인 답을 고치느라 사용자가 기다리게 하지 않는다(사용자 결정 2026-11-25).
# 스크립트는 글자만 본다: 같은 뜻으로 쓴 것인지는 다음 턴의 모델이 본다. 사람 턴의 첫 멈춤에서만 본다 — 하위 세션 · 자동 알림 턴 ·
# 다른 세션이 보낸 메시지로 열린 턴 · 막혀서 이어진 멈춤은 보지 않는다. 사전이 없으면 아무것도 띄우지 않는다. 끄기: 설정 SCV_WORDS=off.
if [[ "$_scv_human" == 1 && "$_scv_active" != 1 && "${_scv_open:-0}" != 1 && -s scv/words/WORDS.tsv && ! -L scv/words/WORDS.tsv && -f "$_scv_core/scripts/words.sh" ]] \
   && ! { [[ -n "$_scv_tok" ]] && [[ "$(_scv_line1 "$_scv_tdir/.help-turn-auto")" == "$_scv_tok" ]]; }; then
  _scv_wa="${_scv_lastmsg:-${_scv_last:-}}"
  if [[ "$_scv_wa" == *[![:space:]]* ]]; then
    _scv_wh="$(printf '%s' "$_scv_wa" | bash "$_scv_core/scripts/words.sh" check 2>/dev/null | sed -n 's/^WORDS_HIT: //p' | head -n 50)"
    # shellcheck disable=SC1090
    if [[ -n "$_scv_wh" ]] && source "$_scv_core/scripts/lib/words.sh" 2>/dev/null; then
      _scv_wn="$(scv_words_note "$_scv_wh")"
      if [[ -n "$_scv_wn" && ! -L "$_scv_tdir/.help-warn" ]] && { [[ "$_scv_tdir" == "$_scv_jdir" ]] || [[ ! -L "$_scv_jdir/.help-turns" && ! -L "$_scv_tdir" ]]; } \
         && mkdir -p "$_scv_tdir" 2>/dev/null && ! grep -qxF -- "$_scv_wn" "$_scv_tdir/.help-warn" 2>/dev/null; then
        printf '%s\n' "$_scv_wn" >> "$_scv_tdir/.help-warn" 2>/dev/null || true
      fi
    fi
  fi
fi
# ---------- /words -----------------------------------------------------------
# 막은 검사들 → 막는 이유 하나 · 이번 턴 전달 기록(막을 때만 쓴다, 첫 멈춤에서는 같은 세션의 지난 기록을 지운다).
# 순수부가 없으면 이 기능 전처럼 첫 이유 하나만.
_scv_blocked=""
[[ -n "$_scv_r_prompt" ]] && _scv_blocked="${_scv_blocked:+$_scv_blocked,}prompt"
[[ -n "$_scv_r_principle" ]] && _scv_blocked="${_scv_blocked:+$_scv_blocked,}principle"
[[ -n "$_scv_r_choice" ]] && _scv_blocked="${_scv_blocked:+$_scv_blocked,}choice"
[[ -n "$_scv_r_lang" ]] && _scv_blocked="${_scv_blocked:+$_scv_blocked,}lang"
[[ -n "$_scv_r_finish" ]] && _scv_blocked="${_scv_blocked:+$_scv_blocked,}finish"
if declare -F scv_gates_reason >/dev/null 2>&1 && declare -F scv_gates_record >/dev/null 2>&1 && declare -F scv_gates_drop >/dev/null 2>&1; then
  _scv_block_reason="$(scv_gates_reason "$_scv_r_prompt" "$_scv_r_principle" "$_scv_r_choice" "$_scv_r_lang" "$_scv_r_finish")"
  _scv_gfile="$_scv_tdir/.help-turn-gates"
  _scv_newrec="$(scv_gates_record "$_scv_sess" "$_scv_tok" "$_scv_grec" "$_scv_active" "$_scv_blocked")"
  # 첫 멈춤은 같은 세션의 지난 기록을 먼저 지운다 — 막으면서 새 기록 쓰기에 실패해도 지난 턴 기록이 이번 것으로 남지 않게
  # (재검토 2026-10-02). 지우지도 쓰지도 못한 첫 멈춤 뒤에는 같은 검사가 한 번 더 막을 수 있다 — 상한 2, 끝없는 반복은 없다.
  if [[ "$(scv_gates_drop "$_scv_sess" "$_scv_grec" "$_scv_active")" == 1 && -f "$_scv_gfile" && ! -L "$_scv_gfile" ]]; then
    rm -f "$_scv_gfile" 2>/dev/null
  fi
  if [[ -n "$_scv_newrec" ]]; then
    # 세션 자리 · 그 위 폴더 · 기록 파일이 심볼릭 링크면 쓰지 않는다(링크를 따라 만들지도 않는다).
    if [[ ! -L "$_scv_gfile" ]] && { [[ "$_scv_tdir" == "$_scv_jdir" ]] || [[ ! -L "$_scv_jdir/.help-turns" && ! -L "$_scv_tdir" ]]; } \
       && mkdir -p "$_scv_tdir" 2>/dev/null; then
      _scv_tmp="$(mktemp "$_scv_gfile.XXXXXX" 2>/dev/null)" \
        && { printf '%s\n' "$_scv_newrec" > "$_scv_tmp" 2>/dev/null && mv -f "$_scv_tmp" "$_scv_gfile" 2>/dev/null \
             || rm -f "$_scv_tmp" 2>/dev/null; }
    fi
    if [[ "$_scv_active" == 1 && "$(_scv_line1 "$_scv_gfile")" != "$_scv_newrec" ]]; then
      # 기록을 남기지 못했다 — 막으면 다음 멈춤이 같은 검사를 또 막는다. 막지 않고 다음 턴 경고로 돌린다.
      if [[ ! -L "$_scv_tdir/.help-warn" ]] && { [[ "$_scv_tdir" == "$_scv_jdir" ]] || [[ ! -L "$_scv_jdir/.help-turns" && ! -L "$_scv_tdir" ]]; }; then
        while IFS= read -r _scv_l; do
          [[ -n "$_scv_l" ]] && printf '%s\n' "[SCV 가이드] 직전 턴: $_scv_l" >> "$_scv_tdir/.help-warn" 2>/dev/null
        done <<< "$_scv_block_reason"
      fi
      _scv_block_reason=""
    fi
  fi
else
  _scv_block_reason="${_scv_r_prompt:-${_scv_r_principle:-${_scv_r_choice:-${_scv_r_lang:-$_scv_r_finish}}}}"
fi
_scv_emit_block() {
  [[ -n "${_scv_block_reason:-}" ]] || return 0
  # 0.83.0+ — 기본은 막지 않는다(SCV_STOP_MODE=notice): 막으면 다시 쓴 답이 인용 · 확인 범위를 되풀이해 같은 답이 두 번 보였다
  # (실제 세션 186턴 중 78턴). 어긋난 점은 이 세션의 다음 턴 안내(.help-warn)로 넘기고 끝낸다. block 이면 0.82 까지처럼 막는다.
  local _m="" _n=""
  declare -F settings_get >/dev/null 2>&1 && _m="$(settings_get SCV_STOP_MODE 2>/dev/null | tr -d '"' | tr -d "'" || true)"
  if declare -F scv_stop_mode >/dev/null 2>&1 && [[ "$(scv_stop_mode "$_m")" != block ]]; then
    _n="$(scv_stop_notice "$_scv_block_reason")"
    if [[ -n "$_n" && ! -L "$_scv_tdir/.help-warn" ]] && { [[ "$_scv_tdir" == "$_scv_jdir" ]] || [[ ! -L "$_scv_jdir/.help-turns" && ! -L "$_scv_tdir" ]]; } \
       && mkdir -p "$_scv_tdir" 2>/dev/null; then
      printf '%s\n' "$_n" >> "$_scv_tdir/.help-warn" 2>/dev/null || true
    fi
    return 0
  fi
  # 0.78.0+: 막기 전에 보낸 답은 이미 사용자 화면에 있다 — 다시 쓴 답이 앞 답을 통째로 되풀이해 답이 두 번 보였다(2026-11-03).
  _scv_block_reason+=$'\n'"[SCV] 앞 답은 이미 사용자 화면에 있다 — 고친 부분만 짧게 써라(앞 답을 되풀이하지 말 것)."
  _scv_rec_mode="stash"   # 막힌 턴은 이어진다 — 대화 기록은 턴이 끝나는 멈춤에서 쓴다
  jq -cn --arg r "$_scv_block_reason" '{decision:"block",reason:$r}' 2>/dev/null || true
}
trap '_scv_emit_block; _scv_rec "$_scv_rec_mode"' EXIT

[[ "$SUMMARY" == *[![:space:]]* ]] || exit 0
# v0.65.0+ — 사람 메시지를 받지 않은 세션(팀원 등 하위 세션)의 답은 저널에 적지 않는다: 그 답은 리드가 받아 자기 답으로 적고, 하위
# 세션이 읽은 다른 저장소 · 다른 세션의 내용이 이 저장소의 커밋되는 기록에 섞이지 않게(2026-10-03: 공개 전에 다섯 건을 손으로 가렸다).
[[ "$_scv_human" == 1 ]] || exit 0

_scv_journal
exit 0
