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

echo "── W5 순수: 쓰는 자리가 아닌 곳의 파일 이름으로는 막지 않는다 (계획 20261206-wookiya1364-shell-gate-write-position)"
NOTE=$'python3 - <<\'EOF\'\nopen(\'scv/raw/note.md\',\'a\').write(\'src/a.ts 를 고침\')\nEOF'
r="[$(t "$NOTE")] [$(t "bash tools/build.sh && python3 -c \"open('/tmp/r.txt','w').write('ok')\"")] [$(t "grep -n x src/a.ts; sed -i '' 's/a/b/' scv/promote/x/PLAN.md")] [$(t 'P=/tmp/work; echo 1 > "$P/out.json"')] [$(t 'bash tools/teeth/build.sh | bash tools/teeth/up.sh')]"
[[ "$r" == "[] [] [] [] []" ]] && ok "W5 글 속 파일 이름 · 실행만 하는 파일 · 읽기만 하는 파일 · 임시 폴더를 가리키는 변수 · 낱말 속 tee 글자 → 빈 글" || bad "W5 $r"

echo "── W6 순수: 진짜 편집은 그대로 막는다"
PW=$'python3 - <<\'EOF\'\nfrom pathlib import Path\nPath(\'lib/m.py\').write_text(\'x\')\nEOF'
r="[$(t 'echo 1 >> src/log.json')] [$(t 'echo x | tee src/a.ts')] [$(t "sed -i 's/a/b/' src/a.ts")] [$(t "$PW")]"
[[ "$r" == "[src/log.json] [src/a.ts] [src/a.ts] [lib/m.py]" ]] && ok "W6 덧붙여 내보내기 · tee · GNU 꼴의 sed -i · write_text → 그 파일" || bad "W6 $r"
r="[$(t "sed -i '' 's/a|b/c;d/' src/a.ts")] [$(t 'sed -i -E "s/(x|y)&z/w/" src/b.ts')] [$(t "cd web && sed -i '' -e 's/a/b/' -e 's/c/d/' src/c.css")]"
[[ "$r" == "[src/a.ts] [src/b.ts] [src/c.css]" ]] && ok "W6b sed 식 안에 | ; & 가 있어도 → 그 파일" || bad "W6b $r"

echo "── W7 순수: 다른 토막의 파일은 보지 않는다"
r="[$(t "cat src/a.ts; sed -i '' 's/a/b/' scv/promote/x/PLAN.md")] [$(t "sed -i '' 's/a/b/' /tmp/x.txt && node tools/run.js")] [$(t "git commit -m \"note\" && sed -i '' 's/a/b/' notes.txt")]"
[[ "$r" == "[] [] []" ]] && ok "W7 sed -i 가 있는 토막에 프로젝트의 코드 파일이 없음 → 빈 글" || bad "W7 $r"

echo "── W8 순수: 경로 앞의 변수를 푼다"
r="[$(t "F=src/a.ts; sed -i '' 's/a/b/' \"\$F\"")] [$(t 'D=src; echo 1 > "$D/out.json"')] [$(t 'D=/tmp/w; echo 1 > "$D/out.json"')] [$(t "for f in src/a.ts src/b.ts; do sed -i '' 's/a/b/' \"\$f\"; done")] [$(t "for f in notes.txt log.md; do sed -i '' 's/a/b/' \"\$f\"; done")] [$(t 'echo 1 > "$UNKNOWN/out.json"')] [$(t 'D="$(mktemp -d)"; echo 1 > "$D/out.json"')]"
[[ "$r" == "[src/a.ts] [src/out.json] [] [src/a.ts] [] [] []" ]] && ok "W8 대입 · for 목록으로 풀면 그 파일, 임시 폴더 · 코드 아닌 목록 · 못 푸는 변수 · 명령 치환 → 빈 글" || bad "W8 $r"
r="[$(scv_tc_shell_for_list f 'for f in *.ts; do cat "$f"; done')]"
[[ "$r" == "[*.ts]" ]] && ok "W8b for 목록의 별표는 펼치지 않는다(파일 시스템을 보지 않음)" || bad "W8b $r"

