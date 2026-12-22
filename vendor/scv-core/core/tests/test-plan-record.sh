#!/usr/bin/env bash
# test-plan-record.sh — 코드를 고친 에이전트의 기록과 확인을 가르는 순수부(lib/plan-record.sh).
# 계획 20261222-wookiya1364-plan-code-match 의 T1 · T2 · T3 · T4 · T8 의 순수 판정 부분.
set -uo pipefail
CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
pass=0; failc=0
ok()  { echo "ok $1"; pass=$((pass + 1)); }
bad() { echo "✖ $1" >&2; failc=$((failc + 1)); }
eq()  { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 — 기대 [$2] 실제 [$3]"; fi; }
# shellcheck disable=SC1091
source "$CORE/scripts/lib/plan-record.sh"

# T1 — 기록 줄이 가리킨 파일
LOG=$'- **2026-12-22 진행** — 한 일\n  - 에이전트: A1\n  - 파일: a.js, b.css\n\n- **2026-12-22 진행** — 남의 일\n  - 에이전트: B2\n  - 파일: z.js\n\n- **2026-12-22 진행** — 또 한 일\n  - 에이전트: A1\n  - 파일: a.js, c.js'
eq "T1 같은 에이전트의 줄을 모으고 겹치는 경로는 한 번" $'a.js\nb.css\nc.js' "$(scv_pr_files "$LOG" A1)"
eq "T1 다른 에이전트는 따로" "z.js" "$(scv_pr_files "$LOG" B2)"
eq "T1 에이전트 줄이 없으면 빈 글" "" "$(scv_pr_files "$LOG" C3)"
eq "T1 에이전트 이름이 없으면 빈 글" "" "$(scv_pr_files "$LOG" "")"

OLDNEW=$'- **2026-12-22 진행** — 옛 일\n  - 에이전트: A1\n  - 기록 시각: 100\n  - 파일: a.js\n- **2026-12-22 진행** — 새 일\n  - 에이전트: A1\n  - 기록 시각: 300\n  - 파일: b.js'
eq "T1 일이 시작된 뒤의 기록 줄만 센다" "b.js" "$(scv_pr_files "$OLDNEW" A1 200)"
eq "T1 시작 시각을 안 주면 모두" $'a.js\nb.js' "$(scv_pr_files "$OLDNEW" A1)"
eq "T1 기록 시각이 시작 시각과 같으면 센다" "b.js" "$(scv_pr_files "$OLDNEW" A1 300)"

# T2 — 차이
eq "T2 빠짐과 남음" $'빠짐: b, c\n남음: d' "$(scv_pr_diff $'a\nb\nc' $'a\nd')"
eq "T2 같으면 빈 글" "" "$(scv_pr_diff $'a\nb' $'b\na')"
eq "T2 계획 폴더 파일은 세지 않음" "" "$(scv_pr_diff $'a\nscv/promote/x/PLAN.md' "a")"
eq "T2 하위 경로의 scv 폴더도 세지 않음" "" "$(scv_pr_diff $'a\nproj/scv/x.md' "a")"
eq "T2 기록이 없으면 전부 빠짐" "빠짐: a, b" "$(scv_pr_diff $'a\nb' "")"
eq "T2 바뀐 것이 없으면 전부 남음" "남음: a" "$(scv_pr_diff "" "a")"

# T3 — 판정과 한도
eq "T3 바뀐 파일이 없으면 통과" pass "$(scv_pr_verdict 0 0 0 "" 0 2)"
eq "T3 빠진 파일이 있으면 기록을 되돌림" back-record "$(scv_pr_verdict 3 1 0 "" 0 2)"
eq "T3 남는 파일이 있어도 기록을 되돌림" back-record "$(scv_pr_verdict 3 0 1 맞음 1 2)"
eq "T3 파일이 맞아도 확인이 없으면 확인을 시킴" verify "$(scv_pr_verdict 3 0 0 "" 0 2)"
eq "T3 확인이 다름이면 되돌림" back-verify "$(scv_pr_verdict 3 0 0 다름 1 2)"
eq "T3 확인이 맞음이면 통과" pass "$(scv_pr_verdict 3 0 0 맞음 0 2)"
eq "T3 두 번 되돌렸으면 안 맞음(기록)" unmatched "$(scv_pr_verdict 3 1 0 "" 2 2)"
eq "T3 확인 요청은 되돌림으로 세지 않음(되돌림 2번 뒤에도 확인을 시킴)" verify "$(scv_pr_verdict 3 0 0 "" 2 2)"
eq "T3 확인 요청이 한도에 닿으면 안 맞음(확인 없음)" unmatched "$(scv_pr_verdict 3 0 0 "" 0 2 4 4)"
eq "T3 확인 요청이 한도 아래면 계속 시킴" verify "$(scv_pr_verdict 3 0 0 "" 0 2 3 4)"
eq "T3 확인 다름 뒤 고치면 되돌림 1번만 센다" back-verify "$(scv_pr_verdict 3 0 0 다름 1 2 2 4)"
eq "T3 기록이 빠졌으면 요청이 많아도 기록 되돌림이 먼저" back-record "$(scv_pr_verdict 3 1 0 "" 0 2 4 4)"
# T3b — 되돌림 + 요청의 최대 막힘 수는 앱의 강제 종료(8번째)보다 작다
ASKS=0; BK=0; BLOCKS=0
for _ in $(seq 1 30); do
  r="$(scv_pr_verdict 3 0 0 다름 "$BK" 2 "$ASKS" 4)"
  case "$r" in back-verify) BK=$((BK + 1)); BLOCKS=$((BLOCKS + 1)); ASKS=$((ASKS + 1)); r2="$(scv_pr_verdict 3 0 0 "" "$BK" 2 "$ASKS" 4)"; [[ "$r2" == verify ]] && BLOCKS=$((BLOCKS + 1)) ;; *) break ;; esac
