#!/usr/bin/env bash
# record.sh — 코드를 고친 에이전트의 계획 기록을 지키는 입구: 끝 훅 대조 · 확인 에이전트의 판정 기록 · 접수 줄 · 임시 계획 붙이기.
#
#   record.sh snap       --session <S> --agent <A> [--live yes] 일이 시작될 때(띄움 · 이어서)의 파일 모습을 찍는다 — 아직 대조를 통과하지 않은
#                                                              수정이 있거나 도는 중에 받은 말(--live yes)이면 앞의 모습을 그대로 둔다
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
SESSION="" AGENT="" NOTE="" LAST="" FILE="" TRANSCRIPT="" CHANGED_MODE="" LIVE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --session) SESSION="${2:-}"; shift 2 || shift ;;
    --agent)   AGENT="${2:-}"; shift 2 || shift ;;
    --note)    NOTE="${2:-}"; shift 2 || shift ;;
    --last)    LAST="${2:-}"; shift 2 || shift ;;
    --transcript) TRANSCRIPT="${2:-}"; shift 2 || shift ;;
    --live)    LIVE="${2:-}"; shift 2 || shift ;;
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
# 이유: 지금 폴더의 git 저장소에서 마지막 커밋과 다르거나(색인에 올린 것 포함) 새로 생겼거나 지운 파일마다 "경로 탭 내용 합계"를 낸다 — git 이 없거나 파일이 너무 많으면 실패(1)
git_snapshot() {
  command -v git >/dev/null 2>&1 || return 1
  git rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 1
  local list n f have="" gone=""
  list="$({ git -c core.quotepath=off ls-files -m -o -d --exclude-standard; git -c core.quotepath=off diff --cached --name-only --no-renames --relative HEAD; } 2>/dev/null | LC_ALL=C sort -u)"
  n="$(printf '%s\n' "$list" | grep -c . || true)"
  [[ "${n:-0}" -le "${SCV_RECORD_MAX_FILES:-3000}" ]] || return 1
  while IFS= read -r f; do
    # 빗금으로 끝나는 줄은 안에 든 다른 작업 폴더 · 저장소다 — 파일이 아니다
    [[ -n "$f" && "$f" != */ ]] || continue
    if [[ -f "$f" ]]; then have="$have$f"$'\n'; else gone="$gone$f${T}gone"$'\n'; fi
  done <<< "$list"
  { printf '%s' "$gone"
    [[ -z "$have" ]] || printf '%s' "$have" | tr '\n' '\0' | xargs -0 cksum -- 2>/dev/null | LC_ALL=C awk '{ s = $1 "-" $2; sub(/^[0-9]+ [0-9]+ /, ""); print $0 "\t" s }'
  } | LC_ALL=C sort
}

