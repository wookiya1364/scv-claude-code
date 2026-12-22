#!/usr/bin/env bash
# record.sh — 코드를 고친 에이전트의 계획 기록을 지키는 입구: 끝 훅 대조 · 확인 에이전트의 판정 기록 · 접수 줄 · 임시 계획 붙이기.
#
#   record.sh snap       --session <S> --agent <A>              일이 시작될 때(띄움 · 이어서)의 파일 모습을 찍는다
#   record.sh receipt    --session <S> --agent <A> --note <말>  넘긴 말을 계획의 변경 이력에 접수 줄로 적는다(임시 계획이면 장부에만 있다)
#   record.sh edit-first --session <S> --agent <A> <파일>       에이전트가 코드를 고쳤다 — 임시 계획이면 계획에 붙이거나 자동으로 만든다
#   record.sh stop-check --session <S> --agent <A> [--last <끝 글>] [--transcript <에이전트 기록 파일>]
#                                                              끝 훅: 되돌릴 이유 글을 낸다(아무것도 안 내면 끝나도 된다)
#   record.sh reattach   --agent <A> <계획 이름>               잘못 붙은 접수 줄을 맞는 계획으로 옮긴다(장부도 그 계획을 따른다)
#   record.sh notice                                           지휘 세션의 다음 턴에 실을 글(한 번 읽으면 비운다)
#
# 판정과 글은 lib/plan-record.sh 의 순수함수가 하고 여기는 읽기 · 쓰기만 한다. 되돌림 한도는 SCV_RECORD_BACK_CAP(기본 2).
# 대조가 스스로 실패하면(git 없음 · 파일이 너무 많음 · 쓸 수 없음) 에이전트를 막지 않고 "확인 못 함"을 남긴다. 어떤 실패도 exit 0.
# 상태: <저널>/.record-ledger(덧붙이기만) · <저널>/.record-snap/<에이전트>(시작 때의 모습) · <저널>/.record-notice.
# 계획 20261222-wookiya1364-plan-code-match.
set -u
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" 2>/dev/null && pwd )" || exit 0
# 끄는 스위치: 설정 SCV_RECORD_CHECK=off(또는 같은 이름의 환경 변수) 이면 어느 명령도 아무것도 하지 않는다 — 찍기 · 접수 줄 · 임시 계획 붙이기 · 끝 대조 · 알림 모두.
# shellcheck source=lib/settings.sh
source "$SCRIPT_DIR/lib/settings.sh" 2>/dev/null || exit 0
# shellcheck source=lib/switch.sh
source "$SCRIPT_DIR/lib/switch.sh" 2>/dev/null || exit 0
[[ "$(scv_switch "$(settings_get SCV_RECORD_CHECK 2>/dev/null)")" == "off" ]] && exit 0
JOURNAL="${SCV_JOURNAL_DIR:-scv/journal}"
PROMOTE="${PROMOTE_DIR:-scv/promote}"
LEDGER="$JOURNAL/.lead-ledger"
RL="$JOURNAL/.record-ledger"
SNAPDIR="$JOURNAL/.record-snap"
NOTICE="$JOURNAL/.record-notice"
CAP="${SCV_RECORD_BACK_CAP:-2}"
[[ "$CAP" =~ ^[0-9]+$ ]] || CAP=2
[[ "$CAP" -le 5 ]] || CAP=5
# 확인 요청은 되돌림과 따로 센다. 앱은 끝 훅의 막기가 8번째에서 강제로 끝내므로, 되돌림 + 요청이 7을 넘지 않게 눌러 둔다
ASKCAP="${SCV_RECORD_ASK_CAP:-4}"
[[ "$ASKCAP" =~ ^[0-9]+$ ]] || ASKCAP=4
[[ "$ASKCAP" -le $((7 - CAP)) ]] || ASKCAP=$((7 - CAP))
T=$'\t'

# shellcheck source=lib/plan-record.sh
source "$SCRIPT_DIR/lib/plan-record.sh" 2>/dev/null || exit 0
# shellcheck source=lib/plan-link.sh
source "$SCRIPT_DIR/lib/plan-link.sh" 2>/dev/null || exit 0
SCV_LEAD_LIGHT=1
# shellcheck source=lib/lead.sh
source "$SCRIPT_DIR/lib/lead.sh" 2>/dev/null || exit 0

