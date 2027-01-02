#!/usr/bin/env bash
# test-plan-ends-with-work.sh — 일이 끝나면 계획도 끝나는지 본다(계획 20270102-wookiya1364-plans-end-with-the-work).
#
# T1 만든 것이 있는데 이번 일의 기록이 없으면 끝날 때 한 번 묻는다 · T2 읽기 · 답 · 기다림 · 기록 있음 · 끊김에는 묻지 않는다
# T3 프로젝트 밖에서 한 일도 임시 계획에서 진짜 계획이 된다 · T4 다 끝난 계획은 에이전트가 끝날 때와 세션을 열 때 저절로 닫히고,
#    맡은 에이전트가 도는 동안은 닫히지 않는다 · T5 확인만 남은 계획은 "만들기 끝 · 사람 확인 전"으로 완료된다
# T6 볼 것은 한 목록에 모이고 답대로 바뀐다 · T7 본 세션의 턴 끝은 그대로다
# 모두 임시 폴더의 가짜 프로젝트로, 정해 둔 시각(SCV_NOW)으로 돈다. 훅은 진짜 훅을 부른다.
set -uo pipefail
CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PL="$CORE/scripts/plan-link.sh"
REC="$CORE/scripts/record.sh"
LEAD="$CORE/scripts/lead.sh"
HOOK_END="$CORE/template/hooks/on-agent-end.sh"
HOOK_START="$CORE/template/hooks/on-session-start.sh"
pass=0; failc=0
ok()  { echo "ok $1"; pass=$((pass + 1)); }
bad() { echo "✖ $1" >&2; failc=$((failc + 1)); }
eq()  { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 — 기대 [$2] 실제 [$3]"; fi; }
has() { if grep -qF -- "$2" <<<"$3"; then ok "$1"; else bad "$1 — [$2] 가 없다: ${3:0:300}"; fi; }
hasnt() { if grep -qF -- "$2" <<<"$3"; then bad "$1 — [$2] 가 있다"; else ok "$1"; fi; }
WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/scv-pew.XXXXXX")" && pwd -P)"; trap 'rm -rf "$WORK"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export SCV_TODAY=2026-12-22 CLAUDE_PLUGIN_ROOT="$CORE" SCV_CORE_HOME="$CORE" SCV_RECORD_LIMIT=120
unset SCV_PLAN_SETTLE SCV_RECORD_CHECK PROMOTE_DIR ARCHIVE_DIR SCV_JOURNAL_DIR SCV_DIR
cp "$CORE/tests/fixtures/model-prompting/profile.env" "$WORK/on.env" 2>/dev/null || : > "$WORK/on.env"
printf 'SCV_LEAD_AGENT_TOOL=Agent\n' >> "$WORK/on.env"
export SCV_HOST_PROFILE="$WORK/on.env"
# 닫기는 훅 뒤에서 돈다 — 시험에서는 그 끝을 기다린다(실제로는 아무도 기다리지 않는다)
export SCV_SETTLE_WAIT=1
# 이 시험을 돌리는 bash 로 훅과 스크립트도 돈다 — 이것이 없으면 /bin/bash(3.2)로 돌려도 스크립트는 PATH 의 새 bash 로 돈다
mkdir -p "$WORK/shell"; ln -s "$BASH" "$WORK/shell/bash"; PATH="$WORK/shell:$PATH"; export PATH
T=$'\t'
T0=1798000000; SCV_NOW=$T0; export SCV_NOW
tick() { SCV_NOW=$((SCV_NOW + 10)); export SCV_NOW; }