# @effect repo_layout
# 이유: git 에 물어 이 저장소의 다른 작업 폴더들을 읽는다 — PREFIX(저장소 안에서 프로젝트의 자리) · WTS(다른 작업 폴더에서 프로젝트에 해당하는 자리, 한 줄에 하나) · HEADS(각 폴더의 지금 커밋) · ROOTS(파일 이름을 프로젝트 기준으로 바꿀 때 떼는 폴더들, 첫 줄이 프로젝트)
repo_layout() {
  local out top line dir="" here
  PREFIX=""; WTS=""; HEADS=""
  here="$(pwd -P)"; ROOTS="$here"
  [[ "$PWD" == "$here" ]] || ROOTS="$ROOTS"$'\n'"=$PWD"
  [[ "$here" != /private/* ]] || ROOTS="$ROOTS"$'\n'"=${here#/private}"
  out="$(git rev-parse --show-toplevel --show-prefix 2>/dev/null)" || return 1
  top="${out%%$'\n'*}"; [[ "$out" != *$'\n'* ]] || PREFIX="${out#*$'\n'}"
  while IFS= read -r line; do
    case "$line" in
      "worktree "*) dir="${line#worktree }" ;;
      "HEAD "*) HEADS="$HEADS${line#HEAD }"$'\n' ;;
      "") [[ -n "$dir" && "$dir" != "$top" && -e "$dir/.git" ]] || { dir=""; continue; }
        line="$dir${PREFIX:+/${PREFIX%/}}"; dir=""
        [[ -d "$line" ]] || continue
        WTS="$WTS$line"$'\n'; ROOTS="$ROOTS"$'\n'"$line"
        [[ "$line" != /private/* ]] || ROOTS="$ROOTS"$'\n'"${line#/private}" ;;
    esac
  done <<< "$(git worktree list --porcelain 2>/dev/null)"$'\n'
}

# @effect take_base
# 이유: 견줄 바탕을 쓴다 — 프로젝트의 지금 모습(<에이전트>)과, 지금 있는 커밋들의 끝 번호 · 이 에이전트가 앞서 다룬 다른 작업 폴더의 모습(<에이전트>.more). git 이 없으면 지운다
take_base() {
  local snap p known="" file="$SNAPDIR/$AGENT" WTS HEADS PREFIX ROOTS
  mkdir -p "$SNAPDIR" 2>/dev/null || return 0
  [[ -L "$SNAPDIR" || -L "$file" || -L "$file.more" ]] && return 0
  if ! snap="$(git_snapshot)"; then rm -f "$file" "$file.more" 2>/dev/null; return 0; fi
  [[ ! -f "$file.more" ]] || known="$(LC_ALL=C awk -F'\t' '$1 == "root" { print $2 }' "$file.more")"
  repo_layout || true
  { { git rev-parse --all 2>/dev/null; printf '%s' "$HEADS"; } | LC_ALL=C awk 'NF && !s[$0]++ { print "tip\t" $0 }' | head -n 5000
    while IFS= read -r p; do
      [[ -n "$p" && $'\n'"$WTS" == *$'\n'"$p"$'\n'* ]] || continue
      printf 'root\t%s\n' "$p"
      (cd "$p" 2>/dev/null && git_snapshot) | LC_ALL=C awk -F'\t' -v p="$p" '{ print "file\t" p "\t" $0 }'
    done <<< "$known"
  } > "$file.more" 2>/dev/null || true
  printf '%s\n' "$snap" > "$file" 2>/dev/null || true
}

# @effect mark_seen
# 이유: 바탕을 그대로 둔 채 말을 받은 때, 그때 이미 바뀌어 있던 파일 이름을 바탕 옆(<에이전트>.more)에 seen 줄로 적는다 — 사람이 그 사이 고쳐 둔 파일이 이 에이전트의 뒤 커밋에 함께 실려도 이 에이전트의 것으로 보지 않으려고. 스스로 고친 파일은 쓰기 기록이 따로 말해 준다
mark_seen() {
  local more="$SNAPDIR/$AGENT.more" p names
  [[ -f "$more" && ! -L "$more" ]] || return 0
  names="$({ git_snapshot
    while IFS= read -r p; do [[ -z "$p" ]] || (cd "$p" 2>/dev/null && git_snapshot); done <<< "$(LC_ALL=C awk -F'\t' '$1 == "root" { print $2 }' "$more")"
  } | cut -f1)"
  names="$(LC_ALL=C awk -F'\t' 'NR == FNR { if ($1 == "seen") s[$2] = 1; next } $0 != "" && !s[$0]++ { print "seen\t" $0 }' "$more" <(printf '%s\n' "$names"))"
  [[ -z "$names" ]] || printf '%s\n' "$names" >> "$more" 2>/dev/null || true
}

# @effect touched_roots
# 이유: 이 에이전트가 다룬 다른 작업 폴더들을 낸다 — 에이전트 기록 파일과 쓰기 기록에 그 폴더의 경로(또는 ../이름)가 나온 것, 앞서 다룬 것으로 적어 둔 것
touched_roots() {
  local p pats=() seen
  [[ -n "$WTS" ]] || return 0
  while IFS= read -r p; do [[ -z "$p" ]] || pats+=(-e "$p" -e "../${p##*/}" -e "${p#/private}"); done <<< "$WTS"
  seen="$({ if [[ -n "$TRANSCRIPT" && -f "$TRANSCRIPT" && ! -L "$TRANSCRIPT" ]]; then LC_ALL=C grep -aohF "${pats[@]}" "$TRANSCRIPT"; fi
    if [[ -f "$JOURNAL/.lead-files" && ! -L "$JOURNAL/.lead-files" ]]; then LC_ALL=C awk -F'\t' -v a="$AGENT" '$1 == a { print $2 }' "$JOURNAL/.lead-files" | LC_ALL=C grep -oF "${pats[@]}"; fi
    if [[ -f "$SNAPDIR/$AGENT.more" ]]; then LC_ALL=C awk -F'\t' '$1 == "root" { print $2 }' "$SNAPDIR/$AGENT.more"; fi
  } 2>/dev/null | LC_ALL=C sort -u)"
  while IFS= read -r p; do
    [[ -n "$p" ]] || continue
    case $'\n'"$seen"$'\n' in *$'\n'"$p"$'\n'*|*$'\n'"../${p##*/}"$'\n'*|*$'\n'"${p#/private}"$'\n'*) printf '%s\n' "$p" ;; esac
  done <<< "$WTS"
}