CMD="${1:-}"; [[ $# -gt 0 ]] && shift
SESSION="" AGENT="" NOTE="" LAST="" FILE="" TRANSCRIPT="" CHANGED_MODE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --session) SESSION="${2:-}"; shift 2 || shift ;;
    --agent)   AGENT="${2:-}"; shift 2 || shift ;;
    --note)    NOTE="${2:-}"; shift 2 || shift ;;
    --last)    LAST="${2:-}"; shift 2 || shift ;;
    --transcript) TRANSCRIPT="${2:-}"; shift 2 || shift ;;
    *) [[ -z "$FILE" ]] && FILE="$1"; shift ;;
  esac
done

# @effect today
# 이유: 오늘 날짜를 읽는다(SCV_TODAY 로 고정할 수 있다)
today() { printf '%s' "${SCV_TODAY:-$(date +%Y-%m-%d 2>/dev/null)}"; }

# @effect now
# 이유: 지금 시각(초)을 읽는다
now() { if [[ "${SCV_NOW:-}" =~ ^[0-9]+$ ]]; then printf '%s' "$SCV_NOW"; else date +%s 2>/dev/null || printf '0'; fi; }

# @effect rec_append
# 이유: 기록 장부의 끝에 한 줄을 덧붙인다 — 종류 · 시각 · 에이전트 · 값 셋
rec_append() {
  [[ -L "$RL" ]] && return 0
  [[ -d "$JOURNAL" ]] || mkdir -p "$JOURNAL" 2>/dev/null || return 0
  local v out="$1"; shift
  out="$out$T$(now)"
  for v in "$AGENT" "${1:-}" "${2:-}" "${3:-}"; do v="${v//$'\t'/ }"; v="${v//$'\n'/ }"; [[ -n "$v" ]] || v="-"; out="$out$T$v"; done
  printf '%s\n' "$out" >> "$RL" 2>/dev/null || true
}

# @effect notice_add
# 이유: 지휘 세션의 다음 턴에 실을 한 줄을 적는다
notice_add() {
  [[ -L "$NOTICE" ]] && return 0
  [[ -d "$JOURNAL" ]] || mkdir -p "$JOURNAL" 2>/dev/null || return 0
  printf '%s\n' "$1" >> "$NOTICE" 2>/dev/null || true
}

# @effect agent_row
# 이유: 지휘 장부에서 이 에이전트의 마지막 띄움 · 새 계획 줄의 계획과 단계를 읽는다("계획 탭 단계")
agent_row() {
  [[ -f "$LEDGER" && ! -L "$LEDGER" ]] || return 0
  LC_ALL=C awk -F'\t' -v a="$AGENT" '($1 == "launch" || $1 == "made") && $4 == a { p = $5; s = $6 } END { if (p != "") print p "\t" s }' "$LEDGER"
}

# @effect agent_notes
# 이유: 지휘 장부에서 이 에이전트에게 넘긴 말들(띄움의 일 · 다시 맡김의 말)을 읽는다
agent_notes() {
  [[ -f "$LEDGER" && ! -L "$LEDGER" ]] || return 0
  LC_ALL=C awk -F'\t' -v a="$AGENT" '($1 == "launch" && $4 == a && $7 != "-" && $7 != "") { print $7 } ($1 == "resume" && $4 == a && $9 != "-") { print $9 }' "$LEDGER"
}

# @effect git_snapshot
# 이유: git 저장소에서 바뀌었거나 새로 생겼거나 지운 파일마다 "경로 탭 내용 합계"를 낸다 — git 이 없거나 파일이 너무 많으면 실패(1)
git_snapshot() {
  command -v git >/dev/null 2>&1 || return 1
  git rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 1
  local list n f sum
  list="$(git ls-files -m -o -d --exclude-standard 2>/dev/null | LC_ALL=C sort -u)" || return 1
  n="$(printf '%s\n' "$list" | grep -c . || true)"
  [[ "${n:-0}" -le "${SCV_RECORD_MAX_FILES:-3000}" ]] || return 1
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    if [[ -f "$f" ]]; then sum="$(cksum < "$f" 2>/dev/null | LC_ALL=C awk '{print $1 "-" $2}')"; else sum="gone"; fi
    printf '%s\t%s\n' "$f" "${sum:-?}"
  done <<< "$list"
}

# @effect changed_mode
# 이유: 바뀐 파일을 어떻게 알아낼지 답한다 — git(시작 때 찍은 모습과 비교) · tool(쓰기 도구 기록) · 빈 글(알 수 없음)
changed_mode() {
  if [[ -f "$SNAPDIR/$AGENT" && ! -L "$SNAPDIR/$AGENT" ]] && git_snapshot >/dev/null 2>&1; then printf 'git'
  elif [[ -f "$JOURNAL/.lead-files" && ! -L "$JOURNAL/.lead-files" ]]; then printf 'tool'
  fi
}

