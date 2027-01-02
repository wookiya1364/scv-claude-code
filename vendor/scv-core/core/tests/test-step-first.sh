#!/usr/bin/env bash
# test-step-first.sh — 단계 신호는 일하기 전에, 나온 계획은 멈춤 기록으로 (계획 20261204-wookiya1364-step-first-and-detour-record).
#
# 왜: 실제 세션(2026-12-04)에서 새 계획을 만든 뒤 17분 동안 단계 신호 없이 파일을 고쳤다. 턴 끝 검사는 "턴 끝까지 신호가 한 번이라도
# 있었나"만 봐서, 끝 직전에 신호 9개를 몰아 보낸 턴을 통과시켰다 — 그동안 SCV 창은 앞 계획을 "지금 하는 계획"으로 보였다. 또 새 계획이
# "앞 계획 도중 나왔다"고 본문에만 적고 멈춤 기록(return_to)을 남기지 않아, 창이 그 관계를 그리지 못했다.
# S1 순수: 쓰기 앞 판정 · S2 순수: 나온 계획 이름 · S3 쓰기 앞 검사: 신호 없이 scv 밖 파일 → 한 번 거절, 두 번째는 통과 ·
# S4 신호가 있으면 · scv 안 파일 · 대시보드 꺼짐 · 진행 중 계획 없음 → 거절 없음 · S5 턴 끝: 새 계획이 열린 계획 이름을 적고 멈춤 기록이
# 없으면 block detour, pause 뒤 pass · S6 이미 있던 계획 · 이름을 적지 않은 새 계획 → 막지 않음 · S7 도구 앞 훅이 거절을 낸다.
# scv-test: serial
set -uo pipefail

CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TC="$CORE/scripts/turn-check.sh"
PL="$CORE/scripts/plan-link.sh"
GUARD="$CORE/template/hooks/guard.sh"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
export SCV_TODAY=2026-12-04
unset PROMOTE_DIR ARCHIVE_DIR SCV_JOURNAL_DIR SCV_WORKSPACE_REPOS SCV_TURN_PLAN_CHECK SCV_STEP_TOOL SCV_STEP_TOOL_ON_FILE SCV_STEP_TOOL_ON_MARK 2>/dev/null || true
fail=0
ok() { echo "ok $1"; }
bad() { echo "✖ $1" >&2; fail=1; }

# shellcheck source=../scripts/lib/turn-check.sh
source "$CORE/scripts/lib/turn-check.sh"

echo "── S1 순수: 쓰기 앞 판정"
g() { scv_tc_write_gate "$@"; }
[[ "$(g yes 1 0 0 src/a.ts)" == deny ]] && ok "S1a 켜짐 · 계획 있음 · 신호 없음 · 처음 → deny" || bad "S1a $(g yes 1 0 0 src/a.ts)"
r="$(g yes 1 1 0 src/a.ts) $(g yes 1 0 1 src/a.ts) $(g no 1 0 0 src/a.ts) $(g yes 0 0 0 src/a.ts) $(g yes 1 0 0 scv/promote/x/PLAN.md) $(g yes 1 0 0 '') $(g yes 1 0 0 /tmp/x)"
[[ "$r" == "allow allow allow allow allow allow allow" ]] && ok "S1b 신호 있음 · 이미 막음 · 꺼짐 · 계획 없음 · scv 안 · 빈 경로 · 프로젝트 밖 → allow" || bad "S1b $r"

echo "── S2 순수: 새 계획이 적은 열린 계획의 이름"
d() { scv_tc_detour_named "$@"; }
T1=$'---\ntitle: B\n---\n\n이 계획은 결제 계획(a-pay) 도중 나왔다.'
T2=$'---\ntitle: B\nreturn_to: a-pay\n---\n\n이 계획은 결제 계획(a-pay) 도중 나왔다.'
[[ "$(d b-new "$T1" $'a-pay\nb-new\nc-other')" == a-pay ]] && ok "S2a 본문이 열린 계획 이름을 적음 → 그 이름" || bad "S2a $(d b-new "$T1" $'a-pay\nb-new')"
r="[$(d b-new "$T2" a-pay)] [$(d b-new $'본문만' a-pay)] [$(d b-new $'b-new 자신' b-new)] [$(d b-new "$T1" '')]"
[[ "$r" == "[] [] [] []" ]] && ok "S2b 멈춤 기록 있음 · 이름 없음 · 자기 이름 · 열린 계획 없음 → 빈 글" || bad "S2b $r"

