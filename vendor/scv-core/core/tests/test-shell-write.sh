#!/usr/bin/env bash
# test-shell-write.sh — 코드 파일은 셸 명령이 아니라 쓰기 도구로 고친다 (계획 20261204-wookiya1364-step-first-and-detour-record 6단계).
#
# 왜: 업데이트 뒤 실제 세션(2026-12-05)이 코드를 셸 명령(파이썬 · sed -i)으로 36번 고치고 쓰기 도구는 3번(계획 글) 썼다. 셸로 고친 줄은
# 앱 화면에 보이지 않고, 도구 앞 검사는 무엇을 고칠지 미리 알지 못해 "신호 전 첫 쓰기" 검사가 한 번도 걸리지 않았다.
# W1 순수: 셸 명령이 고치려는 코드 파일 · W2 순수: 고치지 않는 명령 · 프로젝트 밖 · scv 안 · 코드가 아닌 파일 · W3 검사: 거절 글,
# 같은 명령을 다시 보내면 지나감, 다른 명령은 다시 거절 · W4 도구 앞 훅이 셸 명령을 거절하고 쓰기 도구는 이 검사로 막지 않음.
# scv-test: serial
set -uo pipefail

CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TC="$CORE/scripts/turn-check.sh"
GUARD="$CORE/template/hooks/guard.sh"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
export SCV_TODAY=2026-12-05
unset PROMOTE_DIR ARCHIVE_DIR SCV_JOURNAL_DIR SCV_WORKSPACE_REPOS SCV_TURN_PLAN_CHECK SCV_STEP_TOOL SCV_STEP_TOOL_ON_FILE SCV_STEP_TOOL_ON_MARK 2>/dev/null || true
fail=0
ok() { echo "ok $1"; }
bad() { echo "✖ $1" >&2; fail=1; }

# shellcheck source=../scripts/lib/turn-check.sh
source "$CORE/scripts/lib/turn-check.sh"
t() { scv_tc_shell_write_target "$1" "${2:-/p}"; }

echo "── W1 순수: 셸 명령이 고치려는 코드 파일"
PY=$'cd /p; python3 - <<\'EOF\'\np=\'packages/x/src/v.ts\'; s=open(p).read(); open(p,\'w\').write(s.replace(\'a\',\'b\'))\nEOF'
r="[$(t "sed -i '' 's/a/b/' src/a.ts")] [$(t "$PY")] [$(t 'echo 1 > src/out.json')] [$(t "node -e \"require('fs').writeFileSync('src/gen.js','x')\"")] [$(t "sed -i '' 's/a/b/' /p/src/a.ts")] [$(t "perl -pi -e 's/a/b/' lib/m.rs")] [$(t 'printf x | tee -a app/main.py')]"
[[ "$r" == "[src/a.ts] [packages/x/src/v.ts] [src/out.json] [src/gen.js] [src/a.ts] [lib/m.rs] [app/main.py]" ]] && ok "W1 sed -i · 파이썬 쓰기 · 리다이렉트 · node 쓰기 · 프로젝트 안 절대 경로 · perl -pi · tee → 그 파일" || bad "W1 $r"

echo "── W2 순수: 막지 않는 명령"
r="[$(t 'cat src/a.ts')] [$(t 'grep -n foo src/a.ts > /dev/null')] [$(t 'bash core/tests/x.sh > /tmp/log.txt 2>&1')] [$(t "sed -i '' 's/a/b/' scv/promote/x/PLAN.md")] [$(t $'python3 - <<\'EOF\'\nopen(\'scv/x.json\',\'w\').write(\'1\')\nEOF')] [$(t 'echo x > /tmp/a.ts')] [$(t 'echo x > ../other/a.ts')] [$(t 'cat a.ts | tee -a notes.txt')] [$(t "sed -i '' 's/a/b/' node_modules/p/i.js")] [$(t "sed -n '1,5p' src/a.ts")]"
[[ "$r" == "[] [] [] [] [] [] [] [] [] []" ]] && ok "W2 읽기 · 버리는 출력 · 임시 파일 · scv 안 · 프로젝트 밖 · 코드 아닌 파일 · node_modules · sed -n → 빈 글" || bad "W2 $r"

echo "── 저장소 준비"
R="$WORK/repo"; mkdir -p "$R/scv/promote" "$R/src"; cd "$R" || exit 1
git init -q . && git config user.email t@t && git config user.name t
printf 'a\n' > src/a.ts; : > scv/promote/.keep; git add -A && git commit -qm init   # 빈 폴더는 정리 때 지워진다 — 훅이 프로젝트를 찾게 둔다
reset() { git reset -q --hard HEAD; git clean -qfdx; rm -rf scv/journal; }
start() { printf '%s' "${1:-고쳐 줘}" | bash "$TC" start --session s1; }
gate() { printf '%s' "$1" | bash "$TC" shell-gate --session s1; }

echo "── W3 셸 쓰기 검사"
reset; start
C1="sed -i '' 's/a/b/' src/a.ts"
o1="$(gate "$C1")"; o2="$(gate "$C1")"; o3="$(gate "sed -i '' 's/a/c/' src/a.ts")"; o4="$(gate 'cat src/a.ts')"
[[ "$o1" == *"[SCV 쓰기 도구로]"*"src/a.ts"* ]] && ok "W3a 셸로 코드 파일을 고치려 함 → 거절 글(파일 이름 포함)" || bad "W3a [$o1]"
[[ -z "$o2" ]] && ok "W3b 같은 명령을 다시 보냄 → 지나감" || bad "W3b [$o2]"
[[ -n "$o3" ]] && ok "W3c 다른 명령 → 다시 거절" || bad "W3c 거절 없음"
[[ -z "$o4" ]] && ok "W3d 읽기 명령 → 거절 없음" || bad "W3d [$o4]"
export SCV_TURN_PLAN_CHECK=off; reset; start; o="$(gate "$C1")"; unset SCV_TURN_PLAN_CHECK
[[ -z "$o" ]] && ok "W3e 턴 검사가 꺼진 프로젝트 → 거절 없음" || bad "W3e [$o]"

echo "── W4 도구 앞 훅"
reset; start
IN="$(jq -cn --arg c "$C1" --arg d "$R" '{tool_name:"Bash",session_id:"s1",cwd:$d,transcript_path:"",tool_input:{command:$c}}')"
o="$(printf '%s' "$IN" | SCV_GUARD_MODE=gate-any SCV_GUARD_SCRIPTS="$CORE/scripts" bash "$GUARD" 2>/dev/null)"
[[ "$o" == *'"permissionDecision":"deny"'*'SCV 쓰기 도구로'* ]] && ok "W4a 셸로 코드 파일을 고치는 명령 → 도구 앞 거절" || bad "W4a [$o]"
EIN="$(jq -cn --arg p "$R/src/a.ts" --arg d "$R" '{tool_name:"Edit",session_id:"s1",cwd:$d,transcript_path:"",tool_input:{file_path:$p,old_string:"a",new_string:"b"}}')"
o="$(printf '%s' "$EIN" | SCV_GUARD_MODE=gate-any SCV_GUARD_SCRIPTS="$CORE/scripts" bash "$GUARD" 2>/dev/null)"
[[ "$o" != *'SCV 쓰기 도구로'* ]] && ok "W4b 쓰기 도구는 이 검사로 막지 않음" || bad "W4b [$o]"

echo
[[ $fail -eq 0 ]] && echo "test-shell-write: PASS" || echo "test-shell-write: FAIL"
exit $fail