mkrepo() {  # <이름> — 빈 프로젝트 하나
  R="$WORK/$1"; mkdir -p "$R/scv/promote" "$R/scv/archive" "$R/scv/journal" "$R/src"
  ( cd "$R" && git init -q . && printf 'x\n' > src/a.js && git add -A && git commit -q -m init )
  : > "$R/scv/journal/.lead-ledger"
}
mk() {  # <계획> <상태> <단계 수> [origin]
  local i; mkdir -p "$R/scv/promote/$1"
  { printf -- '---\ntitle: %s\nslug: %s\nstatus: %s\n' "$1" "$1" "$2"; [[ -z "${4:-}" ]] || printf 'origin: %s\n' "$4"
    printf -- '---\n\n# %s\n\n## Suggested path\n\n' "$1"
    for ((i = 1; i <= $3; i++)); do printf '%d. 단계 %d\n' "$i" "$i"; done
    printf '\n## 변경 이력\n\n## Links\n'; } > "$R/scv/promote/$1/PLAN.md"
}
P() { printf '%s/scv/promote/%s/PLAN.md' "$R" "$1"; }
fm() { awk -v k="$2:" 'NR > 1 && /^---$/ { exit } $1 == k { sub("^[^:]*:[ ]*", ""); print }' "$(P "$1")"; }
st() { fm "$1" status; }
led() { printf '%s\t%s\ts1\t%s\t%s\t%s\t%s\t-\t%s\n' "$1" "$SCV_NOW" "$2" "$3" "${4:--}" "${5:--}" "${6:--}" >> "$R/scv/journal/.lead-ledger"; }
start() { tick; tick; led launch "$1" "$2" - "${3:-맡긴 일}" auto; ( cd "$R" && bash "$REC" snap --session s1 --agent "$1" ) >/dev/null 2>&1; LOG="$R/../$1.jsonl"; : > "$LOG"; }  # <에이전트> <계획> [말]
again() { tick; tick; led resume "$1" "$2" - resumed "$3"; ( cd "$R" && bash "$REC" snap --session s1 --agent "$1" ) >/dev/null 2>&1; }
plink() { tick; ( cd "$R" && bash "$PL" "$@" 2>/dev/null ); }
use() {  # <도구> <입력 JSON> — 에이전트가 도구를 불렀다
  tick; jq -cn --arg n "$1" --argjson i "$2" --argjson t "$SCV_NOW" --arg d "$R" '{type:"assistant",timestamp:($t|todate),cwd:$d,message:{content:[{type:"tool_use",id:"u\($t)",name:$n,input:$i}]}}' >> "$LOG"
}
hist() { local f; f="$(P "$1")"; awk -v l="- **2026-12-20 진행** — $2단계 $3: x" '/^## Links$/ { print l "\n" } { print }' "$f" > "$WORK/x" && cp "$WORK/x" "$f"; }
finish() {  # <에이전트> <마지막 말> — 끝 훅
  tick; ( cd "$R" && jq -cn --arg a "$1" --arg l "$2" --arg t "$LOG" '{session_id:"s1",agent_id:$a,last_assistant_message:$l,agent_transcript_path:$t}' | bash "$HOOK_END" 2>/dev/null )
}
ends() { awk -F'\t' -v a="$1" '$1 == "end" && $4 == a { n++ } END { print n + 0 }' "$R/scv/journal/.lead-ledger"; }
led_plan() { awk -F'\t' -v a="$1" '($1 == "launch" || $1 == "made") && $4 == a { p = $5 } END { print p }' "$R/scv/journal/.lead-ledger"; }
edit() { use Edit "$(jq -cn --arg f "$1" '{file_path:$f,old_string:"a",new_string:"b"}')"; }

# ---- T1 · 만든 것이 있는데 기록이 없으면 한 번 묻는다
mkrepo t1; mk p-real in_progress 3; mk 20261222-auto-aaaaaa draft 0 auto
start A1 p-real "그림 고치기"; edit "$WORK/copy/src/look.js"
out="$(finish A1 "그림을 고쳤습니다.")"
has "T1 기록이 없으면 되돌린다" '"decision":"block"' "$out"
has "T1 묻는 글에 계획 이름이 있다" "p-real" "$out"
has "T1 만든 것의 이름이 있다" "look.js" "$out"
for w in "done(" "doing(" "blocked(" "review("; do has "T1 네 답 가운데 $w" "$w" "$out"; done
eq "T1 되돌린 끝은 끝 줄이 없다" 0 "$(ends A1)"
eq "T1 두 번째는 보낸다" "" "$(finish A1 "그림을 고쳤습니다.")"
eq "T1 끝 줄이 한 줄" 1 "$(ends A1)"
eq "T1 스크립트가 적은 끝 줄은 없다" 0 "$(grep -c '단계 끝:' "$(P p-real)")"
again A1 p-real "글자도 고쳐 줘"; edit "$WORK/copy/src/look.js"
has "T1 말이 다시 가면 한 번 더 묻는다" "p-real" "$(finish A1 "글자를 고쳤습니다.")"
eq "T1 그것도 한 번뿐이다" "" "$(finish A1 "글자를 고쳤습니다.")"
start aaaaaa1 20261222-auto-aaaaaa "새 그림"; use mcp__claude-artifacts__publish_files '{"files":[{"as":"index.html","path":"/x/page.html"}]}'
out="$(finish aaaaaa1 "새 그림을 올렸습니다.")"
has "T1 자동 계획에도 묻는다(올린 화면)" "20261222-auto-aaaaaa" "$out"
has "T1 자동 계획은 제목 · 단계를 고쳐 쓰는 명령을 준다" "shape --agent aaaaaa1" "$out"
eq "T1 자동 계획도 두 번째는 보낸다" "" "$(finish aaaaaa1 "새 그림을 올렸습니다.")"
start A2 p-real "셸로 고치기"; use Bash "$(jq -cn --arg c "cd $WORK/copy && sed -i '' -e s/a/b/ page.html" '{command:$c}')"
has "T1 셸로 제자리에서 고친 것도 센다" "p-real" "$(finish A2 "고쳤습니다.")"

