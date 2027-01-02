#!/usr/bin/env bash
# test-plan-record-flow.sh — 코드를 고친 에이전트의 끝 훅 대조 · 확인 에이전트의 판정 · 접수 줄 · 임시 계획 붙이기(scripts/record.sh).
# 계획 20261222-wookiya1364-plan-code-match 의 T5 – T11, 20261223-wookiya1364-end-check-in-time 의 T23 · T26. 임시 git 저장소와 가짜 장부로 돈다 — 앱 안의 실제 확인(T12)은 여기서 돌리지 않는다.
set -uo pipefail
CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REC="$CORE/scripts/record.sh"
PL="$CORE/scripts/plan-link.sh"
LEAD="$CORE/scripts/lead.sh"
HOOK_END="$CORE/template/hooks/on-agent-end.sh"
pass=0; failc=0
ok()  { echo "ok $1"; pass=$((pass + 1)); }
bad() { echo "✖ $1" >&2; failc=$((failc + 1)); }
eq()  { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 — 기대 [$2] 실제 [$3]"; fi; }
has() { if grep -qF -- "$2" <<<"$3"; then ok "$1"; else bad "$1 — [$2] 가 없다"; fi; }
hasnt() { if grep -qF -- "$2" <<<"$3"; then bad "$1 — [$2] 가 있다"; else ok "$1"; fi; }
T=$'\t'
WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-prf.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export SCV_TODAY=2026-12-22 CLAUDE_PLUGIN_ROOT="$CORE"
# 끝 대조의 자체 제한은 그것을 보는 시험(SCV_RECORD_LIMIT=1)에서만 건다 — 바쁜 맥에서 다른 시험이 제한에 걸려 갈리지 않게
export SCV_RECORD_LIMIT=120

mkrepo() {  # 새 저장소 — 계획 하나(p-real), 에이전트 A1 이 띄워진 장부
  local d="$WORK/$1"; mkdir -p "$d/scv/promote/p-real" "$d/scv/journal" "$d/src"
  ( cd "$d" && git init -q . && printf 'x\n' > src/a.js && printf 'y\n' > src/b.js \
    && printf -- '---\ntitle: 로그인 화면 login.js\nstatus: draft\n---\n# 로그인 화면\n\n## 변경 이력\n\n## Links\n' > scv/promote/p-real/PLAN.md \
    && git add -A && git commit -q -m init )
  printf 'launch\t100\ts1\tA1\tp-real\t2\t로그인 화면 고치기\t-\tauto\n' > "$d/scv/journal/.lead-ledger"
  printf '%s' "$d"
}
SCV_NOW=1000; export SCV_NOW
tick() { SCV_NOW=$((SCV_NOW + 10)); export SCV_NOW; }
rec() { [[ "${1:-}" == snap ]] && tick; ( cd "$R" && PROMOTE_DIR=scv/promote SCV_JOURNAL_DIR=scv/journal bash "$REC" "$@" 2>/dev/null ); }
plink() { tick; ( cd "$R" && PROMOTE_DIR=scv/promote ARCHIVE_DIR=scv/archive SCV_JOURNAL_DIR=scv/journal bash "$PL" "$@" 2>/dev/null ); }
# 쓰기 도구로 고친 파일의 주인을 쓰기 기록(.lead-files)에 적는다 — 쓰기 훅이 하는 일
own() { local a="$1" f; shift; for f in "$@"; do printf '%s\t%s\n' "$a" "$f" >> "$R/scv/journal/.lead-files"; done; }
# 지휘 방식이 켜진 호스트(훅 · 턴 글 시험용)
cp "$CORE/tests/fixtures/model-prompting/profile.env" "$WORK/on.env" 2>/dev/null || : > "$WORK/on.env"
printf 'SCV_LEAD_AGENT_TOOL=Agent\n' >> "$WORK/on.env"
export SCV_HOST_PROFILE="$WORK/on.env"

# ---- T5 · 기록 없이 끝내려 하면 되돌린다(셸로 고친 파일도 잡힌다)
R="$(mkrepo r1)"
rec snap --session s1 --agent A1
( cd "$R" && printf 'new\n' > src/a.js && printf 'more\n' > src/c.js )
own A1 src/a.js src/c.js
out="$(rec stop-check --session s1 --agent A1)"
has "T5 빠진 파일 이름을 들어 되돌림" "빠짐: src/a.js, src/c.js" "$out"
has "T5 되돌림 횟수가 보임" "되돌림 1/2" "$out"
has "T5 기록 명령이 에이전트 번호를 싣는다" "--agent A1" "$out"
eq "T5 되돌림 줄 1개" 1 "$(grep -c "^back${T}" "$R/scv/journal/.record-ledger")"

# ---- 기록을 적으면 파일이 맞고, 이제 확인을 시킨다(고친 에이전트의 맞음은 안 센다)
plink progress p-real --step 2 --note "로그인 고침" --agent A1 --files "src/a.js, src/c.js" >/dev/null
out="$(rec stop-check --session s1 --agent A1)"
has "T7 확인 에이전트를 띄우라고 함" "Agent 도구로 새 에이전트를 띄워" "$out"
nonce="$(grep -o '확인: 맞음 [^ ]*' <<<"$out" | head -n 1 | awk '{print $3}')"
[[ -n "$nonce" ]] && ok "T7 확인 번호가 글에 있다($nonce)" || bad "T7 확인 번호가 없다"
# 고친 에이전트 자신이 쓴 맞음은 세지 않는다
rec stop-check --session s1 --agent A1 --last "확인: 맞음 $nonce" >/dev/null
out="$(rec stop-check --session s1 --agent A1)"
has "T7 자기 확인은 인정되지 않고 다시 확인을 시킴" "Agent 도구로 새 에이전트를 띄워" "$out"
nonce="$(grep -o '확인: 맞음 [^ ]*' <<<"$out" | head -n 1 | awk '{print $3}')"
# 확인 에이전트의 끝 — 장부에 띄움 줄이 없다. 훅이 판정을 적고 되돌림은 걸리지 않는다
vout="$(rec stop-check --session s1 --agent V9 --last "살펴봤다
확인: 맞음 $nonce")"
eq "T7 확인 에이전트는 되돌림에 걸리지 않음" "" "$vout"
eq "T7 확인 줄이 확인 에이전트의 번호로 적힘" 1 "$(grep -c "^verify${T}[0-9]*${T}V9${T}$nonce${T}맞음" "$R/scv/journal/.record-ledger")"
out="$(rec stop-check --session s1 --agent A1)"
eq "T7 확인이 맞음이면 끝난다" "" "$out"
eq "T7 통과 줄 1개" 1 "$(grep -c "^pass${T}" "$R/scv/journal/.record-ledger")"

# ---- 확인한 변경이 그 뒤에 또 바뀌면 다시 확인한다
rec snap --session s1 --agent A1
( cd "$R" && printf 'again\n' > src/b.js )
own A1 src/b.js
plink progress p-real --step 2 --note "b 고침" --agent A1 --files "src/b.js" >/dev/null
out="$(rec stop-check --session s1 --agent A1)"
has "T7 새 일은 새 확인을 요구" "Agent 도구로 새 에이전트를 띄워" "$out"
n2="$(grep -o '확인: 맞음 [^ ]*' <<<"$out" | head -n 1 | awk '{print $3}')"
rec stop-check --session s1 --agent V8 --last "확인: 맞음 $n2" >/dev/null
( cd "$R" && printf 'third\n' > src/b.js )
own A1 src/b.js
out="$(rec stop-check --session s1 --agent A1)"
has "T7 확인한 뒤 또 바뀌면 다시 확인(합계가 다름)" "Agent 도구로 새 에이전트를 띄워" "$out"

# ---- 확인이 다름이면 되돌리고, 두 번 되돌려도 안 맞으면 멈추고 남긴다
R="$(mkrepo r2)"
rec snap --session s1 --agent A1
( cd "$R" && printf 'new\n' > src/a.js )
own A1 src/a.js
plink progress p-real --step 2 --note "고침" --agent A1 --files "src/a.js" >/dev/null
out="$(rec stop-check --session s1 --agent A1)"; nz="$(grep -o '확인: 맞음 [^ ]*' <<<"$out" | head -n 1 | awk '{print $3}')"
rec stop-check --session s1 --agent V9 --last "다르다
확인: 다름 $nz" >/dev/null
out="$(rec stop-check --session s1 --agent A1)"
has "T3 확인이 다름이면 되돌림" "다르다고 했다" "$out"
out="$(rec stop-check --session s1 --agent A1)"
has "T3 되돌린 뒤 다시 끝내면 새 확인을 요구" "Agent 도구로 새 에이전트를 띄워" "$out"
nz="$(grep -o '확인: 맞음 [^ ]*' <<<"$out" | head -n 1 | awk '{print $3}')"
rec stop-check --session s1 --agent V9 --last "확인: 다름 $nz" >/dev/null
out="$(rec stop-check --session s1 --agent A1)"
has "T6 두 번째 되돌림(2/2)" "되돌림 2/2" "$out"
out="$(rec stop-check --session s1 --agent A1)"
has "T6 두 번 되돌린 뒤에도 고친 것은 다시 확인을 받는다(확인 요청은 되돌림이 아님)" "확인 요청 3/4" "$out"
nz="$(grep -o '확인: 맞음 [^ ]*' <<<"$out" | head -n 1 | awk '{print $3}')"
rec stop-check --session s1 --agent V9 --last "확인: 다름 $nz" >/dev/null
out="$(rec stop-check --session s1 --agent A1)"
eq "T6 되돌림 2번 뒤 또 다르면 막지 않고 안 맞음으로 끝" "" "$out"
eq "T6 안 맞음 줄이 기록 장부에 1개" 1 "$(grep -c "^unmatched${T}" "$R/scv/journal/.record-ledger")"
eq "T6 안 맞음 줄이 지휘 장부에 1개" 1 "$(grep -c "^unmatched${T}" "$R/scv/journal/.lead-ledger")"
has "T6 계획 글에 안 맞음 줄" "안 맞음" "$(cat "$R/scv/promote/p-real/PLAN.md")"
note="$(rec notice)"
has "T6 지휘 세션의 다음 턴에 알림" "[SCV 안 맞음]" "$note"
eq "T6 알림은 한 번 읽으면 비운다" "" "$(rec notice)"
out="$(rec stop-check --session s1 --agent A1)"
eq "T6 세 번째 끝은 막지 않는다(끝없이 돌지 않음)" "" "$out"

# ---- 넘긴 계획 이름과 기록이 쌓인 계획이 다르면 기록을 따른다
R="$(mkrepo r3)"
mkdir -p "$R/scv/promote/p-other"
printf -- '---\ntitle: 다른 계획\n---\n# 다른\n\n## 변경 이력\n\n## Links\n' > "$R/scv/promote/p-other/PLAN.md"
rec snap --session s1 --agent A1
( cd "$R" && printf 'new\n' > src/a.js )
own A1 src/a.js
plink progress p-other --step 1 --note "다른 계획에 적음" --agent A1 --files "src/a.js" >/dev/null
out="$(rec stop-check --session s1 --agent A1)"
has "T9 기록이 쌓인 계획으로 장부를 고침" "p-other" "$(cat "$R/scv/journal/.lead-ledger")"
has "T9 알림에 두 이름이 보인다" "넘긴 계획은 p-real" "$(rec notice)"

# ---- 접수 줄(T8) — 두 번 불러도 한 줄
R="$(mkrepo r4)"
rec receipt --session s1 --agent A1 --note "색을 바꿔 줘"
rec receipt --session s1 --agent A1 --note "색을 바꿔 줘"
eq "T8 접수 줄 1개" 1 "$(grep -c '접수\*\* — 색을 바꿔 줘' "$R/scv/promote/p-real/PLAN.md")"
# 접수 줄만 있는 에이전트는 가리킨 파일이 없다 → 파일을 바꾸면 되돌림
rec snap --session s1 --agent A1
( cd "$R" && printf 'new\n' > src/a.js )
own A1 src/a.js
has "T8 접수만 있으면 기록이 없어 되돌림" "빠짐: src/a.js" "$(rec stop-check --session s1 --agent A1)"

# ---- T9 임시 계획의 일이 코드를 고치면: 붙음 / 자동 계획 / 조사만 하면 그대로
R="$(mkrepo r5)"
printf 'launch\t100\ts1\tT1\ttemp-20261222-1\t-\t로그인 화면 login.js 고치기\t-\tauto\n' >> "$R/scv/journal/.lead-ledger"
printf 'launch\t101\ts1\tT2\ttemp-20261222-1\t-\t완전히 다른 일 알아보기\t-\tauto\n' >> "$R/scv/journal/.lead-ledger"
printf 'launch\t102\ts1\tT3\ttemp-20261222-1\t-\t조사만 하기\t-\tauto\n' >> "$R/scv/journal/.lead-ledger"
rec edit-first --session s1 --agent T1 src/login.js
has "T9 같은 목표의 계획에 붙음" "made${T}" "$(grep "^made${T}" "$R/scv/journal/.lead-ledger")"
has "T9 붙은 계획 이름이 p-real" "p-real" "$(grep "^made${T}" "$R/scv/journal/.lead-ledger" | head -n 1)"
has "T9 보관한 접수 줄이 계획에 옮겨짐" "접수** — 로그인 화면 login.js 고치기" "$(cat "$R/scv/promote/p-real/PLAN.md")"
has "T9 알림에 간 곳이 있다" "p-real" "$(rec notice)"
rec edit-first --session s1 --agent T2 src/zzz.js
autoplan="$(ls "$R/scv/promote" | grep '^20261222-auto-' | head -n 1)"
[[ -n "$autoplan" ]] && ok "T9 없으면 자동 계획이 생김($autoplan)" || bad "T9 자동 계획이 안 생김"
has "T9 자동 계획에 origin: auto" "origin: auto" "$(cat "$R/scv/promote/$autoplan/PLAN.md" 2>/dev/null)"
has "T9 자동 계획에 보관한 접수 줄" "접수** — 완전히 다른 일 알아보기" "$(cat "$R/scv/promote/$autoplan/PLAN.md" 2>/dev/null)"
before="$(ls "$R/scv/promote" | wc -l | tr -d ' ')"
rec edit-first --session s1 --agent T3 scv/promote/p-real/TESTS.md
eq "T9 계획 폴더 파일을 고친 것은 코드로 세지 않음" "$before" "$(ls "$R/scv/promote" | wc -l | tr -d ' ')"
rec stop-check --session s1 --agent T3 >/dev/null
eq "T9 조사만 한 일은 임시로 남음(만들지 않음)" "$before" "$(ls "$R/scv/promote" | wc -l | tr -d ' ')"

# ---- 잘못 붙었으면 옮긴다(reattach): 접수 줄이 맞는 계획으로 가고 장부가 따라간다
mkdir -p "$R/scv/promote/p-right"
printf -- '---\ntitle: 맞는 계획\n---\n# 맞는\n\n## 변경 이력\n\n## Links\n' > "$R/scv/promote/p-right/PLAN.md"
rec receipt --session s1 --agent T1 --note "로그인 고치기"
has "옮기기 전 접수 줄이 p-real 에 있다" "로그인 고치기" "$(cat "$R/scv/promote/p-real/PLAN.md")"
rec reattach --agent T1 p-right
hasnt "옮긴 뒤 옛 계획에 접수 줄이 없다" "접수** — 로그인 고치기" "$(cat "$R/scv/promote/p-real/PLAN.md")"
has "옮긴 뒤 맞는 계획에 접수 줄이 있다" "접수** — 로그인 고치기" "$(cat "$R/scv/promote/p-right/PLAN.md")"
has "옮긴 뒤 접수 줄에 에이전트 번호가 남는다" "에이전트: T1" "$(cat "$R/scv/promote/p-right/PLAN.md")"
has "장부가 맞는 계획을 따른다" "p-right" "$(grep "^made${T}" "$R/scv/journal/.lead-ledger" | tail -n 1)"
has "알림에 옮긴 곳이 있다" "p-real 에서 p-right" "$(rec notice)"

# ---- T10 면제는 손으로 쓴 계획에 새지 않는다: 손으로 쓴 글에 origin: auto 가 있어도 검토 표시가 없으면 새 계획 글은 거절
# shellcheck disable=SC1091
source "$CORE/scripts/lib/flow.sh"
hand=$'---\ntitle: a\norigin: auto\n---\n# a'
eq "T10 손으로 쓴 글의 origin: auto 는 검토 표시가 아니다" no "$(scv_flow_plan_mark "$hand")"
eq "T10 그래서 새 계획 글은 거절" deny "$(scv_flow_plan_gate replay p-a no "$(scv_flow_plan_mark "$hand")" 0)"

# ---- T11 대조가 스스로 실패하면 가두지 않는다
D="$WORK/nogit"; mkdir -p "$D/scv/promote/p-real" "$D/scv/journal"
printf 'launch\t100\ts1\tA1\tp-real\t2\t일\t-\tauto\n' > "$D/scv/journal/.lead-ledger"
R="$D"
out="$(rec stop-check --session s1 --agent A1)"
eq "T11 git 도 쓰기 기록도 없으면 막지 않는다" "" "$out"
has "T11 확인 못 함이 알림에 남는다" "확인 못 함" "$(rec notice)"
printf 'A1\tsrc/q.js\n' > "$D/scv/journal/.lead-files"
out="$(rec stop-check --session s1 --agent A1)"
has "T11 쓰기 기록만 있으면 그 파일로 대조" "빠짐: src/q.js" "$out"

# ---- 끝 훅 연결: 되돌림은 decision:block JSON, 되돌릴 것이 없으면 끝 줄을 적는다
if command -v jq >/dev/null 2>&1; then
  R="$(mkrepo r6)"
  ( cd "$R" && PROMOTE_DIR=scv/promote SCV_JOURNAL_DIR=scv/journal bash "$REC" snap --session s1 --agent A1 >/dev/null 2>&1; printf 'new\n' > src/a.js )
  own A1 src/a.js
  hin='{"session_id":"s1","agent_id":"A1","hook_event_name":"SubagentStop","last_assistant_message":"끝"}'
  hout="$(cd "$R" && printf '%s' "$hin" | bash "$HOOK_END" 2>/dev/null)"
  eq "훅 되돌림은 decision:block" block "$(jq -r '.decision' <<<"$hout" 2>/dev/null)"
  eq "훅이 막으면 끝남 줄을 적지 않는다" 0 "$(grep -c "^end${T}" "$R/scv/journal/.lead-ledger")"
  hout2="$(cd "$R" && SCV_RECORD_CHECK=off bash -c "printf '%s' '$hin' | bash '$HOOK_END'" 2>/dev/null)"
  eq "스위치를 끄면 막지 않는다" "" "$hout2"
  eq "스위치를 끄면 끝남 줄을 적는다" 1 "$(grep -c "^end${T}" "$R/scv/journal/.lead-ledger")"
else
  echo "(jq 없음 — 훅 연결 시험은 건너뜀)"
fi

# ---- 지휘 세션의 다음 턴 글에 알림이 실린다
R="$(mkrepo r7)"
printf '[SCV 안 맞음] 시험\n' > "$R/scv/journal/.record-notice"
tout="$(cd "$R" && SCV_JOURNAL_DIR=scv/journal SCV_LEAD=on SCV_LEAD_AGENT_TOOL=Agent bash "$LEAD" turn --session s1 2>/dev/null)"
has "턴 글에 알림이 실린다" "[SCV 안 맞음] 시험" "$tout"

# ================= 여럿이 함께 돌 때: 주인이 분명한 파일만 되돌림의 까닭이 된다 =================
# 두 에이전트 A1 · A2 가 같은 저장소에서 함께 돈다. 둘 다 일이 시작될 때 모습을 찍었다.
duo() {  # duo <이름> — 새 저장소에 A2 를 더 띄우고 둘 다 모습을 찍는다
  R="$(mkrepo "$1")"
  printf 'launch\t101\ts1\tA2\tp-real\t3\t결제 고치기\t-\tauto\n' >> "$R/scv/journal/.lead-ledger"
  : > "$R/scv/journal/.lead-files"
  rec snap --session s1 --agent A1; rec snap --session s1 --agent A2
}
tr_bash() {  # tr_bash <파일> <에이전트가 부른 셸 명령…> — 에이전트 기록 파일(JSON 줄)을 만든다
  local f="$1"; shift; mkdir -p "$(dirname "$f")"; : > "$f"
  local c; for c in "$@"; do jq -cn --arg c "$c" '{type:"assistant",message:{content:[{type:"tool_use",name:"Bash",input:{command:$c}}]}}' >> "$f"; done
}
setw() { ( cd "$R" && printf '%s\n' "$2" > "$1" ); }
nowrite() { rm -f "$R/scv/journal/.lead-files"; }

# (1) 각자 쓰기 도구로: A1 은 a.js, A2 는 b.js — 서로의 파일로 되돌려지지 않는다
duo d1; setw src/a.js one; own A1 src/a.js; setw src/b.js two; own A2 src/b.js
plink progress p-real --step 2 --note "a" --agent A1 --files "src/a.js" >/dev/null
plink progress p-real --step 3 --note "b" --agent A2 --files "src/b.js" >/dev/null
o1="$(rec stop-check --session s1 --agent A1)"; o2="$(rec stop-check --session s1 --agent A2)"
has "함께 · 각자 Edit: A1 은 확인 단계로 간다(남의 b.js 로 되돌려지지 않음)" "읽을 파일: src/a.js" "$o1"
hasnt "함께 · 각자 Edit: A1 의 확인 글에 b.js 가 없다" "b.js" "$o1"
has "함께 · 각자 Edit: A2 는 b.js 만 확인한다" "읽을 파일: src/b.js" "$o2"
hasnt "함께 · 각자 Edit: 되돌림 줄이 없다" "빠짐" "$o1$o2"

# (2) 각자 셸로: 쓰기 기록이 없고 에이전트 기록 파일의 셸 명령으로 가린다 — 기록 명령에 나온 이름은 세지 않는다
duo d2; nowrite; setw src/a.js one; setw src/b.js two
tr_bash "$R/tr/agent-A1.jsonl" "sed -i '' s/x/one/ src/a.js" "bash /c/plan-link.sh progress p-real --step 2 --note a --agent A1 --files \"src/a.js, src/b.js\""
tr_bash "$R/tr/agent-A2.jsonl" "echo two > src/b.js"
plink progress p-real --step 2 --note "a" --agent A1 --files "src/a.js" >/dev/null
plink progress p-real --step 3 --note "b" --agent A2 --files "src/b.js" >/dev/null
o1="$(rec stop-check --session s1 --agent A1 --transcript "$R/tr/agent-A1.jsonl")"
has "함께 · 각자 셸: A1 은 자기 a.js 만으로 확인 단계" "읽을 파일: src/a.js" "$o1"
hasnt "함께 · 각자 셸: 기록 명령에 b.js 를 적었어도 A1 의 파일이 아니다" "b.js" "$o1"
o2="$(rec stop-check --session s1 --agent A2 --transcript "$R/tr/agent-A2.jsonl")"
has "함께 · 각자 셸: A2 도 자기 b.js 만" "읽을 파일: src/b.js" "$o2"

# (3) 한쪽 기록 빠짐: A1 이 기록을 안 했다 — A1 만 자기 파일로 되돌려지고 b.js 는 까닭에 없다. A2 는 멀쩡히 간다
duo d3; setw src/a.js one; own A1 src/a.js; setw src/b.js two; own A2 src/b.js
plink progress p-real --step 3 --note "b" --agent A2 --files "src/b.js" >/dev/null
o1="$(rec stop-check --session s1 --agent A1)"; o2="$(rec stop-check --session s1 --agent A2)"
has "함께 · 한쪽 빠짐: A1 은 자기 a.js 가 빠졌다고 되돌려짐" "빠짐: src/a.js" "$o1"
hasnt "함께 · 한쪽 빠짐: A1 의 까닭에 남의 b.js 가 없다" "b.js" "$o1"
has "함께 · 한쪽 빠짐: A2 는 막히지 않고 확인 단계로" "읽을 파일: src/b.js" "$o2"

# (4) 같은 파일을 둘 다 고침: 둘 다 쓰기 기록이 있으니 둘 다 그 파일을 적어야 한다
duo d4; setw src/s.js shared; own A1 src/s.js; own A2 src/s.js; setw src/a.js one; own A1 src/a.js
plink progress p-real --step 2 --note "a" --agent A1 --files "src/a.js" >/dev/null
o1="$(rec stop-check --session s1 --agent A1)"
has "함께 · 같은 파일: 둘 다 고친 s.js 는 A1 도 적어야 한다" "빠짐: src/s.js" "$o1"
plink progress p-real --step 2 --note "s" --agent A1 --files "src/a.js, src/s.js" >/dev/null
has "함께 · 같은 파일: 적으면 확인 단계로" "읽을 파일:" "$(rec stop-check --session s1 --agent A1)"

# (5) 사람이 고침: 주인이 없는 파일은 아무도 막지 않는다 — 에이전트가 모두 끝나면 한 번만 알린다
duo d5; setw src/a.js one; own A1 src/a.js; setw src/h.txt human
plink progress p-real --step 2 --note "a" --agent A1 --files "src/a.js" >/dev/null
o1="$(rec stop-check --session s1 --agent A1)"
has "함께 · 사람이 고침: 에이전트는 막히지 않고 확인 단계로" "읽을 파일: src/a.js" "$o1"
hasnt "함께 · 사람이 고침: 확인 글에 h.txt 가 없다" "h.txt" "$o1"
eq "함께 · 사람이 고침: A2 가 아직 도는 동안은 알리지 않는다" "" "$(rec notice)"
n1="$(grep -o '확인: 맞음 [^ ]*' <<<"$o1" | head -n 1 | awk '{print $3}')"
rec stop-check --session s1 --agent V9 --last "확인: 맞음 $n1" >/dev/null
rec stop-check --session s1 --agent A1 >/dev/null
printf 'end\t300\ts1\tA1\tp-real\t2\tauto\t-\t-\n' >> "$R/scv/journal/.lead-ledger"
rec stop-check --session s1 --agent A2 >/dev/null
nt="$(rec notice)"
has "함께 · 사람이 고침: 모두 끝나면 주인 모름으로 알린다" "주인 모름" "$nt"
has "함께 · 사람이 고침: 알림에 h.txt" "src/h.txt" "$nt"
hasnt "함께 · 사람이 고침: 에이전트 파일 a.js 는 주인 모름이 아니다" "src/a.js" "$nt"
rec stop-check --session s1 --agent A2 >/dev/null
eq "함께 · 사람이 고침: 같은 파일을 두 번 알리지 않는다" "" "$(rec notice)"

# (6) 확인을 받은 뒤 남이 자기 파일을 또 고쳐도 A1 은 다시 확인받지 않는다(지문은 자기 파일만)
duo d6; setw src/a.js one; own A1 src/a.js; setw src/b.js two; own A2 src/b.js
plink progress p-real --step 2 --note "a" --agent A1 --files "src/a.js" >/dev/null
o1="$(rec stop-check --session s1 --agent A1)"; n1="$(grep -o '확인: 맞음 [^ ]*' <<<"$o1" | head -n 1 | awk '{print $3}')"
rec stop-check --session s1 --agent V9 --last "확인: 맞음 $n1" >/dev/null
setw src/b.js three
eq "함께 · 지문: 남이 자기 파일을 또 고쳐도 A1 은 그대로 끝난다" "" "$(rec stop-check --session s1 --agent A1)"
eq "함께 · 지문: 통과 줄 1개" 1 "$(grep -c "^pass${T}[0-9]*${T}A1${T}" "$R/scv/journal/.record-ledger")"

# (7) 남의 파일을 기록에 적어도 "남음"으로 막지 않는다
duo d7; setw src/a.js one; own A1 src/a.js; setw src/b.js two; own A2 src/b.js
plink progress p-real --step 2 --note "a" --agent A1 --files "src/a.js, src/b.js" >/dev/null
has "함께 · 남의 파일을 적어도 막히지 않는다" "읽을 파일: src/a.js" "$(rec stop-check --session s1 --agent A1)"

# (8) 혼자 도는 에이전트도 같은 규칙: 자기 파일은 기록해야 하고, 사람이 고친 파일로는 안 막힌다
R="$(mkrepo d8)"; : > "$R/scv/journal/.lead-files"; rec snap --session s1 --agent A1
setw src/a.js one; own A1 src/a.js; setw src/h.txt human
o1="$(rec stop-check --session s1 --agent A1)"
has "혼자 · 자기 a.js 는 기록해야 한다" "빠짐: src/a.js" "$o1"
hasnt "혼자 · 사람이 고친 h.txt 는 까닭이 아니다" "h.txt" "$o1"
plink progress p-real --step 2 --note "a" --agent A1 --files "src/a.js" >/dev/null
o1="$(rec stop-check --session s1 --agent A1)"; n1="$(grep -o '확인: 맞음 [^ ]*' <<<"$o1" | head -n 1 | awk '{print $3}')"
rec stop-check --session s1 --agent V9 --last "확인: 맞음 $n1" >/dev/null
eq "혼자 · 확인 뒤 끝난다" "" "$(rec stop-check --session s1 --agent A1)"
has "혼자 · 끝나면 사람이 고친 h.txt 를 주인 모름으로 한 번 알린다" "src/h.txt" "$(rec notice)"

# ================= 빠져나가는 길: 폴더를 옮긴 뒤 이름만으로 고치기 =================
# (9) cd 뒤 이름만(절대 경로 cd): 쓰기 기록이 없어도 파일 주인이 가려져 기록이 없으면 되돌려진다
duo d9; nowrite; setw src/a.js one; own A1 src/a.js; setw src/d.txt dd
tr_bash "$R/tr/agent-A2.jsonl" "cd $R/src && printf 'x\n' >> d.txt"
o2="$(rec stop-check --session s1 --agent A2 --transcript "$R/tr/agent-A2.jsonl")"
has "빠져나감 · cd 뒤 이름만으로 고쳐도 기록이 없으면 되돌림" "빠짐: src/d.txt" "$o2"
hasnt "빠져나감 · 남의 a.js 는 까닭이 아니다" "a.js" "$o2"
# 상대 경로 cd
duo d9b; nowrite; setw src/d.txt dd
tr_bash "$R/tr/agent-A2.jsonl" "cd src && echo hi >> d.txt"
has "빠져나감 · 상대 경로 cd 도 푼다" "빠짐: src/d.txt" "$(rec stop-check --session s1 --agent A2 --transcript "$R/tr/agent-A2.jsonl")"
# 기록을 적으면 확인 단계로 간다
plink progress p-real --step 3 --note "d" --agent A2 --files "src/d.txt" >/dev/null
has "빠져나감 · 적으면 확인 단계로" "읽을 파일: src/d.txt" "$(rec stop-check --session s1 --agent A2 --transcript "$R/tr/agent-A2.jsonl")"

# (10) 읽기만 한 파일은 내 일이 아니다 — 사람이 고친 파일을 cat · grep 으로 열어 봐도 막히지 않는다
duo d10; nowrite; setw src/h.txt human
tr_bash "$R/tr/agent-A2.jsonl" "cd $R/src && cat h.txt" "grep -n x src/h.txt"
eq "읽기만 · 막히지 않는다" "" "$(rec stop-check --session s1 --agent A2 --transcript "$R/tr/agent-A2.jsonl")"
grep -q "^orphan${T}[0-9]*${T}A2${T}src/h.txt${T}" "$R/scv/journal/.record-ledger" && ok "읽기만 · 주인 모름으로 남는다" || bad "읽기만 · 주인 모름 줄이 없다"

# (11) 같은 이름이 둘이고 cd 도 못 풀면 막지 않는다(주인이 하나로 안 정해짐)
duo d11; nowrite; mkdir -p "$R/src/x"; setw src/d.txt one; setw src/x/d.txt two
tr_bash "$R/tr/agent-A2.jsonl" "cd /elsewhere && printf 'x\n' >> d.txt"
eq "이름 겹침 · 하나로 못 정하면 막지 않는다" "" "$(rec stop-check --session s1 --agent A2 --transcript "$R/tr/agent-A2.jsonl")"

# (12) 남의 것일 수 있는 파일은 막지 않는다: A1 이 Edit 로 고친 a.js 를 A2 가 cd 뒤 이름만 댔다
duo d12; nowrite; setw src/a.js one; own A1 src/a.js
tr_bash "$R/tr/agent-A2.jsonl" "cd $R/src && sed -i '' s/one/two/ a.js"
eq "남의 파일 · 쓰기 도구로 고친 사람이 있으면 막지 않는다" "" "$(rec stop-check --session s1 --agent A2 --transcript "$R/tr/agent-A2.jsonl")"
# 둘 다 셸로 이름만 댔으면 주인이 안 정해진다
duo d12b; nowrite; setw src/d.txt dd
tr_bash "$R/tr/agent-A1.jsonl" "cd $R/src && printf 'x\n' >> d.txt"
tr_bash "$R/tr/agent-A2.jsonl" "cd $R/src && printf 'y\n' >> d.txt"
eq "남의 파일 · 둘 다 셸로 댔으면 막지 않는다" "" "$(rec stop-check --session s1 --agent A2 --transcript "$R/tr/agent-A2.jsonl")"

# (13) 어디까지 되고 어디부터 안 되는지 — 한계는 막지 않고 주인 모름으로 남는다
duo d13; nowrite; setw src/d.txt dd
tr_bash "$R/tr/agent-A2.jsonl" "cd $R/src && sed -i '' s/dd/ee/ d.txt"
has "한계 · sed -i 는 따라간다" "빠짐: src/d.txt" "$(rec stop-check --session s1 --agent A2 --transcript "$R/tr/agent-A2.jsonl")"
duo d13b; nowrite; setw src/d.txt dd
tr_bash "$R/tr/agent-A2.jsonl" "F=src/d.txt" "echo x >> \$F"
eq "한계 · 앞 명령에서 정한 변수에 든 경로는 따라가지 못해 막지 않는다" "" "$(rec stop-check --session s1 --agent A2 --transcript "$R/tr/agent-A2.jsonl")"
duo d13c; nowrite; setw src/d.txt dd
tr_bash "$R/tr/agent-A2.jsonl" "g""it -C src checkout d.txt"
eq "한계 · 다른 폴더를 가리키는 git 명령은 따라가지 못해 막지 않는다" "" "$(rec stop-check --session s1 --agent A2 --transcript "$R/tr/agent-A2.jsonl")"
duo d13d; nowrite; setw src/d.txt dd
tr_bash "$R/tr/agent-A2.jsonl" "bash fix.sh"
eq "한계 · 스크립트 파일이 고친 것은 따라가지 못해 막지 않는다" "" "$(rec stop-check --session s1 --agent A2 --transcript "$R/tr/agent-A2.jsonl")"
grep -q "^orphan${T}[0-9]*${T}A2${T}src/d.txt${T}" "$R/scv/journal/.record-ledger" && ok "한계 · 따라가지 못한 파일은 주인 모름으로 남는다" || bad "한계 · 주인 모름 줄이 없다"

# ================= 세는 법: 확인 요청은 되돌림이 아니다 =================
# (14) 기록을 한 번 빠뜨려 되돌려진 뒤 확인 요청이 와도, 확인이 다름이면 한 번 더 고칠 기회가 있다
R="$(mkrepo d14)"; : > "$R/scv/journal/.lead-files"; rec snap --session s1 --agent A1
setw src/a.js one; own A1 src/a.js
has "세기 · 기록 빠짐은 되돌림 1/2" "되돌림 1/2" "$(rec stop-check --session s1 --agent A1)"
plink progress p-real --step 2 --note "a" --agent A1 --files "src/a.js" >/dev/null
o1="$(rec stop-check --session s1 --agent A1)"
has "세기 · 확인 요청은 요청 줄로 센다" "확인 요청 1/4" "$o1"
hasnt "세기 · 확인 요청이 되돌림 숫자를 쓰지 않는다" "되돌림 2/2" "$o1"
n1="$(grep -o '확인: 맞음 [^ ]*' <<<"$o1" | head -n 1 | awk '{print $3}')"
rec stop-check --session s1 --agent V9 --last "다르다
확인: 다름 $n1" >/dev/null
o1="$(rec stop-check --session s1 --agent A1)"
has "세기 · 확인이 다름이면 아직 고칠 기회(되돌림 2/2)" "되돌림 2/2" "$o1"
# 고친 뒤 다시 확인을 받아 통과
setw src/a.js fixed
o1="$(rec stop-check --session s1 --agent A1)"
has "다름 뒤 고치면 새 확인을 요구" "확인 요청 2/4" "$o1"
n2="$(grep -o '확인: 맞음 [^ ]*' <<<"$o1" | head -n 1 | awk '{print $3}')"
[[ "$n2" != "$n1" ]] && ok "다름 뒤 고치면 새 확인 번호" || bad "확인 번호가 그대로다"
rec stop-check --session s1 --agent V8 --last "확인: 맞음 $n2" >/dev/null
eq "다름 뒤 고치고 다시 확인받아 맞음이면 끝난다" "" "$(rec stop-check --session s1 --agent A1)"
eq "다름 뒤 고쳐 통과: 안 맞음 줄이 없다" 0 "$(grep -c "^unmatched${T}" "$R/scv/journal/.record-ledger")"
eq "다름 뒤 고쳐 통과: 통과 줄 1개" 1 "$(grep -c "^pass${T}[0-9]*${T}A1${T}" "$R/scv/journal/.record-ledger")"
# 스스로 쓴 맞음은 인정되지 않는다(고친 에이전트가 자기 번호로 맞음을 쓴다)
R="$(mkrepo d15)"; : > "$R/scv/journal/.lead-files"; rec snap --session s1 --agent A1
setw src/a.js one; own A1 src/a.js
plink progress p-real --step 2 --note "a" --agent A1 --files "src/a.js" >/dev/null
o1="$(rec stop-check --session s1 --agent A1)"; n1="$(grep -o '확인: 맞음 [^ ]*' <<<"$o1" | head -n 1 | awk '{print $3}')"
o1="$(rec stop-check --session s1 --agent A1 --last "다 했다
확인: 맞음 $n1")"
has "스스로 쓴 맞음 · 인정되지 않고 확인 요청이 이어진다" "확인 요청 2/4" "$o1"
eq "스스로 쓴 맞음 · 확인 줄이 장부에 없다" 0 "$(grep -c "^verify${T}" "$R/scv/journal/.record-ledger")"

# (16) 확인을 끝까지 안 받으면 앱의 강제 종료(8번째 막기)보다 먼저 안 맞음으로 끝낸다
R="$(mkrepo d16)"; : > "$R/scv/journal/.lead-files"; rec snap --session s1 --agent A1
setw src/a.js one; own A1 src/a.js
plink progress p-real --step 2 --note "a" --agent A1 --files "src/a.js" >/dev/null
BLK=0; for _ in 1 2 3 4 5 6 7 8 9 10; do o="$(rec stop-check --session s1 --agent A1)"; [[ -n "$o" ]] && BLK=$((BLK + 1)) || break; done
[[ "$BLK" -le 7 ]] && ok "끝까지 확인 안 받음 · 막힌 횟수 $BLK 번(7 이하)" || bad "끝까지 확인 안 받음 · 막힘 $BLK 번"
eq "끝까지 확인 안 받음 · 확인 요청 4번 뒤 끝난다" 4 "$BLK"
eq "끝까지 확인 안 받음 · 안 맞음 줄 1개" 1 "$(grep -c "^unmatched${T}" "$R/scv/journal/.record-ledger")"
has "끝까지 확인 안 받음 · 알림에 확인을 받지 못함" "확인을 받지 못함" "$(rec notice)"
# 기록을 끝까지 안 적는 경우도 7번 이하
R="$(mkrepo d17)"; : > "$R/scv/journal/.lead-files"; rec snap --session s1 --agent A1
setw src/a.js one; own A1 src/a.js
BLK=0; for _ in 1 2 3 4 5 6 7 8 9 10; do o="$(rec stop-check --session s1 --agent A1)"; [[ -n "$o" ]] && BLK=$((BLK + 1)) || break; done
eq "끝까지 기록 안 함 · 되돌림 2번 뒤 안 맞음으로 끝난다" 2 "$BLK"
eq "끝까지 기록 안 함 · 안 맞음 줄 1개" 1 "$(grep -c "^unmatched${T}" "$R/scv/journal/.record-ledger")"

# ================= 끄는 설정: SCV_RECORD_CHECK=off 면 이 기능의 것은 하나도 돌지 않는다 =================
# 같은 일을 켠 채로 하면 막히는 장면(기록 없이 고친 파일)을 끈 채로 해 본다 — 모든 명령 · 훅 · 지휘 턴 글.
off_case() {  # off_case <이름> <끄는 방법: setting | env | none>
  local how="$2" J
  R="$(mkrepo "$1")"; J="$R/scv/journal"
  case "$how" in
    setting) printf '{\n  "SCV_RECORD_CHECK": "off"\n}\n' > "$R/scv/scv_settings.json" ;;
    env)     export SCV_RECORD_CHECK=off ;;
  esac
  : > "$J/.lead-files"
  # 훅: 에이전트를 띄운다(지휘 장부 줄은 쓰이지만 찍기 · 접수 줄은 없다)
  local lin; lin="$(jq -cn '{session_id:"s1",tool_input:{description:"로그인 화면 login.js 고치기",prompt:"로그인 고치기"},tool_response:{status:"async_launched",agentId:"A9"}}')"
  ( cd "$R" && printf '%s' "$lin" | SCV_JOURNAL_DIR=scv/journal PROMOTE_DIR=scv/promote bash "$CORE/template/hooks/on-agent-launch.sh" >/dev/null 2>&1 )
  # 코드를 고쳤고 기록은 없다
  ( cd "$R" && printf 'new\n' > src/a.js ); own A9 src/a.js
  # 쓰기 전 훅이 부르는 길(임시 계획에 붙이기)과 접수 줄 · 알림 · 끝 대조
  printf 'launch\t105\ts1\tT9\ttemp-20261222-1\t-\t로그인 화면 login.js 고치기\t-\tauto\n' >> "$J/.lead-ledger"
  rec edit-first --session s1 --agent T9 src/login.js
  rec receipt --session s1 --agent A1 --note "색을 바꿔 줘"
  rec snap --session s1 --agent A1
  printf '[SCV 안 맞음] 시험\n' > "$J/.record-notice"
  OUT_STOP="$(rec stop-check --session s1 --agent A9)"
  OUT_NOTICE="$(rec notice)"
  OUT_TURN="$(cd "$R" && SCV_JOURNAL_DIR=scv/journal SCV_LEAD=on SCV_LEAD_AGENT_TOOL=Agent bash "$LEAD" turn --session s1 2>/dev/null)"
  local hin hout; hin='{"session_id":"s1","agent_id":"A9","hook_event_name":"SubagentStop","last_assistant_message":"끝"}'
  OUT_HOOK="$(cd "$R" && printf '%s' "$hin" | SCV_JOURNAL_DIR=scv/journal PROMOTE_DIR=scv/promote bash "$CORE/template/hooks/on-agent-end.sh" 2>/dev/null)"
  [[ "$how" != env ]] || unset SCV_RECORD_CHECK
}
for how in setting env; do
  off_case "off-$how" "$how"
  eq "끔($how) · 끝 대조가 아무것도 안 낸다" "" "$OUT_STOP"
  eq "끔($how) · 끝 훅이 막지 않는다" "" "$OUT_HOOK"
  eq "끔($how) · 끝 훅이 지휘 장부의 끝 줄은 그대로 적는다" 1 "$(grep -c "^end${T}[0-9]*${T}s1${T}A9${T}" "$R/scv/journal/.lead-ledger")"
  eq "끔($how) · 알림 명령이 비어 있다" "" "$OUT_NOTICE"
  hasnt "끔($how) · 지휘 세션의 턴 글에 알림이 실리지 않는다" "[SCV 안 맞음]" "$OUT_TURN"
  eq "끔($how) · 기록 장부 파일이 생기지 않는다" no "$([[ -e "$R/scv/journal/.record-ledger" ]] && echo yes || echo no)"
  eq "끔($how) · 파일 찍기 폴더가 생기지 않는다" no "$([[ -e "$R/scv/journal/.record-snap" ]] && echo yes || echo no)"
  eq "끔($how) · 접수 줄이 계획에 안 적힌다" 0 "$(grep -c '접수' "$R/scv/promote/p-real/PLAN.md")"
  eq "끔($how) · 임시 계획에 자동 계획이 안 생긴다" 0 "$(ls "$R/scv/promote" | grep -c '^20261222-auto-')"
  eq "끔($how) · 지휘 장부에 안 맞음 줄이 안 생긴다" 0 "$(grep -c "^unmatched${T}\|^made${T}" "$R/scv/journal/.lead-ledger")"
