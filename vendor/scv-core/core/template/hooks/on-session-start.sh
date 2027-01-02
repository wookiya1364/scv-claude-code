#!/usr/bin/env bash
# on-session-start.sh — host hook template (SCV Core, v0.47.0+).
#
# Purpose: right after the context was reset — cleared, compacted, or resumed —
# hand the model back what this project was in the middle of: active plans,
# recent decisions, and the active conversation. Everything printed here is
# ASSEMBLED from files that are already written (promote/, INDEX.tsv,
# conversations/); the only things this hook writes are per-session marks in
# the journal folder (the reset below, and one line that pairs this session
# with the conversation record file it continues).
# The whole text this hook prints stays under 9,000 characters: the host app
# shows the model only the first 2 KB of a hook text longer than 10,000
# characters (measured 2026-12-01). The conversation record this session was
# writing (the turn-end hook's file) is picked first; when it does not fit, its
# last turn is printed at the top, then the last part that fits (starting at a
# turn heading) and one line naming the full record file. After a clear
# (`source` is `clear`) the recap (active plans, recent decisions) is left out:
# one line names the command that prints it. Compact, resume and an unknown
# source keep the recap.
#
# Contract (see docs/wrapper-integration.md §6 "Hook seam" in scv-core):
#   - The host's session-start event pipes ONE JSON object to stdin. When it
#     carries a `source` string (what reset the context), the header quotes it;
#     otherwise the header is generic. Since v0.65.0 `session_id` is read too —
#     the per-turn state the reset clears lives per session. Nothing else is read.
#   - Registration is WRAPPER-OWNED. The wrapper decides WHICH session starts
#     invoke this template — the plan registers it for clear / compact / resume
#     and NOT for a fresh session start, because the first prompt's preflight
#     already carries the project state there.
#   - The wrapper should export SCV_CORE_ROOT (the materialized core/ dir);
#     without it, the template falls back to its in-payload location.
#   - stdout of this event reaches the model's context (the same channel as
#     on-user-prompt.sh). Switch: scv/scv_settings.json SCV_RESUME_RECAP —
#     absent / on / anything else = on; only off (any case) = off.
#
# NON-BLOCKING GUARANTEE: this hook never fails the session. Invalid JSON,
# missing jq/python3, missing recap script, missing conversations/, or an
# un-hydrated project → exit 0. Off → exit 0 with an empty stdout.
set -u

# Un-hydrated / non-SCV project → nothing to recap.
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
source "${SCV_CORE_ROOT:-${BASH_SOURCE[0]%/*}/../..}/scripts/lib/power.sh" 2>/dev/null && scv_power_gate start
[[ "$SCV_POWER" != quiet ]] || exit 0
# <<< scv-power

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" 2>/dev/null && pwd )" || exit 0
CORE_HOME="${SCV_CORE_ROOT:-$SCRIPT_DIR/../..}"

# 값은 settings 라이브러리로 읽는다 — 설정을 읽는 입구는 하나다. 라이브러리를
# 못 찾으면 기본값(on)으로 간다: 이 훅은 어떤 경우에도 세션을 막지 않는다.
_scv_settings_lib="$CORE_HOME/scripts/lib/settings.sh"
if [[ -f "$_scv_settings_lib" ]]; then
  # shellcheck disable=SC1090
  source "$_scv_settings_lib" 2>/dev/null || true
fi
_scv_read() {  # <KEY> — 라이브러리가 없으면 빈값(=기본값).
  declare -F settings_get >/dev/null 2>&1 || return 0
  settings_get "$1" 2>/dev/null || true
}

