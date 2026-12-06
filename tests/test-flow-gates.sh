#!/usr/bin/env bash
# test-flow-gates.sh — 검토 자료의 두 문: 흐름 그림 없는 계획의 첫 코드 쓰기, 재생 화면 없는 끝 질문 · 보관 (계획 20261206-wookiya1364-review-flow-replay-gallery).
#
# 왜: "꼭 보여야 한다"는 말은 안내만으로 지켜지지 않는다 — 자료가 없으면 도구 앞에서 막아야 한다. 그리고 막는 것만큼, 설정이
# 꺼졌거나 이 기능 전에 만든 계획(표시 없음)은 아무것도 막지 않는 것이 중요하다 — 지금 열려 있는 계획들이 멈추면 안 된다.
# G1 순수: 쓰기 판정 · G2 순수: 끝 판정 · G3 쓰기 앞 검사 · G4 끝 질문 앞 검사 · G5 보관 · G6 도구 앞 훅(쓰기 · 기록 파일 손 쓰기) ·
# G7 설정이 끔 · 표시 없는 계획 · G8 규칙 글과 설정 목록.
# scv-test: serial
set -uo pipefail

CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TC="$CORE/scripts/turn-check.sh"
FLOW="$CORE/scripts/flow.sh"
GUARD="$CORE/template/hooks/guard.sh"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
export SCV_TODAY=2026-12-06
unset PROMOTE_DIR ARCHIVE_DIR SCV_JOURNAL_DIR SCV_WORKSPACE_REPOS SCV_TURN_PLAN_CHECK SCV_STEP_TOOL SCV_STEP_TOOL_ON_FILE SCV_STEP_TOOL_ON_MARK 2>/dev/null || true
export SCV_CHOICE_TOOL=PickTool
fail=0
ok() { echo "ok $1"; }
bad() { echo "✖ $1" >&2; fail=1; }
command -v jq >/dev/null 2>&1 || { echo "skip test-flow-gates: jq 없음"; exit 0; }

# shellcheck source=../scripts/lib/flow.sh
source "$CORE/scripts/lib/flow.sh"

echo "── G1 순수: 흐름 그림 없는 계획의 쓰기"
r="$(scv_flow_gate replay replay no src/a.ts) $(scv_flow_gate flow flow no src/a.ts) $(scv_flow_gate replay replay yes src/a.ts) $(scv_flow_gate off replay no src/a.ts) $(scv_flow_gate replay "" no src/a.ts) $(scv_flow_gate replay replay no scv/promote/x/FLOW.json) $(scv_flow_gate replay replay no /tmp/x) $(scv_flow_gate replay replay no "")"
[[ "$r" == "deny deny allow allow allow allow allow allow" ]] && ok "G1 그림 없음 → 막음 · 그림 있음 · 끔 · 표시 없음 · scv 안 · 프로젝트 밖 · 빈 경로 → 지나감" || bad "G1 $r"

echo "── G2 순수: 재생 화면 없는 끝 질문 · 보관"
r="$(scv_flow_end_gate replay replay missing ask 0) $(scv_flow_end_gate replay replay missing ask 1) $(scv_flow_end_gate replay replay stale ask 0) $(scv_flow_end_gate replay replay ok ask 0) $(scv_flow_end_gate replay replay missing archive 0) $(scv_flow_end_gate replay replay missing archive 1) $(scv_flow_end_gate replay flow missing archive 0) $(scv_flow_end_gate off replay missing archive 0) $(scv_flow_end_gate replay "" missing ask 0)"
[[ "$r" == "deny allow deny allow deny deny allow allow allow" ]] && ok "G2 질문은 한 턴에 한 번 · 낡아도 막음 · 보관은 언제나 · 표시 flow · 끔 · 표시 없음은 지나감" || bad "G2 $r"

echo "── 저장소 준비"
R="$WORK/repo"; mkdir -p "$R/scv/promote/p-new" "$R/scv/promote/p-old" "$R/scv/archive" "$R/src"; cd "$R" || exit 1
git init -q . && git config user.email t@t && git config user.name t
FLOWJSON='{"title":"흐름","nodes":[{"id":"a","label":"시작","kind":"start"},{"id":"b","label":"갈림?","kind":"decision"},{"id":"c","label":"끝","kind":"end"}],"edges":[{"from":"a","to":"b"},{"from":"b","to":"c","label":"예"}]}'
plan() { printf -- '---\ntitle: %s\nstatus: in_progress\n%s---\n# %s\n\n## Links\n' "$1" "${2:+review_visual: $2$'\n'}" "$1"; }
plan "새 계획" replay > scv/promote/p-new/PLAN.md
plan "옛 계획" "" > scv/promote/p-old/PLAN.md
printf 'a\n' > src/a.ts; git add -A && git commit -qm init
reset() { git reset -q --hard HEAD; git clean -qfdx; rm -rf scv/journal; }
start() { printf '%s' "${1:-고쳐 줘}" | bash "$TC" start --session s1; }
wgate() { bash "$TC" flow-gate --session s1 "$1"; }
egate() { bash "$TC" end-gate --session s1 --tool PickTool; }
wrote() { bash "$TC" touch --session s1 --kind write "$1" >/dev/null 2>&1; }

