#!/usr/bin/env bash
# test-flow-gates.sh — 검토 자료의 두 문: 흐름 그림 없는 계획의 첫 코드 쓰기, 재생 화면 없는 보관. 질문은 막지 않는다 (계획 20261206-wookiya1364-review-flow-replay-gallery).
#
# 왜: "꼭 보여야 한다"는 말은 안내만으로 지켜지지 않는다 — 자료가 없으면 도구 앞에서 막아야 한다. 그리고 막는 것만큼, 설정이
# 꺼졌거나 이 기능 전에 만든 계획(표시 없음)은 아무것도 막지 않는 것이 중요하다 — 지금 열려 있는 계획들이 멈추면 안 된다.
# G1 순수: 쓰기 판정 · G2 순수: 끝 판정 · G3 쓰기 앞 검사 · G4 선택 창은 막지 않음 · G5 보관 · G6 도구 앞 훅(쓰기 · 기록 파일 손 쓰기) ·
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

echo "── G2 순수: 재생 화면 없는 보관"
r="$(scv_flow_end_gate replay replay missing) $(scv_flow_end_gate replay replay stale) $(scv_flow_end_gate replay replay ok) $(scv_flow_end_gate flow replay missing) $(scv_flow_end_gate flow replay stale) $(scv_flow_end_gate replay flow missing) $(scv_flow_end_gate off replay missing) $(scv_flow_end_gate replay "" missing)"
[[ "$r" == "deny deny allow allow allow allow allow allow" ]] && ok "G2 없거나 낡음 → 막음 · 만듦 · 설정 flow(표시가 replay 여도) · 표시 flow · 끔 · 표시 없음 → 지나감" || bad "G2 $r"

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
asks() {  # 선택 창 호출 하나를 도구 앞 훅에 보낸다 → 훅의 답(막지 않으면 빈 값)
  jq -cn --arg d "$R" '{tool_name:"PickTool",session_id:"s1",cwd:$d,transcript_path:"",tool_input:{questions:[{question:"어느 쪽?"}]}}' \
    | SCV_GUARD_MODE=gate-any SCV_GUARD_SCRIPTS="$CORE/scripts" bash "$GUARD" 2>/dev/null
}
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

echo "── G4 선택 창은 막지 않음"
# 막았다가 같은 질문을 다시 보내게 하면 사람은 막힌 질문과 같은 질문을 두 번 본다 — 재생 화면이 없어도 질문은 바로 간다.
printf 'b\n' > src/a.ts; wrote "$R/src/a.ts"
printf '{ "SCV_ASK_MODE": "every", "SCV_REVIEW_VISUAL": "flow" }\n' > scv/scv_settings.json
o="$(asks)"; rm -f scv/scv_settings.json
[[ "$o" != *deny* ]] && ok "G4c 결정마다 묻기 · 설정 flow · 계획의 표시만 replay → 바로 지나감" || bad "G4c [$o]"
o="$(asks)"
[[ "$o" != *deny* ]] && ok "G4a 파일을 바꾼 뒤 재생 화면이 없는 채 질문 → 바로 지나감" || bad "G4a [$o]"
bash "$FLOW" run p-new --node a,b,c -- true >/dev/null 2>&1; bash "$FLOW" replay p-new >/dev/null 2>&1
sleep 1; bash "$FLOW" run p-new --node a,b,c -- true >/dev/null 2>&1
o="$(asks)"
[[ "$o" != *deny* ]] && ok "G4b 재생 화면이 기록보다 낡은 채 질문 → 바로 지나감" || bad "G4b [$o]"