echo "── W9 순수: 파일을 쓰는 스크립트 — 따옴표째 적힌 코드 파일 이름만 본다"
S1=$'python3 - <<\'EOF\'\nopen(\'/tmp/r.txt\',\'w\').write(\'done: src/a.ts\')\nEOF'
S2=$'python3 - <<\'EOF\'\nnames=[\'src/a.ts\']\nopen(\'/tmp/r.txt\',\'w\').write(str(names))\nEOF'
r="[$(t "$S1")] [$(t "$S2")] [$(t "node -e \"require('fs').writeFileSync('src/gen.js','x')\"")]"
[[ "$r" == "[] [src/a.ts] [src/gen.js]" ]] && ok "W9 글 속 이름 → 빈 글 · 따옴표째 적힌 이름 → 그 파일 · node 쓰기 → 그 파일" || bad "W9 $r"

echo "── W10 순수: 토막 내기 — 따옴표 · 한글 · 긴 글"
r="$(scv_tc_shell_segments "echo 가; sed -i '' 's/가|나/다;라/' 한글.ts && cat \"a;b\" | wc")"
[[ "$r" == $'echo 가\n sed -i \'\' \'s/가|나/다;라/\' 한글.ts \n\n cat "a;b" \n wc' ]] && ok "W10a 따옴표 밖의 ; & | 에서만 자르고 한글이 깨지지 않음" || bad "W10a [$r]"
k="가나다"; scv_tc_shell_segments "x; y" >/dev/null; [[ ${#k} -eq 3 ]] && ok "W10b 함수를 부른 뒤에도 글자 수 세기가 그대로(언어 설정을 남기지 않음)" || bad "W10b ${#k}"
Q="sed -i '' 's/a/b/' src/long.ts \"$(printf 'x%.0s' {1..600})\"; cat notes.txt"
[[ "$(t "$Q")" == "src/long.ts" ]] && ok "W10c 256바이트보다 긴 따옴표 글이 있어도 토막이 맞음" || bad "W10c [$(t "$Q")]"
LONG=""; i=0; while (( ${#LONG} < 20000 )); do i=$((i+1)); LONG+="echo \"step ${i}: it's fine\" | grep -c 'x|y' && "; done
SECONDS=0; a="$(t "${LONG}true")"; b="$(t "sed -i '' 's/a|b/c;d/' notes.txt; ${LONG}true")"; c="$(t "${LONG}sed -i '' 's/a/b/' src/a.ts")"
[[ -z "$a" && -z "$b" && $SECONDS -le 3 ]] && ok "W10d 2만 자 명령 셋의 판정이 3초 안(${SECONDS}초)" || bad "W10d ${SECONDS}초 [$a] [$b]"
[[ "$c" == "src/a.ts" ]] && ok "W10e 16384자 뒤에 있는 sed -i 의 파일도 잡는다(뒤의 글은 한 토막)" || bad "W10e [$c]"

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

echo "── W11 순수: 폴더를 옮긴 뒤 쓰는 자리의 폴더 (계획 20261206-wookiya1364-shell-gate-write-position 7단계)"
w() { scv_tc_shell_cwd_at "$1" "$2" "${3:-/p}"; }
r="[$(w 'cd /tmp/w && echo 1 > out.json' out.json)] [$(w 'echo 1 > src/a.ts' src/a.ts)] [$(w 'cd build && echo 1 > gen.json' gen.json)] [$(w 'cd /tmp/w && cd sub && echo 1 > a.py' a.py)] [$(w '{ cd /tmp/w; echo 1 > a.py; }' a.py)] [$(w 'cd "/tmp/my w" && echo 1 > a.py' a.py)]"
[[ "$r" == "[/tmp/w] [.] [./build] [/tmp/w/sub] [/tmp/w] [/tmp/my w]" ]] && ok "W11a 절대 경로 · 옮기지 않음 · 상대 경로 · 두 번 옮김 · 중괄호 · 빈칸 든 따옴표 경로" || bad "W11a $r"
r="[$(w 'cd /tmp/w && echo 1 > /p/src/a.ts' src/a.ts)] [$(w 'cd "$D" && echo 1 > a.py' a.py)] [$(w '(cd /tmp/w && echo 1 > a.py)' a.py)] [$(w 'cd /tmp/w && echo 1 > a.py && cd /q && cat a.py' a.py)] [$(w 'F=a.py; cd /tmp/w; echo 1 > "$F"' a.py)] [$(w 'cd /tmp/w; if true; then cd /q; fi; echo 1 > a.py' a.py)] [$(w 'cd /tmp/w && bash -c "cd /q && echo 1 > a.py"' a.py)] [$(w 'pushd /tmp/w; echo 1 > a.py' a.py)] [$(w 'cd ~/w && echo 1 > a.py' a.py)] [$(w 'cd - && echo 1 > a.py' a.py)] [$(w 'cd /tmp/w && echo 1 > sub/a.py' a.py)]"
[[ "$r" == "[] [] [] [] [] [] [] [] [] [] []" ]] && ok "W11b 프로젝트의 절대 경로 · 변수 폴더 · 괄호 안 · 옮긴 뒤 다른 폴더에서 같은 이름 · 변수에 담은 파일 · then 뒤 · 따옴표 안 · pushd · ~ · - · 다른 파일 → 모름" || bad "W11b $r"
r="[$(w 'cd /tmp/w && echo 1 > a.py && cd /q && ls' a.py)] [$(w 'cd /tmp/w; F=a.py; echo 1 > "$F"' a.py)] [$(w 'cd /tmp/w && for f in a.py; do echo 1 > "$f"; done' a.py)] [$(w 'cd /tmp/w && for f in a.py; do echo 1 > "$f"; done; cd /q' a.py)]"
[[ "$r" == "[/tmp/w] [/tmp/w] [/tmp/w] []" ]] && ok "W11g 쓴 뒤에 폴더를 옮겨도 그 파일이 다시 안 나오면 따라감 · 변수 · for 목록은 뒤에 옮기지 않을 때만" || bad "W11g $r"
H1=$'cd /tmp/w\ncat > run.sh <<\'EOF\'\ncd /q\necho hi\nEOF\nbash run.sh'
H2=$'cd /tmp/w && python3 - <<\'EOF\'\nopen(\'a.py\',\'w\').write(\'x\')\nEOF'
H3=$'cd /tmp/w && python3 - <<\'EOF\'\nimport os\nos.chdir(\'/q\')\nopen(\'a.py\',\'w\').write(\'x\')\nEOF'
H4=$'cd /tmp/w && python3 - <<\'EOF\'\nopen(\'/p/a.py\',\'w\').write(\'x\')\nEOF'
H5=$'cd /tmp/w && bash <<\'EOF\'\ncd /q\necho 1 > a.py\nEOF'
r="[$(w "$H1" run.sh)] [$(w "$H2" a.py)] [$(w "$H3" a.py)] [$(w "$H4" a.py)] [$(w "$H5" a.py)] [$(w 'cd /tmp/w; D="$(cd sub && pwd)"; echo 1 > a.py' a.py)]"
[[ "$r" == "[/tmp/w] [/tmp/w] [] [] [] [/tmp/w]" ]] && ok "W11c 여기 문서: 몸통의 cd 는 옮김이 아님 · 몸통의 파일은 시작 자리의 폴더 · chdir · 프로젝트 경로 · 몸통이 옮기며 씀 → 모름 · 명령 치환 안의 cd 는 둠" || bad "W11c $r"
H6=$'cd /tmp/w; python3 - <<\'EOF\'\np=\'a.py\'; s=open(p).read(); open(p,\'w\').write(s)\nEOF\ncp /p/art/x.webp .; ls'
H7=$'cd /tmp/w && C=/p/scv/x python3 - <<\'EOF\'\nimport os\nc=os.environ["C"]\nopen(os.path.join(c,\'a.html\'),\'w\').write(\'x\')\nEOF'
H8=$'cd /tmp/w && python3 - <<EOF\nopen(\'a.py\',\'w\').write(\'$X\')\nEOF'
H9=$'cd /tmp/w && python3 - <<\'EOF\'\nimport re\nopen(\'a.py\',\'w\').write(re.sub(\'x$\',\'y\',\'x\'))\nEOF\ncd /p && git status'
H10=$'cd /tmp/w\ncat > mk.py <<\'E\'\nopen(\'/p/data/in.json\').read()\nopen(\'out.txt\',\'w\').write(\'x\')\nE\npython3 mk.py'
r="[$(w "$H6" a.py)] [$(w "$H7" a.html)] [$(w "$H8" a.py)] [$(w "$H9" a.py)] [$(w "$H10" mk.py)] [$(w "cd /tmp/w && python3 -c \"open('a.py', 'w').write('x')\"" a.py)] [$(w 'cd /tmp/w && python3 -c "import os; open(os.path.join(os.environ[\"R\"], '"'a.py'"'), '"'w'"').write(1)"' a.py)]"
[[ "$r" == "[/tmp/w] [] [] [/tmp/w] [/tmp/w] [/tmp/w] []" ]] && ok "W11h 스크립트 안의 파일: 그대로 쓰면 따라감 · 경로를 잇거나 바깥 값을 쓰면 모름 · 따옴표 없는 여기 문서의 변수 → 모름 · 따옴표 친 여기 문서의 \$ 는 둠 · 셸이 쓰는 파일은 몸통과 무관" || bad "W11h $r"
u() { scv_tc_shell_path_use "$1" "$2" /p; }
r="[$(u 'echo 1 > out.json' out.json)] [$(u 'echo 1 > ./out.json' out.json)] [$(u "open('out.json','w')" out.json)] [$(u 'F=out.json; cat x' out.json)] [$(u 'F="out.json"; echo 1 > out.json' out.json)] [$(u 'echo 1 > /p/out.json' out.json)] [$(u 'echo 1 > "$D/out.json"' out.json)] [$(u 'cat /tmp/w/out.json' out.json)] [$(u 'cat sub/out.json' out.json)] [$(u 'cat out.jsonl' out.json)]"
[[ "$r" == "[bare] [bare] [quoted] [assign] [assign] [unsure] [unsure] [] [] []" ]] && ok "W11d 파일 이름이 적힌 꼴: 그대로 · ./ → bare, 따옴표 안 → quoted, 대입 값 → assign, 프로젝트의 절대 경로 · 변수 뒤 → unsure, 다른 경로 · 더 긴 이름 → 빈 글" || bad "W11d $r"
k() { scv_tc_shell_script_risky "$1" /p; }
r="[$(k "open('a.py','w').write('x')")] [$(k "open(os.path.join(d,'a.py'),'w')")] [$(k "os.chdir('/q')")] [$(k "open('/p/src/a.py','w')")] [$(k 'open(f"$D/a.py","w")')] [$(k "sys.argv[1]")]"
[[ "$r" == "[] [yes] [yes] [yes] [yes] [yes]" ]] && ok "W11i 스크립트 글이 다른 폴더를 붙일 수 있나: 그대로 쓰면 아님 · 잇기 · chdir · 프로젝트 경로 · 변수 · 인자 → yes" || bad "W11i $r"
r="[$(scv_tc_shell_write_target "echo 1 > a.json; sed -i '' 's/a/b/' src/b.ts; echo 2 > a.json" /p all | tr '\n' ' ')] [$(scv_tc_shell_write_target "cat src/a.ts" /p all)] [$(t "echo 1 > a.json; sed -i '' 's/a/b/' src/b.ts")]"
[[ "$r" == "[a.json src/b.ts] [] [a.json]" ]] && ok "W11j 쓰는 파일을 모두 낸다(겹침 없이) · 없으면 빈 글 · 셋째 값이 없으면 지금처럼 첫 파일만" || bad "W11j $r"
p() { scv_tc_shell_scratch_pass "$1" /p "$2"; }
r="[$(p /tmp/w no)] [$(p /tmp/w yes)] [$(p /p/build no)] [$(p /p no)] [$(p '' no)] [$(p tmp/w no)] [$(p /pp no)]"
[[ "$r" == "[pass] [keep] [keep] [keep] [keep] [keep] [pass]" ]] && ok "W11e 통과 판정: 프로젝트 밖 · 깃 밖만 pass" || bad "W11e $r"
LONGC="cd /tmp/w && "; i=0; while (( ${#LONGC} < 20000 )); do i=$((i+1)); LONGC+="echo \"step ${i}\" && "; done
SECONDS=0; a="$(w "${LONGC}echo 1 > a.py" a.py)"; b="$(w "cd /tmp/w && echo 1 > a.py" a.py)"
[[ -z "$a" && "$b" == /tmp/w && $SECONDS -le 3 ]] && ok "W11f 셸 글이 16384자를 넘으면 모름, 판정이 3초 안(${SECONDS}초)" || bad "W11f ${SECONDS}초 [$a] [$b]"

echo "── W12 셸 쓰기 검사: 임시 폴더는 지나가고, 깃 작업 폴더와 프로젝트는 막는다"
SC="$WORK/scratch"; WT="$WORK/wt"; mkdir -p "$SC" "$WT/src"; git init -q "$WT"
reset; start
o1="$(gate "cd $SC && echo 1 > gen.py")"
o2="$(gate "cd $WT && echo 1 > src/gen.py")"
o3="$(gate "cd $R/src && echo 1 > gen.py")"
o4="$(gate "cd $SC && echo 1 > $R/src/a.ts")"
o5="$(gate "cd $WORK/not-yet/sub && echo 1 > gen.py")"
o6="$(gate "cd ../scratch && sed -i '' 's/a/b/' gen.py")"
o7="$(gate "cd $SC && python3 - <<'EOF'"$'\n'"open('gen.py','w').write('x')"$'\nEOF')"
o8="$(gate "cd $SC && echo 1 > gen.py && cd $R && echo 2 > src/gen2.py")"
o9="$(gate "cd $SC && echo 1 > gen.py && sed -i '' 's/a/b/' $R/src/a.ts")"
o10="$(gate "cd $SC && echo 1 > gen.py && cd $R && git status")"
o11="$(gate "F=gen.py; cd $SC; echo 1 > \"\$F\"")"
[[ -z "$o1" && -z "$o5" && -z "$o6" && -z "$o7" ]] && ok "W12a 프로젝트 밖 · 깃 밖 폴더로 옮긴 뒤 쓰기(내보내기 · 아직 없는 폴더 · 상대 경로로 옮김 · 파이썬 쓰기) → 거절 없음" || bad "W12a [$o1] [$o5] [$o6] [$o7]"
[[ "$o2" == *"[SCV 쓰기 도구로]"* ]] && ok "W12b 임시 폴더 안의 깃 작업 폴더 → 거절" || bad "W12b [$o2]"
[[ "$o3" == *"[SCV 쓰기 도구로]"* && "$o4" == *"[SCV 쓰기 도구로]"*"src/a.ts"* ]] && ok "W12c 프로젝트 안의 폴더로 옮김 · 임시 폴더에서 프로젝트의 절대 경로에 씀 → 거절" || bad "W12c [$o3] [$o4]"
[[ "$o8" == *"[SCV 쓰기 도구로]"*"src/gen2.py"* && "$o9" == *"[SCV 쓰기 도구로]"*"src/a.ts"* ]] && ok "W12d 임시 폴더의 파일과 프로젝트의 파일을 한 명령이 함께 씀 → 프로젝트의 파일로 거절(첫 파일만 보지 않는다)" || bad "W12d [$o8] [$o9]"
[[ -z "$o10" ]] && ok "W12e 임시 폴더에 쓴 뒤 프로젝트로 돌아와 읽기만 함 → 거절 없음" || bad "W12e [$o10]"
[[ "$o11" == *"[SCV 쓰기 도구로]"* ]] && ok "W12f 파일 이름을 변수에 담은 뒤 폴더를 옮김(모름) → 거절" || bad "W12f [$o11]"

echo
[[ $fail -eq 0 ]] && echo "test-shell-write: PASS" || echo "test-shell-write: FAIL"
exit $fail