start A3 p-real "단계 번호를 받은 일"; sed '$d' "$R/scv/journal/.lead-ledger" > "$WORK/x"; cp "$WORK/x" "$R/scv/journal/.lead-ledger"; led launch A3 p-real 1 "단계 번호를 받은 일" auto; edit "$WORK/copy/b.js"
has "T1 단계 번호를 받은 에이전트에게는 그 단계를 묻는다" "1" "$(finish A3 "고쳤습니다.")"
eq "T1 단계를 물은 뒤의 끝은 다시 붙잡지 않는다" "" "$(finish A3 "고쳤습니다.")"
mk p-part in_progress 2; hist p-part 2 끝; start A4 p-part; edit "$WORK/copy/b.js"; out="$(finish A4 "고쳤습니다.")"
has "T1 마지막 단계가 끝난 계획도 묻는다" "p-part" "$out"; hasnt "T1 거절될 명령(단계 더하기)을 권하지 않는다" " append " "$out"
mk p-none in_progress 0; start A5 p-none; edit "$WORK/copy/b.js"; has "T1 단계가 없는 계획에는 단계를 더하라고 한다" " append " "$(finish A5 "고쳤습니다.")"
mk p-look in_progress 2; hist p-look 1 "확인 기다림"; hist p-look 2 "확인 기다림"; ( cd "$R" && bash "$PL" settle scan ) >/dev/null 2>&1; start A6 p-look; edit "$WORK/copy/b.js"
out="$(finish A6 "다른 것을 고쳤습니다.")"; has "T1 사람 확인 전인 계획에는 볼 단계를 보인다" "1. 단계 1" "$out"; has "T1 볼 단계를 끝으로 바꾸지 말라고 한다" "done 으로 바꾸지 않는다" "$out"

