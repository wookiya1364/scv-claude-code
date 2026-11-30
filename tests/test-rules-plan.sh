#!/usr/bin/env bash
# test-rules-plan.sh — 세션에 한 번 싣는 규칙 글의 계획 세 줄(계획 20261130-wookiya1364-help-rewrite-only 4단계, TESTS.md T11).
#
# 왜: 고치기 전에 계획부터 쓰라는 안내 · 진행 중인 계획 밖의 요청을 계획에 남기라는 규칙 · 지난 작업을 찾는 자리는 도움말 본문과
# 갈래 글에 있었다. 도움말을 턴마다 부르지 않게 되면 닿을 길이 없어져, 세 줄로 줄여 규칙 전문과 같은 길(세션의 첫 턴 · 요약 · 비움 ·
# 재개 뒤)에 싣는다. 여기서 보는 것: P1 순수부(언어 · 묻기 방식 · 액션 이름) · P2 첫 턴에 1번씩, 둘째 턴에는 없음 ·
# P3 맥락이 비워진 뒤 다시 한 번 · P4 묻기 방식 · 언어에 따라 달라짐 · P5 항상-켬을 끈 프로젝트에는 없음 · P6 분량.
# Run: bash core/tests/test-rules-plan.sh   (맥 기본 셸로도: /bin/bash core/tests/test-rules-plan.sh)
set -uo pipefail
unset SCV_RULES_ONCE SCV_JOURNAL_DIR SCV_ASK_MODE 2>/dev/null || true

CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIB="$CORE/scripts/lib/rules-plan.sh"; PROMPT_HOOK="$CORE/template/hooks/on-user-prompt.sh"; STATE_SH="$CORE/scripts/help-state.sh"
[[ -f "$LIB" ]] || { echo "rules-plan 없음: $LIB" >&2; exit 1; }
# shellcheck source=../scripts/lib/rules-plan.sh
source "$LIB"
PASS=0; FAIL=0; SKIP=0
ok()   { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✖ FAIL: $1"; FAIL=$((FAIL + 1)); }
skip() { echo "  – SKIP: $1"; SKIP=$((SKIP + 1)); }
WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-rulesplan.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT

DEFAULT_SETTINGS='{"SCV_LANG":"korean"}'
mkproj() { local p="$WORK/$1"; mkdir -p "$p/scv/raw" "$p/scv/journal"; printf '%s\n' "${2:-$DEFAULT_SETTINGS}" > "$p/scv/scv_settings.json"; echo "$p"; }
hook() {  # <프로젝트> <세션> [사용자 글]
  ( cd "$1" && jq -cn --arg p "${3:-로그인 버그 고쳐 줘}" --arg s "$2" '{prompt:$p,session_id:$s}' \
      | CLAUDE_PLUGIN_ROOT="$CORE" SCV_GUARD_STATE="$WORK/gs" bash "$PROMPT_HOOK" 2>/dev/null )
}
count() { grep -cF -- "$2" <<<"$1" || true; }
L1="고치기 전에 계획부터 쓴다"; L2="진행 중인 계획 밖의 요청은 계획에 남긴다"; L3="보관된 계획(scv/archive)과 진행 중인 계획(scv/promote)에서 직접 찾는다"

echo "── [P1] 순수부 ──"
T="$(scv_rules_plan_lines korean ends "/scv:promote")"
[[ "$(grep -c . <<<"$T")" == 3 ]] && ok "세 줄" || fail "줄 수: $(grep -c . <<<"$T")"
[[ "$T" == *"$L1"*"/scv:promote 에 넘긴다(되묻지 않는다)"* && "$T" == *"$L2"*"흔적 없이 고치지 않는다"* && "$T" == *"$L3"* ]] && ok "한국어 세 줄: 넘기기 · 계획에 남기기 · 직접 찾기" || fail "한국어: $T"
T="$(scv_rules_plan_lines korean all "/scv:promote")"
[[ "$T" == *"/scv:promote 에 넘길지 먼저 묻는다"* && "$T" != *"되묻지 않는다"* ]] && ok "결정마다 묻는 방식이면 넘길지 먼저 묻는다" || fail "묻기 방식 all: $T"
T="$(scv_rules_plan_lines english ends "/scv:promote")"
[[ "$(grep -c . <<<"$T")" == 3 && "$T" == *"hand the work to /scv:promote before editing code"* && "$T" == *"Never done without a trace"* && "$T" == *"scv/archive"*"scv/promote"* ]] \
  && ok "영어 세 줄" || fail "영어: $T"
T="$(scv_rules_plan_lines korean ends "")"
[[ "$T" == *"계획 쓰기 액션 에 넘긴다"* ]] && ok "액션 이름이 없으면 '계획 쓰기 액션'" || fail "이름 없음: $T"
B="$(scv_rules_plan_lines korean ends "/scv:promote" | wc -c | tr -d ' ')"
(( B <= 600 )) && ok "세 줄 ${B}B ≤ 600B" || fail "세 줄 ${B}B"
if [[ -f "$CORE/scripts/check-purity.sh" ]]; then
  OUT="$(bash "$CORE/scripts/check-purity.sh" "$LIB" 2>&1)"; grep -q '^OK  purity' <<<"$OUT" && ok "순수성 계약 통과" || fail "순수성: $(head -n 3 <<<"$OUT")"
fi

if ! command -v jq >/dev/null 2>&1; then
  skip "jq 없음 — 훅 시나리오(P2~P6) 생략"
else
echo "── [P2] 첫 턴에 1번씩, 둘째 턴에는 없다 ──"
P="$(mkproj p2)"
O1="$(hook "$P" s1)"; O2="$(hook "$P" s1)"; O3="$(hook "$P" s1)"
[[ "$(count "$O1" "$L1")" == 1 && "$(count "$O1" "$L2")" == 1 && "$(count "$O1" "$L3")" == 1 ]] && ok "첫 턴: 세 줄이 1번씩" || fail "첫 턴: $(count "$O1" "$L1") · $(count "$O1" "$L2") · $(count "$O1" "$L3")"
[[ "$(count "$O2" "[SCV 계획]")" == 0 && "$(count "$O3" "[SCV 계획]")" == 0 ]] && ok "둘째 · 셋째 턴: 없다" || fail "뒤 턴에 $(count "$O2" "[SCV 계획]") · $(count "$O3" "[SCV 계획]")줄"
grep -qF "/scv:promote 에 넘긴다" <<<"$O1" && ok "계획 쓰기 액션의 이름은 호스트 프로필에서" || fail "액션 이름: $(grep -F '[SCV 계획]' <<<"$O1" | head -n 1)"
grep -qF '[SCV 규칙]' <<<"$O2" && ok "둘째 턴은 규칙 한 줄 그대로" || fail "둘째 턴에 규칙 한 줄이 없다"

echo "── [P3] 맥락이 비워진 뒤(요약 · 비움 · 재개)에는 다시 한 번 ──"
( cd "$P" && bash "$STATE_SH" reset --turn-dir "scv/journal/.help-turns/s1" >/dev/null 2>&1 )
O4="$(hook "$P" s1)"; O5="$(hook "$P" s1)"
[[ "$(count "$O4" "[SCV 계획]")" == 3 && "$(count "$O5" "[SCV 계획]")" == 0 ]] && ok "초기화 뒤 첫 턴 3줄 · 그다음 0줄" || fail "초기화 뒤: $(count "$O4" "[SCV 계획]") · $(count "$O5" "[SCV 계획]")"
O6="$(hook "$P" s2)"
[[ "$(count "$O6" "[SCV 계획]")" == 3 ]] && ok "처음 온 다른 세션은 세 줄" || fail "다른 세션: $(count "$O6" "[SCV 계획]")"

echo "── [P4] 묻기 방식 · 언어 ──"
P="$(mkproj p4a '{"SCV_LANG":"korean","SCV_ASK_MODE":"every"}')"; O="$(hook "$P" s1)"
grep -qF "에 넘길지 먼저 묻는다" <<<"$O" && ! grep -qF "되묻지 않는다" <<<"$O" && ok "SCV_ASK_MODE=every: 넘길지 먼저 묻는다" || fail "every: $(grep -F '[SCV 계획]' <<<"$O" | head -n 1)"
P="$(mkproj p4b '{"SCV_LANG":"english"}')"; O="$(hook "$P" s1)"
[[ "$(count "$O" "[SCV plan]")" == 3 && "$(count "$O" "[SCV 계획]")" == 0 ]] && ok "영어 프로젝트: 영어 세 줄" || fail "english: $(count "$O" "[SCV plan]")"

echo "── [P5] 싣지 않는 곳 — 항상-켬을 끈 프로젝트 · 규칙을 매 턴 싣는 설정 ──"
P="$(mkproj p5a '{"SCV_LANG":"korean","SCV_ALWAYS_ON":"off"}')"; O="$(hook "$P" s1)"
[[ "$(count "$O" "[SCV 계획]")" == 0 ]] && ok "SCV_ALWAYS_ON=off: 싣지 않는다" || fail "always off: $(count "$O" "[SCV 계획]")줄"
P="$(mkproj p5b '{"SCV_LANG":"korean","SCV_RULES_ONCE":"off"}')"; hook "$P" s1 >/dev/null; O="$(hook "$P" s1)"
[[ "$(count "$O" "[SCV 계획]")" == 3 ]] && ok "SCV_RULES_ONCE=off: 규칙 전문과 함께 매 턴" || fail "rules-once off: $(count "$O" "[SCV 계획]")줄"

echo "── [P6] 분량 — 둘째 턴은 늘지 않고, 첫 턴은 세 줄만큼만 는다 ──"
P="$(mkproj p6)"; O1="$(hook "$P" s1)"; O2="$(hook "$P" s1)"
ADD="$(grep -F '[SCV 계획]' <<<"$O1" | wc -c | tr -d ' ')"
(( ADD > 0 && ADD <= 600 )) && ok "첫 턴에 더해진 글 ${ADD}B ≤ 600B" || fail "첫 턴 더해진 글 ${ADD}B"
[[ "$(count "$O2" "계획부터 쓴다")" == 0 ]] && ok "둘째 턴 글에는 한 글자도 더하지 않는다" || fail "둘째 턴에 남았다"
fi

echo "─────────────────────────────"; echo "  통과 $PASS · 실패 $FAIL · 생략 $SKIP"
[[ $FAIL -eq 0 ]] && { echo "  ALL GATES OK"; exit 0; } || exit 1
