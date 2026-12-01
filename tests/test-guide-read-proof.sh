#!/usr/bin/env bash
export SCV_STOP_MODE=block
# test-guide-read-proof.sh — 가이드 읽음은 읽은 증거로 정한다 (0.111.0+).
#
# 계획: scv/promote/20261201-wookiya1364-guide-read-proof/TESTS.md 의 T1~T13 (픽스처로 도는 자동 검사).
#   T1  출력을 버리고 표시하면 읽음이 아니다
#   T2  파일 읽기 도구로 끝까지 읽으면 읽음이다(표시 명령 없이도)
#   T3  셸로 끝까지 읽어도 읽음이다(한 호출에 파일 둘)
#   T4  조금만 읽으면 읽음이 아니고, 나눠 읽으면 쌓인다
#   T5  요약 경계 앞의 읽기는 세지 않는다
#   T6  읽지 않은 표시는 거절된다 — 마지막 한 줄에 읽을 파일
#   T7  읽지 않은 등록은 거절된다 — 마지막 한 줄에 읽을 파일, 쓰기는 여전히 거절
#   T8  읽은 뒤의 표시 · 등록은 지금과 같다
#   T9  대화 기록을 읽을 수 없으면 지금 방식이다(거절 없음)
#   T10 표시 명령을 변수에 담아 불러도 읽은 대화는 읽음이다
#   T11 내용이 다른 경고가 가이드 안내를 가리지 않는다
#   T12 훑기 경계에 걸린 호출을 이어받는다
#   T13 순수 함수는 같은 입력에 같은 출력을 낸다
# 픽스처는 중립 id · 중립 도구 이름만 쓴다(코어 payload 에 제공자 · 모델 이름을 넣지 않는다).
#
# Run: bash core/tests/test-guide-read-proof.sh
set -uo pipefail

CORE="$( cd "$( dirname "${BASH_SOURCE[0]}" )/.." && pwd )"
LIB="$CORE/scripts/lib/model-prompting.sh"
MP="$CORE/scripts/model-prompting.sh"
PROMPT_HOOK="$CORE/template/hooks/on-user-prompt.sh"
GUARD="$CORE/template/hooks/guard.sh"
FIX="$CORE/tests/fixtures/model-prompting"

