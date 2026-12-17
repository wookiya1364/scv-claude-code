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
#   T14 저장된 큰 출력 파일을 읽어도 읽음이다 (0.129.0+ — T14~T18 은 scv/promote/20261217-wookiya1364-guide-read-and-pipe-checks/TESTS.md 의 T1~T5)
#   T15 한 명령에 두 이름이 있고 하나만 다 보였으면 그 하나는 읽음이다
#   T16 압축 뒤에도 문맥에 남은 읽기는 읽음이다
#   T17 받지 않은 원문은 그대로 거절된다
#   T18 에이전트의 표시 · 등록에는 등록이 필요 없다고 답한다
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

# 원문마다 다른 줄을 40줄씩 더 둔다 — 읽음은 받은 글의 줄로 센다(따옴표 · 역슬래시 · 탭이 든 줄도 있다)
for _g in model-a model-a-5 common; do
  for _i in $(seq 1 38); do printf -- '- %s rule %s: say what done looks like before the work starts\n' "$_g" "$_i"; done >> "$WORK/guides/$_g.md"
  printf '%s\n' "- $_g rule 39: write \"done\" as a check, e.g. \`grep \"ok\\n\" C:\\temp\`, not as a feeling" >> "$WORK/guides/$_g.md"
  printf '  - %s rule 40:\tuse a tab\tbetween the two cells of a row\n' "$_g" >> "$WORK/guides/$_g.md"
done
GA="$WORK/guides/model-a.md"; GC="$WORK/guides/common.md"
NA="$(wc -l < "$GA" | tr -d ' ')"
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

