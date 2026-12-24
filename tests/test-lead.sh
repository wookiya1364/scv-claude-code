#!/usr/bin/env bash
# test-lead.sh — 지휘 세션: 이 세션은 말을 받아 보내고, 계획의 단계는 뒤에서 도는 서브에이전트가 한다.
# 계획 20261215-wookiya1364-lead-session-routes-work 의 T1–T16 과 T21–T25(일하는 중에 온 추가 · 변경 · 삭제), T28–T29(넘긴 일의 끝 줄).
#   순수부 core/scripts/lib/lead.sh · 입구 core/scripts/lead.sh · 매 턴 훅 · 쓰기 판정 · 셸 판정 · 세션 시작 훅 · work 도우미.
# 실제 앱에서 보는 T17–T20 은 여기서 돌리지 않는다.
set -uo pipefail
CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LEAD="$CORE/scripts/lead.sh"
MP="$CORE/scripts/model-prompting.sh"
GUARD="$CORE/template/hooks/guard.sh"
PROMPT_HOOK="$CORE/template/hooks/on-user-prompt.sh"
START_HOOK="$CORE/template/hooks/on-session-start.sh"
FIX="$CORE/tests/fixtures/model-prompting"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-lead.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT
pass=0; failc=0
ok()  { echo "ok $1"; pass=$((pass + 1)); }
bad() { echo "✖ $1" >&2; failc=$((failc + 1)); }
eq()  { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 — 기대 [$2] 실제 [$3]"; fi; }
has() { if grep -qF -- "$2" <<<"$3"; then ok "$1"; else bad "$1 — [$2] 가 없다"; fi; }
hasnt() { if grep -qF -- "$2" <<<"$3"; then bad "$1 — [$2] 가 있다"; else ok "$1"; fi; }

# shellcheck disable=SC1091
source "$CORE/scripts/lib/switch.sh"
# shellcheck disable=SC1091
source "$CORE/scripts/lib/choices.sh"
# shellcheck disable=SC1091
source "$CORE/scripts/lib/plan-link.sh"
# shellcheck disable=SC1091
source "$CORE/scripts/lib/lead.sh" 2>/dev/null || echo "  (lib/lead.sh 가 아직 없다)"

T=$'\t'
unset CLAUDE_CODE_SESSION_ID SCV_LEAD SCV_LEAD_BUNDLE SCV_ASK_MODE 2>/dev/null || true
export CLAUDE_PLUGIN_ROOT="$CORE" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null SCV_TODAY=2026-12-15 GIT_AUTHOR_NAME="Hook User"

# 호스트 글 — 에이전트 도구가 있는 호스트 / 없는 호스트. 쓰기 판정 시험은 가이드 색인도 필요하다.
cp -R "$FIX/guides" "$WORK/guides"
{ cat "$FIX/profile.env"; printf 'SCV_PROMPTING_GUIDES=%s\nSCV_AUTO_PROMPT_TAGS=machine-event\nSCV_CHOICE_TOOL=PickTool\nSCV_LEAD_AGENT_TOOL=Agent\n' "$WORK/guides"; } > "$WORK/on.env"
{ cat "$FIX/profile.env"; printf 'SCV_PROMPTING_GUIDES=%s\nSCV_AUTO_PROMPT_TAGS=machine-event\nSCV_CHOICE_TOOL=PickTool\n' "$WORK/guides"; } > "$WORK/nokey.env"
export SCV_HOST_PROFILE="$WORK/on.env"

PLAN_TEXT="$(cat <<'EOF'
---
title: 데모
status: in_progress
lang: korean
---

# 데모

## Guardrails

- GUARD-ONE 결제 한도 검사는 건드리지 않는다
- GUARD-TWO 장부는 덧붙이기만 한다

## Exit criteria

- EXIT-ONE 모든 시험이 통과한다
- EXIT-TWO 끄면 아무것도 바뀌지 않는다

## Suggested path

1. STEP1 측정한다 — 측정 결과를 그림으로 남긴다
2. STEP2 시험을 먼저 쓴다 — 실패가 먼저 보이는 시험 파일
3. STEP3 장부를 만든다 — `a`
4. STEP4 판정을 만든다 — `b`
5. STEP5 글을 만든다 — `c`
6. STEP6 훅에 싣는다 — `d`
7. STEP7 문서를 고친다 — 문서를 고친다
8. STEP8 시험을 돌린다 — 결과를 그림으로 남긴다

## Related Documents
EOF
)"

new_repo() {  # <이름> → 저널이 있는 빈 저장소
  local d="$WORK/$1"; mkdir -p "$d/scv/journal" "$d/scv/promote/20261215-demo-lead" "$d/src"
  (cd "$d" && git init -q . 2>/dev/null)
  printf '{"session":"s1","protocol":1,"turn":3,"diag":"","diag_at":"","nonce":"abcd1234"}\n' > "$d/scv/journal/.help-state"
  printf '%s\n' "$PLAN_TEXT" > "$d/scv/promote/20261215-demo-lead/PLAN.md"
  printf '%s' "$d"
}
setting() { (cd "$1" && printf '{"%s": "%s"}\n' "$2" "$3" > scv/scv_settings.json); }
lead() { local d="$1"; shift; (cd "$d" && bash "$LEAD" "$@" 2>/dev/null); }
ledger() { cat "$1/scv/journal/.lead-ledger" 2>/dev/null || true; }
RW="Fix the login bug until the login test passes"
hook() { (cd "$1" && jq -cn --arg s "$2" --arg p "$3" '{prompt:$p,session_id:$s}' | bash "$PROMPT_HOOK" 2>/dev/null); }
sub_of() { printf 'goal | msg | fix the login bug\nfinish | msg | the login test passes\nscope | msg | %s\nsources | asked | which log? (recommended: app.log)\nrewrite | - | %s\n' "${1:-src/login.js 를 고친다}" "$RW"; }
reg() { (cd "$1" && sub_of "${3:-}" | bash "$MP" register --model vendor-model-a --session "$2" 2>/dev/null); }
gate_write() {  # <저장소> <세션> <대상> [에이전트] → 쓰기 판정 출력
  local a="${4:-}"
  (cd "$1" && jq -cn --arg c "$1" --arg s "$2" --arg f "$1/$3" --arg a "$a" \
       '{cwd:$c,session_id:$s,tool_name:"Write",tool_input:{file_path:$f}} + (if $a == "" then {} else {agent_id:$a} end)' \
     | SCV_GUARD_STATE="$WORK/gstate" SCV_GUARD_RULE_B=off SCV_GUARD_SCRIPTS="$CORE/scripts" SCV_GUARD_MODE=gate-write bash "$GUARD" 2>/dev/null)
}
gate_bash() {  # <저장소> <세션> <명령> [에이전트] → 셸 판정 출력
  local a="${4:-}"
  (cd "$1" && jq -cn --arg c "$1" --arg s "$2" --arg m "$3" --arg a "$a" \
       '{cwd:$c,session_id:$s,tool_name:"Bash",tool_input:{command:$m}} + (if $a == "" then {} else {agent_id:$a} end)' \
     | SCV_GUARD_STATE="$WORK/gstate" SCV_GUARD_RULE_B=off SCV_GUARD_SCRIPTS="$CORE/scripts" SCV_GUARD_MODE=gate-bash bash "$GUARD" 2>/dev/null)
}
denied() { grep -q '"permissionDecision":"deny"' <<<"$1"; }

echo "test-lead: $CORE"

# ---------- T1. 맡길지 직접 할지 ----------
miss=0; n=0
for s in on off ""; do for a in Agent ""; do for c in 0 1 2 8; do
  want=direct; [[ "$s" != off && -n "$a" && "$c" -ge 2 ]] && want=delegate
  got="$(scv_lead_should_delegate "$(scv_switch "$s")" "$a" "$c" 2>/dev/null)"; n=$((n + 1))
  [[ "$got" == "$want" ]] || { miss=$((miss + 1)); echo "      설정[$s] 에이전트[$a] 단계[$c] → [$got] (기대 $want)"; }
done; done; done
eq "T1 24개 조합이 표와 같다 (${n}개)" 0 "$miss"
eq "T1 알 수 없는 값은 켬으로 본다" delegate "$(scv_lead_should_delegate "$(scv_switch "maybe")" Agent 3 2>/dev/null)"
eq "T1 단계 수가 숫자가 아니면 직접 한다" direct "$(scv_lead_should_delegate on Agent "" 2>/dev/null)"

# ---------- T2. 묶음 나누기 ----------
eq "T2 4–10 을 3개씩" $'4-6\n7-9\n10' "$(scv_lead_bundles "4 5 6 7 8 9 10" 3 2>/dev/null)"
eq "T2 크기가 비면 3" $'4-6\n7-9\n10' "$(scv_lead_bundles "4 5 6 7 8 9 10" "" 2>/dev/null)"
eq "T2 크기가 숫자가 아니면 3" $'4-6\n7-9\n10' "$(scv_lead_bundles "4 5 6 7 8 9 10" "many" 2>/dev/null)"
eq "T2 이어지지 않는 번호는 쉼표로" $'4,5,7\n8' "$(scv_lead_bundles "4 5 7 8" 3 2>/dev/null)"
eq "T2 묶음 글을 번호로 되돌린다" "4 5 6" "$(scv_lead_bundle_numbers "4-6" 2>/dev/null)"
eq "T2 쉼표 묶음도 번호로" "4 5 7" "$(scv_lead_bundle_numbers "4,5,7" 2>/dev/null)"
eq "T2 끝나지 않은 단계만 남은 단계다" "2 3" "$(scv_lead_remaining $'1\tdone\tA\n2\t\tB\n3\tdoing\tC' 2>/dev/null)"

# ---------- T3. 에이전트에게 줄 글 ----------
G="$(scv_lead_plan_section "$PLAN_TEXT" "Guardrails" 2>/dev/null)"
X="$(scv_lead_plan_section "$PLAN_TEXT" "Exit criteria" 2>/dev/null)"
ROWS="$(scv_plan_steps "$PLAN_TEXT")"
BA="$(scv_lead_brief "$G" "$X" "$ROWS" "4-6" all "20261215-demo-lead" "demo_step" 2>/dev/null)"
BE="$(scv_lead_brief "$G" "$X" "$ROWS" "4-6" ends "20261215-demo-lead" "demo_step" 2>/dev/null)"
c=0
grep -qF "GUARD-ONE" <<<"$BA" && grep -qF "GUARD-TWO" <<<"$BA" && c=$((c + 1)) || echo "      (1) 금지 줄 전부"
grep -qF "EXIT-ONE" <<<"$BA" && grep -qF "EXIT-TWO" <<<"$BA" && c=$((c + 1)) || echo "      (2) 끝 조건"
grep -qF "STEP4" <<<"$BA" && grep -qF "STEP5" <<<"$BA" && grep -qF "STEP6" <<<"$BA" && c=$((c + 1)) || echo "      (3) 4 · 5 · 6 단계 줄"
grep -qF "review" <<<"$BA" && grep -qF "demo_step" <<<"$BA" && c=$((c + 1)) || echo "      (4) 단계 신호는 review 까지"
grep -qF "증거" <<<"$BA" && c=$((c + 1)) || echo "      (5) 단계마다 증거"
grep -qF "사람에게 묻지 않는다" <<<"$BA" && c=$((c + 1)) || echo "      (6) 사람에게 묻지 말 것"
grep -qF "멈추고 보고" <<<"$BA" && c=$((c + 1)) || echo "      (7) 되돌릴 수 없는 일 앞에서 멈추고 보고"
grep -qF "멈추고 물음과 보기를 보고" <<<"$BA" && grep -qF "추천 보기로 계속하고 끝 보고에 적" <<<"$BE" && c=$((c + 1)) || echo "      (8) 물음이 생겼을 때 할 일"
eq "T3 여덟 가지가 모두 있다" 8 "$c"
[[ -n "$BA" && "$BA" != "$BE" ]] && ok "T3 (8)의 글이 묻기 모드 두 값에서 다르다" || bad "T3 (8)의 글이 묻기 모드 두 값에서 다르다"
hasnt "T3 매번 모드의 글에 '추천 보기로 계속'이 없다" "추천 보기로 계속하고" "$BA"
eq "T3 맡지 않은 단계 줄 0개" 0 "$(grep -cE 'STEP(1|2|3|7|8)' <<<"$BA")"
R="$(new_repo t3)"; setting "$R" SCV_ASK_MODE every
O="$(lead "$R" brief scv/promote/20261215-demo-lead --bundle 4-6)"
has "T3 입구: 묻기 모드 매번 → 멈추고 물음과 보기를 보고" "멈추고 물음과 보기를 보고" "$O"
has "T3 입구: 계획 이름이 글에 있다" "20261215-demo-lead" "$O"

# ---------- T4. 장부 한 줄과 지금 상태 ----------
L=""
add() { L="$L$(scv_lead_ledger_row "$@" 2>/dev/null)"$'\n'; }
st() { scv_lead_ledger_state "$L" 2>/dev/null; }
add 띄움 100 s1 A P 4-6 "계획 P 의 4-6단계" "" ""
S1="$(st)"
has "T4 띄움 뒤 — 도는 에이전트 A" "worker${T}A${T}P${T}4-6${T}계획 P 의 4-6단계${T}100${T}running" "$S1"
add 전달 110 s1 A P 4-6 "" "" "색을 파랑으로"
S2="$(st)"
has "T4 전달 뒤 — 에이전트 A 는 그대로 돈다" "worker${T}A${T}P${T}4-6" "$S2"
eq "T4 전달 뒤 — 기다리는 허가 0" 0 "$(grep -c "^wait${T}" <<<"$S2")"
add "끝 보고" 120 s1 A P 4-6 "" "evidence/a.png" ""
S3="$(st)"
eq "T4 끝 보고 뒤 — 허가를 기다리는 일 1" 1 "$(grep -c "^wait${T}" <<<"$S3")"
has "T4 끝 보고 뒤 — 결과 확인을 기다린다" "wait${T}A${T}look${T}P${T}4-6" "$S3"
add "보여 줌" 130 s1 A P 4-6 "" "evidence/a.png" ""
S4="$(st)"
has "T4 보여 줌 뒤 — 에이전트의 상태가 shown" "${T}shown" "$S4"
eq "T4 보여 줌 뒤 — 허가를 기다리는 일 1" 1 "$(grep -c "^wait${T}" <<<"$S4")"
add 닫음 140 s1 A P 4-6 "" "" ""
S5="$(st)"
eq "T4 닫음 뒤 — 도는 에이전트 없음" 0 "$(grep -c "^worker${T}" <<<"$S5")"
eq "T4 닫음 뒤 — 기다리는 허가 0" 0 "$(grep -c "^wait${T}" <<<"$S5")"
has "T4 닫음 뒤 — 마지막 닫힌 단계 6" "closed${T}P${T}6" "$S5"
ROW="$(scv_lead_ledger_row forward 1 s1 A P 4-6 "" "" $'a\tb\nc' 2>/dev/null)"
eq "T4 탭 · 줄바꿈이 든 칸도 한 줄" 1 "$(printf '%s\n' "$ROW" | grep -c .)"
eq "T4 한 줄은 아홉 칸" 9 "$(printf '%s' "$ROW" | awk -F'\t' '{print NF}')"
eq "T4 한국어 종류 이름은 같은 줄이 된다" "$(scv_lead_ledger_row launch 1 s1 A P 4-6 x "" "" 2>/dev/null)" "$(scv_lead_ledger_row 띄움 1 s1 A P 4-6 x "" "" 2>/dev/null)"
eq "T4 모르는 종류는 줄을 만들지 않는다" "" "$(scv_lead_ledger_row whatever 1 s1 A P 4-6 x "" "" 2>/dev/null)"
# 다른 세션의 줄은 이 세션의 상태에 섞이지 않는다 — 비운 뒤의 새 세션은 넘겨받은 줄(adopt)로 잇는다
L2="$L$(scv_lead_ledger_row launch 200 s2 B Q 1-3 "계획 Q" "" "" 2>/dev/null)"$'\n'
eq "T4 세션 s1 의 줄만 고른다" 0 "$(scv_lead_ledger_rows "$L2" "$(scv_lead_sessions "$L2" s1 2>/dev/null)" "" 2>/dev/null | grep -c "${T}s2${T}")"
L3="$L2$(scv_lead_ledger_row adopt 300 s3 "" "" "" "" "" s2 2>/dev/null)"$'\n'
eq "T4 넘겨받은 세션의 줄이 이어진다" "s3 s2" "$(scv_lead_sessions "$L3" s3 2>/dev/null)"
has "T4 넘겨받은 뒤 — 도는 에이전트 B" "worker${T}B${T}Q" "$(scv_lead_ledger_state "$(scv_lead_ledger_rows "$L3" "$(scv_lead_sessions "$L3" s3 2>/dev/null)" "" 2>/dev/null)" 2>/dev/null)"

