# 설정 표를 이 셸에 한 번 펼쳐 둔다(lib/settings.sh settings_preload) — $(settings_get …) 하위 셸이 물려받는다.
declare -F settings_preload >/dev/null 2>&1 && { settings_preload 2>/dev/null || true; }
#!/usr/bin/env bash
# model-prompting.sh — 모델별 프롬프팅의 효과부. 읽기·쓰기는 여기서만, 판단은 lib/model-prompting.sh.
#
#   model-prompting.sh guide --model <id>   도움말 스크립트가 부른다: 이 모델의 가이드 원문을 읽어야 하나 → GUIDE 줄들
#   model-prompting.sh mark  --model <id>   모델이 원문을 읽은 뒤: 이 컨텍스트(지금 맥락 지문 — 없으면 새로 만든다)에서 이 모델을 읽음으로 기록
#   model-prompting.sh status [--model <id>] 사람이 본다: 가이드 폴더 · 색인 행 수 · 읽음 기록 · (모델이 있으면) 결정
#   model-prompting.sh prompt              (v0.61.0+) 매 턴 훅이 부른다: 이 컨텍스트에서 아직 원문을 안 읽었으면, 마지막으로
#                                            본 모델(등록 · 도움말이 받은 id)의 원문 경로 · 표시 명령 블록을 낸다(아니면 아무것도)
#   model-prompting.sh checklist --model <id> (0.88.0+) 요구 항목 표는 없다 — 옛 호출이 깨지지 않게 등록 모양만 알린다
#   model-prompting.sh register --model <id> < 제출  (v0.62.0+) 이번 턴 비교 결과를 등록 — 항목이 모두 채워졌을 때만.
#                                            이 모델의 가이드 원문을 이 컨텍스트에서 아직 읽지 않았으면 등록 줄 뒤에 GUIDE 줄을 낸다
#                                            (도움말을 부르지 않는 턴에서 원문 경로를 받는 길 — 계획 20261130-wookiya1364-help-rewrite-only)
#                                            (v0.63.0+) 출력의 REWRITE 끝에 SCV 원칙 표식, 그 아래 PRINCIPLE: 전문 —
#                                            contracts/rewrite-principle.md 의 SCV_LANG 구역, 설정 SCV_REWRITE_PRINCIPLE(on|off)
#                                            (2026-10-08+) 전문 아래 해로운 변경 줄 하나 — 이번 실행의 확인 통로(choice-gate.sh
#                                            tool · unattended → scv_show_real_channel)에 맞는 harm-choice | harm-text | harm-none
#   model-prompting.sh gate                 (v0.62.0+) 가드가 부른다: 이번 턴 등록 전이면 거절 사유를 낸다(아니면 아무것도)
#   model-prompting.sh kind < 프롬프트        (v0.63.0+) 매 턴 훅이 부른다: auto(호스트가 보낸 입력 — 호스트 프로필 SCV_AUTO_PROMPT_TAGS) | human
#   model-prompting.sh prompt --auto        (v0.63.0+) 자동 입력 턴: 새 표 없이 "이번 턴은 자동" 표시만 남긴다(출력 없음)
#   model-prompting.sh principle-gate [--active 0|1] < 끝 메시지  (v0.64.0+) 종료 훅이 부른다: 문제 표 · '생길 수 있는 문제'
#                                            칸이 있으면 PRINCIPLE_GATE: block(+ PRINCIPLE_REASON), --active 1(이미 전달)이면 warn(다음 턴 경고)
#   model-prompting.sh stop < 답본문        (v0.60.0+) 종료 훅이 부른다: 이번 턴에 원문을 읽었는지 · 다시 쓴 요청을
#                                            답에 보였는지 결과로 판정 → 어긋나면 다음 턴 경고(.help-warn 에 덧붙임)
#   model-prompting.sh human [--transcript <경로>]  (v0.65.0+) 매 턴 훅이 사람 입력마다 부른다: 이 세션이 사람 메시지를
#                                            받았다는 표시 · 대화 기록 경로를 남기고 자동 턴 표시를 지운다(출력 없음)
#   model-prompting.sh answered             (v0.65.0+) 선택 창 답 훅이 부른다: 이번 턴 마지막 등록 뒤에 답이 왔다고 적는다
#   model-prompting.sh register --keep      (v0.65.0+) 답 뒤 범위가 그대로일 때의 한 줄 등록 — 직전 등록을 새 차례로 다시 적는다
#   model-prompting.sh session              (v0.65.0+) 종료 · 시작 훅이 부른다: TURN_DIR(이 세션의 턴 상태 폴더) · HUMAN(사람 메시지를 받은 세션 1|0)
#
# 세션(v0.65.0+): 이번 턴 상태(.help-turn · .help-rewrite · .help-turn-auto · .help-turn-done · .help-turn-gates · .help-warn ·
#   .help-guide-turn · .help-answered · .help-human · .help-transcript)는 세션마다 ${SCV_JOURNAL_DIR:-scv/journal}/.help-turns/<세션>/ 에
#   둔다. --session <id> 를 받으면 그 세션(빈 값이면 공용 자리 — 이 기능 전과 같다), 안 받으면 이번 턴 표가 가장 새로운 세션
#   (모델이 직접 부르는 명령 · 세션 id 를 안 주는 호스트). 하위 세션(팀원 · 하위 에이전트)은 사람 메시지를 받지 않아 표가 없다.
#
# 입력: 호스트 프로필 SCV_PROMPTING_GUIDES (래퍼가 준다), 그 폴더의 INDEX.tsv, 세션 상태 표식의 맥락 지문(nonce),
#       ${SCV_JOURNAL_DIR:-scv/journal}/.help-guide (읽음 기록), .help-guide-turn (이번 턴 기록 — guide 가 쓰고 stop 이 지운다), 설정 SCV_MODEL_PROMPTING(on|off) ·
#       SCV_MODEL_PROMPTING_MAX_AGE_DAYS(기본 90), 오늘 날짜(SCV_TODAY 로 덮어쓸 수 있다 — 검사용).
# 어떤 실패도 exit 0 — 무엇이 없든 "GUIDE: none" 으로 떨어진다(이 기능이 없던 때와 같은 답).
set -u
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" 2>/dev/null && pwd )" || { echo "GUIDE: none"; exit 0; }
CORE_ROOT="$(cd "$SCRIPT_DIR/.." 2>/dev/null && pwd)"
# shellcheck source=lib/model-prompting.sh
source "$SCRIPT_DIR/lib/model-prompting.sh" 2>/dev/null || { echo "GUIDE: none"; exit 0; }
# shellcheck source=lib/help-state.sh
source "$SCRIPT_DIR/lib/help-state.sh" 2>/dev/null || { echo "GUIDE: none"; exit 0; }
# shellcheck source=lib/host-profile.sh
source "$SCRIPT_DIR/lib/host-profile.sh" 2>/dev/null || true
# shellcheck source=lib/settings.sh
source "$SCRIPT_DIR/lib/settings.sh" 2>/dev/null || true
# shellcheck source=lib/show-real.sh
source "$SCRIPT_DIR/lib/show-real.sh" 2>/dev/null || true   # (2026-10-08+) 확인 통로 판단 scv_show_real_channel 을 함께 쓴다
# shellcheck source=lib/words.sh
source "$SCRIPT_DIR/lib/words.sh" 2>/dev/null || true       # 낱말 알림 줄을 규칙 어김 경고에서 빼는 scv_words_note_drop 을 쓴다

JOURNAL_DIR="${SCV_JOURNAL_DIR:-scv/journal}"
READ_FILE="$JOURNAL_DIR/.help-guide"
LAST_FILE="$JOURNAL_DIR/.help-guide-last"     # v0.61.0+: 마지막으로 본 모델(등록 · 도움말이 받은 id) — 컨텍스트에 묶이지 않아 초기화가 지우지 않는다
STATE_FILE="$JOURNAL_DIR/.help-state"
TURNS_DIR="$JOURNAL_DIR/.help-turns"          # v0.65.0+: 세션별 턴 상태 폴더들

cmd="${1:-guide}"; shift || true
EFFORT_ARG=""; MODEL_RAW=""; SESSION_ARG=""; SESSION_SET=0; ACTIVE_ARG="0"; AUTO_ARG=0; KEEP_ARG=0; AGENT_ARG=""; CODE_ARG="0"; TRANSCRIPT_ARG=""; OPENED_AUTO=0; NO_PRINCIPLE=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --session) SESSION_ARG="${2:-}"; SESSION_SET=1; shift 2 || shift ;;
    --active)  ACTIVE_ARG="${2:-0}"; shift 2 || shift ;;
    --auto)    AUTO_ARG=1; shift ;;
    --keep)    KEEP_ARG=1; shift ;;
    --agent)   AGENT_ARG="${2:-}"; shift 2 || shift ;;
    --code)    CODE_ARG="${2:-0}"; shift 2 || shift ;;
    --transcript) TRANSCRIPT_ARG="${2:-}"; shift 2 || shift ;;
    --opened-auto) OPENED_AUTO="${2:-0}"; shift 2 || shift ;;
    --no-principle) NO_PRINCIPLE=1; shift ;;
    --model)   MODEL_RAW="${2:-}"; shift 2 || shift ;;
    --model=*) MODEL_RAW="${1#--model=}"; shift ;;
    --effort)  EFFORT_ARG="${2:-}"; shift 2 || shift ;;
    --effort=*) EFFORT_ARG="${1#--effort=}"; shift ;;
    *) shift ;;
  esac
done

# ---------------------------------------------------------------- 효과: 읽기 (입구)
_setting() { declare -F settings_get >/dev/null 2>&1 && settings_get "$1" 2>/dev/null || true; }
_first_line() { [[ -f "$1" && ! -L "$1" ]] && head -c 4096 "$1" 2>/dev/null | head -1 || printf ''; }
_principle_body() {  # (v0.63.0+) 원칙 파일 본문 — 후보 중 처음 있는 것. 심볼릭 링크는 읽지 않고, 64KB 까지만.
  local c
  while IFS= read -r c; do
    [[ -n "$c" && -f "$c" && ! -L "$c" ]] && { head -c 65536 "$c" 2>/dev/null; return 0; }
  done <<< "$(scv_mp_principle_candidates "$CORE_ROOT")"
  return 0
}
_dir_ok() {  # <폴더> — 쓸 수 있는 자리인가: 저널 폴더 자신이거나, 심볼릭 링크가 아닌 세션 폴더(필요하면 만든다)
  local d="$1"
  mkdir -p "$JOURNAL_DIR" 2>/dev/null || return 1
  [[ "$d" == "$JOURNAL_DIR" ]] && return 0
  [[ -L "$TURNS_DIR" || -L "$d" ]] && return 1
  mkdir -p "$d" 2>/dev/null || return 1
  [[ -d "$d" && ! -L "$d" ]]
}
_put() {  # <파일> <본문> — 임시 파일 뒤 mv. 심볼릭 링크면 안 쓴다(파일 · 세션 폴더 모두).
  local file="$1" body="$2" tmp
  _dir_ok "${file%/*}" || return 0
  [[ -L "$file" ]] && return 0
  tmp="$(mktemp "$file.XXXXXX" 2>/dev/null)" || return 0
  printf '%s\n' "$body" > "$tmp" 2>/dev/null && mv -f "$tmp" "$file" 2>/dev/null || rm -f "$tmp" 2>/dev/null
  return 0
}
_drop() { [[ -f "$1" && ! -L "$1" ]] && rm -f "$1" 2>/dev/null; return 0; }
_mtime() { stat -c '%Y' "$1" 2>/dev/null || stat -f '%m' "$1" 2>/dev/null || printf '0'; }
_warn_add() {  # <줄> — 이 세션의 다음 턴 경고에 한 줄 덧붙인다
  _dir_ok "$TDIR" || return 0
  [[ -L "$WARN_FILE" ]] || printf '%s\n' "$1" >> "$WARN_FILE" 2>/dev/null
  return 0
}
_newest_key() {  # 이번 턴 표가 가장 새로운 세션 폴더 이름. 공용 표가 더 새것이거나 세션 폴더가 없으면 빈 값(공용).
  # 한 번의 ls -t 로 고른다 — 세션 폴더가 수백 개여도 프로세스 하나(폴더마다 stat 을 부르면 300개에 1초가 넘었다, 독립 검토 실측).
  local newest name
  [[ -d "$TURNS_DIR" && ! -L "$TURNS_DIR" ]] || return 0
  newest="$(ls -t "$JOURNAL_DIR/.help-turn" "$TURNS_DIR"/*/.help-turn 2>/dev/null | head -n 1)"
  [[ -n "$newest" && "$newest" != "$JOURNAL_DIR/.help-turn" && -f "$newest" && ! -L "$newest" ]] || return 0
  name="${newest%/.help-turn}"; name="${name##*/}"
  [[ -d "$TURNS_DIR/$name" && ! -L "$TURNS_DIR/$name" ]] || return 0
  scv_mp_session_key "$name"
}