echo "── G5 보관"
o="$(bash "$CORE/scripts/work.sh" p-new --archive --reason=t 2>&1)"; rc=$?
[[ $rc -ne 0 && -d scv/promote/p-new && "$o" == *"재생 화면이 기록보다 낡았다"* ]] && ok "G5a 낡은 재생 화면 → 보관 거절, 폴더는 그대로" || bad "G5a rc=$rc [$(printf '%s' "$o" | tail -2)]"
rm -f scv/promote/p-new/evidence/replay.html
o="$(bash "$CORE/scripts/work.sh" p-new --archive --reason=t 2>&1)"; rc=$?
[[ $rc -ne 0 && "$o" == *"재생 화면이 없다"* ]] && ok "G5b 재생 화면 없음 → 보관 거절" || bad "G5b rc=$rc"
o="$(bash "$CORE/scripts/work.sh" p-new --archive --reason=t 2>&1)"; rc=$?
[[ $rc -ne 0 && -d scv/promote/p-new ]] && ok "G5c 다시 보관해도 거절(재생 화면이 생길 때까지)" || bad "G5c"
cp -R scv/promote/p-new scv/promote/p-flow; printf '{ "SCV_REVIEW_VISUAL": "flow" }\n' > scv/scv_settings.json
o="$(bash "$CORE/scripts/work.sh" p-flow --archive --reason=t 2>&1)"; rc=$?; rm -f scv/scv_settings.json
[[ $rc -eq 0 && ! -d scv/promote/p-flow && -d scv/archive/p-flow ]] && ok "G5e 설정 flow · 계획의 표시만 replay · 재생 화면 없음 → 그대로 보관됨" || bad "G5e rc=$rc [$(printf '%s' "$o" | tail -2)]"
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
o="$(printf '%s' "$EIN" | SCV_GUARD_MODE=gate-any SCV_GUARD_SCRIPTS="$CORE/scripts" bash "$GUARD" 2>/dev/null)"
[[ "$o" != *'SCV 흐름 그림 먼저'* ]] && ok "G7c 설정 off → 도구 앞 훅도 이 검사로 막지 않음" || bad "G7c [$o]"
reset; start; rm -rf scv/promote/p-new
[[ -z "$(wgate "$R/src/a.ts")" ]] && ok "G7d 표시 없는 계획만 진행 중 → 쓰기를 막지 않음" || bad "G7d [$(wgate "$R/src/a.ts")]"
o="$(bash "$CORE/scripts/work.sh" p-old --archive --reason=t 2>&1)"
[[ "$o" != *"재생 화면이"* ]] && ok "G7f 표시 없는 계획의 보관 → 이 검사로 막지 않음" || bad "G7f"

echo "── G8 규칙 글과 설정 목록"
PM="$CORE/protocols/promote.md"; WM="$CORE/protocols/work.md"
grep -q 'flow.sh" page --flow' "$PM" && grep -q 'review_visual: replay' "$PM" && grep -q 'SCV_REVIEW_VISUAL' "$PM" && grep -q 'always let the script draw the picture' "$PM" \
  && ok "G8a 계획 쓰기: 윤곽 질문 전에 흐름 그림 · 승인 뒤 자료와 표시를 씀 · 끔이면 하지 않음" || bad "G8a"
grep -q 'flow.sh" run ' "$WM" && grep -q 'flow.sh" replay ' "$WM" && grep -q 'UNVISITED' "$WM" && grep -q 'Applies only when the project setting `SCV_REVIEW_VISUAL` is `replay` now' "$WM" \
  && ok "G8b 구현: 시험과 실행을 기록기로 · 끝 질문 전에 재생 화면 · 지나지 않은 칸을 보고" || bad "G8b"
grep -q 'SCV_REVIEW_VISUAL' "$CORE/scripts/lib/settings.sh" && jq -e '.SCV_REVIEW_VISUAL == "replay"' "$CORE/template/scv/scv_settings.example.json" >/dev/null 2>&1 \
  && ok "G8c 설정 목록과 예시 파일에 값이 있음(기본 replay)" || bad "G8c"
grep -q 'A new plan is written through this action' "$PM" && grep -q 'call the action' "$PM" \
  && ok "G8d 계획 쓰기: 표시 없는 새 계획 글은 한 번 거절되고 액션을 다시 부른다" || bad "G8d"

# 계획 20261206-wookiya1364-new-plan-needs-review-mark: 계획 쓰기 액션을 거치지 않고 쓴 새 계획은 표시가 없어 위의 문들을 모두
# 지나갔다 — 새 계획 글을 쓰는 자리에서 한 번 막는다. 막지 말아야 할 쓰기(이미 있는 계획 글 · 표시 있는 글 · 재전송 · 끔)가 더 많다.
# shellcheck source=../scripts/lib/turn-check.sh
source "$CORE/scripts/lib/turn-check.sh"

