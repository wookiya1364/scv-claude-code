#!/usr/bin/env bash
# lead.sh — 지휘 세션의 입구. 이 세션은 말을 받아 보내고, 계획의 단계는 뒤에서 도는 하위 에이전트가 한다.
#
#   lead.sh header <계획 폴더>                         /scv:work 머리말의 LEAD: 한 줄(맡길 때만)
#   lead.sh brief <계획 폴더> --bundle <4-6>            에이전트에게 줄 글(지킬 것 · 끝 조건 · 맡은 단계 · 일하는 규칙)
#   lead.sh turn --session <S>                         매 턴에 실을 글(맡기는 규칙 · 도는 에이전트) — 지난 턴의 표시를 지우고 새로 센다
#   lead.sh mark --session <S> --tool <도구 이름> --keys <입력 칸 이름들> [--command <명령>]
#                                                      본 세션의 도구 사용 하나를 이 턴의 표시로 적는다 — 맡기지 않고 일하는 도구가 기준에 닿으면 멈추는 글을 한 번 낸다
#   lead.sh handed --session <S> [--changed <바꾼 파일 수>]   이 턴이 맡기고 끝나는 턴인가(1 | 0)
#   lead.sh edited --session <S> --agent <A> <파일>    에이전트가 고치는 파일 하나를 적는다(<저널>/.lead-files) — 매 턴 글의 '고치는 파일'
#   lead.sh row <종류> --session <S> [--agent · --plan · --steps · --scope · --act · --note · --answer · --evidence]
#                                                      지휘 장부에 한 줄을 덧붙인다(launch · forward · report · stop · shown · permit · refuse · close)
#   lead.sh report-check --session <S> --agent <A> <증거 파일…>   끝 보고의 증거를 판정한다 — ok 면 끝 보고 줄을 적는다
#   lead.sh route <계획 폴더> --session <S> --kind <add|change|delete> [--step <번호>] [--files "<지울 파일들>"] --note "<받은 말>"
#                                                      일하는 중에 온 추가 · 변경 · 삭제를 연관 에이전트 하나에게 넘긴다 — 전달 줄(삭제면 지울 허가도)을
#                                                      적고 ROUTE: · SAY: · NEXT: 줄을 낸 뒤 바로 끝난다(에이전트를 기다리지 않는다)
#   lead.sh forward-done --session <S> --agent <A> [--kind <add|change|delete>]
#                                                      에이전트가 넘겨받은 일을 마쳤다 — 그 에이전트의 열린 전달이 있으면 끝 줄(finish)을 한 번 적는다(없으면 종료 코드 3)
#   lead.sh gate-cmd --session <S> --agent <A> [--transcript <T>] [--cwd <에이전트의 폴더>] [--call <도구 부름 번호>] --command <명령>
#                                                      에이전트의 되돌릴 수 없는 명령 — 허가가 없으면 막는 까닭을 낸다(지우기는 받은 지울 허가로도, 자기 임시 폴더 안이면 허가 없이도 지나간다)
#   lead.sh auto-launch | auto-message | auto-end --session <S> --agent <A> …
#                                                      훅이 부른다 — 에이전트를 띄움 · 이미 띄운 에이전트에게 말을 보냄 · 에이전트가 끝남을 장부에 적는다
#   lead.sh fill-ends --session <S> --transcript <T>   끝 훅이 끊겨 빠진 끝 줄을 채운다 — 기록 파일이 정말 끝났다고 말하는 에이전트만
#   lead.sh gate-tool --session <S> --agent <A> --tool <도구 이름>
#                                                      에이전트의 화면 조작 도구 호출 — 막지 않는다(아무것도 내지 않고 적지 않는다). 옛 래퍼의 훅이 불러도 지나간다
#   lead.sh plan-made --session <S> --agent <A> [<쓰려는 파일> | --command <명령>]
#                                                      에이전트가 아직 없는 계획 글을 쓰려 한다 — 새 계획 줄(made)을 에이전트 · 계획마다 한 번 적는다
#   lead.sh scope --session <S> --agent <A>            도는 에이전트의 범위(쓰기 판정이 읽는다)
#   lead.sh recap --session <S> [--transcript <T>]     비운 뒤 · 줄인 뒤에 다시 실을 지휘 상태
#   lead.sh state --session <S>                        장부에서 읽어 낸 지금 상태
#   lead.sh ask-route <first|end|bundle|question|irreversible> [0|1]   지금 묻는가(ask · show · pick · defer)
#   lead.sh session-notice <초>                        하위 세션으로 맡길 때의 알림 한 줄
#
# 입력: 설정 SCV_LEAD(기본 켜짐) · SCV_LEAD_BUNDLE(기본 3) · SCV_LEAD_STOP_AT(기본 3, 0 이면 멈추지 않음) · SCV_ASK_MODE, 호스트 프로필 SCV_LEAD_AGENT_TOOL · SCV_STEP_TOOL ·
# SCV_LEAD_SCREEN_TOOLS(화면 조작 도구 — 에이전트에게는 허가 목록 먼저 규칙, 본 세션에서는 일로 센다) · SCV_LEAD_SESSION_TOOL(전용 세션을 여는 도구),
# 지휘 장부 <저널>/.lead-ledger(덧붙이기만 한다). 판단과 글은 lib/lead.sh 의 순수함수가 하고 여기는 읽기 · 쓰기 · 시각만 한다.
# 스위치가 꺼졌거나 호스트에 뒤에서 도는 에이전트 도구가 없으면 아무것도 내지 않고 아무것도 쓰지 않는다. 어떤 실패도 exit 0.
set -u
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" 2>/dev/null && pwd )" || exit 0
JOURNAL="${SCV_JOURNAL_DIR:-scv/journal}"
LEDGER="$JOURNAL/.lead-ledger"

CMD="${1:-}"
[[ $# -gt 0 ]] && shift
# 장부가 없으면 읽을 것이 없다 — 매 턴 도는 길이므로 아무것도 불러오기 전에 끝낸다.
case "$CMD" in
  gate-cmd|gate-tool|plan-made|scope|state|forward-done|fill-ends)[[ -s "$LEDGER" && ! -L "$LEDGER" ]] || exit 0 ;;
esac

# shellcheck source=lib/settings.sh
source "$SCRIPT_DIR/lib/settings.sh" 2>/dev/null || exit 0
# shellcheck source=lib/host-profile.sh
source "$SCRIPT_DIR/lib/host-profile.sh" 2>/dev/null || exit 0
# shellcheck source=lib/switch.sh
source "$SCRIPT_DIR/lib/switch.sh" 2>/dev/null || exit 0
# 명령을 읽는 함수는 gate-cmd 와 plan-made 만 쓴다 — 그 밖의 길은 그 파일을 읽지 않는다(lib/lead.sh 머리).
[[ "$CMD" == "gate-cmd" || "$CMD" == "plan-made" ]] || SCV_LEAD_LIGHT=1
# shellcheck source=lib/lead.sh
source "$SCRIPT_DIR/lib/lead.sh" 2>/dev/null || exit 0

SESSION="" AGENT="" PLAN="" STEPS="" SCOPE="" ACT="" NOTE="" ANSWER="" EVID="" TRANSCRIPT="" COMMAND="" BUNDLE=""
KIND="" STEP="" FILES="" WCWD="" TOOL="" KEYS="" CHANGED="" CALL=""
POS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --session)    SESSION="${2:-}"; shift 2 || shift ;;
    --agent)      AGENT="${2:-}"; shift 2 || shift ;;
    --plan)       PLAN="${2:-}"; shift 2 || shift ;;
    --steps)      STEPS="${2:-}"; shift 2 || shift ;;
    --scope)      SCOPE="${2:-}"; shift 2 || shift ;;
    --act)        ACT="${2:-}"; shift 2 || shift ;;
    --note)       NOTE="${2:-}"; shift 2 || shift ;;
    --answer)     ANSWER="${2:-}"; shift 2 || shift ;;
    --evidence)   EVID="${2:-}"; shift 2 || shift ;;
    --transcript) TRANSCRIPT="${2:-}"; shift 2 || shift ;;
    --command)    COMMAND="${2:-}"; shift 2 || shift ;;
    --bundle)     BUNDLE="${2:-}"; shift 2 || shift ;;
    --kind)       KIND="${2:-}"; shift 2 || shift ;;
    --step)       STEP="${2:-}"; shift 2 || shift ;;
    --files)      FILES="${2:-}"; shift 2 || shift ;;
    --cwd)        WCWD="${2:-}"; shift 2 || shift ;;
    --call)       CALL="${2:-}"; shift 2 || shift ;;
    --tool)       TOOL="${2:-}"; shift 2 || shift ;;
    --keys)       KEYS="${2:-}"; shift 2 || shift ;;
    --changed)    CHANGED="${2:-}"; shift 2 || shift ;;
    *) POS+=("$1"); shift ;;
  esac