# ---------- T5. 새 말의 세 갈래가 매 턴 글에 실린다 ----------
TX="$(scv_lead_turn_text "$S1" "/x/lead.sh" "" 0 "" "$(scv_lead_rules_text Agent)" 2>/dev/null)"
c=0
grep -qF "A" <<<"$TX" && grep -qF "계획 P" <<<"$TX" && grep -qF "4-6단계" <<<"$TX" && c=$((c + 1)) || echo "      (1) 에이전트 이름 · 계획 · 단계"
grep -qF "전달" <<<"$TX" && c=$((c + 1)) || echo "      (2) 바꾸는 말은 전달"
grep -qF "새 에이전트를 뒤에서 띄운다" <<<"$TX" && c=$((c + 1)) || echo "      (3) 다른 일은 새 에이전트에게 맡김"
grep -qF "바로 답" <<<"$TX" && c=$((c + 1)) || echo "      (4) 질문은 바로 답"
eq "T5 에이전트 · 계획 · 단계와 세 갈래" 4 "$c"
eq "T5 겹치는 말 · 일 · 질문 · 사람에게 묻는 일의 네 줄" 4 "$(grep -c '^- ' <<<"$TX")"
eq "T5 에이전트가 없으면 0바이트" 0 "$(scv_lead_turn_text "$S5" "/x/lead.sh" 2>/dev/null | wc -c | tr -d ' ')"
eq "T5 빈 상태도 0바이트" 0 "$(scv_lead_turn_text "" "/x/lead.sh" 2>/dev/null | wc -c | tr -d ' ')"
R="$(new_repo t5)"
lead "$R" row launch --session s1 --agent A --plan 20261215-demo-lead --steps 4-6 --scope "계획의 4-6단계" >/dev/null
O="$(hook "$R" s1 "색을 파랑으로 바꿔")"
has "T5 매 턴 훅에 실린다" "[SCV 지휘]" "$O"
has "T5 매 턴 훅 — 도는 에이전트의 단계" "4-6단계" "$O"
O="$(hook "$R" other-session "안녕")"
hasnt "T5 다른 세션의 턴에는 이 세션의 에이전트가 실리지 않는다" "도는 에이전트:" "$O"

# ---------- T6. 증거 없는 끝 보고는 돌려보낸다 ----------
eq "T6 그림 있음(묶음 시작 뒤) → ok" "ok" "$(scv_lead_report_check 100 "evidence/a.png${T}1${T}png${T}150" 2>/dev/null)"
O="$(scv_lead_report_check 100 "evidence/none.png${T}0${T}png${T}0" 2>/dev/null)"
[[ "$O" == back:* && "$O" == *"없음"* ]] && ok "T6 파일 없음 → back · 없음" || bad "T6 파일 없음 → [$O]"
O="$(scv_lead_report_check 100 "src/a.js${T}1${T}js${T}150" 2>/dev/null)"
[[ "$O" == back:* && "$O" == *"증거가 아닌 종류"* ]] && ok "T6 코드 파일 → back · 증거가 아닌 종류" || bad "T6 코드 파일 → [$O]"
O="$(scv_lead_report_check 100 "evidence/old.png${T}1${T}png${T}50" 2>/dev/null)"
[[ "$O" == back:* && "$O" == *"묶음 전의 파일"* ]] && ok "T6 묶음 전의 그림 → back · 묶음 전의 파일" || bad "T6 묶음 전의 그림 → [$O]"
O="$(scv_lead_report_check 100 "" 2>/dev/null)"
[[ "$O" == back:* ]] && ok "T6 증거 경로가 없으면 back" || bad "T6 증거 경로 없음 → [$O]"
R="$(new_repo t6)"
lead "$R" row launch --session s1 --agent A --plan 20261215-demo-lead --steps 4-6 --scope "계획의 4-6단계" >/dev/null
mkdir -p "$R/scv/promote/20261215-demo-lead/evidence"; printf '<svg/>' > "$R/scv/promote/20261215-demo-lead/evidence/step-4.svg"; printf 'x' > "$R/src/a.js"
eq "T6 입구: 방금 만든 그림 → ok" "ok" "$(lead "$R" report-check --session s1 --agent A scv/promote/20261215-demo-lead/evidence/step-4.svg)"
eq "T6 입구: ok 면 끝 보고 줄이 적힌다" 1 "$(ledger "$R" | grep -c "^report${T}")"
O="$(lead "$R" report-check --session s1 --agent A src/a.js)"
[[ "$O" == back:* ]] && ok "T6 입구: 코드 파일 → back" || bad "T6 입구: 코드 파일 → [$O]"
eq "T6 입구: back 이면 끝 보고 줄을 더 적지 않는다" 1 "$(ledger "$R" | grep -c "^report${T}")"

# ---------- T7. 묻는 때는 묻기 모드를 따른다 ----------
miss=0; n=0
chk() { n=$((n + 1)); local got; got="$(scv_lead_ask_route "$1" "$2" "$3" 2>/dev/null)"; [[ "$got" == "$4" ]] || { miss=$((miss + 1)); echo "      모드[$1] 종류[$2] 계속[$3] → [$got] (기대 $4)"; }; }
chk all first 1 ask;  chk all bundle 1 ask;  chk all question 1 ask;  chk all irreversible 1 ask;  chk all irreversible 0 ask;  chk all end 1 ask
chk ends first 1 ask; chk ends bundle 1 show; chk ends question 1 pick; chk ends irreversible 1 defer; chk ends irreversible 0 ask; chk ends end 1 ask
eq "T7 12개 조합이 기대와 같다 (${n}개)" 0 "$miss"
eq "T7 묻기 모드 값이 없으면 처음과 끝만" show "$(scv_lead_ask_route "$(scv_ask_mode "")" bundle 1 2>/dev/null)"
eq "T7 처음과 끝만 — 묶음 끝의 선택 창 호출은 지금처럼 거절" deny "$(scv_ask_midwork ends 3 0)"
eq "T7 매번 — 묶음 끝의 선택 창 호출은 지금처럼 통과" allow "$(scv_ask_midwork all 3 0)"
R="$(new_repo t7)"
eq "T7 입구: 설정이 없으면 묶음 끝은 보여 주기만" show "$(lead "$R" ask-route bundle)"
setting "$R" SCV_ASK_MODE every
eq "T7 입구: 매번이면 묶음 끝도 묻는다" ask "$(lead "$R" ask-route bundle)"
eq "T7 입구: 매번이면 에이전트의 물음도 묻는다" ask "$(lead "$R" ask-route question)"

# ---------- T8. 되돌릴 수 없는 일 알아보기 ----------
k() { scv_lead_irreversible_kind "$1" 2>/dev/null; }
c=0
[[ "$(k 'gh pr create --title "x" --body "y"')" == pr ]] && c=$((c + 1)) || echo "      PR 만들기 → [$(k 'gh pr create --title "x" --body "y"')]"
[[ "$(k 'git push origin feat/x')" == push ]] && c=$((c + 1)) || echo "      푸시 → [$(k 'git push origin feat/x')]"
[[ "$(k 'gh release create v1.0.0 --notes x')" == release ]] && c=$((c + 1)) || echo "      릴리스 → [$(k 'gh release create v1.0.0 --notes x')]"
[[ "$(k 'rm -rf src/old')" == delete ]] && c=$((c + 1)) || echo "      지우기 → [$(k 'rm -rf src/old')]"
[[ -z "$(k 'bash core/tests/test-lead.sh')" ]] && c=$((c + 1)) || echo "      시험 돌리기 → [$(k 'bash core/tests/test-lead.sh')]"
[[ -z "$(k 'cat README.md')" ]] && c=$((c + 1)) || echo "      파일 읽기 → [$(k 'cat README.md')]"
[[ -z "$(k 'git commit -m "feat: x"')" ]] && c=$((c + 1)) || echo "      커밋 → [$(k 'git commit -m "feat: x"')]"
eq "T8 일곱 답이 기대와 같다" 7 "$c"
eq "T8 폴더를 옮겨 간 뒤의 푸시" push "$(k 'cd /x && git -C /x push origin main')"
eq "T8 임시로 치워 두기는 푸시가 아니다" "" "$(k 'git stash push -m wip')"
eq "T8 임시 폴더의 파일 지우기는 세지 않는다" "" "$(k 'rm -rf /tmp/scv-x/a "/private/tmp/b"')"
eq "T8 임시 폴더와 프로젝트 파일을 함께 지우면 지우기다" delete "$(k 'rm -f /tmp/a src/b.js')"
eq "T8 글 안의 낱말은 명령이 아니다" "" "$(k 'echo "git push 는 나중에"')"
eq "T8 이어 쓴 명령의 뒤쪽도 본다" pr "$(k 'git add -A; git commit -m x && gh pr create --fill')"
eq "T8 PR 도우미" pr "$(k 'bash /p/scripts/pr-helper.sh 20261215-demo')"
eq "T8 가지 지우기" delete "$(k 'git branch -D old-work')"
eq "T8 따라가지 않는 파일 모두 지우기" delete "$(k 'git clean -fd')"
eq "T8 고친 것을 버리고 되돌리기" delete "$(k 'git reset --hard HEAD~1')"
eq "T8 릴리스가 푸시보다 먼저다" release "$(k 'git push origin main && gh release create v2')"