echo "── G9 순수: 새 계획 글의 쓰기"
r="$(scv_flow_plan_gate replay p-a no no 0) $(scv_flow_plan_gate flow p-a no no 0) $(scv_flow_plan_gate off p-a no no 0) $(scv_flow_plan_gate replay "" no no 0) $(scv_flow_plan_gate replay p-a yes no 0) $(scv_flow_plan_gate replay p-a no yes 0) $(scv_flow_plan_gate replay p-a no no 1)"
[[ "$r" == "deny deny allow allow allow allow allow" ]] && ok "G9a 표시 없는 새 계획 글 → 막음 · 끔 · 계획 글 아님 · 이미 있음 · 표시 있음 · 이미 막음 → 지나감" || bad "G9a $r"
r="[$(scv_flow_plan_path scv/promote/p-a/PLAN.md)] [$(scv_flow_plan_path ./scv/promote/p-a/PLAN.md)] [$(scv_flow_plan_path FE/scv/promote/p-a/PLAN.md FE/scv/promote)] [$(scv_flow_plan_path scv/promote/p-a/TESTS.md)] [$(scv_flow_plan_path scv/promote/p-a/sub/PLAN.md)] [$(scv_flow_plan_path scv/archive/p-a/PLAN.md)] [$(scv_flow_plan_path src/PLAN.md)]"
[[ "$r" == "[p-a] [p-a] [p-a] [] [] [] []" ]] && ok "G9b 경로: 계획 폴더 바로 아래의 계획 글만 폴더 이름을 냄" || bad "G9b $r"
r="$(scv_flow_plan_mark $'---\ntitle: a\nreview_visual: replay\n---\n# a') $(scv_flow_plan_mark $'---\nreview_visual: flow   # 흐름 그림만\n---') $(scv_flow_plan_mark $'---\ntitle: a\n---\n# a') $(scv_flow_plan_mark $'---\n# review_visual: replay\n---') $(scv_flow_plan_mark $'---\nreview_visual: off\n---') $(scv_flow_plan_mark "표시(review_visual: replay)가 있는 계획")"
[[ "$r" == "yes yes no no no no" ]] && ok "G9c 표시: 줄의 처음에 있는 flow · replay 만 셈(주석 줄 · 다른 값 · 글 속 낱말은 아님)" || bad "G9c $r"
r="[$(scv_tc_shell_plan_target "cat > scv/promote/p-a/PLAN.md <<'EOF'")] [$(scv_tc_shell_plan_target 'D=scv/promote/p-a; mkdir -p "$D" && cat > "$D/PLAN.md" <<EOF')] [$(scv_tc_shell_plan_target "printf x | tee -a /p/scv/promote/p-a/PLAN.md")] [$(scv_tc_shell_plan_target "cat scv/promote/p-a/PLAN.md")] [$(scv_tc_shell_plan_target "echo 'scv/promote/p-a/PLAN.md 를 고쳤음' > notes.txt")] [$(scv_tc_shell_plan_target "cat > scv/promote/p-a/TESTS.md <<EOF")]"
[[ "$r" == "[scv/promote/p-a/PLAN.md] [scv/promote/p-a/PLAN.md] [/p/scv/promote/p-a/PLAN.md] [] [] []" ]] && ok "G9d 셸: 쓰는 자리의 계획 글만 냄(읽기만 · 메모 속 경로 · 다른 파일은 아님)" || bad "G9d $r"

pgate() { printf '%s' "$2" | bash "$TC" plan-gate --session s1 ${1:+"$1"}; }
NOMARK="$(plan "직접 쓴 계획" "")"; MARKED="$(plan "액션이 쓴 계획" replay)"

echo "── G10 새 계획 글 앞 검사(쓰기 도구)"
reset; start
o="$(pgate "$R/scv/promote/p-x/PLAN.md" "$NOMARK")"
[[ "$o" == "[SCV 계획은 액션으로]"*"scv/promote/p-x/PLAN.md"*"계획 쓰기 액션(promote)을 지금 다시 불러"* ]] && ok "G10a 표시 없는 새 계획 글 → 거절 글(계획 글 경로 · 액션 안내)" || bad "G10a [$o]"
[[ -z "$(pgate "$R/scv/promote/p-x/PLAN.md" "$NOMARK")" ]] && ok "G10b 같은 계획 글을 다시 → 지나감(한 번만 막음)" || bad "G10b"
[[ -z "$(pgate "$R/scv/promote/p-y/PLAN.md" "$MARKED")" ]] && ok "G10c 표시가 있는 새 계획 글 → 지나감" || bad "G10c"
[[ -z "$(pgate "$R/scv/promote/p-old/PLAN.md" "$NOMARK")" ]] && ok "G10d 이미 있는 계획 글 → 지나감" || bad "G10d"
[[ -z "$(pgate "$R/scv/promote/p-z/TESTS.md" "$NOMARK")" && -z "$(pgate "$R/scv/archive/p-z/PLAN.md" "$NOMARK")" && -z "$(pgate /tmp/scv/promote/p-z/PLAN.md "$NOMARK")" ]] \
  && ok "G10e 계획 폴더의 다른 파일 · 보관 폴더 · 프로젝트 밖 → 지나감" || bad "G10e"