# 순수부 — 없으면 아무 것도 하지 않는다. 문자열부 없이 블록을 손으로 찍지 않는다.
# v0.49.0+ — 컨텍스트가 비워졌다(압축·지우기·재개): 맥락에 묶인 표시들(맥락 지문 · 가이드 읽음 기록 · 규칙 · 원칙 ·
# 낱말 안내를 실었다는 표시)을 되돌려, 다음 사람 턴이 그것들을 다시 싣게 한다. 되찾기(recap) 스위치와 무관하게, 어떤 실패도 exit 0 로.
# 표준입력은 여기서 한 번만 읽는다 — 무엇이 컨텍스트를 비웠는지(source)와, v0.65.0+ 이 세션(session_id)을 본다.
INPUT="$(cat 2>/dev/null || true)"
# v0.65.0+ — 이번 턴 상태(경고 · 이번 턴 가이드 기록)는 세션마다 따로 있다: 이 세션의 자리에서 초기화한다.
_scv_rtd=()
_scv_mp="$CORE_HOME/scripts/model-prompting.sh"
if [[ -n "$INPUT" && -f "$_scv_mp" ]] && command -v jq >/dev/null 2>&1; then
  _scv_ssid="$(printf '%s' "$INPUT" | jq -r 'try (.session_id // empty)' 2>/dev/null || true)"
  if [[ -n "$_scv_ssid" ]]; then
    _scv_std="$(bash "$_scv_mp" session --session "$_scv_ssid" 2>/dev/null | sed -n 's/^TURN_DIR: //p' | head -n 1)"
    [[ -n "$_scv_std" ]] && _scv_rtd=(--turn-dir "$_scv_std")
    # 이 대화에 SCV 의 글을 실었다는 자리를 남긴다 — 첫 말을 하기 전에 SCV 를 끄면, 그 말에 앞의 안내를 거두는 한 줄을 싣는다(lib/power.sh)
    [[ -z "$_scv_std" || -L "${_scv_std%/*}" ]] || mkdir -p "$_scv_std" 2>/dev/null || true
  fi
fi
if [[ -f "$CORE_HOME/scripts/help-state.sh" ]]; then
  bash "$CORE_HOME/scripts/help-state.sh" reset ${_scv_rtd[@]+"${_scv_rtd[@]}"} >/dev/null 2>&1 || true
fi
# ---------- turn plan check: 앞 턴의 끝 표시 ----------------------------------
# 세션을 새로 열거나 다시 열었으면 앞 프로세스의 턴은 끝났다 — 다음에 오는 사람의 말이 새 턴으로 시작하도록 표시한다.
# 압축(compact)은 턴 도중이라 표시하지 않는다. 어느 종류가 끝내는지는 turn-check.sh 가 가린다 — 아래의 종류 견주기는
# 끝내지 않는 종류에 프로그램을 띄우지 않으려는 값싼 앞 검사다.
# 표시가 없으면 턴 끝 검사는 그 말을 앞 턴의 도중에 온 것으로 보고 이어 간다. 어떤 실패도 세션을 막지 않는다.
_scv_tc_sh="$CORE_HOME/scripts/turn-check.sh"
if [[ -n "$INPUT" && -f "$_scv_tc_sh" ]] && command -v jq >/dev/null 2>&1; then
  _scv_src="$(printf '%s' "$INPUT" | jq -r 'try (.source // empty)' 2>/dev/null || true)"
  if [[ "$_scv_src" == startup || "$_scv_src" == resume ]]; then
    bash "$_scv_tc_sh" close --dir "${_scv_std:-${SCV_JOURNAL_DIR:-scv/journal}}" --kind "$_scv_src" >/dev/null 2>&1 || true
  fi
fi
# ---------- /turn plan check -------------------------------------------------
# ---------- turn record: 같은 기록 파일을 잇는다 --------------------------------
# 대화 기록은 턴 끝 훅이 세션마다 한 파일에 쓴다(scripts/turn-record.sh). 비우면 호스트가 세션 번호를 새로 주므로, 여기서 이 세션을
# 앞 세션의 기록 파일에 잇는다 — 호스트가 대화 기록 머리에 앞 세션 번호를 적어 주면 그 세션의 파일, 아직 못 읽으면 '비운 뒤' 표시만
# 남겨 턴 끝 훅이 정하게 한다. 요약 · 다시 열기는 세션 번호가 그대로라 이미 짝이 있다(그때는 아무것도 쓰지 않는다).
# 쓰는 것은 저널 폴더의 세션-파일 표 한 줄뿐이다. 어떤 실패도 세션을 막지 않는다.
_scv_rec_sh="$CORE_HOME/scripts/turn-record.sh"
if [[ -n "$INPUT" && -n "${_scv_ssid:-}" && -f "$_scv_rec_sh" ]] && command -v jq >/dev/null 2>&1; then
  _scv_rtr="$(printf '%s' "$INPUT" | jq -r 'try (.transcript_path // empty)' 2>/dev/null || true)"
  bash "$_scv_rec_sh" adopt --session "$_scv_ssid" --source "${_scv_src:-$(printf '%s' "$INPUT" | jq -r 'try (.source // empty)' 2>/dev/null || true)}" \
    ${_scv_rtr:+--transcript "$_scv_rtr"} >/dev/null 2>&1 || true
