#!/usr/bin/env bash
# test-agent-files-not-mine.sh — 맡긴 에이전트가 고친 파일을 본 세션 몫으로 세지 않는다 (계획 20270102-auto-a345e4).
#
# 왜: 도구 앞 훅은 에이전트 안의 부름에도 돌고, 그때마다 파일을 본 세션의 '내 파일'에 적었다 — 도구를 하나도 안 쓴 턴이 "파일 5개가
# 바뀌었는데"로 막혔다. 에이전트 쪽에서 기록을 요구받는 것(record.sh stop-check)만 뺀다: 장부에 맡긴 줄이 없거나, 대조 없이 끝났거나,
# 다른 저장소의 파일이거나, 본 세션도 고친 파일은 지금처럼 본 세션 몫이다.
#
# Run: bash core/tests/test-agent-files-not-mine.sh
set -uo pipefail
CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"; TC="$CORE/scripts/turn-check.sh"; GUARD="$CORE/template/hooks/guard.sh"
WORK="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$WORK"' EXIT
export SCV_TODAY=2027-01-02
unset PROMOTE_DIR ARCHIVE_DIR SCV_JOURNAL_DIR SCV_WORKSPACE_REPOS SCV_TURN_PLAN_CHECK SCV_RECORD_CHECK SCV_STEP_TOOL SCV_STEP_TOOL_ON_FILE SCV_STEP_TOOL_ON_MARK 2>/dev/null || true
fail=0
ok() { echo "ok $1"; }
bad() { echo "✖ $1" >&2; fail=1; }

P="$WORK/p"; Q="$WORK/q"
for r in "$P" "$Q"; do
  mkdir -p "$r/src" "$r/scv/promote" "$r/scv/journal/.help-turns/me"
  ( cd "$r" && git init -q . && git config user.email t@t && git config user.name t \
    && for f in a b c; do printf '%s\n' "$f" > "src/$f.ts"; done && : > scv/promote/.keep && printf 'journal/\n' > scv/.gitignore && git add -A && git commit -qm init ) || exit 1
done
cd "$P" || exit 1
J="$P/scv/journal"; S="$J/.help-turns/me/.turn-plan"
row() { local IFS=$'\t'; printf '%s\n' "$*" >> "$J/.lead-ledger"; }
rec() { local IFS=$'\t'; printf '%s\n' "$*" >> "$J/.record-ledger"; }
fresh() { ( cd "$P" && git reset -q --hard HEAD && git clean -qfd ); ( cd "$Q" && git reset -q --hard HEAD ); rm -rf "$S"; : > "$J/.lead-ledger"; : > "$J/.record-ledger"; row launch 100 me A1 plan-x 1 일; printf '고쳐 줘' | bash "$TC" start --session me; }
me() { bash "$TC" touch --session me "$@"; }
end() { bash "$TC" end --session me 2>&1; }
passes() { [[ "$1" == "TURN_PLAN: pass" ]]; }
blocks() { [[ "$1" == *"TURN_PLAN: block"* && "$1" == *"$2"* ]]; }

echo "── A1 에이전트가 고친 것"
fresh; me --kind write --agent A1 "$P/src/a.ts"; printf 'x\n' >> src/a.ts; o="$(end)"
passes "$o" && ok "A1a 도는 에이전트가 쓰기 도구로 고친 파일 → 본 세션을 막지 않는다" || bad "A1a [$o]"
rec pass 150 A1 d; row end 160 me A1 plan-x; o="$(end)"
passes "$o" && ok "A1b 기록 대조를 받고 끝난 뒤에도(끝 알림으로 열린 짧은 턴) 막지 않는다" || bad "A1b [$o]"
fresh; me --kind shell --agent A1; printf 'x\n' >> src/b.ts; me --kind read --agent A1; o="$(end)"
passes "$o" && ok "A1c 본 세션이 셸을 안 쓴 동안 에이전트의 셸 명령이 바꾼 파일 → 막지 않는다" || bad "A1c [$o]"
fresh; me --kind shell; me --kind write --agent A1 "$P/src/a.ts"; printf 'x\n' >> src/a.ts; me --kind read; o="$(end)"
passes "$o" && ok "A1d 본 세션의 셸 명령이 도는 사이 에이전트가 쓰기 도구로 고친 파일 → 막지 않는다" || bad "A1d [$o]"
fresh; me --kind shell; end >/dev/null; me --kind shell --agent A1; printf 'x\n' >> src/b.ts; o="$(end)"
passes "$o" && ok "A1e 본 세션의 앞 명령은 지난 턴 끝에 끝났다 → 그 뒤 에이전트의 셸 변경은 막지 않는다" || bad "A1e [$o]"

git -C "$P" worktree add -q "$WORK/wt" -b side 2>/dev/null
fresh; me --kind write --agent A1 "$WORK/wt/src/a.ts"; printf 'x\n' >> "$WORK/wt/src/a.ts"; o="$(end)"
passes "$o" && ok "A1f 같은 저장소의 다른 작업 폴더에서 에이전트가 고친 파일 → 막지 않는다" || bad "A1f [$o]"