done
# 대조로: 같은 장면을 끄지 않으면 막힌다(시험이 헛돌지 않았다는 증거)
off_case "off-none" none
has "끄지 않으면 같은 장면에서 되돌려진다(대조)" "빠짐: src/a.js" "$OUT_STOP"
eq "끄지 않으면 같은 장면에서 기록 장부 · 찍기 · 알림이 생긴다(대조)" yes "$([[ -e "$R/scv/journal/.record-ledger" && -e "$R/scv/journal/.record-snap" ]] && echo yes || echo no)"
has "끄지 않으면 알림 명령이 글을 낸다(대조)" "안 맞음" "$OUT_NOTICE"
has "끄지 않으면 끝 훅이 막는다(대조)" '"decision":"block"' "$OUT_HOOK"

# ================= T21 임시 계획의 일을 남의 계획에 붙이지 않는다 =================
plan() {  # plan <이름> <status> <제목> <본문> [단계 이력 줄들] — 단계 둘이 있는 계획
  mkdir -p "$R/scv/promote/$1"
  printf -- '---\ntitle: %s\nstatus: %s\n---\n# %s\n\n%s\n\n## Suggested path\n\n1. 만들기\n2. 확인\n\n## 변경 이력\n\n%b\n## Links\n' "$3" "$2" "$3" "$4" "${5:-}" > "$R/scv/promote/$1/PLAN.md"
}
loose() { printf 'launch\t100\ts1\t%s\ttemp-20261222-1\t-\t%s\t-\tauto\n' "$1" "$2" >> "$R/scv/journal/.lead-ledger"; }
went() { LC_ALL=C awk -F'\t' -v a="$1" '$1 == "made" && $4 == a { p = $5 } END { print p }' "$R/scv/journal/.lead-ledger"; }
DONE12='- **2026-12-22 진행** — 1단계 끝: x\n- **2026-12-22 진행** — 2단계 끝: y\n'
WAIT12='- **2026-12-22 진행** — 1단계 끝: x\n- **2026-12-22 진행** — 2단계 확인 기다림: y\n'

