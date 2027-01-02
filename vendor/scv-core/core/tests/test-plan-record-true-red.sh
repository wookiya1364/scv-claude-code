#!/usr/bin/env bash
# test-plan-record-true-red.sh — "안 맞음"은 진짜 안 맞을 때만 뜨고 맞춰지면 꺼진다 · 저절로 만든 계획은 주제가 맞는 곳에만 붙고 실제 한 일로 고쳐 쓴다(scripts/record.sh).
# 틀린 경보(뜨면 안 됨)와 진짜 경보(계속 떠야 함)를 나란히 본다. 임시 git 저장소와 가짜 장부 · 가짜 에이전트 기록 파일로 돈다.
set -uo pipefail
CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REC="$CORE/scripts/record.sh"
PL="$CORE/scripts/plan-link.sh"
command -v jq >/dev/null 2>&1 || { echo "(jq 없음 — 건너뜀)"; exit 0; }
pass=0; failc=0
ok()  { echo "ok $1"; pass=$((pass + 1)); }
bad() { echo "✖ $1" >&2; failc=$((failc + 1)); }
eq()  { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 — 기대 [$2] 실제 [${3:0:300}]"; fi; }
has() { if grep -qF -- "$2" <<<"$3"; then ok "$1"; else bad "$1 — [$2] 가 없다: ${3:0:300}"; fi; }
hasnt() { if grep -qF -- "$2" <<<"$3"; then bad "$1 — [$2] 가 있다"; else ok "$1"; fi; }
T=$'\t'
WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-prr.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT
WORK="$(cd "$WORK" && pwd -P)"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export SCV_TODAY=2026-12-22 CLAUDE_PLUGIN_ROOT="$CORE" SCV_NOW=1000 SCV_RECORD_LIMIT=120

setup() {  # 새 저장소 — 계획 하나(p-real), 에이전트 A1 이 띄워진 장부. 둘째 값이 있으면 A1 의 계획 이름
  R="$WORK/$1"; TP="$WORK/$1-tr/agent-A1.jsonl"; N=0
  mkdir -p "$R/scv/promote/p-real" "$R/scv/journal" "$R/src" "$WORK/$1-tr"
  ( cd "$R" && git init -q . && printf 'x\n' > src/a.js && printf 'y\n' > src/b.js && printf 'z\n' > src/keep.js && printf 'scv/journal/\n' > .gitignore \
    && printf -- '---\ntitle: 로그인 화면\nstatus: testing\n---\n# 로그인 화면\n\n## Suggested path\n\n1. 하나\n2. 둘\n\n## 변경 이력\n\n## Links\n' > scv/promote/p-real/PLAN.md \
    && git add -A && git commit -q -m init )
  printf 'launch\t100\ts1\tA1\t%s\t%s\t%s\t-\tauto\n' "${2:-p-real}" "${3:-2}" "${4:-로그인 화면 고치기}" > "$R/scv/journal/.lead-ledger"
  : > "$TP"
  [[ -n "${NOSNAP:-}" ]] || wake
}
tick() { SCV_NOW=$((SCV_NOW + 10)); export SCV_NOW; }
rec() { ( cd "$R" && bash "$REC" "$@" --session s1 2>/dev/null ); }
wake() { tick; rec snap --agent A1; }
chk() { tick; rec stop-check --agent A1 --transcript "$TP" --last "${1:-}"; }
plink() { tick; ( cd "$R" && SCV_JOURNAL_DIR=scv/journal bash "$PL" "$@" 2>/dev/null ); }
note() { plink progress "${2:-p-real}" --step 2 --note "고침" --agent A1 --files "$1" >/dev/null; }
iso() { jq -nr --argjson t "$1" '$t | todateiso8601'; }
# 쓰기 도구 · 셸 도구를 부른 줄 — 기록 파일에도 남기고 실제로 파일도 바꾼다
t_edit() { tick; N=$((N + 1)); printf '%s\n' "$RANDOM$RANDOM$N" >> "$1"; jq -cn --arg f "$1" --arg t "$(iso "$SCV_NOW")" '{type:"assistant",timestamp:$t,message:{content:[{type:"tool_use",id:"e",name:"Edit",input:{file_path:$f}}]}}' >> "$TP"
  printf 'A1\t%s\n' "${1#"$R"/}" >> "$R/scv/journal/.lead-files"; }
t_sh() { tick; N=$((N + 1)); ( cd "$R" && eval "$1" ); jq -cn --arg c "$1" --arg t "$(iso "$SCV_NOW")" --arg i "b$N" '{type:"assistant",timestamp:$t,message:{content:[{type:"tool_use",id:$i,name:"Bash",input:{command:$c}}]}}' >> "$TP"; }
nonce() { grep -o '확인: 맞음 [^ ]*' <<<"$1" | head -n 1 | awk '{print $3}'; }
verdict() { tick; rec stop-check --agent V9 --last "확인: $2 $(nonce "$1")" >/dev/null; }
# 확인까지 받아 끝낸다 — 끝까지 막힘이 없으면 마지막 글을 낸다
finish() { local o; o="$(chk)"; verdict "$o" 맞음; chk "${1:-}"; }
# 되돌림을 다 써서 안 맞는 채로 끝낸다
go_red() { chk >/dev/null; chk >/dev/null; chk >/dev/null; }
rows() { grep -c "^$1${T}" "$R/scv/journal/.lead-ledger"; }
asked() { grep -c "^ask${T}" "$R/scv/journal/.record-ledger"; }

# ================= R1 · 바뀐 파일이 3,000개를 넘어도 git 으로 견준다 =================
NOSNAP=1 setup many
mkdir -p "$R/pics"; ( cd "$R/pics" && i=0; while [[ $i -lt 3100 ]]; do echo "$i" > "p$i.txt"; i=$((i + 1)); done )
wake
t_sh "printf 'new\n' > src/c.js"
o="$(chk)"; has "R1 진짜: 셸로 고치고 안 적은 파일을 잡는다" "빠짐: src/c.js" "$o"
note src/c.js
o="$(chk)"; hasnt "R1 틀린 경보: 셸로 고쳐 적은 파일을 남음이라 하지 않는다" "남음" "$o"
has "R1 맞게 적었으면 확인으로 간다" "읽을 파일: src/c.js" "$o"

# ================= R2 · git 으로 못 견줄 때(파일이 한도를 넘음) =================
export SCV_RECORD_MAX_FILES=0
setup tool
t_edit "$R/src/a.js"; t_sh "printf 'by shell\n' >> src/b.js"
o="$(chk)"; has "R2 진짜: 쓰기 도구로 고치고 안 적은 파일을 잡는다" "빠짐: src/a.js" "$o"
note "src/a.js, src/b.js"
o="$(chk)"; hasnt "R2 틀린 경보: 안 보이는 셸 수정을 남음이라 하지 않는다" "남음" "$o"
has "R2 확인으로 간다" "읽을 파일: src/a.js" "$o"
verdict "$o" 맞음; eq "R2 확인을 받으면 끝난다" "" "$(chk)"
has "R2 까닭을 사실대로 말한다" "바뀐 파일이 너무 많음" "$(rec notice)"
n="$(asked)"
eq "R2 틀린 경보: 통과한 뒤 내용이 그대로면 다시 묻지 않는다" "" "$(chk)"
wake; eq "R2 말을 받고 고친 것 없이 끝나도 묻지 않는다" "" "$(chk)"
eq "R2 확인을 더 요청하지 않았다" "$n" "$(asked)"
t_edit "$R/src/a.js"; eq "R2 진짜: 통과한 뒤 또 고치면 다시 묻는다" "빠짐: src/a.js" "$(chk | grep -o '빠짐: [^ ]*' | head -n 1)"
unset SCV_RECORD_MAX_FILES

# ================= R3 · 프로젝트 밖 임시 파일은 코드로 세지 않는다 =================
mkdir -p "$WORK/out"
for mode in git tool; do
  [[ "$mode" == git ]] || export SCV_RECORD_MAX_FILES=0
  NOSNAP=1 setup "out-$mode"; echo u > "$R/loose.txt"; wake
  t_edit "$WORK/out/look.js"; eq "R3($mode) 틀린 경보: 임시 파일만 썼으면 묻지 않는다" "" "$(chk)"
  t_edit "$R/src/a.js"; note "src/a.js, $WORK/out/look.js"
  o="$(chk)"; hasnt "R3($mode) 틀린 경보: 임시 파일을 적어도 남음이 아니다" "남음" "$o"
  hasnt "R3($mode) 임시 파일을 안 적었다고 하지 않는다" "빠짐" "$o"
done
unset SCV_RECORD_MAX_FILES

# ================= R4 · 안 바꾼 파일을 적은 것은 계속 잡는다. 앞 일의 파일을 다시 적은 것은 아니다 =================
setup extra; t_edit "$R/src/a.js"; note "src/a.js, src/keep.js"
has "R4 진짜: 고친 적 없는 파일을 적으면 잡는다" "남음: src/keep.js" "$(chk)"
# 안내대로 바로잡은 기록은 옛 줄 때문에 또 막히지 않는다(계획 20270102-auto-a345e4)
has "R4b 갈 길을 말한다" "그 이름을 빼고 한 줄을 새로 적는다" "$(chk)"
setup fixed; t_edit "$R/src/a.js"; note "src/a.js, src/keep.js, src/b.js"
has "R4b 안 바뀐 둘을 적으면 막는다" "남음: src/keep.js, src/b.js" "$(chk)"
tick; note "src/a.js, src/b.js"; o="$(chk)"; hasnt "R4b 뺀 이름은 더 묻지 않는다" "keep.js" "$o"; has "R4b 빼지 않은 이름은 계속 막는다" "남음: src/b.js" "$o"
setup fixed2; t_edit "$R/src/a.js"; note "src/a.js, src/keep.js"; chk >/dev/null
has "R4b 바로잡지 않고 다시 끝내면 계속 막는다" "남음: src/keep.js" "$(chk)"
tick; note src/a.js; has "R4b 바로잡으면 확인으로 간다" "읽을 파일: src/a.js" "$(chk)"
wake; t_edit "$R/src/b.js"; note src/b.js; hasnt "R4b 다음 일에서도 다시 나오지 않는다" "남음" "$(chk)"
note "src/b.js, src/keep.js"; has "R4b 바로잡은 뒤 또 잘못 적으면 다시 막는다" "남음: src/keep.js" "$(chk)"
# 폴더 이름은 끝의 / 가 없어도 그 아래에 바뀐 파일이 있으면 폴더로 본다. 바뀐 파일이 없는 폴더는 계속 막는다
setup dir; mkdir -p "$R/art/new"; t_edit "$R/art/new/one.js"; t_edit "$R/art/new/two.js"; note "art/new"
o="$(chk)"; hasnt "R4c / 없는 폴더 이름은 남음이 아니다" "남음" "$o"; has "R4c 그 아래 파일을 적은 것으로 본다" "읽을 파일: art/new/one.js art/new/two.js" "$o"
note "art/new, src"; has "R4c 바뀐 것이 없는 폴더는 계속 막는다" "남음: src" "$(chk)"
setup again; t_edit "$R/src/a.js"; note src/a.js; finish >/dev/null
wake; t_edit "$R/src/b.js"; note "src/a.js, src/b.js"
o="$(chk)"; hasnt "R4 틀린 경보: 앞에서 고친 파일을 함께 적어도 남음이 아니다" "남음" "$o"
has "R4 확인으로 간다" "읽을 파일: src/b.js" "$o"

# ================= R5 · 맞춰지면 빨강이 꺼진다 =================
setup mend; t_edit "$R/src/a.js"; go_red
eq "R5 안 적고 끝나면 안 맞음" 1 "$(rows unmatched)"
eq "R5 아직 맞춰지지 않았다" 0 "$(rows matched)"
eq "R5 새 말도 새 기록도 없으면 더 막지 않는다" "" "$(chk)"
wake; has "R5 말을 받으면 안 맞던 파일을 다시 묻는다" "빠짐: src/a.js" "$(chk)"
note src/a.js; eq "R5 기록하고 확인을 받으면 끝난다" "" "$(finish)"
eq "R5 맞춰짐 줄이 지휘 장부에 1개" 1 "$(rows matched)"
eq "R5 한 번 꺼진 뒤에는 또 적지 않는다" "1" "$(wake; chk >/dev/null; rows matched)"

setup mend2; t_edit "$R/src/a.js"; go_red; note src/a.js
has "R5 말이 없어도 스스로 기록을 고쳤으면 다시 견준다" "읽을 파일: src/a.js" "$(chk)"

setup mend3; t_edit "$R/src/a.js"; go_red; ( cd "$R" && git add src && git commit -q -m c ); wake
has "R5 진짜: 커밋했다고 빨강이 꺼지지 않는다" "빠짐: src/a.js" "$(chk)"
eq "R5 커밋만으로는 맞춰짐이 아니다" 0 "$(rows matched)"

# ================= R6 · 안 맞은 채로 다른 일이 통과해도 빨강은 남는다 =================
setup keep; t_edit "$R/src/a.js"; go_red; wake; t_edit "$R/src/b.js"; note src/b.js
has "R6 진짜: 새 일만 적으면 앞의 것이 빠졌다고 한다" "빠짐: src/a.js" "$(chk)"
eq "R6 빨강을 끄지 않는다" 0 "$(rows matched)"
setup keep2; t_edit "$R/src/a.js"; note src/a.js
for i in 1 2 3; do o="$(chk)"; verdict "$o" 다름; chk >/dev/null; done; chk >/dev/null
eq "R6 진짜: 확인이 계속 다름이면 안 맞음" 1 "$(rows unmatched)"
wake; o="$(chk)"; has "R6 말을 받으면 다시 확인을 받는다" "읽을 파일: src/a.js" "$o"
verdict "$o" 다름; has "R6 또 다르면 되돌린다" "다르다고 했다" "$(chk)"
eq "R6 다르다고 한 동안 꺼지지 않는다" 0 "$(rows matched)"

# ================= R7 · 되돌린 수정 · 확인 못 함 · 옛 빨강 =================
setup back; t_edit "$R/src/a.js"; go_red; ( cd "$R" && git checkout -q src/a.js ); wake
eq "R7 고친 것을 되돌렸으면 묻지 않는다" "" "$(chk)"
eq "R7 되돌리면 맞출 것이 없어 꺼진다" 1 "$(rows matched)"
setup unk; printf 'unmatched\t1005\ts1\tA1\tp-real\t-\tunknown\t-\t7초 안에 못 견줌\n' >> "$R/scv/journal/.lead-ledger"
t_edit "$R/src/a.js"; note src/a.js; finish >/dev/null
eq "R7 확인 못 함도 다음에 통과하면 꺼진다" 1 "$(rows matched)"
setup old; t_edit "$R/src/a.js"; go_red; rm -f "$R/scv/journal/.record-snap/A1.owed"
wake; has "R7 적어 둔 것이 없는 옛 빨강은 계획의 안 맞음 줄로 되살린다" "빠짐: src/a.js" "$(chk)"

setup old2; t_edit "$R/src/a.js"; go_red; : > "$R/scv/journal/.record-snap/A1.owed"
wake; has "R7 적어 둔 것이 비어 있어도 계획의 줄로 되살린다" "빠짐: src/a.js" "$(chk)"
setup old3; t_edit "$R/src/a.js"; go_red; rm -f "$R/scv/journal/.record-snap/A1.owed"; mkdir -p "$R/scv/archive"; mv "$R/scv/promote/p-real" "$R/scv/archive/p-real"
wake; t_edit "$R/src/b.js"; has "R7 보관한 계획의 안 맞음 줄로도 되살린다" "빠짐: src/b.js, src/a.js" "$(chk)"
# 무엇이 안 맞았는지 어디에도 남지 않은 옛 빨강 — 새 일이 통과해도 견준 것이 아니다
setup lost; printf 'unmatched\t1005\ts1\tA1\tp-real\t2\t-\t-\t옛 안 맞음\n' >> "$R/scv/journal/.lead-ledger"
t_edit "$R/src/b.js"; note src/b.js; eq "R7 견줄 것이 없는 옛 빨강이 있어도 새 일은 끝난다" "" "$(finish)"
eq "R7 견주지 못했으면 맞춰짐으로 적지 않는다" 0 "$(rows matched)"
has "R7 빨강이 왜 남았는지 알린다" "견주지 못했다" "$(rec notice)"
setup lost2; printf 'unmatched\t1005\ts1\tA1\tp-real\t2\t-\t-\t옛 안 맞음\n' >> "$R/scv/journal/.lead-ledger"
t_edit "$R/src/a.js"; go_red; wake; note src/a.js; finish >/dev/null
eq "R7 그 위에 새 안 맞음이 겹쳤다가 맞춰져도 옛 빨강은 끄지 않는다" "2 0" "$(rows unmatched) $(rows matched)"
eq "R7 그 뒤 고친 것이 없으면 확인을 또 요청하지 않는다" "" "$(chk; wake; chk)"
t_edit "$R/src/b.js"; note src/b.js; finish >/dev/null
eq "R7 다음 일이 통과해도 옛 빨강은 그대로다" 0 "$(rows matched)"

# ================= R7b · 이름이 특이한 파일(탭 · 따옴표) =================
setup odd; ( cd "$R" && printf 'q\n' > 'src/q"u.js' && printf 't\n' > $'src/t\tb.js' && git add -A && git commit -q -m odd ); wake
t_edit "$R/src/q\"u.js"; has "R7b 따옴표가 든 이름을 제 이름으로 말한다" '빠짐: src/q"u.js' "$(chk)"
note 'src/q"u.js'; o="$(chk)"; hasnt "R7b 적었으면 남음이 아니다" "남음" "$o"
has "R7b 확인으로 간다" '읽을 파일: src/q"u.js' "$o"; verdict "$o" 맞음; eq "R7b 끝난다" "" "$(chk)"
wake; printf 'more\n' >> "$R"/$'src/t\tb.js'; printf 'A1\tsrc/t b.js\n' >> "$R/scv/journal/.lead-files"
has "R7b 탭은 빈칸으로 말한다(쓰기 기록과 같은 꼴)" "빠짐: src/t b.js" "$(chk)"
note $'src/t\tb.js'; o="$(chk)"; hasnt "R7b 탭이 든 이름을 적었으면 남음이 아니다" "남음" "$o"; has "R7b 탭이 든 이름도 확인으로 간다" "읽을 파일: src/t b.js" "$o"
( cd "$R" && git add -A && git commit -q -m odd2 ); has "R7b 커밋한 것도 같은 이름이다" "읽을 파일: src/t b.js" "$(chk)"
setup odd2; ( cd "$R" && printf 't\n' > $'src/t\tb.js' && git add -A && git commit -q -m odd ); wake
printf 'more\n' >> "$R"/$'src/t\tb.js'; printf 'A1\tsrc/t b.js\n' >> "$R/scv/journal/.lead-files"; go_red; wake; chk >/dev/null
eq "R7b 탭이 든 이름의 빨강은 맞추기 전에 꺼지지 않는다" 0 "$(rows matched)"

# ================= R8 · 큰 에이전트 기록 파일은 이어 읽는다 =================
if command -v perl >/dev/null 2>&1; then
  setup big; export SCV_RECORD_BIG=10
  t_sh "printf 's\n' >> src/b.js"; has "R8 큰 기록 파일의 셸 수정을 잡는다" "빠짐: src/b.js" "$(chk)"
  store="$(ls "$R/scv/journal/.record-snap/.tools/"* | head -n 1)"
  eq "R8 읽은 자리를 적어 둔다" "$(wc -c < "$TP" | tr -d ' ')" "$(head -n 1 "$store" | cut -f2)"
  t_sh "printf 't\n' > src/d.js"; has "R8 늘어난 뒤쪽도 읽는다" "빠짐: src/b.js, src/d.js" "$(chk)"
  eq "R8 앞쪽을 두 번 적지 않는다" 1 "$(grep -c 'src/b.js' "$store")"
  # 새 파일로 바뀌면(읽은 자리 앞이 다름) 처음부터 읽는다
  setup big2; t_sh "printf 's\n' >> src/b.js"; chk >/dev/null; : > "$TP"; t_sh "printf 'a longer line than before, so the size alone does not tell\n' >> src/a.js"
  store="$(ls "$R/scv/journal/.record-snap/.tools/"* | head -n 1)"; chk >/dev/null
  eq "R8 달라진 기록 파일은 처음부터 다시 읽는다" 0 "$(grep -c 'src/b.js' "$store")"
  # 조각으로 나눠 읽어도 같다
  setup big3; export SCV_RECORD_BITE=50; t_sh "printf 's\n' >> src/b.js"; t_sh "printf 't\n' > src/d.js"
  has "R8 조각으로 나눠 읽어도 빠짐이 없다" "빠짐: src/b.js, src/d.js" "$(chk)"
  unset SCV_RECORD_BIG SCV_RECORD_BITE
fi

# ================= R9 · 임시 계획은 주제가 맞는 곳에만 붙는다 =================
went() { LC_ALL=C awk -F'\t' '$1 == "made" && $4 == "A1" { p = $5 } END { print p }' "$R/scv/journal/.lead-ledger"; }
plan() { mkdir -p "$R/scv/promote/$1"; printf -- '---\ntitle: %s\nstatus: testing\n---\n# %s\n\n## Suggested path\n\n1. %s\n\n## 변경 이력\n\n- **2026-12-01 진행** — 1단계 시작: 옛 일\n  - 에이전트: B7\n  - 파일: %s\n\n## Links\n' "$2" "$2" "$3" "$4" > "$R/scv/promote/$1/PLAN.md"; }
setup t1 temp-s1 - "주문 목록 새로 그리기"
plan p-ship "시험 서버에 올리기" "서버에 올린다" "src/orders.js, src/view.js"
t_edit "$R/src/orders.js"; t_edit "$R/src/view.js"; chk >/dev/null
eq "R9 이력에 같은 파일이 있어도 주제가 다르면 안 붙는다" "20261222-auto-A1" "$(went)"
setup t2 temp-s1 - "주문 목록 새로 그리기"
plan p-orders "주문 목록 그리기" "주문 표를 그린다" "src/orders.js"
t_edit "$R/src/orders.js"; chk >/dev/null
eq "R9 주제와 파일이 모두 맞으면 붙는다" "p-orders" "$(went)"
setup t3 temp-s1 - "주문 목록 새로 그리기"
plan p-ship "시험 서버에 올리기" "서버에 올린다" "src/look.js, src/view.js"
t_edit "$WORK/out/look.js"; t_edit "$WORK/out/view.js"; t_edit "$R/src/a.js"; chk >/dev/null
eq "R9 임시 폴더의 같은 이름 파일은 근거가 아니다" "20261222-auto-A1" "$(went)"
# 셸로만 고친 일도 임시로 남지 않는다 — 큰 저장소에서도
setup t4 temp-s1 - "규칙 하나 없애기"; mkdir -p "$R/pics"; ( cd "$R/pics" && i=0; while [[ $i -lt 3100 ]]; do echo "$i" > "p$i.txt"; i=$((i + 1)); done ); wake
t_sh "python3 - <<'E' 2>/dev/null || printf 'q\n' >> src/a.js
p = 'src/a.js'
s = open(p).read(); open(p, 'w').write(s + 'w')
E"
has "R9 셸로만 고친 일도 기록을 요구한다" "빠짐: src/a.js" "$(chk)"
eq "R9 셸로만 고친 일도 계획이 생긴다" "20261222-auto-A1" "$(went)"

# ================= R10 · 저절로 만든 계획은 실제 한 일로 고쳐 쓴다 =================
setup s1 temp-s1 - "목록 좀 봐 줘"
t_edit "$R/src/a.js"; chk >/dev/null; AUTO=20261222-auto-A1; note src/a.js "$AUTO"
eq "R10 계획이 저절로 생겼다(장면 확인)" "$AUTO" "$(went)"
o="$(finish "주문 목록을 새로 그렸습니다.")"
has "R10 통과하면 목표와 단계를 고쳐 쓰라고 한다" "[SCV 자동 계획 다듬기] 계획 $AUTO" "$o"
tick; rec shape --agent A1 "$AUTO" --title "주문 목록 새로 그리기" --goal "주문이 보인다" --goal "합계도 보인다" --step "done|주문 표를 그린다" --step "review|사람이 화면을 본다" >/dev/null
P="$(cat "$R/scv/promote/$AUTO/PLAN.md")"
has "R10 제목" "title: 주문 목록 새로 그리기" "$P"; has "R10 큰 제목" "# 주문 목록 새로 그리기" "$P"
eq "R10 목표는 준 것으로 바뀌고 첫마디는 남지 않는다" $'  - 주문이 보인다\n  - 합계도 보인다' "$(sed -n '/^- \*\*Goals/,/^- \*\*Non-Goals/p' <<<"$P" | sed '1d;$d')"
has "R10 단계" "2. 사람이 화면을 본다" "$P"; has "R10 단계 상태" "1단계 끝: 주문 표를 그린다" "$P"
has "R10 확인 기다림" "2단계 확인 기다림: 사람이 화면을 본다" "$P"
has "R10 지난 기록은 남는다" "파일: src/a.js" "$P"
eq "R10 다시 끝내면 또 묻지 않는다" "" "$(chk "다듬었습니다.")"
wake; t_edit "$R/src/b.js"; note src/b.js "$AUTO"
has "R10 새 일이 통과하면 새로 고쳐 쓰라고 한다" "자동 계획 다듬기" "$(finish "합계도 그렸습니다.")"
eq "R10 고쳐 쓰지 않고 끝내도 두 번 막지 않는다" "" "$(chk "끝났습니다.")"
tick; rec shape --agent A1 "$AUTO" --step "done|주문 표를 그린다" --step "done|합계를 그린다" >/dev/null
P="$(cat "$R/scv/promote/$AUTO/PLAN.md")"
eq "R10 같은 글의 단계는 늘지 않는다" 1 "$(grep -c '^[0-9]*\. 주문 표를 그린다' <<<"$P")"; has "R10 새 단계는 뒤에 붙는다" "3. 합계를 그린다" "$P"
was="$(cat "$R/scv/promote/p-real/PLAN.md")"
rec shape --agent A1 p-real --title "바꿈" --step "done|x" >/dev/null
eq "R10 사람이 쓴 계획은 고치지 않는다" "$was" "$(cat "$R/scv/promote/p-real/PLAN.md")"
setup s2; t_edit "$R/src/a.js"; note src/a.js
hasnt "R10 사람이 쓴 계획의 일에는 묻지 않는다" "자동 계획 다듬기" "$(finish "고쳤습니다.")"

echo "통과 $pass · 실패 $failc"
[[ "$failc" -eq 0 ]]