echo "── 저장소 준비"
R="$WORK/repo"
mkdir -p "$R/scv/promote/a-pay" "$R/src"
cd "$R" || exit 1
git init -q . && git config user.email t@t && git config user.name t
printf -- '---\ntitle: 결제 계획\nslug: a-pay\nstatus: in_progress\n---\n\n# 결제 계획\n\n## Goals / Non-Goals\n\n- **Goals**\n  - 결제\n- **Non-Goals**\n  - 통계\n\n## Suggested path\n\n1. 하나\n2. 둘\n3. 셋\n' > scv/promote/a-pay/PLAN.md
printf 'a\n' > src/a.ts
git add -A && git commit -qm init
ON="$WORK/host-settings.json"; printf '{"enabledPlugins": {"dash@m": true}}' > "$ON"
export SCV_STEP_TOOL=tool_step SCV_STEP_TOOL_ON_FILE="$ON" SCV_STEP_TOOL_ON_MARK='"dash@m": true'
reset() { git reset -q --hard HEAD; git clean -qfdx; rm -rf scv/journal; }
start() { printf '%s' "${1:-결제를 만들어}" | bash "$TC" start --session s1; }
gate() { bash "$TC" write-gate --session s1 "$1"; }
W() { bash "$TC" touch --session s1 --kind write "$1"; }

echo "── S3 쓰기 앞 검사"
reset; start
o1="$(gate "$R/src/a.ts")"; o2="$(gate "$R/src/a.ts")"
[[ "$o1" == *"[SCV 단계 먼저]"*tool_step* ]] && ok "S3a 신호 없이 scv 밖 파일 → 거절 글(도구 이름 포함)" || bad "S3a [$o1]"
[[ -z "$o2" ]] && ok "S3b 같은 턴의 두 번째 쓰기 → 거절 없음" || bad "S3b [$o2]"
bash "$TC" end --session s1 >/dev/null; start "다음 일"; o3="$(gate "$R/src/a.ts")"
[[ -n "$o3" ]] && ok "S3c 새 턴에는 다시 한 번 거절" || bad "S3c 새 턴에 거절 없음"

echo "── S4 거절하지 않는 경우"
reset; start; bash "$TC" step --session s1 --tool tool_step; o="$(gate "$R/src/a.ts")"
[[ -z "$o" ]] && ok "S4a 이번 턴에 단계 신호가 있으면 거절 없음" || bad "S4a [$o]"
reset; start; o="$(gate "$R/scv/promote/a-pay/PLAN.md")"
[[ -z "$o" ]] && ok "S4b scv 안의 파일(계획 글) → 거절 없음" || bad "S4b [$o]"
printf '{"enabledPlugins": {"dash@m": false}}' > "$ON"; reset; start; o="$(gate "$R/src/a.ts")"
[[ -z "$o" ]] && ok "S4c 대시보드가 꺼지면 거절 없음" || bad "S4c [$o]"
printf '{"enabledPlugins": {"dash@m": true}}' > "$ON"
sed -i.bak 's/^status: in_progress/status: done/' scv/promote/a-pay/PLAN.md && rm -f scv/promote/a-pay/PLAN.md.bak
start; o="$(gate "$R/src/a.ts")"; git checkout -q -- scv/promote/a-pay/PLAN.md
[[ -z "$o" ]] && ok "S4d 진행 중 계획이 없으면 거절 없음" || bad "S4d [$o]"

echo "── S5 · S6 턴 끝: 나온 계획의 멈춤 기록"
verdict() { bash "$TC" end --session s1 | sed -n 's/^TURN_PLAN: //p'; }
new_plan() {  # <이름> <본문 한 줄>
  mkdir -p "scv/promote/$1"
  printf -- '---\ntitle: %s\nslug: %s\nstatus: planned\n---\n\n# %s\n\n%s\n\n## Goals / Non-Goals\n\n- **Goals**\n  - 환불\n- **Non-Goals**\n  - 통계\n\n## Suggested path\n\n1. 하나\n2. 둘\n' "$1" "$1" "$1" "$2" > "scv/promote/$1/PLAN.md"
}
reset; start; bash "$TC" step --session s1 --tool tool_step
new_plan b-refund '이 계획은 결제 계획(a-pay) 도중 나왔다. 다 만들면 돌아간다.'
W src/a.ts; printf 'x\n' >> src/a.ts
printf '%s' "bash $PL progress b-refund --step 1 --note '환불'" | bash "$TC" receipt --session s1; bash "$PL" progress b-refund --step 1 --note '환불' >/dev/null 2>&1
o="$(bash "$TC" end --session s1)"
[[ "$(sed -n 's/^TURN_PLAN: //p' <<< "$o")" == block ]] && grep -q 'TURN_PLAN_REASON: \[SCV 나온 계획\].*b-refund.*a-pay.*pause a-pay --by b-refund' <<< "$o" \
  && ok "S5a 새 계획이 열린 계획 이름을 적고 멈춤 기록 없음 → block, pause 명령을 알림" || bad "S5a $o"