# @effect changed_files
# 이유: 이 에이전트의 일이 시작된 뒤 바뀐 파일을 낸다 — 시작 때 찍은 모습과 비교(셸로 바뀐 파일도 잡힌다), 모습이 없으면 쓰기 도구 기록. 어느 쪽이 쓰였는지 CHANGED_MODE 에 둔다. 알 수 없으면 실패(1)
changed_files() {
  local now_snap base="$SNAPDIR/$AGENT"
  CHANGED_MODE=""
  if [[ -f "$base" && ! -L "$base" ]] && now_snap="$(git_snapshot)"; then
    CHANGED_MODE=git
    LC_ALL=C awk -F'\t' 'NR == FNR { old[$1] = $2; next } { if (!($1 in old) || old[$1] != $2) print $1 "\t" $2 }' "$base" <(printf '%s\n' "$now_snap")
    return 0
  fi
  if [[ -f "$JOURNAL/.lead-files" && ! -L "$JOURNAL/.lead-files" ]]; then
    CHANGED_MODE=tool
    LC_ALL=C awk -F'\t' -v a="$AGENT" '$1 == a && $2 != "" && !($2 in s) { s[$2] = 1; print $2 "\t" "tool" }' "$JOURNAL/.lead-files"
    return 0
  fi
  return 1
}

# @effect recorded_files
# 이유: 이 에이전트의 기록 줄이 있는 계획 글들을 모두 읽어 가리킨 파일을 모은다 — 기록이 장부의 계획이 아닌 곳에 쌓였어도 찾는다. 찾은 계획 이름들은 LANDED 에 둔다
recorded_files() {
  local f slug out="" got since="${1:-0}"
  LANDED=""
  for f in "$PROMOTE"/*/PLAN.md; do
    [[ -f "$f" ]] || continue
    grep -qF -- "에이전트: $AGENT" "$f" 2>/dev/null || continue
    slug="${f%/PLAN.md}"; slug="${slug##*/}"
    LANDED="$LANDED${LANDED:+ }$slug"
    got="$(scv_pr_files "$(<"$f")" "$AGENT" "$since")"
    [[ -z "$got" ]] || out="$out${out:+$'\n'}$got"
  done
  printf '%s\n' "$LANDED"
  printf '%s' "$out" | LC_ALL=C awk 'NF && !s[$0]++'
}

# @effect add_history
# 이유: 계획 폴더의 PLAN.md 변경 이력에 사건 하나를 적는다(없는 계획이면 하지 않는다)
add_history() {
  local plan="$1" entry="$2" file="$PROMOTE/$1/PLAN.md" text new
  [[ -f "$file" && ! -L "$file" ]] || return 0
  text="$(cat "$file" 2>/dev/null; printf x)"; text="${text%x}"
  new="$(scv_plan_history_add "$text" "$entry"; printf x)"; new="${new%x}"
  printf '%s' "$new" > "$file" 2>/dev/null || true
}

# @effect ask_state
# 이유: 기록 장부에서 이 에이전트의 센 값들을 읽는다 — 되돌린 횟수 · 확인 요청 횟수(일이 시작되거나 통과 · 안 맞음 뒤로 새로 센다) · 마지막 확인 요청의 번호와 합계와 판정
ask_state() {
  [[ -f "$RL" && ! -L "$RL" ]] || { printf '0|0|||||0'; return 0; }
  LC_ALL=C awk -F'\t' -v a="$AGENT" '
    $1 == "verify" { vd[$4] = $5; vv[$4] = $3; next }
    $3 != a { next }
    $1 == "run" || $1 == "pass" { backs = 0; asks = 0; nonce = ""; dig = ""; ud = ""; since = $2; next }
    $1 == "unmatched" { backs = 0; asks = 0; nonce = ""; dig = ""; ud = $4; next }
    $1 == "back" { backs++; if ($4 == "verify-diff") used[$5] = 1; next }
    $1 == "ask" { asks++; nonce = $4; dig = $5; next }
    END {
      verdict = ""
      if (nonce != "" && (nonce in vd) && vv[nonce] != a && !(nonce in used)) verdict = vd[nonce]
      print backs + 0 "|" asks + 0 "|" nonce "|" dig "|" verdict "|" ud "|" since + 0
    }' "$RL"
}