done
[[ "$BLOCKS" -le 7 ]] && ok "T3b 되돌림과 요청을 합친 막힘이 7번 이하($BLOCKS)" || bad "T3b 막힘 $BLOCKS"
eq "T3 두 번 되돌렸으면 안 맞음(확인 다름)" unmatched "$(scv_pr_verdict 3 0 0 다름 2 2)"
eq "T3 한도에 닿아도 맞음이면 통과" pass "$(scv_pr_verdict 3 0 0 맞음 2 2)"
eq "T3 모르는 값은 통과(막지 않음)" pass "$(scv_pr_verdict x 0 0 "" 0 2)"
n=0; r=""; for _ in 1 2 3 4 5; do r="$(scv_pr_verdict 4 1 0 "" "$n" 2)"; [[ "$r" == back-record ]] && n=$((n + 1)); done
eq "T3 막는 횟수는 한도(2)를 넘지 않음" 2 "$n"

# T4 — 확인 결과는 번호가 같은 글머리 줄에서만
eq "T4 맞음" 맞음 "$(scv_pr_read $'조사했다\n확인: 맞음 n7' n7)"
eq "T4 마지막 줄이 이김" 다름 "$(scv_pr_read $'확인: 맞음 n7\n확인: 다름 n7' n7)"
eq "T4 다른 번호는 안 센다" "" "$(scv_pr_read '확인: 맞음 n8' n7)"
eq "T4 들여쓴 줄은 안 센다" "" "$(scv_pr_read $'  확인: 맞음 n7' n7)"
eq "T4 인용 줄은 안 센다" "" "$(scv_pr_read $'> 확인: 맞음 n7' n7)"
eq "T4 번호 뒤에 글이 더 있으면 안 센다" "" "$(scv_pr_read $'확인: 맞음 n7 그리고' n7)"
eq "T4 빈 글" "" "$(scv_pr_read "" n7)"
eq "T4 번호가 없으면 빈 글" "" "$(scv_pr_read '확인: 맞음 n7' "")"

# T8 — 접수 줄 글
eq "T8 접수 줄" $'**2026-12-22 접수** — 색을 바꿔 줘\n에이전트: A1' "$(scv_pr_receipt 2026-12-22 A1 '색을 바꿔 줘')"
eq "T8 여러 줄은 한 줄로" $'**2026-12-22 접수** — 두 줄 이다\n에이전트: A1' "$(scv_pr_receipt 2026-12-22 A1 $'두 줄\n이다')"
eq "T8 말이 비면 빈 글" "" "$(scv_pr_receipt 2026-12-22 A1 "")"
long="$(printf 'x%.0s' $(seq 1 120))"; got="$(scv_pr_receipt 2026-12-22 A1 "$long" | head -n 1)"
head="**2026-12-22 접수** — "
eq "T8 앞 80자만" 80 "$(( ${#got} - ${#head} ))"
# 접수 줄은 같은 에이전트의 파일 모으기에 걸리지 않는다(파일 줄이 없으므로)
eq "T8 접수 줄만 있으면 가리킨 파일 없음" "" "$(scv_pr_files "$(scv_pr_receipt 2026-12-22 A1 일)" A1)"

