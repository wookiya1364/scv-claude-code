#!/usr/bin/env bash
# test-power.sh — 이 프로젝트에서 SCV 를 켜고 끄는 스위치(scripts/power.sh · lib/power.sh · 훅들의 첫 줄).
#
# 사용자 결정(2026-12-25): 기본은 켬. 끄면 SCV 가 저절로 하는 일(규칙 글 · 검사 · 기록)이 모두 쉬고, 이 프로젝트에서만 꺼진다.
# W1 값을 보고 바꾼다 — 이 컴퓨터에만 있고 커밋되지 않는다 · W2 끈 뒤 첫 말과 대화 압축에만 한 줄, 나머지는 0줄 · W3 검사와 기록이 쉬고
# 다른 프로젝트는 그대로다 · W4 턴 도중에 끄면 그 턴은 붙잡히지 않는다 · W5 턴 도중에 켜면 다음 말부터 · W6 다시 켠 뒤 첫 말은 규칙 전문이고
# 꺼져 있던 동안 바뀐 파일로 막지 않는다 · W7 에이전트도 같다 · W8 사람이 부른 명령은 돌고 꺼져 있다고 한 줄로 알린다 ·
# W9 에이전트는 끄지 못한다 · W10 켜 둔 때 훅은 입력을 읽지도 프로그램을 띄우지도 않는다.
set -uo pipefail
CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOKS="$CORE/template/hooks"; POWER="$CORE/scripts/power.sh"; LIB="$CORE/scripts/lib/power.sh"
command -v jq >/dev/null 2>&1 || { echo "jq 없음 — 이 검사는 jq 가 필요하다" >&2; exit 1; }
PASS=0; FAIL=0
ok()    { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail()  { echo "  ✖ FAIL: $1"; FAIL=$((FAIL + 1)); }
eq()    { if [[ "$2" == "$3" ]]; then ok "$1"; else fail "$1 — 기대 [$3] 실제 [$2]"; fi; }
has()   { if [[ "$3" == *"$2"* ]]; then ok "$1"; else fail "$1 — [$2] 가 없다: [${3:0:200}]"; fi; }
hasnt() { if [[ "$3" == *"$2"* ]]; then fail "$1 — [$2] 가 있다"; else ok "$1"; fi; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-power.XXXXXX")"; WORK="$(cd "$WORK" && pwd -P)"
trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export CLAUDE_PLUGIN_ROOT="$CORE" SCV_GUARD_STATE="$WORK/gstate" SCV_TODAY=2026-12-25 SCV_RECORD_LIMIT=120
unset SCV_POWER_TOLD SCV_DIR SCV_JOURNAL_DIR 2>/dev/null || true
{ cat "$CORE/tests/fixtures/model-prompting/profile.env"; printf 'SCV_AUTO_PROMPT_TAGS=task-notification\nSCV_LEAD_AGENT_TOOL=Agent\n'; } > "$WORK/profile.env"
export SCV_HOST_PROFILE="$WORK/profile.env"

new_repo() {  # <이름> → 저장소 경로 — 계획 하나(p-real), 일과 상관없는 검사는 끈 설정
  local r="$WORK/$1"; mkdir -p "$r/scv/journal" "$r/scv/promote/p-real" "$r/src/a"
  jq -n '{SCV_LANG:"korean", SCV_ANSWER_LINT:"off", SCV_FINISH_REPORT:"off", SCV_SHOW_REAL:"off", SCV_GEAR_DETECT:"off", SCV_CATALOG_SOURCE:"off"}' > "$r/scv/scv_settings.json"
  printf -- '---\ntitle: 로그인 화면\nstatus: in_progress\n---\n# 로그인 화면\n\n## 변경 이력\n\n## Links\n' > "$r/scv/promote/p-real/PLAN.md"
  printf 'scv/journal/\nscv/conversations/\n' > "$r/.gitignore"
  printf 'x\n' > "$r/src/a.js"; printf 'y\n' > "$r/src/b.js"
  (cd "$r" && git init -q . && git add -A && git commit -q -m init) >/dev/null 2>&1
  printf '%s' "$r"
}
met()    { mkdir -p "$1/scv/journal/.help-turns/$2"; }   # 켜진 채로 SCV 의 글을 받은 적이 있는 세션 — W2 가 진짜 훅이 이 자리를 만드는 것을 본다
ledger() { printf 'launch\t100\t%s\t%s\tp-real\t%s\t로그인 화면 고치기\t-\tauto\n' "$2" "$3" "${3//[!0-9]/}" >> "$1/scv/journal/.lead-ledger"; }   # 단계는 이름의 숫자다 — 같은 단계로 띄우면 장부가 한 에이전트로 묶는다
hook() {  # <폴더> <훅> <입력> → 출력
  (cd "$1" && printf '%s' "$3" | bash "$HOOKS/$2.sh" 2>/dev/null)
}
say()   { hook "$1" on-user-prompt "$(jq -cn --arg s "$2" --arg p "$3" '{session_id:$s,hook_event_name:"UserPromptSubmit",prompt:$p}')"; }
start() { hook "$1" on-session-start "$(jq -cn --arg s "$2" --arg k "$3" '{session_id:$s,hook_event_name:"SessionStart",source:$k}')"; }
stop() {  # <폴더> <세션> <사용자 글> <답>
  local t="$WORK/$2.jsonl"
  jq -cn --arg t "$3" '{type:"user",message:{content:$t}}' >> "$t"
  jq -cn --arg t "$4" '{type:"assistant",message:{content:[{type:"text",text:$t}]}}' >> "$t"
  hook "$1" on-stop "$(jq -cn --arg s "$2" --arg p "$t" --arg a "$4" '{session_id:$s,transcript_path:$p,last_assistant_message:$a,stop_hook_active:false}')"
}
guard() {  # <폴더> <방식> <세션> <에이전트 | 빈 글> <도구> <도구 입력> → 막는 글(안 막으면 빈 글)
  (cd "$1" && jq -cn --arg s "$3" --arg a "$4" --arg t "$5" --argjson i "$6" --arg c "$1" \
     '{session_id:$s,cwd:$c,tool_name:$t,tool_input:$i} + (if $a == "" then {} else {agent_id:$a} end)' \
     | SCV_GUARD_SCRIPTS="$CORE/scripts" SCV_GUARD_MODE="$2" bash "$HOOKS/guard.sh" 2>/dev/null)
}
shell_in() { jq -cn --arg c "$1" '{command:$c}'; }
write_in() { jq -cn --arg f "$1" --arg c "$2" '{file_path:$f,content:$c}'; }
bytes() { printf '%s' "$1" | LC_ALL=C wc -c | tr -d '[:space:]'; }
lines() { printf '%s\n' "$1" | grep -c . || true; }
tree()  { (cd "$1" && find scv -type f | LC_ALL=C sort | tr '\n' '\0' | xargs -0 cksum | cksum); }
power() { (cd "$1" && shift && bash "$POWER" "$@" 2>/dev/null); }
PUSH="$(shell_in 'git push origin main')"

echo "W1 값을 보고 바꾼다"
R="$(new_repo w1)"; F="$R/.git/scv-off/scv"
eq "처음에는 켜져 있다" "$(power "$R")" "SCV: on"$'\n'"SCV_FILE: $F"
eq "끈 뒤의 답" "$(power "$R" off)" "SCV: off"$'\n'"SCV_FILE: $F"
[[ -e "$F" ]] && ok "끄면 그 파일이 있다" || fail "끄면 그 파일이 있다 — 없다"
eq "커밋될 변화는 없다" "$(cd "$R" && git status --porcelain)" ""
eq "아래 폴더에서 봐도 같다" "$(power "$R/src/a")" "SCV: off"$'\n'"SCV_FILE: $F"
eq "다른 폴더에서 --project-dir 를 앞에 두고" "$(power "$WORK" --project-dir "$R" on | head -n 1)" "SCV: on"
eq "다른 폴더에서 --project-dir 를 뒤에 두고" "$(power "$WORK" off --project-dir "$R" | head -n 1)" "SCV: off"
(cd "$R" && git worktree add -q "$WORK/w1-tree" -b side) >/dev/null 2>&1
eq "같은 저장소의 다른 작업 폴더도 꺼져 있다" "$(power "$WORK/w1-tree" | head -n 1)" "SCV: off"
R2="$(new_repo w1b)"
eq "다른 저장소는 켜져 있다" "$(power "$R2" | head -n 1)" "SCV: on"
mkdir -p "$R/FE/scv/promote"
eq "한 저장소의 다른 scv 는 따로다" "$(power "$R/FE")" "SCV: on"$'\n'"SCV_FILE: $R/.git/scv-off/FE+scv"
touch -t 202001010000 "$F@gone"   # 오래전에 끝난 대화의 표시 — 켤 때 함께 치운다
eq "켠 뒤의 답" "$(power "$R" on)" "SCV: on"$'\n'"SCV_FILE: $F"
[[ ! -e "$R/.git/scv-off" ]] && ok "켜면 남는 것이 없다" || fail "켜면 남는 것이 없다 — 폴더가 남았다"
N="$WORK/nogit"; mkdir -p "$N/scv/promote"
eq "git 이 없으면 저널 폴더에 둔다" "$(power "$N" off)" "SCV: off"$'\n'"SCV_FILE: $N/scv/journal/.help-scv-off/scv"
power "$R" maybe >/dev/null; eq "모르는 말의 끝 값" "$?" "2"
power "$WORK" >/dev/null; eq "SCV 가 없는 폴더의 끝 값" "$?" "1"
if [[ "$(id -u)" != 0 ]]; then
  chmod a-w "$R/.git"; OUT="$(power "$R" off)"; RC=$?; chmod u+w "$R/.git"
  eq "쓸 수 없으면 끝 값 1, 값은 그대로" "$RC $(head -n 1 <<<"$OUT")" "1 SCV: on"
fi

echo "W2 끈 뒤 첫 말과 대화 압축에만 한 줄"
R="$(new_repo w2)"
ON="$(say "$R" s1 "환불 버튼을 고쳐 줘")"; has "켜 둔 대화의 첫 말에는 규칙 전문" "[SCV plain language]" "$ON"
SHORT="$(say "$R" s1 "다음 일을 해 줘")"; hasnt "켜 둔 대화의 둘째 말에는 전문이 없다" "[SCV plain language]" "$SHORT"
power "$R" off >/dev/null
OFF="$(say "$R" s1 "다음 일을 해 줘")"
eq "끈 뒤 첫 말의 줄 수" "$(lines "$OFF")" "1"
eq "그 줄의 머리" "${OFF:0:5}" "[SCV]"
has "앞의 안내를 거둔다" "따르지 않는다" "$OFF"
has "사용자의 말과 지침 파일은 그대로 따른다" "CLAUDE.md" "$OFF"
has "사용자가 직접 한 말도" "사용자가 직접 한 말" "$OFF"
BEFORE="$(tree "$R")"
touch -t 202001010000 "$R/.git/scv-off/scv@s1"
eq "그다음 말은 0바이트" "$(bytes "$(say "$R" s1 "또 하나 해 줘")")" "0"
eq "말마다 그 대화의 표시를 새로 적는다 — 오래 꺼 둔 대화의 표시를 낡은 것으로 치우지 않게" "$(find "$R/.git/scv-off" -name '*@s1' -mtime -2 | grep -c . || true)" "1"
eq "턴 끝도 0바이트" "$(bytes "$(stop "$R" s1 "또 하나 해 줘" "했음")")" "0"
eq "다시 연 대화도 0바이트" "$(bytes "$(start "$R" s1 resume)")" "0"
eq "비운 대화도 0바이트" "$(bytes "$(start "$R" s2 clear)$(say "$R" s2 "처음 말")")" "0"
eq "끈 채로 연 대화의 압축도 0바이트" "$(bytes "$(start "$R" s2 compact)")" "0"
eq "켜진 적이 있는 대화의 압축에는 같은 한 줄" "$(start "$R" s1 compact)" "$OFF"
eq "쉬는 동안 scv/ 의 파일은 하나도 바뀌지 않는다" "$(tree "$R")" "$BEFORE"
power "$R" on >/dev/null
OPEN="$(start "$R" s3 clear)"; has "켜 둔 채 비우면 되찾기 글이 실린다" "[SCV" "$OPEN"
power "$R" off >/dev/null
eq "비운 뒤 끄고 한 첫 말에도 한 줄" "$(say "$R" s3 "처음 말")" "$OFF"

echo "W6 다시 켠 뒤 첫 말"
power "$R" on >/dev/null
BACK="$(say "$R" s1 "이어서 해 줘")"
has "첫 줄이 앞의 말을 거둔다" "다시 켰다" "$(head -n 1 <<<"$BACK")"
has "규칙은 전문으로 실린다" "[SCV plain language]" "$BACK"
FRESH="$(say "$R" s2 "이어서 해 줘")"
hasnt "켜진 적이 없던 대화에는 거두는 줄이 없다" "다시 켰다" "$FRESH"
has "그 대화도 규칙은 전문이다" "[SCV plain language]" "$FRESH"

echo "W3 검사도 쉰다"
R="$(new_repo w3)"; ledger "$R" g1 A1; O="$(new_repo w3b)"; ledger "$O" g2 A2; met "$R" g1
has "켜 두면 에이전트의 푸시를 막는다" '"deny"' "$(guard "$R" gate-bash g1 A1 Bash "$PUSH")"
has "켜 두면 계획 없는 쓰기를 막는다" '"deny"' "$(guard "$R" gate-write g1 "" Write "$(write_in "$R/src/n.js" "1")")"
power "$R" off >/dev/null; say "$R" g1 "이어서 해 줘" >/dev/null
eq "끄면 에이전트의 푸시를 막지 않는다" "$(guard "$R" gate-bash g1 A1 Bash "$PUSH")" ""
eq "끄면 쓰기를 막지 않는다" "$(guard "$R" gate-write g1 "" Write "$(write_in "$R/src/n.js" "1")")" ""
eq "끄면 도구 부름을 막지 않는다" "$(guard "$R" gate-any g1 "" Bash "$(shell_in 'while ! test -e x; do sleep 30; done')")" ""
eq "SCV 가 모르는 세션도 막지 않는다" "$(guard "$R" gate-bash other A9 Bash "$PUSH")" ""
has "다른 프로젝트는 그대로 막는다" '"deny"' "$(guard "$O" gate-bash g2 A2 Bash "$PUSH")"

echo "W4 턴 도중에 끄면"
R="$(new_repo w4)"; ledger "$R" m1 A1
edit() {  # <세션> <파일> — 쓰기 도구가 하는 일: 가드를 지나고 파일이 바뀐다
  SCV_GUARD_RULE_B=off guard "$R" gate-write "$1" "" Write "$(write_in "$R/$2" "$1")" >/dev/null; printf '%s\n' "$1" > "$R/$2"
}
say "$R" m0 "에이 파일을 고쳐 줘" >/dev/null; edit m0 src/a.js
has "켜 두면 계획 기록이 없는 턴의 끝을 붙잡는다" '"block"' "$(stop "$R" m0 "에이 파일을 고쳐 줘" "고쳤음")"
say "$R" m1 "비 파일을 고쳐 줘" >/dev/null; edit m1 src/b.js
SCV_GUARD_RULE_B=off guard "$R" gate-bash m1 "" Bash "$(shell_in 'ls src')" >/dev/null
power "$R" off >/dev/null
has "그 턴에서는 아직 켜진 때의 검사가 돈다" '"deny"' "$(guard "$R" gate-bash m1 A1 Bash "$PUSH")"
eq "그 턴의 끝은 붙잡지 않는다" "$(stop "$R" m1 "비 파일을 고쳐 줘" "고쳤음")" ""
eq "그 턴은 대화 기록에 남는다" "$(cat "$R"/scv/conversations/*.md 2>/dev/null | grep -c '비 파일을 고쳐 줘' || true)" "1"

echo "W5 턴 도중에 켜면"
eq "꺼진 턴의 첫 말은 한 줄" "$(lines "$(say "$R" m1 "씨 파일을 만들어 줘")")" "1"
printf 'c\n' > "$R/src/c.js"
power "$R" on >/dev/null
eq "그 턴은 끝까지 쉰다 — 검사" "$(guard "$R" gate-bash m1 A1 Bash "$PUSH")" ""
eq "그 턴은 끝까지 쉰다 — 턴 끝" "$(stop "$R" m1 "씨 파일을 만들어 줘" "만들었음")" ""

echo "W6 꺼져 있던 동안 바뀐 파일로 막지 않는다"
AUTO="$(say "$R" m1 "<task-notification>배경 일이 끝남</task-notification>")"
has "저절로 온 알림이 첫 말이어도 다시 켜진다" "다시 켰다" "$AUTO"
eq "알림으로 열린 턴의 끝" "$(stop "$R" m1 "<task-notification>배경 일이 끝남</task-notification>" "확인함")" ""
say "$R" m1 "지금 어디까지 됐는지 정리해 줘" >/dev/null
eq "사람의 말로 열린 턴의 끝" "$(stop "$R" m1 "지금 어디까지 됐는지 정리해 줘" "정리했음")" ""
has "그 뒤의 검사는 평소처럼 돈다" '"deny"' "$(guard "$R" gate-bash m1 A1 Bash "$PUSH")"

echo "W7 에이전트도 같다"
ended()  { hook "$1" on-agent-end "$(jq -cn --arg s "$2" --arg a "$3" '{session_id:$s,agent_id:$a,last_assistant_message:"다 고쳤음"}')"; }
begun()  { (cd "$1" && bash "$CORE/scripts/record.sh" snap --session "$2" --agent "$3" >/dev/null 2>&1); }
owned()  { printf '%s\t%s\n' "$2" "$3" >> "$1/scv/journal/.lead-files"; printf '%s\n' "$2" > "$1/$3"; }
rows()   { grep -c "^$2"$'\t' "$1/scv/journal/$3" 2>/dev/null || true; }
R="$(new_repo w7)"; ledger "$R" a1 B1; ledger "$R" a1 B2; ledger "$R" a1 B3; met "$R" a1
begun "$R" a1 B1; owned "$R" B1 src/a.js
has "켜 두면 기록 없는 에이전트를 되돌린다" '"block"' "$(ended "$R" a1 B1)"
begun "$R" a1 B2; owned "$R" B2 src/b.js
power "$R" off >/dev/null
eq "턴 도중에 끄면 되돌리지 않는다" "$(ended "$R" a1 B2)" ""
eq "그 에이전트의 끝은 장부에 적힌다" "$(awk -F'\t' '$1 == "end" && $4 == "B2"' "$R/scv/journal/.lead-ledger" | grep -c .)" "1"
begun "$R" a1 B3; say "$R" a1 "이어서 해 줘" >/dev/null
owned "$R" B3 src/a/d.js; WAS="$(rows "$R" run .record-ledger)"
power "$R" on >/dev/null; say "$R" a1 "계속 해 줘" >/dev/null
for _ in $(seq 1 600); do [[ "$(rows "$R" run .record-ledger)" -gt "$WAS" ]] && break; sleep 0.2; done   # 뒤에서 찍는다 — 다 찍힐 때까지
eq "다시 켠 뒤 끝난 에이전트를 꺼져 있던 동안의 파일로 되돌리지 않는다" "$(ended "$R" a1 B3)" ""

echo "W8 사람이 부른 명령은 돈다"
R="$(new_repo w8)"
told() { local s="$1"; shift; (cd "$R" && bash "$CORE/scripts/$s" "$@" 2>&1 >/dev/null | grep -c 'SCV 가 꺼져 있다' || true); }
eq "켜 두면 알림이 없다" "$(told status.sh)" "0"
power "$R" off >/dev/null
OUT="$(cd "$R" && bash "$CORE/scripts/status.sh" 2>"$WORK/w8.err")"; NOTE="$(cat "$WORK/w8.err")"
[[ -n "$OUT" ]] && ok "명령의 답은 그대로 나온다" || fail "명령의 답은 그대로 나온다 — 비었다"
eq "상태 보기 — 알림 한 줄" "$(grep -c 'SCV 가 꺼져 있다' <<<"$NOTE" || true)" "1"
has "다시 켜는 법을 알린다" "power.sh on" "$NOTE"
eq "도움말 — 다른 스크립트를 띄워도 한 줄" "$(told help.sh)" "1"
# 공통 시작(scv_init_paths)을 거치지 않는 명령들. 모르는 인자로 불러도 알림은 먼저 나온다 — 바꾸는 일까지 돌리지 않으려고 그렇게 부른다
for A in "ask-mode.sh 모름" "catalog-source.sh 모름" "deck.sh" "gear.sh list" "words.sh list" "install.sh --plan" "sync.sh --dry-run"; do
  # shellcheck disable=SC2086
  eq "$A — 알림 한 줄" "$(told $A)" "1"
done

echo "W9 에이전트는 끄지 못한다"
R="$(new_repo w9)"; ledger "$R" k1 A1; met "$R" k1
has "에이전트가 끄려 하면 막는다" '"deny"' "$(guard "$R" gate-bash k1 A1 Bash "$(shell_in "bash $CORE/scripts/power.sh off")")"
has "감싸 써도 막는다" '"deny"' "$(guard "$R" gate-bash k1 A1 Bash "$(shell_in "cd src && bash -c '$CORE/scripts/power.sh off'")")"
has "그 폴더로 옮겨 가서 돌려도 막는다" '"deny"' "$(guard "$R" gate-bash k1 A1 Bash "$(shell_in "cd $CORE/scripts && bash power.sh off")")"
has "본체의 저장소에서 짧은 경로로 돌려도 막는다" '"deny"' "$(guard "$R" gate-bash k1 A1 Bash "$(shell_in 'bash core/scripts/power.sh off')")"
has "경로를 변수에 담아 돌려도 막는다" '"deny"' "$(guard "$R" gate-bash k1 A1 Bash "$(shell_in "P=$CORE/scripts/power.sh; bash \"\$P\" off")")"
eq "이름만 같은 프로젝트의 스크립트는 된다" "$(guard "$R" gate-bash k1 A1 Bash "$(shell_in 'bash tools/power.sh off')")" ""
eq "값을 보는 것은 된다" "$(guard "$R" gate-bash k1 A1 Bash "$(shell_in "bash $CORE/scripts/power.sh | grep -c 'SCV: off'")")" ""
eq "읽는 것은 된다" "$(guard "$R" gate-bash k1 A1 Bash "$(shell_in "grep -n off $CORE/scripts/power.sh")")" ""
eq "사람과 말하는 세션은 된다" "$(guard "$R" gate-bash k1 "" Bash "$(shell_in "bash $CORE/scripts/power.sh off")")" ""

echo "W10 켜 둔 때의 훅"
R="$(new_repo w10)"
OUT="$(cd "$R" && printf '첫 줄\n둘째 줄\n' | PATH=/nonexistent "$BASH" -c 'source "$1" || exit 9; scv_power_gate turn; IFS= read -r one; printf "%s|%s" "$SCV_POWER" "$one"' _ "$LIB" 2>&1)"
eq "프로그램 없이 정하고 입력은 그대로 남는다" "$OUT" "run|첫 줄"
mkdir -p "$R/.git/scv-off"; : > "$R/.git/scv-off/other"
OUT="$(cd "$R" && printf '{"session_id":"z"}' | bash -c 'source "$1" || exit 9; scv_power_gate turn; printf "%s|%s" "$SCV_POWER" "$(cat)"' _ "$LIB" 2>&1)"
eq "입력을 읽은 때에도 뒤의 줄이 다시 읽는다" "$OUT" 'run|{"session_id":"z"}'
SUMS=""; MISS=0
for h in "$HOOKS"/on-*.sh; do
  B="$(sed -n '/^# >>> scv-power/,/^# <<< scv-power/p' "$h")"
  [[ -n "$B" ]] || { MISS=$((MISS + 1)); continue; }
  SUMS+="$(sed 's/scv_power_gate [a-z]*$/scv_power_gate/' <<<"$B" | cksum)"$'\n'
done
eq "스위치를 보지 않는 훅의 수" "$MISS" "0"
eq "훅마다 같은 줄이다" "$(printf '%s' "$SUMS" | sort -u | grep -c . || true)" "1"

echo
echo "통과 $PASS · 실패 $FAIL"
[[ "$FAIL" -eq 0 ]]