echo "── A2 본 세션 몫은 그대로"
fresh; me --kind write "$P/src/a.ts"; printf 'x\n' >> src/a.ts; o="$(end)"
blocks "$o" "파일 1개" && ok "A2a 본 세션이 고친 파일 → 막는다" || bad "A2a [$o]"
fresh; me --kind write --agent A1 "$P/src/a.ts"; me --kind write "$P/src/a.ts"; printf 'x\n' >> src/a.ts; o="$(end)"
blocks "$o" "파일 1개" && ok "A2b 에이전트와 본 세션이 함께 고친 파일 → 막는다" || bad "A2b [$o]"
fresh; me --kind shell; printf 'x\n' >> src/a.ts; me --kind shell --agent A1; printf 'x\n' >> src/b.ts; me --kind read; o="$(end)"
blocks "$o" "파일 2개" && ok "A2c 본 세션의 셸 명령이 아직 돌 수 있으면 셸 변경은 본 세션 몫" || bad "A2c [$o]"
fresh; me --kind shell --background true; end >/dev/null; me --kind shell --agent A1; printf 'x\n' >> src/b.ts; o="$(end)"
blocks "$o" "파일 1개" && ok "A2d 본 세션이 뒤로 보낸 명령은 턴이 끝나도 돈다 → 본 세션 몫" || bad "A2d [$o]"

echo "── A3 에이전트 쪽에서 기록을 요구받지 않는 것은 본 세션이 챙긴다"
fresh; me --kind write --agent ZZ "$P/src/a.ts"; printf 'x\n' >> src/a.ts; o="$(end)"
blocks "$o" "파일 1개" && ok "A3a 장부에 맡긴 줄이 없는 에이전트(에이전트가 띄운 에이전트) → 막는다" || bad "A3a [$o]"
fresh; me --kind write --agent A1 "$P/src/a.ts"; printf 'x\n' >> src/a.ts; row end 160 me A1 plan-x; o="$(end)"
blocks "$o" "파일 1개" && ok "A3b 대조 없이 끝난(끊긴) 에이전트 → 막는다" || bad "A3b [$o]"
fresh; me --kind write --agent A1 "$P/src/a.ts"; printf 'x\n' >> src/a.ts; rec back 150 A1 record; row end 160 me A1 plan-x; o="$(end)"
blocks "$o" "파일 1개" && ok "A3c 되돌림을 받은 채 끊긴 에이전트 → 막는다" || bad "A3c [$o]"
fresh; me --kind write --agent A1 "$P/src/a.ts"; printf 'x\n' >> src/a.ts; o="$(end)"; printf '다음 말' | bash "$TC" start --session me; row end 160 me A1 plan-x; o2="$(end)"
passes "$o" && blocks "$o2" "파일 1개" && ok "A3d 앞 턴에 고친 에이전트가 뒤 턴에 끊겨도 그 파일을 챙긴다" || bad "A3d [$o] [$o2]"
fresh; me --kind write --agent A1 "$Q/src/a.ts"; printf 'x\n' >> "$Q/src/a.ts"; o="$(end)"
blocks "$o" "파일 1개" && ok "A3e 다른 저장소의 파일(에이전트의 끝 대조가 못 보는 것) → 막는다" || bad "A3e [$o]"
fresh; export SCV_RECORD_CHECK=off; me --kind write --agent A1 "$P/src/a.ts"; printf 'x\n' >> src/a.ts; o="$(end)"; unset SCV_RECORD_CHECK
blocks "$o" "파일 1개" && ok "A3f 기록 대조를 꺼 두었으면 지금처럼 막는다" || bad "A3f [$o]"

echo "── A4 도구 앞 훅이 누구의 부름인지 넘긴다"
if command -v jq >/dev/null 2>&1; then
  fresh
  hook() { jq -cn --arg c "$P" --arg f "$P/src/a.ts" --arg a "$1" --arg id "$2" '{session_id:"me",cwd:$c,tool_name:"W",tool_use_id:$id,tool_input:{file_path:$f,content:"x"}} + (if $a == "" then {} else {agent_id:$a} end)' \
    | SCV_GUARD_MODE=gate-any SCV_GUARD_SCRIPTS="$CORE/scripts" SCV_GUARD_STATE="$WORK/gs" bash "$GUARD" >/dev/null 2>&1; }
  hook A1 t1; printf 'x\n' >> src/a.ts; o="$(end)"; hook "" t2; o2="$(end)"
  passes "$o" && blocks "$o2" "파일 1개" && ok "A4 에이전트 번호가 든 부름은 에이전트 몫, 없는 부름은 본 세션 몫" || bad "A4 [$o] [$o2]"
fi
exit "$fail"