# 실제 경우(2026-12-22): 낱말 네 개(릴리스 · 준비 · 도구 · 원인)만 겹친, 확인만 기다리던 계획에 붙었다
R="$(mkrepo t21a)"
GUIDE_BODY="가이드를 더한다. 래퍼 릴리스 준비도 한다. 도구가 못 읽은 원인을 적는다. 고치기 쉬운 순서로."
plan p-guides planned "모델 가이드 추가" "$GUIDE_BODY" "$WAIT12"
loose L1 "0.9.0 릴리스 준비"
printf 'resume\t110\ts1\tL1\ttemp-20261222-1\t-\tqueued\t-\t릴리스 분기에 합치고 도구 원인 고치기\n' >> "$R/scv/journal/.lead-ledger"
rec edit-first --session s1 --agent L1 tests/test-gap.sh
eq "T21 실제 경우: 낱말만 겹친 계획에 붙지 않고 자동 계획" "20261222-auto-L1" "$(went L1)"
hasnt "T21 실제 경우: 남의 계획에 접수 줄이 없다" "접수" "$(cat "$R/scv/promote/p-guides/PLAN.md")"
plan p-guides in_progress "모델 가이드 추가" "$GUIDE_BODY"
loose L2 "릴리스 준비 도구 원인 고치기"
rec edit-first --session s1 --agent L2 tests/test-gap.sh
eq "T21 일이 남은 계획이어도 낱말만으로는 붙지 않는다" "20261222-auto-L2" "$(went L2)"
R="$(mkrepo t21a2)"
plan p-guides in_progress "모델 가이드 추가" "$GUIDE_BODY"
loose L3 "릴리스 릴리스 릴리스 릴리스"
rec edit-first --session s1 --agent L3 tests/test-gap.sh
eq "T21 같은 낱말을 여러 번 세지 않는다" "20261222-auto-L3" "$(went L3)"