echo "── G3 쓰기 앞 검사"
reset; start
o="$(wgate "$R/src/a.ts")"
[[ "$o" == *"[SCV 흐름 그림 먼저]"*"p-new"*"flow.sh page p-new"* ]] && ok "G3a 흐름 그림 없는 계획 · 코드 파일 쓰기 → 거절 글(계획 이름 · 만드는 명령)" || bad "G3a [$o]"
[[ -n "$(wgate "$R/src/a.ts")" ]] && ok "G3b 다시 보내도 막음(그림이 생길 때까지)" || bad "G3b"
[[ -z "$(wgate "$R/scv/promote/p-new/FLOW.json")" && -z "$(wgate /tmp/x.ts)" ]] && ok "G3c scv 안 파일 · 프로젝트 밖 파일 → 지나감" || bad "G3c"
printf '%s' '{"nodes":[{"id":"a","label":"A"}],"edges":[]}' > scv/promote/p-new/FLOW.json
o="$(wgate "$R/src/a.ts")"
[[ "$o" == *"흐름 자료(FLOW.json)가 틀렸다"*"flow.sh check p-new"* ]] && ok "G3d 흐름 자료가 틀림 → 틀린 점을 보라는 거절 글" || bad "G3d [$o]"
printf '%s' "$FLOWJSON" > scv/promote/p-new/FLOW.json
[[ -n "$(wgate "$R/src/a.ts")" ]] && ok "G3e 자료만 있고 그림 페이지가 없으면 아직 막음" || bad "G3e"
bash "$FLOW" page p-new >/dev/null 2>&1
[[ -z "$(wgate "$R/src/a.ts")" ]] && ok "G3f 흐름 그림을 만든 뒤 → 지나감" || bad "G3f [$(wgate "$R/src/a.ts")]"

echo "── G4 끝 질문 앞 검사"
[[ -z "$(egate)" ]] && ok "G4a 이 세션이 파일을 바꾸기 전의 질문 → 지나감" || bad "G4a [$(egate)]"
printf 'b\n' > src/a.ts; wrote "$R/src/a.ts"
o="$(egate)"
[[ "$o" == *"[SCV 재생 화면 먼저]"*"p-new"*"없다"*"flow.sh replay p-new"* ]] && ok "G4b 재생 화면 없이 질문 → 거절 글(만드는 명령)" || bad "G4b [$o]"
[[ -z "$(egate)" ]] && ok "G4c 같은 턴에 다시 질문 → 지나감(한 턴에 한 번)" || bad "G4c"
start "다음 말"; printf 'c\n' > src/a.ts; wrote "$R/src/a.ts"
bash "$FLOW" run p-new --node a,b,c -- true >/dev/null 2>&1; bash "$FLOW" replay p-new >/dev/null 2>&1
rm -f scv/journal/.turn-plan/end-denied scv/journal/.help-turns/s1/.turn-plan/end-denied 2>/dev/null
[[ -z "$(egate)" ]] && ok "G4d 재생 화면을 만든 뒤 질문 → 지나감" || bad "G4d [$(egate)]"
sleep 1; bash "$FLOW" run p-new --node a,b,c -- true >/dev/null 2>&1
o="$(egate)"
[[ "$o" == *"기록보다 낡았다"* ]] && ok "G4e 기록이 재생 화면보다 새로움 → 거절(낡음)" || bad "G4e [$o]"
[[ -z "$(SCV_CHOICE_TOOL=PickTool bash "$TC" end-gate --session s1 --tool OtherTool)" ]] && ok "G4f 선택 도구가 아닌 도구 → 의견 없음" || bad "G4f"

echo "── G5 보관"
printf '# 마무리\n' > /dev/null
o="$(bash "$CORE/scripts/work.sh" p-new --archive --reason=t 2>&1)"; rc=$?
[[ $rc -ne 0 && -d scv/promote/p-new && "$o" == *"재생 화면이 기록보다 낡았다"* ]] && ok "G5a 낡은 재생 화면 → 보관 거절, 폴더는 그대로" || bad "G5a rc=$rc [$(printf '%s' "$o" | tail -2)]"
rm -f scv/promote/p-new/evidence/replay.html
o="$(bash "$CORE/scripts/work.sh" p-new --archive --reason=t 2>&1)"; rc=$?
[[ $rc -ne 0 && "$o" == *"재생 화면이 없다"* ]] && ok "G5b 재생 화면 없음 → 보관 거절" || bad "G5b rc=$rc"
o="$(bash "$CORE/scripts/work.sh" p-new --archive --reason=t 2>&1)"; rc=$?
[[ $rc -ne 0 && -d scv/promote/p-new ]] && ok "G5c 다시 보관해도 거절(재생 화면이 생길 때까지)" || bad "G5c"
bash "$FLOW" replay p-new >/dev/null 2>&1
o="$(bash "$CORE/scripts/work.sh" p-new --archive --reason=t 2>&1)"
[[ "$o" != *"재생 화면이"* ]] && ok "G5d 재생 화면을 만든 뒤 → 이 검사로는 막지 않음" || bad "G5d [$(printf '%s' "$o" | tail -2)]"