fi
# ---------- /turn record ------------------------------------------------------
# ---------- lead session: 지휘 상태를 다시 싣는다 (0.124.0+) ------------------------
# 줄인 뒤 · 비운 뒤 · 다시 연 뒤: 맡기는 규칙을 다시 싣고(요약된 대화에는 앞에서 실은 규칙이 남지 않는다 — 이어 가는 턴에는 매 턴 훅이
# 돌지 않는다), 이 세션이 띄운 에이전트가 돌거나 허가를 기다리는 일이 있으면 지휘 장부에서 그 상태를 읽어 싣는다.
# 비우면 세션 번호가 바뀌므로, 대화 기록 머리의 앞 세션 번호로 앞 세션의 줄을 이 세션에 잇는다(장부에 '이음' 한 줄).
# 실을지는 lead.sh 가 정한다(꺼진 프로젝트 · 사람 없는 실행은 빈 글). 되찾기 스위치(SCV_RESUME_RECAP)와 무관하다. 어떤 실패도 세션을 막지 않는다.
_scv_lead_sh="$CORE_HOME/scripts/lead.sh"
if [[ -n "$INPUT" && -n "${_scv_ssid:-}" && -f "$_scv_lead_sh" ]] \
   && command -v jq >/dev/null 2>&1; then
  _scv_lsrc="$(printf '%s' "$INPUT" | jq -r 'try (.source // empty)' 2>/dev/null || true)"
  if [[ "$_scv_lsrc" == compact || "$_scv_lsrc" == clear || "$_scv_lsrc" == resume ]]; then
    _scv_ltr="$(printf '%s' "$INPUT" | jq -r 'try (.transcript_path // empty)' 2>/dev/null || true)"
    bash "$_scv_lead_sh" recap --session "$_scv_ssid" ${_scv_ltr:+--transcript "$_scv_ltr"} 2>/dev/null || true
    # 끝 훅이 끊겨 끝 줄이 빠진 에이전트를 뒤에서 채운다 — 이 훅은 기다리지 않는다
    [[ -n "$_scv_ltr" && -s "${SCV_JOURNAL_DIR:-scv/journal}/.lead-ledger" ]] \
      && { bash "$_scv_lead_sh" fill-ends --session "$_scv_ssid" --transcript "$_scv_ltr" </dev/null >/dev/null 2>&1 & }
  fi
fi
# ---------- /lead session -----------------------------------------------------
_scv_resume_lib="$CORE_HOME/scripts/lib/resume-recap.sh"
[[ -f "$_scv_resume_lib" ]] || exit 0
# shellcheck disable=SC1090
source "$_scv_resume_lib" 2>/dev/null || exit 0
declare -F scv_resume_switch >/dev/null 2>&1 || exit 0

# 스위치 — off 면 여기서 끝. 바이트 하나도 내지 않는다.
[[ "$(scv_resume_switch "$(_scv_read SCV_RESUME_RECAP)")" == "on" ]] || exit 0

SOURCE=""
if [[ -n "$INPUT" ]]; then
  if command -v jq >/dev/null 2>&1; then
    SOURCE="$(printf '%s' "$INPUT" | jq -r 'try (.source // empty)' 2>/dev/null || true)"
  elif command -v python3 >/dev/null 2>&1; then
    SOURCE="$(printf '%s' "$INPUT" | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
    s = d.get("source", "")
    sys.stdout.write(s if isinstance(s, str) else "")
except Exception:
    pass' 2>/dev/null || true)"
  fi
fi

# 찍기 전에 모은다 — 앱은 이 훅이 싣는 글이 10,000자를 넘으면 앞 2KB 만 모델에게 보이고 나머지를 파일로 돌린다(2026-12-01 실제
# 실행으로 확인: 10,000자는 그대로, 10,001자는 잘림, 글자 수 기준). 그래서 머리말 · 되찾기 · 대화 목록을 먼저 글로 모으고, 기록은
# 남은 자리에만 싣는다. 전체 한도는 9,000자다(앱의 한도보다 1,000자 작게).
_scv_limit=9000; _scv_last_max=1200; _scv_min_room=300