reset; start
mkdir -p scv; printf '{ "SCV_REVIEW_VISUAL": "off" }\n' > scv/scv_settings.json
[[ -z "$(pgate "$R/scv/promote/p-x/PLAN.md" "$NOMARK")" ]] && ok "G10f 설정 off → 막지 않음" || bad "G10f"

echo "── G11 새 계획 글 앞 검사(셸 명령)"
reset; start
SH1="mkdir -p scv/promote/p-s && cat > scv/promote/p-s/PLAN.md <<'EOF'"$'\n'"$NOMARK"$'\n'"EOF"
o="$(pgate "" "$SH1")"
[[ "$o" == "[SCV 계획은 액션으로]"*"scv/promote/p-s/PLAN.md"* ]] && ok "G11a 표시 없는 계획 글을 내보내는 명령 → 거절 글" || bad "G11a [$o]"
[[ -z "$(pgate "" "$SH1")" ]] && ok "G11b 같은 명령을 다시 → 지나감" || bad "G11b"
SH2="mkdir -p scv/promote/p-t && cat > scv/promote/p-t/PLAN.md <<'EOF'"$'\n'"$MARKED"$'\n'"EOF"
[[ -z "$(pgate "" "$SH2")" ]] && ok "G11c 표시 줄이 든 명령 → 지나감" || bad "G11c"
o="$(pgate "" 'D=scv/promote/p-u; mkdir -p "$D" && printf "# 계획\n" > "$D/PLAN.md"')"
[[ "$o" == *"scv/promote/p-u/PLAN.md"* ]] && ok "G11d 폴더를 변수에 담아 쓰는 명령 → 거절 글" || bad "G11d [$o]"
[[ -z "$(pgate "" "printf '\n- 덧붙임\n' >> scv/promote/p-old/PLAN.md")" ]] && ok "G11e 이미 있는 계획 글에 덧붙임 → 지나감" || bad "G11e"
[[ -z "$(pgate "" "cat scv/promote/p-v/PLAN.md; grep -n title scv/promote/p-old/PLAN.md > /tmp/t.txt")" ]] && ok "G11f 계획 글을 읽기만 하는 명령 → 지나감" || bad "G11f"

echo "── G12 도구 앞 훅(새 계획 글)"
reset; start
hook() { printf '%s' "$1" | SCV_GUARD_MODE=gate-any SCV_GUARD_SCRIPTS="$CORE/scripts" bash "$GUARD" 2>/dev/null; }
WIN="$(jq -cn --arg p "$R/scv/promote/p-h/PLAN.md" --arg d "$R" --arg c "$NOMARK" '{tool_name:"Write",session_id:"s1",cwd:$d,transcript_path:"",tool_input:{file_path:$p,content:$c}}')"
o="$(hook "$WIN")"
[[ "$o" == *'"permissionDecision":"deny"'*'SCV 계획은 액션으로'* ]] && ok "G12a 쓰기 도구로 표시 없는 새 계획 글 → 도구 앞 거절" || bad "G12a [$o]"
BIN="$(jq -cn --arg c "mkdir -p scv/promote/p-i && cat > scv/promote/p-i/PLAN.md <<'EOF'"$'\n'"$NOMARK"$'\n'"EOF" --arg d "$R" '{tool_name:"Bash",session_id:"s1",cwd:$d,transcript_path:"",tool_input:{command:$c}}')"
o="$(hook "$BIN")"
[[ "$o" == *'"permissionDecision":"deny"'*'SCV 계획은 액션으로'* ]] && ok "G12b 셸 도구로 표시 없는 새 계획 글 → 도구 앞 거절" || bad "G12b [$o]"
MIN="$(jq -cn --arg p "$R/scv/promote/p-j/PLAN.md" --arg d "$R" --arg c "$MARKED" '{tool_name:"Write",session_id:"s1",cwd:$d,transcript_path:"",tool_input:{file_path:$p,content:$c}}')"
o="$(hook "$MIN")"
[[ "$o" != *'SCV 계획은 액션으로'* ]] && ok "G12c 표시가 있는 새 계획 글 → 이 검사로 막지 않음" || bad "G12c [$o]"
reset; start
mkdir -p scv; printf '{ "SCV_REVIEW_VISUAL": "off" }\n' > scv/scv_settings.json
o="$(hook "$WIN")"
[[ "$o" != *'SCV 계획은 액션으로'* ]] && ok "G12d 설정 off → 도구 앞 훅도 이 검사로 막지 않음" || bad "G12d [$o]"

echo
[[ $fail -eq 0 ]] && echo "test-flow-gates: PASS" || echo "test-flow-gates: FAIL"
exit $fail