# ---------- T9. 허가 없이는 거절, 허가는 그 일 하나만 ----------
R="$(new_repo t9)"
lead "$R" row launch --session s1 --agent A --plan 20261215-demo-lead --steps 4-6 --scope "계획의 4-6단계" >/dev/null
O="$(lead "$R" gate-cmd --session s1 --agent A --command 'gh pr create --fill')"
[[ -n "$O" ]] && grep -qF "멈추고 보고하라" <<<"$O" && ok "T9 (가) 허가 없이 pr → 거절 · 멈추고 보고하라" || bad "T9 (가) 허가 없이 pr → [$O]"
lead "$R" row stop --session s1 --agent A --plan 20261215-demo-lead --steps 4-6 --act pr >/dev/null
TD="$(cd "$R" && bash "$MP" session --session s1 2>/dev/null | sed -n 's/^TURN_DIR: //p')"; [[ -n "$TD" ]] || TD="scv/journal/.help-turns/s1"
case "$TD" in /*) ANS="$TD/.help-answered" ;; *) ANS="$R/$TD/.help-answered" ;; esac
mkdir -p "$(dirname "$ANS")"; printf 'x' > "$ANS"
lead "$R" row permit --session s1 --agent A --act pr --answer "PR 을 만들어도 됨" >/dev/null
eq "T9 (나) pr 허가 뒤 pr → 통과" "" "$(lead "$R" gate-cmd --session s1 --agent A --command 'gh pr create --fill')"
O="$(lead "$R" gate-cmd --session s1 --agent A --command 'gh pr create --fill')"
[[ -n "$O" ]] && ok "T9 (다) 같은 허가로 한 번 더 → 거절" || bad "T9 (다) 같은 허가로 한 번 더 → 통과함"
lead "$R" row stop --session s1 --agent A --plan 20261215-demo-lead --steps 4-6 --act pr >/dev/null
printf 'x' > "$ANS"
lead "$R" row permit --session s1 --agent A --act pr --answer "한 번 더 허가" >/dev/null
O="$(lead "$R" gate-cmd --session s1 --agent A --command 'gh release create v1')"
[[ -n "$O" ]] && ok "T9 (라) pr 허가로 release → 거절" || bad "T9 (라) pr 허가로 release → 통과함"
eq "T9 (마) 이 세션 자신의 pr 은 대상이 아니다" "" "$(lead "$R" gate-cmd --session s1 --agent "" --command 'gh pr create --fill')"
eq "T9 되돌릴 수 없는 일이 아닌 명령은 의견 없음" "" "$(lead "$R" gate-cmd --session s1 --agent A --command 'bash core/tests/test-lead.sh')"
O="$(gate_bash "$R" s1 'git push origin main' A)"
denied "$O" && grep -qF "멈추고 보고하라" <<<"$O" && ok "T9 셸 판정 훅 — 에이전트의 푸시는 허가 없이 거절" || bad "T9 셸 판정 훅 — 에이전트의 푸시: [$O]"
O="$(gate_bash "$R" s1 'git push origin main')"
! denied "$O" && ok "T9 셸 판정 훅 — 이 세션 자신의 푸시는 지금처럼" || bad "T9 셸 판정 훅 — 이 세션 자신의 푸시가 거절됨"
O="$(gate_bash "$R" s1 'ls -la' A)"
! denied "$O" && ok "T9 셸 판정 훅 — 에이전트의 보통 명령은 통과" || bad "T9 셸 판정 훅 — 에이전트의 ls 가 거절됨"
R2="$(new_repo t9b)"
O="$(gate_bash "$R2" s1 'git push origin main' A)"
! denied "$O" && ok "T9 장부가 없는 세션의 에이전트는 지금처럼" || bad "T9 장부가 없는데 거절됨"

# ---------- T10. 허가 줄은 선택 창의 답 뒤에만 적힌다 ----------
R="$(new_repo t10)"
lead "$R" row launch --session s1 --agent A --plan 20261215-demo-lead --steps 4-6 --scope "계획의 4-6단계" >/dev/null
lead "$R" row stop --session s1 --agent A --plan 20261215-demo-lead --steps 4-6 --act delete >/dev/null
O="$(lead "$R" row permit --session s1 --agent A --act delete --answer "지워도 됨")"; RC=$?
eq "T10 답 기록이 없으면 허가 줄을 쓰지 않는다" 0 "$(ledger "$R" | grep -c "^permit${T}")"
has "T10 적지 못한 까닭을 말한다 — 선택 창의 답이 없다" "선택 창의 답이 없다" "$O"
eq "T10 적지 못하면 3으로 끝난다" 3 "$RC"
TD="$(cd "$R" && bash "$MP" session --session s1 2>/dev/null | sed -n 's/^TURN_DIR: //p')"; [[ -n "$TD" ]] || TD="scv/journal/.help-turns/s1"
case "$TD" in /*) ANS="$TD/.help-answered" ;; *) ANS="$R/$TD/.help-answered" ;; esac
mkdir -p "$(dirname "$ANS")"; printf 'x' > "$ANS"; touch -t 200001010000 "$ANS"
lead "$R" row permit --session s1 --agent A --act delete --answer "지워도 됨" >/dev/null
eq "T10 멈춤 보고보다 앞선 답으로는 쓰지 않는다" 0 "$(ledger "$R" | grep -c "^permit${T}")"
printf 'x' > "$ANS"
ANSWER='지워도 됨 — "old" 폴더만 (Recommended)'
O="$(lead "$R" row permit --session s1 --agent A --act delete --answer "$ANSWER")"
eq "T10 멈춤 보고 뒤에 온 답이 있으면 적힌다" 1 "$(ledger "$R" | grep -c "^permit${T}")"
has "T10 전달 글에 사람의 답 원문이 그대로 있다" "$ANSWER" "$O"
has "T10 순수함수의 전달 글에도 원문이 그대로" "$ANSWER" "$(scv_lead_permit_line "$ANSWER" delete 2>/dev/null)"
O="$(lead "$R" row permit --session s1 --agent A --act push --answer "푸시도")"; RC=$?
eq "T10 멈춤 보고가 없는 일의 허가는 쓰지 않는다" 1 "$(ledger "$R" | grep -c "^permit${T}")"
has "T10 적지 못한 까닭을 말한다 — 그 일로 멈춰 있지 않다" "멈춰 있지 않다" "$O"
eq "T10 멈춤 보고가 없으면 3으로 끝난다" 3 "$RC"

# ---------- T11. 에이전트가 일하는 중에 "변경 없음" 등록이 와도 에이전트의 쓰기는 통과한다 ----------
R="$(new_repo t11)"; hook "$R" s1 "지금 어디까지 했어?" >/dev/null; reg "$R" s1 "변경 없음 — 상태만 보고" >/dev/null
O="$(gate_write "$R" s1 src/a.js agent-7)"
denied "$O" && ok "T11 (앞) 띄움 줄이 없으면 지금처럼 거절" || bad "T11 (앞) 띄움 줄이 없는데 통과함"
lead "$R" row launch --session s1 --agent agent-7 --plan 20261215-demo-lead --steps 4-6 --scope "계획 20261215-demo-lead 의 4-6단계: src 를 고친다" >/dev/null
O="$(gate_write "$R" s1 src/a.js agent-7)"
! denied "$O" && ok "T11 에이전트 A → 통과" || bad "T11 에이전트 A 의 쓰기가 거절됨: $O"
O="$(gate_write "$R" s1 src/a.js)"
denied "$O" && ok "T11 이 세션 자신 → 지금처럼 거절" || bad "T11 이 세션 자신의 쓰기가 통과함"
O="$(gate_write "$R" s1 src/a.js agent-other)"
denied "$O" && ok "T11 띄움 줄이 없는 다른 에이전트 → 지금처럼 거절" || bad "T11 다른 에이전트의 쓰기가 통과함"
lead "$R" row close --session s1 --agent agent-7 --plan 20261215-demo-lead --steps 4-6 >/dev/null
O="$(gate_write "$R" s1 src/a.js agent-7)"
denied "$O" && grep -qF "하위 에이전트" <<<"$O" && ok "T11 띄움 줄이 닫힌 뒤 → 지금처럼 거절" || bad "T11 닫힌 뒤: $O"
R="$(new_repo t11off)"; setting "$R" SCV_LEAD off; hook "$R" s1 "지금 어디까지 했어?" >/dev/null; reg "$R" s1 "변경 없음 — 상태만 보고" >/dev/null
printf 'launch\t1\ts1\tagent-7\tP\t4-6\tsrc 를 고친다\t-\t-\n' > "$R/scv/journal/.lead-ledger"
O="$(gate_write "$R" s1 src/a.js agent-7)"
denied "$O" && ok "T11 지휘를 끄면 지금처럼 거절" || bad "T11 지휘를 껐는데 통과함"

# ---------- T12. 압축 · 비우기 뒤 다시 싣기 ----------
R="$(new_repo t12)"
lead "$R" row launch --session s1 --agent A --plan 20261215-demo-lead --steps 1-3 --scope "계획의 1-3단계" >/dev/null
lead "$R" row close --session s1 --agent A --plan 20261215-demo-lead --steps 1-3 >/dev/null
lead "$R" row launch --session s1 --agent A --plan 20261215-demo-lead --steps 4-6 --scope "계획의 4-6단계" >/dev/null
lead "$R" row stop --session s1 --agent A --plan 20261215-demo-lead --steps 4-6 --act pr >/dev/null
start() { (cd "$1" && bash "$START_HOOK" 2>/dev/null <<<"$2"); }
for src in compact clear resume; do
  O="$(start "$R" "{\"source\":\"$src\",\"session_id\":\"s1\"}")"
  c=0
  grep -qF "도는 에이전트" <<<"$O" && c=$((c + 1)); grep -qF "허가를 기다리는 일" <<<"$O" && c=$((c + 1)); grep -qF "마지막 닫힌 단계" <<<"$O" && grep -qF "3단계" <<<"$O" && c=$((c + 1))
  eq "T12 $src 뒤 — 도는 에이전트 · 기다리는 허가 · 마지막 닫힌 단계" 3 "$c"
done
printf '%s\n' '{"type":"derived-from","sessions":[{"id":"s1"}]}' '{"type":"user"}' > "$WORK/tr-s2.jsonl"
O="$(start "$R" "{\"source\":\"clear\",\"session_id\":\"s2\",\"transcript_path\":\"$WORK/tr-s2.jsonl\"}")"
has "T12 비운 뒤 새 세션 번호 — 앞 세션의 에이전트를 넘겨받는다" "도는 에이전트" "$O"
eq "T12 넘겨받은 줄이 장부에 한 줄" 1 "$(ledger "$R" | grep -c "^adopt${T}")"
R2="$(new_repo t12empty)"
O="$(start "$R2" '{"source":"compact","session_id":"s1"}')"
has "T12 장부가 비어도 맡기는 규칙은 실린다" "도구를 쓰는 일은 모두 에이전트가" "$O"
hasnt "T12 장부가 비었으면 상태는 0줄" "비우기 전의 지휘 상태다" "$O"
has "T12 순수함수 — 다시 싣는 글" "도는 에이전트" "$(scv_lead_recap "$S1" "" 2>/dev/null)"
eq "T12 순수함수 — 빈 상태는 빈 글" "" "$(scv_lead_recap "" "" 2>/dev/null)"

# ---------- T13. 세션으로 맡길 때 먼저 알린다 ----------
N="$(scv_lead_session_notice 132 2>/dev/null)"
eq "T13 한 줄" 1 "$(printf '%s\n' "$N" | grep -c .)"
has "T13 턴이 끝난 뒤에 닿는다" "그 세션의 턴이 끝난 뒤에 닿는다" "$N"
has "T13 132초" "132" "$N"
has "T13 입구" "132" "$(lead "$WORK" session-notice 132)"

# ---------- T14. 끄면 아무것도 바뀌지 않고, 설정이 없으면 켜진다 ----------
head_of() { (cd "$1" && bash "$CORE/scripts/work.sh" 20261215-demo-lead 2>/dev/null); }
R="$(new_repo t14on)"
O="$(head_of "$R")"
eq "T14 설정이 없으면(호스트 열쇠 있음) LEAD 줄 1개" 1 "$(grep -c '^LEAD:' <<<"$O")"
LL="$(grep '^LEAD:' <<<"$O" || true)"
has "T14 LEAD 줄 — 묶음" "1-3 4-6 7-8" "$LL"
has "T14 LEAD 줄 — 비용" "토큰 약 7만" "$LL"
has "T14 LEAD 줄 — 끄는 법" "SCV_LEAD=off" "$LL"
R="$(new_repo t14off)"; setting "$R" SCV_LEAD off
eq "T14 끄면 LEAD 줄이 없다" 0 "$(head_of "$R" | grep -c '^LEAD:')"
R="$(new_repo t14nokey)"
eq "T14 호스트 열쇠가 없으면 LEAD 줄이 없다" 0 "$(SCV_HOST_PROFILE="$WORK/nokey.env" head_of "$R" | grep -c '^LEAD:')"
R="$(new_repo t14bundle)"; setting "$R" SCV_LEAD_BUNDLE 4
has "T14 묶음 크기 설정을 따른다" "1-4 5-8" "$(head_of "$R" | grep '^LEAD:')"
# 매 턴 글 — 끈 경우 · 열쇠 없는 경우는 장부가 없는 경우(이 기능 전)와 글자까지 같다
ROWL=$'launch\t1\ts1\tA\t20261215-demo-lead\t4-6\t계획의 4-6단계\t-\t-'
Rb="$(new_repo same)"; BASE="$(hook "$Rb" s1 "안녕")"
rm -rf "$Rb"; Rb="$(new_repo same)"; setting "$Rb" SCV_LEAD off; BASE_OFF="$(hook "$Rb" s1 "안녕")"
rm -rf "$Rb"; Rb="$(new_repo same)"; setting "$Rb" SCV_LEAD off; printf '%s\n' "$ROWL" > "$Rb/scv/journal/.lead-ledger"; OFF="$(hook "$Rb" s1 "안녕")"
rm -rf "$Rb"; Rb="$(new_repo same)"; printf '%s\n' "$ROWL" > "$Rb/scv/journal/.lead-ledger"; NOKEY="$(SCV_HOST_PROFILE="$WORK/nokey.env" hook "$Rb" s1 "안녕")"
rm -rf "$Rb"; Rb="$(new_repo same)"; BASE_NOKEY="$(SCV_HOST_PROFILE="$WORK/nokey.env" hook "$Rb" s1 "안녕")"
rm -rf "$Rb"; Rb="$(new_repo same)"; printf '%s\n' "$ROWL" > "$Rb/scv/journal/.lead-ledger"; ON="$(hook "$Rb" s1 "안녕")"
[[ -n "$BASE_OFF" && "$OFF" == "$BASE_OFF" ]] && ok "T14 끄면 매 턴 글이 글자까지 같다" || bad "T14 끈 경우의 매 턴 글이 다르다"
[[ -n "$BASE_NOKEY" && "$NOKEY" == "$BASE_NOKEY" ]] && ok "T14 호스트 열쇠가 없으면 매 턴 글이 글자까지 같다" || bad "T14 열쇠 없는 경우의 매 턴 글이 다르다"
[[ "$ON" != "$BASE" ]] && grep -qF "[SCV 지휘]" <<<"$ON" && ok "T14 켜져 있고 에이전트가 돌면 매 턴 글에 실린다" || bad "T14 켠 경우에 지휘 글이 없다"
has "T14 에이전트가 없어도 켜져 있으면 맡기는 규칙이 실린다" "[SCV 지휘]" "$BASE"
Rb="$(new_repo t14start)"; setting "$Rb" SCV_LEAD off; printf '%s\n' "$ROWL" > "$Rb/scv/journal/.lead-ledger"
eq "T14 끄면 다시 싣는 글도 없다" 0 "$(start "$Rb" '{"source":"compact","session_id":"s1"}' | grep -c "SCV 지휘")"
eq "T14 끄면 셸 판정도 의견이 없다" "" "$(lead "$Rb" gate-cmd --session s1 --agent A --command 'git push')"
eq "T14 끄면 장부에 쓰지 않는다" 1 "$(lead "$Rb" row forward --session s1 --agent A --note x >/dev/null; ledger "$Rb" | grep -c .)"

# ---------- T15. 매 턴 글의 시간 ----------
R="$(new_repo t15)"
{ i=0; while (( i < 49 )); do a=$((i * 3 + 1)); b=$((a + 2)); t=$((1000 + i * 10))
    printf 'launch\t%s\ts1\tA\tP\t%s-%s\t계획 P 의 %s-%s단계\t-\t-\n' "$t" "$a" "$b" "$a" "$b"
    printf 'report\t%s\ts1\tA\tP\t%s-%s\tlook\tevidence/step-%s.png\t-\n' "$((t + 1))" "$a" "$b" "$a"
    printf 'shown\t%s\ts1\tA\tP\t%s-%s\t-\tevidence/step-%s.png\t-\n' "$((t + 2))" "$a" "$b" "$a"
    printf 'close\t%s\ts1\tA\tP\t%s-%s\t-\t-\t-\n' "$((t + 3))" "$a" "$b"
    i=$((i + 1)); done
  printf 'launch\t2000\ts1\tA\tP\t148-150\t계획 P 의 148-150단계\t-\t-\n'
  printf 'forward\t2001\ts1\tA\tP\t148-150\t-\t-\t색을 파랑으로\n'
  printf 'launch\t2002\ts9\tZ\tQ\t1-3\t다른 세션\t-\t-\n'
  printf 'forward\t2003\ts9\tZ\tQ\t1-3\t-\t-\t다른 세션의 말\n'; } > "$R/scv/journal/.lead-ledger"
eq "T15 장부 200줄" 200 "$(ledger "$R" | grep -c .)"
O="$(lead "$R" turn --session s1)"
has "T15 200줄 장부에서도 지금 도는 에이전트만 싣는다" "148-150단계" "$O"
# 판정은 작은 장부(4줄)의 몇 배인가로 한다: 한 번의 값도, 두 값의 차이도 검사 기계의 속도를 따라 흔들린다(같은 코드가 같은
# 종류의 검사 기계에서 +26 ms 와 +37 ms 로 측정됐다 — 51/25 ms 와 64/27 ms). 배수는 기계가 느려져도 같이 느려지므로 같은 코드가
# 같은 판정을 받는다. 줄마다 프로그램을 띄우던 때는 5배였다(149 ms). 한 번의 값과 차이는 적어 둔다.
Rs="$(new_repo t15s)"
{ printf 'launch\t1000\ts1\tA\tP\t1-3\t계획 P 의 1-3단계\t-\t-\n'
  printf 'forward\t1001\ts1\tA\tP\t1-3\t-\t-\t색을 파랑으로\n'
  printf 'launch\t1002\ts9\tZ\tQ\t1-3\t다른 세션\t-\t-\n'
  printf 'forward\t1003\ts9\tZ\tQ\t1-3\t-\t-\t다른 세션의 말\n'; } > "$Rs/scv/journal/.lead-ledger"
has "T15 작은 장부도 도는 에이전트를 싣는다" "1-3단계" "$(lead "$Rs" turn --session s1)"
cpu_ms() {  # <저장소> → 매 턴 글 한 번의 CPU 시간(ms, 20번 평균)
  local tm
  TIMEFORMAT='%U %S'
  tm="$( { time (cd "$1" && i=0; while (( i < 20 )); do bash "$LEAD" turn --session s1 >/dev/null 2>&1; i=$((i + 1)); done) ; } 2>&1 | tail -1)"
  awk -v t="$tm" 'BEGIN { split(t, a, " "); printf "%d", (a[1] + a[2]) * 1000 / 20 }'
}
MS_S="$(cpu_ms "$Rs")"; MS="$(cpu_ms "$R")"
echo "  · 매 턴 글 한 번의 CPU 시간: 장부 200줄 ${MS} ms · 장부 4줄 ${MS_S} ms (20번 평균)"
MS_D="?"; [[ "$MS" =~ ^[0-9]+$ && "$MS_S" =~ ^[0-9]+$ ]] && MS_D=$((MS - MS_S))
if [[ "$MS_D" != "?" ]] && (( MS_S > 0 && MS <= MS_S * 3 )); then
  ok "T15 장부가 200줄이어도 한 번의 CPU 시간이 4줄의 3배를 넘지 않는다 (${MS} ms · ${MS_S} ms · +${MS_D} ms)"
else
  bad "T15 장부 200줄의 CPU 시간이 4줄의 3배를 넘는다 — ${MS} ms · ${MS_S} ms(또는 측정하지 못함)"
fi

# ---------- T16. 호스트 열쇠 세 곳 ----------
VH="$CORE/../tools/validate-host-profile.sh"; MZ="$CORE/../tools/materialize-profile.sh"; FXE="$CORE/../tests/fixtures/codex.env"
eq "T16 읽기 — 열쇠가 있는 호스트" "Agent" "$(SCV_HOST_PROFILE="$WORK/on.env" bash -c 'source "$1/scripts/lib/host-profile.sh"; printf "%s" "${SCV_LEAD_AGENT_TOOL:-}"' _ "$CORE" 2>/dev/null)"
eq "T16 읽기 — 열쇠가 없는 호스트는 꺼진 것으로" "" "$(SCV_HOST_PROFILE="$WORK/nokey.env" bash -c 'source "$1/scripts/lib/host-profile.sh"; printf "%s" "${SCV_LEAD_AGENT_TOOL:-}"' _ "$CORE" 2>/dev/null)"
if [[ -f "$VH" && -f "$MZ" && -f "$FXE" ]]; then
  { cat "$FXE"; printf 'SCV_LEAD_AGENT_TOOL=Agent\n'; } > "$WORK/good.env"
  { cat "$FXE"; printf 'SCV_LEAD_AGENT_TOOL=two words\n'; } > "$WORK/badv.env"
  bash "$VH" --profile "$WORK/good.env" >/dev/null 2>&1 && ok "T16 검사 — 새 열쇠를 안다" || bad "T16 검사 — 새 열쇠를 모른다"
  bash "$VH" --profile "$WORK/badv.env" >/dev/null 2>&1 && bad "T16 검사 — 도구 이름이 아닌 값을 받았다" || ok "T16 검사 — 도구 이름이 아닌 값은 거절"
  bash "$VH" --profile "$FXE" >/dev/null 2>&1 && ok "T16 검사 — 열쇠가 없는 호스트도 통과" || bad "T16 검사 — 열쇠가 없는 호스트가 떨어진다"
  mkdir -p "$WORK/mcore"; cp -R "$CORE/." "$WORK/mcore/"
  bash "$MZ" --root "$WORK/mcore" --profile "$WORK/good.env" >/dev/null 2>&1
  grep -qx 'SCV_LEAD_AGENT_TOOL=Agent' "$WORK/mcore/host-profile.env" 2>/dev/null && ok "T16 만들기 — 새 열쇠가 실린다" || bad "T16 만들기 — 새 열쇠가 실리지 않는다"
  rm -rf "$WORK/mcore2"; mkdir -p "$WORK/mcore2"; cp -R "$CORE/." "$WORK/mcore2/"
  bash "$MZ" --root "$WORK/mcore2" --profile "$FXE" >/dev/null 2>&1
  grep -q '^SCV_LEAD_AGENT_TOOL=' "$WORK/mcore2/host-profile.env" 2>/dev/null && bad "T16 만들기 — 없는 열쇠를 빈 값으로 만들어 넣었다" || ok "T16 만들기 — 없는 열쇠는 쓰지 않는다"
else
  echo "  · (래퍼 도구가 이 나무에 없음 — 검사 · 만들기 생략)"
fi

# ---------- T21. 일하는 중에 온 추가 · 변경 · 삭제를 어디로 보내는가 ----------
miss=0; n=0
for k in add change delete; do for m in own plan ""; do for s in done todo ""; do
  if [[ "$m" == own ]]; then want=first; [[ "$k" == add ]] && want=after
  elif [[ "$s" == todo ]]; then want=plan
  elif [[ "$m" == plan ]]; then want=first; [[ "$k" == add ]] && want=after
  else want=launch; fi
  got="$(scv_lead_route "$k" "$m" "$s" 2>/dev/null)"; n=$((n + 1))
  [[ "$got" == "$want" ]] || { miss=$((miss + 1)); echo "      갈래[$k] 연관[$m] 단계[$s] → [$got] (기대 $want)"; }
done; done; done
eq "T21 27개 조합이 표와 같다 (${n}개)" 0 "$miss"
c=0
for pair in "추가=add" "add=add" "변경=change" "change=change" "삭제=delete" "delete=delete"; do
  [[ "$(scv_lead_change_kind "${pair%%=*}" 2>/dev/null)" == "${pair#*=}" ]] && c=$((c + 1)) || echo "      낱말 ${pair%%=*}"
done
eq "T21 여섯 낱말이 갈래 이름이 된다" 6 "$c"
eq "T21 모르는 낱말은 빈 글" "" "$(scv_lead_change_kind rename 2>/dev/null)"
eq "T21 모르는 갈래는 보내지 않는다" "" "$(scv_lead_route rename own todo 2>/dev/null)"
ST2="worker${T}A${T}P${T}1-3${T}범위${T}1${T}running"$'\n'"worker${T}B${T}Q${T}1-3${T}범위${T}2${T}running"
eq "T21 그 단계를 맡은 에이전트를 고른다" "A${T}own" "$(scv_lead_related "$ST2" P 2 2>/dev/null)"
eq "T21 맡은 에이전트가 없으면 같은 계획의 에이전트" "A${T}plan" "$(scv_lead_related "$ST2" P 5 2>/dev/null)"
eq "T21 다른 계획의 에이전트는 고르지 않는다" "" "$(scv_lead_related "$ST2" R 2 2>/dev/null)"
eq "T21 끝 표시가 있는 단계는 끝남" done "$(scv_lead_step_state $'1\tdone\tA\n2\t\tB' "" P 1 2>/dev/null)"
eq "T21 닫힌 묶음 안의 단계는 끝남" done "$(scv_lead_step_state $'1\t\tA\n2\t\tB' "closed${T}P${T}3" P 2 2>/dev/null)"
eq "T21 표시가 없는 단계는 아직" todo "$(scv_lead_step_state $'1\t\tA\n2\t\tB' "" P 2 2>/dev/null)"
eq "T21 계획에 없는 단계는 모름" "" "$(scv_lead_step_state $'1\t\tA' "" P 9 2>/dev/null)"

# ---------- T22. 연관 에이전트 하나만 받고, 이 세션은 바로 돌아온다 ----------
R="$(new_repo t22)"
mkdir -p "$R/scv/promote/20261215-demo-two"; printf '%s\n' "$PLAN_TEXT" > "$R/scv/promote/20261215-demo-two/PLAN.md"
PD1=scv/promote/20261215-demo-lead; PD2=scv/promote/20261215-demo-two
lead "$R" row launch --session s1 --agent A --plan 20261215-demo-lead --steps 1-3 --scope "계획 하나의 1-3단계" >/dev/null
lead "$R" row launch --session s1 --agent B --plan 20261215-demo-two --steps 1-3 --scope "계획 둘의 1-3단계" >/dev/null
codes=0
O1="$(lead "$R" route "$PD1" --session s1 --kind change --step 2 --note "색을 파랑으로")"; codes=$((codes + $?))
eq "T22 첫 말 뒤 — 다른 에이전트 B 는 아무 말도 받지 않았다" 0 "$(ledger "$R" | grep -c "^forward${T}[0-9]*${T}s1${T}B${T}")"
O2="$(lead "$R" route "$PD1" --session s1 --kind 추가 --step 2 --note "제목도 굵게")"; codes=$((codes + $?))
O3="$(lead "$R" route "$PD2" --session s1 --kind delete --step 1 --files notes/c.txt --note "메모 c 를 지워")"; codes=$((codes + $?))
eq "T22 넘기는 명령 세 번의 종료 코드 합" 0 "$codes"
eq "T22 에이전트 A 의 전달 줄 2개" 2 "$(ledger "$R" | grep -c "^forward${T}[0-9]*${T}s1${T}A${T}")"
eq "T22 에이전트 B 의 전달 줄 1개" 1 "$(ledger "$R" | grep -c "^forward${T}[0-9]*${T}s1${T}B${T}")"
has "T22 변경은 맡은 에이전트 A 에게, 먼저" "ROUTE: first | agent: A" "$O1"
has "T22 추가는 맡은 에이전트 A 에게, 하던 뒤" "ROUTE: after | agent: A" "$O2"
has "T22 다른 계획의 삭제는 에이전트 B 에게, 먼저" "ROUTE: first | agent: B" "$O3"
c=0
for o in "$O1" "$O2" "$O3"; do grep -q '^SAY: ' <<<"$o" && grep -q '^NEXT: ' <<<"$o" && c=$((c + 1)); done
eq "T22 세 번 모두 전달할 글과 다음 할 일이 나온다" 3 "$c"
has "T22 전달 줄에 갈래가 적힌다" "${T}change${T}-${T}색을 파랑으로" "$(ledger "$R")"
eq "T22 지울 허가 줄은 에이전트 B 에게 1개" 1 "$(ledger "$R" | grep -c "^grant${T}[0-9]*${T}s1${T}B${T}.*${T}notes/c.txt${T}")"
eq "T22 넘긴 뒤에도 도는 에이전트 2" 2 "$(lead "$R" state --session s1 | grep -c "^worker${T}.*${T}running$")"
O="$(lead "$R" route "$PD1" --session s1 --kind change --step 5 --note "다섯째 단계의 이름을 바꿔")"
has "T22 아직 시작 전 단계는 계획 글만" "ROUTE: plan" "$O"
hasnt "T22 계획 글만일 때는 전달할 글이 없다" "SAY:" "$O"
eq "T22 계획 글만일 때는 전달 줄이 늘지 않는다" 3 "$(ledger "$R" | grep -c "^forward${T}")"
R2="$(new_repo t22b)"
mkdir -p "$R2/scv/promote/20261215-demo-two"; printf '%s\n' "$PLAN_TEXT" > "$R2/scv/promote/20261215-demo-two/PLAN.md"
lead "$R2" row launch --session s1 --agent A --plan 20261215-demo-lead --steps 1-3 --scope "계획 하나의 1-3단계" >/dev/null
O="$(lead "$R2" route "$PD2" --session s1 --kind change --note "끝난 기능의 색을 바꿔")"
has "T22 그 계획에 도는 에이전트가 없으면 새 에이전트" "ROUTE: launch" "$O"
eq "T22 새 에이전트일 때는 에이전트 A 에게 보내지 않는다" 0 "$(ledger "$R2" | grep -c "^forward${T}")"
O="$(lead "$R2" route "$PD1" --session s1 --kind rename --step 2 --note "x")"; rc=$?
eq "T22 모르는 갈래는 종료 코드 3" 3 "$rc"
has "T22 모르는 갈래는 까닭을 말한다" "넘기지 않음" "$O"

# ---------- T23. 연관 에이전트에게 전달할 글 ----------
W="색을 파랑으로"
FA="$(scv_lead_forward_text add "$W" "" 2 2>/dev/null)"
FC="$(scv_lead_forward_text change "$W" "" 2 2>/dev/null)"
FD="$(scv_lead_forward_text delete "$W" "notes/c.txt" 2 2>/dev/null)"
FN="$(scv_lead_forward_text delete "$W" "" 2 2>/dev/null)"
c=0
grep -qF "하던 단계를 마친 뒤" <<<"$FA" && c=$((c + 1)) || echo "      (1) 추가 — 하던 단계를 마친 뒤"
grep -qF "하던 일을 내려놓고" <<<"$FC" && grep -qF "돌아간다" <<<"$FC" && c=$((c + 1)) || echo "      (2) 변경 — 내려놓고 · 돌아간다"
grep -qF "이 요청이 곧 허가" <<<"$FD" && c=$((c + 1)) || echo "      (3) 삭제 — 이 요청이 곧 허가"
grep -qF "notes/c.txt" <<<"$FD" && c=$((c + 1)) || echo "      (4) 삭제 — 지울 파일"
grep -qF "$W" <<<"$FA" && grep -qF "$W" <<<"$FC" && grep -qF "$W" <<<"$FD" && c=$((c + 1)) || echo "      (5) 받은 말이 글자 그대로"
grep -qF "지우기 앞에서 멈추고 보고" <<<"$FN" && c=$((c + 1)) || echo "      (6) 파일 없는 삭제 — 멈추고 보고"
hasd=0; grep -qF "이 요청이 곧 허가" <<<"$FN" && hasd=1
[[ "$hasd" -eq 0 ]] && c=$((c + 1)) || echo "      (7) 파일 없는 삭제에는 허가 글이 없다"
eq "T23 전달할 글의 일곱 가지" 7 "$c"
eq "T23 모르는 갈래는 글을 만들지 않는다" "" "$(scv_lead_forward_text rename "$W" "" "" 2>/dev/null)"

# ---------- T24. 삭제 요청이 곧 허가 — 적힌 파일만, 한 번만 ----------
R="$(new_repo t24)"
mkdir -p "$R/notes"; printf 'a\n' > "$R/notes/a.txt"; printf 'c\n' > "$R/notes/c.txt"
lead "$R" row launch --session s1 --agent A --plan 20261215-demo-lead --steps 1-3 --scope "계획 하나의 1-3단계" >/dev/null
lead "$R" row launch --session s1 --agent B --plan 20261215-demo-two --steps 1-3 --scope "계획 둘의 1-3단계" >/dev/null
lead "$R" route "$PD1" --session s1 --kind delete --step 2 --files "notes/c.txt notes/*.bak ../x" --note "메모 c 를 지워" >/dev/null
gc() { lead "$R" gate-cmd --session s1 --agent "$1" --cwd "$R" --command "$2"; }
grants() { lead "$R" state --session s1 | grep -c "^grant${T}"; }
eq "T24 선택 창의 답 기록은 없다" 0 "$(find "$R/scv/journal" -name '.help-answered' 2>/dev/null | grep -c .)"
eq "T24 무늬 · 윗 폴더 경로는 지울 허가가 되지 않는다(허가 1개)" 1 "$(grants)"
tp=0; tr=0
O="$(gc B 'rm notes/c.txt')"; [[ -n "$O" ]] && grep -qF "멈추고 보고하라" <<<"$O" && tr=$((tr + 1)) || echo "      (아) 다른 에이전트 B 의 지우기 → [$O]"
O="$(gc A 'rm notes/c.txt')"; [[ -z "$O" ]] && tp=$((tp + 1)) || echo "      (가) 허가받은 파일 → [$O]"
eq "T24 (가) 뒤 — 허가를 썼다는 줄 1개" 1 "$(ledger "$R" | grep -c "^use${T}[0-9]*${T}s1${T}A${T}.*${T}grant${T}-${T}notes/c.txt$")"
eq "T24 (가) 뒤 — 남은 지울 허가 0개" 0 "$(grants)"
O="$(gc A 'rm notes/c.txt')"; [[ -n "$O" ]] && grep -qF "멈추고 보고하라" <<<"$O" && tr=$((tr + 1)) || echo "      (나) 같은 파일을 한 번 더 → [$O]"
# 허가가 살아 있을 때에도 허가 밖의 지우기는 거절된다 — 같은 삭제 요청을 한 번 더 넘겨 허가를 다시 둔다.
lead "$R" route "$PD1" --session s1 --kind delete --step 2 --files notes/c.txt --note "메모 c 를 지워" >/dev/null
for pair in "(다)=rm notes/a.txt" "(라)=rm notes/*.txt" "(마)=cd notes && rm c.txt" "(바)=git clean -fd" "(사)=git push origin main"; do
  O="$(gc A "${pair#*=}")"
  [[ -n "$O" ]] && grep -qF "멈추고 보고하라" <<<"$O" && tr=$((tr + 1)) || echo "      ${pair%%=*} ${pair#*=} → [$O]"
done
eq "T24 통과 1" 1 "$tp"
eq "T24 거절 7" 7 "$tr"
eq "T24 거절된 명령은 허가를 쓰지 않는다(남은 허가 1개)" 1 "$(grants)"
O="$(gc A 'bash /x/scripts/lead.sh route scv/promote/20261215-demo-lead --session s1 --kind delete --files notes/a.txt --note x')"
has "T24 에이전트는 넘기는 명령을 스스로 실행하지 못한다" "지휘 세션만 실행한다" "$O"
O="$(lead "$R" row grant --session s1 --agent A --scope notes/a.txt)"; rc=$?
eq "T24 줄 하나로는 지울 허가를 적지 못한다(종료 코드 3)" 3 "$rc"
eq "T24 그 뒤에도 남은 허가 1개" 1 "$(grants)"
O="$(gate_bash "$R" s1 'rm notes/a.txt' A)"
denied "$O" && ok "T24 셸 판정 훅 — 허가에 없는 파일은 거절" || bad "T24 셸 판정 훅 — 허가에 없는 파일이 통과함: [$O]"
O="$(gate_bash "$R" s1 'rm notes/c.txt' A)"
! denied "$O" && ok "T24 셸 판정 훅 — 허가받은 파일은 통과" || bad "T24 셸 판정 훅 — 허가받은 파일이 거절됨: [$O]"
eq "T24 셸 판정 훅으로 지나간 뒤 남은 허가 0개" 0 "$(grants)"
GS="grant${T}A${T}notes/c.txt"$'\n'"grant${T}A${T}old/"
eq "T24 아래 폴더에서 지워도 같은 파일로 본다" "notes/c.txt" "$(scv_lead_delete_covered 'rm -f ./c.txt' "$GS" A /r /r/notes 2>/dev/null)"
eq "T24 폴더 허가는 그 폴더와 그 아래를 덮는다" "old/" "$(scv_lead_delete_covered 'rm -rf old old/x.txt' "$GS" A /r /r 2>/dev/null)"
eq "T24 허가에 없는 파일이 섞이면 전부 거절" "" "$(scv_lead_delete_covered 'rm notes/c.txt notes/a.txt' "$GS" A /r /r 2>/dev/null)"
eq "T24 프로젝트 밖 경로는 덮지 않는다" "" "$(scv_lead_delete_covered 'rm notes/c.txt /etc/hosts' "$GS" A /r /r 2>/dev/null)"
eq "T24 윗 폴더로 나가는 경로는 덮지 않는다" "" "$(scv_lead_delete_covered 'rm notes/../notes/c.txt' "$GS" A /r /r 2>/dev/null)"
eq "T24 변수가 든 경로는 덮지 않는다" "" "$(scv_lead_delete_covered 'F=notes/c.txt; rm "$F"' "$GS" A /r /r 2>/dev/null)"
eq "T24 허가 경로 — 폴더는 끝의 / 를 지킨다" "notes/" "$(scv_lead_grant_path ./notes/ /r 2>/dev/null)"
eq "T24 허가 경로 — 프로젝트 안의 절대 경로는 줄인다" "notes/c.txt" "$(scv_lead_grant_path /r/notes/c.txt /r 2>/dev/null)"
eq "T24 허가 경로 — 프로젝트 전체는 허가가 되지 않는다" "" "$(scv_lead_grant_path ./ /r 2>/dev/null)"
eq "T24 허가 경로 — 프로젝트 밖은 허가가 되지 않는다" "" "$(scv_lead_grant_path /etc/hosts /r 2>/dev/null)"

# ---------- T25. 매 턴 글과 에이전트의 글에 새 규칙이 실린다 ----------
TX="$(scv_lead_turn_text "$S1" "/x/lead.sh" s1 0 "" "$(scv_lead_rules_text Agent)" 2>/dev/null)"
c=0
grep -qF '"/x/lead.sh" route ' <<<"$TX" && c=$((c + 1)) || echo "      (1) 매 턴 글 — 넘기는 명령"
grep -qF -- "--kind add|change|delete" <<<"$TX" && c=$((c + 1)) || echo "      (2) 매 턴 글 — 세 갈래의 이름"
grep -qF "그 에이전트 하나에게 이어 말하고" <<<"$TX" && c=$((c + 1)) || echo "      (3) 매 턴 글 — 연관 에이전트 하나"
grep -qF "[SCV 지휘 · 추가] 로 시작하는 말을 받으면: 하던 단계를 마친 뒤" <<<"$BA" && c=$((c + 1)) || echo "      (4) 에이전트의 글 — 추가는 하던 뒤"
grep -qF "[SCV 지휘 · 변경] · [SCV 지휘 · 삭제] 로 시작하는 말을 받으면: 하던 일을 내려놓고" <<<"$BA" && c=$((c + 1)) || echo "      (5) 에이전트의 글 — 변경 · 삭제는 먼저"
grep -qF "그 파일만 rm 으로" <<<"$BA" && c=$((c + 1)) || echo "      (6) 에이전트의 글 — 적힌 파일만"
eq "T25 여섯 낱말이 모두 있다" 6 "$c"
eq "T25 매 턴 글의 갈래는 네 줄" 4 "$(grep -c '^- ' <<<"$TX")"
eq "T25 에이전트의 글은 두 묻기 모드에 모두 새 규칙이 있다" 2 "$(printf '%s\n%s\n' "$BA" "$BE" | grep -c "SCV 지휘 · 추가")"

# ---------- T28. 넘긴 일의 끝 줄 — 열린 전달이 있을 때 한 번만 ----------
FR="forward${T}1${T}s1${T}A${T}P${T}1-3${T}delete${T}-${T}지워"
eq "T28 열린 삭제 전달 → delete" delete "$(scv_lead_forward_done "$FR" A delete 2>/dev/null)"
eq "T28 끝 줄이 있으면 열린 것이 없다" "" "$(scv_lead_forward_done "$FR"$'\n'"finish${T}2${T}s1${T}A${T}P${T}1-3${T}delete${T}-${T}-" A delete 2>/dev/null)"
eq "T28 갈래를 주지 않으면 가장 먼저 넘긴 것" add "$(scv_lead_forward_done "forward${T}1${T}s1${T}A${T}P${T}1-3${T}add${T}-${T}x"$'\n'"forward${T}2${T}s1${T}A${T}P${T}1-3${T}change${T}-${T}y" A "" 2>/dev/null)"
eq "T28 갈래가 다르면 열린 것이 없다" "" "$(scv_lead_forward_done "$FR" A add 2>/dev/null)"
eq "T28 다른 에이전트의 전달은 세지 않는다" "" "$(scv_lead_forward_done "$FR" B delete 2>/dev/null)"
eq "T28 같은 갈래 둘 가운데 하나만 끝나면 하나가 남는다" change "$(scv_lead_forward_done "forward${T}1${T}s1${T}A${T}P${T}1-3${T}change${T}-${T}x"$'\n'"forward${T}2${T}s1${T}A${T}P${T}1-3${T}change${T}-${T}y"$'\n'"finish${T}3${T}s1${T}A${T}P${T}1-3${T}change${T}-${T}-" A change 2>/dev/null)"
eq "T28 끝 줄의 종류 이름" finish "$(scv_lead_kind "넘긴 일 끝" 2>/dev/null)"
R="$(new_repo t28)"
mkdir -p "$R/notes"; printf 'c\n' > "$R/notes/c.txt"
lead "$R" row launch --session s1 --agent A --plan 20261215-demo-lead --steps 1-3 --scope "계획 하나의 1-3단계" >/dev/null
lead "$R" row launch --session s1 --agent B --plan 20261215-demo-two --steps 1-3 --scope "계획 둘의 1-3단계" >/dev/null
fins() { ledger "$R" | grep -c "^finish${T}"; }
O="$(lead "$R" forward-done --session s1 --agent A --kind delete)"; rc=$?
eq "T28 넘긴 일이 없으면 종료 코드 3" 3 "$rc"
has "T28 넘긴 일이 없으면 까닭을 말한다" "끝 줄을 적지 않음" "$O"
eq "T28 넘긴 일이 없으면 끝 줄 0개" 0 "$(fins)"
SAYD="$(lead "$R" route "$PD1" --session s1 --kind delete --step 2 --files notes/c.txt --note "메모 c 를 지워" | sed -n 's/^SAY: //p')"
O="$(lead "$R" forward-done --session s1 --agent B --kind delete)"; rc=$?
eq "T28 다른 에이전트 B 는 끝 줄을 적지 못한다(종료 코드 3)" 3 "$rc"
O="$(lead "$R" forward-done --session s1 --agent A --kind delete)"; rc=$?
eq "T28 열린 삭제 전달 → 종료 코드 0" 0 "$rc"
has "T28 적었다는 줄" "DONE: delete | agent: A" "$O"
eq "T28 끝 줄 1개 — 에이전트 · 계획 · 묶음 · 갈래가 적힌다" 1 "$(ledger "$R" | grep -c "^finish${T}[0-9]*${T}s1${T}A${T}20261215-demo-lead${T}1-3${T}delete${T}-${T}-$")"
O="$(lead "$R" forward-done --session s1 --agent A --kind delete)"; rc=$?
eq "T28 같은 일을 한 번 더 → 종료 코드 3" 3 "$rc"
eq "T28 한 번 더 해도 끝 줄은 1개" 1 "$(fins)"
lead "$R" route "$PD1" --session s1 --kind add --step 2 --note "메모 d 도 만들어" >/dev/null
O="$(lead "$R" forward-done --session s1 --agent A --kind change)"; rc=$?
eq "T28 갈래가 다르면 종료 코드 3" 3 "$rc"
O="$(lead "$R" forward-done --session s1 --agent A --kind rename)"; rc=$?
eq "T28 모르는 갈래는 종료 코드 3" 3 "$rc"
eq "T28 거절된 뒤에도 끝 줄은 1개" 1 "$(fins)"
O="$(cd "$R" && SCV_HOST_PROFILE="$WORK/nokey.env" bash "$LEAD" forward-done --session s1 --agent A 2>/dev/null)"; rc=$?
eq "T28 갈래 없이 · 호스트 글에 열쇠가 없는 셸에서도 열린 추가를 끝낸다" "0 2" "$rc $(fins)"
eq "T28 끝 줄 뒤에도 에이전트 둘은 도는 중이다" 2 "$(lead "$R" state --session s1 | grep -c "^worker${T}.*${T}running$")"

# ---------- T29. 넘기는 글의 끝 명령 · 에이전트 글의 규칙 · 끝 명령은 막히지 않는다 ----------
has "T29 넘기는 글에 끝 명령이 있다" "forward-done --session s1 --agent A --kind delete" "$SAYD"
has "T29 끝 명령은 기록 폴더를 절대 경로로 싣는다" "/t28/scv/journal\" bash \"$LEAD\" forward-done" "$SAYD"
eq "T29 끝 명령은 넘기는 글의 맨 끝에 한 번" 1 "$(grep -o "forward-done" <<<"$SAYD" | grep -c .)"
hasnt "T29 경로 · 세션 · 에이전트를 주지 않으면 끝 명령을 붙이지 않는다" "forward-done" "$(scv_lead_forward_text add "$W" "" 2 2>/dev/null)"
eq "T29 에이전트의 글은 두 묻기 모드에 모두 끝 명령 규칙이 있다" 2 "$(printf '%s\n%s\n' "$BA" "$BE" | grep -c "끝 명령을 그대로 한 번 실행한다")"
R="$(new_repo t29)"
mkdir -p "$R/notes" "$WORK/elsewhere"; printf 'c\n' > "$R/notes/c.txt"
lead "$R" row launch --session s1 --agent A --plan 20261215-demo-lead --steps 1-3 --scope "계획 하나의 1-3단계" >/dev/null
SAYD="$(lead "$R" route "$PD1" --session s1 --kind delete --step 2 --files notes/c.txt --note "메모 c 를 지워" | sed -n 's/^SAY: //p')"
ENDCMD="${SAYD##*끝 명령을 한 번 실행한다: }"
O="$(lead "$R" gate-cmd --session s1 --agent A --cwd "$R" --command "$ENDCMD")"
eq "T29 끝 명령은 에이전트의 명령 판정에 막히지 않는다" "" "$O"
O="$(gate_bash "$R" s1 "$ENDCMD" A)"
! denied "$O" && ok "T29 셸 판정 훅 — 끝 명령은 통과" || bad "T29 셸 판정 훅 — 끝 명령이 거절됨: [$O]"
eq "T29 판정만으로는 끝 줄이 적히지 않는다" 0 "$(ledger "$R" | grep -c "^finish${T}")"
O="$(cd "$WORK/elsewhere" && bash -c "$ENDCMD" 2>/dev/null)"; rc=$?
eq "T29 넘기는 글의 끝 명령을 다른 폴더에서 그대로 실행 → 종료 코드 0" 0 "$rc"
eq "T29 그 실행으로 이 저장소의 기록에 끝 줄 1개" 1 "$(ledger "$R" | grep -c "^finish${T}[0-9]*${T}s1${T}A${T}.*${T}delete${T}")"
eq "T29 지울 허가는 끝 줄과 따로다(남은 허가 1개)" 1 "$(lead "$R" state --session s1 | grep -c "^grant${T}")"

# T37 — 모델이 row launch 를 잊어도 에이전트를 띄운 훅이 띄움 줄을 적는다(SCV 창에 에이전트가 보이게)
eq "T37 글에서 계획과 묶음을 찾는다" "20261215-a-b${T}4-6" "$(scv_lead_launch_guess "계획 scv/promote/20261215-a-b 의 4~6단계를 끝까지" "20261215-a-b")"
eq "T37 가장 긴 계획 이름 · 단계 하나" "20261215-a-b${T}7" "$(scv_lead_launch_guess "20261215-a-b 의 7단계" $'20261215-a\n20261215-a-b')"
eq "T37 글에 먼저 나온 계획 · 4 · 6단계 꼴(뒤의 참고 계획이 더 길어도)" "20261215-c-d${T}4,6" "$(scv_lead_launch_guess $'너는 계획 scv/promote/20261215-c-d 의 4 · 6단계 그림을 받는다.\n참고: scv/promote/20261130-a-much-longer-name/PROMPTS.md' $'20261130-a-much-longer-name\n20261215-c-d')"
eq "T37 계획이 없는 글이면 아무것도 내지 않는다" "" "$(scv_lead_launch_guess "그림 경로를 찾아라" "20261215-a-b")"
AGENT_HOOK="$CORE/template/hooks/on-agent-launch.sh"
agent_hook() { (cd "$1" && jq -cn --arg s "$2" --arg a "$3" --arg p "$4" --arg st "$5" \
  '{session_id:$s,tool_name:"Agent",tool_input:{description:"배경 그림",prompt:$p},tool_response:{status:$st,agentId:$a}}' | bash "$AGENT_HOOK" 2>/dev/null); }
rm -rf "$WORK/autolaunch"; R="$(new_repo autolaunch)"
agent_hook "$R" s1 X "계획 20261215-demo-lead 의 2~3단계" async_launched
agent_hook "$R" s1 X "계획 20261215-demo-lead 의 2~3단계" async_launched
eq "T37 띄움 훅 → 띄움 줄 1개(두 번 불러도 한 번)" 1 "$(ledger "$R" | grep -c "^launch${T}[0-9]*${T}s1${T}X${T}20261215-demo-lead${T}2-3${T}배경 그림${T}")"
agent_hook "$R" s1 Y "그림 경로를 찾아라" async_launched
agent_hook "$R" s1 Z "20261215-demo-lead 4단계" completed
eq "T37 앞에서 끝난 에이전트는 적지 않는다" 0 "$(ledger "$R" | grep -cE "${T}Z${T}")"
eq "T37 적힌 에이전트가 상태에 도는 에이전트로 나온다" 1 "$(lead "$R" state --session s1 | grep -c "^worker${T}X${T}20261215-demo-lead${T}2-3${T}")"

# T39 — 에이전트가 끝나면(끝 보고 없이 끊겨도) 끝 훅이 끝남 줄을 적고, 도는 에이전트에서 빠진다. 이 세션은 일을 직접 하지 않는다
END_HOOK="$CORE/template/hooks/on-agent-end.sh"
end_hook() { (cd "$1" && jq -cn --arg s "$2" --arg a "$3" '{hook_event_name:"SubagentStop",session_id:$s,agent_id:$a}' | bash "$END_HOOK" 2>/dev/null); }
end_hook "$R" s1 X; end_hook "$R" s1 X
eq "T39 끝 훅 → 끝남 줄 1개(두 번 불러도 한 번 · 계획과 묶음은 띄움 줄의 것)" 1 "$(ledger "$R" | grep -c "^end${T}[0-9]*${T}s1${T}X${T}20261215-demo-lead${T}2-3${T}auto${T}-${T}auto$")"
eq "T39 끝난 에이전트는 도는 에이전트에서 빠진다" 0 "$(lead "$R" state --session s1 | grep -c "^worker${T}X${T}")"
end_hook "$R" s1 Q; end_hook "$R" s2 X
eq "T39 장부에 없는 에이전트 · 다른 세션은 적지 않는다" 1 "$(ledger "$R" | grep -c "^end${T}")"
O="$(lead "$R" turn --session s1)"
has "T39 도는 에이전트가 없어도 매 턴 글이 실린다" "[SCV 지휘] 이 세션은 말을 받아 보내고" "$O"
has "T39 도구를 쓰는 일은 새 에이전트에게 맡긴다" "새 에이전트를 뒤에서 띄운다" "$O"
has "T39 지휘를 쓴 적 없는 세션에도 첫 말부터 실린다" "새 에이전트를 뒤에서 띄운다" "$(lead "$R" turn --session s9)"
agent_hook "$R" s1 W "계획 20261215-demo-lead 의 4단계" async_launched
has "T39 도는 에이전트가 있으면 — 다른 일도 이 세션에서 하지 않는다" "도구를 쓰는 일은 모두 에이전트가" "$(lead "$R" turn --session s1)"

# ---------- 전용 세션 기준 — 뒤에서 도는 에이전트로는 끝나지 않는 단계 ----------
# 호스트 글: 화면 조작 도구와 세션을 여는 도구를 이름 지은 호스트 / 세션 도구가 없는 호스트
{ cat "$WORK/on.env"; printf 'SCV_LEAD_SCREEN_TOOLS=mcp__screen__*,ScreenTool\nSCV_LEAD_SESSION_TOOL=StartTool\n'; } > "$WORK/screen.env"
{ cat "$WORK/on.env"; printf 'SCV_LEAD_SCREEN_TOOLS=mcp__screen__*,ScreenTool\n'; } > "$WORK/screen-nosession.env"
P=20261215-demo-lead

# T41 — 기준 셋: 단계 줄의 전용 표시 · 화면 조작 막음 · 두 번 못 끝냄
eq "T41 단계 줄의 전용 표시 — 끝나지 않은 단계의 번호만" "2 4" "$(scv_lead_step_dedicated "1${T}done${T}A [전용 세션]"$'\n'"2${T}${T}B [전용 세션]"$'\n'"3${T}${T}C"$'\n'"4${T}doing${T}[dedicated] D")"
eq "T41 표시가 없으면 빈 글" "" "$(scv_lead_step_dedicated "1${T}${T}A"$'\n'"2${T}${T}B")"
eq "T41 번호 빼기" "1 2 3" "$(scv_lead_minus "1 2 3 4 6" "4 6")"
eq "T41 뺄 것이 없으면 그대로" "1 2" "$(scv_lead_minus "1 2" "")"
row() { printf '%s' "$1${T}$2${T}s1${T}$3${T}$P${T}$4${T}${5:--}${T}-${T}${6:--}"; }  # 종류 시각 에이전트 묶음 [무엇] [메모]
eq "T41 화면 조작이 막힌 범위 → screen" "$P${T}4-6${T}screen" "$(scv_lead_dedicated "$(row launch 1 A 4-6)"$'\n'"$(row block 2 A 4-6 screen ScreenTool)")"
eq "T41 다른 에이전트 둘이 끝 보고 없이 끝난 범위 → retry" "$P${T}4${T}retry" "$(scv_lead_dedicated "$(row end 1 A 4)"$'\n'"$(row end 2 B 4)")"
eq "T41 한 번 끝난 것은 아니다" "" "$(scv_lead_dedicated "$(row end 1 A 4)")"
eq "T41 같은 에이전트의 끝남 줄 둘은 한 번으로 센다" "" "$(scv_lead_dedicated "$(row end 1 A 4)"$'\n'"$(row end 2 A 4)")"
eq "T41 끝 보고를 낸 에이전트는 세지 않는다" "" "$(scv_lead_dedicated "$(row end 1 A 4)"$'\n'"$(row report 2 A 4)"$'\n'"$(row end 3 B 4)")"
eq "T41 닫힌 범위는 나오지 않는다" "" "$(scv_lead_dedicated "$(row block 1 A 4 screen)"$'\n'"$(row close 2 A 4)")"
eq "T41 이미 전용 세션에 맡긴 범위는 나오지 않는다" "" "$(scv_lead_dedicated "$(row block 1 A 4 screen)"$'\n'"$(row launch 2 세션 4 - session)")"
eq "T41 다른 범위는 따로 센다" "$P${T}4${T}screen"$'\n'"$P${T}6${T}retry" "$(scv_lead_dedicated "$(row block 1 A 4 screen)"$'\n'"$(row end 2 B 6)"$'\n'"$(row end 3 C 6)")"
O="$(scv_lead_dedicated_text "$P${T}4-6${T}screen"$'\n'"$P${T}8${T}retry" StartTool /x/lead.sh s1)"
eq "T41 글 — 머리 한 줄 · 범위마다 한 줄 · 맡기는 길 한 줄" 4 "$(printf '%s\n' "$O" | grep -c .)"
has "T41 글 — 범위와 까닭(화면 조작)" "- 계획 $P · 4-6단계 — 에이전트의 화면 조작을 막았다" "$O"
has "T41 글 — 범위와 까닭(두 번 못 끝냄)" "- 계획 $P · 8단계 — 에이전트가 끝 보고 없이 두 번 끝났다" "$O"
has "T41 글 — 세션을 여는 도구와 띄움 줄 명령" "StartTool 도구로 전용 세션을 하나 열어" "$O"
has "T41 글 — 띄움 줄의 메모는 session" "bash \"/x/lead.sh\" row launch --session \"s1\" --agent 세션이름 --plan 계획 --steps 단계 --note session" "$O"
# T47 — 끝 알림 뒤에 적을 줄: 잘 끝났으면 닫음, 못 끝냈으면 끝. 세션 번호가 없으면 줄이 적히지 않으므로 명령에 싣는다.
has "T47 글 — 잘 끝난 전용 세션은 닫음 줄(세션 번호까지)" "bash \"/x/lead.sh\" row close --session \"s1\" --agent 세션이름 을" "$O"
has "T47 글 — 끝내지 못한 전용 세션의 끝 줄도 세션 번호를 싣는다" "bash \"/x/lead.sh\" row end --session \"s1\" --agent 세션이름 --note \"까닭\" 을 실행한다" "$O"
has "T41 글 — 세션 도구가 없는 호스트는 이 세션이 직접" "그 단계는 이 세션이 직접 한다" "$(scv_lead_dedicated_text "$P${T}4${T}screen" "" /x/lead.sh s1)"
eq "T41 글 — 범위가 없으면 아무것도 내지 않는다" "" "$(scv_lead_dedicated_text "" StartTool /x/lead.sh s1)"
eq "T41 머리말 줄 — 번호와 세션 도구" "LEAD_DEDICATED: 4 6 | session: StartTool | 이 단계는 뒤에서 도는 에이전트에게 맡기지 않는다 — 전용 세션을 하나 열어 맡긴다(단계 줄의 전용 표시)." "$(scv_lead_dedicated_header "4 6" StartTool)"
eq "T41 머리말 줄 — 번호가 없으면 없다" "" "$(scv_lead_dedicated_header "" StartTool)"
# 머리말: 표시가 있는 단계는 묶음에서 빠지고 따로 한 줄로 나온다
R="$(new_repo ded-header)"
printf '%s\n' "${PLAN_TEXT/4. STEP4 판정을 만든다/4. STEP4 판정을 만든다 [전용 세션]}" > "$R/scv/promote/$P/PLAN.md"
O="$(SCV_HOST_PROFILE="$WORK/screen.env" lead "$R" header "scv/promote/$P")"
has "T41 머리말 — 전용 단계를 뺀 묶음(1-3 · 5-7 · 8)" "1-3 5-7 8" "$(printf '%s\n' "$O" | grep '^LEAD:' | tr '\n' ' ')"
has "T41 머리말 — LEAD_DEDICATED 줄에 4단계" "LEAD_DEDICATED: 4 | session: StartTool |" "$O"
eq "T41 머리말 — 표시가 없는 계획에는 그 줄이 없다" 0 "$(SCV_HOST_PROFILE="$WORK/screen.env" lead "$(new_repo ded-header2)" header "scv/promote/$P" | grep -c '^LEAD_DEDICATED')"

# T42 — 에이전트의 화면 조작 도구는 첫 호출에서 막는다 (호스트 세션 자신의 호출은 건드리지 않는다)
eq "T42 무늬 — 끝의 * 는 앞 글로 시작" yes "$(scv_lead_screen_tool mcp__screen__click "mcp__screen__*,ScreenTool")"
eq "T42 무늬 — 이름 그대로" yes "$(scv_lead_screen_tool ScreenTool "mcp__screen__*,ScreenTool")"
eq "T42 무늬 — 다른 도구" "" "$(scv_lead_screen_tool Bash "mcp__screen__*,ScreenTool")"
eq "T42 무늬 — 이름이 더 길면 아니다" "" "$(scv_lead_screen_tool ScreenToolX "ScreenTool")"
eq "T42 무늬 — 무늬가 비면 아니다" "" "$(scv_lead_screen_tool mcp__screen__click "")"
# (계획 agent-screen-control-clipboard T5 · T6) 화면 조작은 맡기는 일 — 본 세션의 호출은 일(call)로 세고, 셋째 규칙 줄은 사람에게 묻는 일만
eq "T42 본 세션의 화면 호출은 일(call)" call "$(scv_lead_call_kind ScreenTap "app,path" "" "Agent" "" "Screen*")"
eq "T42 칸이 없는 화면 호출도 일(call)" call "$(scv_lead_call_kind mcp__screen__shot "" "" "Agent" "" "mcp__screen__*")"
eq "T42 화면 도구가 아니면 그대로(칸 없음 → 빈 글)" "" "$(scv_lead_call_kind PickTool "questions" "" "Agent" "" "Screen*")"
RT="$(scv_lead_rules_text Agent)"
eq "T42 셋째 규칙 줄 — 사람에게 묻는 일만" "- 사람에게 묻는 일이나 사람이 직접 하라고 한 일이면: 이 세션이 한다." "$(tail -n 1 <<<"$RT")"
has "T42 첫째 규칙 줄 — 화면 조작도 맡기는 일" "빌드 · 화면 조작 — 작은 일도" "$(head -n 1 <<<"$RT")"
eq "T42 멈춤 글에 화면 조작 예외가 없다" 0 "$(scv_lead_stop_at $'call\ncall\ncall' 3 | grep -c '화면 조작')"
TOOL_HOOK="$CORE/template/hooks/on-lead-tool.sh"
tool_hook() {  # <저장소> <세션> <에이전트|빈 글> <도구> → 훅 출력
  (cd "$1" && jq -cn --arg s "$2" --arg a "$3" --arg t "$4" \
       '{hook_event_name:"PreToolUse",session_id:$s,tool_name:$t,tool_input:{}} + (if $a == "" then {} else {agent_id:$a} end)' \
     | bash "$TOOL_HOOK" 2>/dev/null)
}
export SCV_HOST_PROFILE="$WORK/screen.env"
R="$(new_repo ded-gate)"
lead "$R" row launch --session s1 --agent A --plan "$P" --steps 4-6 --scope "배경 그림"
# (계획 agent-screen-control-clipboard T2 · T4) 에이전트의 화면 조작은 막지 않는다 — 훅도 gate-tool 도 아무것도 내지 않고 적지 않는다
N0="$(ledger "$R" | grep -c .)"
eq "T42 에이전트의 화면 조작 도구 → 지나간다" "" "$(tool_hook "$R" s1 A mcp__screen__click)"
eq "T42 두 번째 호출도 지나간다" "" "$(tool_hook "$R" s1 A ScreenTool)"
eq "T42 gate-tool 은 아무것도 내지 않는다" "" "$(lead "$R" gate-tool --session s1 --agent A --tool mcp__screen__click)"
eq "T42 장부 줄 수 그대로(막음 줄 없음)" "$N0" "$(ledger "$R" | grep -c .)"
eq "T42 거절 글은 빈 글" "" "$(scv_lead_screen_text deny ClickTool)"
eq "T42 호스트 세션 자신의 호출도 지나간다" "" "$(tool_hook "$R" s1 "" mcp__screen__click)"
# 옛 장부의 막음 줄(전에 gate-tool 이 적던 것)은 계속 읽힌다 — 전용 세션 안내가 그대로 실린다 (T8)
printf 'block\t%s\ts1\tA\t%s\t4-6\tscreen\t-\tmcp__screen__click\n' "$(date +%s)" "$P" >> "$R/scv/journal/.lead-ledger"
O="$(lead "$R" turn --session s1)"
has "T42 매 턴 글에 전용 세션 안내가 실린다" "[SCV 지휘 · 전용 세션]" "$O"
has "T42 매 턴 글 — 그 범위와 까닭" "- 계획 $P · 4-6단계 — 에이전트의 화면 조작을 막았다" "$O"
has "T42 매 턴 글 — 이 세션 번호가 든 띄움 줄 명령" "row launch --session \"s1\" --agent 세션이름" "$O"
has "T42 세션 도구가 없는 호스트 — 이 세션이 직접" "그 단계는 이 세션이 직접 한다" "$(SCV_HOST_PROFILE="$WORK/screen-nosession.env" lead "$R" turn --session s1)"
O="$(lead "$R" brief "scv/promote/$P" --bundle 4-6)"
has "T42 맡길 글에 화면 조작 규칙 한 줄 — 허가 목록 먼저" "먼저 허가 목록(list_granted_applications)을 읽어" "$O"
has "T42 맡길 글 — 없을 때만 요청 한 번" "없을 때만 허가 요청(request_access)을 한 번 부른다" "$O"
has "T42 맡길 글 — 거절되면 멈추고 보고" "다시 부르지 말고 멈추고 그렇게 보고한다" "$O"
has "T42 맡길 글 — 요소 번호로 누른다" "요소 번호(element_index)로 누른다 — 좌표 · 창 번호(window_id)로 누르지 않는다" "$O"
has "T42 맡길 글 — 글은 입력 도구로" "글은 입력 도구(app_type)로 넣고" "$O"
has "T42 맡길 글 — 파일은 첨부 단추나 폴더로" "파일은 앱의 첨부 단추나 작업 폴더 경로로 넣는다" "$O"
has "T42 맡길 글 — 붙여넣기는 사람에게" "붙여넣기(⌘V · 우클릭 메뉴)는 막히니 사람에게 맡긴다" "$O"
eq "T42 맡길 글의 화면 조작 규칙은 한 줄이다" 1 "$(grep -c "화면 조작 도구" <<<"$O")"
eq "T42 맡길 글에 '쓰지 않는다' 규칙은 없다" 0 "$(grep -c "화면 조작 도구.*쓰지 않는다" <<<"$O")"
eq "T42 화면 조작 도구를 이름 짓지 않은 호스트의 맡길 글에는 그 줄이 없다" 0 "$(SCV_HOST_PROFILE="$WORK/on.env" lead "$R" brief "scv/promote/$P" --bundle 4-6 | grep -c "화면 조작 도구")"
lead "$R" row launch --session s1 --agent 늪-세션 --plan "$P" --steps 4-6 --note session
eq "T42 전용 세션에 맡긴 뒤에는 안내가 사라진다" 0 "$(lead "$R" turn --session s1 | grep -c "SCV 지휘 · 전용 세션")"
eq "T42 전용 세션의 띄움 줄 — 메모가 session" 1 "$(ledger "$R" | grep -c "^launch${T}[0-9]*${T}s1${T}늪-세션${T}$P${T}4-6${T}-${T}-${T}session$")"
# T47 — 안내 글의 닫음 명령을 그대로 실행하면 그 세션은 도는 일에서 빠지고 닫힌 단계로 남는다
has "T47 닫기 전에는 전용 세션이 도는 일이다" "worker${T}늪-세션${T}$P${T}4-6" "$(lead "$R" state --session s1)"
lead "$R" row close --session s1 --agent 늪-세션
eq "T47 닫음 줄 — 계획과 단계는 띄움 줄에서 온다" 1 "$(ledger "$R" | grep -c "^close${T}[0-9]*${T}s1${T}늪-세션${T}$P${T}4-6${T}")"
eq "T47 닫은 뒤에는 도는 일이 아니다" 0 "$(lead "$R" state --session s1 | grep -c "^worker${T}늪-세션${T}")"
R="$(new_repo ded-off)"
lead "$R" row launch --session s1 --agent A --plan "$P" --steps 4-6 --scope "배경 그림"
eq "T42 화면 조작 도구를 이름 짓지 않은 호스트는 막지 않는다" "" "$(SCV_HOST_PROFILE="$WORK/on.env" tool_hook "$R" s1 A mcp__screen__click)"
setting "$R" SCV_LEAD off
eq "T42 지휘를 끄면 막지 않는다" "" "$(tool_hook "$R" s1 A mcp__screen__click)"
eq "T42 막지 않았으면 장부에 막음 줄도 없다" 0 "$(ledger "$R" | grep -c "^block${T}")"
eq "T42 장부가 없는 프로젝트에서 훅은 아무것도 하지 않는다" "" "$(tool_hook "$(new_repo ded-none)" s1 A mcp__screen__click)"
# 두 번 못 끝냄 — 훅이 적은 끝남 줄 둘로 매 턴 글에 실린다
R="$(new_repo ded-retry)"
lead "$R" row launch --session s1 --agent A --plan "$P" --steps 4 --scope "배경 그림"; end_hook "$R" s1 A
eq "T42 한 번 끝났을 때는 안내가 없다" 0 "$(lead "$R" turn --session s1 | grep -c "SCV 지휘 · 전용 세션")"
lead "$R" row launch --session s1 --agent B --plan "$P" --steps 4 --scope "배경 그림"; end_hook "$R" s1 B
has "T42 두 번 끝 보고 없이 끝나면 안내가 실린다" "- 계획 $P · 4단계 — 에이전트가 끝 보고 없이 두 번 끝났다" "$(lead "$R" turn --session s1)"
export SCV_HOST_PROFILE="$WORK/on.env"

# T43 — 에이전트가 끝나면 그 마지막 말의 첫 줄이 끝남 줄의 까닭이 된다
eq "T43 글이 있는 첫 줄 — 제목 표시를 뗀다" "화면 조작이 필요해 멈춤" "$(scv_lead_end_note $'\n## 화면 조작이 필요해 멈춤\n남은 것: 4단계')"
eq "T43 목록 · 굵게 표시를 뗀다" "끝냄: 4단계" "$(scv_lead_end_note "- **끝냄**: 4단계")"
eq "T43 탭은 빈칸으로(장부의 칸을 깨지 않는다)" "가 나" "$(scv_lead_end_note "가${T}나")"
eq "T43 글이 없으면 auto" auto "$(scv_lead_end_note $'  \n')"
eq "T43 빈 글도 auto" auto "$(scv_lead_end_note "")"
LONG="$(printf '가나다라마바사아자 %.0s' 1 2 3 4 5 6 7 8 9 10 11 12 13 14)"
O="$(scv_lead_end_note "$LONG")"
[[ "${#O}" -le 121 && "$O" == *"…" && "$O" != *" …" ]] && ok "T43 긴 줄은 120자 안의 빈칸에서 잘리고 … 이 붙는다 (${#O}자)" || bad "T43 긴 줄은 120자 안의 빈칸에서 잘리고 … 이 붙는다" "[${#O}자: $O]"
end_note_hook() { (cd "$1" && jq -cn --arg s "$2" --arg a "$3" --arg m "$4" '{hook_event_name:"SubagentStop",session_id:$s,agent_id:$a,last_assistant_message:$m}' | bash "$END_HOOK" 2>/dev/null); }
R="$(new_repo ded-note)"
lead "$R" row launch --session s1 --agent A --plan "$P" --steps 4 --scope "배경 그림"
end_note_hook "$R" s1 A $'## 화면 조작이 필요해 멈춤\n\n- 끝낸 것: 없음\n- 남은 것: 4단계'
eq "T43 끝 훅 — 마지막 말의 첫 줄이 끝남 줄의 메모가 된다" 1 "$(ledger "$R" | grep -c "^end${T}[0-9]*${T}s1${T}A${T}$P${T}4${T}auto${T}said:left${T}화면 조작이 필요해 멈춤$")"
lead "$R" row launch --session s1 --agent B --plan "$P" --steps 4 --scope "배경 그림"; end_hook "$R" s1 B
eq "T43 끝 훅 — 마지막 말이 없으면 auto" 1 "$(ledger "$R" | grep -c "^end${T}[0-9]*${T}s1${T}B${T}$P${T}4${T}auto${T}-${T}auto$")"
eq "T43 장부의 줄은 모두 9칸" 0 "$(ledger "$R" | awk -F'\t' 'NF != 9' | grep -c .)"

# T45 — 같은 범위를 두 이름으로 띄워 적어도(훅이 적은 에이전트 이름 · 호스트가 지은 이름) 에이전트는 하나다
eq "T45 뒤 이름의 띄움 줄은 빠진다" "$(row launch 1 A 4 - auto)" "$(scv_lead_one_name "$(row launch 1 A 4 - auto)"$'\n'"$(row launch 2 N 4 - 엔진)")"
eq "T45 뒤 이름의 다른 줄은 먼저 적힌 이름으로" "$(row launch 1 A 4 - auto)"$'\n'"$(row forward 3 A 4 add 말)" "$(scv_lead_one_name "$(row launch 1 A 4 - auto)"$'\n'"$(row launch 2 N 4 - 엔진)"$'\n'"$(row forward 3 N 4 add 말)")"
eq "T45 이름이 가리키는 이름" A "$(scv_lead_one_name "$(row launch 1 A 4 - auto)"$'\n'"$(row launch 2 N 4 - 엔진)" N)"
eq "T45 묶음을 달리 써도 같은 단계면 묶는다(4-6 · 4,5,6)" A "$(scv_lead_one_name "$(row launch 1 A 4-6 - auto)"$'\n'"$(row launch 2 N 4,5,6 - 엔진)" N)"
eq "T45 단계가 다르면 묶지 않는다" N "$(scv_lead_one_name "$(row launch 1 A 4 - auto)"$'\n'"$(row launch 2 N 5 - 엔진)" N)"
eq "T45 에이전트와 전용 세션은 묶지 않는다" S "$(scv_lead_one_name "$(row launch 1 A 4 - auto)"$'\n'"$(row launch 2 S 4 - session)" S)"
eq "T45 끝난 뒤 다시 띄운 것은 새 에이전트다" B "$(scv_lead_one_name "$(row launch 1 A 4 - auto)"$'\n'"$(row end 2 A 4 - auto)"$'\n'"$(row launch 3 B 4 - auto)" B)"
eq "T45 띄움 줄이 하나면 그대로" "$(row launch 1 A 4 - auto)" "$(scv_lead_one_name "$(row launch 1 A 4 - auto)")"
eq "T45 상태 — 두 이름으로 적혀도 도는 에이전트는 하나" 1 "$(scv_lead_ledger_state "$(scv_lead_one_name "$(row launch 1 A 4 - auto)"$'\n'"$(row launch 2 N 4 - 엔진)")" | grep -c "^worker${T}")"
# 훅이 먼저 적고 호스트가 지은 이름으로 한 번 더 적는다 → 넘긴 말 · 끝남 줄이 한 에이전트에 붙는다
rm -rf "$WORK/onename"; R="$(new_repo onename)"
agent_hook "$R" s1 A "계획 $P 의 4단계" async_launched
lead "$R" row launch --session s1 --agent engine --plan "$P" --steps 4 --note "엔진 고침"
eq "T45 훅 → 호스트 순서 — 도는 에이전트 하나(훅이 적은 이름)" "A" "$(lead "$R" state --session s1 | awk -F'\t' '$1 == "worker" { print $2 }')"
lead "$R" row forward --session s1 --agent engine --scope add --note "줄 하나 더"
eq "T45 호스트가 지은 이름으로 넘겨도 줄은 그 에이전트 앞으로" 1 "$(ledger "$R" | grep -c "^forward${T}[0-9]*${T}s1${T}A${T}$P${T}4${T}")"
end_hook "$R" s1 A
eq "T45 끝 훅 — 끝남 줄 하나, 도는 에이전트 없음" "1 0" "$(ledger "$R" | grep -c "^end${T}") $(lead "$R" state --session s1 | grep -c "^worker${T}")"
# 호스트가 먼저 적고 훅이 에이전트 이름으로 한 번 더 적는다 → 끝 훅(에이전트 이름)이 호스트가 지은 이름의 에이전트를 끝낸다
rm -rf "$WORK/onename2"; R="$(new_repo onename2)"
lead "$R" row launch --session s1 --agent engine --plan "$P" --steps 4 --note "엔진 고침"
agent_hook "$R" s1 A "계획 $P 의 4단계" async_launched
eq "T45 호스트 → 훅 순서 — 도는 에이전트 하나(호스트가 지은 이름)" "engine" "$(lead "$R" state --session s1 | awk -F'\t' '$1 == "worker" { print $2 }')"
end_hook "$R" s1 A
eq "T45 끝 훅 — 그 에이전트가 끝난다" "1 0" "$(ledger "$R" | grep -c "^end${T}[0-9]*${T}s1${T}engine${T}") $(lead "$R" state --session s1 | grep -c "^worker${T}")"

# 종류 이름
eq "T41 종류 — 화면 조작 막음" block "$(scv_lead_kind "화면 조작 막음")"
eq "T41 상태 — 막음 줄은 도는 에이전트를 바꾸지 않는다" 1 "$(scv_lead_ledger_state "$(row launch 1 A 4-6)"$'\n'"$(row block 2 A 4-6 screen ScreenTool)" | grep -c "^worker${T}A${T}")"

# 호스트 프로필의 새 열쇠 둘 — 읽기 · 검사 · 만들기
eq "T44 읽기 — 화면 조작 도구" "mcp__screen__*,ScreenTool" "$(SCV_HOST_PROFILE="$WORK/screen.env" bash -c 'source "$1/scripts/lib/host-profile.sh"; printf "%s" "$SCV_LEAD_SCREEN_TOOLS"' _ "$CORE")"
eq "T44 읽기 — 세션을 여는 도구" "StartTool" "$(SCV_HOST_PROFILE="$WORK/screen.env" bash -c 'source "$1/scripts/lib/host-profile.sh"; printf "%s" "$SCV_LEAD_SESSION_TOOL"' _ "$CORE")"
eq "T44 읽기 — 열쇠가 없는 호스트는 빈 글" "" "$(SCV_HOST_PROFILE="$WORK/on.env" bash -c 'source "$1/scripts/lib/host-profile.sh"; printf "%s" "$SCV_LEAD_SCREEN_TOOLS$SCV_LEAD_SESSION_TOOL"' _ "$CORE")"
if [[ -f "$WORK/good.env" ]]; then
  { cat "$FXE"; printf 'SCV_LEAD_SCREEN_TOOLS=mcp__screen__*,ScreenTool\nSCV_LEAD_SESSION_TOOL=StartTool\n'; } > "$WORK/good2.env"
  { cat "$FXE"; printf 'SCV_LEAD_SCREEN_TOOLS=two words\n'; } > "$WORK/bad2.env"
  { cat "$FXE"; printf 'SCV_LEAD_SCREEN_TOOLS=mid*dle\n'; } > "$WORK/bad3.env"
  { cat "$FXE"; printf 'SCV_LEAD_SESSION_TOOL=Start*\n'; } > "$WORK/bad4.env"
  bash "$VH" --profile "$WORK/good2.env" >/dev/null 2>&1 && ok "T44 검사 — 바른 값은 통과" || bad "T44 검사 — 바른 값은 통과"
  for f in bad2 bad3 bad4; do
    bash "$VH" --profile "$WORK/$f.env" >/dev/null 2>&1 && bad "T44 검사 — 틀린 값($f)은 거절" || ok "T44 검사 — 틀린 값($f)은 거절"
  done
  rm -rf "$WORK/mcore3"; mkdir -p "$WORK/mcore3"; cp -R "$CORE/." "$WORK/mcore3/"
  bash "$MZ" --root "$WORK/mcore3" --profile "$WORK/good2.env" >/dev/null 2>&1
  eq "T44 만들기 — 새 열쇠 둘이 실린다" 2 "$(grep -cxE 'SCV_LEAD_SCREEN_TOOLS=mcp__screen__\*,ScreenTool|SCV_LEAD_SESSION_TOOL=StartTool' "$WORK/mcore3/host-profile.env" 2>/dev/null)"
  eq "T44 만들기 — 없는 열쇠는 쓰지 않는다" 0 "$(grep -cE '^SCV_LEAD_(SCREEN_TOOLS|SESSION_TOOL)=' "$WORK/mcore2/host-profile.env" 2>/dev/null)"
fi

# ---------- T49–T51. 에이전트가 만든 새 계획 (계획 20261216-wookiya1364-lead-done-lifetime-agent-plan-row 의 T6–T8) ----------
# 에이전트가 아직 없는 계획 글을 쓰려 하면 지휘 장부에 새 계획 줄(made)이 에이전트 · 계획마다 한 번 적힌다.
made_n() { ledger "$1" | grep -c "^made${T}" || true; }
eq "T49 종류 — 새 계획" made "$(scv_lead_kind "새 계획")"
eq "T49 이미 적힌 줄을 안다" "yes" "$(scv_lead_made_seen "$(row launch 1 A 1-3)"$'\n'"made${T}2${T}s1${T}A${T}p-new${T}-${T}-${T}-${T}-" A p-new)"
eq "T49 다른 에이전트 · 다른 계획 · 빈 장부는 모른다" "" "$(scv_lead_made_seen "made${T}2${T}s1${T}A${T}p-new${T}-${T}-${T}-${T}-" B p-new)$(scv_lead_made_seen "made${T}2${T}s1${T}A${T}p-new${T}-${T}-${T}-${T}-" A p-other)$(scv_lead_made_seen "" A p-new)"
R="$(new_repo t49)"
lead "$R" row launch --session s1 --agent A --plan 20261215-demo-lead --steps 1-3 --scope "src/a.js" >/dev/null
lead "$R" plan-made --session s1 --agent A "scv/promote/20261216-demo-new/PLAN.md"
lead "$R" plan-made --session s1 --agent A "$R/scv/promote/20261216-demo-new/PLAN.md"
eq "T49 두 번 불러도 새 계획 줄은 1줄" 1 "$(made_n "$R")"
eq "T49 줄의 칸 — 세션 · 에이전트 · 계획 폴더" 1 "$(ledger "$R" | grep -c "^made${T}[0-9]*${T}s1${T}A${T}20261216-demo-new${T}-${T}-${T}-${T}-$")"
lead "$R" plan-made --session s1 --agent A --command "mkdir -p scv/promote/20261216-demo-shell && cat > scv/promote/20261216-demo-shell/PLAN.md <<'EOF'"
eq "T49 셸 명령으로 쓰는 계획 글도 적힌다" 2 "$(made_n "$R")"
eq "T49 새 계획 줄은 도는 에이전트를 바꾸지 않는다" 1 "$(lead "$R" state --session s1 | grep -c "^worker${T}A${T}20261215-demo-lead${T}1-3${T}")"
# T50 — 적지 않는 경우
lead "$R" plan-made --session s1 "scv/promote/20261216-demo-self/PLAN.md"
lead "$R" plan-made --session s1 --agent A "scv/promote/20261215-demo-lead/PLAN.md"
lead "$R" plan-made --session s1 --agent A "docs/PLAN.md"
lead "$R" plan-made --session s1 --agent A "scv/promote/20261216-demo-x/sub/PLAN.md"
lead "$R" plan-made --session s1 --agent A "scv/promote/20261216-demo-x/TESTS.md"
lead "$R" plan-made --session s1 --agent A "/somewhere/else/scv/promote/20261216-demo-x/PLAN.md"
lead "$R" plan-made --session s1 --agent A --command "cat scv/promote/20261216-demo-x/PLAN.md"
eq "T50 에이전트 없음 · 이미 있는 글 · 계획 폴더 밖 · 다른 파일 · 읽는 명령은 적지 않는다" 2 "$(made_n "$R")"
R2="$(new_repo t50none)"
lead "$R2" plan-made --session s1 --agent A "scv/promote/20261216-demo-new/PLAN.md"
[[ ! -e "$R2/scv/journal/.lead-ledger" ]] && ok "T50 지휘 장부가 없는 프로젝트는 장부를 만들지 않는다" || bad "T50 지휘 장부가 없는 프로젝트는 장부를 만들지 않는다"
R3="$(new_repo t50off)"; setting "$R3" SCV_LEAD off
printf '%s\n' "$(row launch 1 A 1-3)" > "$R3/scv/journal/.lead-ledger"
lead "$R3" plan-made --session s1 --agent A "scv/promote/20261216-demo-new/PLAN.md"
eq "T50 지휘 방식이 꺼져 있으면 적지 않는다" 0 "$(made_n "$R3")"
# T51 — 쓰기 훅이 에이전트의 새 계획 글에서 부른다
R="$(new_repo t51)"
lead "$R" row launch --session s1 --agent A --plan 20261215-demo-lead --steps 1-3 --scope "src/a.js" >/dev/null
plan_write() {  # <저장소> <세션> <대상> [에이전트] — 쓸 내용이 있는 쓰기 도구 부름(실제 부름의 모양)
  local a="${4:-}"
  (cd "$1" && jq -cn --arg c "$1" --arg s "$2" --arg f "$1/$3" --arg a "$a" \
       '{cwd:$c,session_id:$s,tool_name:"Write",tool_input:{file_path:$f,content:"# 계획"}} + (if $a == "" then {} else {agent_id:$a} end)' \
     | SCV_GUARD_STATE="$WORK/gstate" SCV_GUARD_RULE_B=off SCV_GUARD_SCRIPTS="$CORE/scripts" SCV_GUARD_MODE=gate-write bash "$GUARD" 2>/dev/null)
}
plan_write "$R" s1 "scv/promote/20261216-demo-hook/PLAN.md" A >/dev/null
eq "T51 훅이 거절한 쓰기(계획 쓰기 액션 없이 손으로)는 적지 않는다" 0 "$(made_n "$R")"
(cd "$R" && jq -cn --arg c "$R" '{cwd:$c,session_id:"s1",tool_name:"Skill",tool_input:{skill:"promote"}}' \
   | SCV_GUARD_STATE="$WORK/gstate" SCV_GUARD_SCRIPTS="$CORE/scripts" SCV_GUARD_MODE=mint bash "$GUARD" >/dev/null 2>&1)
plan_write "$R" s1 "scv/promote/20261216-demo-hook/PLAN.md" >/dev/null
eq "T51 이 세션 자신의 새 계획 글은 적지 않는다" 0 "$(made_n "$R")"
plan_write "$R" s1 "scv/promote/20261216-demo-hook/PLAN.md" A >/dev/null
plan_write "$R" s1 "scv/promote/20261216-demo-hook/PLAN.md" A >/dev/null
eq "T51 에이전트의 새 계획 글 — 훅이 새 계획 줄을 1줄 적는다" 1 "$(ledger "$R" | grep -c "^made${T}[0-9]*${T}s1${T}A${T}20261216-demo-hook${T}")"
plan_write "$R" s1 "src/PLAN.md" A >/dev/null; plan_write "$R" s1 "scv/promote/20261215-demo-lead/PLAN.md" A >/dev/null
eq "T51 계획 폴더 밖의 글 · 이미 있는 계획 글은 적지 않는다" 1 "$(made_n "$R")"
gate_bash "$R" s1 "mkdir -p scv/promote/20261216-demo-hook2 && cat > scv/promote/20261216-demo-hook2/PLAN.md <<'EOF'" A >/dev/null
eq "T51 에이전트의 셸 명령으로 쓰는 새 계획 글도 적힌다" 2 "$(made_n "$R")"

# ---------- T52–T56. 계획 없이 띄운 에이전트는 임시 계획에 (계획 20261216-wookiya1364-temp-plan-for-loose-agents 의 T1–T5) ----------
# 계획 이름이 없는 글로 뒤에서 띄운 에이전트도 빠짐없이 장부에 남는다 — 임시 계획 temp-<날짜>-<번호> 의 일로. 폴더는 만들지 않는다.
temp_row() { printf 'launch\t%s\ts1\t%s\t%s\t-\t일\t-\tauto' "$1" "$2" "$3"; }  # 시각 에이전트 임시계획
NINE=""; for i in 1 2 3 4 5 6 7 8 9; do NINE="$NINE$(temp_row "$i" "a$i" temp-20261215-1)"$'\n'; done
TEN="$NINE$(temp_row 10 a10 temp-20261215-1)"$'\n'
eq "T53 첫 일은 1번" temp-20261215-1 "$(scv_lead_temp_plan "" 2026-12-15 10)"
eq "T53 9개면 그 번호에" temp-20261215-1 "$(scv_lead_temp_plan "$NINE" 2026-12-15 10)"
eq "T53 10개가 차면 다음 번호" temp-20261215-2 "$(scv_lead_temp_plan "$TEN" 2026-12-15 10)"
eq "T53 가장 큰 번호를 본다" temp-20261215-2 "$(scv_lead_temp_plan "$TEN$(temp_row 11 b1 temp-20261215-2)" 2026-12-15 10)"
eq "T53 같은 에이전트를 두 번 적어도 일 하나" temp-20261215-1 "$(scv_lead_temp_plan "$NINE$(temp_row 12 a1 temp-20261215-1)" 2026-12-15 10)"
eq "T53 날이 바뀌면 새 날의 1번" temp-20261216-1 "$(scv_lead_temp_plan "$TEN" 2026-12-16 10)"
eq "T53 날짜가 날짜 모양이 아니면 아무것도 내지 않는다" "" "$(scv_lead_temp_plan "$TEN" "" 10)$(scv_lead_temp_plan "$TEN" 20261216 10)"

R="$(new_repo t52)"; BEFORE="$(ls "$R/scv/promote")"
agent_hook "$R" s1 L1 "그림 경로를 찾아라" async_launched
agent_hook "$R" s1 L1 "그림 경로를 찾아라" async_launched
eq "T52 계획 없는 띄움 → 오늘 1번 임시 계획의 띄움 줄 1개 · 맡긴 일의 설명이 실린다" 1 "$(ledger "$R" | grep -c "^launch${T}[0-9]*${T}s1${T}L1${T}temp-20261215-1${T}-${T}배경 그림${T}-${T}auto$")"
eq "T52 줄은 하나뿐이다" 1 "$(ledger "$R" | grep -c .)"
agent_hook "$R" s1 L2 "계획 20261215-demo-lead 의 2단계" async_launched
eq "T52 계획 이름이 있는 글은 그 계획의 줄" 1 "$(ledger "$R" | grep -c "^launch${T}[0-9]*${T}s1${T}L2${T}20261215-demo-lead${T}2${T}")"
eq "T56 계획 폴더를 만들지 않는다" "$BEFORE" "$(ls "$R/scv/promote")"
R2="$(new_repo t52off)"; setting "$R2" SCV_LEAD off
agent_hook "$R2" s1 L1 "그림 경로를 찾아라" async_launched
eq "T52 지휘 방식이 꺼져 있으면 적지 않는다" "" "$(ledger "$R2")"

# T54 — 끝은 띄운 임시 계획에 적힌다(날이 바뀐 뒤에도 · 비운 뒤의 새 세션에서도 · 한 번만)
R="$(new_repo t54)"
printf '%s\n' "$(temp_row 1 OLD temp-20261214-1)" > "$R/scv/journal/.lead-ledger"
end_hook "$R" s1 OLD; end_hook "$R" s1 OLD
eq "T54 어제 띄운 에이전트의 끝은 어제의 임시 계획에 한 번" 1 "$(ledger "$R" | grep -c "^end${T}[0-9]*${T}s1${T}OLD${T}temp-20261214-1${T}-${T}")"
printf '%s\n' "$(temp_row 2 LATE temp-20261214-1)" >> "$R/scv/journal/.lead-ledger"
printf '%s\n' '{"type":"derived-from","sessions":[{"id":"s1"}]}' > "$R/tr.jsonl"
hasnt "T54 임시 계획뿐인 세션을 비우면 실을 상태가 없다" "비우기 전의 지휘 상태다" "$(lead "$R" recap --session s2 --transcript "$R/tr.jsonl")"
end_hook "$R" s2 LATE
eq "T54 비운 뒤의 세션에서 끝나도 끝남 줄이 적힌다" 1 "$(ledger "$R" | grep -c "^end${T}[0-9]*${T}s2${T}LATE${T}temp-20261214-1${T}")"

# T55 — 임시 줄은 다른 길을 바꾸지 않는다: 임시 줄만 있으면 장부가 없는 것과 같고, 섞여 있으면 임시 줄이 없는 장부와 글자까지 같다.
# 명령 막기 하나만 다르다 — 계획 없이 맡긴 에이전트의 되돌릴 수 없는 명령도 허가를 받는다(계획 20261217-wookiya1364-lead-pane-shows-what-happened).
REAL="$(row launch 1 A 1-3 "src/a.js")"$'\n'"$(row launch 2 B 4-6 "src/b.js")"
MADE="made${T}4${T}s1${T}L1${T}p-new${T}-${T}-${T}-${T}-"
LOOSE="$(temp_row 3 L1 temp-20261215-1)"$'\n'"$MADE"$'\n'"end${T}5${T}s1${T}L1${T}temp-20261215-1${T}-${T}-${T}-${T}결과"$'\n'"$(temp_row 6 L2 temp-20261215-1)"
eq "T55 임시 줄이 없으면 그대로" "$REAL" "$(scv_lead_real_rows "$REAL")"
eq "T55 임시 줄과 그 에이전트가 만든 계획의 줄을 거른다" "$REAL" "$(scv_lead_real_rows "$REAL"$'\n'"$LOOSE")"
eq "T55 임시 줄뿐이면 이어받은 줄도 남기지 않는다" "" "$(scv_lead_real_rows "$LOOSE"$'\n'"adopt${T}7${T}s1${T}-${T}-${T}-${T}-${T}-${T}s0")"
eq "T55 진짜 계획으로 다시 적힌 에이전트의 줄은 남는다" "$(row launch 9 L1 2 x)"$'\n'"$MADE" "$(scv_lead_real_rows "$(temp_row 3 L1 temp-20261215-1)"$'\n'"$(row launch 9 L1 2 x)"$'\n'"$MADE")"
eq "T55 이름이 비슷한 다른 계획은 거르지 않는다" "$(temp_row 1 A temp-plan-1)" "$(scv_lead_real_rows "$(temp_row 1 A temp-plan-1)")"
four() {  # <저장소> <에이전트> → 네 길의 글을 이어 낸다(저장소 자리는 지운다)
  { lead "$1" state --session s1; echo "--"; lead "$1" scope --session s1 --agent "$2"; echo "--"
    lead "$1" gate-cmd --session s1 --agent "$2" --command "git push origin main"; echo "--"; lead "$1" recap --session s1; } | sed "s|$1||g"
}
RA="$(new_repo t55a)"; RB="$(new_repo t55b)"; RC="$(new_repo t55c)"
printf '%s\n' "$REAL" > "$RA/scv/journal/.lead-ledger"
printf '%s\n%s\n' "$REAL" "$LOOSE" > "$RB/scv/journal/.lead-ledger"
printf '%s\n' "$LOOSE" > "$RC/scv/journal/.lead-ledger"
eq "T55 섞인 장부 — 상태 · 범위 · 명령 막기 · 비운 뒤의 글이 같다(계획의 에이전트)" "$(four "$RA" A)" "$(four "$RB" A)"
eq "T55 섞인 장부 — 네 길이 같다(임시 계획의 에이전트)" "$(four "$RA" L2)" "$(four "$RB" L2)"
eq "T55 임시 줄뿐인 장부 — 명령 막기를 뺀 길이 장부가 없는 것과 같다" "$(four "$(new_repo t55d)" L2)" "$(four "$RC" L2 | grep -v '^SCV 지휘: 되돌릴 수 없는 일(push)')"
eq "T55 임시 줄뿐인 장부 — 명령 막기는 계획의 에이전트에게와 같은 글" "$(lead "$RA" gate-cmd --session s1 --agent A --command "git push origin main")" "$(lead "$RC" gate-cmd --session s1 --agent L2 --command "git push origin main")"
O="$(lead "$RB" turn --session s1)"
has "T55 매 턴 글에는 임시 계획의 도는 에이전트도 보인다 — 같은 파일의 말을 이어 보낼 상대" "도는 에이전트: L2" "$O"
hasnt "T55 매 턴 글에 끝난 임시 에이전트는 없다" "도는 에이전트: L1" "$O"
printf '%s\n' '{"type":"derived-from","sessions":[{"id":"s1"}]}' > "$RC/tr.jsonl"
has "T55 임시 줄뿐인 앞 세션 — 비운 뒤에도 명령은 막힌다" "멈추고 보고하라" "$(lead "$RC" gate-cmd --session s7 --agent L2 --transcript "$RC/tr.jsonl" --command "git push origin main")"

echo
echo "PASS $pass · FAIL $failc"
[[ "$failc" -eq 0 ]]