# ---------- 1. 머리말 --------------------------------------------------------
_scv_head="$(scv_resume_header "$SOURCE")"

# ---------- 2. 되찾기 — 기존 조립기 그대로 ---------------------------------------
# recap.sh 는 진행 중 계획(제목·상태), 최근 결정 5건(색인 줄 + 펼치는 명령), 막힌 것,
# 최근 계획의 미결 사항을 조립한다. 아무 것도 쓰지 않는다. 없거나 실패하면 건너뛴다.
# 폴더는 scv 로 고정 — 이 훅의 가드(`[[ -d scv ]]`)와 설정 파일 위치가 그렇고, 기존 두
# 훅 템플릿도 같다. 여기만 SCV_DIR 을 따르면 스위치는 한 폴더에서 읽고 내용은 다른
# 폴더에서 싣는 어긋남이 생긴다 (적대 검증에서 재현).
_scv_recap="$CORE_HOME/scripts/recap.sh"
_scv_recap_txt=""
if [[ "$SOURCE" == clear ]]; then
  # 비운 뒤에는 되찾기 묶음을 싣지 않는다(사용자 결정 2026-11-25) — 비우기는 컨텍스트를 가볍게 하려는 것이고,
  # 진행 중인 계획은 매 턴 글이 싣는다. 필요할 때 부를 명령 한 줄만 남긴다.
  if [[ -f "$_scv_recap" ]]; then
    _scv_recap_txt="[SCV resume] recap left out after a clear (active plans · recent decisions) — the per-turn text names the plans in progress; run it when you need it: SCV_DIR=scv bash ${_scv_recap}"
  fi
elif [[ -f "$_scv_recap" ]]; then
  _scv_recap_txt="$(SCV_DIR=scv bash "$_scv_recap" 2>/dev/null || true)"
fi
# 계획 마무리(0.132.0+): 쌓인 계획도 세션을 열 때 같은 길로 정리한다 — 단계가 모두 끝난 계획은 묻지 않고 완료로, 확인 기다림만 남은 계획은
# 이 글이 모아서 묻게 한다. 글을 먼저 만든 뒤 닫기는 뒤에서 돌리고 기다리지 않는다(세션이 열리는 시간을 늘리지 않는다). 사람을 붙잡지 않는 자리다 — 일하는 중간이나 턴 끝이 아니다.
if [[ -f "$CORE_HOME/scripts/plan-link.sh" && -d scv/promote ]]; then
  _scv_settle="$(SCV_DIR=scv bash "$CORE_HOME/scripts/plan-link.sh" settle note 2>/dev/null || true)"
  { SCV_DIR=scv bash "$CORE_HOME/scripts/plan-link.sh" settle scan </dev/null >/dev/null 2>&1 & }
  [[ -z "${SCV_SETTLE_WAIT:-}" ]] || wait
  [[ -z "$_scv_settle" ]] || _scv_recap_txt="${_scv_recap_txt:+$_scv_recap_txt$'\n\n'}$_scv_settle"
fi

