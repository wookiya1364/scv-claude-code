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
#   record.sh shape      --agent <A> <계획> --title <제목> --goal <목표>… --step "상태|글"… | --same
#                                                              저절로 만든 계획의 제목 · 목표 · 단계를 실제 한 일로 고쳐 쓴다(사람이 쓴 계획은 거절)
#   record.sh notice                                           지휘 세션의 다음 턴에 실을 글(한 번 읽으면 비운다)
#   record.sh renew      --session <S>                         SCV 를 껐다가 다시 켰다(power.sh) — 이 세션에서 도는 에이전트마다 지금 모습을
#                                                              새 바탕으로 찍는다. 꺼져 있던 동안 바뀐 파일을 적으라고 되돌리지 않게
#
# 판정과 글은 lib/plan-record.sh 의 순수함수가 하고 여기는 읽기 · 쓰기만 한다. 되돌림 한도는 SCV_RECORD_BACK_CAP(기본 2).
# 대조가 스스로 실패하면(git 없음 · 파일이 너무 많음 · 쓸 수 없음) 에이전트를 막지 않고 "확인 못 함"을 남긴다. 어떤 실패도 exit 0.
# 끝 대조는 SCV_RECORD_LIMIT(기본 7)초 안에 끝낸다. 넘으면 스스로 멈추고 "확인 못 함"을 적는다 — 말없이 빠지지 않는다.
# 상태: <저널>/.record-ledger(덧붙이기만) · <저널>/.record-snap/<에이전트>(시작 때의 모습) · <저널>/.record-snap/.sums(안 바뀐 파일을
#   다시 읽지 않게 적어 둔 합계) · .record-snap/.tools/(큰 에이전트 기록 파일을 이어 읽은 것) · .record-snap/<에이전트>.tool(git 으로 못
#   견줄 때의 바탕) · .record-snap/<에이전트>.owed(안 맞은 채 끝나 맞춰야 할 파일) · <저널>/.record-notice.
# 계획 20261222-wookiya1364-plan-code-match · 20261223-wookiya1364-end-check-in-time.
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
# 파일 합계의 저장 자리 — 다른 작업 폴더로 옮겨 가서 읽어도 같은 파일을 쓰게 전체 경로로 둔다
SUMS="$SNAPDIR/.sums"; [[ "$SUMS" == /* ]] || SUMS="$PWD/$SUMS"
# 끝 대조의 자체 제한(초). 호스트의 훅 제한(래퍼가 10초로 건다)보다 짧아야 한다 — 훅이 먼저 끊기면 끝 줄도 "확인 못 함"도 남지 않는다
REC_AT=""
LIMIT="${SCV_RECORD_LIMIT:-7}"
[[ "$LIMIT" =~ ^[1-9][0-9]*$ ]] || LIMIT=7
# 훅이 여기까지 오는 데 이미 쓴 시간(초)은 뺀다 — 바쁜 컴퓨터에서 앞부분이 느리면 그만큼 일찍 멈춘다. 적어도 1초는 본다
if [[ "${SCV_RECORD_SPENT:-}" =~ ^[1-9][0-9]?$ ]]; then LIMIT=$((LIMIT - SCV_RECORD_SPENT)); [[ "$LIMIT" -ge 1 ]] || LIMIT=1; fi
unset SCV_RECORD_SPENT

# shellcheck source=lib/text.sh
source "$SCRIPT_DIR/lib/text.sh" 2>/dev/null || exit 0
# shellcheck source=lib/plan-record.sh
source "$SCRIPT_DIR/lib/plan-record.sh" 2>/dev/null || exit 0
# shellcheck source=lib/plan-link.sh
source "$SCRIPT_DIR/lib/plan-link.sh" 2>/dev/null || exit 0
SCV_LEAD_LIGHT=1
# shellcheck source=lib/lead.sh
source "$SCRIPT_DIR/lib/lead.sh" 2>/dev/null || exit 0

CMD="${1:-}"; [[ $# -gt 0 ]] && shift
SESSION="" AGENT="" NOTE="" LAST="" FILE="" TRANSCRIPT="" CHANGED_MODE="" LIVE="" TITLE="" GOALS="" SHAPES="" SAME=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --session) SESSION="${2:-}"; shift 2 || shift ;;
    --agent)   AGENT="${2:-}"; shift 2 || shift ;;
    --note)    NOTE="${2:-}"; shift 2 || shift ;;
    --last)    LAST="${2:-}"; shift 2 || shift ;;
    --transcript) TRANSCRIPT="${2:-}"; shift 2 || shift ;;
    --live)    LIVE="${2:-}"; shift 2 || shift ;;
    --title)   TITLE="${2:-}"; shift 2 || shift ;;
    --goal)    GOALS="$GOALS${GOALS:+$'\n'}${2:-}"; shift 2 || shift ;;
    --step)    SHAPES="$SHAPES${SHAPES:+$'\n'}${2:-}"; shift 2 || shift ;;
    --same)    SAME=1; shift ;;
    *)[[ -z "$FILE" ]] && FILE="$1"; shift ;;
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
  # 여러 줄을 이어 적는 곳은 REC_AT 에 시각을 한 번만 읽어 둔다 — 줄마다 읽으면 수백 줄에 초가 걸린다
  out="$out$T${REC_AT:-$(now)}"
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

# @effect sum_part
# 이유: "묶음 탭 이름표 탭 경로" 줄들 가운데 넷으로 나눈 한 몫의 파일을 읽어 cksum 줄을 낸다
sum_part() {
  LC_ALL=C awk -v i="$1" 'NR % 4 == i { sub(/^[^\t]*\t[^\t]*\t/, ""); print }' <<<"$2" | tr '\n' '\0' | xargs -0 cksum -- 2>/dev/null
}

# @effect sum_batch
# 이유: "묶음 탭 이름표 탭 경로" 줄들의 파일을 넷이 함께 읽어 "이름표 탭 합계 탭 경로" 를 낸다 — 그 사이 없어진 파일은 줄이 빠진다
sum_batch() {
  LC_ALL=C awk 'NR == FNR { sub(/^[^\t]*\t/, ""); k = $0; sub(/\t.*/, "", k); sub(/^[^\t]*\t/, ""); tag[$0] = k; next }
    { s = $1 "-" $2; sub(/^[0-9]+ [0-9]+ /, ""); if ($0 in tag) print tag[$0] "\t" s "\t" $0 }' <(printf '%s\n' "$1") \
    <(cat <(sum_part 0 "$1") <(sum_part 1 "$1") <(sum_part 2 "$1") <(sum_part 3 "$1"))
}

# @effect file_sums
# 이유: 표준 입력의 파일(한 줄에 하나)마다 "경로 탭 내용 합계"를 낸다. 이름표(파일 번호 · 크기 · 내용과 상태가 바뀐 시각 — 맥의 stat 은 장치 번호를 읽는 데 파일 수천 개에 1초가 넘게 걸려 뺐다)가 그대로인 파일은 다시 읽지 않고 저장한 합계를 쓴다 — 커밋 안 한 그림이 몇 GB 쌓이면 읽기만으로 훅의 제한을 넘긴다. 새 합계는 1GB 쯤마다 저장하므로 도중에 끊겨도 다음에는 그 뒤부터 읽는다
file_sums() {
  local paths fmt tagged stamp miss n got
  paths="$(cat)"; stamp="$(date +%s 2>/dev/null || printf 0)"
  [[ -d "$SNAPDIR" ]] || mkdir -p "$SNAPDIR" 2>/dev/null
  if stat -c '%i' / >/dev/null 2>&1; then fmt=(-c "%i:%s:%.Y:%.Z$T%n"); else fmt=(-f "%i:%z:%Fm:%Fc$T%N"); fi
  tagged="$(printf '%s\n' "$paths" | tr '\n' '\0' | xargs -0 stat "${fmt[@]}" -- 2>/dev/null)"
  # H 줄 = 저장한 합계를 쓴다, M 줄 = 읽는다(묶음 번호 · 이름표 · 경로). 상태가 바뀐 시각에 소수점 아래가 없는 이름표와 방금
  # 바뀐 파일의 이름표는 "-" 로 두고 저장하지 않는다 — 같은 시각 안에 또 바뀌면 이름표로는 모른다. 내용이 바뀐 시각은 소수점이
  # 없어도 된다: 어떤 Linux(Ubuntu 26.04)의 stat 은 1초로 떨어지는 시각을 소수점 없이 적고, 내용이 바뀌면 상태가 바뀐 시각도 바뀐다
  tagged="$(LC_ALL=C awk -F'\t' -v now="$stamp" -v per=1000000000 '
    FILENAME == ARGV[1] { if (NF == 2 && $2 ~ /^[0-9]+-[0-9]+$/) sum[$1] = $2; next }
    FILENAME == ARGV[2] { k = $1; sub(/^[^\t]*\t/, ""); tag[$0] = k; next }
    $0 == "" { next }
    { k = tag[$0]; n = split(k, a, ":")
      if (n != 4 || a[3] !~ /^[0-9]+(\.[0-9]+)?$/ || a[4] !~ /^[0-9]+\.[0-9]+$/) k = "-"
      if (k != "-" && (k in sum)) { print "H\t" $0 "\t" sum[k]; next }
      if (k != "-" && (a[3] + 2 >= now + 0 || a[4] + 2 >= now + 0)) k = "-"
      size += a[2]; print "M\t" int(size / per) "\t" k "\t" $0 }' \
    <([[ ! -f "$SUMS" || -L "$SUMS" ]] || cat "$SUMS"; echo) <(printf '%s\n' "$tagged") <(printf '%s\n' "$paths"))"
  LC_ALL=C awk '/^H\t/ { print substr($0, 3) }' <<<"$tagged"
  miss="$(LC_ALL=C awk '/^M\t/ { print substr($0, 3) }' <<<"$tagged")"
  [[ -n "$miss" ]] || return 0
  for n in $(cut -f1 <<<"$miss" | sort -un); do
    got="$(sum_batch "$(LC_ALL=C awk -F'\t' -v n="$n" '$1 == n' <<<"$miss")")"
    [[ -L "$SUMS" || -L "$SNAPDIR" ]] || LC_ALL=C awk -F'\t' '$1 != "-" && $1 != "" { print $1 "\t" $2 }' <<<"$got" >> "$SUMS" 2>/dev/null
    LC_ALL=C awk -F'\t' '$1 != "" { s = $2; sub(/^[^\t]*\t[^\t]*\t/, ""); print $0 "\t" s }' <<<"$got"
  done
  # 저장 파일이 길어지면 뒤의 것만 남긴다
  if [[ -f "$SUMS" && ! -L "$SUMS" ]] && [[ "$(wc -l < "$SUMS" 2>/dev/null | tr -d ' ')" -gt 40000 ]]; then
    tail -n 20000 "$SUMS" > "$SUMS.$$" 2>/dev/null && mv -f "$SUMS.$$" "$SUMS" 2>/dev/null
  fi
  return 0
}