# @effect others_running
# 이유: 지휘 장부에서 이 에이전트 말고 지금 도는 에이전트가 있는지 1|0 으로 답한다
others_running() {
  [[ -f "$LEDGER" && ! -L "$LEDGER" ]] || { printf '0'; return 0; }
  LC_ALL=C awk -F'\t' -v a="$AGENT" '
    $4 == "" || $4 == "-" { next }
    ($1 == "launch" || $1 == "resume") { run[$4] = 1 }
    ($1 == "end" || $1 == "close") { run[$4] = 0 }
    END { for (k in run) if (k != a && run[k]) { print 1; exit } print 0 }' "$LEDGER"
}

# @effect tool_chunks
# 이유: 에이전트 기록 파일(JSON 줄들)에서 그 에이전트가 부른 도구의 입력만 읽는다 — 쓰기 도구의 파일 이름은 S 줄, 셸 명령은 W 줄(기록 명령 plan-link.sh · record.sh 는 뺀다). 훅이 준 글과 도구 결과는 읽지 않는다. 읽을 수 없으면 아무것도 안 낸다
tool_chunks() {
  local tp="${1:-}"
  [[ -n "$tp" && -f "$tp" && ! -L "$tp" ]] || return 0
  command -v jq >/dev/null 2>&1 || return 0
  [[ "$(wc -c < "$tp" 2>/dev/null | tr -d ' ')" -le 30000000 ]] || return 0
  jq -r 'select(.type == "assistant") | .message.content[]? | select(.type == "tool_use")
    | if (.name | test("^(Edit|Write|MultiEdit|NotebookEdit)$")) then "S\t" + ((.input.file_path // .input.notebook_path // "") | tostring)
      elif .name == "Bash" then ((.input.command // "") | tostring | gsub("[\\n\\r\\t]"; " ")) as $c | (if ($c | test("plan-link\\.sh|record\\.sh")) then empty else "W\t" + $c end)
      else empty end' "$tp" 2>/dev/null || true
}

# @effect classify_files
# 이유: 바뀐 파일마다 이 에이전트의 것인지(mine) · 다른 에이전트의 것인지(other) · 모르는지(none) 가른다 — 쓰기 기록(.lead-files)과, 이 에이전트와 장부의 다른 에이전트들의 기록 파일(같은 폴더의 agent-<번호>.jsonl)에서 도구 입력으로 읽는다
classify_files() {
  local files="${1:-}" claims="" other chunk x tdir
  if [[ -f "$JOURNAL/.lead-files" && ! -L "$JOURNAL/.lead-files" ]]; then
    claims="$(LC_ALL=C awk -F'\t' 'NR == FNR { f[$0] = 1; next } ($2 in f) { print $1 "\t" $2 "\tS" }' <(printf '%s\n' "$files") "$JOURNAL/.lead-files")"
  fi
  tdir=""; [[ -n "$TRANSCRIPT" ]] && tdir="$(dirname "$TRANSCRIPT")"
  other="$(LC_ALL=C awk -F'\t' -v a="$AGENT" '($1 == "launch" || $1 == "resume") && $4 != "" && $4 != "-" && $4 != a && !($4 in s) { s[$4] = 1; print $4 }' "$LEDGER" 2>/dev/null | head -n 30)"
  for x in "$AGENT" $other; do
    if [[ "$x" == "$AGENT" ]]; then chunk="$(tool_chunks "$TRANSCRIPT")"; elif [[ -n "$tdir" ]]; then chunk="$(tool_chunks "$tdir/agent-$x.jsonl")"; else chunk=""; fi
    [[ -n "$chunk" ]] || continue
    claims="$claims"$'\n'"$(scv_pr_claims "$x" S "$(LC_ALL=C awk -F'\t' '$1 == "S" { print $2 }' <<<"$chunk")" "$files")"
    claims="$claims"$'\n'"$(scv_pr_claims "$x" W "$(LC_ALL=C awk -F'\t' '$1 == "W" { print substr($0, 3) }' <<<"$chunk")" "$files" "$PWD")"
  done
  scv_pr_owned "$files" "$claims" "$AGENT"
}

# @effect orphan_sweep
# 이유: 함께 돌던 에이전트가 모두 끝났을 때(이 에이전트가 마지막), 주인을 모른 채 어느 계획에도 기록되지 않고 그대로 남은 파일을 지휘 세션에 한 번 알린다
orphan_sweep() {
  [[ -f "$RL" && ! -L "$RL" ]] || return 0
  [[ "$(others_running)" == 0 ]] || return 0
  local named f sum cur left="" list
  named="$(cat "$PROMOTE"/*/PLAN.md 2>/dev/null | LC_ALL=C awk '/^  - 파일: / { s = $0; sub(/^  - 파일: /, "", s); n = split(s, p, ","); for (i = 1; i != n + 1; i++) { gsub(/^[ \t]+|[ \t]+$/, "", p[i]); if (p[i] != "") print p[i] } }')"
  list="$(LC_ALL=C awk -F'\t' '$1 == "orphan" { s[$4] = $5; n[$4] = 1 } $1 == "orphan-told" { t[$4 SUBSEP $5] = 1 } END { for (f in s) if (!((f SUBSEP s[f]) in t)) print f "\t" s[f] }' "$RL" | LC_ALL=C sort)"
  while IFS=$'\t' read -r f sum; do
    [[ -n "$f" ]] || continue
    grep -qxF -- "$f" <<<"$named" && continue
    if [[ -f "$f" ]]; then cur="$(cksum < "$f" 2>/dev/null | LC_ALL=C awk '{print $1 "-" $2}')"; else cur="gone"; fi
    [[ "$cur" == "$sum" ]] || continue
    left="$left${left:+, }$f"
    rec_append orphan-told "$f" "$sum"
  done <<< "$list"
  [[ -z "$left" ]] || notice_add "[SCV 기록] 주인 모름: 에이전트들이 모두 끝났는데 어느 계획에도 기록되지 않은 채 바뀐 파일이 있다 — $left. 사람이나 지휘 세션이 고친 것이면 그대로 두어도 되고, 에이전트가 셸로 고친 것이면 계획에 적어라. 에이전트를 막지는 않았다."
}

# @effect attach_if_temp
# 이유: 이 에이전트의 계획이 임시 계획이면, 고친 파일과 받은 말로 같은 목표의 계획에 붙이거나 새 자동 계획을 만든다 — 지휘 장부에 새 계획 줄을 적고, 보관해 둔 접수 줄을 옮기고, 지휘 세션의 다음 턴에 알린다. PLAN 에 계획 이름을 둔다
attach_if_temp() {
  local files="$1" row said cands f slug text pick how n day dir
  row="$(agent_row)"; PLAN="${row%%$'\t'*}"; STEPS="${row#*$'\t'}"
  case "$PLAN" in temp-*) ;; *) return 0 ;; esac
  said="$(agent_notes | head -n 6 | tr '\n' ' ')"
  cands=""
  for f in "$PROMOTE"/*/PLAN.md; do
    [[ -f "$f" ]] || continue
    slug="${f%/PLAN.md}"; slug="${slug##*/}"
    text="$(head -c 6000 "$f" 2>/dev/null | tr '\n\t' '  ')"
    cands="$cands$slug$T$text"$'\n'
  done
  pick="$(scv_pr_attach "$cands" "$files" "$said")"
  day="$(today)"
  if [[ -n "$pick" ]]; then how="붙임"; PLAN="$pick"
  else
    how="자동으로 만듦"
    slug="${day//-/}-auto-${AGENT:0:6}"
    dir="$PROMOTE/$slug"
    if [[ ! -e "$dir/PLAN.md" ]]; then
      mkdir -p "$dir" 2>/dev/null || return 0
      scv_pr_auto_plan "$slug" "$day" "$said" > "$dir/PLAN.md" 2>/dev/null || true
    fi
    PLAN="$slug"
  fi
  [[ -f "$PROMOTE/$PLAN/PLAN.md" ]] || return 0
  [[ -L "$LEDGER" ]] || printf '%s\n' "$(scv_lead_ledger_row made "$(now)" "$SESSION" "$AGENT" "$PLAN" "" "" "" "")" >> "$LEDGER" 2>/dev/null || true
  n=0
  while IFS= read -r said; do
    [[ -n "$said" ]] || continue
    add_history "$PLAN" "$(scv_pr_receipt "$day" "$AGENT" "$said")"
    n=$((n + 1))
  done <<< "$(agent_notes)"
  notice_add "[SCV 기록] 에이전트 $AGENT 가 코드를 고쳐 임시 계획에서 계획 $PLAN 으로 갔다($how · 접수 줄 ${n}개 옮김). 잘못 붙었으면 말해 줘 — 옮긴다."
}

case "$CMD" in
  snap)
    [[ -n "$AGENT" ]] || exit 0
    mkdir -p "$SNAPDIR" 2>/dev/null || exit 0
    [[ -L "$SNAPDIR" || -L "$SNAPDIR/$AGENT" ]] && exit 0
    if snap="$(git_snapshot)"; then printf '%s\n' "$snap" > "$SNAPDIR/$AGENT" 2>/dev/null || true
    else rm -f "$SNAPDIR/$AGENT" 2>/dev/null || true; fi
    rec_append run
    ;;
  receipt)
    [[ -n "$AGENT" && -n "$NOTE" ]] || exit 0
    row="$(agent_row)"; plan="${row%%$'\t'*}"
    [[ -n "$plan" && "$plan" != temp-* && -f "$PROMOTE/$plan/PLAN.md" ]] || exit 0
    entry="$(scv_pr_receipt "$(today)" "$AGENT" "$NOTE")"
    [[ -n "$entry" ]] || exit 0
    grep -qF -- "${entry%%$'\n'*}" "$PROMOTE/$plan/PLAN.md" 2>/dev/null && exit 0
    add_history "$plan" "$entry"
    ;;
  edit-first)
    [[ -n "$AGENT" && -n "$FILE" ]] || exit 0
    FILE="${FILE#"$PWD"/}"
    case "$FILE" in scv/*|*/scv/*) exit 0 ;; esac
    row="$(agent_row)"; case "${row%%$'\t'*}" in temp-*) ;; *) exit 0 ;; esac
    attach_if_temp "$FILE"
    ;;
  stop-check)
    [[ -n "$AGENT" ]] || exit 0
    # 확인 에이전트: 장부에 띄움 줄이 없다 — 마지막 글에 열린 확인 번호가 든 판정이 있으면 훅이 직접 적는다(되돌림은 걸리지 않는다).
    if [[ -z "$(agent_row)" ]]; then
      [[ -f "$RL" && ! -L "$RL" ]] || exit 0
      while IFS="$T" read -r k t ed nonce rest; do
        [[ "$k" == ask ]] || continue
        grep -q "^verify${T}[^${T}]*${T}[^${T}]*${T}$nonce${T}" "$RL" 2>/dev/null && continue
        v="$(scv_pr_read "$LAST" "$nonce")"
        [[ -n "$v" ]] || continue
        if [[ "$ed" == "$AGENT" ]]; then continue; fi
        rec_append verify "$nonce" "$v"
      done < "$RL"
      exit 0
    fi
    row="$(agent_row)"; PLAN="${row%%$'\t'*}"; STEPS="${row#*$'\t'}"
    CHANGED_MODE="$(changed_mode)"
    if ! changed="$(changed_files)"; then rec_append unknown "바뀐 파일을 알 수 없음"; [[ -L "$LEDGER" ]] || printf '%s\n' "$(scv_lead_ledger_row unmatched "$(now)" "$SESSION" "$AGENT" "$PLAN" "-" "unknown" "" "바뀐 파일을 알 수 없음")" >> "$LEDGER" 2>/dev/null || true; notice_add "[SCV 기록] 에이전트 $AGENT: 바뀐 파일을 알 수 없어 확인 못 함(git 도 쓰기 기록도 없음)."; exit 0; fi
    allfiles="$(printf '%s\n' "$changed" | LC_ALL=C awk -F'\t' '{print $1}' | LC_ALL=C awk 'NF && $0 !~ /^scv\// && $0 !~ /\/scv\//')"
    # 주인이 분명한 파일만 이 에이전트의 일이다 — 남의 것으로 분명한 파일은 빼고, 주인을 모르는 파일은 아무도 막지 않되 장부에 남겨 마지막 에이전트가 끝날 때 한 번 알린다.
    # 쓰기 기록이 없는 곳(git 없이 쓰기 기록으로 대조하는 경우)은 이미 이 에이전트가 쓴 파일뿐이다.
    files="$allfiles"
    if [[ "$CHANGED_MODE" == git && -n "$allfiles" ]]; then
      cls="$(classify_files "$allfiles")"
      files="$(LC_ALL=C awk -F'\t' '$2 == "mine" { print $1 }' <<<"$cls")"
      while IFS= read -r f; do
        [[ -n "$f" ]] || continue
        rec_append orphan "$f" "$(grep -F -- "$f$T" <<<"$changed" | head -n 1 | cut -f2)"
      done <<< "$(LC_ALL=C awk -F'\t' '$2 == "none" { print $1 }' <<<"$cls")"
    fi
    orphan_sweep
    [[ -n "$files" ]] || exit 0
    attach_if_temp "$files"
    IFS='|' read -r backs asks nonce adig verdict_in udig since <<< "$(ask_state)"
    # 이 일을 이미 한 번 끝까지 시도했고(안 맞음) 그 뒤 바뀐 것이 없으면 다시 막지 않는다 — 이어서 시키면 새 일이다.
    digest="$(printf '%s\n' "$files" | LC_ALL=C sort -u | while IFS= read -r p; do grep -F -- "$p$T" <<<"$changed" | head -n 1; done | cksum | LC_ALL=C awk '{print $1 "-" $2}')"
    [[ -n "$udig" && "$udig" == "$digest" ]] && exit 0
    rf="$(recorded_files "$since")"
    LANDED="${rf%%$'\n'*}"
    named=""; [[ "$rf" == *$'\n'* ]] && named="${rf#*$'\n'}"
    land="${LANDED%% *}"
    if [[ -n "$land" && "$land" != "$PLAN" && "$PLAN" != temp-* && -f "$PROMOTE/$land/PLAN.md" ]]; then
      [[ -L "$LEDGER" ]] || printf '%s\n' "$(scv_lead_ledger_row made "$(now)" "$SESSION" "$AGENT" "$land" "" "" "" "")" >> "$LEDGER" 2>/dev/null || true
      notice_add "[SCV 기록] 에이전트 $AGENT 의 기록은 계획 $land 에 쌓였다(넘긴 계획은 $PLAN) — 지휘 기록을 $land 로 고쳤다."
      PLAN="$land"
    fi
    # 빠짐은 이 에이전트의 파일만으로, 남음은 바뀐 파일 전체로 본다 — 남의 파일을 적었다고 막지 않는다
    miss="$(scv_pr_diff "$files" "$named" | grep '^빠짐' || true)"
    extra="$(scv_pr_diff "$allfiles" "$named" | grep '^남음' || true)"
    [[ "$adig" == "$digest" ]] || verdict_in=""
    nfiles="$(printf '%s\n' "$files" | grep -c .)"
    v="$(scv_pr_verdict "$nfiles" "$([[ -n "$miss" ]] && echo 1 || echo 0)" "$([[ -n "$extra" ]] && echo 1 || echo 0)" "$verdict_in" "${backs:-0}" "$CAP" "${asks:-0}" "$ASKCAP")"
    step="${STEPS%%[!0-9]*}"; [[ -n "$step" && "$step" != "-" ]] || step=1
    [[ "$PLAN" == temp-* || -z "$PLAN" ]] && PLAN="${PLAN:-auto}"
    cmd="$SCRIPT_DIR/plan-link.sh"
    shared=""
    case "$v" in
      pass)
        rec_append pass "$digest"
        if [[ "$CHANGED_MODE" == tool ]]; then notice_add "[SCV 기록] 에이전트 $AGENT: 쓰기 도구로 바뀐 파일만 대조했다(git 없음 — 셸로 바뀐 파일은 가리지 못함)."; fi
        printf '%s' "$(git_snapshot 2>/dev/null)" > "$SNAPDIR/$AGENT" 2>/dev/null || true
        ;;
      back-record)
        rec_append back record
        scv_pr_reason back-record "$AGENT" "$PLAN" "$step" "$miss" "$extra" "$cmd" "" "${backs:-0}" "$CAP"
        ;;
      verify)
        newn="n$(now)${AGENT:0:4}$((${asks:-0} + 1))"
        rec_append ask "$newn" "$digest"
        vt="$(scv_pr_verify_text "$newn" "" "" "$(printf '%s' "$files" | tr '\n' ' ')")"
        scv_pr_reason verify "$AGENT" "$PLAN" "$step" "" "" "$cmd" "$vt" "${backs:-0}" "$CAP" "${asks:-0}" "$ASKCAP"
        ;;
      back-verify)
        rec_append back verify-diff "$nonce"
        scv_pr_reason back-verify "$AGENT" "$PLAN" "$step" "" "" "$cmd" "" "${backs:-0}" "$CAP"
        ;;
      unmatched)
        rec_append unmatched "$digest"
        why="되돌림 ${CAP}번에도 기록과 고친 파일이 안 맞음${miss:+ · $miss}${extra:+ · $extra}${shared:+ · $shared}"
        [[ "$verdict_in" == 다름 ]] && why="확인 에이전트가 다르다고 했고 ${CAP}번 되돌려도 안 맞음"
        [[ -z "$verdict_in" && -z "$miss$extra" ]] && why="확인 에이전트의 확인을 받지 못함(확인 요청 ${asks:-0}번에도)"
        add_history "$PLAN" "$(printf '**%s 안 맞음** — %s\n에이전트: %s\n파일: %s' "$(today)" "$why" "$AGENT" "$(printf '%s' "$files" | tr '\n' ',' | sed 's/,$//; s/,/, /g')")"
        [[ -L "$LEDGER" ]] || printf '%s\n' "$(scv_lead_ledger_row unmatched "$(now)" "$SESSION" "$AGENT" "$PLAN" "$step" "" "" "$why")" >> "$LEDGER" 2>/dev/null || true
        notice_add "[SCV 안 맞음] 에이전트 $AGENT 의 코드와 계획 기록이 안 맞는 채로 끝났다 — $why. 계획 $PLAN 에 '안 맞음' 줄을 남겼다."
        ;;
    esac
    ;;
  reattach)
    # 잘못 붙은 계획에서 접수 줄을 떼어 맞는 계획으로 옮기고, 장부가 그 계획을 따르게 한다. 파일 이름 줄은 그대로 둔다(기록이 어느 계획에 있든 대조는 모든 계획을 읽는다)
    to="${FILE:-}"
    [[ -n "$AGENT" && -n "$to" && -f "$PROMOTE/$to/PLAN.md" && ! -L "$PROMOTE/$to/PLAN.md" ]] || { echo "사용: record.sh reattach --agent <A> <계획 이름>" >&2; exit 0; }
    row="$(agent_row)"; from="${row%%$'\t'*}"
    [[ -n "$from" && "$from" != "$to" && -f "$PROMOTE/$from/PLAN.md" && ! -L "$PROMOTE/$from/PLAN.md" ]] || exit 0
    ftext="$(cat "$PROMOTE/$from/PLAN.md"; printf x)"; ftext="${ftext%x}"
    # 접수 줄 한 덩어리 = "- **… 접수**" 줄과 그 아래 들여쓴 줄들. MODE=cut 은 이 에이전트의 덩어리만(\x01 로 끊어), keep 은 나머지 글 전체를 낸다
    prog='{ ln[++n] = $0 }
      END {
        for (i = 1; i != n + 1; i = j) {
          j = i + 1; blk = ln[i]
          if (ln[i] ~ /^- \*\*/) { while (j != n + 1 && ln[j] ~ /^  /) { blk = blk "\n" ln[j]; j++ } }
          hit = (ln[i] ~ /^- \*\*[^*]* 접수\*\*/ && blk ~ ("\n  - 에이전트: " ENVIRON["AGENT_ID"] "(\n|$)"))
          if (ENVIRON["MODE"] == "cut") { if (hit) printf "%s\x01", blk }
          else if (!hit) { for (k = i; k != j; k++) print ln[k] }
        }
      }'
    moved="$(printf '%s' "$ftext" | MODE=cut AGENT_ID="$AGENT" LC_ALL=C awk "$prog")"
    [[ -n "$moved" ]] || { notice_add "[SCV 기록] 에이전트 $AGENT 의 접수 줄이 계획 $from 에 없어 옮기지 못했다."; exit 0; }
    rest="$(printf '%s' "$ftext" | MODE=keep AGENT_ID="$AGENT" LC_ALL=C awk "$prog"; printf x)"; rest="${rest%x}"
    printf '%s' "$rest" > "$PROMOTE/$from/PLAN.md" 2>/dev/null || true
    n=0
    while IFS= read -r -d $'\x01' blk; do
      [[ -n "$blk" ]] || continue
      body="${blk#- }"; head_line="${body%%$'\n'*}"
      add_history "$to" "$(printf '%s\n%s' "$head_line" "$(printf '%s' "$blk" | sed '1d; s/^  - //')")"
      n=$((n + 1))
    done <<< "$moved"
    [[ -L "$LEDGER" ]] || printf '%s\n' "$(scv_lead_ledger_row made "$(now)" "$SESSION" "$AGENT" "$to" "" "" "" "")" >> "$LEDGER" 2>/dev/null || true
    notice_add "[SCV 기록] 에이전트 $AGENT 의 접수 줄 ${n}개를 계획 $from 에서 $to 로 옮겼다."
    ;;
  notice)
    [[ -s "$NOTICE" && ! -L "$NOTICE" ]] || exit 0
    cat "$NOTICE" 2>/dev/null; : > "$NOTICE" 2>/dev/null || true
    ;;
esac
exit 0