# 어느 프로젝트에나 있는 파일 이름 · 여러 계획에 나오는 낱말 · 이름의 일부는 근거가 아니다
R="$(mkrepo t21b)"
plan p-one planned "하나" "CHANGELOG.md 를 고친다. 릴리스 준비."
plan p-two planned "둘" "cart.js 를 고친다. 릴리스 화면."
plan p-three planned "셋" "릴리스 화면 data.js"
loose M1 "릴리스 준비"
rec edit-first --session s1 --agent M1 CHANGELOG.md
eq "T21 흔한 파일 이름으로는 붙지 않는다" "20261222-auto-M1" "$(went M1)"
R="$(mkrepo t21b2)"
plan p-one planned "하나" "릴리스 준비."
plan p-two planned "둘" "cart.js 를 고친다. 릴리스 화면."
plan p-three planned "셋" "릴리스 화면 data.js"
loose M2 "릴리스 하기"
rec edit-first --session s1 --agent M2 src/cart.js
eq "T21 파일 하나에 흔한 낱말뿐이면 붙지 않는다" "20261222-auto-M2" "$(went M2)"
R="$(mkrepo t21b3)"
plan p-three planned "셋" "꾸러미 data.js"
loose M3 "꾸러미 보기"
rec edit-first --session s1 --agent M3 src/a.js
eq "T21 이름의 일부가 같은 파일(data.js 와 a.js)은 같은 파일이 아니다" "20261222-auto-M3" "$(went M3)"