# 대화 기록 줄 — 호출(id · 도구 이름 · 입력)과 그 결과(id · 모델에게 간 글 · 그 줄의 uuid)
jl_user()  { jq -cn --arg t "$1" '{type:"user",message:{content:[{type:"text",text:$t}]}}'; }
jl_asst()  { jq -cn --arg t "$1" '{type:"assistant",message:{model:"vendor-model-a",content:[{type:"text",text:$t}]}}'; }
jl_shell() { jq -cn --arg i "$1" --arg c "$2" '{type:"assistant",message:{model:"vendor-model-a",content:[{type:"tool_use",id:$i,name:"ShellTool",input:{command:$c}}]}}'; }
jl_open()  { jq -cn --arg i "$1" --arg p "$2" '{type:"assistant",message:{model:"vendor-model-a",content:[{type:"tool_use",id:$i,name:"FileTool",input:{file_path:$p}}]}}'; }
jl_out()   { jq -cn --arg i "$1" --arg t "$2" --arg u "${3:-u-$1}" '{type:"user",uuid:$u,message:{content:[{type:"tool_result",tool_use_id:$i,content:$t}]}}'; }
jl_bound() {  # [문맥에 남긴 줄의 uuid …] → 요약 경계. uuid 가 없으면 남긴 줄의 목록이 없는 경계
  if [[ $# -eq 0 ]]; then printf '%s\n' '{"type":"system","subtype":"compact_boundary","content":"Conversation compacted"}'; return; fi
  jq -cn '{type:"system",subtype:"compact_boundary",content:"Conversation compacted",compactMetadata:{trigger:"auto",preservedMessages:{anchorUuid:"a0",uuids:$ARGS.positional}}}' --args "$@"
}
numbered() { awk '{ printf "%6d\t%s\n", NR, $0 }' "$1"; }                                                  # 파일 읽기 도구의 출력 모양(줄 번호 · 탭 · 줄)
lines_of() { sed -n "$2,$3p" "$1"; }                                                                       # <원문> <첫 줄> <끝 줄>
full_read() { jl_open "${1:-r}1" "$GA"; jl_out "${1:-r}1" "$(numbered "$GA")"; jl_open "${1:-r}2" "$GC"; jl_out "${1:-r}2" "$(numbered "$GC")"; }   # [id 머리] → 두 원문을 끝까지 읽은 줄들
fake_read() { jl_shell k1 "head -c 1500 $GA >/dev/null"; jl_out k1 ""; jl_shell k2 "head -c 1500 $GC > /dev/null"; jl_out k2 ""; }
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
T="$WORK/t3.jsonl"; { jl_user "로그인 고쳐"; jl_shell s1 "cat \"$GA\" \"$GC\""; jl_out s1 "$(cat "$GA"; sed '$d' "$GC")"; } > "$T"
R="$(start t3 "$T")"
[[ "$(dec "$R")" == "GUIDE: loaded model-a" ]] && c=$((c + 1)) || echo "      (1) one shell call naming both files at 95%: $(dec "$R")"
o="$(reg "$R")"; [[ "$(grep -c '^GUIDE' <<<"$o")" == 0 ]] && c=$((c + 1)) || echo "      (2) $o"
# 이름이 다른 파일에 든 같은 글자(model-a.md 가 든 model-a-5.md)는 그 파일의 읽기가 아니다
T="$WORK/t3b.jsonl"; { jl_user "x"; jl_shell s1 "cat \"$WORK/guides/model-a-5.md\" \"$GC\""; jl_out s1 "$(cat "$WORK/guides/model-a-5.md" "$GC")"; } > "$T"
R="$(start t3b "$T")"; [[ "$(dec "$R")" == "GUIDE: load model-a" ]] && c=$((c + 1)) || echo "      (3) another file whose name ends the same: $(dec "$R")"
if [[ $c -eq 3 ]]; then ok "OK [T3] 3/3 shell reads count by the bytes that came back"; else fail "[T3] $c/3"; fi

echo
echo "T4. 조금만 읽으면 읽음이 아니고, 나눠 읽으면 쌓인다"
c=0
T="$WORK/t4a.jsonl"; { jl_user "x"; jl_open a1 "$GA"; jl_out a1 "$(lines_of "$GA" 1 "$((NA / 2))")"; jl_open a2 "$GC"; jl_out a2 "$(numbered "$GC")"; } > "$T"
R="$(start t4a "$T")"; [[ "$(dec "$R")" == "GUIDE: load model-a" ]] && c=$((c + 1)) || echo "      (가) half of one file: $(dec "$R")"
l="$(mark "$R" | tail -n 1)"; n="$(grep -o 'model-a\.md' <<<"$l" | wc -l | tr -d ' ')"
[[ "$n" == 1 ]] && ! grep -q 'common\.md' <<<"$l" && c=$((c + 1)) || echo "      (가) the unread list names that file once and not the read one: $l"
T="$WORK/t4b.jsonl"; { cat "$WORK/t4a.jsonl"; jl_open a3 "$GA"; jl_out a3 "$(lines_of "$GA" "$((NA / 2 + 1))" "$NA")"; } > "$T"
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
T="$WORK/t12.jsonl"; { jl_user "로그인 고쳐"; jl_open p1 "$GA"; jl_out p1 "$(numbered "$GA")"; jl_open p2 "$GC"; } > "$T"
R="$(start t12 "$T")"; z1="$(wc -c < "$T" | tr -d ' ')"
[[ "$(dec "$R")" == "GUIDE: load model-a" ]] && c=$((c + 1)) || echo "      (1) the call without its result: $(dec "$R")"
IFS=$'\x1f' read -r _p off st _v < "$(tf "$R" .help-guide-scan)"
[[ "$off" == "$z1" && "$st" == *"m:u-p1:model-a.md="* ]] && c=$((c + 1)) || echo "      (2) the read that came is kept, the place is the end: $off/$z1 [$st]"
jl_out p2 "$(numbered "$GC")" >> "$T"
[[ "$(dec "$R")" == "GUIDE: loaded model-a" ]] && c=$((c + 1)) || echo "      (3) the result that came later: $(dec "$R")"
IFS=$'\x1f' read -r _p off st _v < "$(tf "$R" .help-guide-scan)"
[[ "$off" == "$(wc -c < "$T" | tr -d ' ')" && "$st" == *"m:u-p2:common.md="* && "$_v" == 3:* ]] && c=$((c + 1)) || echo "      (4) the place moved on, both reads are kept: $off [$st] v=$_v"
# 옛 판의 훑기 자리(상태 칸에 모델 이름, 넷째 칸 없음)는 처음부터 다시 읽는다
printf '%s\x1f%s\x1f%s\n' "$T" "$(wc -c < "$T" | tr -d ' ')" "vendor-model-a" > "$(tf "$R" .help-guide-scan)"
[[ "$(dec "$R")" == "GUIDE: loaded model-a" ]] && c=$((c + 1)) || echo "      (5) an old-format place is read again from the start: $(dec "$R")"
if [[ $c -eq 5 ]]; then ok "OK [T12] 5/5 a call and its result may fall in different scans"; else fail "[T12] $c/5"; fi

echo
echo "T13. 순수 함수는 같은 입력에 같은 출력을 낸다"
c=0
pure() {
  bash -c 'source "$1"; us=$(printf "\037")
    printf "fold=%s|[%s]|%s|%s|%s\n" "$(scv_mp_guide_fold "" "O${us}u1${us}g.md=1-9")" "$(scv_mp_guide_fold "m:u1:g.md=1-9" B)" \
      "$(scv_mp_guide_fold "m:u1:g.md=1-9 m:u2:c.md=1-5" "B${us}u2+u7")" "$(scv_mp_guide_fold "m:u1:g.md=1-4" "$(printf "O${us}u2${us}g.md=5+7-9\nO${us}u2${us}g.md=5+7-9\nX${us}junk${us}z")")" \
      "$(scv_mp_guide_fold "p:t1:g.md r:g.md:900" "$(printf "B${us}t1")")"
    printf "miss=%s|%s|[%s]|[%s]|%s\n" "$(scv_mp_guide_missing "m:u1:g.md=1-9" "g.md=10 c.md=5")" "$(scv_mp_guide_missing "m:u1:g.md=1-8" "g.md=10")" "$(scv_mp_guide_missing "m:u1:g.md=1-5 m:u2:g.md=4-8+10" "g.md=10")" \
      "$(scv_mp_guide_missing "" "g.md=0")" "$(scv_mp_guide_missing "m:u1:g.md=1-5 m:u2:g.md=1-5" "g.md=10")"
    printf "dec=%s|%s|[%s]|[%s]\n" "$(scv_mp_guide_decide "m:u1:g.md=1-10" "g.md=10")" "$(scv_mp_guide_decide "" "g.md=10")" "$(scv_mp_guide_decide N "g.md=10")" "$(scv_mp_guide_decide "" "")"
    printf "refuse=%s|[%s]\n" "$(scv_mp_guide_refuse_lines mark /g/a.md | tail -n 1)" "$(scv_mp_guide_refuse_lines register "")"
    printf "carry=%s%s%s\n" "$(scv_mp_warn_carries_guide "$(printf "[w] x\n  GUIDE_FILE: /g/a.md")")" "$(scv_mp_warn_carries_guide "[w] y")" "$(scv_mp_warn_carries_guide "")"
  ' _ "$LIB" 2>&1
}
want='fold=m:u1:g.md=1-9|[]|m:u2:c.md=1-5|m:u1:g.md=1-4 m:u2:g.md=5+7-9|
miss=c.md|g.md|[]|[]|g.md
dec=loaded|load|[]|[]
refuse=NEXT: read in full (already printed in full by this same tool call? then read nothing more), then run this mark command again in a later tool call: /g/a.md|[]
carry=100'
a="$(pure)"; b="$(pure)"
[[ "$a" == "$want" ]] && c=$((c + 1)) || { echo "      (1) values:"; diff <(printf '%s\n' "$want") <(printf '%s\n' "$a") | sed 's/^/        /'; }
[[ "$a" == "$b" ]] && c=$((c + 1))
if [[ $c -eq 2 ]]; then ok "OK [T13] 2/2 the pure steps return the documented values, twice"; else fail "[T13] $c/2"; fi

# ── 0.129.0+ (계획 20261217-wookiya1364-guide-read-and-pipe-checks) — 이름과 크기가 아니라 받은 글의 줄로 센다
echo
echo "T14. 저장된 큰 출력 파일을 읽어도 읽음이다"
c=0
SAVED="$WORK/tool-results/r1.txt"
preview="<persisted-output>"$'\n'"Output too large (45KB). Full output saved to: $SAVED"$'\n\n'"Preview (first 2KB):"$'\n'"$(lines_of "$GA" 1 4)"$'\n'"..."
T="$WORK/t14.jsonl"; { jl_user "로그인 고쳐"; jl_shell s1 "cat \"$GA\" \"$GC\""; jl_out s1 "$preview"; } > "$T"
R="$(start t14a "$T")"; [[ "$(head -n 1 <<<"$(mark "$R")")" == "GUIDE_MARK: refused"* ]] && c=$((c + 1)) || echo "      (1) the preview alone is not a read: $(mark "$R")"
cat "$GA" "$GC" > "$WORK/both.txt"
{ jl_open s2 "$SAVED"; jl_out s2 "$(numbered "$WORK/both.txt")"; } >> "$T"
R="$(start t14b "$T")"
[[ "$(mark "$R")" == "GUIDE_MARK: model-a" ]] && c=$((c + 1)) || echo "      (2) mark after reading the saved output: $(mark "$R" | tail -n 1)"
o="$(reg "$R")"; grep -q '^REGISTERED: ' <<<"$o" && ! grep -q 'refused' <<<"$o" && c=$((c + 1)) || echo "      (3) register after reading the saved output: $(head -n 1 <<<"$o")"
if [[ $c -eq 3 ]]; then ok "OK [T14] 3/3 the text counts whatever file it was read from"; else fail "[T14] $c/3"; fi

echo
echo "T15. 한 명령에 두 이름이 있고 하나만 다 보였으면 그 하나는 읽음이다"
c=0
T="$WORK/t15.jsonl"; { jl_user "x"; jl_shell s1 "wc -c \"$GC\"; cat \"$GA\""; jl_out s1 "   2412 $GC"$'\n'"$(cat "$GA")"; } > "$T"
R="$(start t15 "$T")"; l="$(mark "$R" | tail -n 1)"
[[ "$(grep -o 'common\.md' <<<"$l" | wc -l | tr -d ' ')" == 1 ]] && c=$((c + 1)) || echo "      (1) the file that was not shown is asked for: $l"
[[ "$(grep -o 'model-a\.md' <<<"$l" | wc -l | tr -d ' ')" == 0 ]] && c=$((c + 1)) || echo "      (2) the file that was shown in full is not: $l"
if [[ $c -eq 2 ]]; then ok "OK [T15] 2/2 each file is counted by its own lines"; else fail "[T15] $c/2"; fi

echo
echo "T16. 압축 뒤에도 문맥에 남은 읽기는 읽음이다"
c=0
T="$WORK/t16a.jsonl"; { jl_user "x"; full_read; jl_bound u-r1 u-r2 u-zz; jl_user "요약 뒤"; } > "$T"
R="$(start t16a "$T")"; [[ "$(mark "$R")" == "GUIDE_MARK: model-a" ]] && c=$((c + 1)) || echo "      (1) both reads kept: $(mark "$R" | tail -n 1)"
T="$WORK/t16b.jsonl"; { jl_user "x"; full_read; jl_bound u-zz; jl_user "요약 뒤"; } > "$T"
R="$(start t16b "$T")"; [[ "$(head -n 1 <<<"$(mark "$R")")" == "GUIDE_MARK: refused"* ]] && c=$((c + 1)) || echo "      (2) the list holds other messages only: $(mark "$R")"
T="$WORK/t16c.jsonl"; { jl_user "x"; full_read; jl_bound; jl_user "요약 뒤"; } > "$T"
R="$(start t16c "$T")"; [[ "$(head -n 1 <<<"$(mark "$R")")" == "GUIDE_MARK: refused"* ]] && c=$((c + 1)) || echo "      (3) a boundary without a list empties everything: $(mark "$R")"
T="$WORK/t16d.jsonl"; { jl_user "x"; full_read; jl_bound u-r1 u-r2; jl_bound u-r1; } > "$T"
R="$(start t16d "$T")"; l="$(mark "$R" | tail -n 1)"; [[ "$l" == *"common.md"* && "$l" != *"model-a.md"* ]] && c=$((c + 1)) || echo "      (4) a second boundary drops the one it does not list: $l"
# 읽기와 경계가 다른 훑기에 걸려도 같다
T="$WORK/t16e.jsonl"; { jl_user "x"; full_read; } > "$T"; R="$(start t16e "$T")"; { jl_bound u-r1 u-r2; jl_user "요약 뒤"; } >> "$T"
[[ "$(dec "$R")" == "GUIDE: loaded model-a" ]] && c=$((c + 1)) || echo "      (5) the boundary came in a later scan: $(dec "$R")"
if [[ $c -eq 5 ]]; then ok "OK [T16] 5/5 a boundary keeps what it lists, nothing else"; else fail "[T16] $c/5"; fi

echo
echo "T17. 받지 않은 원문은 그대로 거절된다"
c=0; n=0
refused() {  # <이름> <대화 기록> → 표시와 등록이 모두 거절되고 저장된 등록이 없으면 0
  local r o1 o2; r="$(start "$1" "$2")"; o1="$(mark "$r")"; o2="$(reg "$r")"
  [[ "$o1" == "GUIDE_MARK: refused"* && "$o2" == "REGISTER: refused"* && ! -f "$(tf "$r" .help-rewrite)" ]]
}
T="$WORK/t17a.jsonl"; { jl_user "x"; fake_read; } > "$T"; refused t17a "$T" && c=$((c + 1)) || echo "      (1) output thrown away"
T="$WORK/t17b.jsonl"; { jl_user "x"; jl_shell s1 "cut -c1-40 \"$GA\" \"$GC\""; jl_out s1 "$(cat "$GA" "$GC" | cut -c1-40)"; } > "$T"; refused t17b "$T" && c=$((c + 1)) || echo "      (2) every line cut short"
T="$WORK/t17c.jsonl"; { jl_user "x"; jl_open a1 "$GA"; jl_out a1 "$(lines_of "$GA" 1 "$((NA / 2))")"; } > "$T"; refused t17c "$T" && c=$((c + 1)) || echo "      (3) half of one file"
T="$WORK/t17d.jsonl"; { jl_user "x"; jl_shell s1 "ls -la $GA $GC; yes x | head -n 4000 | tee $GA.x"; jl_out s1 "$GA"$'\n'"$GC"$'\n'"$(awk 'BEGIN { for (i = 0; i < 400; i++) print "a line that is not in any guide, number " i }')"; } > "$T"
refused t17d "$T" && c=$((c + 1)) || echo "      (4) the names and many bytes, but not the text"
# 요청을 그대로 베낀 줄(모델에게 새로 간 글이 아니라 요청의 사본)은 세지 않는다
T="$WORK/t17e.jsonl"; { jl_user "x"; full_read | grep -F '"type":"user"' | jq -c '{type:"api-request-blob",sessionId:"s1",message:{role:"user",content:.message.content}}'; jl_asst "네"; } > "$T"
refused t17e "$T" && c=$((c + 1)) || echo "      (5) request copies are not reads"
if [[ $c -eq 5 ]]; then ok "OK [T17] 5/5 without the text there is still no read"; else fail "[T17] $c/5"; fi

echo
echo "T18. 에이전트의 표시 · 등록에는 등록이 필요 없다고 답한다"
c=0
T="$WORK/t18.jsonl"; { jl_user "로그인 고쳐"; full_read; } > "$T"; R="$(start t18 "$T")"; reg "$R" >/dev/null
before="$(cksum < "$(tf "$R" .help-rewrite)")"
gbash() {  # <에이전트 id 또는 빈 값> <명령> → 명령 앞 검사의 출력
  (cd "$R" && jq -cn --arg c "$R" --arg a "$1" --arg m "$2" '{cwd:$c,session_id:"s1",tool_name:"ShellTool",tool_input:{command:$m}} + (if $a == "" then {} else {agent_id:$a} end)' \
     | SCV_GUARD_STATE="$WORK/gstate" SCV_GUARD_SCRIPTS="$CORE/scripts" SCV_GUARD_MODE=gate-bash bash "$GUARD" 2>/dev/null)
}
SUBMIT="printf 'scope | - | x\\nrewrite | - | y\\n' | "
stop=( "bash \"$MP\" mark --model \"vendor-model-a\"" "${SUBMIT}bash \"$MP\" register --model vendor-model-a --session \"s1\""
       "S=\"$MP\"; bash \"\$S\" register --keep --session s1" "cd \"$R\" && D=$CORE/scripts"$'\n'"${SUBMIT}bash \"\${D}/model-prompting.sh\" register --model m" )
pass=( "cat \"$MP\"" "grep -n 'model-prompting.sh register' docs/a.md" "bash \"$MP\" status --model vendor-model-a" "echo \"bash model-prompting.sh mark --model x\""
       "git log --oneline -- core/scripts/model-prompting.sh" "bash core/tests/test-model-prompting.sh" )
k=0; for m in "${stop[@]}"; do o="$(gbash ag1 "$m")"; denied "$o" && grep -q '등록 없이' <<<"$o" && k=$((k + 1)) || echo "      (1) an agent's register or mark: $m → [$o]"; done
[[ $k -eq ${#stop[@]} ]] && c=$((c + 1))
k=0; for m in "${pass[@]}"; do denied "$(gbash ag1 "$m")" && echo "      (2) not a registration, must pass: $m" || k=$((k + 1)); done
[[ $k -eq ${#pass[@]} ]] && c=$((c + 1))
k=0; for m in "${stop[@]}"; do denied "$(gbash "" "$m")" && echo "      (3) this session's own registration must pass: $m" || k=$((k + 1)); done
[[ $k -eq ${#stop[@]} ]] && c=$((c + 1))
[[ "$(cksum < "$(tf "$R" .help-rewrite)")" == "$before" ]] && c=$((c + 1)) || echo "      (4) the session's registration must stay byte for byte"
o="$(cd "$R" && jq -cn --arg c "$R" --arg m "${stop[0]}" '{cwd:$c,session_id:"s1",agent_id:"ag1",tool_name:"ShellTool",tool_input:{command:$m}}' \
  | SCV_GUARD_RULE_P=off SCV_GUARD_STATE="$WORK/gstate" SCV_GUARD_SCRIPTS="$CORE/scripts" SCV_GUARD_MODE=gate-bash bash "$GUARD" 2>/dev/null)"
denied "$o" && echo "      (5) the rule switched off says nothing: $o" || c=$((c + 1))
if [[ $c -eq 5 ]]; then ok "OK [T18] 5/5 an agent is told to go on without registering"; else fail "[T18] $c/5"; fi

echo
echo "PASS: $PASS  FAIL: $FAIL"
[[ $FAIL -eq 0 ]]
