#!/usr/bin/env bash
# turn-record.sh — 턴 끝 훅이 대화 기록(scv/conversations/)을 쓰는 효과부. 판단은 lib/turn-record.sh.
# 계획 20261130-wookiya1364-help-rewrite-only 2단계 — 모델이 턴마다 손으로 쓰던 Turn 블록을 프로그램이 쓴다.
#
#   turn-record.sh write --dir <턴 폴더> [--session <세션>] [--transcript <대화 기록 파일>] [--auto 0|1]   (표준 입력: 마지막 답)
#   turn-record.sh stash --dir <턴 폴더>                         (표준 입력: 막힌 멈춤의 답 — 턴이 끝날 때 함께 적는다)
#   turn-record.sh adopt --session <세션> --source <clear|compact|resume|…> [--transcript <대화 기록 파일>]
#
# 재료(모두 이미 있는 것): 사용자 글 = 턴 검사가 턴 시작에 저장한 요청 글(<턴 폴더>/.turn-plan/req — 가리기를 거친 글),
#   다시 쓴 요청 = 이번 턴 등록(<턴 폴더>/.help-rewrite, 첫 줄의 턴 표가 .help-turn 과 같을 때만), 선택 답 = 턴 검사가 답마다
#   남긴 줄(<턴 폴더>/.help-rec-choices), 마지막 답 = 표준 입력(+ 막힌 멈춤에서 맡겨 둔 답 <턴 폴더>/.help-rec-answer).
# 쓰는 곳: ${SCV_CONVERSATIONS_DIR:-scv/conversations}/<날짜-시각>-<낱말>.md — 턴 블록은 가리기 필터(journal-append.sh --redact-only)를
#   거친 글만 덧붙인다. 필터가 실패하거나 파일에 쓰지 못하면 그 턴은 기록하지 않고, 저널에 한 줄과 다음 턴 알림(.help-rec-miss)을 남긴다.
# 세션과 파일의 짝: ${SCV_JOURNAL_DIR:-scv/journal}/.help-rec-sessions — "세션<TAB>파일 이름<TAB>적은 때(초)" 줄을 덧붙이기만 한다.
#   비운 뒤(새 세션 번호)에는 호스트가 대화 기록 머리에 적는 앞 세션 번호(derived-from)로 앞 세션의 파일을 잇는다. 그 줄이 없는
#   호스트는 세션 시작 훅이 남긴 "@clear" 표시로 가장 최근 파일(6시간 안)을 잇는다. 요약 · 다시 열기는 세션 번호가 그대로다.
# 어떤 실패도 exit 0 — 이 스크립트는 세션을 막지 않는다.
set -u

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" 2>/dev/null && pwd )" || exit 0
# shellcheck source=lib/turn-record.sh
source "$SCRIPT_DIR/lib/turn-record.sh" 2>/dev/null || exit 0
# shellcheck source=lib/model-prompting.sh
source "$SCRIPT_DIR/lib/model-prompting.sh" 2>/dev/null || true   # scv_mp_session_key · scv_mp_register_rewrite · scv_mp_prompt_kind
# shellcheck source=lib/turn-check.sh
source "$SCRIPT_DIR/lib/turn-check.sh" 2>/dev/null || true        # scv_tc_strip_attach
# shellcheck source=lib/settings.sh
source "$SCRIPT_DIR/lib/settings.sh" 2>/dev/null || true
# shellcheck source=lib/host-profile.sh
source "$SCRIPT_DIR/lib/host-profile.sh" 2>/dev/null || true

JDIR="${SCV_JOURNAL_DIR:-scv/journal}"
CDIR="${SCV_CONVERSATIONS_DIR:-scv/conversations}"
TABLE="$JDIR/.help-rec-sessions"
REDACT="$SCRIPT_DIR/journal-append.sh"
LIMIT=65536   # 답 글의 한도(바이트) — 넘으면 자르고 잘림 표시 한 줄을 붙인다