# @effect gather_changes
# 이유: 이 에이전트의 일이 시작된 뒤 바뀐 것을 모두 모아 표로 낸다 — "이름 탭 갈래 탭 내용 탭 자리" (갈래 U = 프로젝트에서 커밋 안 함, X = 이 에이전트가 다룬 다른 작업 폴더에서 커밋 안 함, K = 그 사이 이 저장소 어디서든 새로 생긴 커밋, 자리는 "커밋 시각"). 누구 것인지는 여기서 가리지 않는다
gather_changes() {
  local snap="$1" since="$2" base="$SNAPDIR/$AGENT" p
  LC_ALL=C awk -F'\t' 'NR == FNR { old[$1] = $2; next } $1 != "" && (!($1 in old) || old[$1] != $2) { print $1 "\tU\t" $2 "\t-" }' "$base" <(printf '%s\n' "$snap")
  [[ -f "$base.more" && ! -L "$base.more" ]] || return 0
  touched_roots | while IFS= read -r p; do
    grep -qxF -- "root$T$p" "$base.more" || printf 'root\t%s\n' "$p" >> "$base.more" 2>/dev/null
    (cd "$p" 2>/dev/null && git_snapshot) | LC_ALL=C awk -F'\t' -v p="$p" 'NR == FNR { if ($1 == "file" && $2 == p) old[$3] = $4; next } $1 != "" && (!($1 in old) || old[$1] != $2) { print $1 "\tX\t" $2 "\t" p }' "$base.more" -
  done
  scv_pr_commits "$(LC_ALL=C awk -F'\t' '$1 == "tip" { print "^" $2 }' "$base.more" \
    | git -c core.quotepath=off log --ignore-missing --exclude=refs/stash --exclude='refs/scv/*' --all --stdin --cc --raw --no-abbrev --no-renames --format='@%H %ct' -n 2000 2>/dev/null)" "$since" "$PREFIX" \
    | LC_ALL=C awk -F'\t' '{ print $1 "\tK\t" $2 "\t" $3 " " $4 }'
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
# 이유: 기록 장부에서 이 에이전트의 센 값들을 읽는다 — 되돌린 횟수 · 확인 요청 횟수(일이 시작되거나 말을 받거나 통과 · 안 맞음 뒤로 새로 센다) · 마지막 확인 요청의 번호와 합계와 판정 · 놓아 준 합계 · 바탕을 찍은 시각 · 아직 끝을 보지 못한 일이 있는지(1|0 — 통과했거나 놓아 주었거나 고친 것 없이 끝났으면 0)
ask_state() {
  [[ -f "$RL" && ! -L "$RL" ]] || { printf '0|0|||||0|0'; return 0; }
  LC_ALL=C awk -F'\t' -v a="$AGENT" '
    $1 == "verify" { vd[$4] = $5; vv[$4] = $3; next }
    $3 != a { next }
    $1 == "run" || $1 == "pass" { backs = 0; asks = 0; nonce = ""; dig = ""; ud = ""; since = $2; open = ($1 == "run"); next }
    $1 == "more" { backs = 0; asks = 0; open = 1; next }
    $1 == "clean" { open = 0; next }
    $1 == "unmatched" { backs = 0; asks = 0; nonce = ""; dig = ""; ud = $4; if ($5 == "git") since = $2; open = 0; next }
    $1 == "back" { backs++; open = 1; if ($4 == "verify-diff") used[$5] = 1; next }
    $1 == "ask" { asks++; open = 1; nonce = $4; dig = $5; next }
    END {
      verdict = ""
      if (nonce != "" && (nonce in vd) && vv[nonce] != a && !(nonce in used)) verdict = vd[nonce]
      print backs + 0 "|" asks + 0 "|" nonce "|" dig "|" verdict "|" ud "|" since + 0 "|" open + 0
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
# 이유: 에이전트 기록 파일(JSON 줄들)에서 그 에이전트가 부른 도구의 입력만 읽는다 — 쓰기 도구의 파일 이름은 S 줄, 셸 명령은 W 줄(그 명령이 다른 폴더에서 시작했으면 앞에 cd 를 붙이고, 기록 명령 plan-link.sh · record.sh 부터 뒤는 뺀다). 둘째 값(일이 시작된 시각)을 주면 그 전에 쓴 파일은 O 줄로 내고 그 전 셸 명령은 뺀다. 커밋 명령은 K 줄(번호 · 시각), 셸 결과는 R 줄(번호 · 시각 · 글에 찍힌 커밋 번호). 읽을 수 없으면 아무것도 안 낸다
tool_chunks() {
  local tp="${1:-}" since="${2:-0}"
  [[ -n "$tp" && -f "$tp" && ! -L "$tp" ]] || return 0
  command -v jq >/dev/null 2>&1 || return 0
  [[ "$(wc -c < "$tp" 2>/dev/null | tr -d ' ')" -le 30000000 ]] || return 0
  # 시작 시각은 5초 봐준다 — 에이전트가 뜬 뒤에 모습을 찍는 훅이 돈다
  jq -r --argjson since "$((since - 5))" --arg here "$PWD" --arg real "$(pwd -P)" '
    (try ((.timestamp // "") | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601) catch null) as $t
    | (.cwd // "") as $d
    | .type as $k
    | (.message.content | if type == "array" then .[] else empty end)
    | if $k == "assistant" and .type == "tool_use" then
        if (.name | test("^(Edit|Write|MultiEdit|NotebookEdit)$")) then
          (if $t != null and $t < $since then "O\t" else "S\t" end) + ((.input.file_path // .input.notebook_path // "") | tostring)
        elif .name == "Bash" then
          ((.input.command // "") | tostring | gsub("[\\n\\r\\t]"; " ")) as $c
          | (if $c | test("git( +-[cC] +[^ ]+| +-[^ ]+)* +commit( |$)") then "K\t\(.id // "")\t\($t // 0 | floor)" else empty end),
            (if $t != null and $t < $since then empty
             else "W\t" + (if $d == "" or $d == $here or $d == $real then "" else "cd \($d) ; " end)
               + ($c | sub("(plan-link|record)\\.sh[\"\u0027]? +(progress|append|receipt|snap|edit-first|stop-check|reattach|notice)( .*)?$"; "")) end)
        else empty end
      elif $k == "user" and .type == "tool_result" then
        (.content | if type == "array" then (map(.text? // "") | join("\n")) else tostring end) as $r
        | "R\t\(.tool_use_id // "")\t\($t // 0 | floor)\t" + ([$r | scan("(?:^|\n)\\[[^\\]\n]+ ([0-9a-f]{7,40})\\] ") | .[0]] | join(","))
      else empty end' "$tp" 2>/dev/null || true
}

# @effect written_names
# 이유: 쓰기 도구가 받은 경로들을 프로젝트 기준 이름으로 바꿔 바뀐 파일 가운데 있는 것만 낸다 — 링크를 거친 경로는 파일 시스템에서 풀고, 이제 없는 폴더(지운 작업 폴더)의 경로는 끝 이름들이 맞는 것으로 본다. 다른 저장소의 파일은 안 낸다
written_names() {
  local paths="$1" files="$2" p d out="" gone=""
  while IFS= read -r p; do
    [[ -n "$p" ]] || continue
    if [[ "$p" == /* ]]; then
      if d="$(cd "${p%/*}/" 2>/dev/null && pwd -P)"; then p="$(scv_pr_canon "$d/${p##*/}" "$ROOTS")"; else gone="$gone$p"$'\n'; continue; fi
    fi
    out="$out$p"$'\n'
  done <<< "$(scv_pr_canon "$paths" "$ROOTS" | LC_ALL=C sort -u)"
  [[ -z "$gone" ]] || out="$out$(scv_pr_claims x S "$gone" "$files" | cut -f2)"
  LC_ALL=C awk 'NR == FNR { f[$0] = 1; next } $0 != "" && ($0 in f) && !s[$0]++' <(printf '%s\n' "$files") <(printf '%s\n' "$out")
}

# @effect classify_files
# 이유: 바뀐 파일마다 이 에이전트의 것인지(mine) · 다른 에이전트의 것인지(other) · 모르는지(none) 가른다 — 쓰기 기록(.lead-files)과, 이 에이전트와 장부의 다른 에이전트들의 기록 파일(같은 폴더의 agent-<번호>.jsonl)에서 도구 입력으로 읽고, 이 에이전트가 스스로 한 커밋도 본다. 받는 값은 gather_changes 의 표와 일이 시작된 시각
classify_files() {
  local tbl="$1" since="${2:-0}" files near far claims="" other chunk x tdir rows old wrote own t base="$SNAPDIR/$AGENT"
  files="$(LC_ALL=C awk -F'\t' '!s[$1]++ { print $1 }' <<<"$tbl")"
  near="$(LC_ALL=C awk -F'\t' '$2 == "U" && !s[$1]++ { print $1 }' <<<"$tbl")"
  far="$(LC_ALL=C awk -F'\t' '$2 == "U" { u[$1] = 1 } { n[NR] = $1 } END { for (i = 1; i != NR + 1; i++) if (!(n[i] in u) && !s[n[i]]++) print n[i] }' <<<"$tbl")"
  chunk="$(tool_chunks "$TRANSCRIPT" "$since")"
  if [[ -f "$JOURNAL/.lead-files" && ! -L "$JOURNAL/.lead-files" ]]; then
    # 쓰기 기록에는 시각이 없다 — 에이전트 기록 파일이 "앞 일에서만 썼다"고 말하는 파일은 이번 일의 것으로 세지 않는다
    old="$(written_names "$(LC_ALL=C awk -F'\t' '$1 == "O" { print $2 }' <<<"$chunk")" "$files")"
    rows="$(paste <(cut -f1 "$JOURNAL/.lead-files") <(scv_pr_canon "$(cut -f2 "$JOURNAL/.lead-files")" "$ROOTS"))"
    claims="$(LC_ALL=C awk -F'\t' -v me="$AGENT" '$0 == "\036" { part++; next } part == 0 { f[$0] = 1; next } part == 1 { o[$0] = 1; next } ($2 in f) && !($1 == me && ($2 in o)) { print $1 "\t" $2 "\tS" }' <<<"$files"$'\n\036\n'"$old"$'\n\036\n'"$rows")"
  fi
  tdir=""; [[ -n "$TRANSCRIPT" ]] && tdir="$(dirname "$TRANSCRIPT")"
  # 최근에 맡은 순서로 30명까지, 이 에이전트의 일이 시작된 뒤에도 움직인 에이전트만 읽는다 — 그 전에 끝난 에이전트는 그 뒤의 변화를 만들 수 없다
  other="$(LC_ALL=C awk -F'\t' -v a="$AGENT" '($1 == "launch" || $1 == "resume") && $4 != "" && $4 != "-" && $4 != a { l[$4] = NR } END { for (k in l) print l[k] "\t" k }' "$LEDGER" 2>/dev/null | LC_ALL=C sort -rn | head -n 30 | cut -f2)"
  for x in "$AGENT" $other; do
    if [[ "$x" != "$AGENT" ]]; then
      t="$tdir/agent-$x.jsonl"
      [[ -n "$tdir" && -f "$t" && ! "$base" -nt "$t" ]] || continue
      chunk="$(tool_chunks "$t")"
    fi
    [[ -n "$chunk" ]] || continue
    wrote="$(written_names "$(LC_ALL=C awk -F'\t' '$1 == "S" { print $2 }' <<<"$chunk")" "$files")"
    [[ -z "$wrote" ]] || claims="$claims"$'\n'"$(LC_ALL=C awk -v x="$x" '{ print x "\t" $0 "\tS" }' <<<"$wrote")"
    wrote="$(LC_ALL=C awk -F'\t' '$1 == "W" { print substr($0, 3) }' <<<"$chunk")"
    claims="$claims"$'\n'"$(scv_pr_claims "$x" W "$wrote" "$near" "$ROOTS")"$'\n'"$(scv_pr_claims "$x" W "$wrote" "$far" "$ROOTS" 1)"
    [[ "$x" == "$AGENT" ]] || continue
    own="$(scv_pr_own_commits "$(LC_ALL=C awk -F'\t' '$1 == "K" || $1 == "R"' <<<"$chunk")" "$(LC_ALL=C awk -F'\t' '$2 == "K" { split($4, p, " "); if (!s[p[1]]++) print p[1] "\t" p[2] }' <<<"$tbl")")"
    [[ -n "$own" ]] || continue
    # 일을 시작할 때(또는 말을 받은 때) 이미 바뀌어 있던 파일은 커밋에 함께 실렸어도 이 에이전트의 것으로 보지 않는다
    claims="$claims"$'\n'"$(LC_ALL=C awk -F'\t' -v a="$AGENT" '$0 == "\036" { part++; next } part == 0 { c[$0] = 1; next } part == 1 { d[$1] = 1; next } part == 2 { if ($1 == "file") d[$3] = 1; if ($1 == "seen") d[$2] = 1; next } $2 == "K" { split($4, p, " "); if ((p[1] in c) && !($1 in d)) print a "\t" $1 "\tC" }' <<<"$own"$'\n\036\n'"$(<"$base")"$'\n\036\n'"$(cat "$base.more" 2>/dev/null)"$'\n\036\n'"$tbl")"
  done
  scv_pr_owned "$files" "$claims" "$AGENT"
}

# @effect content_digest
# 이유: 이 에이전트의 파일들이 지금 담은 내용의 합계를 파일 시스템과 git 에서 읽어 낸다 — 커밋 안 한 파일은 git 의 내용 번호를 계산하고 커밋한 파일은 커밋의 번호를 쓰므로, 확인받은 내용을 그대로 커밋만 하면 합계가 같다
content_digest() {
  local files="$1" tbl="$2" pick here="$PWD"
  if [[ "$CHANGED_MODE" != git ]]; then
    LC_ALL=C awk 'NR == FNR { f[$0] = 1; next } { split($0, p, "\t") } (p[1] in f)' <(printf '%s\n' "$files") <(printf '%s\n' "$tbl") | LC_ALL=C sort -u | cksum | LC_ALL=C awk '{print $1 "-" $2}'
    return 0
  fi
  # 파일마다: 커밋 안 한 것이 있으면 그것들(P 줄 = 읽을 경로), 없으면 가장 새 커밋의 내용(D 줄)
  pick="$(LC_ALL=C awk -F'\t' -v here="$here" '
    NR == FNR { f[$0] = 1; next }
    !($1 in f) { next }
    $2 != "K" { live[$1] = 1; if ($3 == "gone") print "D\t" $1 "\tgone"; else print "P\t" $1 "\t" ($4 == "-" ? here : $4) "/" $1; next }
    !($1 in k) { k[$1] = $3 }
    END { for (n in k) if (!(n in live)) print "D\t" n "\t" k[n] }' <(printf '%s\n' "$files") <(printf '%s\n' "$tbl"))"
  { LC_ALL=C awk -F'\t' '$1 == "D" { print $2 "\t" $3 }' <<<"$pick"
    paste <(LC_ALL=C awk -F'\t' '$1 == "P" { print $2 }' <<<"$pick") <(LC_ALL=C awk -F'\t' '$1 == "P" { print $3 }' <<<"$pick" | git hash-object --stdin-paths 2>/dev/null)
  } | LC_ALL=C awk 'NF' | LC_ALL=C sort -u | cksum | LC_ALL=C awk '{print $1 "-" $2}'
}

# @effect orphan_sweep
# 이유: 함께 돌던 에이전트가 모두 끝났을 때(이 에이전트가 마지막), 주인을 모른 채 어느 계획에도 기록되지 않고 그대로 남은 파일을 지휘 세션에 한 번 알린다
orphan_sweep() {
  [[ -f "$RL" && ! -L "$RL" ]] || return 0
  [[ "$(others_running)" == 0 ]] || return 0
  local named f sum at cur left="" list
  named="$(cat "$PROMOTE"/*/PLAN.md 2>/dev/null | LC_ALL=C awk '/^  - 파일: / { s = $0; sub(/^  - 파일: /, "", s); n = split(s, p, ","); for (i = 1; i != n + 1; i++) { gsub(/^[ \t]+|[ \t]+$/, "", p[i]); if (p[i] != "") print p[i] } }')"
  list="$(LC_ALL=C awk -F'\t' '$1 == "orphan" { s[$4] = $5; w[$4] = ($6 == "") ? "-" : $6 } $1 == "orphan-told" { t[$4 SUBSEP $5] = 1 } END { for (f in s) if (!((f SUBSEP s[f]) in t)) print f "\t" s[f] "\t" w[f] }' "$RL" | LC_ALL=C sort)"
  while IFS=$'\t' read -r f sum at; do
    [[ -n "$f" ]] || continue
    grep -qxF -- "$f" <<<"$named" && continue
    # 다른 작업 폴더의 파일은 그 폴더에서 본다
    at="${at#-}"; at="${at:+$at/}$f"
    if [[ -f "$at" ]]; then cur="$(cksum < "$at" 2>/dev/null | LC_ALL=C awk '{print $1 "-" $2}')"; else cur="gone"; fi
    [[ "$cur" == "$sum" ]] || continue
    left="$left${left:+, }$at"
    rec_append orphan-told "$f" "$sum"
  done <<< "$list"
  [[ -z "$left" ]] || notice_add "[SCV 기록] 주인 모름: 에이전트들이 모두 끝났는데 어느 계획에도 기록되지 않은 채 바뀐 파일이 있다 — $left. 사람이나 지휘 세션이 고친 것이면 그대로 두어도 되고, 에이전트가 셸로 고친 것이면 계획에 적어라. 에이전트를 막지는 않았다."
}

# @effect plan_open
# 이유: 계획 파일을 읽어 할 일이 남았는지 본다 — 완료 · 폐기 · 보관이거나 단계가 모두 끝났거나 사람의 확인만 기다리면 실패(1). 가르는 법은 계획 마무리(settle)와 같은 함수다
plan_open() {
  local text; text="$(cat "$1" 2>/dev/null)"
  case "$(scv_plan_fm_get "$text" status)" in done|obsolete|archived|superseded) return 1 ;; esac
  [[ "$(scv_plan_settle_verdict "$text")" == 그대로 ]]
}

# @effect plans_naming
# 이유: 계획 글들을 처음부터 끝까지 한 번에 읽어, 고친 파일의 이름이 온전히 나오는 계획을 "계획 탭 파일 이름" 줄로 낸다 — 가르는 법은 scv_pr_file_named 와 같다(앞뒤에 이름을 잇는 글자가 붙으면 다른 파일)
plans_naming() {
  local f; local -a list=()
  for f in "$PROMOTE"/*/PLAN.md; do [[ ! -f "$f" ]] || list+=("$f"); done
  [[ -n "$1" && ${#list[@]} -gt 0 ]] || return 0
  printf '%s\n' "$1" | LC_ALL=C awk '
    FNR == 1 { file++; if (file != 1) { k = split(FILENAME, p, "/"); slug = p[k - 1] } }
    file == 1 { k = split($0, p, "/"); if (p[k] != "" && !(p[k] in have)) { have[p[k]] = 1; name[++n] = p[k] } ; next }
    { for (i = 1; i <= n; i++) {
        if ((slug, i) in done || !index($0, name[i])) continue
        rest = $0; last = ""
        while ((at = index(rest, name[i])) != 0) {
          if (at > 1) last = substr(rest, at - 1, 1)
          rest = substr(rest, at + length(name[i]))
          if (last !~ /[A-Za-z0-9_.-]/ && rest !~ /^[A-Za-z0-9_-]/) { done[slug, i] = 1; print slug "\t" name[i]; break }
          last = substr(name[i], length(name[i]), 1)
        }
      } }' - "${list[@]}" 2>/dev/null
}

# @effect attach_if_temp
# 이유: 이 에이전트의 계획이 임시 계획이면, 고친 파일과 받은 말로 같은 목표의 할 일이 남은 계획에 붙이거나, 확실하지 않으면 새 자동 계획을 만든다 — 지휘 장부에 새 계획 줄을 적고, 보관해 둔 접수 줄을 옮기고, 지휘 세션의 다음 턴에 알린다. PLAN 에 계획 이름을 둔다
attach_if_temp() {
  local files="$1" row said cands f slug text pick how n day dir named
  row="$(agent_row)"; PLAN="${row%%$'\t'*}"; STEPS="${row#*$'\t'}"
  case "$PLAN" in temp-*) ;; *) return 0 ;; esac
  said="$(agent_notes | head -n 6 | tr '\n' ' ')"
  # 낱말은 계획 글의 앞부분에서만, 파일 이름은 전체에서 찾는다 — 어느 파일을 고쳤는지는 뒤쪽의 변경 이력에 적힌다
  named="$(plans_naming "$files")"
  cands=""
  for f in "$PROMOTE"/*/PLAN.md; do
    [[ -f "$f" ]] || continue
    slug="${f%/PLAN.md}"; slug="${slug##*/}"
    text="$(head -c 6000 "$f" 2>/dev/null | tr '\n\t' '  ')"
    [[ $'\n'"$named" != *$'\n'"$slug$T"* ]] || text="$text $(LC_ALL=C awk -F'\t' -v s="$slug" '$1 == s { printf "%s ", $2 }' <<<"$named")"
    cands="$cands$slug$T$text"$'\n'
  done
  # 할 일이 남지 않은 계획은 뺀다 — 단계를 읽는 일은 점수가 된 계획에만 한다(계획이 많아도 느려지지 않게)
  text=""
  while IFS="$T" read -r n slug; do
    [[ -n "$slug" ]] || continue
    plan_open "$PROMOTE/$slug/PLAN.md" && text="$text$n$T$slug"$'\n'
  done <<< "$(scv_pr_attach_scores "$cands" "$files" "$said")"
  pick="$(scv_pr_attach "$text")"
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
    # 아직 끝을 보지 못한 일이 있거나(앞의 수정이 대조를 통과하지 않음) 도는 중에 받은 말이면 바탕을 다시 찍지 않는다 — 다시 찍으면 앞의 수정이 기록 없이 끝난다
    IFS='|' read -r _ _ _ _ _ _ since open <<< "$(ask_state)"
    keep=""; if [[ "${open:-0}" == 1 || ( "$LIVE" == yes && "${since:-0}" != 0 ) ]]; then keep=1; fi
    if [[ -n "$keep" && -f "$SNAPDIR/$AGENT" && ! -L "$SNAPDIR" && ! -L "$SNAPDIR/$AGENT" ]]; then mark_seen; rec_append more; exit 0; fi
    take_base
    [[ -d "$SNAPDIR" && ! -L "$SNAPDIR" && ! -L "$SNAPDIR/$AGENT" ]] || exit 0
    # git 이 없어 바탕도 없으면(쓰기 기록으로 대조) 이어지는 일로만 적는다
    if [[ -n "$keep" && ! -f "$SNAPDIR/$AGENT" ]]; then rec_append more; else rec_append run; fi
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
    IFS='|' read -r backs asks nonce adig verdict_in udig since open <<< "$(ask_state)"
    # 바뀐 파일을 알아내는 길: 시작 때 찍은 모습과 비교(셸로 바뀐 것 · 커밋한 것 · 다른 작업 폴더의 것까지), 모습이 없으면 쓰기 도구 기록, 둘 다 없으면 알 수 없음
    CHANGED_MODE=""; changed=""
    if [[ -f "$SNAPDIR/$AGENT" && ! -L "$SNAPDIR/$AGENT" ]] && snap="$(git_snapshot)"; then
      CHANGED_MODE=git; repo_layout || true
      changed="$(gather_changes "$snap" "${since:-0}")"
    elif [[ -f "$JOURNAL/.lead-files" && ! -L "$JOURNAL/.lead-files" ]]; then
      CHANGED_MODE=tool
      changed="$(LC_ALL=C awk -F'\t' -v a="$AGENT" '$1 == a && $2 != "" && !($2 in s) { s[$2] = 1; print $2 "\ttool" }' "$JOURNAL/.lead-files")"
    fi
    changed="$(LC_ALL=C awk -F'\t' '$1 != "" && $1 !~ /^scv\// && $1 !~ /\/scv\//' <<<"$changed")"
    if [[ -z "$CHANGED_MODE" ]]; then rec_append unknown "바뀐 파일을 알 수 없음"; [[ -L "$LEDGER" ]] || printf '%s\n' "$(scv_lead_ledger_row unmatched "$(now)" "$SESSION" "$AGENT" "$PLAN" "-" "unknown" "" "바뀐 파일을 알 수 없음")" >> "$LEDGER" 2>/dev/null || true; notice_add "[SCV 기록] 에이전트 $AGENT: 바뀐 파일을 알 수 없어 확인 못 함(git 도 쓰기 기록도 없음)."; exit 0; fi
    allfiles="$(LC_ALL=C awk -F'\t' '$1 != "" && !s[$1]++ { print $1 }' <<<"$changed")"
    # 주인이 분명한 파일만 이 에이전트의 일이다 — 남의 것으로 분명한 파일은 빼고, 주인을 모르는 파일은 아무도 막지 않되 장부에 남겨 마지막 에이전트가 끝날 때 한 번 알린다.
    # 쓰기 기록이 없는 곳(git 없이 쓰기 기록으로 대조하는 경우)은 이미 이 에이전트가 쓴 파일뿐이다.
    files="$allfiles"
    if [[ "$CHANGED_MODE" == git && -n "$allfiles" ]]; then
      cls="$(classify_files "$changed" "${since:-0}")"
      files="$(LC_ALL=C awk -F'\t' '$2 == "mine" { print $1 }' <<<"$cls")"
      # 커밋으로만 보이는 것은 남이 커밋했거나 받아 온 것이라 주인 모름으로 남기지 않고, 다른 작업 폴더의 것은 일이 시작된 뒤에 쓰인 파일만 남긴다
      while IFS="$T" read -r f sum at; do
        [[ -n "$f" ]] || continue
        if [[ "$at" != - ]]; then [[ "$at/$f" -nt "$SNAPDIR/$AGENT" ]] || continue; fi
        rec_append orphan "$f" "$sum" "$at"
      done <<< "$(LC_ALL=C awk -F'\t' 'NR == FNR { if ($2 == "none") n[$1] = 1; next } ($1 in n) && $2 != "K" && !s[$1]++ { print $1 "\t" $3 "\t" $4 }' <(printf '%s\n' "$cls") <(printf '%s\n' "$changed"))"
    fi
    orphan_sweep
    # 이 에이전트의 것이 없으면 끝을 본 것이다 — 뒤에 말로 깨우면 그때의 모습이 새 바탕이다
    if [[ -z "$files" ]]; then [[ "${open:-0}" != 1 ]] || rec_append clean; exit 0; fi
    attach_if_temp "$files"
    # 이 일을 이미 한 번 끝까지 시도했고(안 맞음) 그 뒤 바뀐 것이 없으면 다시 막지 않는다 — 이어서 시키면 새 일이다.
    digest="$(content_digest "$files" "$changed")"
    [[ -n "$udig" && "$udig" == "$digest" ]] && exit 0
    rf="$(recorded_files "$since")"
    LANDED="${rf%%$'\n'*}"
    named=""; [[ "$rf" == *$'\n'* ]] && named="${rf#*$'\n'}"
    # 전체 경로로 적었거나 다른 작업 폴더의 경로로 적었어도 같은 파일이면 맞는 것으로 본다
    [[ "$CHANGED_MODE" != git ]] || named="$(scv_pr_canon "$named" "$ROOTS")"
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
        take_base
        ;;
      back-record)
        rec_append back record
        scv_pr_reason back-record "$AGENT" "$PLAN" "$step" "$miss" "$extra" "$cmd" "" "${backs:-0}" "$CAP" "" "" "$PWD"
        ;;
      verify)
        newn="n$(now)${AGENT:0:4}$((${asks:-0} + 1))"
        rec_append ask "$newn" "$digest"
        vt="$(scv_pr_verify_text "$newn" "" "" "$(printf '%s' "$files" | tr '\n' ' ')$(scv_pr_places "$files" "$changed")")"
        scv_pr_reason verify "$AGENT" "$PLAN" "$step" "" "" "$cmd" "$vt" "${backs:-0}" "$CAP" "${asks:-0}" "$ASKCAP"
        ;;
      back-verify)
        rec_append back verify-diff "$nonce"
        scv_pr_reason back-verify "$AGENT" "$PLAN" "$step" "" "" "$cmd" "" "${backs:-0}" "$CAP"
        ;;
      unmatched)
        rec_append unmatched "$digest" "$CHANGED_MODE"
        why="되돌림 ${CAP}번에도 기록과 고친 파일이 안 맞음${miss:+ · $miss}${extra:+ · $extra}${shared:+ · $shared}"
        [[ "$verdict_in" == 다름 ]] && why="확인 에이전트가 다르다고 했고 ${CAP}번 되돌려도 안 맞음"
        [[ -z "$verdict_in" && -z "$miss$extra" ]] && why="확인 에이전트의 확인을 받지 못함(확인 요청 ${asks:-0}번에도)"
        add_history "$PLAN" "$(printf '**%s 안 맞음** — %s\n에이전트: %s\n파일: %s' "$(today)" "$why" "$AGENT" "$(printf '%s' "$files" | tr '\n' ',' | sed 's/,$//; s/,/, /g')")"
        [[ -L "$LEDGER" ]] || printf '%s\n' "$(scv_lead_ledger_row unmatched "$(now)" "$SESSION" "$AGENT" "$PLAN" "$step" "" "" "$why")" >> "$LEDGER" 2>/dev/null || true
        notice_add "[SCV 안 맞음] 에이전트 $AGENT 의 코드와 계획 기록이 안 맞는 채로 끝났다 — $why. 계획 $PLAN 에 '안 맞음' 줄을 남겼다."
        # 놓아 준 수정은 다시 묻지 않는다 — 지금 모습이 새 바탕이다
        [[ "$CHANGED_MODE" != git ]] || take_base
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