# ---- T2 · 물으면 안 되는 끝
mkrepo t2; mk p-real in_progress 3
quiet() { local out; out="$(finish "$2" "$3")"; eq "T2 $1: 되돌리지 않는다" "" "$out"; eq "T2 $1: 끝 줄 한 줄" 1 "$(ends "$2")"; }
start B1 p-real; use Read '{"file_path":"/x/a.js"}'; use Bash '{"command":"cat src/a.js | grep x > /dev/null 2>&1; git status"}'; quiet "읽기만 함" B1 "살펴봤습니다. 까닭은 셋입니다."
start B2 p-real; quiet "답만 함" B2 "네, 그 값이 맞습니다."
start B3 p-real; edit "$WORK/copy/b.js"; quiet "뒤의 일을 기다림" B3 "고쳤습니다. 나란히 측정 중입니다."
start B3b p-real; edit "$WORK/copy/b.js"; quiet "끝나면 이어서 한다는 말" B3b "측정이 끝나는 대로 붙일 것을 고르겠음."
start B3c p-real; edit "$WORK/copy/b.js"; quiet "중간 보고" B3c "끝 보고 아님, 중간 상태입니다. 둘을 고쳤습니다."
start B4 p-real; edit "$WORK/copy/b.js"; plink progress p-real --step 2 --state done --note "고침" --agent B4 >/dev/null; quiet "이번 일의 기록이 있음" B4 "고쳤습니다."
start B5 p-real; edit "$WORK/copy/b.js"; quiet "마지막 말이 없음" B5 ""
start B6 p-real; edit "$R/scv/promote/p-real/PLAN.md"; quiet "계획 글만 고침" B6 "계획을 다듬었습니다."
start B7 p-real; use Bash '{"command":"cd /x; cat >> notes.md <<E\n- 값 하나를 바로잡음\nE"}'; quiet "기록 글에 한 줄 덧붙임" B7 "앞 보고의 값을 바로잡았습니다."
start B10 p-real; edit "$WORK/copy/b.js"; use Bash '{"command":"bash /x/scripts/plan-link.sh exempt --kind small --why \"글자 하나\""}'; quiet "작은 일이라고 적음" B10 "글자 하나를 고쳤습니다."
mk p-shut archived 1; start B8 p-shut; edit "$WORK/copy/b.js"; quiet "치워 둔 계획" B8 "고쳤습니다."
mk p-done done 1; hist p-done 1 끝; start B11 p-done; edit "$WORK/copy/b.js"; out="$(finish B11 "이어서 시킨 것을 고쳤습니다.")"
has "T2 완료된 계획에 이어서 시킨 일은 기록을 묻는다" "p-done" "$out"; hasnt "T2 끝난 계획에는 단계를 더하라고 하지 않는다" " append " "$out"
mk 20261222-auto-B12 done 0 auto; sed 's/^## Links$/- **2026-12-20 완료** — 사람이 확인해 완료로 넘김\n\n## Links/' "$(P 20261222-auto-B12)" > "$WORK/x" && cp "$WORK/x" "$(P 20261222-auto-B12)"
start B12 20261222-auto-B12; edit "$WORK/copy/b.js"; quiet "사람이 확인해 닫은 자동 계획" B12 "고쳤습니다."
start B9 p-real; edit "$WORK/copy/b.js"; out="$(SCV_RECORD_CHECK=off finish B9 "고쳤습니다.")"; eq "T2 끝 대조를 끄면 묻지 않는다" "" "$out"

start B13 p-real; edit "$WORK/copy/b.js"; edit "$WORK/copy/c.js"; use Bash '{"command":"bash /x/scripts/plan-link.sh exempt --kind small --why \"설계 글 한 줄\""}'
has "T2 여럿을 고치고 작은 일이라고만 적었으면 묻는다" "p-real" "$(finish B13 "둘을 고쳤습니다.")"
start B17 p-real; edit "$WORK/copy/b.js"; use Bash '{"command":"bash /x/scripts/plan-link.sh exempt --kind small --why \"설계 글에 적음\""}'
has "T2 글에 적었다는 작은 일이 코드 고침을 덮지 않는다" "p-real" "$(finish B17 "고쳤습니다.")"
start B18 p-real; edit "$WORK/copy/b.js"
has "T2 다른 에이전트가 하는 중인 것은 내 일이 아니다" "p-real" "$(finish B18 $'고쳤습니다.\n- 시험을 통과했습니다.\n- other-agent가 다시 측정하는 중입니다.\n\n다 넣었습니다. 지금 돌고 있는 시험은 없고, 본 폴더는 그대로입니다.')"
# 미뤄 둔 물음은 말이 다시 가도 남는다
start B14 p-real; edit "$WORK/copy/late.js"; finish B14 "고쳤습니다. 시험이 지금 돌고 있습니다." >/dev/null; again B14 p-real "어떻게 됐어?"
has "T2 하는 중이라 미룬 물음은 다음 말의 끝에 나온다" "late.js" "$(finish B14 "시험을 모두 통과했습니다.")"
start B15 p-real; edit "$WORK/copy/b.js"; finish B15 "고쳤습니다. 시험이 지금 돌고 있습니다." >/dev/null; plink progress p-real --step 2 --state done --note "고침" --agent B15 >/dev/null; again B15 p-real "어떻게 됐어?"
quiet2="$(finish B15 "시험을 모두 통과했습니다.")"; eq "T2 그 사이 기록했으면 묻지 않는다" "" "$quiet2"
again B15 p-real "새 일이야"; edit "$WORK/copy/new15.js"
has "T2 미룬 일을 적은 뒤의 새 일은 따로 묻는다" "new15.js" "$(finish B15 "새 일을 고쳤습니다.")"
# 끝 대조가 시간을 넘기면: 말없이 빠지지 않고 지휘 세션에 알리고, 다음 끝에 묻는다
mkdir -p "$WORK/slow"; printf '#!/bin/sh\nsleep 3\nexec git.real "$@"\n' > "$WORK/slow/git"; chmod +x "$WORK/slow/git"
start B16 p-real; edit "$WORK/copy/slow.js"; out="$(PATH="$WORK/slow:$PATH" SCV_RECORD_LIMIT=1 finish B16 "고쳤습니다.")"
eq "T2 시간을 넘긴 끝은 붙잡지 않는다" "" "$out"; has "T2 넘긴 것을 지휘 세션에 알린다" "B16" "$(cat "$R/scv/journal/.record-notice" 2>/dev/null)"
has "T2 빠진 기록을 적는 길도 알린다" "plan-link.sh progress" "$(cat "$R/scv/journal/.record-notice" 2>/dev/null)"
# 그 에이전트를 다시 부르지 않고 세션을 새로 열어도, 첫 말에 알림이 실린다
has "T2 새로 연 세션의 첫 말에도 알림이 실린다" "B16" "$(cp "$R/scv/journal/.record-notice" "$WORK/keep-notice"; cd "$R" && SCV_NOW="${SCV_NOW:-}" bash "$CORE/scripts/lead.sh" turn --session brand-new 2>&1)"
cp "$WORK/keep-notice" "$R/scv/journal/.record-notice"
again B16 p-real "하나 더 알려 줘"; out="$(finish B16 "알려 드립니다. 값은 셋입니다.")"
has "T2 시간을 넘겨 못 물은 일은 다음 끝에 묻는다" "slow.js" "$out"; eq "T2 그것도 한 번뿐이다" "" "$(finish B16 "알려 드립니다.")"