# 확인 글
txt="$(scv_pr_verify_text n7 "빠짐: b" "남음: d" "a.js")"
eq "확인 글에 번호가 든다" 1 "$(grep -c 'n7' <<<"$txt" | awk '{print ($1 >= 1) ? 1 : 0}')"
eq "확인 글에 읽을 파일이 든다" 1 "$(grep -c '읽을 파일: a.js' <<<"$txt")"
eq "확인 글에 설명을 믿지 말라고 적는다" 1 "$(grep -c '믿지 말고' <<<"$txt")"
eq "번호가 없으면 빈 글" "" "$(scv_pr_verify_text "" "" "" "")"

# T12 — 셸 명령에서 고친 파일 가려내기 (cd · 상대 경로 · 이름 · 읽기 전용 · 한계)
R=/w/p
W() { scv_pr_claims A1 W "$1" "$2" "$R"; }
eq "T12 cd 한 뒤 이름만으로 고침(절대 경로 cd)" $'A1\tsrc/d.txt\tW' "$(W 'cd /w/p/src && printf x >> d.txt' $'src/d.txt\nsrc/a.txt')"
eq "T12 cd 한 뒤 이름만으로 고침(상대 경로 cd)" $'A1\tsrc/d.txt\tW' "$(W 'cd src && printf x >> d.txt' $'src/d.txt\nsrc/a.txt')"
eq "T12 따옴표 친 cd 와 파일" $'A1\tsrc/d.txt\tW' "$(W 'cd "/w/p/src" && echo hi >> "d.txt"' $'src/d.txt')"
eq "T12 ../ 로 올라가도 푼다" $'A1\tsrc/d.txt\tW' "$(W 'cd src/sub && tee ../d.txt' $'src/d.txt\nsrc/sub/z.txt')"
eq "T12 같은 이름이 둘이어도 cd 가 풀리면 그 파일" $'A1\tsub/d.txt\tW' "$(W 'cd sub && printf x >> d.txt' $'src/d.txt\nsub/d.txt')"
eq "T12 같은 이름이 둘이고 cd 도 안 풀리면 세지 않음" "" "$(W 'cd /elsewhere && printf x >> d.txt' $'src/d.txt\nsub/d.txt')"
eq "T12 cd 가 안 풀려도 이름이 하나뿐이면 이름으로 센다" $'A1\tsrc/d.txt\tW' "$(W 'cd /elsewhere && printf x >> d.txt' $'src/d.txt\nsub/e.txt')"
eq "T12 읽기만 하는 명령은 세지 않음(cat)" "" "$(W 'cd src && cat d.txt' $'src/d.txt')"
eq "T12 읽기만 하는 명령은 세지 않음(grep · ls)" "" "$(W 'grep -n x src/d.txt; ls src' $'src/d.txt')"
eq "T12 sed -i 는 고침으로 센다" $'A1\tsrc/d.txt\tW' "$(W 'cd src && sed -i s/a/b/ d.txt' $'src/d.txt')"
eq "T12 mv · cp · tee · touch 도 센다" $'A1\tsrc/d.txt\tW' "$(W 'touch src/d.txt' $'src/d.txt')"
eq "T12 같은 줄에서 변수에 이름을 담아도 이름이 나오므로 센다" $'A1\tsrc/d.txt\tW' "$(W 'f=src/d.txt; echo x >> $f' $'src/d.txt')"
eq "T12 한계: 변수가 앞 명령에서 정해졌으면 따라가지 못함" "" "$(W 'echo x >> $F' $'src/d.txt')"
eq "T12 한계: 스크립트 파일을 돌려 고친 것은 따라가지 못함" "" "$(W 'bash fix.sh' $'src/d.txt')"
eq "T12 한계: 고치는 신호가 없는 git 명령은 세지 않음" "" "$(W 'g''it -C src checkout d.txt' $'src/d.txt')"
eq "T12 변경 없는 파일 이름은 세지 않음" "" "$(W 'cd src && printf x >> other.txt' $'src/d.txt')"
eq "T12 쓰기 도구의 경로는 그대로(S)" $'A1\tsrc/d.txt\tS' "$(scv_pr_claims A1 S '/w/p/src/d.txt' 'src/d.txt' "$R")"

echo "통과 $pass · 실패 $failc"
[[ "$failc" -eq 0 ]]