CMD="${1:-}"; shift || true
DIR=""; SID=""; TRANSCRIPT=""; AUTO=0; SOURCE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dir) DIR="${2:-}"; shift 2 || shift ;;
    --session) SID="${2:-}"; shift 2 || shift ;;
    --transcript) TRANSCRIPT="${2:-}"; shift 2 || shift ;;
    --auto) AUTO="${2:-0}"; shift 2 || shift ;;
    --source) SOURCE="${2:-}"; shift 2 || shift ;;
    *) shift ;;
  esac
done
[[ -n "$DIR" ]] || DIR="$JDIR"

# @effect first_line
# 이유: 파일의 첫 줄을 읽는다(연결이면 읽지 않는다)
first_line() { [[ -f "$1" && ! -L "$1" ]] && head -c 4096 "$1" 2>/dev/null | head -n 1 || printf ''; }

# @effect dir_ok
# 이유: 턴 폴더가 쓸 수 있는 자리인지 파일 시스템에서 본다 — 저널 폴더 자신이거나, 연결이 아닌 세션 폴더
dir_ok() {
  [[ -n "$DIR" && -d "$DIR" ]] || return 1
  [[ "$DIR" == "$JDIR" ]] && return 0
  [[ ! -L "$JDIR/.help-turns" && ! -L "$DIR" ]]
}

# @effect redact
# 이유: 표준 입력을 가리기 필터(journal-append.sh --redact-only)에 넘긴다 — 필터가 없거나 실패하면 아무것도 내지 않고 실패로 끝난다
redact() {
  local out
  [[ -f "$REDACT" ]] || return 1
  out="$(bash "$REDACT" --redact-only 2>/dev/null)" || return 1
  printf '%s' "$out"
}

# @effect setting
# 이유: 설정 파일에서 값 하나를 읽는다(따옴표 · 빈칸을 걷고 소문자로)
setting() {
  declare -F settings_get >/dev/null 2>&1 || return 0
  settings_get "$1" 2>/dev/null | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]' || true
}

# @effect lang
# 이유: 설정 파일에서 언어를 읽는다
lang() { setting SCV_LANG; }

# @effect session_key
# 이유: 세션 번호를 표에 쓸 이름으로 바꾼다(없거나 안전하지 않으면 "-") — 판단은 순수 함수가 하고 여기는 그 함수가 없을 때의 값만 정한다
session_key() {
  local k=""
  declare -F scv_mp_session_key >/dev/null 2>&1 && k="$(scv_mp_session_key "$SID")"
  printf '%s' "${k:--}"
}