# 이미 기록한 일의 끝이 시간을 넘겨도, 그 기록이 다음 일의 기록으로 세어지지 않는다
start B19 p-real; edit "$WORK/copy/s19.js"; tick; plink progress p-real --step 2 --state done --note "고침" --agent B19 >/dev/null
PATH="$WORK/slow:$PATH" SCV_RECORD_LIMIT=1 finish B19 "고쳤습니다." >/dev/null
again B19 p-real "새 일이야"; edit "$WORK/copy/new19.js"
has "T2 기록하고 시간을 넘긴 뒤의 새 일도 묻는다" "new19.js" "$(finish B19 "새 일을 고쳤습니다.")"

# ---- T3 · 프로젝트 밖에서 한 일도 진짜 계획이 된다
mkrepo t3; mk login-page in_progress 2
sed 's/^# login-page$/# 로그인 화면 login.js 를 고친다/' "$(P login-page)" > "$WORK/x" && cp "$WORK/x" "$(P login-page)"
start C1 temp-20261222-1 "로그인 화면 고치기"; edit "$WORK/copy/src/login.js"; out="$(finish C1 "로그인 화면을 고쳤습니다.")"
eq "T3 사본에서 고친 일은 이름이 맞는 계획에 붙는다" login-page "$(led_plan C1)"
has "T3 붙은 계획의 기록을 묻는다" "login-page" "$out"
start C2 temp-20261222-1 "지도 새로 그리기"; edit "$WORK/other-repo/map.ts"; out="$(finish C2 "지도를 새로 그렸습니다.")"
eq "T3 다른 저장소의 일은 새 계획이 된다" 20261222-auto-C2 "$(led_plan C2)"
has "T3 새 계획을 다듬으라고 한다" "shape --agent C2" "$out"
( cd "$R" && bash "$REC" shape --agent C2 20261222-auto-C2 --title "지도 새로 그리기" --goal "새 지도" --step "done|지도를 그림" --step "doing|색을 고름" ) >/dev/null 2>&1
eq "T3 제목 · 목표 · 단계를 적으면 in_progress 다" in_progress "$(st 20261222-auto-C2)"
mk C2-own in_progress 1; tick; led made C2 C2-own; edit "$WORK/other-repo/map.ts"; finish C2 "이어서 고쳤습니다." >/dev/null
eq "T3 에이전트가 자기 계획을 만들면 앞의 자동 계획은 옮긴 것으로 닫힌다" superseded "$(st 20261222-auto-C2)"
start C3 temp-20261222-1 "화면 올리기"; use Artifact '{"file_path":"/x/page.html"}'; finish C3 "화면을 올렸습니다." >/dev/null
eq "T3 올린 화면도 새 계획이 된다" 20261222-auto-C3 "$(led_plan C3)"
start C7 temp-20261222-1 "올린 화면 살펴보기"; use Artifact '{"action":"list"}'; use Artifact '{"action":"read","url":"https://x/y"}'; out="$(finish C7 "세 개가 올라가 있습니다.")"
eq "T3 올린 화면을 보기만 한 일도 임시 그대로다" "temp-20261222-1|" "$(led_plan C7)|$out"
start C4 temp-20261222-1 "까닭 찾기"; use Bash '{"command":"grep -n x src/a.js"}'; out="$(finish C4 "까닭을 찾았습니다.")"
eq "T3 읽기만 한 일은 임시 그대로다" "temp-20261222-1|" "$(led_plan C4)|$out"
start C5 temp-20261222-1 "수 세기"; use Write '{"file_path":"/tmp/scv-x/count.py","content":"1"}'; out="$(finish C5 "모두 셋입니다.")"
eq "T3 임시 폴더에 세는 글 하나를 쓴 조사도 임시 그대로다" "temp-20261222-1|" "$(led_plan C5)|$out"
start C6 temp-20261222-1 "둘 측정하기"; edit "$WORK/copy/m.js"; out="$(finish C6 "고쳤고 지금 측정하고 있습니다.")"
eq "T3 하는 중이라는 끝은 계획만 만들고 묻지 않는다" "20261222-auto-C6|" "$(led_plan C6)|$out"
eq "T3 조사는 새 계획을 만들지 않았다" 3 "$(find "$R/scv/promote" -name '*-auto-*' -type d | wc -l | tr -d ' ')"