done
P1=""; P2=""
[[ ${#POS[@]} -ge 1 ]] && P1="${POS[0]}"
[[ ${#POS[@]} -ge 2 ]] && P2="${POS[1]}"

# @effect lead_setting
# 이유: 설정 파일과 환경에서 값 하나를 읽는다
lead_setting() { settings_get "$1" 2>/dev/null || true; }

# @effect lead_on
# 이유: 설정과 호스트 프로필을 읽어, 지휘 방식이 켜져 있고 호스트에 뒤에서 도는 에이전트 도구가 있는지 답한다
lead_on() { [[ "$(scv_switch "$(lead_setting SCV_LEAD)")" == "on" && -n "${SCV_LEAD_AGENT_TOOL:-}" ]]; }

# @effect lead_unattended
# 이유: 호스트 프로필과 환경 변수를 읽어, 사람 없이 도는 실행인지 답한다 — 맡기고 끝내면 일이 끊기는 실행이다
lead_unattended() {
  local off="${SCV_CHOICE_OFF_WHEN:-}" name
  name="${off%%=*}"
  [[ "$off" == *=* && "$name" =~ ^[A-Za-z_][A-Za-z0-9_]*$ && -n "${!name+x}" && "${!name}" == "${off#*=}" ]]
}

# @effect lead_marks_file
# 이유: 이 세션의 턴 폴더를 찾아, 이 턴의 도구 사용 표시를 적는 파일의 자리를 낸다 — 링크면 내지 않는다
lead_marks_file() {
  local d="$JOURNAL"
  [[ -n "$SESSION" && -d "$JOURNAL/.help-turns/$SESSION" ]] && d="$JOURNAL/.help-turns/$SESSION"
  [[ -L "$JOURNAL/.help-turns" || -L "$d" || -L "$d/.lead-marks" ]] || printf '%s' "$d/.lead-marks"
}

# @effect lead_now
# 이유: 지금 시각(초)을 읽는다
lead_now() { if [[ "${SCV_NOW:-}" =~ ^[0-9]+$ ]]; then printf '%s' "$SCV_NOW"; else date +%s 2>/dev/null || printf '0'; fi; }

# @effect lead_mtime
# 이유: 파일이 마지막으로 바뀐 시각(초)을 읽는다 — GNU 와 BSD 의 stat 둘 다 된다
lead_mtime() { stat -c '%Y' "$1" 2>/dev/null || stat -f '%m' "$1" 2>/dev/null || printf '0'; }

# @effect lead_rows
# 이유: 지휘 장부 파일을 읽는다
lead_rows() { [[ -f "$LEDGER" && ! -L "$LEDGER" ]] && printf '%s' "$(<"$LEDGER")"; return 0; }

# @effect lead_append
# 이유: 지휘 장부 파일의 끝에 한 줄을 덧붙인다(있는 줄은 고치지 않는다)
lead_append() {
  [[ -n "${1:-}" ]] || return 0
  [[ -L "$LEDGER" ]] && return 0
  [[ -d "$JOURNAL" ]] || mkdir -p "$JOURNAL" 2>/dev/null || return 0
  printf '%s\n' "$1" >> "$LEDGER" 2>/dev/null || true
}

# @effect lead_use
# 이유: 허가를 썼다는 줄을 장부에 적는다 — 이 도구 부름이 같은 것을 이미 썼다고 적은 줄이 있으면 더 적지 않는다(한 부름을 두 번 검사하는 호스트)
lead_use() {
  local rows="$1" what="$2" file="${3:-}" T=$'\t'
  if [[ -n "$CALL" && $'\n'"$rows"$'\n' == *"$T$what$T$CALL$T${file:--}"$'\n'* ]]; then return 0; fi
  lead_append "$(scv_lead_ledger_row use "$(lead_now)" "$SESSION" "$AGENT" "" "" "$what" "$CALL" "$file")"
}

# @effect lead_prev_sessions
# 이유: 대화 기록 파일의 머리에서, 이 세션이 이어받은 앞 세션의 이름들을 읽는다(비운 뒤의 새 세션)
lead_prev_sessions() {
  local tr="${1:-}"
  [[ -n "$tr" && -f "$tr" && ! -L "$tr" ]] || return 0
  command -v jq >/dev/null 2>&1 || return 0
  head -n 40 "$tr" 2>/dev/null | LC_ALL=C grep -F '"derived-from"' 2>/dev/null \
    | jq -Rr 'fromjson? | select(.type? == "derived-from") | .sessions[]? | (.id? // empty) | strings' 2>/dev/null | head -n 8
}

# @effect lead_my_rows_raw
# 이유: 장부를 읽어 이 세션(과 이 세션이 이어받은 앞 세션들)의 줄만, 적힌 그대로 낸다
lead_my_rows_raw() {
  local all mine; all="$(lead_rows)"
  [[ -n "$all" && -n "$SESSION" ]] || return 0
  # 이어받은 줄(adopt)이 하나도 없으면 따라갈 앞 세션이 없다 — 장부를 한 번 덜 읽는다.
  mine="$SESSION"
  [[ $'\n'"$all" == *$'\nadopt\t'* ]] && mine="$(scv_lead_sessions "$all" "$SESSION")"
  scv_lead_ledger_rows "$all" "$mine" ""
}

# @effect lead_my_rows
# 이유: 장부를 읽어 이 세션의 줄을 낸다 — 같은 범위를 두 이름으로 띄운 줄(훅이 적은 이름 · 호스트가 지은 이름)은 한 에이전트로 묶고, 임시 계획뿐인 에이전트의 줄은 빼고
lead_my_rows() { scv_lead_one_name "$(scv_lead_real_rows "$(lead_my_rows_raw)")"; }

# @effect lead_all_rows
# 이유: 장부를 읽어 이 세션의 줄을 임시 계획의 것까지 모두 낸다 — 띄움 · 이어 시킨 말 · 끝을 적는 훅과 매 턴 글의 길이 쓴다
lead_all_rows() { scv_lead_one_name "$(lead_my_rows_raw)"; }

# @effect lead_gate_rows
# 이유: 장부에서 명령 막기가 볼 줄을 읽는다 — 임시 계획의 것까지. 이 세션의 줄이 없으면(비운 뒤의 새 세션 번호로 온 에이전트의 호출) 대화 기록의 머리에서 앞 세션을 찾아 그 줄을 낸다
lead_gate_rows() {
  local rows; rows="$(lead_all_rows)"
  if [[ -z "$rows" && -n "$TRANSCRIPT" ]]; then
    rows="$(scv_lead_ledger_rows "$(lead_rows)" "$(lead_prev_sessions "$TRANSCRIPT" | tr '\n' ' ')" "")"
  fi
  printf '%s' "$rows"
}

# @effect lead_real_paths
# 이유: 지울 경로들(한 줄에 하나)의 링크를 풀어 실제 자리를 읽는다 — 마지막 이름은 풀지 않는다(링크를 지우면 링크만 없어진다). 풀 수 없거나, 세션의 이름이 붙은 폴더를 품은 윗폴더면 "?"
lead_real_paths() {
  local p d b rest dd m g id='????????-????-????-????-????????????'
  while IFS= read -r p; do
    [[ -n "$p" ]] || continue
    [[ "$p" != "?" ]] || { printf '?\n'; continue; }
    if [[ "$p" == */ ]]; then
      while [[ "$p" == */ ]]; do p="${p%/}"; done
      # 링크 뒤의 빗금은 링크가 아니라 가리키는 곳을 뜻한다.
      [[ ! -L "$p" ]] || { printf '?\n'; continue; }
    fi
    b="${p##*/}"; d="${p%/*}"; rest="$b"
    while [[ -n "$d" && ! -d "$d" ]]; do
      [[ ! -L "$d" && ! -e "$d" ]] || break
      rest="${d##*/}/$rest"; d="${d%/*}"
    done
    dd="$(cd -P "${d:-/}" 2>/dev/null && pwd -P)" || dd=""
    [[ -n "$dd" && -n "$b" ]] || { printf '?\n'; continue; }
    dd="${dd%/}"
    if [[ "$rest" == "$b" && "$dd/" != */$id/* && "$dd/" != *"/$SESSION/"* ]]; then
      # shellcheck disable=SC2086,SC2231  # 별표를 펼쳐 실제로 지워질 것을 본다
      for m in "$dd"/$b; do
        for g in "$m" "$m"/$id "$m"/*/$id "$m/$SESSION" "$m"/*/"$SESSION"; do
          [[ -d "$g" && ! -L "$g" ]] || continue
          case "${g##*/}" in $id|"$SESSION") dd=""; break 2 ;; esac
        done
      done
    fi
    if [[ -n "$dd" ]]; then printf '%s\n' "$dd/$rest"; else printf '?\n'; fi
  done <<< "${1:-}"
}

# @effect lead_temp_only
# 이유: 지울 경로들이 모두 이 에이전트의 임시 폴더 안인지 1|0 으로 답한다 — 실제 자리와, 도는 다른 에이전트들이 고친 파일의 목록을 읽어서
lead_temp_only() {
  local targets="${1:-}" state="${2:-}" edits="" names
  [[ -f "$JOURNAL/.lead-files" && ! -L "$JOURNAL/.lead-files" ]] && edits="$(<"$JOURNAL/.lead-files")"
  names="$(scv_lead_sessions "$(lead_rows)" "$SESSION") $(lead_prev_sessions "$TRANSCRIPT" | tr '\n' ' ')"
  scv_lead_temp_own "$(lead_real_paths "$targets")" "$(pwd -P)" "$names" "$(scv_lead_others_files "$state" "$edits" "$AGENT")"
}

# @effect lead_agent_log
# 이유: 에이전트의 기록 파일을 찾는다 — 대화 기록 파일 옆, 이 세션과 이어받은 앞 세션들의 폴더에서. 여럿이면 가장 나중에 바뀐 것, 없으면 빈 글
lead_agent_log() {
  local id="${1:-}" names="${2:-}" s f best=""
  [[ "$id" =~ ^[A-Za-z0-9_-]+$ ]] || return 0
  for s in $names; do
    [[ "$s" =~ ^[A-Za-z0-9_-]+$ ]] || continue
    f="${TRANSCRIPT%/*}/$s/subagents/agent-$id.jsonl"
    [[ -f "$f" && ! -L "$f" ]] || continue
    [[ -n "$best" && ! "$f" -nt "$best" ]] || best="$f"
  done
  printf '%s' "$best"
}

# @effect lead_step_log
# 이유: 에이전트의 기록 파일에서 그 계획의 단계 기록 줄을 읽는다 — 기록 명령의 결과가 든 줄만 골라 읽는다(파일이 수백 MB 일 수 있다)
lead_step_log() {
  local log; log="$(lead_agent_log "$1" "$3")"
  [[ -z "$log" ]] || scv_lead_step_records "$(LC_ALL=C grep -F 'PROGRESS: ' "$log" 2>/dev/null)" "$2"
}

# @effect lead_close_over
# 이유: 단계를 맡은 에이전트가 끝났고 그 단계에 "끝" 기록도 있는데 남이 다시 열어 닫히지 않던 것을 장부에 닫힘 줄로 적는다. "시작"이나 "확인 기다림" 기록으로는 닫지 않는다. 계획의 단계는 고치지 않고, 닫힘 줄의 단계 칸도 비운다(단계가 끝났다는 말이 아니다). 못 끝냈다고 말한 에이전트와 증거가 없는 것은 그대로 둔다
lead_close_over() {
  local seen rows list tag who plan steps given at note states="" own next a b c why was=""
  seen="$(lead_rows)"; rows="$(lead_all_rows)"
  list="$(scv_lead_left_scopes "$rows")"
  [[ -n "$list" ]] || return 0
  declare -F scv_plan_step_last >/dev/null 2>&1 || source "$SCRIPT_DIR/lib/plan-link.sh" 2>/dev/null || return 0
  while IFS=$'\t' read -r tag who plan steps given at note; do
    [[ "$tag" == "left" && -f "${PROMOTE_DIR:-scv/promote}/$plan/PLAN.md" && -n "$(scv_lead_told_result "$note")" ]] || continue
    steps="$(scv_lead_bundle_numbers "$steps")"
    # 같은 계획의 글은 한 번만 읽는다
    if [[ "$plan" != "$was" ]]; then was="$plan"; states="$(scv_plan_step_last "$(<"${PROMOTE_DIR:-scv/promote}/$plan/PLAN.md")")"; fi
    # 맡은 단계가 계획에서 이미 다 끝이면 창이 스스로 닫고, 확인 기다림은 사람이 볼 차례다 — 큰 기록 파일을 읽지 않는다
    b=over
    for a in $steps; do
      case $'\n'"$states"$'\n' in
        *$'\n'"$a"$'\t끝\n'*) ;;
        *$'\n'"$a"$'\t확인 기다림\n'*) b=over; break ;;
        *) b="" ;;
      esac
    done
    [[ -z "$b" ]] || continue
    # 갈래가 적히지 않은 옛 끝 줄은 첫 줄의 말로 본다 — 끝 기록이 있어도 뒤에 남은 일이나 물음이 있으면 닫지 않는다
    [[ -z "$(scv_lead_said_kind "$note")" ]] || continue
    own="$(lead_step_log "$who" "$plan" "$1" | LC_ALL=C awk -F'\t' -v from="$given" '($1 + 0 >= from + 0)')"
    next=""
    while IFS=$'\t' read -r tag a b c why; do
      [[ "$tag" == "next" && "$a" == "$who" && -n "$(scv_lead_told_result "$why")" ]] || continue
      next+="$(lead_step_log "$b" "$plan" "$1" | LC_ALL=C awk -F'\t' -v OFS='\t' -v from="$at" -v who="$b" '($1 + 0 >= from + 0) { print who, $0 }')"$'\n'
    done <<< "$list"
    why="$(scv_lead_scope_over "$steps" "$states" "$own" "$next")"
    [[ -n "$why" ]] || continue
    [[ "$(lead_rows)" == "$seen" ]] || return 0
    lead_append "$(scv_lead_ledger_row close "$at" "$SESSION" "$who" "$plan" "-" "auto" "" "$why")"
    seen="$(lead_rows)"
  done <<< "$list"
}

# @effect lead_settle_auto
# 이유: 이 에이전트가 맡았던 계획들을 장부와 계획 파일에서 읽어, 저절로 만든 계획이면 상태를 에이전트의 상태에 맞추게 한다(plan-link.sh settle auto — 일이 모두 끝났으면 닫고, 남았으면 그대로 두거나 다시 연다). 단계가 없는 자동 계획에는 닫아 줄 단계 기록이 오지 않아, 끝 줄을 적은 바로 뒤가 닫을 때다
lead_settle_auto() {
  local plan file
  while IFS= read -r plan; do
    file="${PROMOTE_DIR:-scv/promote}/$plan/PLAN.md"
    [[ -n "$plan" && "$plan" != */* && -f "$file" && ! -L "$file" && "$(<"$file")" == *$'\n'"origin: auto"$'\n'* ]] || continue
    bash "$SCRIPT_DIR/plan-link.sh" settle auto "$plan" </dev/null >/dev/null 2>&1 || true
  done <<< "$(LC_ALL=C awk -F'\t' -v a="$1" '($1 == "launch" || $1 == "made") && $4 == a && $5 !~ /^temp-/ && !s[$5]++ { print $5 }' "$LEDGER" 2>/dev/null)"
}

# @effect settle_behind
# 이유: 다 끝난 계획을 훅 뒤에서 닫는다 — 에이전트의 끝 줄이 적힌 바로 뒤가, 그 에이전트가 도는 동안 미뤄 둔 계획까지 닫을 수 있는 때다. 계획 폴더를 훑는 명령(plan-link.sh settle scan)을 떼어 놓고 기다리지 않는다. 훑기가 늦거나 실패해도 계획이 열린 채 남을 뿐, 다음 끝이나 세션을 열 때 다시 닫는다. 시험은 SCV_SETTLE_WAIT=1 로 끝을 기다린다
settle_behind() {
  { bash "$SCRIPT_DIR/plan-link.sh" settle scan </dev/null >/dev/null 2>&1 & }
  [[ -z "${SCV_SETTLE_WAIT:-}" ]] || wait
}

# @effect lead_answer_time
# 이유: 이 세션의 선택 창 답이 적힌 시각을 읽는다 — 답 파일이 없으면 아무것도 내지 않는다
lead_answer_time() {
  local td f
  td="$(bash "$SCRIPT_DIR/model-prompting.sh" session --session "$SESSION" 2>/dev/null | sed -n 's/^TURN_DIR: //p' | head -1)"
  [[ -n "$td" ]] || td="$JOURNAL/.help-turns/$SESSION"
  f="$td/.help-answered"
  [[ -f "$f" && ! -L "$f" ]] || return 0
  lead_mtime "$f"
}

# 에이전트 이름을 받은 명령은, 그 이름이 같은 범위의 먼저 적힌 이름을 가리키면 그 이름으로 읽고 적는다 — 훅은 에이전트의
# 이름으로, 호스트는 스스로 지은 이름으로 적어도 줄이 한 에이전트에 붙는다. 띄움 줄은 적힌 이름 그대로 둔다(묶는 근거).
if [[ -n "$AGENT" && -n "$SESSION" && "$CMD" != "auto-launch" && ! ( "$CMD" == "row" && "$(scv_lead_kind "$P1")" == "launch" ) ]]; then
  AGENT="$(scv_lead_one_name "$(lead_my_rows_raw)" "$AGENT")"
fi

case "$CMD" in
  header)
    lead_on || exit 0
    [[ -n "$P1" && -f "$P1/PLAN.md" ]] || exit 0
    # shellcheck source=lib/plan-link.sh
    source "$SCRIPT_DIR/lib/plan-link.sh" 2>/dev/null || exit 0
    text="$(<"$P1/PLAN.md")"
    rows="$(scv_plan_steps "$text")"
    # 단계 줄에 전용 표시가 있는 단계는 에이전트에게 맡기지 않는다 — 묶음에서 빼고 따로 한 줄로 알린다.
    ded="$(scv_lead_step_dedicated "$rows")"
    left="$(scv_lead_minus "$(scv_lead_remaining "$rows")" "$ded")"
    read -ra nums <<< "$left"
    verdict="$(scv_lead_should_delegate on "$SCV_LEAD_AGENT_TOOL" "${#nums[@]}")"
    out="$(scv_lead_header "$verdict" "$(scv_lead_bundles "$left" "$(lead_setting SCV_LEAD_BUNDLE)")" "bash $SCRIPT_DIR/settings-set.sh SCV_LEAD=off")"
    [[ -n "$out" ]] && printf '%s\n' "$out"
    out="$(scv_lead_dedicated_header "$ded" "${SCV_LEAD_SESSION_TOOL:-}")"
    [[ -n "$out" ]] && printf '%s\n' "$out"
    ;;
  brief)
    lead_on || exit 0
    [[ -n "$P1" && -f "$P1/PLAN.md" && -n "$BUNDLE" ]] || exit 0
    # shellcheck source=lib/plan-link.sh
    source "$SCRIPT_DIR/lib/plan-link.sh" 2>/dev/null || exit 0
    # shellcheck source=lib/choices.sh
    source "$SCRIPT_DIR/lib/choices.sh" 2>/dev/null || exit 0
    text="$(<"$P1/PLAN.md")"
    slug="${P1%/}"; slug="${slug##*/}"
    out="$(scv_lead_brief "$(scv_lead_plan_section "$text" "Guardrails")" "$(scv_lead_plan_section "$text" "Exit criteria")" \
      "$(scv_plan_steps "$text")" "$BUNDLE" "$(scv_ask_mode "$(lead_setting SCV_ASK_MODE)")" "$slug" "${SCV_STEP_TOOL:-}")"
    [[ -n "$out" ]] && printf '%s\n' "$out"
    # 호스트가 화면 조작 도구를 이름 지었으면, 허가 목록을 먼저 읽고 없을 때만 요청을 한 번 부르라는 규칙 한 줄을 덧붙인다.
    [[ -n "$out" && -n "${SCV_LEAD_SCREEN_TOOLS:-}" ]] && printf '%s\n' "$(scv_lead_screen_text brief)"
    ;;
  turn)
    lead_on || exit 0
    mark="$(lead_marks_file)"
    if [[ -n "$mark" && -f "$mark" ]]; then
      # 앞 턴이 끝나지 않았으면(일하는 중에 온 말 · 멈춘 뒤의 말 — turn-check.sh start 가 이어 가는 턴) 본 세션이 쓰거나 명령을 돌렸다는
      # 표시는 남긴다 — 지우면 이 말에서 맡기기만 해도 앞에서 고친 파일의 턴 끝 검사를 건너뛴다.
      keep=""; tp="${mark%/*}/.turn-plan"
      [[ -s "$tp/id" && ! -e "$tp/ended" && ! -e "$tp/stopping" ]] && keep="$(grep -xE 'shell|wrote' "$mark" 2>/dev/null | sort -u)"
      if [[ -n "$keep" ]]; then printf '%s\n' "$keep" > "$mark" 2>/dev/null || true
      else rm -f "$mark" 2>/dev/null; fi
    fi
    # 계획 없이 띄운 에이전트(임시 계획)도 보인다 — 겹치는 말이 왔을 때 이어 말할 상대다.
    mine="$(lead_all_rows)"
    used=1; [[ -z "$mine" ]] && lead_unattended && used=0
    edits=""; [[ -f "$JOURNAL/.lead-files" && ! -L "$JOURNAL/.lead-files" ]] && edits="$(<"$JOURNAL/.lead-files")"
    out="$(scv_lead_turn_text "$(scv_lead_ledger_state "$mine")" "$SCRIPT_DIR/lead.sh" "$SESSION" "$used" "$edits" "$(scv_lead_rules_text "$SCV_LEAD_AGENT_TOOL")")"
    [[ -n "$out" ]] && printf '%s\n' "$out"
    # 전용 세션에 맡겨야 할 범위(에이전트의 화면 조작이 막힘 · 두 번 못 끝냄)가 있으면 그 범위와 맡기는 길을 싣는다.
    # 임시 계획에는 이어 맡길 단계가 없다 — 끝난 임시 일 둘을 "두 번 못 끝냄"으로 세지 않게 그 줄은 뺀다.
    out="$(scv_lead_dedicated_text "$(scv_lead_dedicated "$(scv_lead_real_rows "$mine")")" "${SCV_LEAD_SESSION_TOOL:-}" "$SCRIPT_DIR/lead.sh" "$SESSION")"
    [[ -n "$out" ]] && printf '%s\n' "$out"
    # 계획 기록 지킴이(계획 20261222-wookiya1364-plan-code-match)가 남긴 알림 — 안 맞음 · 임시 계획이 간 곳 · 확인 못 함. 한 번 읽으면 비운다.
    if [[ -s "$JOURNAL/.record-notice" && ! -L "$JOURNAL/.record-notice" && -f "$SCRIPT_DIR/record.sh" ]]; then
      out="$(bash "$SCRIPT_DIR/record.sh" notice 2>/dev/null)"
      [[ -n "$out" ]] && printf '%s\n' "$out"
    fi
    ;;
  state)
    lead_on || exit 0
    out="$(scv_lead_ledger_state "$(lead_my_rows)")"
    [[ -n "$out" ]] && printf '%s\n' "$out"
    ;;
  scope)
    lead_on || exit 0
    [[ -n "$AGENT" ]] || exit 0
    out="$(scv_lead_agent_field "$(scv_lead_ledger_state "$(lead_my_rows)")" "$AGENT" scope)"
    [[ -n "$out" ]] && printf '%s\n' "$out"
    ;;
  row)
    lead_on || exit 0
    kind="$(scv_lead_kind "$P1")"
    [[ -n "$kind" && -n "$SESSION" ]] || exit 0
    # 지울 허가는 사람의 삭제 요청을 넘길 때(route)만 적힌다 — 줄 하나로는 적지 못한다.
    if [[ "$kind" == "grant" ]]; then
      printf '%s\n' "지울 허가를 적지 않음 — 지울 허가는 삭제 요청을 넘기는 명령(route --kind delete --files …)만 적는다."
      exit 3
    fi
    state="$(scv_lead_ledger_state "$(lead_my_rows)")"
    # 계획과 묶음을 주지 않았으면 그 에이전트가 맡은 것을 쓴다.
    if [[ "$kind" != "launch" && -n "$AGENT" ]]; then
      [[ -n "$PLAN" ]] || PLAN="$(scv_lead_agent_field "$state" "$AGENT" plan)"
      [[ -n "$STEPS" ]] || STEPS="$(scv_lead_agent_field "$state" "$AGENT" steps)"
    fi
    what="$SCOPE"
    case "$kind" in stop|permit|refuse|use) what="$ACT" ;; esac
    case "$kind" in
      permit)
        # 허가는 사람의 답으로만 적힌다: 그 에이전트가 그 일로 멈춰 있고, 멈춘 뒤에 온 선택 창의 답이 있어야 한다.
        [[ -n "$AGENT" && -n "$ACT" && -n "$ANSWER" ]] || exit 0
        # 적지 못했으면 까닭을 한 줄로 말하고 3으로 끝난다 — 조용히 끝나면 허가가 적힌 줄 알고 에이전트에게 전달하게 된다.
        if [[ -z "$(scv_lead_wait_of "$state" "$AGENT" "$ACT")" ]]; then
          printf '%s\n' "허가를 적지 않음 — 이 에이전트는 그 일($ACT)로 멈춰 있지 않다. 먼저 멈춤 줄(row stop)이 있어야 한다."
          exit 3
        fi
        stopped="$(scv_lead_stop_time "$(lead_my_rows)" "$AGENT" "$ACT")"
        answered="$(lead_answer_time)"
        if ! [[ "$stopped" =~ ^[0-9]+$ && "$answered" =~ ^[0-9]+$ && "$answered" -ge "$stopped" ]]; then
          printf '%s\n' "허가를 적지 않음 — 에이전트가 멈춘 뒤에 온 선택 창의 답이 없다. 사람에게 선택 창으로 묻고, 답이 온 뒤에 다시 실행한다."
          exit 3
        fi
        lead_append "$(scv_lead_ledger_row permit "$(lead_now)" "$SESSION" "$AGENT" "$PLAN" "$STEPS" "$ACT" "" "$ANSWER")"
        printf '%s\n' "$(scv_lead_permit_line "$ANSWER" "$ACT")"
        ;;
      *)
        lead_append "$(scv_lead_ledger_row "$kind" "$(lead_now)" "$SESSION" "$AGENT" "$PLAN" "$STEPS" "$what" "$EVID" "$NOTE")"
        ;;
    esac
    ;;
  auto-launch)
    # 훅(on-agent-launch.sh)이 부른다: 뒤에서 도는 에이전트를 띄운 글(표준 입력)에서 계획과 단계를 찾아 띄움 줄을 적는다.
    # 모델이 row launch 를 잊어도 SCV 창에 에이전트가 보이게 한다. 이미 적힌 에이전트면 다시 적지 않는다.
    # 글에 계획 이름이 없으면 임시 계획(temp-<오늘>-<번호>)의 일로 적는다 — 날이 바뀌거나 일이 10개 차면 다음 번호. 폴더는 만들지 않는다.
    lead_on || exit 0
    [[ -n "$SESSION" && -n "$AGENT" && -d scv/promote ]] || exit 0
    prompt="$(head -c 65536 2>/dev/null || true)"
    slugs=""
    for d in scv/promote/*/; do
      [[ -f "${d}PLAN.md" ]] || continue
      d="${d%/}"; slugs="$slugs${d##*/}"$'\n'
    done
    guess="$(scv_lead_launch_guess "$prompt" "$slugs")"
    mine="$(lead_all_rows)"
    [[ -z "$(scv_lead_agent_field "$(scv_lead_ledger_state "$mine")" "$AGENT" plan)" ]] || exit 0
    if [[ -z "$guess" ]]; then
      guess="$(scv_lead_temp_plan "$mine" "${SCV_TODAY:-$(date +%Y-%m-%d 2>/dev/null)}" 10)"
      [[ -n "$guess" ]] || exit 0
      guess="$guess"$'\t'"-"
    fi
    lead_append "$(scv_lead_ledger_row launch "$(lead_now)" "$SESSION" "$AGENT" "${guess%%$'\t'*}" "${guess#*$'\t'}" "$SCOPE" "" "auto")"
    ;;
  auto-end)
    # 훅(on-agent-end.sh)이 부른다: 뒤에서 돌던 에이전트가 끝났으면 끝남 줄을 적는다 — 끝 보고 없이 끊겨도 SCV 창과
    # 매 턴 글에서 '도는 중'으로 남지 않게 한다. 띄움 줄이 있는 에이전트면 끝날 때마다 적는다 — 이어 시킨 말이나 뒤에서 돌린
    # 일의 알림으로 다시 돈 뒤의 끝도. 일 칸의 auto 는 훅이 적은 끝이라는 표시다. 증거 칸에는 마지막 말이 다 마친 말이 아닐 때
    # 그 갈래(said:wait · said:ask · said:left)를 적는다 — 까닭 칸은 첫 줄뿐이라, 끝에서 물은 것은 여기서만 안다.
    lead_on || exit 0
    [[ -n "$SESSION" && -n "$AGENT" ]] || exit 0
    fact="$(scv_lead_end_fact "$(lead_all_rows)" "$AGENT" "$NOTE")"
    [[ -n "$fact" ]] || exit 0
    IFS=$'\t' read -r plan steps why <<< "$fact"
    lead_append "$(scv_lead_ledger_row end "$(lead_now)" "$SESSION" "$AGENT" "$plan" "$steps" "auto" "$(scv_lead_said_kind "$NOTE")" "$why")"
    lead_settle_auto "$AGENT"
    settle_behind
    ;;
  fill-ends)
    # 매 턴 훅 · 턴 끝 훅 · 세션 시작 훅이 뒤에서 부른다(훅은 기다리지 않는다): 끝 훅이 호스트의 제한에 끊기면 끝 줄이 남지 않아 그 에이전트가
    # 계속 도는 것으로 보인다. 장부에서 아직 도는 에이전트마다 그 기록 파일의 끝을 보고, 정말 끝나 있으면 끝난 그 시각으로 끝 줄을 적는다.
    # 기록 파일이 없거나 끝났는지 알 수 없으면 적지 않는다 — 도는 에이전트를 끝난 것으로 적는 것이 빠진 줄보다 나쁘다.
    # 그다음 맡은 단계에 "끝" 기록이 있었는데 남이 다시 열어 남은 에이전트를 닫는다(lead_close_over).
    lead_on || exit 0
    [[ -n "$SESSION" && "$TRANSCRIPT" == */* ]] || exit 0
    command -v jq >/dev/null 2>&1 || exit 0
    filled=""; seen="$(lead_rows)"; raw="$(lead_my_rows_raw)"; rows="$(scv_lead_one_name "$raw")"
    names="$(scv_lead_sessions "$raw" "$SESSION")"
    while IFS=$'\t' read -r tag who plan rest; do
      [[ "$tag" == "worker" && -n "$who" ]] || continue
      log="$(lead_agent_log "$who" "$names")"
      if [[ -z "$log" ]]; then
        # 호스트가 지은 이름이 먼저 적힌 에이전트 — 같은 계획의 띄움 줄에서 이 이름으로 묶인 다른 이름을 찾는다
        while IFS=$'\t' read -r kind _ _ id given _; do
          [[ "$kind" == "launch" && "$id" != "$who" && "$given" == "$plan" && "$(scv_lead_one_name "$raw" "$id")" == "$who" ]] || continue
          log="$(lead_agent_log "$id" "$names")"; [[ -z "$log" ]] || break
        done <<< "$raw"
      fi
      [[ -n "$log" ]] || continue
      left="$(scv_lead_left_end "$(tail -c 262144 "$log" 2>/dev/null)" "$(lead_now)" "$(scv_lead_given_at "$rows" "$who")")"
      [[ -n "$left" ]] || continue
      fact="$(scv_lead_end_fact "$rows" "$who" "${left#*$'\n'}")"
      [[ -n "$fact" ]] || continue
      IFS=$'\t' read -r plan steps why <<< "$fact"
      # 그 사이 장부에 줄이 늘었으면(끝 줄이 적혔거나 새 말이 갔을 수 있다) 적지 않고 다음 부름에 맡긴다
      [[ "$(lead_rows)" == "$seen" ]] || break
      lead_append "$(scv_lead_ledger_row end "${left%%$'\n'*}" "$SESSION" "$who" "$plan" "$steps" "auto" "$(scv_lead_said_kind "${left#*$'\n'}")" "$why")"
      seen="$(lead_rows)"; filled=1
      lead_settle_auto "$who"
    done <<< "$(scv_lead_ledger_state "$rows")"
    lead_close_over "$names"
    [[ -z "$filled" ]] || settle_behind
    ;;
  auto-message)
    # 훅(on-agent-message.sh)이 부른다: 본 세션이 이미 띄운 에이전트에게 말을 보냈다 — 다시 맡김 줄을 적는다. 장부에 띄움 줄이 없는
    # 상대(다른 세션 · 사람이 이름 지은 동료)는 적지 않는다.
    lead_on || exit 0
    [[ -n "$SESSION" && -n "$AGENT" ]] || exit 0
    given="$(scv_lead_given "$(lead_all_rows)" "$AGENT")"
    [[ -n "$given" ]] || exit 0
    lead_append "$(scv_lead_ledger_row resume "$(lead_now)" "$SESSION" "$AGENT" "${given%%$'\t'*}" "${given#*$'\t'}" "$KIND" "" "$NOTE")"
    ;;
  gate-tool)
    # 훅(on-lead-tool.sh)이 부른다: 뒤에서 도는 에이전트가 화면 조작 도구를 부르려 한다. 막지 않는다 — 에이전트는 허가 목록을
    # 먼저 읽고 없을 때만 허가 요청을 한 번 부른다(맡기는 글의 규칙). 옛 래퍼가 이 훅을 걸어 두어도 아무것도 내지 않고 적지 않는다.
    exit 0
    ;;
  plan-made)
    # 쓰기 훅(guard.sh)이 부른다: 뒤에서 도는 에이전트가 아직 없는 계획 글(PLAN.md)을 쓰려 한다. 그 사실을 지휘 장부에 한 번 적는다 —
    # 창이 그 에이전트의 상자와 끝난 일에 새 계획 이름을 보인다. 경로가 인자로 오면 쓰기 도구, 없으면 셸 명령(--command)에서 찾는다.
    # 이 세션 자신의 부름(에이전트 이름이 없다) · 이미 있는 계획 글 · 계획 폴더 밖의 글 · 이미 적힌 줄은 아무것도 적지 않는다.
    lead_on || exit 0
    [[ -n "$SESSION" && -n "$AGENT" ]] || exit 0
    source "$SCRIPT_DIR/lib/flow.sh" 2>/dev/null || exit 0
    rel="$P1"
    [[ -n "$rel" ]] || rel="$(scv_tc_shell_plan_target "$COMMAND")"
    [[ -n "$rel" ]] || exit 0
    # 절대 경로는 실제 자리로 풀어서 견준다 — 훅이 잡은 프로젝트 폴더와 도구가 준 경로가 서로 다른 꼴(링크를 거친 길)일 수 있다.
    # 새 계획 폴더는 아직 없으므로, 있는 윗폴더까지 올라가 그 자리를 풀고 나머지를 다시 붙인다.
    if [[ "$rel" == /* ]]; then
      root="$(pwd -P)"; d="$(dirname "$rel")"; rest="$(basename "$rel")"
      while [[ "$d" != / && ! -d "$d" ]]; do rest="$(basename "$d")/$rest"; d="$(dirname "$d")"; done
      d="$(cd "$d" 2>/dev/null && pwd -P)" || exit 0
      rel="$d/$rest"
      [[ "$rel" == "$root"/* ]] || exit 0
      rel="${rel#"$root"/}"
    fi
    promote="${PROMOTE_DIR:-scv/promote}"
    plan="$(scv_flow_plan_path "$rel" "$promote")"
    [[ -n "$plan" && ! -e "$promote/$plan/PLAN.md" ]] || exit 0
    [[ -n "$(scv_lead_made_seen "$(lead_rows)" "$AGENT" "$plan")" ]] \
      || lead_append "$(scv_lead_ledger_row made "$(lead_now)" "$SESSION" "$AGENT" "$plan" "" "" "" "")"
    ;;
  route)
    lead_on || exit 0
    [[ -n "$P1" && -f "$P1/PLAN.md" && -n "$SESSION" ]] || exit 0
    kind="$(scv_lead_change_kind "$KIND")"
    if [[ -z "$kind" ]]; then
      printf '%s\n' "넘기지 않음 — 갈래(--kind)는 add(추가) · change(변경) · delete(삭제) 중 하나여야 한다."
      exit 3
    fi
    # shellcheck source=lib/plan-link.sh
    source "$SCRIPT_DIR/lib/plan-link.sh" 2>/dev/null || exit 0
    slug="${P1%/}"; slug="${slug##*/}"
    state="$(scv_lead_ledger_state "$(lead_my_rows)")"
    rel="$(scv_lead_related "$state" "$slug" "$STEP")"
    agent=""; mark=""
    [[ -n "$rel" ]] && { agent="${rel%%$'\t'*}"; mark="${rel#*$'\t'}"; }
    way="$(scv_lead_route "$kind" "$mark" "$(scv_lead_step_state "$(scv_plan_steps "$(<"$P1/PLAN.md")")" "$state" "$slug" "$STEP")")"
    case "$way" in
      after|first)
        steps="$(scv_lead_agent_field "$state" "$agent" steps)"
        now="$(lead_now)"
        lead_append "$(scv_lead_ledger_row forward "$now" "$SESSION" "$agent" "$slug" "$steps" "$kind" "" "$NOTE")"
        granted=""; skipped=""
        if [[ "$kind" == "delete" ]]; then
          root="$(pwd -P)"
          FILES="${FILES//$'\n'/ }"; FILES="${FILES//,/ }"
          read -ra flist <<< "$FILES"
          for f in ${flist[@]+"${flist[@]}"}; do
            g="$(scv_lead_grant_path "$f" "$root")"
            if [[ -n "$g" ]]; then
              lead_append "$(scv_lead_ledger_row grant "$now" "$SESSION" "$agent" "$slug" "$steps" "$g" "" "$NOTE")"
              granted="$granted${granted:+, }$g"
            else
              skipped="$skipped${skipped:+, }$f"
            fi
          done
        fi
        printf 'ROUTE: %s | agent: %s | plan: %s | steps: %s\n' "$way" "$agent" "$slug" "${steps:--}"
        jabs="$JOURNAL"; [[ "$jabs" == /* ]] || jabs="$(pwd -P)/$JOURNAL"
        printf 'SAY: %s\n' "$(scv_lead_forward_text "$kind" "$NOTE" "$granted" "$STEP" "$SCRIPT_DIR/lead.sh" "$jabs" "$SESSION" "$agent")"
        [[ -z "$skipped" ]] || printf 'SKIPPED: %s\n' "지울 허가로 적지 않은 경로: $skipped — 별표 같은 무늬 · 변수 · 프로젝트 밖 경로는 허가가 되지 않는다."
        printf 'NEXT: %s\n' "SAY 글을 에이전트 $agent 에게만 그대로 전달하고 바로 돌아온다 — 다른 에이전트에게는 보내지 않고, 끝나기를 기다리지 않는다."
        ;;
      plan)
        printf 'ROUTE: plan | agent: - | plan: %s | steps: %s\n' "$slug" "${STEP:--}"
        printf 'NEXT: %s\n' "아직 시작 전인 단계다 — 에이전트에게 보내지 않고 계획 글만 고친다. 그 단계를 맡을 에이전트가 고친 계획을 읽는다."
        ;;
      launch)
        printf 'ROUTE: launch | agent: - | plan: %s | steps: %s\n' "$slug" "${STEP:--}"
        printf 'NEXT: %s\n' "이 계획에 도는 에이전트가 없다 — 새 에이전트를 뒤에서 띄우고 row launch 로 적은 뒤, 같은 route 명령을 한 번 더 실행해 나온 SAY 글을 전달한다. 끝나기를 기다리지 않는다."
        ;;
    esac
    ;;
  forward-done)
    # 끝 줄은 열린 전달이 있을 때만 적힌다. 전달은 지휘 방식이 켜져 있을 때만 생기므로 스위치를 다시 읽지 않는다 —
    # 에이전트의 셸에는 호스트 프로필이 없을 수 있고, 그때 조용히 끝나면 창의 그 줄이 끝나지 않는다. 끝 줄은 허가가 아니다(표시만 한다).
    [[ -n "$SESSION" && -n "$AGENT" ]] || exit 0
    want=""
    if [[ -n "$KIND" ]]; then
      want="$(scv_lead_change_kind "$KIND")"
      if [[ -z "$want" ]]; then
        printf '%s\n' "끝 줄을 적지 않음 — 갈래(--kind)는 add(추가) · change(변경) · delete(삭제) 중 하나여야 한다."
        exit 3
      fi
    fi
    rows="$(lead_my_rows)"
    kind="$(scv_lead_forward_done "$rows" "$AGENT" "$want")"
    if [[ -z "$kind" ]]; then
      printf '%s\n' "끝 줄을 적지 않음 — 에이전트 $AGENT 에게 넘긴 일 가운데 아직 열린 것이 없다(이미 적혔거나 갈래가 다르다)."
      exit 3
    fi
    state="$(scv_lead_ledger_state "$rows")"
    lead_append "$(scv_lead_ledger_row finish "$(lead_now)" "$SESSION" "$AGENT" \
      "$(scv_lead_agent_field "$state" "$AGENT" plan)" "$(scv_lead_agent_field "$state" "$AGENT" steps)" "$kind" "" "")"
    printf 'DONE: %s | agent: %s\n' "$kind" "$AGENT"
    ;;
  report-check)
    lead_on || exit 0
    [[ -n "$SESSION" && -n "$AGENT" ]] || exit 0
    state="$(scv_lead_ledger_state "$(lead_my_rows)")"
    start="$(scv_lead_agent_field "$state" "$AGENT" start)"
    [[ "$start" =~ ^[0-9]+$ ]] || start=0
    files=""; joined=""
    for f in ${POS[@]+"${POS[@]}"}; do
      ext=""; case "${f##*/}" in *.*) ext="${f##*.}" ;; esac
      if [[ -f "$f" ]]; then row="$f"$'\t'"1"$'\t'"$ext"$'\t'"$(lead_mtime "$f")"; else row="$f"$'\t'"0"$'\t'"$ext"$'\t'"0"; fi
      [[ -n "$files" ]] && files="$files"$'\n'
      files="$files$row"
      [[ -n "$joined" ]] && joined="$joined,"
      joined="$joined$f"
    done
    verdict="$(scv_lead_report_check "$start" "$files")"
    printf '%s\n' "$verdict"
    if [[ "$verdict" == "ok" ]]; then
      lead_append "$(scv_lead_ledger_row report "$(lead_now)" "$SESSION" "$AGENT" \
        "$(scv_lead_agent_field "$state" "$AGENT" plan)" "$(scv_lead_agent_field "$state" "$AGENT" steps)" "" "$joined" "")"
    fi
    ;;
  gate-cmd)
    lead_on || exit 0
    [[ -n "$AGENT" && -n "$SESSION" && -n "$COMMAND" ]] || exit 0
    # 지울 허가는 지휘 세션만 적는다 — 에이전트가 넘기는 명령을 스스로 실행해 자기 허가를 만들지 못한다.
    if [[ -n "$(scv_lead_writes_grant "$COMMAND")" ]]; then
      printf '%s\n' "SCV 지휘: 넘기는 명령(route)은 지휘 세션만 실행한다 — 에이전트는 지울 허가를 스스로 적지 못한다. 이 명령은 하지 말고, 필요하면 멈추고 보고하라."
      exit 0
    fi
    # 커밋 글은 실행되지 않는 글이다 — 확실히 커밋 글인 것만 빼고 본다.
    COMMAND="$(scv_lead_drop_commit_text "$COMMAND")"
    # rm 은 지울 곳을 하나하나 본다 — 자기 임시 폴더 안만 지우는 명령은 허가 없이 지나간다. 나머지 일은 명령 글로 가른다.
    root="$(pwd -P)"; wcwd="$root"; targets=""
    [[ -n "$WCWD" && -d "$WCWD" ]] && wcwd="$(cd "$WCWD" 2>/dev/null && pwd -P)"
    act="$(scv_lead_irreversible_kind "$COMMAND" rest)"
    if [[ -z "$act" || "$act" == "delete" ]]; then
      targets="$(scv_lead_rm_targets "$COMMAND" "$wcwd")"
      [[ -n "$act" || -z "$targets" ]] || act="rm"
    fi
    [[ -n "$act" ]] || exit 0
    # 계획 없이 맡긴 에이전트(임시 계획)도 똑같이 허가를 받는다 — 여기서만 임시 계획의 줄까지 본다.
    rows="$(lead_gate_rows)"
    [[ -n "$rows" ]] || exit 0
    # 한 부름을 두 번 검사하는 호스트가 있다(다른 플러그인이 명령을 바꾼 뒤) — 같은 부름이 이미 쓴 허가는 아직 안 쓴 것으로 보고 판정한다.
    state="$(scv_lead_ledger_state "$(scv_lead_rows_before_call "$rows" "$CALL")")"
    if [[ "$act" == "rm" ]]; then
      [[ "$(lead_temp_only "$targets" "$state")" != "1" ]] || exit 0
      act="delete"
    fi
    if [[ "$act" == "delete" && $'\n'"$state" == *$'\n'grant$'\t'"$AGENT"$'\t'* ]]; then
      # 사람의 삭제 요청이 곧 허가다 — 받은 지울 허가의 파일만 지우는 명령은 지나가고, 쓴 허가는 썼다고 적는다(파일 하나에 한 번).
      used="$(scv_lead_delete_covered "$COMMAND" "$state" "$AGENT" "$root" "$wcwd")"
      # 허가받은 파일과 함께 지우는 프로젝트 밖의 것은 자기 임시 폴더 안이어야 한다.
      others="$(while IFS= read -r g; do [[ "$g/" == "$root/"* ]] || printf '%s\n' "$g"; done <<< "$targets")"
      [[ -z "$used" || -z "$others" || "$(lead_temp_only "$others" "$state")" == "1" ]] || used=""
      if [[ -n "$used" ]]; then
        while IFS= read -r g; do
          [[ -n "$g" ]] && lead_use "$rows" grant "$g"
        done <<< "$used"
        exit 0
      fi
    fi
    why="$(scv_lead_permit_gate "$act" "$state" "$AGENT")"
    if [[ -n "$why" ]]; then
      if [[ "$act" == "delete" && $'\n'"$state" == *$'\n'grant$'\t'"$AGENT"$'\t'* ]]; then
        why="$why 받은 지울 허가는 그 파일을 rm 으로 하나씩 지울 때만 쓰인다 — 폴더를 옮긴 뒤 지우기 · 별표 같은 무늬 · 허가에 없는 파일은 덮지 않는다."
      fi
      printf '%s\n' "$why"
    else
      # 허가 하나에 일 하나 — 통과시키면서 그 허가를 썼다고 적는다.
      lead_use "$rows" "$act"
    fi
    ;;
  mark)
    # 도구 앞 훅(guard.sh gate-any)이 본 세션의 도구마다 부른다. 대화 기록은 읽지 않고 턴 폴더의 작은 파일에만 센다.
    lead_on || exit 0
    lead_unattended && exit 0
    mark="$(lead_marks_file)"
    [[ -n "$mark" && -n "$TOOL" ]] || exit 0
    # 기어 턴은 본 세션이 기어의 길을 직접 돈다 — 맡기라는 글도 싣지 않았으니 세지도 멈추지도 않는다.
    [[ -s "${mark%/*}/.gear-turn" ]] && exit 0
    kind="$(scv_lead_call_kind "$TOOL" "$KEYS" "$COMMAND" "$SCV_LEAD_AGENT_TOOL,${SCV_LEAD_SESSION_TOOL:-}" "${SCV_HELP_FIRST_ALLOW:-}" "${SCV_LEAD_SCREEN_TOOLS:-}")"
    [[ -n "$kind" ]] || exit 0
    printf '%s\n' "$kind" >> "$mark" 2>/dev/null || exit 0
    at="$(lead_setting SCV_LEAD_STOP_AT)"; [[ "$at" =~ ^[0-9]+$ ]] || at=3
    out="$(scv_lead_stop_at "$(<"$mark")" "$at")"
    [[ -n "$out" ]] || exit 0
    # 한 번에 보낸 부름들의 훅은 동시에 돌아 서로의 stopped 를 못 본다 — 저마다 번호를 덧붙이고, 맨 먼저 적힌 하나만 멈춘다.
    # 표시를 남기지 못하면 멈추지 않는다 — 같은 턴에 거듭 막지 않게.
    printf 'claim %s\n' "$$" >> "$mark" 2>/dev/null || exit 0
    [[ "$(grep -m 1 '^claim ' "$mark" 2>/dev/null)" == "claim $$" ]] || exit 0
    printf 'stopped\n' >> "$mark" 2>/dev/null && printf '%s\n' "$out"
    ;;
  edited)
    # 쓰기 훅(guard.sh)이 부른다: 뒤에서 도는 에이전트가 파일을 고치려 한다. 매 턴 글이 "고치는 파일"로 보여, 같은 파일의 말이 오면 새로
    # 띄우지 않고 그 에이전트에게 이어 말하게 한다. 에이전트 · 파일마다 한 줄이고, 길어지면 뒤의 300줄만 남긴다.
    lead_on || exit 0
    [[ -n "$AGENT" && -n "$P1" && -d "$JOURNAL" && ! -L "$JOURNAL/.lead-files" ]] || exit 0
    all=""; [[ -f "$JOURNAL/.lead-files" ]] && all="$(<"$JOURNAL/.lead-files")"
    # 절대 경로는 실제 자리로 풀어 프로젝트 기준으로 줄인다 — 훅이 잡은 폴더와 도구가 준 경로가 링크를 거쳐 서로 다른 꼴일 수 있다.
    rel="$P1"
    if [[ "$rel" == /* ]]; then
      d="$(cd "$(dirname "$rel")" 2>/dev/null && pwd -P)" && rel="$d/$(basename "$rel")"
      rel="${rel#"$(pwd -P)"/}"
    fi
    out="$(scv_lead_files_row "$all" "$AGENT" "$rel")"
    [[ -n "$out" ]] || exit 0
    if [[ "${#all}" -gt 40000 ]]; then printf '%s\n%s\n' "$(tail -n 300 <<<"$all")" "$out" > "$JOURNAL/.lead-files" 2>/dev/null || true
    else printf '%s\n' "$out" >> "$JOURNAL/.lead-files" 2>/dev/null || true; fi
    ;;
  handed)
    # 턴 끝 훅이 부른다: 이 턴이 맡기고 끝나는 턴이면 등록 · 인용 · 확인 목록을 요구하지 않는다.
    lead_on || exit 0
    mark="$(lead_marks_file)"
    [[ -n "$mark" && -f "$mark" ]] || { printf '0\n'; exit 0; }
    printf '%s\n' "$(scv_lead_handed_turn "$(<"$mark")" "${CHANGED:-0}")"
    ;;
  recap)
    lead_on || exit 0
    [[ -n "$SESSION" ]] || exit 0
    all="$(lead_rows)"
    mine=" $(scv_lead_sessions "$all" "$SESSION") "
    while IFS= read -r prev; do
      [[ -n "$prev" && "$prev" != "$SESSION" && "$mine" != *" $prev "* ]] || continue
      [[ -n "$(scv_lead_ledger_rows "$all" "$prev" "")" ]] || continue
      lead_append "$(scv_lead_ledger_row adopt "$(lead_now)" "$SESSION" "" "" "" "" "" "$prev")"
      mine="$mine$prev "
    done <<< "$(lead_prev_sessions "$TRANSCRIPT")"
    rules="$(scv_lead_rules_text "$SCV_LEAD_AGENT_TOOL")"
    [[ -z "$(lead_all_rows)" ]] && lead_unattended && rules=""
    out="$(scv_lead_recap "$(scv_lead_ledger_state "$(lead_my_rows)")" "$SCRIPT_DIR/lead.sh" "$rules")"
    [[ -n "$out" ]] && printf '%s\n' "$out"
    ;;
  ask-route)
    lead_on || exit 0
    # shellcheck source=lib/choices.sh
    source "$SCRIPT_DIR/lib/choices.sh" 2>/dev/null || exit 0
    out="$(scv_lead_ask_route "$(scv_ask_mode "$(lead_setting SCV_ASK_MODE)")" "$P1" "${P2:-1}")"
    [[ -n "$out" ]] && printf '%s\n' "$out"
    ;;
  session-notice)
    lead_on || exit 0
    out="$(scv_lead_session_notice "$P1")"
    [[ -n "$out" ]] && printf '%s\n' "$out"
    ;;
  *) echo "usage: lead.sh header|brief|turn|row|route|report-check|gate-cmd|plan-made|scope|recap|state|ask-route|session-notice …" >&2 ;;
esac
exit 0
