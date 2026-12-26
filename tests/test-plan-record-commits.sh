#!/usr/bin/env bash
# test-plan-record-commits.sh — 끝 훅 대조가 커밋한 변화와 다른 작업 폴더(git worktree)의 변화도 잡는다(scripts/record.sh).
# 계획 20261222-wookiya1364-plan-code-match 의 T14 – T18. 임시 git 저장소와 가짜 장부 · 가짜 에이전트 기록 파일로 돈다.
set -uo pipefail
CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REC="$CORE/scripts/record.sh"
HOOK_END="$CORE/template/hooks/on-agent-end.sh"
HOOK_MSG="$CORE/template/hooks/on-agent-message.sh"
command -v jq >/dev/null 2>&1 || { echo "(jq 없음 — 건너뜀)"; exit 0; }
pass=0; failc=0
ok()  { echo "ok $1"; pass=$((pass + 1)); }
bad() { echo "✖ $1" >&2; failc=$((failc + 1)); }
eq()  { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 — 기대 [$2] 실제 [$3]"; fi; }
has() { if grep -qF -- "$2" <<<"$3"; then ok "$1"; else bad "$1 — [$2] 가 없다: ${3:0:200}"; fi; }
hasnt() { if grep -qF -- "$2" <<<"$3"; then bad "$1 — [$2] 가 있다"; else ok "$1"; fi; }
WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-prc.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT
WORK="$(cd "$WORK" && pwd -P)"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export SCV_TODAY=2026-12-22 CLAUDE_PLUGIN_ROOT="$CORE" SCV_NOW=1000
# 여기서는 무엇을 잡는지만 본다. 바쁜 맥에서 끝 대조의 자체 제한(7초)에 걸려 갈리지 않게 넉넉히 둔다 — 제한은 test-plan-record-flow.sh 가 본다
export SCV_RECORD_LIMIT=120

# 새 저장소 R 과 다른 작업 폴더 W — 계획 하나(p-real), 에이전트 A1 · A2 가 띄워진 장부, 둘 다 시작 때 모습을 찍음(둘째 값 nosnap 이면 아직 안 찍음 — begin 으로 찍는다)
setup() {
  R="$WORK/$1/main"; W="$WORK/$1/wt"; TR="$WORK/$1/tr"; TP="$TR/agent-A1.jsonl"; TP2="$TR/agent-A2.jsonl"
  mkdir -p "$R/scv/promote/p-real" "$R/scv/journal" "$R/src" "$TR"
  ( cd "$R" && git init -q . && printf 'x\n' > src/a.js && printf 'y\n' > src/b.js && printf 'scv/journal/\n' > .gitignore \
    && printf -- '---\ntitle: 일\nstatus: testing\n---\n# 일\n\n## Suggested path\n\n1. 하나\n2. 둘\n\n## 변경 이력\n\n## Links\n' > scv/promote/p-real/PLAN.md \
    && git add -A && git commit -q -m init && git worktree add -q "$W" -b side ) >/dev/null 2>&1
  printf 'launch\t100\ts1\tA1\tp-real\t2\t일 하나\t-\tauto\nlaunch\t100\ts1\tA2\tp-real\t2\t일 둘\t-\tauto\n' > "$R/scv/journal/.lead-ledger"
  : > "$TP"; : > "$TP2"
  [[ "${2:-}" == nosnap ]] || begin
}
begin() { rec snap --agent A1; rec snap --agent A2; }
# 도는 에이전트에게 말을 보냄 · 끝난 에이전트를 말로 깨움
say() { rec snap --agent A1 --live yes; }
wake() { rec snap --agent A1; }
tick() { SCV_NOW=$((SCV_NOW + 10)); export SCV_NOW; }
rec() { [[ "${1:-}" == snap ]] && tick; local c="$1"; shift; ( cd "$R" && bash "$REC" "$c" --session s1 "$@" 2>/dev/null ); }
chk() { rec stop-check --agent A1 --transcript "$TP"; }
chk2() { rec stop-check --agent A2 --transcript "$TP2"; }
# 에이전트 기록 파일의 줄: 쓰기 도구 한 번 · 셸 한 번(시각은 초, 안 주면 시각 없음) · 셸의 결과
iso() { jq -nr --argjson t "$1" '$t | todateiso8601'; }
t_edit() { jq -cn --arg f "$2" --arg t "${3:+$(iso "$3")}" '{type:"assistant",timestamp:$t,message:{content:[{type:"tool_use",id:"e1",name:"Edit",input:{file_path:$f}}]}}' >> "$1"; }
t_sh() { jq -cn --arg c "$2" --arg t "${3:+$(iso "$3")}" --arg i "${4:-b1}" --arg d "${5:-}" '{type:"assistant",timestamp:$t,cwd:$d,message:{content:[{type:"tool_use",id:$i,name:"Bash",input:{command:$c}}]}}' >> "$1"; }
t_res() { jq -cn --arg c "$2" --arg t "$(iso "$3")" --arg i "${4:-b1}" '{type:"user",timestamp:$t,message:{content:[{type:"tool_result",tool_use_id:$i,content:$c}]}}' >> "$1"; }
own() { printf '%s\t%s\n' "$1" "$2" >> "$R/scv/journal/.lead-files"; }
ci() { ( cd "$1" && git add -A && git commit -q -m "${2:-c}" ); }
# 막는 글에 실린 기록 명령을 그 글에서 꺼내, 주어진 폴더에서 그대로 돌린다(파일 이름만 채운다)
run_cmd() {
  local c; c="$(sed -n 's/^기록 명령([^:]*): \(.*\) — 하지 않은.*/\1/p' <<<"$1")"; c="${c//파일, 파일/$3}"; tick
  ( cd "$2" && unset CLAUDE_PLUGIN_ROOT; bash -c "$c" 2>&1 )
}
nonce() { sed -n 's/.*확인: 맞음 \([^ ]*\) .*/\1/p' <<<"$1" | head -n 1; }

# ================= T14 · 같은 폴더에서 고치고 커밋 =================
setup a1; printf 'one\n' >> "$R/src/a.js"; own A1 src/a.js; ci "$R"
o="$(chk)"; has "커밋 · 기록이 없으면 되돌린다" "빠짐: src/a.js" "$o"
run_cmd "$o" "$R" "src/a.js" >/dev/null
o="$(chk)"; has "커밋 · 적으면 확인 단계(남음으로 막히지 않음)" "읽을 파일: src/a.js" "$o"
has "커밋 · 확인 글에 커밋 번호가 있다" "$(cd "$R" && git rev-parse --short=10 HEAD)" "$o"
rec stop-check --agent V9 --last "확인: 맞음 $(nonce "$o")" >/dev/null
eq "커밋 · 확인받으면 끝난다" "" "$(chk)"
eq "커밋 · 통과한 커밋은 다시 묻지 않는다" "" "$(chk)"

# 확인을 받은 뒤 그대로 커밋만 하면 다시 확인받지 않는다(내용이 같다)
setup a2; printf 'one\n' >> "$R/src/a.js"; own A1 src/a.js
run_cmd "$(chk)" "$R" "src/a.js" >/dev/null; o="$(chk)"
rec stop-check --agent V9 --last "확인: 맞음 $(nonce "$o")" >/dev/null; ci "$R"
eq "커밋 · 확인받은 내용을 커밋만 한 것은 다시 확인받지 않는다" "" "$(chk)"

# 색인에만 올린 것(add 하고 커밋하지 않음)
setup a3; printf 'one\n' >> "$R/src/a.js"; printf 'n\n' > "$R/src/n.js"; own A1 src/a.js; own A1 src/n.js; ( cd "$R" && git add -A )
has "색인에만 올려도 되돌린다" "빠짐: src/a.js, src/n.js" "$(chk)"

# 지운 파일 · 한글 이름
setup a4; ( cd "$R" && git rm -q src/b.js && printf 'k\n' > src/한글.js ); own A1 src/한글.js; t_sh "$TP" "cd $R && git rm src/b.js && rm -f src/b.js"; ci "$R"
o="$(chk)"; has "커밋 · 지운 파일도" "src/b.js" "$o"; has "커밋 · 한글 이름도 그대로" "src/한글.js" "$o"

# ================= T15 · 다른 작업 폴더에서 고침 =================
setup b1; printf 'one\n' >> "$W/src/a.js"; own A1 "$W/src/a.js"
o="$(chk)"; has "다른 폴더 · 커밋 안 함: 되돌린다(이름은 프로젝트 기준)" "빠짐: src/a.js" "$o"
before="$(cat "$W/scv/promote/p-real/PLAN.md")"
run_cmd "$o" "$W" "src/a.js" >/dev/null
has "다른 폴더에서 그대로 돌린 기록 명령이 원본 계획에 적힌다" "파일: src/a.js" "$(cat "$R/scv/promote/p-real/PLAN.md")"
eq "다른 폴더의 계획 사본은 그대로다" "$before" "$(cat "$W/scv/promote/p-real/PLAN.md")"
o="$(chk)"; has "다른 폴더 · 적으면 확인 단계" "읽을 파일: src/a.js" "$o"
has "다른 폴더 · 확인 글에 폴더 자리가 있다" "$W" "$o"

setup b2; printf 'one\n' >> "$W/src/a.js"; own A1 "$W/src/a.js"; ci "$W"
o="$(chk)"; has "다른 폴더 · 커밋함: 되돌린다" "빠짐: src/a.js" "$o"
run_cmd "$o" "$W" "$W/src/a.js" >/dev/null
has "다른 폴더 · 전체 경로로 적어도 맞는다" "읽을 파일: src/a.js" "$(chk)"

setup b3; printf 'one\n' >> "$W/src/a.js"; t_sh "$TP" "cd $W && sed -i '' s/x/one/ src/a.js"
has "다른 폴더 · 셸로 고침(커밋 안 함)" "빠짐: src/a.js" "$(chk)"
setup b4; printf 'one\n' >> "$W/src/a.js"; t_sh "$TP" "sed -i '' s/x/one/ src/a.js && git commit -qam c" "" b1 "$W"; ci "$W"
has "다른 폴더 · 그 폴더에서 시작한 셸(cwd)로 고치고 커밋" "빠짐: src/a.js" "$(chk)"

# 일하는 동안 만든 폴더 · 커밋한 뒤 지운 폴더
setup b5; ( cd "$R" && git worktree add -q "$WORK/b5/new" -b fresh ) >/dev/null 2>&1; printf 'z\n' > "$WORK/b5/new/src/z.js"; t_edit "$TP" "$WORK/b5/new/src/z.js"
has "일하는 동안 만든 폴더의 새 파일" "빠짐: src/z.js" "$(chk)"
ci "$WORK/b5/new"; ( cd "$R" && git worktree remove --force "$WORK/b5/new" )
has "커밋한 뒤 폴더를 지워도 잡는다" "빠짐: src/z.js" "$(chk)"

# 끝 훅이 다른 작업 폴더에서 돌아도 원본 프로젝트의 장부로 대조한다
setup b6; printf 'one\n' >> "$W/src/a.js"; t_edit "$TP" "$W/src/a.js"; ci "$W"
hin="$(jq -cn --arg t "$TP" '{session_id:"s1",agent_id:"A1",agent_transcript_path:$t,last_assistant_message:"끝"}')"
hout="$(cd "$W" && printf '%s' "$hin" | bash "$HOOK_END" 2>/dev/null)"
eq "끝 훅이 다른 작업 폴더에서 돌아도 막는다" block "$(jq -r '.decision // empty' <<<"$hout" 2>/dev/null)"

# 되돌림 한도는 그대로
setup b7; printf 'one\n' >> "$W/src/a.js"; own A1 "$W/src/a.js"; ci "$W"
n=0; for _ in 1 2 3 4 5; do [[ -n "$(chk)" ]] && n=$((n + 1)); done
eq "다른 폴더 · 되돌림은 2번까지" 2 "$n"

# ================= T16 · 셸 · 스크립트로 고치고 커밋 =================
now="$(date +%s)"
setup c1; printf 'gen\n' >> "$R/src/b.js"; ci "$R"; sha="$(cd "$R" && git rev-parse --short HEAD)"
t_sh "$TP" "bash gen.sh && git add -A && git commit -m c" "$now"; t_res "$TP" "[main $sha] c
 1 file changed" "$((now + 900))"
has "스크립트로 고친 파일도 스스로 커밋했으면 잡는다(결과에 커밋 번호)" "빠짐: src/b.js" "$(chk)"
setup c2; now="$(date +%s)"; printf 'gen\n' >> "$R/src/b.js"; ci "$R"
t_sh "$TP" "bash gen.sh && git commit -qam c" "$now"; t_res "$TP" "" "$(($(date +%s) + 1))"
has "조용한 커밋은 명령이 돌던 시각으로 잡는다" "빠짐: src/b.js" "$(chk)"
setup c3; printf 'py\n' >> "$R/src/b.js"; t_sh "$TP" "python3 - <<'PY'
open('src/b.js','a').write('py')
PY"; ci "$R"
has "여러 줄 파이썬으로 고친 것" "빠짐: src/b.js" "$(chk)"
# 셸 명령이 아주 많은 에이전트(한 환경 변수에 못 담는 길이)도 잡는다
setup c4; printf 'one\n' >> "$R/src/b.js"; big="$(printf 'echo 가나다라마바사 > /dev/null; %.0s' $(seq 1 1000))"
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do t_sh "$TP" "$big"; done
t_sh "$TP" "sed -i '' s/y/one/ src/b.js"; ci "$R"
has "셸 명령이 아주 많아도 잡는다" "빠짐: src/b.js" "$(chk)"

# ================= T17 · 남이 한 변화는 탓하지 않는다 =================
setup d1; printf 'human\n' >> "$R/src/b.js"; ci "$R" human; printf 'human\n' >> "$W/src/a.js"; ci "$W" human
t_sh "$TP" "cd $W && cat src/a.js; git log -1; cat $R/src/b.js"
eq "사람이 커밋한 것으로 막지 않는다(읽기만 함)" "" "$(chk)"
setup d2; printf 'two\n' >> "$R/src/b.js"; own A2 src/b.js; ci "$R" a2
eq "다른 에이전트의 커밋으로 막지 않는다" "" "$(chk)"
has "그 커밋은 고친 에이전트가 적어야 한다" "빠짐: src/b.js" "$(chk2)"
# 원격에서 받아 온 커밋(pull · merge)
setup d3; git clone -q "$R" "$WORK/d3/remote" 2>/dev/null; printf 'far\n' >> "$WORK/d3/remote/src/b.js"; ci "$WORK/d3/remote" far
printf 'one\n' >> "$R/src/a.js"; own A1 src/a.js; ci "$R" mine
now="$(date +%s)"; ( cd "$R" && git pull -q --no-rebase --no-edit "$WORK/d3/remote" HEAD ) >/dev/null 2>&1
t_sh "$TP" "git pull --no-rebase $WORK/d3/remote HEAD" "$now"; t_res "$TP" "Merge made" "$((now + 2))"
o="$(chk)"; has "받아 온 커밋: 내 것은 되돌린다" "빠짐: src/a.js" "$o"; hasnt "받아 온 커밋의 파일은 까닭이 아니다" "src/b.js" "$o"
# 두 에이전트가 각자 폴더에서
setup d4; printf 'one\n' >> "$W/src/a.js"; own A1 "$W/src/a.js"; printf 'two\n' >> "$R/src/b.js"; own A2 src/b.js
o="$(chk)"; has "각자 폴더: A1 은 제 것만" "빠짐: src/a.js" "$o"; hasnt "각자 폴더: A2 의 것은 없다" "b.js" "$o"
o="$(chk2)"; has "각자 폴더: A2 는 제 것만" "빠짐: src/b.js" "$o"; hasnt "각자 폴더: A1 의 것은 없다" "a.js" "$o"
# 다른 폴더에서 일하는 셸이 같은 끝 이름의 남의 파일을 가져가지 않는다
setup d5; mkdir -p "$W/docs"; printf 'h\n' > "$R/README.md"; printf 'm\n' > "$W/docs/README.md"; t_sh "$TP" "cd $W && echo m > docs/README.md"
o="$(chk)"; has "같은 끝 이름: 내 docs/README.md" "docs/README.md" "$o"; eq "같은 끝 이름: 사람의 README.md 는 아니다" "빠짐: docs/README.md" "$(grep '^빠짐' <<<"$o")"
# 이어서 한 일: 앞 일에서 고쳐 기록한 파일을 사람이 다시 고쳐 커밋해도 막지 않는다
setup d6; t_edit "$TP" "$R/src/a.js" 500; own A1 src/a.js; printf 'human\n' >> "$R/src/a.js"; ci "$R" human
eq "앞 일에서 고친 파일을 남이 커밋한 것으로 막지 않는다" "" "$(chk)"
# 남의 작업 폴더에 원래 있던 변화: 막지도 알리지도 않는다
setup d7 nosnap; printf 'old\n' >> "$W/src/a.js"; sleep 1; begin; t_sh "$TP" "cat $W/src/a.js"
eq "남의 폴더에 원래 있던 변화로 막지 않는다" "" "$(chk)"
( cd "$R" && printf 'end\t300\ts1\tA1\tp-real\t2\tauto\t-\t-\n' >> scv/journal/.lead-ledger ); chk2 >/dev/null
eq "남의 폴더에 원래 있던 변화를 주인 모름으로 알리지 않는다" "" "$(rec notice)"
# 다른 저장소의 같은 이름 파일을 고친 것은 이 저장소의 남의 커밋과 섞이지 않는다
setup d8; mkdir -p "$WORK/d8/other/src"; t_edit "$TP" "$WORK/d8/other/src/b.js"; printf 'human\n' >> "$R/src/b.js"; ci "$R" human
eq "다른 저장소의 같은 이름 파일로 막지 않는다" "" "$(chk)"
# 시작 전에 이미 있던 커밋 · 아무것도 안 고친 에이전트
setup d9 nosnap; printf 'one\n' >> "$R/src/a.js"; own A1 src/a.js; ci "$R"; begin
eq "일이 시작되기 전의 커밋은 세지 않는다" "" "$(chk)"

# ================= T18 · 말을 받아도 아직 대조를 통과하지 않은 수정은 남는다 =================
# 기록하고 확인받아 통과까지 간다 · 스스로 커밋한다(결과에 커밋 번호가 찍힘)
finish() { run_cmd "$(chk)" "$R" "$1" >/dev/null; rec stop-check --agent V9 --last "확인: 맞음 $(nonce "$(chk)")" >/dev/null; chk; }
self_ci() { local t s; t="$(date +%s)"; ci "$R"; s="$(cd "$R" && git rev-parse --short HEAD)"; t_sh "$TP" "git add -A && git commit -m c" "$t"; t_res "$TP" "[main $s] c" "$((t + 1))"; }
one() { printf 'one\n' >> "$R/src/a.js"; own A1 src/a.js; }
two() { printf 'two\n' >> "$R/src/b.js"; own A1 src/b.js; }
miss() { chk | grep '^빠짐'; }

setup e1; one; say; say
eq "도는 중에 말을 두 번 받아도 앞의 수정을 묻는다" "빠짐: src/a.js" "$(miss)"
setup e2; one; wake
eq "끊긴 에이전트를 깨워도 앞의 수정을 묻는다" "빠짐: src/a.js" "$(miss)"
setup e3; one; ci "$R"; printf 'two\n' >> "$W/src/b.js"; own A1 "$W/src/b.js"; say
eq "커밋한 것과 다른 폴더의 것도 남는다" "빠짐: src/b.js, src/a.js" "$(miss)"
setup e4; one; run_cmd "$(chk)" "$R" "src/a.js" >/dev/null; say
o="$(chk)"; has "말을 받기 전에 적은 기록을 센다" "읽을 파일: src/a.js" "$o"
rec stop-check --agent V9 --last "확인: 맞음 $(nonce "$o")" >/dev/null; say
eq "말을 받기 전에 받은 확인을 센다" "" "$(chk)"
# 통과한 것은 다시 묻지 않는다. 안 맞은 채 놓아 준 것은 새 말이 오면 다시 묻는다 — 맞춰야 빨강이 꺼진다
setup e5; one; finish src/a.js >/dev/null; wake
eq "통과한 수정은 말을 받은 뒤 다시 묻지 않는다" "" "$(chk)"
two; say; eq "통과한 뒤에 고친 것만 묻는다" "빠짐: src/b.js" "$(miss)"
setup e6; one; for _ in 1 2 3 4; do chk >/dev/null; done
eq "한도를 넘겨 놓아 준 수정은 새 말이 없으면 다시 묻지 않는다" "" "$(chk)"
wake; eq "한도를 넘겨 놓아 준 수정은 말을 받은 뒤 다시 묻는다" "빠짐: src/a.js" "$(miss)"
setup e7; one; for _ in 1 2 3; do chk >/dev/null; done; say; two
eq "놓아 준 뒤 새로 고치면 둘 다 묻는다" "빠짐: src/b.js, src/a.js" "$(miss)"
setup e8; one; finish src/a.js >/dev/null; two; say
eq "통과한 뒤 스스로 이어서 고치던 중에 말을 받아도 묻는다" "빠짐: src/b.js" "$(miss)"
setup e9; one; chk >/dev/null; say
n=0; for _ in 1 2 3 4 5; do [[ -n "$(chk)" ]] && n=$((n + 1)); done
eq "말을 받은 뒤에도 되돌림은 2번까지" 2 "$n"
# 말이 오간 사이에 남이 한 변화
setup e10; one; printf 'human\n' >> "$R/src/b.js"; say; self_ci
eq "말을 받을 때 사람이 고쳐 둔 파일은 함께 커밋해도 내 것이 아니다" "빠짐: src/a.js" "$(miss)"
setup e11; one; printf 'two\n' >> "$R/src/b.js"; own A2 src/b.js; ( cd "$R" && git add src/b.js && git commit -qm a2 ); say
eq "사이에 다른 에이전트가 커밋한 것은 내 것이 아니다" "빠짐: src/a.js" "$(miss)"
setup e12; eq "안 고치고 끝남" "" "$(chk)"; printf 'human\n' >> "$R/src/b.js"; wake; one; self_ci
eq "안 고치고 끝난 뒤 사람이 고친 것은 이어진 일의 것이 아니다" "빠짐: src/a.js" "$(miss)"
# 말을 보내는 훅을 그대로 돌린다: 통과한 뒤 이어서 고치던(도는) 에이전트 · 끊긴 뒤 깨운 에이전트
hmsg() { tick; jq -cn --arg w "$1" '{session_id:"s1",tool_input:{to:"A1",message:"이것도 해 줘"},tool_response:({success:true} + (if $w == "woke" then {resumedAgentId:"A1"} else {pin:{id:"A1"}} end))}' | ( cd "$R" && bash "$HOOK_MSG" >/dev/null 2>&1 ); }
setup e13; one; finish src/a.js >/dev/null; two; hmsg live
eq "말을 보내는 훅 · 도는 에이전트" "빠짐: src/b.js" "$(miss)"
setup e14; one; hmsg woke
eq "말을 보내는 훅 · 깨운 에이전트" "빠짐: src/a.js" "$(miss)"
# git 이 없는 곳(쓰기 기록으로 대조)도 말을 받기 전에 적은 기록을 센다
setup e15 nosnap; rm -rf "$R/.git"; begin; one; run_cmd "$(chk)" "$R" "src/a.js" >/dev/null; say
has "git 없음 · 말을 받기 전에 적은 기록을 센다" "읽을 파일: src/a.js" "$(chk)"

# ================= T24 · 안 고친 파일을 고친 것으로 세지 않는다(다른 작업 폴더에 전부터 있던 변화) =================
# 실제 경우(2026-12-23): 오래된 작업 폴더에서 파일이 며칠 전에 지워져 있었고, 에이전트는 작업 폴더 목록을 한 번 본 뒤
# 자기 폴더에서 같은 이름의 파일을 읽기만 했다(출력을 다른 곳에 담는 > 가 있어 고친 것으로 셌다).
seen_wt() { t_sh "$TP" "git worktree list" "$SCV_NOW" w1; t_res "$TP" "$R abc [main]
$W def [side]" "$SCV_NOW" w1; }
setup g1 nosnap; rm "$W/src/b.js"; begin; seen_wt; t_sh "$TP" "grep -n y src/b.js > /tmp/out.txt" "$SCV_NOW" g1
eq "일이 시작되기 전에 지워진 다른 작업 폴더의 파일은 세지 않는다" "" "$(chk)"
eq "되풀이해도 같다" "" "$(chk)"
setup g2 nosnap; printf 'old\n' >> "$W/src/b.js"; begin; seen_wt; t_sh "$TP" "grep -n y src/b.js > /tmp/out.txt" "$SCV_NOW" g1
eq "일이 시작되기 전에 고쳐진 다른 작업 폴더의 파일은 세지 않는다" "" "$(chk)"
# 다른 세션이 같은 때 다른 작업 폴더에서 고친 것 — 이 에이전트는 다른 자리의 같은 이름 파일을 경로를 대고 읽었다
setup g3; printf 'theirs\n' >> "$W/src/b.js"; seen_wt; t_sh "$TP" "cd $R && grep -n y src/b.js > /tmp/out.txt; cat $R/src/b.js > /tmp/out2.txt" "$SCV_NOW" g1
eq "다른 자리의 같은 이름 파일을 읽은 것은 고친 것이 아니다" "" "$(chk)"
setup g4; printf 'theirs\n' >> "$R/src/b.js"; t_sh "$TP" "cd $W && grep -n y src/b.js > /tmp/out.txt" "$SCV_NOW" g1
eq "반대쪽(내 폴더의 파일이 바뀌고 다른 작업 폴더에서 읽음)도 같다" "" "$(chk)"
# 진짜 빠짐은 그대로 잡는다
setup g5; seen_wt; rm "$W/src/b.js"; t_sh "$TP" "rm $W/src/b.js" "$SCV_NOW" g1
has "일이 시작된 뒤 다른 작업 폴더에서 지운 파일은 되돌린다" "빠짐: src/b.js" "$(chk)"
setup g6; seen_wt; ( cd "$W" && rm -r src ); t_sh "$TP" "cd $W && rm -r src/a.js src/b.js" "$SCV_NOW" g1
has "폴더째 지워도 되돌린다" "빠짐: src/a.js, src/b.js" "$(chk)"
setup g7 nosnap; printf 'kept\n' > "$WORK/g7/old.js"; touch -t 202001010000 "$WORK/g7/old.js"; begin; mv "$WORK/g7/old.js" "$W/src/b.js"; t_sh "$TP" "mv $WORK/g7/old.js $W/src/b.js" "$SCV_NOW" g1
has "고친 시각이 옛날인 파일을 옮겨 놓아도 되돌린다" "빠짐: src/b.js" "$(chk)"
setup g8; printf 'both\n' >> "$R/src/b.js"; printf 'both\n' >> "$W/src/b.js"; t_sh "$TP" "cd $W && sed -i '' s/y/z/ src/b.js" "$SCV_NOW" g1
has "내 폴더에서도 바뀐 이름을 다른 작업 폴더에서 고친 것은 되돌린다" "빠짐: src/b.js" "$(chk)"

# ================= T27 · 읽기만 한 파일을 고친 것으로 세지 않는다(파일이 바뀐 때와 명령이 돈 때를 맞댄다) =================
# 실제 경우(2026-12-23): 그림 여러 장을 읽어 다른 곳에 한 장으로 붙인 명령, 두 파일을 견줘 본 명령이 "고침"으로 세어졌다.
# 파일의 시각은 고정한 값으로 적는다 — 실제 시간을 재지 않는다
export SCV_NOW=1000
stamp() { TZ=UTC0 touch -t "$(jq -nr --argjson t "$1" '$t | strftime("%Y%m%d%H%M.%S")')" "$2"; }
run_at() { t_sh "$TP" "$1" "$2" "$4"; t_res "$TP" "" "$3" "$4"; }
t_bg() { jq -cn --arg c "$2" --arg t "$(iso "$3")" --arg i "$4" '{type:"assistant",timestamp:$t,cwd:"",message:{content:[{type:"tool_use",id:$i,name:"Bash",input:{command:$c,run_in_background:true}}]}}' >> "$1"; }
PASTE="python3 -c \"from PIL import Image; o.paste(Image.open('src/a.js')); o.save('/tmp/out.png')\""
setup h1; printf 'theirs\n' >> "$R/src/a.js"; stamp 5000 "$R/src/a.js"; run_at "$PASTE" 2000 2002 h1
eq "읽어서 다른 곳에 저장한 파일은 고친 것이 아니다" "" "$(chk)"
has "그 파일은 주인 모름으로 장부에 남는다" "src/a.js" "$(grep '^orphan' "$R/scv/journal/.record-ledger")"
export SCV_RECORD_BIG=1
setup h1b; printf 'theirs\n' >> "$R/src/a.js"; stamp 5000 "$R/src/a.js"; run_at "$PASTE" 2000 2002 h1
eq "기록 파일이 커도 같다" "" "$(chk)"
setup h2b; printf 'mine\n' >> "$R/src/a.js"; stamp 2001 "$R/src/a.js"; run_at "sed -i s/x/y/ src/a.js" 2000 2002 h1
has "기록 파일이 커도 고친 것은 되돌린다" "빠짐: src/a.js" "$(chk)"
unset SCV_RECORD_BIG
setup h2; printf 'mine\n' >> "$R/src/a.js"; stamp 2001 "$R/src/a.js"; run_at "sed -i s/x/y/ src/a.js" 2000 2002 h1
has "명령이 도는 동안 바뀐 파일은 되돌린다" "빠짐: src/a.js" "$(chk)"
setup h3; printf 'mine\n' > "$R/src/stormy.js"; stamp 2011 "$R/src/stormy.js"; run_at "cat src/stormy.js > /tmp/o" 2000 2001 h1; run_at "python3 -c \"for k in ['stormy']: open('src/'+k+'.js','w').write('z')\"" 2010 2012 h2
has "끝 글자(.js) 없이 이름을 만들어 고친 것도 되돌린다" "빠짐: src/stormy.js" "$(chk)"
setup h4; printf 'mine\n' >> "$R/src/a.js"; stamp 2011 "$R/src/a.js"; run_at "cat > /tmp/fix.py <<E ; open('src/a.js','w') ; E" 2000 2001 h1; run_at "python3 /tmp/fix.py" 2010 2012 h2
has "앞 명령에서 만든 스크립트로 고친 것도 되돌린다" "빠짐: src/a.js" "$(chk)"
setup h5; printf 'mine\n' >> "$R/src/a.js"; stamp 2400 "$R/src/a.js"; t_bg "$TP" "sleep 300; sed -i s/x/y/ src/a.js" 2000 h1; t_res "$TP" "running" 2000 h1
has "뒤에서 도는 명령은 끝난 때를 모르므로 뒤에 바뀐 것도 되돌린다" "빠짐: src/a.js" "$(chk)"
setup h6; printf 'mine\n' >> "$R/src/a.js"; stamp 2011 "$R/src/a.js"; run_at "sed -i s/x/y/ src/a.js" 2010 2012 h1; TP0="$TP"; TP="$TP2"; run_at "$PASTE" 2000 2002 h2; TP="$TP0"
has "다른 에이전트가 읽었어도 고친 에이전트를 되돌린다" "빠짐: src/a.js" "$(chk)"
eq "읽기만 한 에이전트는 되돌리지 않는다" "" "$(chk2)"
setup h7; rm "$R/src/a.js"; run_at "$PASTE" 2000 2002 h1
eq "지워진 파일도 읽기만 한 명령이면 고친 것이 아니다" "" "$(chk)"
setup h8; rm "$R/src/a.js"; run_at "rm src/a.js" 2000 2002 h1
has "지운 명령이면 되돌린다" "빠짐: src/a.js" "$(chk)"

# ================= T28 · 기록에 적은 이름을 잘못 "남음"으로 세지 않는다 =================
# 계획에 A1 의 기록 줄을 하나 붙인다(파일 이름들)
note() {
  local p="$R/scv/promote/p-real/PLAN.md" t; t="$(<"$p")"
  { printf '%s\n' "${t%%## 변경 이력*}"; printf '## 변경 이력\n\n- **2026-12-22 진행** — 한 일\n  - 에이전트: A1\n  - 기록 시각: 9000\n  - 파일: %s\n' "$1"; printf '%s\n' "${t#*## 변경 이력}"; } > "$p"
}
setup i1; printf 'one\n' >> "$R/src/a.js"; own A1 src/a.js; note "src/a.js, hooks/other-repo.ts"
o="$(chk)"; hasnt "이 저장소에 없는 이름(다른 저장소의 파일)은 남음이 아니다" "남음: " "$o"; has "이 저장소에 없는 이름 · 확인 단계로 간다" "확인: 맞음" "$o"
setup i2; printf 'one\n' >> "$R/src/a.js"; own A1 src/a.js; mkdir -p "$WORK/i2/else/src"; t_edit "$TP" "$WORK/i2/else/src/b.js" 2000; note "src/a.js, src/b.js"
o="$(chk)"; hasnt "다른 저장소에서 고친 같은 이름의 파일은 남음이 아니다" "남음: " "$o"; has "다른 저장소의 같은 이름 · 확인 단계로 간다" "확인: 맞음" "$o"
setup i3; printf 'one\n' >> "$R/src/a.js"; own A1 src/a.js; note "src/a.js, src/b.js"
has "이 저장소에 있고 안 바뀐 파일을 적으면 그대로 남음" "남음: src/b.js" "$(chk)"
setup i4; printf 'n\n' > "$R/src/part-1.js"; printf 'n\n' > "$R/src/part-2.js"; own A1 src/part-1.js; own A1 src/part-2.js; note "src/part-*"
has "별표로 적은 이름은 맞는 파일을 모두 적은 것이다" "확인: 맞음" "$(chk)"
setup i5; printf 'n\n' > "$R/src/part-1.js"; printf 'n\n' > "$R/src/other.js"; own A1 src/part-1.js; own A1 src/other.js; note "src/part-*"
o="$(chk)"; has "별표에 안 맞는 파일은 그대로 되돌린다" "빠짐: src/other.js" "$o"; hasnt "별표에 맞는 파일은 빠짐이 아니다" "src/part-1.js" "$o"
setup i6 nosnap; printf 'out/\nscv/journal/\n' > "$R/.gitignore"; ci "$R"; begin; mkdir -p "$R/out"; printf 'v\n' > "$R/out/v.png"; printf 'one\n' >> "$R/src/a.js"; own A1 src/a.js; note "src/a.js, out/v.png"
o="$(chk)"; hasnt "저장소가 안 보는 파일은 바뀌었는지 모르므로 남음이 아니다" "남음: " "$o"; has "저장소가 안 보는 파일 · 확인 단계로 간다" "확인: 맞음" "$o"

echo "통과 $pass · 실패 $failc"
[[ "$failc" -eq 0 ]]