# ---- T4 · 다 끝난 계획은 저절로 닫힌다
fill() {  # 단계가 모두 끝인 계획 둘, 닫으면 안 되는 계획 넷
  mk d1 in_progress 2; mk d2 planned 1; mk o1 in_progress 2; mk o2 in_progress 1; mk o3 paused 1; mk o4 in_progress 2
  hist d1 1 끝; hist d1 2 끝; hist d2 1 끝; hist o1 1 끝; hist o2 1 막힘; hist o3 1 끝; hist o4 1 시작; hist o4 2 끝
}
opens() { cat "$(P o1)" "$(P o2)" "$(P o3)" "$(P o4)" | cksum; }
mkrepo t4; fill; was="$(opens)"
start D1 p-none; finish D1 "살펴봤습니다." >/dev/null
eq "T4 에이전트가 끝나면 다 끝난 계획 둘이 닫힌다" "done done" "$(st d1) $(st d2)"
eq "T4 할 일이 남은 · 막힌 · 보류한 · 끝 기록이 빠진 계획은 한 글자도 안 바뀐다" "$was" "$(opens)"
mkrepo t4b; fill; was="$(opens)"
( cd "$R" && printf '{"session_id":"s1","source":"startup"}' | bash "$HOOK_START" ) >/dev/null 2>&1
eq "T4 세션을 열어도 닫힌다" "done done" "$(st d1) $(st d2)"
eq "T4 세션을 열어도 나머지 넷은 그대로다" "$was" "$(opens)"
eq "T4 보관은 하지 않는다" 0 "$(find "$R/scv/archive" -name PLAN.md | wc -l | tr -d ' ')"
mkrepo t4c; fill; start D2 p-none; SCV_PLAN_SETTLE=off finish D2 "살펴봤습니다." >/dev/null
( cd "$R" && printf '{"session_id":"s1","source":"startup"}' | SCV_PLAN_SETTLE=off bash "$HOOK_START" ) >/dev/null 2>&1
eq "T4 꺼 두면 하나도 바꾸지 않는다" "in_progress planned" "$(st d1) $(st d2)"