_any_human() {  # 사람 메시지 표시가 있는 세션 폴더가 하나라도 있나 — 이 호스트의 매 턴 훅이 세션 id 를 준다는 증거
  local f
  [[ -d "$TURNS_DIR" && ! -L "$TURNS_DIR" ]] || return 1
  for f in "$TURNS_DIR"/*/.help-human; do [[ -f "$f" ]] && return 0; done
  return 1
}

# v0.65.0+ — 이 호출의 세션과 턴 상태 폴더.
#   --session 을 받은 호출: 그 세션(빈 값 · 형식 밖이면 공용). 단, 읽는 쪽(prompt · human 밖)에서 그 세션에 사람 메시지 표시가 없고
#     어느 세션에도 표시가 없으면 공용으로 간다 — 매 턴 훅에 세션 id 를 주지 않는 호스트는 이 기능 전과 같게.
#   --session 을 안 받은 호출(모델이 직접 부르는 명령 · 세션 id 를 안 주는 훅): 이번 턴 표가 가장 새로운 세션.
#   (v0.65.0+) --session 이 없으면 먼저 호스트 프로필 SCV_SESSION_ENV 가 이름 붙인 환경 변수(모델의 셸 명령에 호스트가 담는 세션 id)를
#     본다 — 그 세션 자리가 이미 있을 때만(한 저장소에 사람 세션이 여럿이어도 자기 자리로 간다). 판별 · 표시 같은 명령은 자리를 고르지 않는다.
SKEY=""
# 0.88.0+: SCV 원칙 싣기 — 매 턴 훅(prompt)이 부른다. 다시 쓴 요청 끝의 표식과 등록 출력의 전문을 여기로 옮겼다: 원칙은 답(output)에
# 대한 규칙이라 답 모양 안내와 같은 자리에 싣는다. 같은 맥락 안에서는 처음 한 번 전문, 그 뒤는 한 줄.
_harm_channel() {  # → choice | text | none. 읽기(호스트 프로필 · 환경)는 choice-gate.sh 가, 판단은 순수 함수가 한다.
  local t="" u=0
  if [[ -f "$SCRIPT_DIR/choice-gate.sh" ]]; then
    t="$(bash "$SCRIPT_DIR/choice-gate.sh" tool 2>/dev/null || true)"
    u="$(bash "$SCRIPT_DIR/choice-gate.sh" unattended 2>/dev/null || true)"
  fi
  if declare -F scv_show_real_channel >/dev/null 2>&1; then scv_show_real_channel "$t" "$u" human; else printf 'text'; fi
}
# @effect _lean
# 이유: 설정을 읽어 가벼운 루프(SCV_LEAN_LOOP, 기본 꺼짐)가 켜졌는지 본다
_lean() {
  declare -F scv_delegate_switch >/dev/null 2>&1 || source "$SCRIPT_DIR/lib/force-help.sh" 2>/dev/null || return 1
  [[ "$(scv_delegate_switch "$(_setting SCV_LEAN_LOOP)")" == "on" ]]   # 기본 꺼짐 — on 만 켠다(같은 규칙의 스위치를 다시 쓴다)
}

# @effect _principle_block
# 이유: 이 세션의 원칙 실음 표시 파일(.principle-seen)을 쓴다
_principle_block() {
  local psec pf="" pseen="" hl pw pwarn=0
  [[ "$(scv_mp_switch "$(_setting SCV_REWRITE_PRINCIPLE)")" == "on" ]] || return 0
  psec="$(scv_mp_principle_section "$(_principle_body)" "$(_setting SCV_LANG)")"
  [[ -n "$psec" ]] || return 0
  [[ -n "$TDIR" && -d "$TDIR" ]] && pf="$TDIR/.principle-seen"
  [[ -n "$pf" && -f "$pf" && ! -L "$pf" ]] && pseen="$(_first_line "$pf")"
  # 0.104.0+ — 판단 근거는 지문이 아니라 '이 맥락에 원칙 전문을 실었다'는 표시다(규칙 글의 0.97.1 과 같은 길, 계획
  # principle-once-context). 표시는 세션 시작 훅의 초기화(요약 · 비움 · 재개)만 지운다. 직전 답에 원칙 경고가 남았으면 전문.
  # 끄면(SCV_RULES_ONCE=off) 맥락 지문과 견준다 — 지문은 가이드 읽음 표시 때 생기고 세션 전환 · 요약 · 비움 · 재개 때 비워진다.
  if [[ "$(scv_mp_switch "$(_setting SCV_RULES_ONCE)")" == "on" ]]; then
    for pw in "$WARN_FILE" "$JOURNAL_DIR/.help-warn"; do
      [[ -s "$pw" && ! -L "$pw" ]] || continue
      [[ "$(scv_mp_warn_has_principle "$(head -c 4096 "$pw" 2>/dev/null)")" == "1" ]] && pwarn=1
    done
    if [[ "$(scv_mp_rules_show "$pseen" "$pseen" "$pwarn")" == "short" ]]; then
      echo "PRINCIPLE: (이 세션에 이미 실음 — 규칙 그대로, 대화가 요약 · 재개되면 전문을 다시 싣는다)"
      return 0
    fi
    [[ -n "$pf" && ! -L "$pf" ]] && printf 'ctx\n' > "$pf" 2>/dev/null
  else
    if [[ "$(scv_mp_principle_show "$pseen" "$NONCE")" == "short" ]]; then
      echo "PRINCIPLE: (이 세션에 이미 실음 — 규칙 그대로, 대화가 요약 · 재개되면 전문을 다시 싣는다)"
      return 0
    fi
    [[ -n "$pf" && -n "$NONCE" && ! -L "$pf" ]] && printf '%s\n' "$NONCE" > "$pf" 2>/dev/null
  fi
  echo "PRINCIPLE:"
  printf '%s\n' "$(scv_mp_principle_text "$psec")"
  # (2026-10-08+) 해로운 변경 줄 — 이번 실행의 확인 통로에 맞는 한 줄. 통로 판단은 실체 보여 주기와 같다(입구: choice-gate.sh).
  hl="$(scv_mp_harm_line "$psec" "$(_harm_channel)")"
  [[ -n "$hl" ]] && printf '%s\n' "$hl"
  return 0
}

case "$cmd" in
  kind|status) ;;
  *)
    if (( SESSION_SET )); then
      SKEY="$(scv_mp_session_key "$SESSION_ARG")"
      case "$cmd" in
        prompt|human|rules) ;;
        *) if [[ -n "$SKEY" && ! -f "$(scv_mp_turn_dir "$JOURNAL_DIR" "$SKEY")/.help-human" ]] && ! _any_human; then SKEY=""; fi ;;
      esac
    else
      _envname="${SCV_SESSION_ENV:-}"; _envkey=""
      if [[ "$_envname" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
        _envkey="$(scv_mp_session_key "${!_envname:-}")"
        [[ -n "$_envkey" && -d "$TURNS_DIR/$_envkey" && ! -L "$TURNS_DIR/$_envkey" ]] || _envkey=""
      fi
      if [[ -n "$_envkey" ]]; then SKEY="$_envkey"; else SKEY="$(_newest_key)"; fi
    fi ;;
esac
TDIR="$(scv_mp_turn_dir "$JOURNAL_DIR" "$SKEY")"
TOKEN_FILE="$TDIR/.help-turn"          # v0.62.0+: 매 턴 훅이 새로 쓰는 이번 턴 표 — 등록이 이 턴 것인지 가른다
AUTO_FILE="$TDIR/.help-turn-auto"      # v0.63.0+: 자동 입력 턴 표시 — 그 턴의 표(바뀌지 않은 지난 표) 한 줄
DONE_FILE="$TDIR/.help-turn-done"      # v0.63.0+: 끝난 턴의 표 — 종료 판정이 막지 않고 끝낸 턴(자동 태그가 있을 때만 씀)
REG_FILE="$TDIR/.help-rewrite"         # v0.62.0+: 이번 턴 등록(첫 줄 표\x1f모델\x1f차례(v0.65.0+), 다음 줄부터 제출)
TURN_FILE="$TDIR/.help-guide-turn"     # v0.60.0+: 이번 턴 가이드 결정(guide 가 쓰고 stop 이 지운다)
WARN_FILE="$TDIR/.help-warn"           # 다음 턴 경고(매 턴 훅이 싣고 지운다)
ANS_FILE="$TDIR/.help-answered"        # v0.65.0+: 선택 창 답 — "<표>\x1f<그때 마지막 등록의 차례>"
HUMAN_FILE="$TDIR/.help-human"         # v0.65.0+: 이 세션이 사람 메시지를 받았다(하위 세션에는 없다)
TRANS_FILE="$TDIR/.help-transcript"    # v0.65.0+: 이 세션의 대화 기록 경로(가이드 다시 읽기 판단)
EFFORT_ARG_FILE="$TDIR/.effort-arg"      # 0.89.0+: 도움말이 받은 이 세션의 effort 값(호스트가 값을 주지 않을 때만 쓴다)
EFFORT_PEND_FILE="$TDIR/.effort-pending"   # 0.89.2+: 이번 턴에 줄을 실은 조건 "<조건>\x1f<턴 표>" — 턴 끝 · 선택 창 답에서 물었는지 본다
EFFORT_ASKED_FILE="$JOURNAL_DIR/.effort-asked"  # 0.89.0+: 물은 조건들 "모델|지금 값|권장 값"(한 줄에 하나) — 프로젝트에서 같은 조건은 다시 묻지 않는다(새 세션도)
SCAN_FILE="$TDIR/.help-guide-scan"    # v0.65.0+: 대화 기록을 어디까지 읽었나 — "<경로>\x1f<바이트>\x1f<상태>\x1f3:<원문들의 지문>"(넷째 칸은 상태의 판 — 0.129.0+)
_fsize() { stat -c '%s' "$1" 2>/dev/null || stat -f '%z' "$1" 2>/dev/null || printf ''; }
# @effect _guide_sizes
# 이유: 가이드 폴더의 원문 파일 이름과 크기를 읽는다
_guide_sizes() {  # → 가이드 폴더의 원문들 "이름=바이트"(공백 구분). 이름은 글자 · 숫자 · 점 · 밑줄 · 붙임표만(그 밖은 뺀다).
  local f n z out=""
  [[ -n "$GUIDES_DIR" && -d "$GUIDES_DIR" ]] || return 0
  for f in "$GUIDES_DIR"/*.md; do
    [[ -f "$f" && ! -L "$f" ]] || continue
    n="${f##*/}"; [[ "$n" =~ ^[A-Za-z0-9._-]+$ ]] || continue
    z="$(_fsize "$f")"; [[ "$z" =~ ^[0-9]+$ ]] && (( z > 0 )) || continue
    out="${out:+$out }$n=$z"
  done
  printf '%s' "$out"
}
# @effect _guide_table
# 이유: 받은 원문 파일들을 읽는다
_guide_table() {  # <경로>… → 세는 줄마다 JSON 한 줄 ["이름",첫 칸,끝 칸,"줄 글"]. 25바이트보다 긴 줄만 센다(짧은 줄은 어느 글에나 있다) —
  # 그런 줄이 없는 파일은 빈 줄이 아닌 줄을 모두 센다. 앞뒤 공백은 떼고, 한 파일 안의 같은 줄은 한 번만 센다.
  # 칸: 글 50바이트마다 번호 하나 — 긴 줄이 짧은 줄보다 그만큼 더 세어진다(90% 는 줄의 수가 아니라 글의 양이다).
  local p files=()
  for p in "$@"; do
    [[ -n "$p" && -f "$p" && ! -L "$p" && "${p##*/}" =~ ^[A-Za-z0-9._-]+$ ]] || continue
    [[ "$p" == /* ]] || p="./$p"
    files+=( "$p" )
  done
  [[ ${#files[@]} -gt 0 ]] || return 0
  awk '{ n = FILENAME; sub(/^.*\//, "", n); print n "\t" $0 }' "${files[@]}" 2>/dev/null | jq -Rnc '
    [ inputs | index("\t") as $i | {n: .[:$i], t: (.[$i + 1:] | sub("^[ \t]+"; "") | sub("[ \t\r]+$"; ""))} | select(.t != "") ]
    | group_by(.n)[] | (map(select(.t | utf8bytelength > 25)) as $l | if ($l | length) > 0 then $l else . end)
    | reduce .[] as $x ({s: {}, o: []}; if .s[$x.t] then . else .s[$x.t] = true | .o += [$x] end)
    | reduce .o[] as $x ({k: 0, r: []}; ((($x.t | utf8bytelength) + 49) / 50 | floor) as $w | .r += [[$x.n, .k + 1, .k + $w, $x.t]] | .k += $w)
    | .r[]' 2>/dev/null
}
# @effect _guide_need
# 이유: 받은 원문 파일들을 읽는다(_guide_table)
_guide_need() {  # <경로>… → 그 파일들의 "이름=칸 수"(공백 구분) — 없는 파일 · 빈 경로는 뺀다
  _guide_table "$@" | awk -F'"' '!($2 in c) { o[++n] = $2 } { split($3, p, ","); c[$2] = p[3] } END { for (i = 1; i <= n; i++) printf "%s%s=%d", (i > 1 ? " " : ""), o[i], c[o[i]] }'
}
# @effect _guide_events
# 이유: 대화 기록의 한 부분과 가이드 원문을 읽는다
_guide_events() {  # <대화 기록> <시작 바이트> <끝 바이트> → 사건 줄들(scv_mp_guide_fold 가 접는다)과 마지막 줄의 길이("L<바이트>")
  # 1) awk: 경계 줄과, 원문의 줄이 하나라도 든 도구 결과 줄만 남긴다 — 큰 기록에서 JSON 으로 풀 줄을 수백 개로 줄이는 거르기다.
  #    줄 글은 JSON 안의 모양 그대로 견준다. 경계 표시도 JSON 키 그대로 찾는다(본문 글에 든 같은 글자는 따옴표가 이스케이프돼 맞지 않는다).
  # 2) jq: 남은 줄을 풀어 모델에게 간 결과 글만 원문과 다시 맞춘다 — 같은 줄에 딸린 사본(화면에 보일 전체 출력)은 세지 않는다.
  # 파일 읽기 도구가 붙이는 줄 번호("  12<탭>")는 떼고 견준다.
  local t="$1" from="$2" to="$3" tab
  tab="$(_guide_table "$GUIDES_DIR"/*.md)"; [[ -n "$tab" ]] || return 0
  { if (( from == 0 )); then head -c "$to" "$t"; else tail -c +"$((from + 1))" "$t" | head -c "$((to - from))"; fi; } 2>/dev/null \
    | LC_ALL=C awk '
        function known(x) {
          if (x in D) return 1
          L = length(x); if (L == 0 || L > most) return 0
          if (index(" 0123456789\\", substr(x, 1, 1))) { sub(/^[ ]*[0-9]+(\\t|→)/, "", x); sub(/^( |\\t)+/, "", x) }   # 뗄 것이 있는 줄만 — 글자 맞추기는 느리다
          else if (!index(" tr", substr(x, L, 1))) return 0
          sub(/( |\\t|\\r)+$/, "", x)
          return (x in D)
        }
        FNR == NR { s = $0; for (i = 0; i < 3; i++) s = substr(s, index(s, ",") + 1)
                    s = substr(s, 2, length(s) - 3); D[s] = 1
                    if (length(s) + 64 > most) most = length(s) + 64; next }
        { len = length($0) }
        substr($0, 1, 9) == "{\"type\":\"" && substr($0, 10, 5) != "user\"" && substr($0, 10, 7) != "system\"" { next }   # 종류가 맨 앞에 적힌 다른 줄(모델의 말 · 요청의 사본)
        index($0, "\"subtype\":\"compact_boundary\"") { print; next }
        index($0, "\"tool_use_id\":\"") && index($0, "\"type\":\"user\"") {
          n = split($0, A, /\\n/); hit = 0
          for (i = 1; i <= n && !hit; i++) {
            if (known(A[i])) hit = 1
            else if (index(A[i], "\":\"")) {   # 글의 첫 줄 · 마지막 줄은 JSON 의 다른 칸과 붙어 있다
              m = split(A[i], Q, /":"/)
              for (j = 1; j <= m && !hit; j++) { if (match(Q[j], /[^\\]"/)) Q[j] = substr(Q[j], 1, RSTART); hit = known(Q[j]) }
            }
          }
          if (hit) print
        }
        END { printf "{\"scvL\":%d}\n", len + 0 }' <(printf '%s\n' "$tab") - 2>/dev/null \
    | jq -Rnr --slurpfile G <(printf '%s\n' "$tab") '
        def bare: sub("^[ \t]+"; "") | sub("[ \t\r]+$"; "");
        def ranges: reduce .[] as $i ([]; if length > 0 and .[-1][1] == $i - 1 then .[-1][1] = $i else . + [[$i, $i]] end)
          | map(if .[0] == .[1] then "\(.[0])" else "\(.[0])-\(.[1])" end) | join("+");
        def ids: select(type == "string") | gsub("[^A-Za-z0-9._-]"; "");
        (reduce $G[] as $g ({}; .[$g[3]] += [$g[0:3]])) as $D
        | inputs | fromjson? | select(type == "object")
        | if .scvL? != null then "L\(.scvL)"
          elif .subtype? == "compact_boundary" then "B\u001f" + ([.compactMetadata.preservedMessages.uuids[]? | ids] | join("+"))
          elif .type? == "user" then ((.uuid? // "-") | ids) as $u
            | [ .message.content | if type == "array" then .[] else empty end | select(type == "object" and .type? == "tool_result") | .content
                | if type == "array" then (.[] | .text? // empty) elif type == "string" then . else empty end
                | split("\n")[] | ($D[.] // $D[bare] // $D[sub("^ *[0-9]+(\t|→)"; "") | bare] // empty)[] ]
            | group_by(.[0])[] | "O\u001f\($u)\u001f\(.[0][0])=\(map(range(.[1]; .[2] + 1)) | unique | ranges)"
          else empty end' 2>/dev/null
}
# @effect _guide_set
# 이유: 대화 기록과 지난 훑기 자리(.help-guide-scan)를 읽고, 새 훑기 자리와 상태를 그 파일에 쓴다
_guide_set() {  # <대화 기록> → 지금 문맥에 남아 있는, 가이드 원문 줄을 실은 메시지들의 상태(scv_mp_guide_fold) 또는 "N"(판단 못 함)
  # 기록은 덧붙기만 한다 — 지난번에 읽은 곳(SCAN_FILE)부터 새로 붙은 부분만 읽고 상태를 이어 접는다(끝부분 읽기는 큰 파일에서도
  # 수십 ms — 맥 기본 tail -c 는 건너뛰어 읽는다). 처음 · 파일이 바뀜 · 줄어듦 · 옛 판의 상태 · 바뀐 원문이면 처음부터. 덜 적힌 마지막 줄은 다음에 다시 읽는다.
  # 0.129.0+ — 읽음의 근거는 파일 이름이나 크기가 아니라 받은 글이다: 도구 결과의 줄을 원문의 줄과 맞춘다. 어떤 파일로 읽었든 같다.
  local t="$1" size cp co cs cv start=0 st="" lastb out len off sizes ver
  [[ -n "$t" && -f "$t" && -r "$t" ]] || { printf 'N'; return 0; }
  command -v jq >/dev/null 2>&1 || { printf 'N'; return 0; }
  size="$(_fsize "$t")"; [[ "$size" =~ ^[0-9]+$ ]] || { printf 'N'; return 0; }
  sizes="$(_guide_sizes)"; [[ -n "$sizes" ]] || { printf 'N'; return 0; }
  ver="$(cksum <<< "$sizes")"; ver="3:${ver%% *}"   # 상태의 칸 번호는 이 원문들의 것이다 — 원문이 바뀌면 다시 읽는다
  IFS=$'\x1f' read -r cp co cs cv <<< "$([[ -f "$SCAN_FILE" && ! -L "$SCAN_FILE" ]] && head -n 1 "$SCAN_FILE" 2>/dev/null)"
  if [[ "$cp" == "$t" && "$cv" == "$ver" && "$co" =~ ^[0-9]+$ ]] && (( co <= size )); then
    start=$co; st="$cs"
  else
    grep -m1 -qF '"type":"assistant"' "$t" 2>/dev/null || { printf 'N'; return 0; }   # 이 형식(줄마다 JSON 한 건)의 기록이 아니다
  fi
  if (( size > start )); then
    lastb="$(tail -c +"$size" "$t" 2>/dev/null | head -c 1 | od -An -tx1 2>/dev/null | tr -d ' \n')"
    out="$(_guide_events "$t" "$start" "$size")"
    len="$(printf '%s\n' "$out" | sed -n 's/^L\([0-9][0-9]*\)$/\1/p' | tail -n 1)"; [[ "$len" =~ ^[0-9]+$ ]] || len=0
    off=$size; [[ "$lastb" == "0a" ]] || off=$(( size - len ))
    (( off >= start )) || off=$start
    st="$(scv_mp_guide_fold "$st" "$out")"
    _put "$SCAN_FILE" "$(printf '%s\x1f%s\x1f%s\x1f%s' "$t" "$off" "$st" "$ver")"
  fi
  printf '%s' "$st"
}

ID="$(scv_mp_normalize_id "$MODEL_RAW")"
SWITCH="$(scv_mp_switch "$(_setting SCV_MODEL_PROMPTING)")"
MAX_AGE="$(_setting SCV_MODEL_PROMPTING_MAX_AGE_DAYS)"; [[ "$MAX_AGE" =~ ^[0-9]+$ ]] || MAX_AGE=90
# v0.62.0+: 후보를 앞에서부터 시도해 INDEX.tsv 가 있는 첫 폴더 — 벤더 코어에서 도는 훅도 래퍼 최상위 기준 값을 찾는다.
GUIDES_DIR=""
while IFS= read -r _c; do
  [[ -n "$_c" && -f "$_c/INDEX.tsv" && ! -L "$_c/INDEX.tsv" ]] && { GUIDES_DIR="$_c"; break; }   # 경로는 정규화하지 않는다(출력 글자 그대로)
done <<< "$(scv_mp_guides_candidates "$CORE_ROOT" "${SCV_PROMPTING_GUIDES:-}")"
[[ -n "$GUIDES_DIR" ]] || GUIDES_DIR="$(scv_mp_guides_dir "$CORE_ROOT" "${SCV_PROMPTING_GUIDES:-}")"
INDEX_FILE=""; INDEX=""
if [[ -n "$GUIDES_DIR" && -f "$GUIDES_DIR/INDEX.tsv" && ! -L "$GUIDES_DIR/INDEX.tsv" ]]; then
  INDEX_FILE="$GUIDES_DIR/INDEX.tsv"
  INDEX="$(head -c 65536 "$INDEX_FILE" 2>/dev/null)"
fi
# 지금 맥락 지문 — 세션 상태 표식의 nonce 필드. 컨텍스트가 바뀌면 비워진다(lib/help-state.sh 머리말 참조).
_ST="$(scv_hstate_parse "$(_first_line "$STATE_FILE")")"
NONCE="$(scv_hstate_nonce "$_ST")"; STATE_SESSION="${_ST%%$'\x1f'*}"
RECORD="$(scv_mp_read_parse "$(_first_line "$READ_FILE")")"
TODAY="${SCV_TODAY:-$(date +%Y-%m-%d 2>/dev/null)}"

# ---------------------------------------------------------------- 순수: 조회 → 결정 → 줄
ROW=""; [[ "$SWITCH" == "on" ]] && ROW="$(scv_mp_lookup "$ID" "$INDEX")"
KEY=""; MFILE=""; MDATE=""
[[ -n "$ROW" ]] && IFS=$'\t' read -r KEY MFILE MDATE <<< "$ROW"
MFILE_RAW="$MFILE"; MFILE="$(scv_mp_safe_name "$MFILE")"
COMMON="$(scv_mp_common "$INDEX")"; CFILE=""; CDATE=""
[[ -n "$COMMON" ]] && IFS=$'\t' read -r CFILE CDATE <<< "$COMMON"
CFILE="$(scv_mp_safe_name "$CFILE")"
# 0.89.0+: 권장 effort 요청 — 매 턴 훅(prompt)이 부른다. 래퍼가 가이드 폴더에 권장 표(EFFORT.tsv)를 실었고 이 세션의 effort 가
# 그 모델의 권장 값과 다르면, 선택 창으로 한 번 물으라는 줄을 싣는다. 지금 값은 호스트의 세션 기록(프로필 SCV_EFFORT_LOG_KEY 가
# 이름 붙인 키의 마지막 값 — 지난 턴의 값이라 세션의 첫 턴에는 없다)이 먼저, 없으면 도움말이 받은 값. 모르면 묻지 않는다.
# 사람이 없는 실행(확인 통로 none)에서는 묻지 않고, 물었다고 적지도 않는다. 판단은 순수 함수가 한다.
# 물은 조건은 프로젝트 자리(저널 폴더)에 남긴다 — "한 번"은 세션마다가 아니라 그 프로젝트에서 한 번이다.
# @effect _effort_block
# 이유: 권장 표 · 세션 기록 · 물은 조건 파일을 읽고, 물은 조건을 그 파일에 쓴다
_effort_block() {  # <모델 id(정규화)> <대화 기록 경로>
  local id="$1" tr="$2" sw table row now="" last v ch key
  sw="$(_setting SCV_EFFORT_RECOMMEND)"
  [[ "$(scv_mp_switch "$sw")" == "on" ]] || return 0
  [[ -n "$id" && "$id" != "none" && -n "$GUIDES_DIR" && -f "$GUIDES_DIR/EFFORT.tsv" && ! -L "$GUIDES_DIR/EFFORT.tsv" ]] || return 0
  table="$(head -c 65536 "$GUIDES_DIR/EFFORT.tsv" 2>/dev/null)"
  row="$(scv_mp_effort_row "$table" "$id")"; [[ -n "$row" ]] || return 0
  key="${SCV_EFFORT_LOG_KEY:-}"
  if [[ "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ && -n "$tr" && -f "$tr" && -r "$tr" ]]; then
    now="$(scv_mp_effort_from_log "$(tail -c 262144 "$tr" 2>/dev/null | LC_ALL=C grep -o "\"$key\":\"[a-z]*\"" 2>/dev/null | tail -n 1)" "$key")"
  fi
  [[ -n "$now" ]] || now="$(scv_mp_effort_word "$(_first_line "$EFFORT_ARG_FILE")")"
  # 물은 조건은 프로젝트 자리에 줄로 쌓는다 — 새 세션이 같은 조건으로 다시 묻지 않게. 권장 값으로 돌아오면 그 모델의 줄을 지운다
  # (다시 벗어나면 한 번 더 묻는다). 파일은 4KB 까지만 읽고, 줄은 50개까지만 둔다.
  local all="" keyline="$id|$now|${row%%$'\t'*}" keep=""
  [[ -f "$EFFORT_ASKED_FILE" && ! -L "$EFFORT_ASKED_FILE" ]] && all="$(head -c 4096 "$EFFORT_ASKED_FILE" 2>/dev/null)"
  last="$(scv_mp_effort_state_of "$all" "$keyline")"
  v="$(scv_mp_effort_verdict "$sw" "$now" "$row" "$last" "$id")"
  _drop "$EFFORT_PEND_FILE"
  case "$v" in
    same)
      if [[ $'\n'"$all" == *$'\n'"$id|"* ]]; then
        keep="$(printf '%s\n' "$all" | grep -v -F -- "$id|" || true)"
        if [[ -n "$keep" ]]; then _put "$EFFORT_ASKED_FILE" "$keep"; else _drop "$EFFORT_ASKED_FILE"; fi
      fi ;;
    ask)
      ch="$(_harm_channel)"; [[ "$ch" == "none" ]] && return 0
      # 처음과 끝만 묻는 방식에서는 effort 를 묻게 하지 않는다 — 일하는 중의 질문이 된다(계획 20261129-wookiya1364-one-shot-loop).
      if declare -F scv_ask_mode >/dev/null 2>&1 || source "$SCRIPT_DIR/lib/choices.sh" 2>/dev/null; then
        [[ "$(scv_ask_mode "$(_setting SCV_ASK_MODE)")" == "ends" ]] && return 0
      fi
      scv_mp_effort_block ask "$id" "$now" "$row" "$ch"; printf '\n'
      # 실은 것만 적는다(몇 번째인지) — '물었다'는 턴 끝 · 선택 창 답에서 실제로 물은 것을 본 뒤에 적는다(_effort_settle).
      _put "$EFFORT_ASKED_FILE" "$(scv_mp_effort_state_next "$all" "$keyline" shown)"
      _put "$EFFORT_PEND_FILE" "$(printf '%s\x1f%s' "$keyline" "${_tok:-}")" ;;
  esac
  return 0
}

# @effect _effort_settle
# 이유: 이번 턴에 실은 조건(.effort-pending)과 물은 조건 파일을 읽고, 실제로 물었으면 '물었다'로 올려 쓴다
_effort_settle() {  # <답 글> <선택 창 질문 글> — 물었으면 물은 조건 파일을 올리고 대기 표시를 지운다. 안 물었으면 그대로 둔다(다음 턴에 다시 실린다).
  local ans="$1" q="$2" pend key all now rec
  [[ -f "$EFFORT_PEND_FILE" && ! -L "$EFFORT_PEND_FILE" ]] || return 0
  pend="$(_first_line "$EFFORT_PEND_FILE")"; key="${pend%%$'\x1f'*}"
  [[ "$key" == *"|"*"|"* ]] || return 0
  rec="${key##*|}"; now="${key%|*}"; now="${now##*|}"
  [[ "$(scv_mp_effort_asked_in "$ans" "$q" "$now" "$rec")" == "1" ]] || return 0
  all=""; [[ -f "$EFFORT_ASKED_FILE" && ! -L "$EFFORT_ASKED_FILE" ]] && all="$(head -c 4096 "$EFFORT_ASKED_FILE" 2>/dev/null)"
  _put "$EFFORT_ASKED_FILE" "$(scv_mp_effort_state_next "$all" "$key" asked)"
  _drop "$EFFORT_PEND_FILE"
  return 0
}

_on() {  # 0.88.0+ — 다시 쓰기 · 등록 장치가 켜졌나: 스위치가 on 이고 이 호스트가 가이드 색인을 싣는다(예전 근거는 요구 항목 표 파일)
  [[ "$SWITCH" == "on" && "$(scv_mp_has_guides "$INDEX")" == "1" ]]
}
_token_new() { local n; n="$(head -c 4 /dev/urandom 2>/dev/null | od -An -tx1 2>/dev/null | tr -d ' \n')"; [[ "$n" =~ ^[0-9a-f]{8}$ ]] || n="$(printf '%04x%04x' "$RANDOM" "$RANDOM")"; printf '%s' "$n"; }
_last_model() { local m; m="$(_first_line "$LAST_FILE")"; m="${m//[[:space:]]/}"; [[ "$m" == "none" ]] && m=""; printf '%s' "$m"; }

# @effect _guide_paths
# 이유: 가이드 폴더에서 이 모델의 원문 · 공통 원문 · 발췌본이 있는지 본다
_guide_paths() {  # 부르는 쪽의 MISSING · MPATH · CPATH 를 채운다 — 이 모델이 읽을 원문 경로(없으면 빈 값)와 빠진 파일 이름
  local _h
  MISSING=""
  MPATH=""; CPATH=""
  if [[ -n "$ROW" && -z "$MFILE" ]]; then
    MISSING="${MFILE_RAW:-?} (not a plain file name)"   # 폴더 밖을 가리키는 색인 값은 읽히지 않는다
  elif [[ -n "$MFILE" ]]; then
    MPATH="$GUIDES_DIR/$MFILE"
    [[ -f "$MPATH" && ! -L "$MPATH" ]] || MISSING="$MFILE"
  fi
  if [[ -n "$CFILE" && -z "$MISSING" ]]; then
    CPATH="$GUIDES_DIR/$CFILE"
    [[ -f "$CPATH" && ! -L "$CPATH" ]] || CPATH=""   # 공통 원문이 없으면 모델 원문만
  fi
  # v0.83.0+: 원문 옆에 발췌본(excerpt-<원문>)이 평범한 파일로 있으면 그것을 읽게 한다 — 원문이 있을 때만, 링크는 무시.
  if [[ -n "$MPATH" && -z "$MISSING" ]]; then
    _h=0; [[ -f "$GUIDES_DIR/excerpt-$MFILE" && ! -L "$GUIDES_DIR/excerpt-$MFILE" ]] && _h=1
    MPATH="$GUIDES_DIR/$(scv_mp_read_name "$MFILE" "$_h")"
  fi
  if [[ -n "$CPATH" ]]; then
    _h=0; [[ -f "$GUIDES_DIR/excerpt-$CFILE" && ! -L "$GUIDES_DIR/excerpt-$CFILE" ]] && _h=1
    CPATH="$GUIDES_DIR/$(scv_mp_read_name "$CFILE" "$_h")"
  fi
}

# @effect _guide_unread
# 이유: 가이드 원문의 크기와 이 세션의 대화 기록을 읽는다(읽지 않은 것으로 나오면 0.5초 뒤 한 번 더 읽는다)
_guide_unread() {  # → 대화 기록으로 보아 아직 모델에게 가지 않은 원문 경로들(줄마다 하나). 판단 못 함 · 다 읽음 · 가이드 없음이면 빈 값.
  # 부르는 쪽이 _guide_paths 를 먼저 부른다(MPATH · CPATH). 결과 줄이 기록에 늦게 적히는 호스트를 위해 한 번 다시 본다.
  local need st miss n p try
  [[ "$SWITCH" == "on" && -z "$MISSING" && -n "$MPATH$CPATH" ]] || return 0
  need="$(_guide_need "$MPATH" "$CPATH")"; [[ -n "$need" ]] || return 0
  for try in 1 2; do
    st="$(_guide_set "$(_first_line "$TRANS_FILE")")"
    [[ "$st" == "N" ]] && return 0
    miss="$(scv_mp_guide_missing "$st" "$need")"
    [[ -n "$miss" ]] || return 0
    (( try == 1 )) && sleep 0.5 2>/dev/null
  done
  for n in $miss; do
    for p in "$MPATH" "$CPATH"; do [[ -n "$p" && "${p##*/}" == "$n" ]] && printf '%s\n' "$p"; done
  done
  return 0
}

# 가이드 판단 — 이 모델의 원문을 읽어야 하나(load · loaded · none). 도움말 스크립트(guide)와 등록(register)이 같이 쓴다.
#   guide    : GUIDE 줄을 모두 내고, 종료 훅이 결과로 판정할 이번 턴 기록(.help-guide-turn)을 쓴다.
#   register : 원문을 읽어야 할 때(load)만 같은 줄을 낸다 — 그 밖에는 등록 출력이 그대로다. 이번 턴 기록은 건드리지 않는다
#              (읽지 않은 채 턴이 끝나면 다음 턴의 매 턴 훅이 같은 안내를 다시 싣는다).
# 두 길 모두 마지막으로 본 모델(.help-guide-last)을 적는다 — 새 컨텍스트의 첫 턴에 매 턴 훅이 그 원문 경로를 싣는다.
# @effect _guide_run
# 이유: 가이드 폴더 · 읽음 기록 · 대화 기록을 읽고, 마지막으로 본 모델 · 이번 턴 기록 · effort 값 파일을 쓴다
_guide_run() {
  local mode="${1:-guide}" KEY="$KEY" MDATE="$MDATE" MISSING MPATH CPATH COMMON_ONLY RID HAVE DEC AGE REFRESH _h _r _e _tdec _detail _all _cmd _tl
  # 0.89.0+ — 받은 effort 값(모델이 --effort 로 넘긴 것)을 이 세션 자리에 적어 둔다(값 낱말일 때만). 출력은 바뀌지 않는다.
  if [[ -n "$EFFORT_ARG" ]]; then _e="$(scv_mp_effort_word "$EFFORT_ARG")"; [[ -n "$_e" ]] && _put "$EFFORT_ARG_FILE" "$_e"; fi
  if [[ -z "$INDEX_FILE" && -z "${SCV_PROMPTING_GUIDES:-}" && -z "$ID" ]]; then
    if [[ "$mode" == guide ]]; then echo "GUIDE: none"; fi
    return 0
  fi
  _guide_paths
  # 0.88.0+ — 색인에 이 모델의 행이 없어도 공통 원문이 있으면 그것만 읽게 한다(요구 항목 표가 없어져, 가이드 없는 모델이
  # 다시 쓸 근거가 공통 원문뿐이다). 읽음 기록에는 "<id>@common" 으로 남긴다 — 나중에 이 모델의 행이 생기면 다시 읽게.
  COMMON_ONLY=0; RID="$ID"
  if [[ -z "$ROW" && "$SWITCH" == "on" && -n "$ID" && -n "$CPATH" ]]; then
    COMMON_ONLY=1; RID="$ID@common"; KEY="$(scv_mp_common_key "$INDEX")"; MDATE="$CDATE"
  fi
  HAVE=0; [[ -n "$ROW" || "$COMMON_ONLY" == "1" ]] && HAVE=1
  DEC="$(scv_mp_decision "$HAVE" "$RECORD" "$NONCE" "$RID")"
  # v0.65.0+ — 이 세션의 대화 기록이 있으면 그것으로 정한다: 이 모델의 원문이 모델에게 갔고 지금 문맥에 남아 있으면 loaded
  # (0.111.0+ — 표시 명령이 아니라 읽은 증거. 0.129.0+ — 도구 결과에 든 원문의 줄이 원문 글의 90% 이상).
  # 재접속 · 이어받기 · 턴 수 · 규약 다시 읽기(지문이 바뀜)만으로는 다시 읽게 하지 않는다. 기록을 못 읽으면 위 판단 그대로.
  if [[ "$DEC" == "load" || "$DEC" == "loaded" ]]; then
    _tdec="$(scv_mp_guide_decide "$(_guide_set "$(_first_line "$TRANS_FILE")")" "$(_guide_need "$MPATH" "$CPATH")")"
    [[ -n "$_tdec" ]] && DEC="$_tdec"
  fi
  AGE="$(scv_mp_age_days "$MDATE" "$TODAY")"
  REFRESH=""; _r="$(scv_mp_safe_name "$(scv_mp_meta "$INDEX" refresh)")"; [[ -n "$_r" ]] && REFRESH="$GUIDES_DIR/$_r"
  if [[ "$mode" == guide || "$DEC" == "load" ]]; then scv_mp_guide_lines "$DEC" "$KEY" "$MPATH" "$CPATH" "$AGE" "$MAX_AGE" "$REFRESH" "$MISSING"; fi
  # v0.60.0+: 읽음 표시 명령을 절대 경로 그대로 준다 — 모델이 경로를 짓다 빠뜨리지 않게. 이번 턴 기록은
  # 종료 훅이 결과로 판정할 근거다(load · loaded 일 때만. none 이면 판정할 것이 없다).
  # v0.60.1+: load 이면 턴 기록 둘째 줄부터 지금 낸 GUIDE_FILE · GUIDE_MARK_CMD 줄을 그대로 담는다 — 멈춤 훅은 다른 실행
  # 위치(벤더 코어)에서 돌아 경로를 다시 계산하면 틀릴 수 있으니, 경고에는 help 가 실제로 낸 값을 싣는다.
  _detail=""; _all=""
  if [[ ( "$DEC" == "load" || "$DEC" == "loaded" ) && -z "$MISSING" && -n "$MPATH$CPATH" ]]; then
    _cmd="$(printf 'GUIDE_MARK_CMD: bash "%s" mark --model "%s"' "$SCRIPT_DIR/model-prompting.sh" "$ID")"
    _all=""; [[ -n "$MPATH" ]] && _all="GUIDE_FILE: $MPATH"
    [[ -n "$CPATH" ]] && _all="${_all:+$_all$'\n'}GUIDE_FILE: $CPATH"
    _all="$_all"$'\n'"$_cmd"
    if [[ "$DEC" == "load" ]]; then printf '%s\n' "$_cmd"; _detail="$_all"; fi
  fi
  # v0.61.0+: 마지막으로 본 모델 — 새 컨텍스트의 첫 턴에 매 턴 훅이 싣는다(prompt). 가이드가 없는 모델이면 none.
  if [[ -n "$_all" ]]; then
    _put "$LAST_FILE" "$ID"$'\n'"$_all"
  elif [[ -z "$ROW" && "$COMMON_ONLY" != "1" && -n "$ID" && "$SWITCH" == "on" ]]; then
    _put "$LAST_FILE" "none"
  fi
  if [[ "$mode" != guide ]]; then return 0; fi
  if [[ "$DEC" == "load" || "$DEC" == "loaded" ]] && [[ -z "$MISSING" ]]; then
    _tl="$(printf '%s\x1f%s\x1f%s\x1f%s' "$NONCE" "$ID" "$DEC" "$KEY")"
    [[ -n "$_detail" ]] && _tl="$_tl"$'\n'"$_detail"
    _put "$TURN_FILE" "$_tl"
  else
    _drop "$TURN_FILE"
  fi
  return 0
}

case "$cmd" in
  guide)
    _guide_run guide
    ;;
  mark)
    # 색인에 있는 모델만 기록한다 — 모르는 모델을 "읽음" 으로 적으면 나중에 색인이 생겨도 load 가 안 뜬다.
    # 0.88.0+ — 행이 없는 모델도 공통 원문이 있으면 "<id>@common" 으로 기록한다(행이 생기면 id 가 달라 다시 읽는다).
    MISSING=""; MPATH=""; CPATH=""; _guide_paths   # 이 모델이 읽을 원문 경로 — 아래에서 행을 바꾸기 전에 정한다
    if [[ -z "$ROW" && "$SWITCH" == "on" && -n "$ID" && -n "$CFILE" && -f "$GUIDES_DIR/$CFILE" && ! -L "$GUIDES_DIR/$CFILE" ]]; then
      ID="$ID@common"; KEY="$(scv_mp_common_key "$INDEX")"; ROW="common"
    fi
    [[ -n "$ROW" ]] || { echo "GUIDE_MARK: skipped (no guide for this model)"; exit 0; }
    # 0.111.0+ — 대화 기록으로 보아 원문이 모델에게 가지 않았으면 적지 않는다(읽었다는 말만으로는 읽음이 아니다).
    # 기록을 읽을 수 없는 호스트는 지금처럼 적는다.
    _un="$(_guide_unread)"
    if [[ -n "$_un" ]]; then scv_mp_guide_refuse_lines mark "$_un"; exit 0; fi
    mkdir -p "$JOURNAL_DIR" 2>/dev/null || exit 0
    # 맥락 지문이 아직 없으면(새 세션 · 요약 · 비움 · 재개 뒤의 첫 읽음 표시) 여기서 만든다 — 0.109.0 까지는 도움말 규약을 읽었다는
    # 표시가 만들었다. 못 만들면 빈 지문으로 적힌다: 빈 지문은 증거가 아니라서 다음에 다시 읽게 된다(안전한 쪽).
    if [[ -z "$NONCE" && -f "$SCRIPT_DIR/help-state.sh" ]]; then
      NONCE="$(bash "$SCRIPT_DIR/help-state.sh" ctx 2>/dev/null | head -n 1)"; [[ "$NONCE" =~ ^[0-9a-f]+$ ]] || NONCE=""
    fi
    [[ -L "$READ_FILE" ]] && exit 0
    tmp="$(mktemp "$READ_FILE.XXXXXX" 2>/dev/null)" || exit 0
    printf '%s\x1f%s\n' "$NONCE" "$ID" > "$tmp" 2>/dev/null && mv -f "$tmp" "$READ_FILE" 2>/dev/null || rm -f "$tmp" 2>/dev/null
    echo "GUIDE_MARK: $KEY"
    ;;
  status)
    echo "GUIDES_DIR: ${GUIDES_DIR:-(none — host profile has no SCV_PROMPTING_GUIDES)}"
    if [[ -n "$INDEX_FILE" ]]; then
      _n=0; while IFS=$'\t' read -r _m _rest || [[ -n "$_m" ]]; do [[ -z "$_m" || "$_m" == \#* || "$_m" == @* ]] || _n=$((_n + 1)); done <<< "$INDEX"
      echo "INDEX: $INDEX_FILE ($_n row(s))"
    else
      echo "INDEX: (none)"
    fi
    echo "SWITCH: $SWITCH · MAX_AGE_DAYS: $MAX_AGE"
    echo "READ: nonce=${RECORD%%$'\x1f'*} model=${RECORD#*$'\x1f'} (current nonce: ${NONCE:-none})"
    if [[ -n "$ID" ]]; then
      echo "MODEL: $ID -> ${KEY:-(no guide)}"
    fi
    ;;
  prompt)
    # v0.63.0+ — 자동 입력 턴: 표를 새로 쓰지 않고(직전 사람 턴의 등록이 그대로 유효), 지금 표를 자동 표시에 적고 끝낸다.
    # 표시는 지금 표의 턴이 이미 끝났을 때만 남긴다 — 사람 턴 도중에 알림이 끼어들면 그 사람 턴의 등록 · 인용 검사가
    # 꺼지지 않게(턴이 끝났는지는 종료 판정이 적은 끝난 턴 표로 안다).
    if (( AUTO_ARG )); then
      _t="$(_first_line "$TOKEN_FILE")"
      [[ -n "$_t" && "$(_first_line "$DONE_FILE")" == "$_t" ]] && _put "$AUTO_FILE" "$_t"
      exit 0
    fi
    _drop "$AUTO_FILE"
    # 읽음: 읽음 기록의 지문이 지금 지문과 같다(빈 지문은 증거가 아니다). 가이드 경고가 이미 예약돼 있으면 그것이 같은 내용을 싣는다.
    # 훅은 표식 갱신(세션 비교)보다 먼저 부른다 — 세션이 바뀌었으면 갱신이 지문을 비울 것이니 안 읽음으로 본다.
    # v0.65.0+ — 이번 턴 표를 먼저 쓴다: 대화 기록 읽기가 아무리 오래 걸려도(훅 시간 초과) 새 턴은 열린다(독립 검토).
    _tok=""; _haslist=0
    if _on; then _haslist=1; _tok="$(_token_new)"; _put "$TOKEN_FILE" "$_tok"; fi
    _rn="${RECORD%%$'\x1f'*}"; _read=0; [[ -n "$_rn" && "$_rn" == "$NONCE" ]] && _read=1
    [[ -n "$SESSION_ARG" && "$SESSION_ARG" != "$STATE_SESSION" ]] && _read=0
    _lm="$(_last_model)"
    _rec=""; [[ -f "$LAST_FILE" && ! -L "$LAST_FILE" ]] && _rec="$(head -c 4096 "$LAST_FILE" 2>/dev/null)"
    # 0.78.0+ — 기록의 경로를 지금 설치본 자리로(그 자리에 같은 이름의 원문이 다 있을 때만).
    if [[ -n "$_rec" && -n "$GUIDES_DIR" && -d "$GUIDES_DIR" ]]; then
      _reb="$(scv_mp_guide_rebase "$_rec" "$GUIDES_DIR" "$SCRIPT_DIR/model-prompting.sh")"; _okr=1
      while IFS= read -r _gl; do [[ "$_gl" == "GUIDE_FILE: "* && ! -f "${_gl#GUIDE_FILE: }" ]] && _okr=0; done <<< "$_reb"
      (( _okr )) && _rec="$_reb"
    fi
    # v0.65.0+ — 이 세션의 대화 기록이 있으면 그것으로 정한다(0.111.0+: 마지막 압축 경계 뒤에 지난 모델의 원문이 모델에게 갔나 —
    # 표시 명령이 아니라 읽은 증거). 재접속 · 이어받기 · 세션 표식 초기화만으로는 다시 읽게 하지 않는다. 기록을 못 읽으면 위 판단 그대로.
    if [[ -n "$_lm" ]]; then
      _tr="$TRANSCRIPT_ARG"; [[ -n "$_tr" ]] || _tr="$(_first_line "$TRANS_FILE")"
      _gp=(); while IFS= read -r _gl; do [[ "$_gl" == "GUIDE_FILE: "* ]] && _gp+=("${_gl#GUIDE_FILE: }"); done <<< "$_rec"
      case "$(scv_mp_guide_decide "$(_guide_set "$_tr")" "$(_guide_need ${_gp[@]+"${_gp[@]}"})")" in
        loaded) _read=1 ;;
        load) _read=0 ;;
      esac
    fi
    # 가이드 경고가 이미 예약돼 있으면 그것이 같은 내용을 싣는다 — 머리글이 같아도 원문 줄을 싣지 않는 경고(다시 쓴 요청을 보이지
    # 않음)는 예약으로 보지 않는다(0.111.0+: 그 경고가 가이드 안내를 가려 요약 뒤 한 턴이 안내 없이 돌았다).
    _warned=0
    for _wf in "$WARN_FILE" "$JOURNAL_DIR/.help-warn"; do   # v0.65.0+ — 매 턴 훅은 공용 자리에 남은 경고도 싣는다(그 훅 참조)
      [[ -f "$_wf" && ! -L "$_wf" ]] && [[ "$(scv_mp_warn_carries_guide "$(head -c 4096 "$_wf" 2>/dev/null)")" == "1" ]] && _warned=1
    done
    # v0.62.0+: 매 턴(모든 메시지) 새 표를 쓰고 다시 쓰기 · 등록 블록을 싣는다 — 가이드 색인이 있는 호스트에서만.
    if (( _haslist )) && _lean; then
      # 0.97.0+ 가벼운 루프(계획 lean-loop): 쓰기 거절(등록 전)을 풀 자리표시 등록을 둔다.
      # 진짜 등록은 종료 훅이 답 맨 위 인용으로 한다 — 모델은 등록 명령을 부르지 않는다.
      _put "$REG_FILE" "$(printf '%s\x1f%s\x1f%s' "$_tok" "$(scv_mp_normalize_id "${_lm%%$'\n'*}")" "$(_token_new)")"$'\n'"scope | - | (가벼운 루프 — 답 맨 위 인용으로 등록)"$'\n'"rewrite | - | (가벼운 루프 — 아직 인용 없음)"
      echo "[SCV 가벼운 루프] 등록 명령을 돌리지 않는다 — 훅이 한다. 이 턴 요청을 이 모델의 프롬프팅 가이드대로 다시 써 답 첫 줄에 '> **다시 쓴 요청**: …'으로 보여라(종료 훅이 그 인용을 등록한다). 대화 기록도 훅이 남긴다."
    elif (( _haslist )); then
      scv_mp_turn_block "$SWITCH" "$_tok" "$_lm" "$SCRIPT_DIR/model-prompting.sh" "$SKEY"
    fi
    scv_mp_first_turn_lines "$SWITCH" "$_read" "$_warned" "$_rec" "$SCRIPT_DIR/model-prompting.sh" "$_haslist"
    (( _haslist )) && (( ! NO_PRINCIPLE )) && _principle_block   # 기어 턴은 출력을 버린다 — 실었다고 적지 않게 건너뛴다
    if (( _haslist )); then
      _etr="$TRANSCRIPT_ARG"; [[ -n "$_etr" ]] || _etr="$(_first_line "$TRANS_FILE")"
      _effort_block "$(scv_mp_normalize_id "${_lm%%$'\n'*}")" "$_etr"
    fi
    ;;
  rules)
    # 0.96.0+ — 매 턴 규칙 글을 이 지문에 한 번만(계획 rules-once-no-caps). 매 턴 훅이 부른다 — full | short 한 단어.
    # 끄면(SCV_RULES_ONCE=off) 늘 full — 이 기능 전과 같다. 판단할 수 없으면(턴 폴더 · 지문 없음) full 이고 표시를 쓰지 않는다.
    if [[ "$(scv_mp_switch "$(_setting SCV_RULES_ONCE)")" != "on" ]]; then echo full; exit 0; fi
    # 세션의 첫 턴에는 턴 폴더가 아직 없다(이 훅 뒤에 prompt 가 만든다) — 먼저 만들어 둬야 첫 턴의 표시가 남는다.
    [[ -n "$TDIR" && ! -e "$TDIR" && ! -L "$(dirname "$TDIR")" ]] && mkdir -p "$TDIR" 2>/dev/null
    # 0.97.1+ — 판단 근거는 규약 지문이 아니라 '이 맥락에 규칙 전문을 실었다'는 표시(.rules-seen)다. 지문은 답 모양 어김(종료 훅의
    # 다시 읽기) · 대화 요약 · 재개 때 지워지고 모델이 규약 표시(help mark)를 해야 다시 생기는데, 실제 긴 세션에서 모델이 표시를
    # 건너뛰면 지문이 빈 채라 매 턴 전문이 실렸다(0.97.0 사람 턴 73 중 한 줄 3). 표시는 세션 시작 훅의 초기화(요약 · 비움 · 재개 — 규칙이 맥락에서 사라질 때)만 지운다.
    _rf=""; [[ -n "$TDIR" && -d "$TDIR" && ! -L "$TDIR" ]] && _rf="$TDIR/.rules-seen"
    _rseen=""; [[ -n "$_rf" && -s "$_rf" && ! -L "$_rf" ]] && _rseen="ctx"
    # 직전 답이 규칙을 어긴 경고가 있으면 전문 — 가이드 원문 읽기 안내만 남은 경고는 규칙 어김이 아니라 세지 않는다.
    _rwarn=0
    for _rw in "$WARN_FILE" "$JOURNAL_DIR/.help-warn"; do
      [[ -s "$_rw" && ! -L "$_rw" ]] || continue
      _rwt="$(head -c 4096 "$_rw" 2>/dev/null)"
      # 낱말 알림 줄(계획 20261125-wookiya1364-words)은 규칙 어김으로 세지 않는다 — 그 한 줄이 할 말을 다 하고, 글자만 같은 말에 뜬 알림이 규칙 전문을 다시 싣게 하지 않는다.
      declare -F scv_words_note_drop >/dev/null 2>&1 && _rwt="$(scv_words_note_drop "$_rwt")"
      _rwk="$(scv_mp_warn_keep "$_rwt")"
      [[ "${_rwt//[[:space:]]/}" == "${_rwk//[[:space:]]/}" ]] || _rwarn=1
    done
    _rm="$(scv_mp_rules_show "$_rseen" "$_rseen" "$_rwarn")"
    [[ "$_rm" == "full" && -n "$_rf" && ! -L "$_rf" ]] && printf 'ctx\n' > "$_rf" 2>/dev/null
    echo "$_rm"; exit 0 ;;
  human)
    # v0.65.0+ — 사람 입력(매 턴 훅이 자동 입력 밖의 모든 입력에 부른다): 자동 턴 표시를 지우고(이 기능 전에는 훅이 직접 지웠다),
    # 세션이 있으면 사람 메시지를 받았다는 표시와 대화 기록 경로를 남긴다 — 하위 세션(사람 메시지를 받지 않은 팀원 · 하위 에이전트)을
    # 가르는 근거. 두 주 넘게 손대지 않은 세션 폴더는 지운다(세션마다 작은 파일 몇 개).
    _drop "$AUTO_FILE"
    [[ "$TDIR" != "$JOURNAL_DIR" ]] && _drop "$JOURNAL_DIR/.help-turn-auto"   # 공용 자리의 표시도(업그레이드 전 · 세션 id 없던 턴의 것)
    if [[ -n "$SKEY" ]]; then
      _put "$HUMAN_FILE" "$(date -Iseconds 2>/dev/null || date +%Y-%m-%dT%H:%M:%S)"
      [[ -n "$TRANSCRIPT_ARG" ]] && _put "$TRANS_FILE" "$TRANSCRIPT_ARG"
      [[ -d "$TURNS_DIR" && ! -L "$TURNS_DIR" ]] \
        && find "$TURNS_DIR" -mindepth 1 -maxdepth 1 -type d -mtime +14 -exec rm -rf {} + 2>/dev/null
    fi
    echo "TURN_DIR: $TDIR"   # 매 턴 훅이 이 세션의 경고를 이 자리에서 싣는다(모델에게는 보이지 않는 값)
    ;;
  session)
    # v0.65.0+ — 종료 · 시작 훅이 이 세션의 자리를 묻는다. HUMAN 0 = 세션 id 를 받았는데 그 세션이 사람 메시지를 받은 적이 없다
    # (하위 세션) — 종료 훅은 그 세션에서 등록 · 원칙 · 선택지 검사와 답 모양 검사를 하지 않는다. 세션을 모르면 1(이 기능 전과 같다).
    _h=1; if (( SESSION_SET )) && [[ -n "$SKEY" && ! -f "$HUMAN_FILE" ]]; then _h=0; fi
    echo "TURN_DIR: $TDIR"
    echo "HUMAN: $_h"
    ;;
  effort-seen)
    # 0.89.2+ — 선택 창 답 훅이 그 질문 글을 표준 입력으로 넘긴다: 이번 턴에 실은 effort 줄을 선택 창으로 물었으면 '물었다'로 올린다.
    _effort_settle "" "$(head -c 8192 2>/dev/null || true)"
    ;;
  answered)
    # v0.65.0+ — 선택 창 답(래퍼의 답 신호 훅이 부른다). 이번 턴 표와 "그때 마지막 등록의 차례"를 적는다 — 쓰기 검사는 그 차례가
    # 지금 등록의 차례와 같으면(답 뒤에 다시 등록하지 않았으면) 편집을 거절한다. 하위 에이전트 · 표 없음 · 기능 꺼짐이면 아무것도 안 한다.
    _on && [[ -z "$AGENT_ARG" ]] || exit 0
    _tok="$(_first_line "$TOKEN_FILE")"; [[ -n "$_tok" ]] || exit 0
    _rt="$(_first_line "$REG_FILE")"; _seq=""
    [[ "${_rt%%$'\x1f'*}" == "$_tok" ]] && _seq="$(scv_mp_reg_seq "$_rt")"
    _put "$ANS_FILE" "$(printf '%s\x1f%s' "$_tok" "$_seq")"
    echo "ANSWERED: turn $_tok"
    ;;
  checklist)
    # 0.88.0+ — 요구 항목 표는 없다. 옛 안내문을 받은 세션이 불러도 깨지지 않게 지금 등록 모양만 알린다.
    _on || { echo "CHECKLIST: none (this host ships no prompting guides)"; exit 0; }
    echo "CHECKLIST: none (0.88.0+ — no requirement list; rewrite the request by this model's prompting guide)"
    _ss=""; [[ -n "$SKEY" ]] && _ss=" --session \"$SKEY\""
    echo "REGISTER: bash \"$SCRIPT_DIR/model-prompting.sh\" register --model \"${ID:-<id>}\"$_ss — stdin: scope | - | <what this turn changes>, then rewrite | - | <rewritten request>"
    ;;
  register)
    _rewrite_out() {  # <저장된 제출> — REWRITE 줄. 0.88.0+: 원칙 표식을 붙이지 않고 원칙 전문도 싣지 않는다(매 턴 훅이 싣는다).
      echo "REWRITE: $(scv_mp_register_rewrite "$1")"
    }
    if (( KEEP_ARG )); then
      # v0.65.0+ — 선택 창 답 뒤 범위가 그대로일 때의 한 줄 등록: 이번 턴 등록이 있고 그 뒤에 답이 왔을 때만. 제출(범위 칸 포함)은
      # 그대로 두고 차례만 새로 — 인용 판정의 기준도 직전 다시 쓴 요청 그대로다. 답이 없으면 불완전 등록으로 거절한다.
      _on || { echo "REGISTER: skipped (this host ships no prompting guides)"; exit 0; }
      _tok="$(_first_line "$TOKEN_FILE")"; _rt="$(_first_line "$REG_FILE")"
      if [[ -z "$_tok" || "$(scv_mp_write_gate "$_tok" "$_rt" "$(_first_line "$ANS_FILE")" 0 0)" != "answered" ]]; then
        echo "REGISTER: incomplete — --keep is only for a choice answer after this turn's registration; register the full submission (stdin: scope | - | <what this turn changes>, then rewrite | - | <rewritten request>)"
        exit 0
      fi
      _rm="${_rt#*$'\x1f'}"; _rm="${_rm%%$'\x1f'*}"
      _red="$(head -c 16384 "$REG_FILE" 2>/dev/null | tail -n +2)"
      _first="$(printf '%s\x1f%s\x1f%s' "$_tok" "$_rm" "$(_token_new)")"
      _put "$REG_FILE" "$_first"$'\n'"$_red"
      if [[ "$(_first_line "$REG_FILE")" != "$_first" ]]; then echo "REGISTER: failed — could not save the registration ($REG_FILE); tell the user"; exit 0; fi
      echo "REGISTERED: turn $_tok · model ${_rm:-?} · kept (scope unchanged after the answer)"
      _rewrite_out "$_red"
      exit 0
    fi
    # 0.78.0+: 프로젝트 밖(scv/ 없음)에서 부르면 이번 턴 표를 못 찾아 '턴 ?' 으로 엉뚱한 곳에 저장되고, 종료 훅이 답 뒤에 막아
    # 답이 두 번 나간다(2026-11-03 실측). 저장하지 않고 바로 알린다.
    if [[ -z "${SCV_JOURNAL_DIR:-}" && ! -d scv ]]; then
      echo "REGISTER: refused — no scv/ in $(pwd); run it from the project root so this turn is found"
      exit 0
    fi
    _on || { echo "REGISTER: skipped (this host ships no prompting guides)"; exit 0; }
    [[ -n "$ID" ]] || { echo "REGISTER: refused — pass --model <your exact model id>"; exit 0; }
    _sub="$(head -c 16384 2>/dev/null || true)"
    _sub="$(scv_mp_register_normalize "$_sub")"
    _prob="$(scv_mp_register_problems "$_sub")"
    if [[ -n "$_prob" ]]; then
      echo "REGISTER: incomplete — fix and run again:"
      printf '%s\n' "$_prob" | sed 's/^/  /'
      echo "FORMAT: scope | - | <what this turn changes; start with '변경 없음 — …' when no file changes>, then rewrite | - | <rewritten request>"
      exit 0
    fi
    # 0.107.0+ (계획 20261129-wookiya1364-one-shot-loop) — 파일을 바꾸는 턴의 두 줄: 요청에 없지만 하려던 일 · 가장 싼 확인과 예상 시간.
    # 적혀 있으면 판정한다: 보탠 일이 있으면 등록하지 않고, 검증 줄에 시간이 없으면 다시 적게 한다. 없어도 등록은 되고 한 줄로 알린다
    # (가벼운 루프의 훅 등록과 예전 두 줄 제출이 그대로 되게). 5분(SCV_VERIFY_QUICK_SECONDS)을 넘는 검증은 등록 뒤 한 줄로 알린다.
    _na="$(scv_mp_register_value "$_sub" not_asked)"; _vf="$(scv_mp_register_value "$_sub" verify)"; _vs=""
    if [[ -n "$_na" && "$(scv_mp_not_asked "$_na")" == "added" ]]; then
      echo "REGISTER: refused — not_asked names work the request did not ask for: $(printf '%s' "$_na" | head -c 200)"
      echo "  Do not do it. Register again with 'not_asked | - | 없음', and name it in the end report as not done — the person decides."
      exit 0
    fi
    if [[ -n "$_vf" ]]; then
      _vs="$(scv_mp_verify_seconds "$_vf")"
      if [[ -z "$_vs" ]]; then
        echo "REGISTER: incomplete — verify needs the expected time of the cheapest check (e.g. 'verify | - | 관련 시험 한 번 · 30초')"
        exit 0
      fi
    fi
    # 0.111.0+ — 대화 기록으로 보아 이 모델의 가이드 원문이 모델에게 가지 않았으면 등록하지 않는다: 가이드 없이 다시 쓴 요청을
    # 받아 주면 그 턴은 가이드 없이 돈다. 마지막으로 본 모델은 적어 둔다(다음 턴 시작 글이 같은 안내를 싣게).
    MISSING=""; MPATH=""; CPATH=""; _guide_paths
    _un="$(_guide_unread)"
    if [[ -n "$_un" ]]; then
      _guide_run register >/dev/null 2>&1
      scv_mp_guide_refuse_lines register "$_un"
      exit 0
    fi
    _tok="$(_first_line "$TOKEN_FILE")"
    _red="$_sub"; [[ -f "$SCRIPT_DIR/journal-append.sh" ]] && _red="$(printf '%s' "$_sub" | bash "$SCRIPT_DIR/journal-append.sh" --redact-only 2>/dev/null || printf '%s' "$_sub")"
    # v0.65.0+ — 첫 줄 셋째 칸은 등록마다 새로 생기는 차례 — 선택 창 답이 이 등록 뒤에 왔는지 가른다.
    _first="$(printf '%s\x1f%s\x1f%s' "$_tok" "$ID" "$(_token_new)")"
    _put "$REG_FILE" "$_first"$'\n'"$_red"
    # 저장을 다시 읽어 확인한다 — 못 남겼는데 "등록됨" 이라 하면 모델이 거절과 등록 사이를 맴돈다(독립 검토).
    if [[ "$(_first_line "$REG_FILE")" != "$_first" ]]; then echo "REGISTER: failed — could not save the registration ($REG_FILE); tell the user"; exit 0; fi
    echo "REGISTERED: turn ${_tok:-?} · model $ID"
    _rewrite_out "$_red"
    _vq="${SCV_VERIFY_QUICK_SECONDS:-300}"; [[ "$_vq" =~ ^[0-9]+$ ]] || _vq=300
    if [[ -n "$_vs" ]] && (( _vs > _vq )); then
      echo "LONG_VERIFY: the check you named takes about ${_vs}s (over ${_vq}s) — run a cheaper check that can fail first (one case before and after, one test); run the long one only after that passes, say its expected time before it starts, and not at all if the request did not call for it."
    fi
    if [[ -z "$(scv_mp_scope_forbid "$(scv_mp_register_value "$_sub" scope)" 2>/dev/null)" && ( -z "$_na" || -z "$_vf" ) ]]; then
      echo "NOTE: a turn that changes files also registers 'not_asked | - | <work you were about to add that the request did not ask for, or 없음>' and 'verify | - | <the cheapest check · its expected time>' — add them next time."
    fi
    # 이 모델의 가이드 원문을 이 컨텍스트에서 아직 읽지 않았으면 GUIDE 줄을 낸다(읽었으면 아무것도 더하지 않는다).
    _guide_run register
    ;;
  kind)
    # v0.63.0+ — 스위치와 무관하게 판별만 한다. 입력은 표준 입력의 프롬프트(64KB 까지).
    scv_mp_prompt_kind "$(head -c 65536 2>/dev/null || true)" "${SCV_AUTO_PROMPT_TAGS:-}" "${SCV_AUTO_PROMPT_PREFIX:-}" "${SCV_AUTO_PROMPT_SUFFIX:-}"; echo
    ;;
  gate)
    _on || exit 0
    _tok="$(_first_line "$TOKEN_FILE")"; [[ -n "$_tok" ]] || exit 0
    # v0.63.0+ — 자동 입력 턴(표시 = 지금 표)은 등록할 사람의 요청이 없으니 거절하지 않는다(직전 사람 턴이 등록 없이 끝났어도).
    [[ "$(_first_line "$AUTO_FILE")" == "$_tok" ]] && exit 0
    _rt="$(_first_line "$REG_FILE")"
    # v0.65.0+ — 답 뒤 재등록 · 범위 칸 금지(범위 칸만 본다 — 다른 칸의 문장은 판정하지 않는다).
    _hit=""; [[ "${_rt%%$'\x1f'*}" == "$_tok" ]] \
      && _hit="$(scv_mp_scope_forbid "$(scv_mp_register_value "$(head -c 16384 "$REG_FILE" 2>/dev/null | tail -n +2)" scope)")"
    _forbid=0; [[ -n "$_hit" ]] && _forbid=1
    _v="$(scv_mp_write_gate "$_tok" "$_rt" "$(_first_line "$ANS_FILE")" "$_forbid" "$CODE_ARG")"
    [[ "$_v" == "ok" ]] && exit 0
    # v0.65.0+ — 하위 에이전트(훅 입력의 에이전트 id)의 쓰기: 등록하지 않았다는 이유로는 막지 않는다(사람 메시지를 받은 것은 그
    # 에이전트가 아니다). 다만 이 세션의 마지막 등록이 낡았거나(답 뒤) 범위가 변경을 막으면, 맡긴 편집도 그 등록을 따른다 — 하위
    # 에이전트는 등록하지 않으니 리드에게 돌려보내라고 말한다.
    if [[ -n "$AGENT_ARG" ]]; then
      [[ "$_v" == "unregistered" ]] && exit 0
      # v0.124.0+ — 지휘 방식: 이 세션이 띄워 지금 도는 에이전트는 띄울 때 적힌 제 범위를 따른다(scripts/lead.sh scope). 범위가
      # 변경을 막지 않으면 이 세션의 등록이 낡았거나 '변경 없음'이어도 통과한다 — 사람이 딴 일로 말을 걸어도 에이전트는 서지 않는다.
      # 닫힌 에이전트 · 장부에 없는 에이전트 · 꺼진 설정이면 범위가 비어 지금까지의 판정 그대로다.
      _ls="$(bash "$SCRIPT_DIR/lead.sh" scope --session "$SESSION_ARG" --agent "$AGENT_ARG" 2>/dev/null || true)"
      [[ -n "$_ls" && -z "$(scv_mp_scope_forbid "$_ls")" ]] && exit 0
      scv_mp_gate_reason_sub "$_v" "$_hit"; echo; exit 0
    fi
    _lm=""; [[ "${_rt%%$'\x1f'*}" == "$_tok" ]] && { _lm="${_rt#*$'\x1f'}"; _lm="${_lm%%$'\x1f'*}"; }
    [[ -n "$_lm" ]] || _lm="$(_last_model)"
    scv_mp_gate_reason "$_v" "$_tok" "$SCRIPT_DIR/model-prompting.sh" "$_lm" "$SKEY" "$_hit"; echo
    ;;
  principle-gate)
    # v0.64.0+ — 답의 끝 메시지에 문제 표 · '생길 수 있는 문제' 칸이 있으면 막는다. 원칙이 실리는 곳(가이드 색인이 있고
    # 원칙 스위치가 켜짐)에서만 판정하고, 아니면 ok — 이 기능 전과 같다. 자동 알림 턴도 본다(턴 종류와 무관).
    # v0.65.0+ — 답 전체를 본다: '|' 나 '```' 가 든 줄만 먼저 고른다 — 판정이 보는 줄(표 줄 · 코드 블록 경계)을 모두 담는 더 넓은
    # 거름이라 결과는 같고(줄 앞 공백의 종류와 무관), 64KB 를 넘는 답의 한가운데 표도 잡는다(고른 줄은 128KB 까지).
    ANSWER="$(LC_ALL=C grep -E '[|]|```' 2>/dev/null | head -c 131072 || true)"
    _psw="$(scv_mp_switch "$(_setting SCV_REWRITE_PRINCIPLE)")"
    _on || _psw="off"
    _hit=0; [[ "$ANSWER" == *[![:space:]]* ]] && _hit="$(scv_mp_answer_has_problem_table "$ANSWER")"
    _pg="$(scv_mp_principle_gate "$_hit" "$_psw" "$ACTIVE_ARG")"
    echo "PRINCIPLE_GATE: $_pg"
    if [[ "$_pg" != "ok" ]]; then
      _why="$(scv_mp_principle_reason)"
      echo "PRINCIPLE_REASON: $_why"
      [[ "$_pg" == "warn" ]] && _warn_add "[SCV 가이드] 직전 턴: $_why"
    fi
    ;;
  stop)
    ANSWER="$(head -c 65536 2>/dev/null || true)"
    # 0.97.1+ — 규칙 글 판단은 지문을 보지 않는다(rules 참고). 0.97.0 이 남긴 턴 끝 표시가 있으면 지운다.
    [[ -n "$TDIR" && -f "$TDIR/.rules-full" && ! -L "$TDIR/.rules-full" ]] && rm -f "$TDIR/.rules-full" 2>/dev/null
    _effort_settle "$ANSWER" ""   # 0.89.2+ — 이번 턴에 effort 줄을 실었으면, 답에 그 질문이 있었는지 본다
    # v0.62.0+ — 매 턴 등록 판정: 이번 턴 표가 있고(매 턴 훅이 씀) 가이드 색인이 있을 때만. ok | block | warn.
    if _on; then
      _tok="$(_first_line "$TOKEN_FILE")"
      # v0.63.0+ — 자동 입력 턴(표시 = 지금 표)은 사람의 요청이 없으니 등록 · 인용을 판정하지 않는다.
      if [[ -n "$_tok" && "$(_first_line "$AUTO_FILE")" == "$_tok" ]]; then echo "STOP_GATE: auto"; _tok=""; fi
      # v0.65.0+ — 매 턴 훅을 거치지 않는 자동 입력(다른 세션이 보낸 메시지)이 이 턴을 열었고(종료 훅이 대화 기록에서 판별해 넘긴다)
      # 지난 사람 턴이 이미 끝났으면(끝난 턴 표 = 지금 표) 자동 턴과 같다. 사람 턴이 막힌 채 이어지는 중이면 지금처럼 판정한다.
      if [[ -n "$_tok" && "$OPENED_AUTO" == "1" && "$(_first_line "$DONE_FILE")" == "$_tok" ]]; then echo "STOP_GATE: auto"; _tok=""; fi
      # 0.97.0+ 가벼운 루프 — 답 맨 위 인용을 이번 턴 등록으로 적는다(모델이 등록 명령을 부르지 않는다). 인용이 없으면
      # 자리표시 등록만 남아 '인용을 보이지 않았다'로 판정된다.
      if [[ -n "$_tok" ]] && _lean; then
        _lq="$(scv_mp_quote_rewrite "${ANSWER%%$'\x1d'*}")"
        [[ -n "$_lq" ]] || _lq="$(scv_mp_quote_rewrite "${ANSWER#*$'\x1d'}")"
        if [[ -n "$_lq" ]]; then
          _lrt="$(_first_line "$REG_FILE")"
          [[ "${_lrt%%$'\x1f'*}" == "$_tok" ]] || _lrt="$(printf '%s\x1f%s\x1f%s' "$_tok" "$(scv_mp_normalize_id "$(_last_model)")" "$(_token_new)")"
          _lsub="$(printf 'scope | - | (가벼운 루프)\nrewrite | - | %s' "$_lq")"
          [[ -f "$SCRIPT_DIR/journal-append.sh" ]] && _lsub="$(printf '%s' "$_lsub" | bash "$SCRIPT_DIR/journal-append.sh" --redact-only 2>/dev/null || printf '%s' "$_lsub")"
          _put "$REG_FILE" "$_lrt"$'\n'"$_lsub"
        fi
      fi
      if [[ -n "$_tok" ]]; then
        _rt="$(_first_line "$REG_FILE")"; _reg=0; [[ "${_rt%%$'\x1f'*}" == "$_tok" ]] && _reg=1
        _rw=""; (( _reg )) && _rw="$(scv_mp_register_rewrite "$(head -c 16384 "$REG_FILE" 2>/dev/null | tail -n +2)")"
        _shown=""; [[ "$ANSWER" == *[![:space:]]* ]] && _shown="$(scv_mp_answer_shows_rewrite "$ANSWER" "$_rw")"
        # 0.76.0+ — 다시 쓴 요청 인용이 답 맨 위에 있나(등록한 턴만 판정한다 — 등록이 없으면 등록이 먼저다).
        _top=""; [[ "$ANSWER" == *[![:space:]]* ]] && _top="$(scv_mp_answer_rewrite_on_top "$ANSWER")"
        _sg="$(scv_mp_stop_gate "$_reg" "$_shown" "$ACTIVE_ARG" "$_top")"
        echo "STOP_GATE: $_sg"
        # v0.63.0+ — 막지 않으면 이 턴은 끝난다: 자동 입력 턴 표시의 근거(끝난 턴 표). 자동 태그가 없으면 쓰지 않는다(이전과 같은 파일들).
        [[ "$_sg" != "block" && "$SCV_AUTO_PROMPT_TAGS" == *[![:space:]]* ]] && _put "$DONE_FILE" "$_tok"
        if [[ "$_sg" != "ok" ]]; then
          _lm=""; (( _reg )) && { _lm="${_rt#*$'\x1f'}"; _lm="${_lm%%$'\x1f'*}"; }
          [[ -n "$_lm" ]] || _lm="$(_last_model)"
          _why="$(scv_mp_stop_reason "$_reg" "$_shown" "$_top" "$_tok" "$SCRIPT_DIR/model-prompting.sh" "$_lm" "$SKEY")"
          echo "STOP_REASON: [SCV 프롬프트] $_why"
          [[ "$_sg" == "warn" ]] && _warn_add "[SCV 가이드] 직전 턴: $_why"
        fi
        # 이 판정(stop)은 판정을 파일에 남기지 않는다 — 여기서 쓰는 것은(계속 중일 때만) 다음 턴 경고, 그리고(0.63.0+, 자동
        # 태그가 있을 때만) 끝난 턴 표뿐이다. 저널은 종료 훅이 쓰고, 이번 턴 전달 기록(.help-turn-gates, v0.64.2+)도 종료 훅
        # on-stop.sh 가 막을 때 쓴다.
        # 막을 때의 사유는 호스트가 대화 기록에 남긴다.
      fi
    fi
    # 이번 턴에 도움말 스크립트가 가이드를 내지 않았으면 원문 읽음 판정은 할 것이 없다.
    TURN="$(scv_mp_turn_parse "$(_first_line "$TURN_FILE")")"
    [[ -n "$TURN" ]] || { _drop "$TURN_FILE"; exit 0; }
    DETAIL="$(head -c 4096 "$TURN_FILE" 2>/dev/null | tail -n +2)"   # v0.60.1+: 그 턴에 낸 GUIDE_FILE · GUIDE_MARK_CMD 줄
    IFS=$'\x1f' read -r _tn TMODEL TDEC TKEY <<< "$TURN"
    WAS_READ="$(scv_mp_was_read "$TURN" "$RECORD" "$NONCE")"
    # 다시 쓴 요청이 기록됐나: 가장 최근에 바뀐 대화 파일이 이번 턴 기록보다 나중(같은 초 포함)에 바뀌었을 때만
    # 그 파일의 마지막 Turn 블록을 본다. 대화 폴더가 없거나 오래된 파일이면 "기록 안 됨" — 경고하지 않는 쪽.
    RECORDED=0; _cdir="${SCV_CONVERSATIONS_DIR:-scv/conversations}"; _best=""; _bm=0
    if [[ -d "$_cdir" ]]; then
      for _f in "$_cdir"/*.md; do
        [[ -f "$_f" && ! -L "$_f" ]] || continue
        _m="$(_mtime "$_f")"; [[ "$_m" =~ ^[0-9]+$ ]] || _m=0
        if (( _m >= _bm )); then _bm=$_m; _best="$_f"; fi
      done
      _tm="$(_mtime "$TURN_FILE")"; [[ "$_tm" =~ ^[0-9]+$ ]] || _tm=0
      if [[ -n "$_best" ]] && (( _bm >= _tm )); then
        _blk="$(tail -n 400 "$_best" 2>/dev/null | awk '/^## Turn /{b=""} {b=b $0 "\n"} END{printf "%s", b}')"
        RECORDED="$(scv_mp_rewrite_recorded "$_blk")"
      fi
    fi
    QUOTED=""; [[ "$ANSWER" == *[![:space:]]* ]] && QUOTED="$(scv_mp_answer_has_quote "$ANSWER")"
    VERDICT="$(scv_mp_turn_verdict "$TDEC" "$WAS_READ" "$RECORDED" "$QUOTED")"
    _drop "$TURN_FILE"
    if [[ -n "$VERDICT" ]] && _dir_ok "$TDIR"; then
      [[ -L "$WARN_FILE" ]] || scv_mp_warn_lines "$VERDICT" "$TKEY" "$DETAIL" >> "$WARN_FILE" 2>/dev/null
    fi
    _drift="$JOURNAL_DIR/.help-drift"; _now="$(date -Iseconds 2>/dev/null || date +%Y-%m-%dT%H:%M:%S)"
    _vs="$(printf '%s' "$VERDICT" | tr '\n' ',' | sed 's/,$//')"
    mkdir -p "$JOURNAL_DIR" 2>/dev/null && [[ ! -L "$_drift" ]] \
      && printf '%s guide=%s decision=%s read=%s recorded=%s quoted=%s verdict=%s\n' "$_now" "${TKEY:-?}" "$TDEC" "$WAS_READ" "$RECORDED" "${QUOTED:-?}" "${_vs:-ok}" >> "$_drift" 2>/dev/null
    echo "GUIDE_VERDICT: ${_vs:-ok}"
    ;;
  *) echo "usage: model-prompting.sh guide|mark|status|prompt|human|session|answered|checklist|register [--keep]|kind|gate|principle-gate|stop --model <id> [--session <id>]" >&2 ;;
esac
exit 0