# @effect table_live
# 이유: 세션-파일 표의 끝 400줄을 읽어, 파일이 아직 기록 폴더에 있는 줄과 비운 뒤 표시 줄만 낸다
table_live() {
  local s f t seen_ok=" " seen_no=" "
  [[ -f "$TABLE" && ! -L "$TABLE" ]] || return 0
  while IFS=$'\t' read -r s f t; do
    [[ -n "$s" && -n "$f" ]] || continue
    if [[ "$f" == "@clear" ]]; then printf '%s\t%s\t%s\n' "$s" "$f" "$t"; continue; fi
    [[ "$f" != */* && "$f" == *.md ]] || continue
    case "$seen_ok" in *" $f "*) printf '%s\t%s\t%s\n' "$s" "$f" "$t"; continue ;; esac
    case "$seen_no" in *" $f "*) continue ;; esac
    if [[ -f "$CDIR/$f" && ! -L "$CDIR/$f" ]]; then seen_ok+="$f "; printf '%s\t%s\t%s\n' "$s" "$f" "$t"
    else seen_no+="$f "; fi
  done < <(tail -n 400 "$TABLE" 2>/dev/null)
  return 0
}

# @effect table_add
# 이유: 세션-파일 표에 한 줄을 덧붙이고, 400줄을 넘으면 끝 200줄만 남긴다
table_add() {
  local n tmp
  mkdir -p "$JDIR" 2>/dev/null || return 0
  [[ ! -L "$TABLE" ]] || return 0
  printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$TABLE" 2>/dev/null || return 0
  n="$(wc -l < "$TABLE" 2>/dev/null | tr -d '[:space:]')"
  if [[ "$n" =~ ^[0-9]+$ ]] && (( n > 400 )); then
    tmp="$(mktemp "$TABLE.XXXXXX" 2>/dev/null)" || return 0
    tail -n 200 "$TABLE" > "$tmp" 2>/dev/null && mv -f "$tmp" "$TABLE" 2>/dev/null || rm -f "$tmp" 2>/dev/null
  fi
  return 0
}

# @effect parents
# 이유: 대화 기록 파일의 머리 40줄에서 이 세션이 이어받은 앞 세션 번호들을 읽는다(호스트가 비운 뒤에 적는 derived-from 줄)
parents() {
  [[ -n "$TRANSCRIPT" && -f "$TRANSCRIPT" && -r "$TRANSCRIPT" ]] || return 0
  command -v jq >/dev/null 2>&1 || return 0
  head -n 40 "$TRANSCRIPT" 2>/dev/null | LC_ALL=C grep -F '"derived-from"' 2>/dev/null \
    | jq -Rr 'fromjson? | select(.type? == "derived-from") | .sessions[]? | (.id? // empty) | strings' 2>/dev/null | head -n 8 | tr '\n' ' '
  return 0
}

# @effect user_text
# 이유: 이 턴의 사용자 글을 읽는다 — 턴 검사가 저장한 요청 글(이미 기록한 턴의 것이면 빈 글), 턴 검사를 끈 프로젝트는 대화 기록에서 이 턴을 연 글
# 턴 검사의 턴 번호(.turn-plan/id)는 사람의 말이 새 턴을 열 때만 바뀐다 — 기록한 번호(.help-rec-done)와 같으면 그 뒤로 사람의 말이
# 없었다(자동 알림 턴). 번호가 없으면(턴 검사를 끔) 훅이 넘긴 자동 입력 표시와 대화 기록의 이 턴을 연 글로 가린다.
user_text() {
  local s="$DIR/.turn-plan" id p=""
  id="$(first_line "$s/id")"
  # 턴 검사를 끈 프로젝트에서는 턴 번호가 더는 바뀌지 않는다(꺼지기 전의 번호가 남아 있을 수 있다) — 번호를 보지 않는다.
  [[ "$(setting SCV_TURN_PLAN_CHECK)" == off ]] && id=""
  if [[ -n "$id" ]]; then
    [[ "$id" == "$(first_line "$DIR/.help-rec-done")" ]] && return 0
    # 이 기능 전에 끝난 턴의 요청 글이 남아 있을 수 있다 — 기록한 번호가 아직 없고 자동 입력 턴이면 그 글을 쓰지 않는다.
    [[ "$AUTO" == 1 && ! -e "$DIR/.help-rec-done" ]] && return 0
    [[ -f "$s/req" && ! -L "$s/req" ]] && head -c 4096 "$s/req" 2>/dev/null
    return 0
  fi
  [[ "$AUTO" != 1 ]] || return 0
  [[ -n "$TRANSCRIPT" && -f "$TRANSCRIPT" && -f "$SCRIPT_DIR/lib/turn-stream.sh" ]] || return 0
  command -v jq >/dev/null 2>&1 || return 0
  # shellcheck source=lib/turn-stream.sh
  source "$SCRIPT_DIR/lib/turn-stream.sh" 2>/dev/null || return 0
  p="$(_scv_turn_prompt_wide 2>/dev/null || true)"
  [[ "$p" == *[![:space:]]* ]] || return 0
  if declare -F scv_mp_prompt_kind >/dev/null 2>&1 \
     && [[ "$(scv_mp_prompt_kind "$p" "${SCV_AUTO_PROMPT_TAGS:-}" "${SCV_AUTO_PROMPT_PREFIX:-}" "${SCV_AUTO_PROMPT_SUFFIX:-}")" == auto ]]; then return 0; fi
  declare -F scv_tc_strip_attach >/dev/null 2>&1 && p="$(scv_tc_strip_attach "$p")"
  printf '%s' "$p"
}

# @effect rewrite_text
# 이유: 이번 턴에 등록한 다시 쓴 요청을 등록 파일에서 읽는다 — 등록의 턴 표가 이번 턴 표와 다르면 빈 글
rewrite_text() {
  local tok reg
  declare -F scv_mp_register_rewrite >/dev/null 2>&1 || return 0
  tok="$(first_line "$DIR/.help-turn")"; reg="$(first_line "$DIR/.help-rewrite")"
  [[ -n "$tok" && "${reg%%$'\x1f'*}" == "$tok" ]] || return 0
  scv_mp_register_rewrite "$(head -c 16384 "$DIR/.help-rewrite" 2>/dev/null | tail -n +2)"
}

# @effect answer_text
# 이유: 표준 입력의 마지막 답을 읽고, 막힌 멈춤에서 맡겨 둔 답(.help-rec-answer)이 있으면 그 뒤에 잇는다
answer_text() {
  local last held=""
  last="$(head -c 1048576 2>/dev/null || true)"
  [[ -f "$DIR/.help-rec-answer" && ! -L "$DIR/.help-rec-answer" ]] && held="$(head -c 262144 "$DIR/.help-rec-answer" 2>/dev/null)"
  if [[ "$held" != *[![:space:]]* ]]; then printf '%s' "$last"
  elif [[ "$last" != *[![:space:]]* || "$held" == *"$last" ]]; then printf '%s' "$held"
  else printf '%s\n\n%s' "$held" "$last"; fi
}

# @effect turn_done
# 이유: 이 턴의 재료를 치운다 — 기록한 턴 번호를 적고, 맡겨 둔 답과 선택 답 줄을 지운다(기록에 실패한 턴도 끝난 턴이다)
turn_done() {
  local id f
  dir_ok || return 0
  id="$(first_line "$DIR/.turn-plan/id")"
  [[ -n "$id" && ! -L "$DIR/.help-rec-done" ]] && printf '%s\n' "$id" > "$DIR/.help-rec-done" 2>/dev/null
  for f in "$DIR/.help-rec-answer" "$DIR/.help-rec-choices"; do
    [[ -f "$f" && ! -L "$f" ]] && rm -f "$f" 2>/dev/null
  done
  return 0
}

# @effect miss
# 이유: 기록하지 못한 턴을 알린다 — 다음 턴 훅이 한 번 싣는 알림 파일(.help-rec-miss)과 저널 한 줄(저널에 못 쓰면 기록 폴더의 숨김 기록)을 쓴다
miss() {
  local why="$1" note where="$JDIR" line lg
  lg="$(lang)"
  note="$(scv_rec_miss_line "$why" "$lg" next)"
  dir_ok && where="$DIR"
  if mkdir -p "$where" 2>/dev/null && [[ ! -L "$where/.help-rec-miss" ]]; then
    printf '%s\n' "$note" > "$where/.help-rec-miss" 2>/dev/null || true
  fi
  line="$(scv_rec_miss_line "$why" "$lg" journal)"
  if ! { [[ -f "$REDACT" ]] && bash "$REDACT" --speaker scv "$line" >/dev/null 2>&1; }; then
    mkdir -p "$JDIR" 2>/dev/null && [[ ! -L "$JDIR/.turn-record.log" ]] \
      && printf '%s %s\n' "$(date +%Y-%m-%dT%H:%M:%S)" "$line" >> "$JDIR/.turn-record.log" 2>/dev/null
  fi
  return 0
}

# @effect write_turn
# 이유: 이 턴의 재료를 읽어 턴 블록을 만들고, 가리기 필터를 거쳐 세션의 기록 파일에 덧붙인 뒤 세션-파일 표를 고친다
write_turn() {
  local answer user rewrite choices="" kind key now stamp when table pick name new slug num block text red file tailtext lg
  answer="$(answer_text)"
  user="$(user_text)"
  # 이 턴에 사람의 글이 있으면 자동 알림 턴이 아니다(일하는 도중에 다른 세션의 메시지가 끼어든 턴).
  [[ "$user" == *[![:space:]]* ]] && AUTO=0
  rewrite=""; [[ "$user" != *[![:space:]]* ]] || rewrite="$(rewrite_text)"
  kind="$(scv_rec_turn_kind "$user" "$AUTO" "$rewrite")"
  # 일반 대화를 SCV 로 다루지 않는 프로젝트(SCV_ALWAYS_ON=off)는 사용자가 SCV 액션을 친 턴만 적는다 — 이 기능 전과 같다.
  if [[ "$(scv_rec_wanted "$(setting SCV_ALWAYS_ON)" "$user" "${SCV_ACTION_TEMPLATE%%\{action\}*}")" != 1 ]]; then turn_done; return 0; fi
  # 사용자 글도 답도 없는 멈춤(자동 알림에 아무 말도 하지 않은 턴)은 적을 것이 없다.
  if [[ "$kind" == auto && "$answer" != *[![:space:]]* ]]; then turn_done; return 0; fi
  [[ -f "$DIR/.help-rec-choices" && ! -L "$DIR/.help-rec-choices" ]] && choices="$(head -c 16384 "$DIR/.help-rec-choices" 2>/dev/null)"
  lg="$(lang)"
  key="$(session_key)"
  now="$(date +%s 2>/dev/null || printf '0')"; stamp="$(date +%Y%m%d-%H%M%S 2>/dev/null)"
  when="$(scv_rec_when "$(date +%Y-%m-%dT%H:%M:%S%z 2>/dev/null)")"
  table="$(table_live)"
  pick="$(scv_rec_file_pick "$key" "$table" "$(parents)" "$now" "$stamp" "talk-record-session")"
  name="${pick%%$'\t'*}"; new="${pick##*$'\t'}"
  if ! mkdir -p "$CDIR" 2>/dev/null; then miss write; turn_done; return 0; fi
  if [[ "$new" == 1 ]]; then
    # 새 파일의 이름 낱말 — 가리기를 거친 다시 쓴 요청에서 고르고, 모자라면 지금 가지 이름으로 채운다.
    slug=""; [[ "$rewrite" != *[![:space:]]* ]] || slug="$(printf '%s' "$rewrite" | redact || true)"
    slug="$(scv_rec_slug "$slug" "$(git symbolic-ref --short -q HEAD 2>/dev/null || true)")"
    [[ -e "$CDIR/${stamp}-${slug}.md" || -L "$CDIR/${stamp}-${slug}.md" ]] && slug="${slug}-$$"   # 같은 초에 같은 낱말로 연 다른 세션
    name="${stamp}-${slug}.md"
    num=1
  else
    file="$CDIR/$name"
    tailtext="$(tail -c 131072 "$file" 2>/dev/null)"
    # 끝부분에 턴 제목이 없으면(아주 긴 블록) 제목 줄만 모아 다시 본다.
    [[ $'\n'"$tailtext" == *$'\n''## Turn '[0-9]* ]] || tailtext="$(LC_ALL=C grep '^## Turn [0-9]' "$file" 2>/dev/null | tail -n 1)"
    num="$(scv_rec_turn_number "$tailtext")"
  fi
  file="$CDIR/$name"
  [[ ! -L "$file" ]] || { miss write; turn_done; return 0; }
  # 한도를 넘는 답은 가리기를 먼저 거친 뒤 자른다 — 자른 자리에 걸친 비밀 값을 필터가 놓치지 않게(블록 전체는 아래에서 한 번 더 거친다).
  if (( $(printf '%s' "$answer" | LC_ALL=C wc -c | tr -d '[:space:]') > LIMIT )); then
    answer="$(printf '%s' "$answer" | redact)" || { miss filter; turn_done; return 0; }
  fi
  # 답 맨 위의 "다시 쓴 요청" 인용은 뗀다 — 블록에 그 요청이 따로 실린다
  [[ "$kind" != person ]] || answer="$(scv_rec_answer_body "$answer" "$rewrite")"
  answer="$(scv_rec_trim "$answer" "$LIMIT" "$(scv_rec_label "$lg" cut)")"
  block="$(scv_rec_turn_block "$num" "$when" "$kind" "$user" "$rewrite" "$choices" "$answer" "${SCV_HOST_LABEL:-}" "$lg")"
  if [[ "$new" == 1 ]]; then text="$(scv_rec_frontmatter "$slug" "$when")"$'\n\n'"$block"
  else text="$block"; fi
  red="$(printf '%s' "$text" | redact)" || { miss filter; turn_done; return 0; }
  [[ "$red" == *[![:space:]]* ]] || { miss filter; turn_done; return 0; }
  if [[ "$new" != 1 ]]; then
    # 덧붙이기만 한다 — 앞 턴의 글은 바이트 그대로 둔다. 파일이 줄바꿈으로 끝나지 않았으면 한 줄을 더 띄운다.
    [[ "$(tail -c 1 "$file" 2>/dev/null | od -An -tx1 2>/dev/null | tr -d ' \n')" == "0a" ]] || red=$'\n'"$red"
    red=$'\n'"$red"
  fi
  if printf '%s\n' "$red" >> "$file" 2>/dev/null; then
    table_add "$key" "$name" "$now"
  else
    miss write
  fi
  turn_done
  return 0
}

case "$CMD" in
  write)
    write_turn
    ;;
  stash)
    # 막힌 멈춤 — 턴은 이어진다. 이 답은 이미 사용자 화면에 있으니, 턴이 끝날 때 함께 적도록 가리기를 거쳐 맡겨 둔다.
    dir_ok || exit 0
    [[ ! -L "$DIR/.help-rec-answer" ]] || exit 0
    A="$(head -c 262144 2>/dev/null | redact)" || exit 0
    [[ "$A" == *[![:space:]]* ]] || exit 0
    H=""; [[ -f "$DIR/.help-rec-answer" ]] && H="$(head -c 262144 "$DIR/.help-rec-answer" 2>/dev/null)"
    [[ "$H" == *"$A" ]] && exit 0
    printf '%s%s\n' "${H:+$'\n'}" "$A" >> "$DIR/.help-rec-answer" 2>/dev/null || true
    ;;
  adopt)
    # 세션 시작 훅(비움 · 요약 · 다시 열기): 이 세션의 짝이 없으면 앞 세션의 파일을 잇는다. 앞 세션을 모르는 비움에는 표시만 남긴다.
    K="$(session_key)"; [[ "$K" != "-" ]] || exit 0
    T="$(table_live)"
    case $'\n'"$T" in *$'\n'"$K"$'\t'*) exit 0 ;; esac
    P="$(parents)"; N="$(date +%s 2>/dev/null || printf '0')"
    R="$(scv_rec_file_pick "$K" "$T" "$P" "$N" "x" "x")"
    if [[ "${R##*$'\t'}" == 0 ]]; then table_add "$K" "${R%%$'\t'*}" "$N"
    elif [[ "${P// /}" == "" && "$SOURCE" == clear ]]; then table_add "$K" "@clear" "$N"; fi
    ;;
  *) echo "usage: turn-record.sh write|stash --dir <턴 폴더> [--session <세션>] [--transcript <파일>] [--auto 0|1] · adopt --session <세션> --source <종류> [--transcript <파일>]" >&2 ;;
esac
exit 0