# 맡은 에이전트가 도는 계획은 그 에이전트가 끝날 때까지 닫지 않는다
mkrepo t4d; mk run1 in_progress 2; mk run2 draft 2 auto
start E1 run1; plink progress run1 --step 1 --state done --note "고침" --agent E1 >/dev/null
out="$(plink progress run1 --step 2 --state done --note "고침" --agent E1)"
eq "T4 모든 단계가 끝이어도 맡은 에이전트가 돌면 열려 있다" in_progress "$(st run1)"
has "T4 나중에 닫는다고 알린다" "SETTLE_LATER: run1" "$out"
( cd "$R" && bash "$PL" settle scan ) >/dev/null 2>&1; eq "T4 훑어도 열려 있다" in_progress "$(st run1)"
plink progress run1 --step 1 --state doing --note "확인에서 다르다고 해 다시" --agent E1 >/dev/null; plink progress run1 --step 1 --state done --note "바로잡음" --agent E1 >/dev/null
eq "T4 그동안 더 고친 기록도 적힌다" 1 "$(grep -c '바로잡음' "$(P run1)")"
finish E1 "다 고쳤습니다." >/dev/null
eq "T4 그 에이전트가 끝나면 닫힌다" done "$(st run1)"
start E2 run2; plink progress run2 --step 1 --state done --note "a" --agent E2 >/dev/null; plink progress run2 --step 2 --state done --note "b" --agent E2 >/dev/null
was="$(st run2)"; finish E2 "다 고쳤습니다." >/dev/null
eq "T4 자동 계획도 같다" "draft done" "$was $(st run2)"
mk run3 in_progress 1; start E3 run3; plink progress run3 --step 1 --state done --note "a" --agent E3 >/dev/null; finish E3 "고쳤습니다. 시험이 뒤에서 돌고 있습니다." >/dev/null
eq "T4 뒤에서 도는 일을 기다리는 끝은 아직 도는 것이다" in_progress "$(st run3)"
finish E3 "시험도 모두 통과했습니다." >/dev/null; eq "T4 정말 끝나면 닫힌다" done "$(st run3)"
mk run4 in_progress 1; start E4 run4; SCV_NOW=$((SCV_NOW + 90000)); plink progress run4 --step 1 --state done --note "본 세션이 적음" >/dev/null
eq "T4 하루 넘게 소식이 없는 에이전트는 붙잡지 않는다" done "$(st run4)"
mk run6 in_progress 1; tick; led launch hand-name run6 1 "맡긴 일" -; start E6 run6; sed '$d' "$R/scv/journal/.lead-ledger" > "$WORK/x"; cp "$WORK/x" "$R/scv/journal/.lead-ledger"; led launch E6 run6 1 "맡긴 일" auto
plink progress run6 --step 1 --state done --note "a" --agent E6 >/dev/null; finish E6 "고쳤습니다." >/dev/null
eq "T4 한 에이전트가 이름 둘로 적혀 있어도 끝나면 닫힌다" done "$(st run6)"
mk run5 in_progress 1; plink progress run5 --step 1 --state done --note "본 세션이 적음" >/dev/null
eq "T4 맡은 에이전트가 없으면 지금처럼 바로 닫힌다" done "$(st run5)"

# ---- T5 · 확인만 남은 계획은 "만들기 끝 · 사람 확인 전"으로 완료된다
mkrepo t5; mk w1 in_progress 3
plink progress w1 --step 1 --state done --note "끝" >/dev/null; plink progress w1 --step 2 --state review --note "밝은 화면의 단추 색" >/dev/null
out="$(plink progress w1 --step 3 --state review --note "소리 크기")"
eq "T5 상태는 done, 볼 단계는 2,3" "done|2,3" "$(st w1)|$(fm w1 look)"
has "T5 이력에 사실대로 적는다" "- **2026-12-22 완료** — 만들기 끝 · 사람 확인 전(2,3단계)" "$(<"$(P w1)")"
has "T5 결과 줄도 사람 확인 전이라고 말한다" "사람 확인 전" "$out"
hasnt "T5 사람이 확인했다고 적지 않는다" "사람이 확인" "$(<"$(P w1)")"
has "T5 볼 것은 그대로 남는다" "3단계 확인 기다림: 소리 크기" "$(<"$(P w1)")"
was="$(cksum < "$(P w1)")"; ( cd "$R" && bash "$PL" settle scan; bash "$PL" settle scan ) >/dev/null 2>&1
eq "T5 두 번 더 훑어도 글이 늘지 않는다" "$was" "$(cksum < "$(P w1)")"
mk w2 in_progress 3; plink progress w2 --step 1 --state doing --note "시작" >/dev/null; plink progress w2 --step 3 --state done --note "끝" >/dev/null; plink progress w2 --step 2 --state review --note "볼 것" >/dev/null
eq "T5 끝 기록이 빠진 단계가 있으면 완료로 보내지 않는다" "in_progress|" "$(st w2)|$(fm w2 look)"
mk w3 in_progress 2; plink progress w3 --step 1 --state review --note "x" >/dev/null
eq "T5 할 일이 남았으면 그대로다" "in_progress|" "$(st w3)|$(fm w3 look)"