# 끝난 계획은 후보가 아니다 — 끝난 계획이 더 잘 맞아도 일이 남은 계획으로 간다
CART_BODY="cart.js 의 장바구니 합계와 할인 쿠폰을 고친다"
for how in done wait; do
  R="$(mkrepo "t21c-$how")"
  if [[ "$how" == done ]]; then hist="$DONE12"; else hist="$WAIT12"; fi
  plan p-old testing "장바구니 합계 할인 쿠폰" "$CART_BODY" "$hist"
  loose N1 "장바구니 합계 할인 고치기"
  rec edit-first --session s1 --agent N1 src/cart.js
  eq "T21 할 일이 없는 계획($how)에는 붙지 않는다" "20261222-auto-N1" "$(went N1)"
done
R="$(mkrepo t21c3)"
plan p-old testing "장바구니 합계 할인 쿠폰" "$CART_BODY" "$DONE12"
plan p-new planned "장바구니 화면" "cart.js 의 장바구니를 그린다"
loose N3 "장바구니 합계 할인 고치기"
rec edit-first --session s1 --agent N3 src/cart.js
eq "T21 끝난 계획이 더 잘 맞아도 일이 남은 계획에 붙는다" "p-new" "$(went N3)"
R="$(mkrepo t21c4)"
plan p-old obsolete "장바구니 화면" "cart.js 의 장바구니를 그린다"
plan p-new planned "장바구니 화면" "cart.js 의 장바구니를 그린다"
loose N4 "장바구니 고치기"
rec edit-first --session s1 --agent N4 src/cart.js
eq "T21 버린 계획과 점수가 같으면 살아 있는 계획에 붙는다" "p-new" "$(went N4)"