echo "── G6 도구 앞 훅"
reset; start
EIN="$(jq -cn --arg p "$R/src/a.ts" --arg d "$R" '{tool_name:"Edit",session_id:"s1",cwd:$d,transcript_path:"",tool_input:{file_path:$p,old_string:"a",new_string:"b"}}')"
o="$(printf '%s' "$EIN" | SCV_GUARD_MODE=gate-any SCV_GUARD_SCRIPTS="$CORE/scripts" bash "$GUARD" 2>/dev/null)"
[[ "$o" == *'"permissionDecision":"deny"'*'SCV 흐름 그림 먼저'* ]] && ok "G6a 흐름 그림 없는 계획 · 쓰기 도구 → 도구 앞 거절" || bad "G6a [$o]"
TIN="$(jq -cn --arg p "$R/scv/promote/p-new/TRACE.jsonl" --arg d "$R" '{tool_name:"Write",session_id:"s1",cwd:$d,transcript_path:"",tool_input:{file_path:$p,content:"{}"}}')"
o="$(printf '%s' "$TIN" | SCV_GUARD_MODE=gate-write SCV_GUARD_SCRIPTS="$CORE/scripts" bash "$GUARD" 2>/dev/null)"
[[ "$o" == *'"permissionDecision":"deny"'*'TRACE.jsonl 은 기록기만 쓴다'* ]] && ok "G6b 기록 파일을 쓰기 도구로 직접 씀 → 거절" || bad "G6b [$o]"

echo "── G7 설정이 끔 · 표시 없는 계획"
reset; start
mkdir -p scv; printf '{ "SCV_REVIEW_VISUAL": "off" }\n' > scv/scv_settings.json
[[ -z "$(wgate "$R/src/a.ts")" ]] && ok "G7a 설정 off → 쓰기를 막지 않음" || bad "G7a [$(wgate "$R/src/a.ts")]"
printf 'b\n' > src/a.ts; wrote "$R/src/a.ts"
[[ -z "$(egate)" ]] && ok "G7b 설정 off → 질문을 막지 않음" || bad "G7b"
o="$(printf '%s' "$EIN" | SCV_GUARD_MODE=gate-any SCV_GUARD_SCRIPTS="$CORE/scripts" bash "$GUARD" 2>/dev/null)"
[[ "$o" != *'SCV 흐름 그림 먼저'* ]] && ok "G7c 설정 off → 도구 앞 훅도 이 검사로 막지 않음" || bad "G7c [$o]"
reset; start; rm -rf scv/promote/p-new
[[ -z "$(wgate "$R/src/a.ts")" ]] && ok "G7d 표시 없는 계획만 진행 중 → 쓰기를 막지 않음" || bad "G7d [$(wgate "$R/src/a.ts")]"
printf 'b\n' > src/a.ts; wrote "$R/src/a.ts"
[[ -z "$(egate)" ]] && ok "G7e 표시 없는 계획만 진행 중 → 질문을 막지 않음" || bad "G7e"
o="$(bash "$CORE/scripts/work.sh" p-old --archive --reason=t 2>&1)"
[[ "$o" != *"재생 화면이"* ]] && ok "G7f 표시 없는 계획의 보관 → 이 검사로 막지 않음" || bad "G7f"

echo "── G8 규칙 글과 설정 목록"
PM="$CORE/protocols/promote.md"; WM="$CORE/protocols/work.md"
grep -q 'flow.sh" page --flow' "$PM" && grep -q 'review_visual: replay' "$PM" && grep -q 'SCV_REVIEW_VISUAL' "$PM" && grep -q 'always let the script draw the picture' "$PM" \
  && ok "G8a 계획 쓰기: 윤곽 질문 전에 흐름 그림 · 승인 뒤 자료와 표시를 씀 · 끔이면 하지 않음" || bad "G8a"
grep -q 'flow.sh" run ' "$WM" && grep -q 'flow.sh" replay ' "$WM" && grep -q 'UNVISITED' "$WM" && grep -q '`SCV_REVIEW_VISUAL` is `off`' "$WM" \
  && ok "G8b 구현: 시험과 실행을 기록기로 · 끝 질문 전에 재생 화면 · 지나지 않은 칸을 보고" || bad "G8b"
grep -q 'SCV_REVIEW_VISUAL' "$CORE/scripts/lib/settings.sh" && jq -e '.SCV_REVIEW_VISUAL == "replay"' "$CORE/template/scv/scv_settings.example.json" >/dev/null 2>&1 \
  && ok "G8c 설정 목록과 예시 파일에 값이 있음(기본 replay)" || bad "G8c"

echo
[[ $fail -eq 0 ]] && echo "test-flow-gates: PASS" || echo "test-flow-gates: FAIL"
exit $fail