# ---- T6 · 볼 것은 한 목록에 모이고, 답대로 바뀐다
mkrepo t6; for n in l1 l2 l3 l4 l5; do mk $n in_progress 2; plink progress $n --step 1 --state review --note "색" >/dev/null; plink progress $n --step 2 --state review --note "소리" >/dev/null; done
note="$( cd "$R" && bash "$PL" settle note 2>/dev/null )"
has "T6 확인할 계획이 모두 5개라고 말한다" "5개" "$note"
eq "T6 네 개만 이름을 댄다" 4 "$(grep -c '^  - l[1-5] ' <<<"$note")"
has "T6 나머지는 수로 말한다" "그 밖에 1개" "$note"
out="$(plink settle accept l1)"
eq "T6 맞다 → 단계가 끝이고 look 이 없다" "done||2" "$(st l1)|$(fm l1 look)|$(grep -c '단계 끝: 사람이 확인함' "$(P l1)")"
has "T6 맞다의 결과를 말한다" "SETTLED: l1" "$out"
plink progress l2 --step 2 --state doing --note "소리를 줄인다" >/dev/null
eq "T6 고칠 것 → 계획이 다시 열린다" "in_progress|" "$(st l2)|$(fm l2 look)"
eq "T6 고칠 단계만 시작이고 다른 단계는 그대로다" "1단계 확인 기다림|2단계 시작" "$(grep -o '1단계 [^:]*' "$(P l2)" | tail -n 1)|$(grep -o '진행\*\* — 2단계 [^:]*' "$(P l2)" | tail -n 1 | sed 's/.* — //')"
plink progress l2 --step 2 --state review --note "줄인 소리" >/dev/null
eq "T6 다시 끝나면 볼 단계가 새로 적힌다" "done|1,2" "$(st l2)|$(fm l2 look)"
plink progress l3 --step 1 --state done --note "사람이 봄" >/dev/null
eq "T6 한 단계만 끝으로 적으면 남은 단계만 본다" "done|2" "$(st l3)|$(fm l3 look)"
plink append l4 --after 2 --step "그림을 붙인다" --why "남은 일" >/dev/null
eq "T6 단계를 더하면 다시 열리고 look 이 사라진다" "in_progress|" "$(st l4)|$(fm l4 look)"
note="$( cd "$R" && bash "$PL" settle note 2>/dev/null )"; has "T6 답한 계획은 목록에서 빠진다" "3개" "$note"
mk x1 in_progress 1; start F1 x1; plink progress x1 --step 1 --state review --note "색" --agent F1 >/dev/null; was="$(st x1)"
finish F1 "만들었습니다. 봐 주실 것은 색입니다." >/dev/null
eq "T6 확인 전 완료도 맡은 에이전트가 끝난 뒤에 된다" "in_progress done|1" "$was $(st x1)|$(fm x1 look)"

# ---- T7 · 본 세션의 턴 끝은 이 계획의 까닭으로 붙잡지 않는다
if grep -qE 'end-ask|scv_pr_end_|scv_pr_made' "$CORE/scripts/turn-check.sh" "$CORE"/template/hooks/on-stop*.sh 2>/dev/null; then bad "T7 본 세션의 턴 끝 검사가 새 물음을 부른다"; else ok "T7 본 세션의 턴 끝 검사는 새 물음을 부르지 않는다"; fi
mkrepo t7; mk p-real in_progress 2; LOG="$WORK/none.jsonl"; : > "$LOG"; edit "$WORK/copy/m.js"
eq "T7 지휘 장부에 없는 이름(본 세션)의 끝에는 묻지 않는다" "" "$(finish main "고쳤습니다.")"

echo "---- 통과 $pass · 실패 $failc"
[[ "$failc" == 0 ]]