# 맞는 계획에 잘 붙던 경우는 그대로
R="$(mkrepo t21d)"
plan p-cart in_progress "장바구니" "src/cart.js 와 src/coupon.js 를 고친다. 장바구니 합계." '- **2026-12-22 진행** — 1단계 끝: x\n'
plan p-pay planned "결제" "src/pay.js 를 고친다. 결제 단추."
loose K1 "장바구니 합계 고치기"
rec edit-first --session s1 --agent K1 src/cart.js
eq "T21 파일과 낱말이 맞는 계획에 붙는다" "p-cart" "$(went K1)"
loose K2 "결제 단추 색"
rec edit-first --session s1 --agent K2 /elsewhere/wt/src/pay.js
eq "T21 다른 작업 폴더의 전체 경로여도 붙는다" "p-pay" "$(went K2)"
loose K3 "손보기"
rec snap --session s1 --agent K3
( cd "$R" && printf 'n\n' > src/cart.js && printf 'n\n' > src/coupon.js )
own K3 src/cart.js src/coupon.js
rec stop-check --session s1 --agent K3 >/dev/null
eq "T21 끝 대조에서 두 파일이 맞으면 낱말 없이도 붙는다" "p-cart" "$(went K3)"

# 맡긴 글이 이름으로 가리켰으면 끝난 계획이라도 그대로 따른다
R="$(mkrepo t21e)"
S=20261222-demo-match; plan "$S" testing "맞추기" "기록" "$DONE12"
( cd "$R" && printf '%s' "준비한다. 기록은 plan-link.sh progress $S --step 2 로 남긴다." | SCV_JOURNAL_DIR=scv/journal SCV_LEAD=on bash "$LEAD" auto-launch --session s1 --agent Z1 --scope "릴리스 준비" >/dev/null 2>&1 )
has "T21 맡긴 글의 --step 이름이 띄움 줄에 적힌다" "Z1${T}$S${T}2${T}" "$(cat "$R/scv/journal/.lead-ledger")"
rec edit-first --session s1 --agent Z1 src/zzz.js
eq "T21 이름으로 맡긴 끝난 계획은 옮기지 않는다" "" "$(went Z1)"