# @effect git_snapshot
# 이유: 지금 폴더의 git 저장소에서 마지막 커밋과 다르거나(색인에 올린 것 포함) 새로 생겼거나 지운 파일마다 "경로 탭 내용 합계"를 낸다. 계획 폴더(scv/)의 파일은 대조하지 않으므로 처음부터 뺀다 — git 이 없거나 파일이 너무 많으면 실패(1)
git_snapshot() {
  command -v git >/dev/null 2>&1 || return 1
  git rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 1
  local list n f gone=""; local -a have=()
  # git 이 따옴표로 바꿔 적는 이름(탭 · 따옴표가 든 이름)은 진짜 이름으로 되돌린다
  list="$({ git -c core.quotepath=off ls-files -m -o -d --exclude-standard; git -c core.quotepath=off diff --cached --name-only --no-renames --relative HEAD; } 2>/dev/null)"
  list="$(scv_git_names "$list" | LC_ALL=C grep -v -e '^scv/' -e '/scv/' | LC_ALL=C sort -u)"
  n="$(printf '%s\n' "$list" | grep -c . || true)"
  # 한도는 넉넉히 둔다 — 넘으면 셸로 고친 파일을 못 보는 길(tool_table)로 떨어져, 맞게 적은 기록도 안 맞는 것처럼 보인다.
  # 합계는 안 바뀐 파일을 다시 읽지 않으므로(file_sums) 파일 수천 개도 1초 안에 끝난다
  [[ "${n:-0}" -le "${SCV_RECORD_MAX_FILES:-20000}" ]] || return 1
  while IFS= read -r f; do
    # 빗금으로 끝나는 줄은 안에 든 다른 작업 폴더 · 저장소다 — 파일이 아니다
    [[ -n "$f" && "$f" != */ ]] || continue
    if [[ -f "$f" ]]; then have+=("$f"); else gone="$gone${f//$T/ }${T}gone"$'\n'; fi
  done <<< "$list"
  # 이름 속 탭은 빈칸으로 적는다 — 표의 칸을 탭으로 가르고, 쓰기 기록(.lead-files)도 그렇게 적는다
  { printf '%s' "$gone"
    [[ ${#have[@]} -eq 0 ]] || printf '%s\n' "${have[@]}" | file_sums | LC_ALL=C awk -F'\t' 'NF == 2 { print; next } { s = $NF; sub(/\t[^\t]*$/, ""); gsub(/\t/, " "); print $0 "\t" s }'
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
# 이유: 견줄 바탕을 쓴다 — 프로젝트의 지금 모습(<에이전트>)과, 지금 있는 커밋들의 끝 번호 · 이 에이전트가 앞서 다룬 다른 작업 폴더의 모습(<에이전트>.more). git 이 없거나 파일이 너무 많으면 그 둘은 지우고, 이 에이전트가 쓰기 도구로 쓴 파일들의 지금 합계(<에이전트>.tool)를 적는다 — 없으면 이미 통과한 파일을 끝날 때마다 다시 묻는다
take_base() {
  local snap p known="" file="$SNAPDIR/$AGENT" WTS HEADS PREFIX ROOTS
  mkdir -p "$SNAPDIR" 2>/dev/null || return 0
  [[ -L "$SNAPDIR" || -L "$file" || -L "$file.more" || -L "$file.tool" ]] && return 0
  if ! snap="$(git_snapshot)"; then
    rm -f "$file" "$file.more" 2>/dev/null
    repo_layout || true
    tool_table | cut -f1,3,4 > "$file.tool" 2>/dev/null || true
    return 0
  fi
  rm -f "$file.tool" 2>/dev/null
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

# @effect tool_table
# 이유: git 으로 견줄 수 없을 때(git 없음 · 파일이 너무 많음) 이 에이전트가 쓰기 도구로 쓴 프로젝트 안 파일을 에이전트 기록 파일과 쓰기 기록에서 읽어 "이름 탭 tool 탭 지금 합계 탭 자리 탭 표시" 줄로 낸다 — 표시는 S 이번 일에서 씀 · O 앞 일에서만 씀 · L 언제 썼는지 모름. 프로젝트 밖 파일(임시 폴더)과 계획 폴더의 파일은 뺀다. 첫째 값은 일이 시작된 시각, ROOTS 가 있어야 한다
tool_table() {
  local raw rows sums
  raw="$({ tool_chunks "$TRANSCRIPT" "${1:-0}" | LC_ALL=C awk -F'\t' '($1 == "S" || $1 == "O") && $2 != "" { print $1 "\t" $2 }'
    [[ ! -f "$JOURNAL/.lead-files" || -L "$JOURNAL/.lead-files" ]] || LC_ALL=C awk -F'\t' -v a="$AGENT" '$1 == a && $2 != "" { print "L\t" $2 }' "$JOURNAL/.lead-files"
  } | LC_ALL=C awk '!s[$0]++')"
  [[ -n "$raw" ]] || return 0
  # 같은 파일이 여러 꼴의 경로로 적혔어도 자리는 하나로 모은다 — 다른 작업 폴더의 같은 이름은 따로 둔다
  rows="$(LC_ALL=C awk -F'\t' '
    $0 == "\036" { part = 1; next }
    part == 0 { r = $0; sub(/^=/, "", r); if (NR == 1) here = r; if (NR == 1 || r != $0) own[r] = 1; next }
    $2 == "" || $2 ~ /^\// || $2 ~ /^\.\.\// || $2 ~ /^scv\// || $2 ~ /\/scv\// { next }
    { key = $3
      if (key !~ /^\// || ((substr(key, 1, length(key) - length($2) - 1)) in own)) key = here "/" $2
      if (!(key in name)) order[++n] = key
      name[key] = $2; if ($1 == "S" || mark[key] == "" || (mark[key] == "L" && $1 == "O")) mark[key] = $1 }
    END { for (i = 1; i <= n; i++) print name[order[i]] "\t" order[i] "\t" mark[order[i]] }' \
    <(printf '%s\n\036\n' "$ROOTS"; paste <(cut -f1 <<<"$raw") <(scv_pr_canon "$(cut -f2 <<<"$raw")" "$ROOTS") <(cut -f2 <<<"$raw")))"
  [[ -n "$rows" ]] || return 0
  sums="$(cut -f2 <<<"$rows" | while IFS= read -r raw; do [[ ! -f "$raw" ]] || printf '%s\n' "$raw"; done | file_sums)"
  LC_ALL=C awk -F'\t' 'NR == FNR { s[$1] = $2; next } { print $1 "\ttool\t" (($2 in s) ? s[$2] : "gone") "\t" $2 "\t" $3 }' <(printf '%s\n' "$sums") <(printf '%s\n' "$rows")
}

# @effect tool_changes
# 이유: tool_table 에서 이번 일에 바뀐 것만 낸다 — 바탕(<에이전트>.tool)에 적힌 합계와 같은 파일은 이미 끝을 본 것이고, 바탕에 없는데 앞 일에서만 쓴 파일도 뺀다. 만들었다가 지운 파일(git 이 모르는 이름)은 바뀐 것이 아니다. 바탕 파일과 git 을 읽는다
tool_changes() {
  local base="$SNAPDIR/$AGENT.tool" name kind sum at mark git=""
  [[ -f "$base" && ! -L "$base" ]] || base=/dev/null
  ! git rev-parse --is-inside-work-tree >/dev/null 2>&1 || git=1
  while IFS="$T" read -r name kind sum at mark; do
    [[ -n "$name" ]] || continue
    [[ "$sum" != gone || -z "$git" ]] || git ls-files --error-unmatch -- "$name" >/dev/null 2>&1 || continue
    printf '%s\t%s\t%s\t%s\n' "$name" "$kind" "$sum" "$at"
  done <<< "$(LC_ALL=C awk -F'\t' '$0 == "\036" { part = 1; next } part == 0 { s[$3] = $2; next } $4 in s { if (s[$4] != $3) print; next } $5 != "O"' <(cat "$base"; printf '\036\n'; tool_table "$1"))"
}

# @effect red_state
# 이유: 지휘 장부에서 이 에이전트에게 남은 안 맞음 표시를 읽는다 — red(안 맞음) · unknown(확인 못 함) · 빈 값(없거나 맞춰짐)
red_state() {
  [[ -f "$LEDGER" && ! -L "$LEDGER" ]] || return 0
  LC_ALL=C awk -F'\t' -v a="$AGENT" '$4 != a { next } $1 == "unmatched" { r = ($7 == "unknown") ? (r == "red" ? r : "unknown") : "red" } $1 == "matched" { r = "" } END { printf "%s", r }' "$LEDGER"
}

# @effect red_off
# 이유: 안 맞음 표시가 남아 있으면 지휘 장부에 "맞춰짐" 줄을 적어 내린다 — 창은 이 줄을 보고 빨강 · 노랑을 끈다. 맞춰야 할 파일 목록(<에이전트>.owed)도 비운다
red_off() {
  [[ -z "$RED" ]] || [[ -L "$LEDGER" ]] || printf '%s\n' "$(scv_lead_ledger_row matched "$(now)" "$SESSION" "$AGENT" "$PLAN" "-" "" "" "$1")" >> "$LEDGER" 2>/dev/null || true
  RED=""
  rm -f "$SNAPDIR/$AGENT.owed" 2>/dev/null
}

# @effect owed_save
# 이유: 안 맞는 채로 끝난 파일들을 적어 둔다(<에이전트>.owed) — 기록을 세기 시작할 시각, 파일의 표 줄(row), 그때 바뀌어 있던 이름 모두(all). 다음에 끝날 때 이 파일들까지 다시 견줘, 맞춰졌을 때만 빨강을 끈다
owed_save() {
  local file="$SNAPDIR/$AGENT.owed"
  [[ ! -L "$SNAPDIR" && ! -L "$file" ]] && mkdir -p "$SNAPDIR" 2>/dev/null || return 0
  { printf 'since\t%s\n' "$RSINCE"
    # 앞의 빨강이 어느 파일이었는지 모르는 채로 또 안 맞았다 — 이번 파일들이 맞춰져도 앞의 것은 견준 것이 아니다
    [[ "$RED" != red || -n "$OWED" ]] || printf 'blind\n'
    LC_ALL=C awk -F'\t' '$0 == "\036" { part = 1; next } part == 0 { f[$0] = 1; next } $1 in f { print "row\t" $0 }' <(printf '%s\n\036\n%s\n' "$files" "$changed")
    printf '%s\n' "$allfiles" | LC_ALL=C awk 'NF { print "all\t" $0 }'
  } > "$file" 2>/dev/null || true
}

# @effect owed_merge
# 이유: 빨강이 남은 에이전트면 앞에서 안 맞은 채 끝난 파일들을 이번에 견줄 파일(files · changed · allfiles)에 더하고, 기록을 세기 시작할 시각(RSINCE)을 그때로 되돌린다. 그 사이 되돌려진 파일은 맞출 것이 없으므로 뺀다. 적어 둔 것이 없는 옛 빨강은 계획의 "안 맞음" 줄에 적힌 파일로 되살린다. 무엇이 안 맞았는지 알았으면 OWED=1. 파일 시스템 · git · 계획 글을 읽는다
owed_merge() {
  local file="$SNAPDIR/$AGENT.owed" rows="" all="" plan name kind sum at path cur keep="" add="" text
  [[ "$RED" == red ]] || return 0
  [[ ! -f "$file" || -L "$file" ]] || rows="$(LC_ALL=C awk '/^row\t/ { print substr($0, 5) }' "$file")"
  if [[ -n "$rows" ]]; then
    RSINCE="$(LC_ALL=C awk -F'\t' '$1 == "since" { print $2 + 0; exit }' "$file")"; RSINCE="${RSINCE:-0}"
    all="$(LC_ALL=C awk '/^all\t/ { print substr($0, 5) }' "$file")"
  elif [[ -f "$file" && ! -L "$file" ]] && grep -qx blind "$file"; then return 0
  else
    plan="$(LC_ALL=C awk -F'\t' -v a="$AGENT" '$1 == "unmatched" && $4 == a && $7 != "unknown" { p = $5 } END { print p }' "$LEDGER")"
    [[ -n "$plan" && "$plan" != */* ]] || return 0
    plan="$PROMOTE/$plan/PLAN.md"; [[ -f "$plan" ]] || plan="${ARCHIVE_DIR:-scv/archive}/${plan#"$PROMOTE/"}"
    [[ -f "$plan" ]] || return 0
    text="$(LC_ALL=C awk -v a="$AGENT" '/^- \*\*/ { bad = ($0 ~ /안 맞음\*\*/); mine = 0; next } bad && $0 == "  - 에이전트: " a { mine = 1; next }
      bad && mine && /^  - 파일: / { s = $0; sub(/^  - 파일: /, "", s) } END { print s }' "$plan")"
    [[ -n "$text" ]] || return 0
    rows="$(scv_pr_inside "$(scv_pr_canon "$(printf '%s\n' "$text" | tr ',' '\n' | LC_ALL=C sed 's/^ *//; s/ *$//')" "$ROOTS")" | LC_ALL=C awk 'NF { print $0 "\tU\t?\t-" }')"
    [[ -n "$rows" ]] || return 0
    RSINCE=0
  fi
  OWED=1; [[ ! -f "$file" || -L "$file" ]] || ! grep -qx blind "$file" || OWED=""
  while IFS="$T" read -r name kind sum at; do
    [[ -n "$name" ]] || continue
    case $'\n'"$files"$'\n' in *$'\n'"$name"$'\n'*) continue ;; esac
    case $'\n'"$changed" in *$'\n'"$name$T"*) keep="$keep$name"$'\n'; continue ;; esac
    path="$PWD/$name"; [[ "$kind" != X ]] || path="$at/$name"; [[ "$kind" != tool ]] || path="$at"
    if [[ "$kind" == X && ! -d "$at" ]]; then kind=K; at="-"; fi
    if [[ "$kind" != K ]]; then
      cur="gone"; [[ ! -f "$path" ]] || cur="$(printf '%s\n' "$path" | file_sums | LC_ALL=C awk -F'\t' '{ print $2; exit }')"
      # 탭이 든 이름은 빈칸으로 적혀 있어 그 이름의 파일이 없다 — 방금 찍은 모습에서 찾는다
      [[ "$cur" != gone || "$kind" != U ]] || cur="$(SCV_NAME="$name" LC_ALL=C awk -F'\t' '$1 == ENVIRON["SCV_NAME"] { s = $2 } END { print (s == "" ? "gone" : s) }' <<<"${snap:-}")"
      if [[ "$cur" != "$sum" ]]; then
        [[ "$cur" != gone ]] || continue
        # 내용이 그때와 다른데 커밋 안 한 변화도 없으면 되돌려진 것이다
        [[ "$CHANGED_MODE" != git || "$sum" == "?" ]] || [[ -n "$(git -C "${path%"/$name"}" status --porcelain -- "$name" 2>/dev/null)" ]] || continue
      fi
      sum="$cur"
      if [[ "$CHANGED_MODE" != git ]]; then kind=tool; at="$path"
      elif [[ "$kind" == tool ]]; then if [[ "$path" == "${ROOTS%%$'\n'*}/$name" ]]; then kind=U; at="-"; else kind=X; at="${path%"/$name"}"; fi; fi
    fi
    keep="$keep$name"$'\n'; add="$add$name$T$kind$T$sum$T$at"$'\n'
  done <<< "$rows"
  add="${add%$'\n'}"; keep="${keep%$'\n'}"
  [[ -z "$add" ]] || changed="$changed${changed:+$'\n'}$add"
  [[ -z "$keep" ]] || files="$(printf '%s\n%s\n' "$files" "$keep" | LC_ALL=C awk 'NF && !s[$0]++')"
  allfiles="$(printf '%s\n%s\n%s\n' "$allfiles" "$keep" "$all" | LC_ALL=C awk 'NF && !s[$0]++')"
}

# @effect told_before
# 이유: 이 에이전트가 앞 일에서 고쳤거나 앞서 기록한 파일 이름을 낸다 — 지난 일을 다시 적은 것은 "고치지 않은 파일을 적은 것"이 아니다. 에이전트 기록 파일에서 앞에 쓴 파일과, 앞서 기록했고 아직 커밋하지 않은 채 바뀌어 있는 파일이다. 계획 글과 파일 모습(snap)을 읽는다
told_before() {
  local wrote old
  wrote="$(tool_chunks "$TRANSCRIPT" "${since:-0}" | LC_ALL=C awk -F'\t' '$1 == "O" && !s[$2]++ { print $2 }')"
  scv_pr_inside "$(scv_pr_canon "$wrote" "$ROOTS")"; echo
  old="$(recorded_files "$RSINCE" before | tail -n +2)"
  LC_ALL=C awk -F'\t' 'NR == FNR { d[$1] = 1; next } $0 in d' <(printf '%s\n' "$snap") <(printf '%s\n' "$(scv_pr_canon "$old" "$ROOTS")")
}

# @effect corrected_names
# 이유: 앞서 "남음" 이라고 되돌려 준 이름 가운데 그 뒤의 기록이 빼고 다시 적은 것을 낸다 — 안내대로 바로잡았는데 옛 기록 줄 때문에 또 막지 않으려고. 뒤에 그 이름을 다시 적었으면 내지 않는다. 기록 장부와 계획 글을 읽는다. 받는 값은 바뀐 파일들
corrected_names() {
  local at told rf
  [[ -f "$RL" && ! -L "$RL" ]] || return 0
  while IFS="$T" read -r at told; do
    [[ "$at" =~ ^[0-9]+$ ]] || continue
    rf="$(recorded_files "$((at + 1))")"; [[ "$rf" == *$'\n'* ]] || continue
    scv_pr_corrected "$told" "$(scv_pr_unglob "$(scv_pr_canon "${rf#*$'\n'}" "$ROOTS")" "$1")"
  done <<< "$(LC_ALL=C awk -F'\t' -v a="$AGENT" '$1 == "back" && $3 == a && $4 == "record" && $5 != "" && $5 != "-" { print $2 "\t" $5 }' "$RL")"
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
  seen="$({ if [[ -n "$TRANSCRIPT" && -f "$TRANSCRIPT" && ! -L "$TRANSCRIPT" ]]; then
      # 큰 기록 파일은 이어 읽기가 뽑아 둔 도구 입력에서 찾는다 — 끝날 때마다 파일 전체를 훑으면 제한을 넘긴다
      if [[ "$(wc -c < "$TRANSCRIPT" 2>/dev/null | tr -d ' ')" -gt "${SCV_RECORD_BIG:-30000000}" ]]; then tool_all "$TRANSCRIPT" | LC_ALL=C grep -aoF "${pats[@]}"
      # 긴 이름부터 견준다(grep 처럼 가장 긴 것을 낸다). perl 이 큰 기록 파일에서 몇 배 빠르고, 없으면 grep 이다
      elif command -v perl >/dev/null 2>&1; then LC_ALL=C perl -ne 'BEGIN { $f = pop @ARGV; $p = join "|", map { quotemeta } sort { length $b <=> length $a } grep { $_ ne "-e" } @ARGV; @ARGV = ($f) } while (/($p)/g) { print "$1\n" if !$s{$1}++ }' -- "${pats[@]}" "$TRANSCRIPT"
      else LC_ALL=C grep -aohF "${pats[@]}" "$TRANSCRIPT"; fi
    fi
    if [[ -f "$JOURNAL/.lead-files" && ! -L "$JOURNAL/.lead-files" ]]; then LC_ALL=C awk -F'\t' -v a="$AGENT" '$1 == a { print $2 }' "$JOURNAL/.lead-files" | LC_ALL=C grep -oF "${pats[@]}"; fi
    if [[ -f "$SNAPDIR/$AGENT.more" ]]; then LC_ALL=C awk -F'\t' '$1 == "root" { print $2 }' "$SNAPDIR/$AGENT.more"; fi
  } 2>/dev/null | LC_ALL=C sort -u)"
  while IFS= read -r p; do
    [[ -n "$p" ]] || continue
    case $'\n'"$seen"$'\n' in *$'\n'"$p"$'\n'*|*$'\n'"../${p##*/}"$'\n'*|*$'\n'"${p#/private}"$'\n'*) printf '%s\n' "$p" ;; esac
  done <<< "$WTS"
}

# @effect since_base
# 이유: 바탕에 모습이 없는 다른 작업 폴더의 변화 줄에서, 이 일의 바탕을 찍은 뒤에 생긴 것만 남긴다 — 이름을 한 번 봤을 뿐인 폴더에 며칠 전부터 있던 변화를 이 일의 것으로 세지 않는다. 파일은 상태가 바뀐 시각(옛 시각을 달고 옮겨 온 파일도 새것이다), 지워진 파일은 남아 있는 가장 가까운 윗폴더의 시각으로 본다. 시각을 못 읽으면 남긴다
since_base() {
  local rows="$1" dir="$2" base="$SNAPDIR/$AGENT" f at list="" fmt fm start
  if stat -c '%i' / >/dev/null 2>&1; then fmt=(-c "%.Z$T%n"); fm=(-c '%.Y'); else fmt=(-f "%Fc$T%N"); fm=(-f '%Fm'); fi
  start="$(stat "${fm[@]}" -- "$base" 2>/dev/null)"
  while IFS="$T" read -r f _; do
    at="$dir/$f"
    if [[ ! -e "$at" ]]; then at="${at%/*}"; while [[ "$at" == */* && ! -d "$at" ]]; do at="${at%/*}"; done; fi
    list="$list$f$T$at"$'\n'
  done <<< "$rows"
  LC_ALL=C awk -F'\t' -v start="$start" '
    $0 == "\036" { part++; next }
    part == 0 { t[$2] = $1; next }
    part == 1 { if ($2 != "") at[$1] = $2; next }
    { w = t[at[$1]]; if (start == "" || w == "" || w + 0 >= start + 0) print }' \
    <(printf '%s' "$list" | cut -f2 | LC_ALL=C sort -u | tr '\n' '\0' | xargs -0 stat "${fmt[@]}" -- 2>/dev/null; printf '\036\n%s\036\n%s\n' "$list" "$rows")
}

# @effect gather_changes
# 이유: 이 에이전트의 일이 시작된 뒤 바뀐 것을 모두 모아 표로 낸다 — "이름 탭 갈래 탭 내용 탭 자리" (갈래 U = 프로젝트에서 커밋 안 함, X = 이 에이전트가 다룬 다른 작업 폴더에서 커밋 안 함, K = 그 사이 이 저장소 어디서든 새로 생긴 커밋, 자리는 "커밋 시각"). 누구 것인지는 여기서 가리지 않는다
gather_changes() {
  local snap="$1" since="$2" base="$SNAPDIR/$AGENT" p got
  LC_ALL=C awk -F'\t' 'NR == FNR { old[$1] = $2; next } $1 != "" && (!($1 in old) || old[$1] != $2) { print $1 "\tU\t" $2 "\t-" }' "$base" <(printf '%s\n' "$snap")
  [[ -f "$base.more" && ! -L "$base.more" ]] || return 0
  touched_roots | while IFS= read -r p; do
    # late = 이 일의 바탕에 모습이 없는 폴더 — 무엇이 바뀌었는지는 시각으로만 가른다
    grep -qxF -- "root$T$p" "$base.more" || printf 'root\t%s\nlate\t%s\n' "$p" "$p" >> "$base.more" 2>/dev/null
    got="$( (cd "$p" 2>/dev/null && git_snapshot) | LC_ALL=C awk -F'\t' -v p="$p" 'NR == FNR { if ($1 == "file" && $2 == p) old[$3] = $4; next } $1 != "" && (!($1 in old) || old[$1] != $2) { print $1 "\tX\t" $2 "\t" p }' "$base.more" -)"
    if [[ -n "$got" ]] && grep -qxF -- "late$T$p" "$base.more"; then got="$(since_base "$got" "$p")"; fi
    [[ -z "$got" ]] || printf '%s\n' "$got"
  done
  scv_pr_commits "$(scv_git_names "$(LC_ALL=C awk -F'\t' '$1 == "tip" { print "^" $2 }' "$base.more" \
    | git -c core.quotepath=off log --ignore-missing --exclude=refs/stash --exclude='refs/scv/*' --all --stdin --cc --raw --no-abbrev --no-renames --format='@%H %ct' -n 2000 2>/dev/null)" " ")" "$since" "$PREFIX" \
    | LC_ALL=C awk -F'\t' '{ print $1 "\tK\t" $2 "\t" $3 " " $4 }'
}

# @effect recorded_files
# 이유: 이 에이전트의 기록 줄이 있는 계획 글들을 모두 읽어 가리킨 파일을 모은다 — 기록이 장부의 계획이 아닌 곳에 쌓였어도 찾는다. 찾은 계획 이름들은 LANDED 에 둔다. 둘째 값이 before 면 그 시각보다 앞에 적은 것만 본다
recorded_files() {
  local f slug out="" got since="${1:-0}" side="${2:-after}"
  LANDED=""
  for f in "$PROMOTE"/*/PLAN.md; do
    [[ -f "$f" ]] || continue
    grep -qF -- "에이전트: $AGENT" "$f" 2>/dev/null || continue
    slug="${f%/PLAN.md}"; slug="${slug##*/}"
    LANDED="$LANDED${LANDED:+ }$slug"
    got="$(scv_pr_files "$(<"$f")" "$AGENT" "$since" "$side")"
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
# 이유: 기록 장부에서 이 에이전트의 센 값들을 읽는다 — 되돌린 횟수 · 확인 요청 횟수(일이 시작되거나 말을 받거나 통과 · 안 맞음 뒤로 새로 센다) · 마지막 확인 요청의 번호와 합계와 판정 · 놓아 준 합계 · 바탕을 찍은 시각 · 아직 끝을 보지 못한 일이 있는지(1|0 — 통과했거나 놓아 주었거나 고친 것 없이 끝났으면 0) · 마지막으로 통과한 합계
ask_state() {
  [[ -f "$RL" && ! -L "$RL" ]] || { printf '0|0|||||0|0|'; return 0; }
  LC_ALL=C awk -F'\t' -v a="$AGENT" '
    $1 == "verify" { vd[$4] = $5; vv[$4] = $3; next }
    $3 != a { next }
    $1 == "run" || $1 == "pass" { backs = 0; asks = 0; nonce = ""; dig = ""; ud = ""; since = $2; open = ($1 == "run"); if ($1 == "pass") pd = $4; next }
    $1 == "more" { backs = 0; asks = 0; open = 1; next }
    $1 == "clean" { open = 0; next }
    $1 == "unmatched" { backs = 0; asks = 0; nonce = ""; dig = ""; ud = $4; pd = ""; since = $2; open = 0; next }
    $1 == "back" { backs++; open = 1; if ($4 == "verify-diff") used[$5] = 1; next }
    $1 == "ask" { asks++; open = 1; nonce = $4; dig = $5; next }
    END {
      verdict = ""
      if (nonce != "" && (nonce in vd) && vv[nonce] != a && !(nonce in used)) verdict = vd[nonce]
      print backs + 0 "|" asks + 0 "|" nonce "|" dig "|" verdict "|" ud "|" since + 0 "|" open + 0 "|" pd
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

# @effect running_here
# 이유: 지휘 장부에서 이 세션이 띄워 지금 도는 에이전트의 번호를 한 줄에 하나씩 읽는다
running_here() {
  [[ -f "$LEDGER" && ! -L "$LEDGER" ]] || return 0
  LC_ALL=C awk -F'\t' -v s="$SESSION" '
    $3 != s || $4 == "" || $4 == "-" { next }
    ($1 == "launch" || $1 == "resume") { run[$4] = 1 }
    ($1 == "end" || $1 == "close") { run[$4] = 0 }
    END { for (k in run) if (run[k]) print k }' "$LEDGER"
}

# @effect tool_rows
# 이유: 표준 입력의 에이전트 기록 줄(JSON)에서 도구 입력만 꺼내 S(파일 · 쓴 시각 · 새로 씀 W 또는 고침 E) · P(올린 화면 · 시각) · W(번호 · 시각 · 뒤에서 도는지 · 명령) · M(번호 · 시각 · 시작한 폴더와, 파일을 고쳤을 수 있는 줄만 \036 로 이은 것 — W 는 줄바꿈이 빈칸이라 어느 파일을 고쳤는지 가를 수 없다) · K(번호 · 시각) · R(번호 · 시각 · 커밋 번호) 줄로 낸다 — 지금 폴더의 자리를 읽어, 다른 폴더에서 시작한 명령 앞에 cd 를 붙인다. E 줄(이어 읽기의 끝 표시)은 그대로 넘긴다
tool_rows() {
  jq -r --arg here "$PWD" --arg real "$(pwd -P)" '
    if .type == "scv-end" then "E\t\(.pos)\t\(.sig)\t\(.reset)\t\(.more)" else
    (try ((.timestamp // "") | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601) catch 0 | floor) as $t
    | (.cwd // "") as $d
    | .type as $k
    | (.message.content | if type == "array" then .[] else empty end)
    | if $k == "assistant" and .type == "tool_use" then
        if (.name | test("^(Edit|Write|MultiEdit|NotebookEdit)$")) then
          "S\t" + ((.input.file_path // .input.notebook_path // "") | tostring | gsub("[\\n\\r\\t]"; " ")) + "\t\($t)\t" + (if .name == "Write" then "W" else "E" end)
        elif (.name | test("__(publish_files|publish_version|edit_version)$")) or (.name == "Artifact" and (.input.file_path // "") != "" and ((.input.action // "publish") | test("^(publish|update|create)$"))) then
          "P\t" + ((.input.file_path // (.input.files // [] | .[0].path?) // .input.title // "") | tostring | gsub("[\\n\\r\\t]"; " ")) + "\t\($t)"
        elif .name == "Bash" then
          ((.input.command // "") | tostring | gsub("[\\n\\r\\t]"; " ")) as $c
          | (if $c | test("(sed|perl) +-|tee |cat +>|(cp|mv) ") then
               "M\t\(.id // "")\t\($t)\tcd \($d)" + ([(.input.command | split("\n"))[] | select(test("(^|[ ;&(])cd |(sed|perl) +-|tee |cat +>|(cp|mv) ")) | .[0:800]] | .[0:60] | map("\u001e" + gsub("[\r\t]"; " ")) | add // "")
             else empty end),
            (if $c | test("git( +-[cC] +[^ ]+| +-[^ ]+)* +commit( |$)") then "K\t\(.id // "")\t\($t)" else empty end),
            ("W\t\(.id // "")\t\($t)\t\(if .input.run_in_background == true then 1 else 0 end)\t" + (if $d == "" or $d == $here or $d == $real then "" else "cd \($d) ; " end)
               + ($c | sub("(plan-link|record)\\.sh[\"\u0027]? +(progress|append|receipt|snap|edit-first|stop-check|reattach|notice|shape)( .*)?$"; "")))
        else empty end
      elif $k == "user" and .type == "tool_result" then
        (.content | if type == "array" then (map(.text? // "") | join("\n")) else tostring end) as $r
        | "R\t\(.tool_use_id // "")\t\($t)\t" + ([$r | scan("(?:^|\n)\\[[^\\]\n]+ ([0-9a-f]{7,40})\\] ") | .[0]] | join(","))
      else empty end end' 2>/dev/null
}

# @effect tool_store
# 이유: 큰 에이전트 기록 파일을 이어 읽어 tool_rows 의 줄을 모은 파일을 만들고 그 자리를 TOOL_STORE 에 둔다 — 읽은 자리와 뽑은 줄을 <.record-snap>/.tools 에 적어 두고 다음에는 늘어난 뒤쪽만 읽는다. 기록 파일은 몇 GB 까지 커지는데 끝날 때마다 처음부터 읽으면 끝 대조의 제한을 넘긴다. 256MB 마다 적으므로 도중에 끊겨도 다음에는 그 뒤부터 읽는다. 파일이 줄었거나 읽은 자리 바로 앞이 달라졌으면 처음부터 읽는다. 적을 수 없으면 실패(1)
tool_store() {
  local tp="$1" dir="$SNAPDIR/.tools" file head pos sig last reset more
  [[ ! -L "$SNAPDIR" && ! -L "$dir" ]] && mkdir -p "$dir" 2>/dev/null || return 1
  file="$dir/$(printf '%s' "$tp" | cksum | cut -d' ' -f1)-${tp##*/}"
  [[ ! -L "$file" ]] || return 1
  while :; do
    pos=0; sig="-"; head=""
    if [[ -f "$file" ]]; then
      IFS= read -r head < "$file" || head=""
      IFS="$T" read -r last pos sig <<< "$head"
      [[ "$last" == scv-tools-1 && "$pos" =~ ^[0-9]+$ ]] || { pos=0; sig="-"; }
    fi
    # shellcheck disable=SC2016
    LC_ALL=C perl -e '
      my ($file, $pos, $sig, $cap) = @ARGV; my $reset = 0;
      sub mark { my ($fh, $at) = @_; my $n = $at < 160 ? $at : 160; my $b = ""; return "-" if !$n; seek($fh, $at - $n, 0); read($fh, $b, $n); return unpack("H*", $b) }
      open(my $fh, "<", $file) or exit 1; binmode $fh;
      if ($pos && ((-s $fh) < $pos || mark($fh, $pos) ne $sig)) { $pos = 0; $reset = 1 }
      if (!$pos) { $reset = 1 }
      seek($fh, $pos, 0); my $from = $pos; my $more = 0;
      while (my $l = <$fh>) {
        last if substr($l, -1) ne "\n";
        $pos += length $l;
        if (index($l, "\"tool_use\"") >= 0 || index($l, " changed, ") >= 0) { print $l }
        elsif ((my $a = index($l, "\"tool_use_id\":\"")) >= 0) {
          my $b = rindex($l, "\"timestamp\":\"");
          if ($b >= 0 && substr($l, $a + 15, 200) =~ /^([^"\\]+)"/) { my $i = $1; print qq({"type":"user","timestamp":"$1","message":{"content":[{"type":"tool_result","tool_use_id":"$i","content":""}]}}\n) if substr($l, $b + 13, 80) =~ /^([^"\\]+)"/ }
        }
        if ($pos - $from >= $cap) { $more = 1; last }
      }
      my $s = mark($fh, $pos);
      print qq({"type":"scv-end","pos":$pos,"sig":"$s","reset":$reset,"more":$more}\n);
    ' "$tp" "$pos" "$sig" "${SCV_RECORD_BITE:-268435456}" 2>/dev/null | tool_rows > "$file.new.$$" 2>/dev/null
    # 줄 수만 개를 셸 변수에 담아 자르면 몇 초가 걸린다 — 파일로만 옮긴다
    last="$(tail -n 1 "$file.new.$$" 2>/dev/null)"
    if [[ "$last" != "E$T"* ]]; then rm -f "$file.new.$$" 2>/dev/null; return 1; fi
    IFS="$T" read -r _ pos sig reset more <<< "$last"
    if [[ "$reset" == 1 || "$head" != "scv-tools-1$T$pos$T$sig" ]]; then
      { printf 'scv-tools-1\t%s\t%s\n' "$pos" "$sig"
        [[ "$reset" == 1 ]] || tail -n +2 "$file"
        LC_ALL=C sed '$d' "$file.new.$$"
      } > "$file.$$" 2>/dev/null && mv -f "$file.$$" "$file" 2>/dev/null || return 1
    fi
    rm -f "$file.new.$$" 2>/dev/null
    [[ "$more" == 1 ]] || break
  done
  TOOL_STORE="$file"
}

# @effect tool_all
# 이유: 에이전트 기록 파일 하나의 도구 입력을 처음부터 끝까지 읽는다 — 30MB 를 넘으면 이어 읽기(tool_store)로, 그것이 안 되면(perl 없음 · 적을 수 없음) 도구를 부른 줄과 커밋 결과가 찍힌 줄만 골라 읽는다
tool_all() {
  local tp="${1:-}" TOOL_STORE=""
  [[ -n "$tp" && -f "$tp" && ! -L "$tp" ]] || return 0
  command -v jq >/dev/null 2>&1 || return 0
  if [[ "$(wc -c < "$tp" 2>/dev/null | tr -d ' ')" -gt "${SCV_RECORD_BIG:-30000000}" ]]; then
    if command -v perl >/dev/null 2>&1 && tool_store "$tp"; then tail -n +2 "$TOOL_STORE"; return 0; fi
    LC_ALL=C grep -aF -e '"tool_use"' -e ' changed, ' "$tp" 2>/dev/null | LC_ALL=C tool_rows || true
    return 0
  fi
  LC_ALL=C tool_rows < "$tp" || true
}

# @effect tool_chunks
# 이유: 에이전트 기록 파일(JSON 줄들)에서 그 에이전트가 부른 도구의 입력만 읽는다 — 쓰기 도구의 파일 이름은 S 줄, 셸 명령은 W 줄(번호 · 시작한 시각 · 뒤에서 도는지 · 명령 — 그 명령이 다른 폴더에서 시작했으면 앞에 cd 를 붙이고, 기록 명령 plan-link.sh · record.sh 부터 뒤는 뺀다). 둘째 값(일이 시작된 시각)을 주면 그 전에 쓴 파일은 O 줄로 내고 그 전 셸 명령은 뺀다. 커밋 명령은 K 줄(번호 · 시각), 셸 결과는 R 줄(번호 · 시각 · 글에 찍힌 커밋 번호). 읽을 수 없으면 아무것도 안 낸다
tool_chunks() {
  # 시작 시각은 5초 봐준다 — 에이전트가 뜬 뒤에 모습을 찍는 훅이 돈다. 시각을 모르는 줄(0)은 이번 일의 것으로 본다
  tool_all "${1:-}" | LC_ALL=C awk -F'\t' -v since="$((${2:-0} - 5))" '
    { old = ($3 + 0 != 0 && $3 + 0 < since + 0) }
    $1 == "S" && old { print "O\t" $2 "\t" $3; next }
    ($1 == "W" || $1 == "P" || $1 == "M") && old { next }
    { print }'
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

# @effect agent_claims
# 이유: 한 에이전트의 도구 입력(tool_chunks 의 줄)에서 바뀐 파일을 고친 근거를 "에이전트 탭 파일 탭 세기" 줄로 낸다 — 경로를 풀려고 파일 시스템을 본다. 받는 값은 에이전트 · 도구 입력 · 바뀐 파일 모두 · 프로젝트에서 커밋 안 한 것 · 그 밖의 것 · 파일이 바뀐 시각들(셸 명령은 파일이 바뀐 때와 맞는 것만 센다)
agent_claims() {
  local x="$1" chunk="$2" files="$3" near="$4" far="$5" times="${6:-}" wrote
  [[ -n "$chunk" ]] || return 0
  wrote="$(written_names "$(LC_ALL=C awk -F'\t' '$1 == "S" { print $2 }' <<<"$chunk")" "$files")"
  [[ -z "$wrote" ]] || LC_ALL=C awk -v x="$x" '{ print x "\t" $0 "\tS" }' <<<"$wrote"
  wrote="$(LC_ALL=C awk -F'\t' '$1 == "W" { print $5 }' <<<"$chunk")"
  # 두 묶음은 함께 센다
  wrote="$(cat <(scv_pr_claims "$x" W "$wrote" "$near" "$ROOTS"; echo) <(scv_pr_claims "$x" W "$wrote" "$far" "$ROOTS" 1; echo))"
  scv_pr_timed "$wrote" "$chunk" "$times"
}

# @effect file_times
# 이유: 바뀐 파일(gather_changes 의 표)이 언제 바뀌었는지 파일 시스템에서 읽어 "파일 탭 내용이 바뀐 시각 탭 상태가 바뀐 시각" 줄로 낸다 — 옮겨 온 파일은 상태가 바뀐 시각이 옮긴 때다. 지워졌으면 "파일 탭 gone". 커밋으로만 보이는 것은 자리를 모르므로 줄이 없다
file_times() {
  local rows fmt
  if stat -c '%i' / >/dev/null 2>&1; then fmt=(-c "%Y$T%Z$T%n"); else fmt=(-f "%m$T%c$T%N"); fi
  rows="$(LC_ALL=C awk -F'\t' -v here="$PWD" '$2 == "U" || $2 == "X" { print $1 "\t" ($2 == "U" ? here : $4) "/" $1 "\t" ($3 == "gone") }' <<<"$1")"
  LC_ALL=C awk -F'\t' '$0 == "\036" { part = 1; next } part == 0 { p = $0; sub(/^[^\t]*\t[^\t]*\t/, "", p); t[p] = $1 "\t" $2; next }
    ($2 in t) { print $1 "\t" t[$2]; next } $3 == 1 { print $1 "\tgone" }' \
    <(LC_ALL=C awk -F'\t' '$3 != 1 && $2 != "" { print $2 }' <<<"$rows" | tr '\n' '\0' | xargs -0 stat "${fmt[@]}" -- 2>/dev/null; printf '\036\n%s\n' "$rows")
}

# @effect classify_files
# 이유: 바뀐 파일마다 이 에이전트의 것인지(mine) · 다른 에이전트의 것인지(other) · 모르는지(none) 가른다 — 쓰기 기록(.lead-files)과, 이 에이전트와 장부의 다른 에이전트들의 기록 파일(같은 폴더의 agent-<번호>.jsonl)에서 도구 입력으로 읽고, 이 에이전트가 스스로 한 커밋도 본다. 받는 값은 gather_changes 의 표와 일이 시작된 시각
classify_files() {
  local tbl="$1" since="${2:-0}" files near far claims="" other chunk x tdir rows old own t base="$SNAPDIR/$AGENT" reads times n=0
  files="$(LC_ALL=C awk -F'\t' '!s[$1]++ { print $1 }' <<<"$tbl")"
  # 바뀐 자리(폴더)를 함께 넘긴다 — 다른 자리의 같은 이름 파일을 읽은 것을 고친 것으로 세지 않게. 커밋은 자리를 모른다
  near="$(LC_ALL=C awk -F'\t' -v here="${ROOTS%%$'\n'*}" '$2 == "U" && !s[$1]++ { print $1 "\t" here }' <<<"$tbl")"
  far="$(LC_ALL=C awk -F'\t' '$2 != "U" && NF { row = $1 (($2 == "X") ? "\t" $4 : ""); if (!s[row]++) print row }' <<<"$tbl")"
  times="$(file_times "$tbl")"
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
  # 다른 에이전트의 기록 파일은 여섯씩 함께 읽는다 — 하나씩 읽으면 큰 파일 몇 개로 끝 대조의 제한을 넘긴다
  reads="$(mktemp -d "$SNAPDIR/.read.$$.XXXXXX" 2>/dev/null)" || reads=""
  for x in $other; do
    t="$tdir/agent-$x.jsonl"
    [[ -n "$reads" && -n "$tdir" && "$x" != */* && -f "$t" && ! "$base" -nt "$t" ]] || continue
    agent_claims "$x" "$(tool_chunks "$t" "$since")" "$files" "$near" "$far" "$times" > "$reads/$x" &
    n=$((n + 1)); [[ $((n % 6)) -ne 0 ]] || wait
  done
  if [[ -n "$chunk" ]]; then
    claims="$claims"$'\n'"$(agent_claims "$AGENT" "$chunk" "$files" "$near" "$far" "$times")"
    own="$(scv_pr_own_commits "$(LC_ALL=C awk -F'\t' '$1 == "K" || $1 == "R"' <<<"$chunk")" "$(LC_ALL=C awk -F'\t' '$2 == "K" { split($4, p, " "); if (!s[p[1]]++) print p[1] "\t" p[2] }' <<<"$tbl")")"
    # 일을 시작할 때(또는 말을 받은 때) 이미 바뀌어 있던 파일은 커밋에 함께 실렸어도 이 에이전트의 것으로 보지 않는다
    [[ -z "$own" ]] || claims="$claims"$'\n'"$(LC_ALL=C awk -F'\t' -v a="$AGENT" '$0 == "\036" { part++; next } part == 0 { c[$0] = 1; next } part == 1 { d[$1] = 1; next } part == 2 { if ($1 == "file") d[$3] = 1; if ($1 == "seen") d[$2] = 1; next } $2 == "K" { split($4, p, " "); if ((p[1] in c) && !($1 in d)) print a "\t" $1 "\tC" }' <<<"$own"$'\n\036\n'"$(<"$base")"$'\n\036\n'"$(cat "$base.more" 2>/dev/null)"$'\n\036\n'"$tbl")"
  fi
  wait
  if [[ -n "$reads" ]]; then
    [[ "$n" -eq 0 ]] || claims="$claims"$'\n'"$(cat "$reads"/* 2>/dev/null)"
    rm -rf "$reads" 2>/dev/null
  fi
  scv_pr_owned "$files" "$claims" "$AGENT"
}

# @effect judged_names
# 이유: 기록에 적힌 이름 가운데 "안 바뀌었다"고 말할 수 있는 것과 바뀐 것만 남긴다 — 이 저장소에 없는 이름(다른 저장소의 파일), 저장소가 안 보는 파일(.gitignore), 이 에이전트가 이 저장소 밖에서 고친 같은 이름의 파일은 바뀌었는지 알 수 없으므로 뺀다. 파일 시스템과 git, 에이전트 기록 파일을 읽는다. 받는 값은 적힌 이름들 · 바뀐 파일들 · 일이 시작된 시각
judged_names() {
  local names="$1" files="$2" since="${3:-0}" left f here="" hidden="" away=""
  left="$(LC_ALL=C awk 'NR == FNR { c[$0] = 1; next } $0 != "" && !($0 in c)' <(printf '%s\n' "$files") <(printf '%s\n' "$names"))"
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    if [[ -e "$f" || -L "$f" ]] || { [[ "$CHANGED_MODE" == git ]] && git ls-files --error-unmatch -- "$f" >/dev/null 2>&1; }; then here="$here$f"$'\n'; fi
  done <<< "$left"
  if [[ -n "$here" && "$CHANGED_MODE" == git ]]; then
    hidden="$(printf '%s' "$here" | git -c core.quotepath=off check-ignore --stdin 2>/dev/null)"
    away="$(tool_chunks "$TRANSCRIPT" "$since" | LC_ALL=C awk -F'\t' '$1 == "S" && substr($2, 1, 1) == "/" { print $2 }')"
    [[ -z "$away" ]] || away="$(scv_pr_canon "$away" "$ROOTS" | LC_ALL=C awk 'substr($0, 1, 1) == "/"')"
  fi
  { LC_ALL=C awk 'NR == FNR { c[$0] = 1; next } $0 in c' <(printf '%s\n' "$files") <(printf '%s\n' "$names")
    printf '%s\n\036\n%s\n\036\n%s\n' "$hidden" "$away" "$here" | LC_ALL=C awk '
      $0 == "\036" { part++; next }
      $0 == "" { next }
      part == 0 { h[$0] = 1; next }
      part == 1 { a[++n] = $0; next }
      $0 in h { next }
      { for (i = 1; i != n + 1; i++) if (length(a[i]) > length($0) && substr(a[i], length(a[i]) - length($0)) == "/" $0) next; print }'; }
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
  local named f sum at cur left="" list paths="" sums REC_AT
  REC_AT="$(now)"
  named="$(cat "$PROMOTE"/*/PLAN.md 2>/dev/null | LC_ALL=C awk '/^  - 파일: / { s = $0; sub(/^  - 파일: /, "", s); n = split(s, p, ","); for (i = 1; i != n + 1; i++) { gsub(/^[ \t]+|[ \t]+$/, "", p[i]); if (p[i] != "") print p[i] } }')"
  list="$(LC_ALL=C awk -F'\t' '$1 == "orphan" { s[$4] = $5; w[$4] = ($6 == "") ? "-" : $6 } $1 == "orphan-told" { t[$4 SUBSEP $5] = 1 } END { for (f in s) if (!((f SUBSEP s[f]) in t)) print f "\t" s[f] "\t" w[f] }' "$RL" | LC_ALL=C sort)"
  named="$(scv_pr_unglob "$named" "$(cut -f1 <<<"$list")")"
  # 계획에 적힌 이름을 빼고, 읽을 경로를 붙인다 — 다른 작업 폴더의 파일은 그 폴더에서 본다
  list="$(LC_ALL=C awk -F'\t' 'NR == FNR { n[$0] = 1; next } $1 != "" && !($1 in n) { print $1 "\t" $2 "\t" ($3 == "-" ? "" : $3 "/") $1 }' <(printf '%s\n' "$named") <(printf '%s\n' "$list"))"
  [[ -n "$list" ]] || return 0
  while IFS=$'\t' read -r f sum at; do if [[ -f "$at" ]]; then paths="$paths$at"$'\n'; fi; done <<< "$list"
  sums=""; [[ -z "$paths" ]] || sums="$(printf '%s' "$paths" | file_sums)"
  while IFS=$'\t' read -r f sum at cur; do
    [[ -n "$f" && "$cur" == "$sum" ]] || continue
    left="$left${left:+, }$at"
    rec_append orphan-told "$f" "$sum"
  done <<< "$(LC_ALL=C awk -F'\t' 'NR == FNR { s[$1] = $2; next } { print $0 "\t" (($3 in s) ? s[$3] : "gone") }' <(printf '%s\n' "$sums") <(printf '%s\n' "$list"))"
  [[ -z "$left" ]] || notice_add "[SCV 기록] 주인 모름: 에이전트들이 모두 끝났는데 어느 계획에도 기록되지 않은 채 바뀐 파일이 있다 — $left. 사람이나 지휘 세션이 고친 것이면 그대로 두어도 되고, 에이전트가 셸로 고친 것이면 계획에 적어라. 에이전트를 막지는 않았다."
}

# @effect plan_open
# 이유: 계획 파일을 읽어 할 일이 남았는지 본다 — 완료 · 폐기 · 보관이거나 단계가 모두 끝났거나 사람의 확인만 기다리면 실패(1). 가르는 법은 계획 마무리(settle)와 같은 함수다
plan_open() {
  local text; text="$(cat "$1" 2>/dev/null)"
  case "$(scv_plan_fm_get "$text" status)" in done|obsolete|archived|superseded) return 1 ;; esac
  [[ "$(scv_plan_settle_verdict "$text")" == 그대로 ]]
}

# @effect step_ask
# 이유: 끝나도 되는 에이전트의 계획을 읽어, 맡은 단계의 끝이 적히지 않았으면 적으라는 글을 낸다 — 단계가 "시작"으로 남아 마친 일이 닫히지 않던 것을 막는다. 끝을 대신 적지 않는다. 물은 바로 다음 끝은 막지 않고(할 일이 남았을 수 있다), 맡긴 말 하나에 3번까지 묻는다. 멈췄다 · 못 했다 · 할 일이 남았다고 말하거나 뒤에서 도는 일 · 사람의 답을 기다린다고 말하며 끝나면 묻지 않는다. 물었으면 성공(0)
step_ask() {
  local file="$PROMOTE/$PLAN/PLAN.md" text open_steps from count last
  case "$PLAN" in ""|-|temp-*) return 1 ;; esac
  [[ -f "$file" && ! -L "$file" && ! -L "$RL" ]] || return 1
  # 마지막 말이 없으면 끊긴 것일 수 있어 묻지 않는다
  [[ -n "$(scv_lead_told_result "$(scv_lead_end_note "$LAST")")" ]] || return 1
  text="$(<"$file")"
  case "$(scv_plan_fm_get "$text" status)" in done|obsolete|archived|superseded) return 1 ;; esac
  open_steps="$(scv_pr_open_steps "$text" "$(scv_lead_bundle_numbers "$STEPS")" "$(scv_plan_step_last "$text")" "$AGENT")"
  [[ -n "$open_steps" ]] || return 1
  from="$(scv_lead_given_at "$(LC_ALL=C awk -F'\t' -v a="$AGENT" '$4 == a' "$LEDGER")" "$AGENT")"
  IFS='|' read -r count last <<< "$(LC_ALL=C awk -F'\t' -v a="$AGENT" -v from="${from:-0}" '
    $3 == a && ($2 + 0 >= from + 0) && ($1 == "step" || $1 == "stepped" || $1 == "shape-ask" || $1 == "end-ask") { last = $1; if ($1 == "step") n++ } END { print n + 0 "|" last }' "$RL" 2>/dev/null)"
  # 계획을 다듬으라고 막 돌려보낸 뒤에도 이어서 묻지 않는다 — 그 글이 단계의 상태까지 적게 한다
  if [[ "$last" == "step" || "$last" == "shape-ask" || "$last" == "end-ask" ]]; then rec_append stepped "$open_steps"; STEPPED=1; return 1; fi
  [[ "${count:-0}" -lt 3 ]] || return 1
  # 뒤에서 도는 일이나 사람의 답을 기다린다고, 또는 할 일이 남았다고 말한 끝은 단계의 끝이 아니다 — 깨어나 정말 끝날 때 묻는다
  [[ -z "$(scv_lead_said_kind "$LAST")" && "$(scv_lead_said_open "$LAST")" != yes ]] || return 1
  rec_append step "$open_steps"
  scv_pr_step_text "$AGENT" "$PLAN" "$open_steps" "$SCRIPT_DIR/plan-link.sh" "$PWD"
}

# @effect finish_ask
# 이유: 대조할 프로젝트 파일이 없는 끝에서, 이번 일에 만들거나 고친 것(사본 · 다른 저장소 · 올린 화면도)이 있는데 계획 기록이 하나도 없으면 한 번 묻는다 — 단계 번호를 받지 않은 에이전트에게는 아무것도 묻지 않아, 끝난 일의 셋 가운데 둘이 계획에 적히지 않던 것을 막는다. 임시 계획이면 먼저 맞는 계획으로 올린다(attach_if_temp). 아직 하는 중이라고 말하며 끝나면 묻지 않고 적어 두었다가(held), 정말 끝날 때 묻는다. 에이전트 기록 · 지휘 장부 · 기록 장부 · 계획 글을 읽는다. 물었으면 성공(0)
finish_ask() {
  local file from start asked last held made rows kind said text steps
  STEPPED=""; ! step_ask || return 0
  # 단계의 상태를 묻고 돌려보낸 바로 뒤의 끝이면 그대로 보낸다 — 한 일로 두 번 잇달아 붙잡지 않는다
  [[ -z "$STEPPED" && -f "$LEDGER" && ! -L "$LEDGER" && ! -L "$RL" && -n "$PLAN" && "$PLAN" != - && "$PLAN" != */* ]] || return 1
  file="$PROMOTE/$PLAN/PLAN.md"
  if [[ "$PLAN" != temp-* ]]; then
    [[ -f "$file" && ! -L "$file" ]] || return 1
    text="$(<"$file")"
    # 이미 완료된 계획에도 일을 더 시키면 기록이 남아야 한다. 저절로 만든 계획을 사람이 확인해 닫았을 때만 묻지 않는다(다시 쓰게 하지 않는다)
    case "$(scv_plan_fm_get "$text" status)" in obsolete|archived|superseded) return 1 ;; esac
    [[ "$(scv_plan_fm_get "$text" origin)" != auto || "$text" != *"사람이 확인해 완료로"* ]] || return 1
  fi
  said="$(scv_lead_told_result "$(scv_lead_end_note "$LAST")")"
  [[ -n "$said" ]] || return 1
  from="$(scv_lead_given_at "$(LC_ALL=C awk -F'\t' -v a="$AGENT" '$4 == a' "$LEDGER")" "$AGENT")"; from="${from:-0}"
  # 이번 일의 시작 = 말을 받은 때. 그 뒤에 이미 끝난 적이 있으면(뒤의 일을 기다린 끝은 빼고) 그 끝부터다
  start="$(LC_ALL=C awk -F'\t' -v a="$AGENT" -v t="$from" '$1 == "end" && $4 == a && $8 != "said:wait" && ($2 + 0 >= t + 0) { t = $2 } END { print t + 0 }' "$LEDGER")"
  IFS='|' read -r asked last held <<< "$(LC_ALL=C awk -F'\t' -v a="$AGENT" -v from="$from" '
    # 미뤄 둔 물음(held)은 말이 다시 가도 남는다 — 넷째 값이 그 일의 시작이다. 한 번 물으면 지워진다
    $3 == a && $1 == "held" && $5 ~ /^[0-9]+$/ && !(($5) in seen) { seen[$5] = 1; h = h " " $5 }
    $3 == a && $1 ~ /^(end-ask|step|shape-ask|held-off)$/ { h = ""; split("", seen) }
    $3 == a && ($2 + 0 >= from + 0) { if ($1 == "end-ask") n++; if ($1 ~ /^(step|stepped|shape-ask|end-ask)$/) last = $1 } END { print n + 0 "|" last "|" h }' "$RL" 2>/dev/null)"
  [[ "${asked:-0}" == 0 && "$last" != shape-ask ]] || return 1
  # 미룬 뒤에 그 일을 적었으면 미룬 것을 버린다 — 남겨 두면 옛 기록이 새 일의 기록으로 세어져 새 일을 묻지 않는다
  text="$(cat "$PROMOTE"/*/PLAN.md 2>/dev/null)"; steps="$held"; held=""
  for last in $steps; do
    [[ "$(scv_pr_recorded "$text" "$AGENT" "$last")" == yes ]] || { [[ -n "$held" && "$held" -le "$last" ]] || held="$last"; }
  done
  [[ -z "$steps" || -n "$held" ]] || rec_append held-off "$PLAN"
  [[ -z "$held" || "$held" -ge "$start" ]] || start="$held"
  if [[ "$(scv_pr_recorded "$text" "$AGENT" "$start")" == yes ]]; then return 1; fi
  rows="$(tool_chunks "$TRANSCRIPT" "$start")"
  made="$(scv_pr_made "$rows")"
  [[ "$(scv_pr_small_covers "$made" "$rows")" != yes ]] || return 1
  if [[ "$PLAN" == temp-* ]]; then
    # 임시 폴더에 새로 쓴 글만 있으면 세거나 찾아보는 일일 수 있다 — 조사를 계획으로 만들지 않는다
    made="$(LC_ALL=C awk '/^F\t/' <<<"$made")"
    [[ -n "$made" ]] || return 1
    attach_if_temp "$(cut -f2 <<<"$made")"
    file="$PROMOTE/$PLAN/PLAN.md"
    [[ "$PLAN" != temp-* && -f "$file" ]] || return 1
  fi
  kind="$(scv_lead_said_kind "$LAST")"
  [[ -n "$kind" || "$(scv_lead_said_open "$LAST")$(scv_lead_said_mid "$LAST")" == nono ]] || kind="said:mid"
  case "$(scv_pr_end_ask "$made" no "$kind" "${asked:-0}")" in
    held) rec_append held "$PLAN" "$start"; return 1 ;;
    ask) ;;
    *) return 1 ;;
  esac
  rec_append end-ask "$PLAN"
  text="$(<"$file")"
  if [[ "$(scv_plan_fm_get "$text" origin)" == auto ]]; then
    printf '%s\n' "[SCV 일의 끝] 이번 일에서 만들거나 고친 것($(head -n 3 <<<"$made" | cut -f2 | paste -sd ' ' -))이 계획에 적혀 있지 않다. 사실대로 적고 다시 끝낸다."
    scv_pr_shape_text "$AGENT" "$PLAN" "$SCRIPT_DIR/record.sh" "$PWD"
  else
    steps="$(LC_ALL=C awk -F'\t' 'NR == FNR { if ($2 == "끝") d[$1] = 1; next } $1 != "" && !($1 in d) { print $1 "\t" $3 }' <(scv_plan_step_last "$text"; echo) <(scv_plan_steps "$text"; echo))"
    [[ "$(scv_plan_fm_get "$text" status)" != done || -n "$(scv_plan_look_steps "$text")" ]] || steps=""
    scv_pr_end_text "$AGENT" "$PLAN" "$steps" "$made" "$SCRIPT_DIR/plan-link.sh" "$PWD" "$([[ "$(scv_plan_append_gate "$text")" == pass ]] && echo yes)"
  fi
}

# @effect shape_ask
# 이유: 대조를 통과한 에이전트의 계획이 저절로 만든 계획(origin: auto)이면, 제목 · 목표 · 단계를 실제 한 일로 고쳐 쓰라는 글을 낸다 — 첫마디로 만든 목표가 그대로 남아 계획이 빈 껍데기가 되던 것을 막는다. 맡긴 말 하나에 한 번만 묻고, 이미 고쳐 썼거나 사람이 확인해 닫은 계획 · 뒤에서 도는 일을 기다리는 끝이면 묻지 않는다. 계획 글과 기록 장부를 읽는다. 물었으면 성공(0)
shape_ask() {
  local file="$PROMOTE/$PLAN/PLAN.md" text
  case "$PLAN" in ""|-|temp-*|*/*) return 1 ;; esac
  [[ -f "$file" && ! -L "$file" && ! -L "$RL" ]] || return 1
  text="$(<"$file")"
  [[ "$(scv_plan_fm_get "$text" origin)" == auto && "$text" != *"사람이 확인해 완료로"* ]] || return 1
  # 단계를 적어 in_progress 가 된 자동 계획도 같다 — 단계 없이 in_progress 면 사람이 상태를 바꾼 것이라 두고 본다
  case "$(scv_plan_fm_get "$text" status)" in draft|done) ;; in_progress) [[ -n "$(scv_plan_steps "$text")" ]] || return 1 ;; *) return 1 ;; esac
  [[ -n "$(scv_lead_told_result "$(scv_lead_end_note "$LAST")")" && "$(scv_lead_said_kind "$LAST")" != "said:wait" ]] || return 1
  [[ "$(LC_ALL=C awk -F'\t' -v a="$AGENT" '$3 == a { if ($1 == "run" || $1 == "more") n = 0; if ($1 ~ /^shape/) n = 1 } END { print n + 0 }' "$RL" 2>/dev/null)" == 0 ]] || return 1
  rec_append shape-ask "$PLAN"
  scv_pr_shape_text "$AGENT" "$PLAN" "$SCRIPT_DIR/record.sh" "$PWD"
}

# @effect shape_plan
# 이유: 저절로 만든 계획 글의 제목 · 목표 · 단계를 받은 값으로 고쳐 쓴다 — 단계는 같은 글이 있으면 그 단계, 없으면 맨 뒤에 붙이고, 상태를 진행 줄로 적는다(plan-link.sh progress). 사람이 쓴 계획은 고치지 않는다. 받는 값은 계획 이름, 읽는 값은 TITLE · GOALS · SHAPES("상태|글" 줄들) · SAME
shape_plan() {
  local slug="$1" file="$PROMOTE/$1/PLAN.md" text old new row state words num last todo=""
  [[ -n "$slug" && "$slug" != */* && -f "$file" && ! -L "$file" ]] || { echo "계획이 없다: $slug" >&2; return 1; }
  old="$(cat "$file"; printf x)"; old="${old%x}"; text="$old"
  [[ "$(scv_plan_fm_get "$text" origin)" == auto ]] || { echo "저절로 만든 계획(origin: auto)이 아니라 고쳐 쓰지 않는다: $slug — 단계 기록은 plan-link.sh progress 로 적는다" >&2; return 1; }
  if [[ -n "$SAME" ]]; then rec_append shape "$slug"; echo "SHAPED: $slug (그대로 둠)"; return 0; fi
  [[ -n "$TITLE$GOALS$SHAPES" ]] || { echo "사용: record.sh shape --agent <A> <계획> --title <제목> --goal <목표> --step \"done|한 일\" (또는 --same)" >&2; return 1; }
  while IFS= read -r row; do
    [[ -n "$row" ]] || continue
    case "${row%%|*}" in doing|done|review|blocked) [[ "$row" == *"|"?* ]] && continue ;; esac
    echo "단계는 \"상태|글\" 로 쓴다(상태: doing · done · review · blocked): $row" >&2; return 1
  done <<< "$SHAPES"
  text="$(scv_pr_shape "$text" "$TITLE" "$GOALS")"$'\n'
  while IFS='|' read -r state words; do
    [[ -n "$words" ]] || continue
    num="$(scv_plan_steps "$text" | LC_ALL=C awk -F'\t' -v w="$words" '$3 == w { print $1; exit }')"
    if [[ -z "$num" ]]; then
      new="$(scv_plan_insert_step "$text" 9999 "$words"; printf x)"; text="${new%x}"
      num="$(scv_plan_steps "$text" | tail -n 1 | cut -f1)"
    fi
    todo="$todo$num|$state|$words"$'\n'
  done <<< "$SHAPES"
  # 제목 · 목표 · 단계가 갖춰졌으면 임시가 아니라 진짜 계획이다
  if [[ "$(scv_plan_fm_get "$text" status)" == draft && -n "$(scv_plan_steps "$text")" ]]; then new="$(scv_plan_fm_set "$text" status in_progress; printf x)"; text="${new%x}"; fi
  [[ "$(cat "$file"; printf x)" == "${old}x" ]] || { echo "그 사이 계획이 바뀌었다 — 다시 부른다" >&2; return 1; }
  printf '%s' "$text" > "$file" 2>/dev/null || return 1
  last="$(scv_plan_step_last "$text")"
  while IFS='|' read -r num state words; do
    [[ -n "$num" ]] || continue
    case "$state" in doing) row=시작 ;; done) row=끝 ;; review) row="확인 기다림" ;; *) row=막힘 ;; esac
    [[ $'\n'"$last"$'\n' != *$'\n'"$num$T$row"$'\n'* ]] || continue
    PROMOTE_DIR="$PROMOTE" bash "$SCRIPT_DIR/plan-link.sh" progress "$slug" --step "$num" --state "$state" --agent "$AGENT" --note "$words" --accept-conflict </dev/null >/dev/null 2>&1 || true
  done <<< "$todo"
  rec_append shape "$slug"
  echo "SHAPED: $slug"
}

# @effect plans_naming
# 이유: 계획 글들을 처음부터 끝까지 한 번에 읽어, 고친 파일의 이름이 온전히 나오는 계획을 "계획 탭 파일 이름 탭 자리" 줄로 낸다 — 앞뒤에 이름을 잇는 글자가 붙으면 다른 파일이다(data.js 속의 a.js). 자리는 목표 · 단계가 있는 본문이면 body, 변경 이력에만 있으면 past 다. 이력에는 지나간 일의 파일이 쌓여, 이름이 같다는 것만으로는 그 계획의 일이라고 말할 수 없다
plans_naming() {
  local f; local -a list=()
  for f in "$PROMOTE"/*/PLAN.md; do [[ ! -f "$f" ]] || list+=("$f"); done
  [[ -n "$1" && ${#list[@]} -gt 0 ]] || return 0
  printf '%s\n' "$1" | LC_ALL=C awk '
    FNR == 1 { file++; part = "body"; if (file != 1) { k = split(FILENAME, p, "/"); slug = p[k - 1] } }
    file == 1 { k = split($0, p, "/"); if (p[k] != "" && !(p[k] in have)) { have[p[k]] = 1; name[++n] = p[k] } ; next }
    /^## / { part = ($0 ~ /^## 변경 이력/) ? "past" : "body" }
    { for (i = 1; i <= n; i++) {
        if ((slug, i, part) in done || !index($0, name[i])) continue
        rest = $0; last = ""
        while ((at = index(rest, name[i])) != 0) {
          if (at > 1) last = substr(rest, at - 1, 1)
          rest = substr(rest, at + length(name[i]))
          if (last !~ /[A-Za-z0-9_.-]/ && rest !~ /^[A-Za-z0-9_-]/) { done[slug, i, part] = 1; print slug "\t" name[i] "\t" part; break }
          last = substr(name[i], length(name[i]), 1)
        }
      } }' - "${list[@]}" 2>/dev/null
}

# @effect plan_heads
# 이유: 계획 글들을 한 번에 읽어 "계획 탭 본문 앞부분(6000바이트까지, 변경 이력 앞까지, 한 줄로)" 줄로 낸다 — 받은 파일 이름 줄(plans_naming)에 나온 계획은 그 이름을 본문 뒤에, 이력에만 나온 이름은 셋째 칸에 붙인다. 계획마다 프로그램을 몇 개씩 띄우면 계획 160개에 2초가 넘게 걸려, 끝 대조가 제한 시간을 넘겼다
plan_heads() {
  local f; local -a list=()
  for f in "$PROMOTE"/*/PLAN.md; do [[ ! -f "$f" ]] || list+=("$f"); done
  [[ ${#list[@]} -gt 0 ]] || return 0
  printf '%s\n' "$1" | LC_ALL=C awk -F'\t' '
    function put(slug) { if (slug != "") print slug "\t" substr(text, 1, 6000) ((slug in body) || (slug in past) ? " " body[slug] "\t" past[slug] : "") }
    FNR == 1 { file++; if (file != 1) { put(slug); k = split(FILENAME, p, "/"); slug = p[k - 1]; text = ""; shut = 0 } }
    file == 1 { if ($3 == "body") body[$1] = body[$1] $2 " "; if ($3 == "past") past[$1] = past[$1] $2 " "; next }
    shut { next }
    /^## 변경 이력/ || length(text) >= 6000 { shut = 1; next }
    { gsub(/\t/, " "); text = text $0 " " }
    END { put(slug) }' - "${list[@]}" 2>/dev/null
}

# @effect move_receipts
# 이유: 이 에이전트의 접수 줄을 한 계획(첫째 값)에서 떼어 다른 계획(둘째 값)으로 옮기고, 장부가 그 계획을 따르게 한다. 파일 이름 줄은 그대로 둔다(기록이 어느 계획에 있든 대조는 모든 계획을 읽는다)
move_receipts() {
  local from="$1" to="$2" ftext prog moved rest n=0 blk body head_line
  [[ -n "$from" && "$from" != "$to" && -f "$PROMOTE/$from/PLAN.md" && ! -L "$PROMOTE/$from/PLAN.md" ]] || return 0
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
  [[ -n "$moved" ]] || { notice_add "[SCV 기록] 에이전트 $AGENT 의 접수 줄이 계획 $from 에 없어 옮기지 못했다."; return 0; }
  rest="$(printf '%s' "$ftext" | MODE=keep AGENT_ID="$AGENT" LC_ALL=C awk "$prog"; printf x)"; rest="${rest%x}"
  printf '%s' "$rest" > "$PROMOTE/$from/PLAN.md" 2>/dev/null || true
  while IFS= read -r -d $'\x01' blk; do
    [[ -n "$blk" ]] || continue
    body="${blk#- }"; head_line="${body%%$'\n'*}"
    add_history "$to" "$(printf '%s\n%s' "$head_line" "$(printf '%s' "$blk" | sed '1d; s/^  - //')")"
    n=$((n + 1))
  done <<< "$moved"
  [[ -L "$LEDGER" ]] || printf '%s\n' "$(scv_lead_ledger_row made "$(now)" "$SESSION" "$AGENT" "$to" "" "" "" "")" >> "$LEDGER" 2>/dev/null || true
  notice_add "[SCV 기록] 에이전트 $AGENT 의 접수 줄 ${n}개를 계획 $from 에서 $to 로 옮겼다."
}

# @effect gather_own_plan
# 이유: 첫 수정에서 자동 계획이 생긴 뒤 에이전트가 자기 계획을 만들었으면, 기록이 갈라지지 않게 접수 줄을 그 계획으로 옮기고 자동 계획은 옮긴 것으로 닫는다. 사람이 손본 자동 계획(상태가 draft 도, 이 에이전트가 단계를 적어 in_progress 가 된 것도 아님)은 닫지 않는다. PLAN 에 지금 계획이 있어야 한다
gather_own_plan() {
  local f slug text
  case "$PLAN" in ""|temp-*|*-auto-"${AGENT:0:6}") return 0 ;; esac
  [[ -f "$PROMOTE/$PLAN/PLAN.md" && ! -L "$PROMOTE/$PLAN/PLAN.md" ]] || return 0
  for f in "$PROMOTE"/*-auto-"${AGENT:0:6}"/PLAN.md; do
    [[ -f "$f" && ! -L "$f" ]] || continue
    slug="${f%/PLAN.md}"; slug="${slug##*/}"
    text="$(cat "$f"; printf x)"; text="${text%x}"
    [[ "$(scv_plan_fm_get "$text" origin)" == auto ]] || continue
    case "$(scv_plan_fm_get "$text" status)" in
      draft) ;;
      in_progress) LC_ALL=C awk -F'\t' -v a="$AGENT" -v p="$slug" '$1 == "shape" && $3 == a && $4 == p { hit = 1 } END { exit !hit }' "$RL" 2>/dev/null || continue ;;
      *) continue ;;
    esac
    grep -qxF -- "  - 에이전트: $AGENT" "$f" || continue
    move_receipts "$slug" "$PLAN"
    add_history "$slug" "**$(today) 옮김** — 에이전트가 스스로 만든 계획 $PLAN 으로 기록을 모았다"
    text="$(cat "$f"; printf x)"; text="${text%x}"
    text="$(scv_plan_fm_set "$text" status superseded; printf x)"
    printf '%s' "${text%x}" > "$f" 2>/dev/null || true
  done
}

# @effect outside_temp
# 이유: 임시 폴더에 있고 이 프로젝트에도, 같은 저장소의 다른 작업 폴더에도 들지 않는 파일이면 참 — 확인용 글을 코드 수정으로 보지 않는다
outside_temp() {
  local d WTS HEADS PREFIX ROOTS r
  case "$1" in /tmp/*|/private/tmp/*|/var/folders/*|/private/var/folders/*|"${TMPDIR:-/tmp}"/*) ;; *) return 1 ;; esac
  repo_layout || true
  d="${1%/*}"; while [[ "$d" == */* && ! -d "$d" ]]; do d="${d%/*}"; done
  d="$(cd "${d:-/}" 2>/dev/null && pwd -P)"
  while IFS= read -r r; do
    r="${r#=}"; [[ -n "$r" ]] || continue
    case "$1/" in "$r"/*) return 1 ;; esac
    case "$d/" in "$r"/*) return 1 ;; esac
  done <<< "$ROOTS"
  return 0
}

# @effect attach_if_temp
# 이유: 이 에이전트의 계획이 임시 계획이면, 고친 파일과 받은 말로 같은 목표의 할 일이 남은 계획에 붙이거나, 확실하지 않으면 새 자동 계획을 만든다 — 지휘 장부에 새 계획 줄을 적고, 보관해 둔 접수 줄을 옮기고, 지휘 세션의 다음 턴에 알린다. PLAN 에 계획 이름을 둔다
attach_if_temp() {
  local files="$1" row said cands f slug text pick how n day dir named top
  row="$(agent_row)"; PLAN="${row%%$'\t'*}"; STEPS="${row#*$'\t'}"
  case "$PLAN" in temp-*) ;; *) return 0 ;; esac
  said="$(agent_notes | head -n 6 | tr '\n' ' ')"
  # 낱말은 계획 글의 본문 앞부분에서만, 파일 이름은 전체에서 찾되 변경 이력에만 나온 것은 따로 넘긴다(셋째 칸)
  named="$(plans_naming "$files")"
  cands="$(plan_heads "$named")"
  # 할 일이 남지 않은 계획은 뺀다 — 단계를 읽는 일은 느리므로 점수가 높은 계획부터 보고, 할 일이 남은 계획의 점수가 정해지면 그 아래는 읽지 않는다
  text=""; top=""
  while IFS="$T" read -r n slug; do
    [[ -n "$slug" ]] || continue
    [[ -z "$top" || "$n" -eq "$top" ]] || break
    plan_open "$PROMOTE/$slug/PLAN.md" && { text="$text$n$T$slug"$'\n'; top="$n"; }
  done <<< "$(scv_pr_attach_scores "$cands" "$files" "$said" | LC_ALL=C sort -t "$T" -k1,1nr)"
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
  notice_add "[SCV 기록] 에이전트 $AGENT 가 결과물을 만들거나 고쳐 임시 계획에서 계획 $PLAN 으로 갔다($how · 접수 줄 ${n}개 옮김). 잘못 붙었으면 말해 줘 — 옮긴다."
}

# @effect check_in_time
# 이유: 끝 대조를 자식 셸로 돌리며 시계를 본다 — 제한 안에 끝나면 그 글을 그대로 내고, 넘으면 자식을 멈추고 "확인 못 함"을 지휘 장부 · 기록 장부 · 지휘 세션의 다음 턴 글에 남긴다(끝 줄은 훅이 이어서 적는다). 견줄 바탕은 그대로 두므로, 이 에이전트가 다음에 끝날 때 이번 변경까지 처음부터 다시 견준다
check_in_time() {
  local kid="" out="" left row
  exec 3< <(SCV_RECORD_KID=1 exec bash "$SCRIPT_DIR/record.sh" stop-check --session "$SESSION" --agent "$AGENT" --last "$LAST" --transcript "$TRANSCRIPT" 2>/dev/null)
  SECONDS=0
  if IFS= read -r -t "$LIMIT" kid <&3; then
    left=$((LIMIT - SECONDS)); [[ "$left" -ge 1 ]] || left=1
    if IFS= read -r -d $'\036' -t "$left" out <&3; then exec 3<&-; printf '%s' "$out"; return 0; fi
  fi
  if [[ "$kid" =~ ^[0-9]+$ ]]; then
    kill -9 "$kid" 2>/dev/null
    # 멈춘 자식은 자기 임시 폴더를 지우지 못한다
    [[ -L "$SNAPDIR" ]] || rm -rf "$SNAPDIR/.read.$kid."* 2>/dev/null
  fi
  exec 3<&-
  row="$(agent_row)"; [[ -n "$row" ]] || return 0
  rec_append unknown "시간 안에 못 견줌"
  # 이번 일의 기록을 못 물었다 — 시작 시각과 함께 적어 두고, 이 에이전트가 다음에 끝날 때 그때부터의 일을 묻는다(finish_ask)
  if [[ -n "$LAST" ]]; then rec_append held "${row%%$'\t'*}" "$(scv_lead_given_at "$(LC_ALL=C awk -F'\t' -v a="$AGENT" '$4 == a' "$LEDGER")" "$AGENT")"; fi
  [[ -L "$LEDGER" ]] || printf '%s\n' "$(scv_lead_ledger_row unmatched "$(now)" "$SESSION" "$AGENT" "${row%%$'\t'*}" "-" "unknown" "" "${LIMIT}초 안에 못 견줌")" >> "$LEDGER" 2>/dev/null || true
  notice_add "[SCV 기록] 에이전트 $AGENT: 바뀐 파일과 계획 기록을 ${LIMIT}초 안에 다 견주지 못해 확인 못 함으로 끝났다. 견줄 바탕은 그대로 두었다 — 그 에이전트에게 말을 보내면 다음에 끝날 때 이번 변경까지 다시 견주고, 계획 기록도 다시 묻는다. 더 시킬 일이 없으면 한 일이 계획(${row%%$'\t'*})에 적혔는지 보고, 빠졌으면 적는다(plan-link.sh progress)."
}

if [[ "$CMD" == "stop-check" ]]; then
  [[ -n "$AGENT" ]] || exit 0
  if [[ -z "${SCV_RECORD_KID:-}" ]]; then check_in_time; exit 0; fi
  unset SCV_RECORD_KID
  # 자식: 첫 줄에 자기 번호, 스스로 끝났으면 맨 뒤에 끝 표시 — 표시가 없으면 끊긴 것이다
  printf '%s\n' "$$"
  trap 'printf "\036"' EXIT
fi

case "$CMD" in
  snap)
    [[ -n "$AGENT" ]] || exit 0
    # 아직 끝을 보지 못한 일이 있거나(앞의 수정이 대조를 통과하지 않음) 도는 중에 받은 말이면 바탕을 다시 찍지 않는다 — 다시 찍으면 앞의 수정이 기록 없이 끝난다
    IFS='|' read -r _ _ _ _ _ _ since open _ <<< "$(ask_state)"
    keep=""; if [[ "${open:-0}" == 1 || ( "$LIVE" == yes && "${since:-0}" != 0 ) ]]; then keep=1; fi
    if [[ -n "$keep" && ( -f "$SNAPDIR/$AGENT" || -f "$SNAPDIR/$AGENT.tool" ) && ! -L "$SNAPDIR" && ! -L "$SNAPDIR/$AGENT" ]]; then mark_seen; rec_append more; exit 0; fi
    take_base
    [[ -d "$SNAPDIR" && ! -L "$SNAPDIR" && ! -L "$SNAPDIR/$AGENT" ]] || exit 0
    # 2주 넘게 안 쓴 이어 읽기 파일(끝난 에이전트의 것 · 끊긴 읽기의 임시 파일)은 치운다
    [[ ! -d "$SNAPDIR/.tools" || -L "$SNAPDIR/.tools" ]] || find "$SNAPDIR/.tools" -type f -mtime +14 -exec rm -f {} + 2>/dev/null
    # git 이 없어 바탕도 없으면(쓰기 기록으로 대조) 이어지는 일로만 적는다
    if [[ -n "$keep" && ! -f "$SNAPDIR/$AGENT" ]]; then rec_append more; else rec_append run; fi
    ;;
  receipt)
    [[ -n "$AGENT" && -n "$NOTE" ]] || exit 0
    row="$(agent_row)"; plan="${row%%$'\t'*}"
    [[ -n "$plan" && "$plan" != temp-* && -f "$PROMOTE/$plan/PLAN.md" ]] || exit 0
    # 단계가 없는 자동 계획은 에이전트가 끝나면 닫힌다 — 일이 다시 갔으면 계획도 다시 연다(아래에서 같은 말이라 줄을 더하지 않아도 일은 간 것이다)
    [[ "$(scv_plan_auto_bare "$(cat "$PROMOTE/$plan/PLAN.md" 2>/dev/null)")" != done ]] \
      || bash "$SCRIPT_DIR/plan-link.sh" settle auto "$plan" handed </dev/null >/dev/null 2>&1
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
    outside_temp "$FILE" && exit 0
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
    gather_own_plan
    IFS='|' read -r backs asks nonce adig verdict_in udig since open pdig <<< "$(ask_state)"
    RED="$(red_state)"; OWED=""; RSINCE="${since:-0}"; snap=""
    # 바뀐 파일을 알아내는 길: 시작 때 찍은 모습과 비교(셸로 바뀐 것 · 커밋한 것 · 다른 작업 폴더의 것까지), 모습이 없으면 쓰기 도구 기록, 둘 다 없으면 알 수 없음
    CHANGED_MODE=""; changed=""
    if [[ -f "$SNAPDIR/$AGENT" && ! -L "$SNAPDIR/$AGENT" ]] && snap="$(git_snapshot)"; then
      CHANGED_MODE=git; repo_layout || true
      changed="$(gather_changes "$snap" "${since:-0}")"
    else
      repo_layout || true
      changed="$(tool_changes "${since:-0}")"
      if [[ -n "$changed" || ( -f "$JOURNAL/.lead-files" && ! -L "$JOURNAL/.lead-files" ) ]]; then CHANGED_MODE=tool; fi
    fi
    changed="$(LC_ALL=C awk -F'\t' '$1 != "" && $1 !~ /^scv\// && $1 !~ /\/scv\//' <<<"$changed")"
    if [[ -z "$CHANGED_MODE" ]]; then finish_ask && exit 0; rec_append unknown "바뀐 파일을 알 수 없음"; [[ -L "$LEDGER" ]] || printf '%s\n' "$(scv_lead_ledger_row unmatched "$(now)" "$SESSION" "$AGENT" "$PLAN" "-" "unknown" "" "바뀐 파일을 알 수 없음")" >> "$LEDGER" 2>/dev/null || true; notice_add "[SCV 기록] 에이전트 $AGENT: 바뀐 파일을 알 수 없어 확인 못 함(git 도 쓰기 기록도 없음)."; exit 0; fi
    allfiles="$(LC_ALL=C awk -F'\t' '$1 != "" && !s[$1]++ { print $1 }' <<<"$changed")"
    # 주인이 분명한 파일만 이 에이전트의 일이다 — 남의 것으로 분명한 파일은 빼고, 주인을 모르는 파일은 아무도 막지 않되 장부에 남겨 마지막 에이전트가 끝날 때 한 번 알린다.
    # 쓰기 기록이 없는 곳(git 없이 쓰기 기록으로 대조하는 경우)은 이미 이 에이전트가 쓴 파일뿐이다.
    files="$allfiles"
    if [[ "$CHANGED_MODE" == git && -n "$allfiles" ]]; then
      cls="$(classify_files "$changed" "${since:-0}")"
      files="$(LC_ALL=C awk -F'\t' '$2 == "mine" { print $1 }' <<<"$cls")"
      # 커밋으로만 보이는 것은 남이 커밋했거나 받아 온 것이라 주인 모름으로 남기지 않고, 다른 작업 폴더의 것은 일이 시작된 뒤에 쓰인 파일만 남긴다
      REC_AT="$(now)"
      while IFS="$T" read -r f sum at; do
        [[ -n "$f" ]] || continue
        if [[ "$at" != - ]]; then [[ "$at/$f" -nt "$SNAPDIR/$AGENT" ]] || continue; fi
        rec_append orphan "$f" "$sum" "$at"
      done <<< "$(LC_ALL=C awk -F'\t' 'NR == FNR { if ($2 == "none") n[$1] = 1; next } ($1 in n) && $2 != "K" && !s[$1]++ { print $1 "\t" $3 "\t" $4 }' <(printf '%s\n' "$cls") <(printf '%s\n' "$changed"))"
    fi
    orphan_sweep
    # 앞에서 안 맞은 채 끝난 파일이 있으면 그것까지 함께 견준다 — 새 일만 맞았다고 앞의 빨강을 끄지 않는다
    owed_merge
    # 이 에이전트의 것이 없으면 끝을 본 것이다 — 뒤에 말로 깨우면 그때의 모습이 새 바탕이다
    if [[ -z "$files" ]]; then
      [[ "${open:-0}" != 1 ]] || rec_append clean
      if [[ "$RED" == unknown ]]; then red_off "다시 견줘 보니 기록할 것이 남지 않음"; elif [[ -n "$OWED" ]]; then red_off "안 맞던 파일이 되돌려져 맞출 것이 없음"; fi
      finish_ask; exit 0
    fi
    attach_if_temp "$files"
    digest="$(content_digest "$files" "$changed")"
    # 이 일을 이미 한 번 끝까지 시도했고(안 맞음) 그 뒤 바뀐 것도 새로 적은 기록도 없으면 다시 막지 않는다 — 이어서 시키면 새 일이다.
    if [[ -n "$udig" && "$udig" == "$digest" && "$(recorded_files "$((since + 1))")" != *$'\n'* ]]; then step_ask; exit 0; fi
    # 이미 통과한 내용 그대로면 다시 묻지 않는다
    if [[ -n "$pdig" && "$pdig" == "$digest" && "$RED" != red ]]; then
      take_base; [[ "${open:-0}" != 1 ]] || rec_append clean
      red_off "이미 통과한 내용 그대로임"; step_ask; exit 0
    fi
    rf="$(recorded_files "$RSINCE")"
    LANDED="${rf%%$'\n'*}"
    named=""; [[ "$rf" == *$'\n'* ]] && named="${rf#*$'\n'}"
    # 전체 경로로 적었거나 다른 작업 폴더의 경로로 적었어도 같은 파일이면 맞는 것으로 본다. 프로젝트 밖 파일은 이 저장소로 알 수 없어 뺀다
    named="$(scv_pr_inside "$(scv_pr_canon "${named//$T/ }" "$ROOTS")")"   # 이름 속 탭은 빈칸으로 본다(git_snapshot 과 같게)
    named="$(scv_pr_unglob "$named" "$allfiles")"
    # 지금 계획에도 기록이 있으면 그대로 두고, 스스로 만든 계획에서 자동 계획으로는 되돌아가지 않는다
    land=""
    for f in $LANDED; do case "$f" in *-auto-"${AGENT:0:6}") ;; *) [[ -n "$land" && "$f" != "$PLAN" ]] || land="$f" ;; esac; done
    if [[ -n "$land" && "$land" != "$PLAN" && "$PLAN" != temp-* && -f "$PROMOTE/$land/PLAN.md" ]]; then
      [[ -L "$LEDGER" ]] || printf '%s\n' "$(scv_lead_ledger_row made "$(now)" "$SESSION" "$AGENT" "$land" "" "" "" "")" >> "$LEDGER" 2>/dev/null || true
      notice_add "[SCV 기록] 에이전트 $AGENT 의 기록은 계획 $land 에 쌓였다(넘긴 계획은 $PLAN) — 지휘 기록을 $land 로 고쳤다."
      PLAN="$land"; gather_own_plan
    fi
    # 빠짐은 이 에이전트의 파일만으로, 남음은 바뀐 파일 전체로 본다 — 남의 파일을 적었다고 막지 않는다
    miss="$(scv_pr_diff "$files" "$named" | grep '^빠짐' || true)"
    # 쓰기 도구 기록으로만 견줄 때는 셸로 고친 파일이 안 보이므로, 적은 파일이 정말 안 바뀌었는지 말할 수 없다 — 남음을 따지지 않는다
    extra=""
    if [[ "$CHANGED_MODE" == git ]]; then
      extra="$(scv_pr_diff "$allfiles" "$(judged_names "$named" "$allfiles" "$since")" | grep '^남음' || true)"
      [[ -z "$extra" ]] || extra="$(scv_pr_diff "$allfiles"$'\n'"$(told_before)"$'\n'"$(corrected_names "$allfiles")" "$(judged_names "$named" "$allfiles" "$since")" | grep '^남음' || true)"
    fi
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
        if [[ "$CHANGED_MODE" == tool ]]; then
          why="git 없음"; ! git rev-parse --is-inside-work-tree >/dev/null 2>&1 || why="견줄 시작 모습이 없거나 바뀐 파일이 너무 많음"
          notice_add "[SCV 기록] 에이전트 $AGENT: 쓰기 도구로 바뀐 파일만 대조했다($why — 셸로 바뀐 파일은 가리지 못함)."
        fi
        take_base
        # 앞의 빨강이 무엇이었는지 남아 있지 않으면 이번 통과는 그것을 견준 것이 아니다 — 맞춰짐으로 적지 않는다
        if [[ "$RED" == red && -z "$OWED" ]]; then notice_add "[SCV 기록] 에이전트 $AGENT: 이번 일은 맞지만, 앞의 '안 맞음'은 어느 파일이었는지 남아 있지 않아 견주지 못했다 — 그 표시는 그대로 둔다."
          # 이번에 맞춘 파일은 목록에서 비운다 — 남겨 두면 끝날 때마다 같은 파일의 확인을 또 요청한다
          [[ -L "$SNAPDIR" || -L "$SNAPDIR/$AGENT.owed" ]] || printf 'blind\n' > "$SNAPDIR/$AGENT.owed" 2>/dev/null || true
        else red_off "기록과 코드가 맞춰짐"; fi
        shape_ask || step_ask
        ;;
      back-record)
        rec_append back record "$extra"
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
        # 놓아 준 수정은 새 말이 올 때까지 다시 묻지 않는다 — 지금 모습이 새 바탕이고, 맞춰야 할 파일은 따로 적어 둔다
        owed_save
        take_base
        ;;
    esac
    ;;
  reattach)
    to="${FILE:-}"
    [[ -n "$AGENT" && -n "$to" && -f "$PROMOTE/$to/PLAN.md" && ! -L "$PROMOTE/$to/PLAN.md" ]] || { echo "사용: record.sh reattach --agent <A> <계획 이름>" >&2; exit 0; }
    row="$(agent_row)"; move_receipts "${row%%$'\t'*}" "$to"
    ;;
  shape)
    [[ -n "$AGENT" ]] || { echo "사용: record.sh shape --agent <A> <계획> …" >&2; exit 0; }
    shape_plan "$FILE" || true
    ;;
  renew)
    [[ -n "$SESSION" ]] || exit 0
    while IFS= read -r AGENT; do
      [[ -z "$AGENT" ]] || { take_base; rec_append run; } < /dev/null
    done <<< "$(running_here)"
    ;;
  notice)
    [[ -s "$NOTICE" && ! -L "$NOTICE" ]] || exit 0
    cat "$NOTICE" 2>/dev/null; : > "$NOTICE" 2>/dev/null || true
    ;;
esac
exit 0