bash "$PL" pause a-pay --by b-refund --resume-at 2 --why '결제 계획 도중 나옴' >/dev/null 2>&1
v="$(verdict)"
[[ "$v" == pass ]] && ok "S5b pause 뒤 → pass" || bad "S5b $v"

reset; start; bash "$TC" step --session s1 --tool tool_step
new_plan c-free '따로 하는 일이다.'
W src/a.ts; printf 'x\n' >> src/a.ts
printf '%s' "bash $PL progress c-free --step 1 --note '시작'" | bash "$TC" receipt --session s1; bash "$PL" progress c-free --step 1 --note '시작' >/dev/null 2>&1
v="$(verdict)"
[[ "$v" == pass ]] && ok "S6a 열린 계획 이름을 적지 않은 새 계획 → pass" || bad "S6a $v"
reset; new_plan d-old '결제 계획(a-pay) 과 같이 본다.'; git add -A && git commit -qm d-old
start; bash "$TC" step --session s1 --tool tool_step
W src/a.ts; printf 'x\n' >> src/a.ts
printf '%s' "bash $PL progress d-old --step 1 --note '이어감'" | bash "$TC" receipt --session s1; bash "$PL" progress d-old --step 1 --note '이어감' >/dev/null 2>&1
v="$(verdict)"; git reset -q --hard HEAD~1
[[ "$v" == pass ]] && ok "S6b 턴 전부터 있던 계획 → 막지 않음" || bad "S6b $v"

# S6c — 시작하지 않은(planned) 계획은 멈출 일이 없다: "그 계획 다음에 만든다"고 차례만 적은 새 계획은 막지 않는다 (계획 20270102-auto-a345e4)
reset; new_plan e-next '아직 시작하지 않은 계획이다.'; git add -A && git commit -qm e-next
start; bash "$TC" step --session s1 --tool tool_step
new_plan f-after '앞 계획 e-next 다음에 만든다.'
W src/a.ts; printf 'x\n' >> src/a.ts; bash "$PL" progress f-after --step 1 --note '시작' >/dev/null 2>&1
v="$(verdict)"; sed -i.bak 's/^status: planned/status: in_progress/' scv/promote/e-next/PLAN.md; rm -f scv/promote/e-next/PLAN.md.bak; v2="$(verdict)"; git reset -q --hard HEAD~1
[[ "$v" == pass && "$v2" == block ]] && ok "S6c 시작 안 한 계획의 이름을 적음 → pass, 진행 중이면 그대로 block" || bad "S6c $v $v2"

# S6d — 단계 도구는 진행 중 계획만 받는다: 이 턴의 기록이 모두 이미 끝난(done) 계획에 있으면 단계 보고를 시키지 않는다
reset; new_plan g-done '끝난 일이다.'; sed -i.bak 's/^status: planned/status: in_progress/' scv/promote/g-done/PLAN.md; rm -f scv/promote/g-done/PLAN.md.bak; git add -A && git commit -qm g-done
start; W src/a.ts; printf 'x\n' >> src/a.ts; bash "$PL" progress g-done --step 1 --note '한 일' >/dev/null 2>&1
o="$(bash "$TC" end --session s1)"; sed -i.bak 's/^status: in_progress/status: done/' scv/promote/g-done/PLAN.md; rm -f scv/promote/g-done/PLAN.md.bak; v="$(verdict)"; git reset -q --hard HEAD~1
[[ "$o" == *"TURN_PLAN: block"*"[SCV 단계 보고]"* && "$v" == pass ]] && ok "S6d 진행 중 계획에 적은 턴은 단계 보고를 시키고, 끝난 계획에만 적은 턴은 시키지 않음" || bad "S6d [$o] $v"

echo "── S7 도구 앞 훅"
reset; start
IN="$(jq -cn --arg p "$R/src/a.ts" --arg c "$R" '{tool_name:"Edit",session_id:"s1",cwd:$c,transcript_path:"",tool_input:{file_path:$p,old_string:"a",new_string:"b"}}')"
o="$(printf '%s' "$IN" | SCV_GUARD_MODE=gate-any SCV_GUARD_SCRIPTS="$CORE/scripts" bash "$GUARD" 2>/dev/null)"
[[ "$o" == *'"permissionDecision":"deny"'*'SCV 단계 먼저'* ]] && ok "S7a 도구 앞 훅이 첫 쓰기를 거절" || bad "S7a [$o]"
o="$(printf '%s' "$IN" | SCV_GUARD_MODE=gate-any SCV_GUARD_SCRIPTS="$CORE/scripts" bash "$GUARD" 2>/dev/null)"
[[ "$o" != *'SCV 단계 먼저'* ]] && ok "S7b 두 번째 쓰기는 이 검사로 막지 않음" || bad "S7b [$o]"

echo
[[ $fail -eq 0 ]] && echo "test-step-first: PASS" || echo "test-step-first: FAIL"
exit $fail