# ================= T22 파일 이름은 계획 글 전체에서 찾는다(앞 6000바이트가 아니라) =================
LONG="$(printf '설명을 길게 적은 줄이다.\\n%.0s' $(seq 1 300))"
R="$(mkrepo t22a)"
plan p-long in_progress "대조 되돌림" "기록을 본다" "$LONG- **2026-12-22 진행** — 1단계 시작: x\n  - 파일: core/check.sh, core/data.js, CHANGELOG.md\n"
eq "T22 파일 이름이 6000바이트 뒤에 있다(장면 확인)" 0 "$(head -c 6000 "$R/scv/promote/p-long/PLAN.md" | grep -c 'check.sh')"
loose F1 "대조 되돌림 고치기"
rec edit-first --session s1 --agent F1 /w/wt/core/check.sh
eq "T22 뒤쪽에만 나온 파일로도 맞는 계획에 붙는다" "p-long" "$(went F1)"
loose F2 "대조 되돌림 고치기"
rec edit-first --session s1 --agent F2 core/a.js
eq "T22 뒤쪽에서도 이름의 일부(data.js 와 a.js)는 같은 파일이 아니다" "20261222-auto-F2" "$(went F2)"
R="$(mkrepo t22b)"
plan p-long in_progress "대조 되돌림" "기록을 본다" "$LONG  - 파일: CHANGELOG.md, core/check.sh\n"
loose F3 "대조 되돌림 고치기"
rec edit-first --session s1 --agent F3 CHANGELOG.md
eq "T22 뒤쪽에서도 흔한 파일 이름은 세지 않는다" "20261222-auto-F3" "$(went F3)"
R="$(mkrepo t22c)"
plan p-long in_progress "대조 되돌림" "기록을 본다" "$LONG  - 파일: core/check.sh\n"
plan p-two in_progress "둘" "본다" "$LONG  - 파일: core/check.sh\n"
plan p-three in_progress "셋" "본다" "$LONG  - 파일: core/check.sh\n"
loose F4 "대조 되돌림 고치기"
rec edit-first --session s1 --agent F4 core/check.sh
eq "T22 뒤쪽까지 세어 셋 이상의 계획에 나오는 파일은 근거가 아니다" "20261222-auto-F4" "$(went F4)"

# ================= T23 스스로 만든 계획이 있으면 기록이 그쪽으로 모인다 =================
# 실제 경우(2026-12-23): 첫 수정에서 자동 계획이 생긴 뒤 에이전트가 자기 계획을 만들어 기록했는데, 끝 대조가 자동 계획으로 되돌려 기록이 갈라졌다
R="$(mkrepo t23a)"
AUTO=20261222-auto-G1
loose G1 "느린 화면 측정하기"
rec snap --session s1 --agent G1
( cd "$R" && printf 'n\n' > src/n.js ); own G1 src/n.js
rec edit-first --session s1 --agent G1 src/n.js
eq "T23 첫 수정에서 자동 계획이 생긴다(장면 확인)" "$AUTO" "$(went G1)"
( cd "$R" && SCV_JOURNAL_DIR=scv/journal PROMOTE_DIR=scv/promote bash "$LEAD" plan-made --session s1 --agent G1 scv/promote/p-own/PLAN.md >/dev/null 2>&1 )
eq "T23 스스로 만든 계획이 장부에 적힌다(장면 확인)" "p-own" "$(went G1)"
plan p-own in_progress "느린 화면" "측정한다"
plink progress p-own --step 1 --note "측정함" >/dev/null
o="$(rec stop-check --session s1 --agent G1)"
eq "T23 끝 대조가 자동 계획으로 되돌리지 않는다" "p-own" "$(went G1)"
has "T23 되돌리는 글의 기록 명령이 스스로 만든 계획을 가리킨다" "progress p-own " "$o"
has "T23 접수 줄이 스스로 만든 계획에 있다" "에이전트: G1" "$(cat "$R/scv/promote/p-own/PLAN.md")"
hasnt "T23 접수 줄이 자동 계획에 남지 않는다" "에이전트: G1" "$(cat "$R/scv/promote/$AUTO/PLAN.md")"
has "T23 자동 계획은 옮긴 것으로 닫힌다" "status: superseded" "$(cat "$R/scv/promote/$AUTO/PLAN.md")"
has "T23 어디로 갔는지 적힌다" "p-own" "$(cat "$R/scv/promote/$AUTO/PLAN.md")"
rec stop-check --session s1 --agent G1 >/dev/null
eq "T23 접수 줄은 한 번만 옮긴다" 1 "$(grep -c '접수\*\*' "$R/scv/promote/p-own/PLAN.md")"
# 계획 글이 아직 없으면(적겠다고만 함) 자동 계획을 그대로 둔다
R="$(mkrepo t23b)"; loose G1 "느린 화면 측정하기"; rec edit-first --session s1 --agent G1 src/n.js
printf 'made\t200\ts1\tG1\tp-none\t-\t-\t-\t-\n' >> "$R/scv/journal/.lead-ledger"
rec stop-check --session s1 --agent G1 >/dev/null
has "T23 없는 계획으로는 옮기지 않는다" "에이전트: G1" "$(cat "$R/scv/promote/$AUTO/PLAN.md")"
# 프로젝트 밖 임시 폴더의 글은 코드 수정이 아니다 — 자동 계획을 만들지 않는다
R="$(mkrepo t23c)"; loose G2 "느린 화면 측정하기"
rec edit-first --session s1 --agent G2 /tmp/scv-elsewhere/shim.ts
eq "T23 임시 폴더의 파일로는 자동 계획이 생기지 않는다" "" "$(went G2)"
rec edit-first --session s1 --agent G2 "$R/src/n.js"
eq "T23 임시 자리에 있어도 프로젝트 안의 파일이면 생긴다" "20261222-auto-G2" "$(went G2)"

# ================= T26 끝 대조가 시간 안에 못 끝나도 조용히 빠지지 않는다 =================
# 시간은 재지 않는다 — 내용을 읽는 cksum 을, 손을 놓아 줄 때까지 멈춰 있는 것으로 바꿔 "못 끝난다"를 만든다
R="$(mkrepo t26a)"; STUB="$WORK/stub"; mkdir -p "$STUB"; mkfifo "$WORK/hold"
printf '#!/bin/sh\nread x < "%s"\n' "$WORK/hold" > "$STUB/cksum"; chmod +x "$STUB/cksum"
rec snap --session s1 --agent A1
( cd "$R" && printf 'new\n' > src/a.js ); own A1 src/a.js
cp "$R/scv/journal/.record-snap/A1" "$WORK/base-before"
endhook() { jq -cn '{session_id:"s1",agent_id:"A1",last_assistant_message:"다 했다"}' | ( cd "$R" && SCV_JOURNAL_DIR=scv/journal PROMOTE_DIR=scv/promote bash "$HOOK_END" 2>/dev/null ); }
if command -v jq >/dev/null 2>&1; then
  hout="$(PATH="$STUB:$PATH" SCV_RECORD_LIMIT=1 endhook)"
  # 멈춰 있던 cksum 을 놓아 준다(읽는 쪽이 없으면 기다리지 않게 양쪽으로 연다)
  exec 9<>"$WORK/hold"; printf '\n\n\n\n\n\n\n\n' >&9; exec 9>&-
  eq "T26 넘으면 에이전트를 막지 않는다" "" "$hout"
  L="$(cat "$R/scv/journal/.lead-ledger")"
  has "T26 끝 줄이 남는다" "end${T}" "$L"
  has "T26 확인 못 함이 함께 남는다" "${T}unknown${T}" "$(grep "^unmatched" "$R/scv/journal/.lead-ledger")"
  has "T26 기록 장부에도 남는다" "unknown${T}" "$(cat "$R/scv/journal/.record-ledger")"
  has "T26 지휘 세션이 다음 턴에 안다" "확인 못 함" "$(cat "$R/scv/journal/.record-notice")"
  eq "T26 견줄 바탕은 그대로다" "$(cat "$WORK/base-before")" "$(cat "$R/scv/journal/.record-snap/A1")"
  rec snap --session s1 --agent A1
  has "T26 말을 보내 다시 끝나면 못 견준 수정까지 견준다" "빠짐: src/a.js" "$(rec stop-check --session s1 --agent A1)"
  # 제한은 훅이 시작한 때부터 센다 — 훅의 앞부분이 이미 쓴 시간은 뺀다
  R="$(mkrepo t26c)"; rec snap --session s1 --agent A1
  ( cd "$R" && printf 'new\n' > src/a.js ); own A1 src/a.js
  ( PATH="$STUB:$PATH"; export SCV_RECORD_LIMIT=90 SCV_RECORD_SPENT=89; rec stop-check --session s1 --agent A1 >/dev/null )
  exec 9<>"$WORK/hold"; printf '\n\n\n\n\n\n\n\n' >&9; exec 9>&-
  has "T26 훅이 앞에서 쓴 시간은 제한에서 뺀다" "${T}1초 안에 못 견줌" "$(grep "^unmatched" "$R/scv/journal/.lead-ledger")"
fi