PASS=0; FAIL=0
ok()   { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✖ FAIL: $1"; FAIL=$((FAIL + 1)); }
for f in "$LIB" "$MP" "$PROMPT_HOOK" "$GUARD" "$FIX/profile.env" "$FIX/guides/INDEX.tsv"; do
  [[ -f "$f" ]] || { echo "✖ 없음: $f"; exit 1; }
done
command -v jq >/dev/null 2>&1 || { echo "jq 없음 — 이 검사는 jq 가 필요하다" >&2; exit 1; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-grp.XXXXXX")"; trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT
cp -R "$FIX/guides" "$WORK/guides"
{ cat "$FIX/profile.env"; printf 'SCV_PROMPTING_GUIDES=%s\nSCV_CHOICE_TOOL=PickTool\n' "$WORK/guides"; } > "$WORK/profile.env"
export SCV_HOST_PROFILE="$WORK/profile.env" CLAUDE_PLUGIN_ROOT="$CORE" SCV_TODAY=2026-12-01 GIT_AUTHOR_NAME="Hook User"
unset CLAUDE_CODE_SESSION_ID 2>/dev/null || true

GA="$WORK/guides/model-a.md"; GC="$WORK/guides/common.md"
ZA="$(wc -c < "$GA" | tr -d ' ')"; ZC="$(wc -c < "$GC" | tr -d ' ')"
RW="Fix the login bug until the login test passes"
NOTE='아직 이 모델의 프롬프팅 가이드 원문을 읽지 않았다'

new_repo() {  # <이름> → 빈 scv 저장소(세션 s1 의 표식 포함)
  local d="$WORK/$1"; mkdir -p "$d/scv/journal" "$d/scv/promote" "$d/scv/conversations" "$d/src"
  (cd "$d" && git init -q . 2>/dev/null)
  printf '{"session":"s1","protocol":1,"turn":3,"diag":"","diag_at":"","nonce":"abcd1234"}\n' > "$d/scv/journal/.help-state"
  printf '%s' "$d"
}
tf() { printf '%s/scv/journal/.help-turns/%s/%s' "$1" "${3:-s1}" "$2"; }
hook() {  # <저장소> <세션> <프롬프트> [대화 기록] → 매 턴 훅 출력
  (cd "$1" && jq -cn --arg s "$2" --arg p "$3" --arg t "${4:-}" '{prompt:$p,session_id:$s} + (if $t == "" then {} else {transcript_path:$t} end)' \
     | bash "$PROMPT_HOOK" 2>/dev/null)
}
guide() { (cd "$1" && bash "$MP" guide --model vendor-model-a --session s1 2>/dev/null); }   # <저장소> → GUIDE 줄들
dec()   { guide "$1" | grep -m1 '^GUIDE:'; }
mark()  { (cd "$1" && bash "$MP" mark --model vendor-model-a 2>/dev/null); }
reg()   { (cd "$1" && printf 'scope | - | src/login.js 를 고친다\nrewrite | - | %s\n' "$RW" | bash "$MP" register --model vendor-model-a --session s1 2>/dev/null); }
gate() {  # <저장소> <대상> → 가드 출력(거절이면 JSON)
  (cd "$1" && jq -cn --arg c "$1" --arg f "$1/$2" '{cwd:$c,session_id:"s1",tool_name:"Write",tool_input:{file_path:$f}}' \
     | SCV_GUARD_STATE="$WORK/gstate" SCV_GUARD_RULE_B=off SCV_GUARD_SCRIPTS="$CORE/scripts" SCV_GUARD_MODE=gate-write bash "$GUARD" 2>/dev/null)
}
denied() { grep -q '"permissionDecision":"deny"' <<<"$1"; }

# 대화 기록 줄 — 호출(id · 도구 이름 · 입력)과 그 결과(id · 모델에게 간 글의 바이트 수)
jl_user()  { jq -cn --arg t "$1" '{type:"user",message:{content:[{type:"text",text:$t}]}}'; }
jl_asst()  { jq -cn --arg t "$1" '{type:"assistant",message:{model:"vendor-model-a",content:[{type:"text",text:$t}]}}'; }
jl_shell() { jq -cn --arg i "$1" --arg c "$2" '{type:"assistant",message:{model:"vendor-model-a",content:[{type:"tool_use",id:$i,name:"ShellTool",input:{command:$c}}]}}'; }
jl_open()  { jq -cn --arg i "$1" --arg p "$2" '{type:"assistant",message:{model:"vendor-model-a",content:[{type:"tool_use",id:$i,name:"FileTool",input:{file_path:$p}}]}}'; }
jl_out()   { jq -cn --arg i "$1" --argjson n "$2" '{type:"user",message:{content:[{type:"tool_result",tool_use_id:$i,content:("x" * $n)}]}}'; }
jl_bound() { printf '%s\n' '{"type":"system","subtype":"compact_boundary","content":"Conversation compacted"}'; }
full_read() { jl_open "${1:-r}1" "$GA"; jl_out "${1:-r}1" "$((ZA + 20))"; jl_open "${1:-r}2" "$GC"; jl_out "${1:-r}2" "$((ZC + 20))"; }   # [id 머리] → 두 원문을 끝까지 읽은 줄들
fake_read() { jl_shell k1 "head -c 1500 $GA >/dev/null"; jl_out k1 0; jl_shell k2 "head -c 1500 $GC > /dev/null"; jl_out k2 0; }
MARK_A="bash \"$MP\" mark --model \"vendor-model-a\""
start() {  # <이름> <대화 기록 파일> → 저장소(세션 자리와 지난 모델 기록이 있다)
  local r; r="$(new_repo "$1")"; hook "$r" s1 "로그인 고쳐" "$2" >/dev/null; guide "$r" >/dev/null; printf '%s' "$r"
}

echo "T1. 출력을 버리고 표시하면 읽음이 아니다"
c=0
T="$WORK/t1.jsonl"; { jl_user "로그인 고쳐"; fake_read; jl_shell k3 "$MARK_A"; jl_out k3 20; } > "$T"
R="$(start t1 "$T")"; o="$(guide "$R")"
grep -q '^GUIDE: load ' <<<"$o" && c=$((c + 1)) || echo "      (1) thrown-away output + mark must stay unread: $(head -1 <<<"$o")"
grep -q '^GUIDE: loaded' <<<"$o" || c=$((c + 1))
h="$(hook "$R" s1 "다음" "$T")"; grep -q "$NOTE" <<<"$h" && c=$((c + 1)) || echo "      (3) the next turn must carry the guide notice"
if [[ $c -eq 3 ]]; then ok "OK [T1] 3/3 a mark without the text is not a read"; else fail "[T1] $c/3"; fi

echo
echo "T2. 파일 읽기 도구로 끝까지 읽으면 읽음이다"
c=0
T="$WORK/t2.jsonl"; { jl_user "로그인 고쳐"; full_read; } > "$T"
R="$(start t2 "$T")"
[[ "$(dec "$R")" == "GUIDE: loaded model-a" ]] && c=$((c + 1)) || echo "      (1) full reads, no mark command: $(dec "$R")"
o="$(reg "$R")"; [[ "$(grep -c '^GUIDE' <<<"$o")" == 0 ]] && grep -q '^REGISTERED: ' <<<"$o" && c=$((c + 1)) || echo "      (2) register after a read adds no GUIDE line: $o"
h="$(hook "$R" s1 "다음" "$T")"; grep -q "$NOTE" <<<"$h" || c=$((c + 1))
if [[ $c -eq 3 ]]; then ok "OK [T2] 3/3 the text reached the model → read, without a mark"; else fail "[T2] $c/3"; fi

echo
echo "T3. 셸로 끝까지 읽어도 읽음이다"
c=0
T="$WORK/t3.jsonl"; { jl_user "로그인 고쳐"; jl_shell s1 "cat \"$GA\" \"$GC\""; jl_out s1 "$(( (ZA + ZC) * 95 / 100 ))"; } > "$T"
R="$(start t3 "$T")"
[[ "$(dec "$R")" == "GUIDE: loaded model-a" ]] && c=$((c + 1)) || echo "      (1) one shell call naming both files at 95%: $(dec "$R")"
o="$(reg "$R")"; [[ "$(grep -c '^GUIDE' <<<"$o")" == 0 ]] && c=$((c + 1)) || echo "      (2) $o"
# 이름이 다른 파일에 든 같은 글자(model-a.md 가 든 model-a-5.md)는 그 파일의 읽기가 아니다
T="$WORK/t3b.jsonl"; { jl_user "x"; jl_shell s1 "cat \"$WORK/guides/model-a-5.md\" \"$GC\""; jl_out s1 400; } > "$T"
R="$(start t3b "$T")"; [[ "$(dec "$R")" == "GUIDE: load model-a" ]] && c=$((c + 1)) || echo "      (3) another file whose name ends the same: $(dec "$R")"
if [[ $c -eq 3 ]]; then ok "OK [T3] 3/3 shell reads count by the bytes that came back"; else fail "[T3] $c/3"; fi

echo
echo "T4. 조금만 읽으면 읽음이 아니고, 나눠 읽으면 쌓인다"
c=0
T="$WORK/t4a.jsonl"; { jl_user "x"; jl_open a1 "$GA"; jl_out a1 "$((ZA / 2))"; jl_open a2 "$GC"; jl_out a2 "$((ZC + 20))"; } > "$T"
R="$(start t4a "$T")"; [[ "$(dec "$R")" == "GUIDE: load model-a" ]] && c=$((c + 1)) || echo "      (가) half of one file: $(dec "$R")"
l="$(mark "$R" | tail -n 1)"; n="$(grep -o 'model-a\.md' <<<"$l" | wc -l | tr -d ' ')"
[[ "$n" == 1 ]] && ! grep -q 'common\.md' <<<"$l" && c=$((c + 1)) || echo "      (가) the unread list names that file once and not the read one: $l"
T="$WORK/t4b.jsonl"; { cat "$WORK/t4a.jsonl"; jl_open a3 "$GA"; jl_out a3 "$((ZA / 2 + 1))"; } > "$T"
R="$(start t4b "$T")"; [[ "$(dec "$R")" == "GUIDE: loaded model-a" ]] && c=$((c + 1)) || echo "      (나) two halves add up: $(dec "$R")"
[[ "$(mark "$R")" == "GUIDE_MARK: model-a" ]] && c=$((c + 1)) || echo "      (나) nothing left unread: $(mark "$R")"
if [[ $c -eq 4 ]]; then ok "OK [T4] 4/4 under 90% is unread, pieces add up"; else fail "[T4] $c/4"; fi

echo
echo "T5. 요약 경계 앞의 읽기는 세지 않는다"
c=0
T="$WORK/t5.jsonl"; { jl_user "x"; full_read; jl_bound; jl_user "요약 뒤"; } > "$T"
R="$(start t5 "$T")"; grep -q '^GUIDE: load ' <<<"$(guide "$R")" && c=$((c + 1)) || echo "      (1) reads before the boundary: $(dec "$R")"
full_read z >> "$T"
[[ "$(grep -c '^GUIDE' <<<"$(reg "$R")")" == 0 ]] && c=$((c + 1)) || echo "      (2) read again after the boundary: $(dec "$R")"
if [[ $c -eq 2 ]]; then ok "OK [T5] 2/2 the boundary empties what was read"; else fail "[T5] $c/2"; fi

echo
echo "T6. 읽지 않은 표시는 거절된다"
c=0
T="$WORK/t6.jsonl"; { jl_user "로그인 고쳐"; fake_read; } > "$T"
R="$(start t6 "$T")"; printf 'keep\x1fme\n' > "$R/scv/journal/.help-guide"; before="$(cat "$R/scv/journal/.help-guide")"
o="$(mark "$R")"
[[ "$(head -n 1 <<<"$o")" == "GUIDE_MARK: refused"* ]] && c=$((c + 1)) || echo "      (1) first line: $(head -n 1 <<<"$o")"
l="$(tail -n 1 <<<"$o")"; [[ "$l" == *"$GA"* && "$l" == *"$GC"* ]] && c=$((c + 1)) || echo "      (2) the last line alone names both files: $l"
[[ "$(cat "$R/scv/journal/.help-guide")" == "$before" ]] && c=$((c + 1)) || echo "      (3) the read record must not change"
if [[ $c -eq 3 ]]; then ok "OK [T6] 3/3 mark refused, the last line says what to read"; else fail "[T6] $c/3"; fi

echo
echo "T7. 읽지 않은 등록은 거절된다"
c=0
T="$WORK/t7.jsonl"; { jl_user "로그인 고쳐"; fake_read; } > "$T"
R="$(start t7 "$T")"; o="$(reg "$R")"
[[ "$(head -n 1 <<<"$o")" == "REGISTER: refused"* ]] && c=$((c + 1)) || echo "      (1) first line: $(head -n 1 <<<"$o")"
l="$(tail -n 1 <<<"$o")"; [[ "$l" == *"$GA"* && "$l" == *"$GC"* && "$l" == *"register again"* ]] && c=$((c + 1)) || echo "      (2) the last line alone: $l"
[[ ! -f "$(tf "$R" .help-rewrite)" ]] && c=$((c + 1)) || echo "      (3) nothing may be saved"
denied "$(gate "$R" src/a.js)" && c=$((c + 1)) || echo "      (4) a write is still refused before registration"
full_read >> "$T"; o="$(reg "$R")"
grep -q '^REGISTERED: ' <<<"$o" && [[ "$(grep -c '^GUIDE' <<<"$o")" == 0 ]] && c=$((c + 1)) || echo "      (5) after the reads the same submission registers: $o"
denied "$(gate "$R" src/a.js)" || c=$((c + 1))
if [[ $c -eq 6 ]]; then ok "OK [T7] 6/6 register refused until the text is read"; else fail "[T7] $c/6"; fi

echo
echo "T8. 읽은 뒤의 표시 · 등록은 지금과 같다"
c=0
T="$WORK/t8.jsonl"; { jl_user "로그인 고쳐"; full_read; } > "$T"
R="$(start t8 "$T")"
[[ "$(mark "$R")" == "GUIDE_MARK: model-a" ]] && c=$((c + 1)) || echo "      (1) mark: $(mark "$R")"
tok="$(head -n 1 "$(tf "$R" .help-turn)")"; o="$(reg "$R")"
[[ "$o" == "REGISTERED: turn $tok · model vendor-model-a"$'\n'"REWRITE: $RW"* ]] && c=$((c + 1)) || echo "      (2) register output: $o"
[[ "$(grep -c '^GUIDE\|refused' <<<"$o")" == 0 ]] && c=$((c + 1))
if [[ $c -eq 3 ]]; then ok "OK [T8] 3/3 a read turn sees the same lines as before"; else fail "[T8] $c/3"; fi

echo
echo "T9. 대화 기록을 읽을 수 없으면 지금 방식이다"
c=0
for kind in none other; do
  T=""; [[ "$kind" == other ]] && { T="$WORK/t9.txt"; printf 'plain text, not a record\n' > "$T"; }
  R="$(new_repo "t9$kind")"; hook "$R" s1 "로그인 고쳐" "$T" >/dev/null
  o1="$(reg "$R")"; o2="$(mark "$R")"; o3="$(reg "$R")"
  grep -q '^REGISTERED: ' <<<"$o1" && grep -q '^GUIDE: load ' <<<"$o1" && [[ "$o2" == "GUIDE_MARK: model-a" ]] \
    && [[ "$(grep -c '^GUIDE' <<<"$o3")" == 0 ]] && ! grep -q 'refused' <<<"$o1$o2$o3" && c=$((c + 1)) \
    || echo "      ($kind) no transcript → as before: [$(head -n 1 <<<"$o1")] [$o2] [$(grep -c '^GUIDE' <<<"$o3")]"
done
if [[ $c -eq 2 ]]; then ok "OK [T9] 2/2 no readable record → no refusal, the mark decides as before"; else fail "[T9] $c/2"; fi

echo
echo "T10. 표시 명령을 변수에 담아 불러도 읽은 대화는 읽음이다"
c=0
T="$WORK/t10.jsonl"; { jl_user "로그인 고쳐"; full_read; jl_shell v1 "S=\"$MP\"; bash \"\$S\" mark --model vendor-model-a"; jl_out v1 20; } > "$T"
R="$(start t10 "$T")"; h="$(hook "$R" s1 "다음" "$T")"
[[ "$(grep -c "$NOTE" <<<"$h")" == 0 ]] && c=$((c + 1)) || echo "      (1) the notice must not come back"
[[ "$(dec "$R")" == "GUIDE: loaded model-a" ]] && c=$((c + 1)) || echo "      (2) $(dec "$R")"
if [[ $c -eq 2 ]]; then ok "OK [T10] 2/2 the shape of the mark command does not matter"; else fail "[T10] $c/2"; fi

echo
echo "T11. 내용이 다른 경고가 가이드 안내를 가리지 않는다"
c=0
T="$WORK/t11.jsonl"; { jl_user "로그인 고쳐"; jl_asst "네"; } > "$T"
R="$(start t11 "$T")"
printf '%s\n' "[SCV 가이드] 직전 턴: 이번 턴에 등록한 다시 쓴 요청을 답에 보이지 않았다" > "$(tf "$R" .help-warn)"
h="$(hook "$R" s1 "다음" "$T")"
grep -q '답에 보이지 않았다' <<<"$h" && c=$((c + 1)) || echo "      (1) the other warning is still carried"
[[ "$(grep -c 'GUIDE_FILE: ' <<<"$h")" == 2 ]] && grep -q "$NOTE" <<<"$h" && c=$((c + 1)) || echo "      (2) the guide notice with its two files: $(grep -c 'GUIDE_FILE: ' <<<"$h")"
printf '%s\n  GUIDE_FILE: %s\n  GUIDE_FILE: %s\n  GUIDE_MARK_CMD: %s\n' "[SCV 가이드] 직전 턴에 이 모델의 프롬프팅 가이드 원문(model-a)을 읽으라고 했지만 읽음 표시가 없다" "$GA" "$GC" "$MARK_A" > "$(tf "$R" .help-warn)"
h="$(hook "$R" s1 "다음" "$T")"
[[ "$(grep -c 'GUIDE_FILE: ' <<<"$h")" == 2 ]] && c=$((c + 1)) || echo "      (3) a warning that carries the files is not doubled: $(grep -c 'GUIDE_FILE: ' <<<"$h")"
if [[ $c -eq 3 ]]; then ok "OK [T11] 3/3 only a warning that names the files stands in for the notice"; else fail "[T11] $c/3"; fi

echo
echo "T12. 훑기 경계에 걸린 호출을 이어받는다"
c=0
T="$WORK/t12.jsonl"; { jl_user "로그인 고쳐"; jl_open p1 "$GA"; jl_out p1 "$((ZA + 20))"; jl_open p2 "$GC"; } > "$T"
R="$(start t12 "$T")"; z1="$(wc -c < "$T" | tr -d ' ')"
[[ "$(dec "$R")" == "GUIDE: load model-a" ]] && c=$((c + 1)) || echo "      (1) the call without its result: $(dec "$R")"
IFS=$'\x1f' read -r _p off st _v < "$(tf "$R" .help-guide-scan)"
[[ "$off" == "$z1" && "$st" == *"p:p2:common.md"* ]] && c=$((c + 1)) || echo "      (2) the waiting call is kept, the place is the end: $off/$z1 [$st]"
jl_out p2 "$((ZC + 20))" >> "$T"
[[ "$(dec "$R")" == "GUIDE: loaded model-a" ]] && c=$((c + 1)) || echo "      (3) the result that came later: $(dec "$R")"
IFS=$'\x1f' read -r _p off st _v < "$(tf "$R" .help-guide-scan)"
[[ "$off" == "$(wc -c < "$T" | tr -d ' ')" && "$st" != *"p:"* && "$_v" == 2 ]] && c=$((c + 1)) || echo "      (4) the place moved on, nothing waits: $off [$st] v=$_v"
# 옛 판의 훑기 자리(상태 칸에 모델 이름, 넷째 칸 없음)는 처음부터 다시 읽는다
printf '%s\x1f%s\x1f%s\n' "$T" "$(wc -c < "$T" | tr -d ' ')" "vendor-model-a" > "$(tf "$R" .help-guide-scan)"
[[ "$(dec "$R")" == "GUIDE: loaded model-a" ]] && c=$((c + 1)) || echo "      (5) an old-format place is read again from the start: $(dec "$R")"
if [[ $c -eq 5 ]]; then ok "OK [T12] 5/5 a call and its result may fall in different scans"; else fail "[T12] $c/5"; fi

echo
echo "T13. 순수 함수는 같은 입력에 같은 출력을 낸다"
c=0
pure() {
  bash -c 'source "$1"; us=$(printf "\037")
    printf "credit=%s|%s|[%s]\n" "$(scv_mp_guide_credit g.md 900 "g.md=1000 c.md=500")" "$(scv_mp_guide_credit g.md+c.md 1500 "g.md=1000 c.md=500")" "$(scv_mp_guide_credit x.md 900 "g.md=1000")"
    printf "fold=%s|[%s]|%s|%s\n" "$(scv_mp_guide_fold "" "$(printf "C${us}t1${us}g.md\nO${us}t1${us}900")" "g.md=1000")" "$(scv_mp_guide_fold "r:g.md:900" B "g.md=1000")" \
      "$(scv_mp_guide_fold "" "C${us}t1${us}g.md" "g.md=1000")" "$(scv_mp_guide_fold "p:t1:g.md r:g.md:500" "$(printf "O${us}t1${us}500\nO${us}zz${us}9\nX${us}junk")" "g.md=1000")"
    printf "miss=%s|%s|[%s]\n" "$(scv_mp_guide_missing "r:g.md:900" "g.md=1000 c.md=500")" "$(scv_mp_guide_missing "r:g.md:899" "g.md=1000")" "$(scv_mp_guide_missing "r:g.md:900 r:c.md:450" "g.md=1000 c.md=500")"
    printf "dec=%s|%s|[%s]|[%s]\n" "$(scv_mp_guide_decide "r:g.md:950" "g.md=1000")" "$(scv_mp_guide_decide "" "g.md=1000")" "$(scv_mp_guide_decide N "g.md=1000")" "$(scv_mp_guide_decide "" "")"
    printf "refuse=%s|[%s]\n" "$(scv_mp_guide_refuse_lines mark /g/a.md | tail -n 1)" "$(scv_mp_guide_refuse_lines register "")"
    printf "carry=%s%s%s\n" "$(scv_mp_warn_carries_guide "$(printf "[w] x\n  GUIDE_FILE: /g/a.md")")" "$(scv_mp_warn_carries_guide "[w] y")" "$(scv_mp_warn_carries_guide "")"
  ' _ "$LIB" 2>&1
}
want='credit=g.md=900|g.md=1000 c.md=500|[]
fold=r:g.md:900|[]|p:t1:g.md|r:g.md:1000
miss=c.md|g.md|[]
dec=loaded|load|[]|[]
refuse=NEXT: read in full (already printed in full by this same tool call? then read nothing more), then run this mark command again in a later tool call: /g/a.md|[]
carry=100'
a="$(pure)"; b="$(pure)"
[[ "$a" == "$want" ]] && c=$((c + 1)) || { echo "      (1) values:"; diff <(printf '%s\n' "$want") <(printf '%s\n' "$a") | sed 's/^/        /'; }
[[ "$a" == "$b" ]] && c=$((c + 1))
if [[ $c -eq 2 ]]; then ok "OK [T13] 2/2 the six pure steps return the documented values, twice"; else fail "[T13] $c/2"; fi

echo
echo "PASS: $PASS  FAIL: $FAIL"
[[ $FAIL -eq 0 ]]