# ---------- 3. 대화 기록 — 방금까지 적던 것 하나는 글로, 나머지는 경로만 ------------------
# 최상위 scv/conversations/*.md 만 본다 — archive/ 는 끝난 대화다. 심볼릭 링크는 따라가지
# 않는다 (저장소 밖 파일을 실을 수 있다 — 설정 파일 읽기와 같은 규칙). 탭·개행이 든
# 파일명은 건너뛴다 — 아래 줄 목록의 구분자라서.
# 글은 가림 필터를 거쳐서만 나간다. 필터가 없으면 경로만 싣고 본문은 싣지 않는다. 가림이 먼저, 자르기가 나중이다.
# 파일마다 프로세스를 띄우지 않는다 — status 는 awk 한 번, mtime 은 stat 한 번으로
# 전부 읽는다 (파일 3천 개에서 21초 → 래퍼 제한 30초에 닿았다).
_scv_conv_dir="scv/conversations"
_scv_redact="$CORE_HOME/scripts/journal-append.sh"
_scv_pick=""; _scv_pick_ok=0; _scv_lists=""; _scv_full=""; _scv_body=""; _scv_last=""; _scv_cut=0; _scv_legacy=0
if [[ -d "$_scv_conv_dir" ]]; then
  _scv_files=()
  for _f in "$_scv_conv_dir"/*.md; do
    [[ -f "$_f" && ! -L "$_f" ]] || continue
    [[ "$_f" == *$'\t'* || "$_f" == *$'\n'* ]] && continue
    _scv_files+=("$_f")
  done
  _scv_lines=""
  if (( ${#_scv_files[@]} > 0 )); then
    # status: frontmatter(첫 줄 --- 부터 닫는 --- 까지, 60줄 상한) 안의 status 만.
    # CRLF·따옴표·뒤 공백·주석·BOM·대소문자를 관대하게 — 사람이 손으로 쓴 파일이다.
    # BOM 은 바이트로 벗긴다: LC_ALL=C 에서 8진 이스케이프는 gawk·맥 awk 둘 다 같고, \x 16진은
    # 맥 awk(20200816)가 모른다 — 그 차이가 status 를 통째로 놓치게 했다.
    _scv_status="$(LC_ALL=C awk '
      FNR == 1 { st = ""; sub(/^\357\273\277/, ""); sub(/\r$/, ""); if ($0 != "---") nextfile; next }
      FNR > 60 { print FILENAME "\t"; nextfile }
      /^---[[:space:]]*\r?$/ { print FILENAME "\t" st; nextfile }
      /^status:/ { v = $0; sub(/^status:[[:space:]]*/, "", v); sub(/[[:space:]]*#.*$/, "", v)
                   gsub(/["\047\r]/, "", v); sub(/[[:space:]]+$/, "", v); st = tolower(v) }
    ' "${_scv_files[@]}" 2>/dev/null || true)"
    # mtime: GNU stat → BSD stat → 전부 0 (그래도 멈추지 않는다). 다음 폴백은 앞의 출력이
    # 비었을 때만 — 출력을 내고도 실패로 끝난 stat 뒤에 폴백까지 더하면 줄이 겹친다.
    _scv_raw_m="$(stat -c '%Y %n' "${_scv_files[@]}" 2>/dev/null)"
    [[ -n "$_scv_raw_m" ]] || _scv_raw_m="$(stat -f '%m %N' "${_scv_files[@]}" 2>/dev/null)"
    [[ -n "$_scv_raw_m" ]] || _scv_raw_m="$(printf '0 %s\n' "${_scv_files[@]}")"
    _scv_mtimes="$(printf '%s\n' "$_scv_raw_m" | awk '{ m = $1; sub(/^[^ ]+ /, ""); print $0 "\t" m }')"
    # 합치기: 경로<TAB>status<TAB>mtime
    _scv_lines="$(awk -F'\t' 'NR == FNR { st[$1] = $2; next } { print $1 "\t" st[$1] "\t" $2 }' \
                   <(printf '%s\n' "$_scv_status") <(printf '%s\n' "$_scv_mtimes") 2>/dev/null || true)"
  fi
  # 구현 중인 계획(진행 중 · 시험 중)의 원자료 목록에 적힌 대화 — 표시가 promoted 여도 그 대화가 지금 하던 일이다(0.93.3).
  # 계획 파일도 awk 한 번으로 읽는다. 계획 폴더가 없거나 읽을 수 없으면 0개.
  _scv_linked=""
  _scv_plans=()
  for _f in scv/promote/*/PLAN.md; do [[ -f "$_f" && ! -L "$_f" ]] && _scv_plans+=("$_f"); done
  if (( ${#_scv_plans[@]} > 0 )); then
    _scv_linked="$(LC_ALL=C awk '
      FNR == 1 { st = ""; n = 0; sub(/\r$/, ""); if ($0 != "---") nextfile; next }
      FNR > 80 { nextfile }
      /^---[[:space:]]*\r?$/ { if (st == "in_progress" || st == "testing") for (i = 1; i <= n; i++) print c[i]; nextfile }
      /^status:/ { v = $0; sub(/^status:[[:space:]]*/, "", v); sub(/[[:space:]]*#.*$/, "", v)
                   gsub(/["\047\r]/, "", v); sub(/[[:space:]]+$/, "", v); st = tolower(v) }
      /^[[:space:]]*-[[:space:]]*scv\/conversations\/[^[:space:]]+\.md[[:space:]]*\r?$/ {
                   v = $0; sub(/^[[:space:]]*-[[:space:]]*/, "", v); sub(/[[:space:]\r]+$/, "", v); c[++n] = v }
    ' "${_scv_plans[@]}" 2>/dev/null || true)"
  fi
  # 3일 넘게 손대지 않은 active 대화는 전문을 싣지 않고 경로만 알린다 — 끝났는데 표시가 남은 대화다(사용자 결정 2026-11-13).
  _scv_now="$(date +%s 2>/dev/null || echo 0)"; _scv_stale_secs=259200
  _scv_pick="$(scv_resume_pick "$_scv_lines" "$_scv_linked" "$_scv_now" "$_scv_stale_secs")"
  # 비운 뒤에는 표시와 상관없이 가장 최근에 손댄 기록(같은 기준 안)도 후보다 — 대시보드가 그 기록을 보고 비웠다.
  _scv_recent=""
  if [[ "$SOURCE" == clear ]] && declare -F scv_resume_pick_recent >/dev/null 2>&1; then
    _scv_recent="$(scv_resume_pick_recent "$_scv_lines" "$_scv_now" "$_scv_stale_secs")"
    [[ -n "$_scv_pick" ]] || _scv_pick="$_scv_recent"
  fi
  # 방금까지 적던 기록부터 고른다(2026-12-01): 이 세션이 잇는 기록(턴 끝 훅의 세션-파일 표) → 비운 뒤라면 가장 최근에 손댄 기록 →
  # 위에서 고른 것. 계획에 이어진 옛 대화가 앞에 서면 새 대화가 방금 한 일 대신 며칠 전 대화를 받는다(2026-12-01 실제 세션).
  # 표의 값이 '@' 로 시작하면 아직 짝을 모른다는 표시다 — 그때는 다음 후보로 넘어간다.
  _scv_mine=""
  _scv_tab="${SCV_JOURNAL_DIR:-scv/journal}/.help-rec-sessions"
  if [[ -n "${_scv_ssid:-}" && -f "$_scv_tab" && ! -L "$_scv_tab" ]]; then
    _scv_mine="$(LC_ALL=C awk -F'\t' -v s="$_scv_ssid" '$1 == s && $2 != "" && substr($2, 1, 1) != "@" { f = $2 } END { if (f != "") print f }' "$_scv_tab" 2>/dev/null || true)"
    if [[ -n "$_scv_mine" && "$_scv_mine" != */* ]]; then _scv_mine="$_scv_conv_dir/$_scv_mine"; else _scv_mine=""; fi
  fi
  if declare -F scv_resume_live_pick >/dev/null 2>&1; then
    _scv_live="$(scv_resume_live_pick "$_scv_lines" "$_scv_mine" "$_scv_recent" "$_scv_pick" 2>/dev/null || true)"
    [[ -n "$_scv_live" ]] && _scv_pick="$_scv_live"
  fi
  _scv_stale="$(scv_resume_stale "$_scv_lines" "$_scv_pick" "$_scv_now" "$_scv_stale_secs")"
  # 고른 경로가 정말 그 폴더의 일반 파일인지 한 번 더 — 줄 목록이 깨졌어도 엉뚱한
  # 파일을 싣지 않는다.
  [[ -n "$_scv_pick" && -f "$_scv_pick" && ! -L "$_scv_pick" && "$_scv_pick" == "$_scv_conv_dir"/*.md ]] && _scv_pick_ok=1
  _scv_others="$(scv_resume_other_active "$_scv_lines" "$_scv_pick" "$_scv_now" "$_scv_stale_secs")"
  if [[ -n "$_scv_others" ]]; then
    _scv_lists+="[SCV resume] other active conversations (path only):"$'\n'"$(printf '%s\n' "$_scv_others" | sed 's/^/  · /')"$'\n'
  fi
  if [[ -n "$_scv_stale" ]]; then
    _scv_lists+="[SCV resume] conversations marked active but not touched for over 3 days (path only — likely finished):"$'\n'"$(printf '%s\n' "$_scv_stale" | sed 's/^/  · /')"$'\n'
  fi
  # 기록은 남은 자리에만 싣는다. 가림 필터를 먼저 거친 글을 자른다(잘린 자리에 걸친 비밀값을 필터가 놓치지 않게).
  # 다 들어가면 전체를, 넘치면 마지막 턴 한 덩어리를 맨 위에 두고 끝부분(턴 머리 줄에서 시작)을 싣는다. 시작의 종류와 상관없이
  # 같다 — 요약 · 다시 열기 뒤에 전체를 싣던 것도 긴 기록에서는 앱이 잘라 앞 2KB 만 닿았다.
  # 세는 함수나 자르는 함수가 없거나 실패하면 전과 같이 전체를 찍는다 — 훅은 세션을 막지 않는다.
  if (( _scv_pick_ok )) && [[ -f "$_scv_redact" ]]; then
    _scv_full="$(bash "$_scv_redact" --redact-only < "$_scv_pick" 2>/dev/null || true)"
    if [[ -n "$_scv_full" ]] && declare -F scv_resume_budget >/dev/null 2>&1 && declare -F scv_resume_tail >/dev/null 2>&1; then
      _scv_line_full="[SCV resume] active conversation — ${_scv_pick} (most recent; its full text follows)"
      _scv_line_part="[SCV resume] active conversation — ${_scv_pick} (most recent; its last part follows)"
      _scv_line_last="[SCV resume] last turn of that conversation (${_scv_pick}) — what the user said, the rewritten request and the end of the answer. Start from here:"
      _scv_line_place="[SCV resume] full record: ${_scv_pick} — only the part that fits follows (a longer text does not reach you); read that file when you need an earlier turn."
      _scv_room="$(scv_resume_budget "$_scv_limit" "$_scv_head" "" "$_scv_recap_txt" "" "$_scv_line_full" "$_scv_lists" "" 2>/dev/null || true)"
      case "$_scv_room" in ''|*[!0-9]*) _scv_room=0 ;; esac
      if (( _scv_room >= _scv_min_room )); then
        _scv_body="$(scv_resume_tail "$_scv_full" "$_scv_room" 2>/dev/null)" || _scv_legacy=1
        [[ -n "$_scv_body" ]] || _scv_legacy=1
      fi
      if (( ! _scv_legacy )) && [[ "$_scv_body" != "$_scv_full" ]]; then
        _scv_cut=1; _scv_body=""
        if declare -F scv_resume_last_turn >/dev/null 2>&1; then
          _scv_last="$(scv_resume_last_turn "$_scv_full" "$_scv_last_max" 2>/dev/null || true)"
        fi
        _scv_room="$(scv_resume_budget "$_scv_limit" "$_scv_head" "" "$_scv_line_last" "$_scv_last" "" "$_scv_recap_txt" "" "$_scv_line_part" "$_scv_lists" "$_scv_line_place" "" 2>/dev/null || true)"
        case "$_scv_room" in ''|*[!0-9]*) _scv_room=0 ;; esac
        if (( _scv_room >= _scv_min_room )); then
          _scv_body="$(scv_resume_tail "$_scv_full" "$_scv_room" 2>/dev/null || true)"
        fi
      fi
    else
      _scv_legacy=1
    fi
  fi
fi

# ---------- 찍기 ---------------------------------------------------------------
printf '%s\n\n' "$_scv_head"
if (( _scv_cut )) && [[ -n "$_scv_last" ]]; then
  printf '%s\n%s\n\n' "$_scv_line_last" "$_scv_last"
fi
[[ -n "$_scv_recap_txt" ]] && printf '%s\n\n' "$_scv_recap_txt"
if (( _scv_pick_ok )); then
  if (( _scv_cut )); then
    printf '%s\n' "[SCV resume] active conversation — ${_scv_pick} (most recent; its last part follows)"
  else
    printf '%s\n' "[SCV resume] active conversation — ${_scv_pick} (most recent; its full text follows)"
  fi
fi
[[ -n "$_scv_lists" ]] && printf '%s' "$_scv_lists"
if (( _scv_pick_ok )) && [[ -f "$_scv_redact" ]]; then
  if (( _scv_legacy )); then
    if [[ -n "$_scv_full" ]]; then printf '%s\n' "$_scv_full"; else bash "$_scv_redact" --redact-only < "$_scv_pick" 2>/dev/null || true; fi
  elif (( _scv_cut )); then
    printf '%s\n' "$_scv_line_place"
    [[ -n "$_scv_body" ]] && printf '%s\n' "$_scv_body"
  else
    printf '%s\n' "$_scv_body"
  fi
  printf '\n'
fi

exit 0