# ---- 내용 합계는 저장해 두고, 바뀐 파일만 다시 읽는다
R="$(mkrepo t26b)"; mkdir -p "$STUB/log"
printf '#!/bin/sh\nfor f; do [ "$f" = -- ] || echo "$f" >> "%s/read"; done\nexec "%s" "$@"\n' "$STUB/log" "$(command -v cksum)" > "$STUB/log/cksum"; chmod +x "$STUB/log/cksum"
reads() { : > "$STUB/log/read"; ( PATH="$STUB/log:$PATH"; rec "$@" ); grep '^src/' "$STUB/log/read" | LC_ALL=C sort -u | tr '\n' ' '; }
( cd "$R" && printf 'one\n' > src/p1.png && printf 'two\n' > src/p2.png && touch -t 202001010000 src/p1.png src/p2.png )
tags="$(cd "$R" && { stat -c '%.Z' src/p1.png 2>/dev/null || stat -f '%Fc' src/p1.png; })"
# 방금 바뀐 파일은 저장하지 않으므로, 시계를 뒤로 돌린 date 로 부른다
printf '#!/bin/sh\n[ "$1" = +%%s ] && { echo 4000000000; exit 0; }\nexec "%s" "$@"\n' "$(command -v date)" > "$STUB/log/date"; chmod +x "$STUB/log/date"
eq "T26 처음에는 둘 다 읽는다" "src/p1.png src/p2.png " "$(reads snap --session s1 --agent A1)"
if [[ "$tags" == *.* ]]; then
  eq "T26 그대로인 파일은 다시 읽지 않는다" "" "$(reads snap --session s1 --agent A2)"
  ( cd "$R" && printf 'TWO\n' > src/p2.png && touch -t 202001010000 src/p2.png )
  eq "T26 크기와 고친 시각이 같아도 내용이 바뀐 파일은 다시 읽는다" "src/p2.png " "$(reads snap --session s1 --agent A3)"
  hasnt "T26 저장한 합계로 만든 모습도 다르다" "$(grep p2.png "$R/scv/journal/.record-snap/A1")" "$(cat "$R/scv/journal/.record-snap/A3")"
  # 어떤 Linux(Ubuntu 26.04)의 stat 은 1초 단위로 떨어지는 시각을 소수점 없이 적는다 — 그 모양을 내는 stat 으로 부른다
  R="$(mkrepo t26d)"; ( cd "$R" && printf 'one\n' > src/p1.png && printf 'two\n' > src/p2.png && touch -t 202001010000 src/p1.png src/p2.png )
  printf '#!/bin/sh\nout="$("%s" "$@")" || exit $?\nprintf "%%s\\n" "$out" | sed "s/\\.00*\\([:[:blank:]]\\)/\\1/g"\n' "$(command -v stat)" > "$STUB/log/stat"; chmod +x "$STUB/log/stat"
  eq "T26 소수점 없는 시각: 처음에는 둘 다 읽는다" "src/p1.png src/p2.png " "$(reads snap --session s1 --agent A1)"
  eq "T26 소수점 없는 시각: 그대로인 파일은 다시 읽지 않는다" "" "$(reads snap --session s1 --agent A2)"
  ( cd "$R" && printf 'TWO\n' > src/p2.png && touch -t 202001010000 src/p2.png )
  eq "T26 소수점 없는 시각: 내용이 바뀐 파일은 다시 읽는다" "src/p2.png " "$(reads snap --session s1 --agent A3)"
fi

# ---- 큰 기록 파일도 건너뛰지 않는다: 셸로 고친 파일의 주인을 안다
R="$(mkrepo t26c)"; TP="$WORK/agent-A1.jsonl"
rec snap --session s1 --agent A1; ( cd "$R" && printf 'big\n' > src/b.js )
printf '%s\n' '{"type":"user","message":{"content":"그림 자리"}}' '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"b1","name":"Bash","input":{"command":"printf big > src/b.js"}}]}}' > "$TP"
if command -v jq >/dev/null 2>&1; then
  has "T26 큰 기록 파일에서도 셸로 고친 것을 되돌린다" "빠짐: src/b.js" "$(SCV_RECORD_BIG=10 rec stop-check --session s1 --agent A1 --transcript "$TP")"
fi

# ---- 접수 줄은 모습을 찍기 전에 적는다: 찍기가 끊겨도 맡긴 말이 남는다
for h in launch message; do
  eq "T26 on-agent-$h.sh 는 접수 줄을 먼저 적는다" receipt "$(grep -o '"\$_scv_rec" [a-z]*\|record.sh" [a-z]*' "$CORE/template/hooks/on-agent-$h.sh" | awk '{ print $NF }' | grep -m1 'snap\|receipt')"
done

# ---- T27 · 단계의 끝을 적지 않고 끝내려 하면 한 번 묻는다(파일을 고치지 않았어도) — 대신 적지 않는다
steprepo() {  # 단계 둘이 든 계획, A1 은 2단계를 맡았다
  local d; d="$(mkrepo "$1")"
  printf -- '---\ntitle: 로그인\nstatus: testing\n---\n# 로그인\n\n## Suggested path\n\n1. 준비\n2. 고치기\n\n## 변경 이력\n\n## Links\n' > "$d/scv/promote/p-real/PLAN.md"
  ( cd "$d" && git add -A && git commit -q -m plan ); printf '%s' "$d"
}
R="$(steprepo t27)"; rec snap --session s1 --agent A1
plink progress p-real --step 2 --note "고치는 중" --agent A1 >/dev/null
was="$(cat "$R/scv/promote/p-real/PLAN.md")"
out="$(rec stop-check --session s1 --agent A1 --last "다 고쳤습니다.")"
has "T27 맡은 단계의 끝을 적으라고 되돌린다" "2단계에 끝이 적혀 있지 않다" "$out"
has "T27 기록 명령이 글에 있다" "progress p-real --step 2 --state review" "$out"
hasnt "T27 맡지 않은 단계는 묻지 않는다" "--step 1 " "$out"
eq "T27 끝을 대신 적지 않는다" "$was" "$(cat "$R/scv/promote/p-real/PLAN.md")"
eq "T27 적지 않고 바로 다시 끝내면 보내 준다(뒤에서 도는 일을 기다리는 경우)" "" "$(rec stop-check --session s1 --agent A1 --last "녹화를 기다립니다.")"
has "T27 뒤의 알림으로 깨어나 또 끝내면 다시 묻는다" "2단계에 끝이" "$(rec stop-check --session s1 --agent A1 --last "녹화까지 마쳤습니다.")"
plink progress p-real --step 2 --state review --note "고침" --agent A1 >/dev/null
eq "T27 끝을 적었으면 묻지 않는다" "" "$(rec stop-check --session s1 --agent A1 --last "다 고쳤습니다.")"
R="$(steprepo t27b)"; rec snap --session s1 --agent A1
eq "T27 못 했다고 말하며 끝나면 묻지 않는다" "" "$(rec stop-check --session s1 --agent A1 --last "도구가 없어 끝내지 못했습니다.")"
# 아직 돌고 있다 · 할 일이 남았다 · 사람의 답을 기다린다고 적은 보고는 단계의 끝이 아니다(계획 20270102-auto-a345e4)
n=0; for w in "앞의 둘을 넣었습니다. 나머지는 아직입니다." "끝 보고 아님. 앞의 것은 맞았고, 둘째를 견주는 중입니다." $'까닭을 찾았습니다.\n\n넷째 확인이 뒤에서 돌고 있습니다. 끝나면 넣고 보고를 드립니다.' \
  $'확인이 끝났습니다.\n- **다음 행동**: 오후 10:19 알림이 오면 그림을 받아 넣습니다.\n\n커밋은 하지 않았습니다.' $'답은 그대로입니다.\n\n**다음 행동:** 시험에 한 줄을 넣어도 될지 알려 주세요.' $'묶음은 사본에서 계속 돌고 있습니다. 2단계는 아직 끝나지 않았습니다.'; do
  [[ -z "$(rec stop-check --session s1 --agent A1 --last "$w")" ]] || { n=$((n + 1)); echo "  물음: $w" >&2; }
done
eq "T27 아직 안 끝났다고 적은 보고에는 묻지 않는다" 0 "$n"
has "T27 다 마친 보고(서버를 켜 둠)에는 지금처럼 묻는다" "2단계에 끝이" "$(rec stop-check --session s1 --agent A1 --last $'다 고치고 확인했습니다.\n\n시험 서버는 계속 돌고 있습니다.')"
R="$(steprepo t27c)"; rec snap --session s1 --agent A1
n=0; for i in 1 2 3 4 5 6 7 8 9 10; do [[ -z "$(rec stop-check --session s1 --agent A1 --last "했습니다.")" ]] || n=$((n + 1)); done
eq "T27 맡긴 말 하나에 3번까지만 묻는다" 3 "$n"
tick; printf 'resume\t%s\ts1\tA1\tp-real\t2\tresumed\t-\t색도 바꿔라\n' "$SCV_NOW" >> "$R/scv/journal/.lead-ledger"
has "T27 새 일을 받으면 다시 묻는다" "2단계에 끝이" "$(rec stop-check --session s1 --agent A1 --last "색도 바꿨습니다.")"

echo "통과 $pass · 실패 $failc"
[[ "$failc" -eq 0 ]]
