#!/usr/bin/env bash
# test-run-focused.sh — 집중 시험 실행 도구가 시험을 동시에 돌리고, 실패를 숨기지 않으며,
# '# scv-test: serial' 표시가 붙은 시험은 다른 시험이 다 끝난 뒤 혼자 돌리는지 본다.
# 가짜 시험 폴더만 쓴다 — 실제 시험은 돌리지 않는다.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RUNNER="$HERE/run-focused.sh"
PASS=0; FAIL=0
ok()   { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✖ FAIL: $1"; FAIL=$((FAIL + 1)); }
WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-run-focused.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

now() { python3 -c 'import time; print("%.3f" % time.time())' 2>/dev/null || date +%s; }
mk() {  # <dir> <name> <body>  — 가짜 시험 하나
  mkdir -p "$1"; printf '#!/usr/bin/env bash\n%s\n' "$3" > "$1/test-$2.sh"
}
stamp() {  # <name> — 시작 · 끝 시각을 남기고 잠깐 쉬는 시험 몸통
  printf 'echo "%s start $(%s)" >> "%s"; sleep 1; echo "%s end $(%s)" >> "%s"' \
    "$1" "python3 -c 'import time; print(\"%.3f\" % time.time())'" "$WORK/stamps" \
    "$1" "python3 -c 'import time; print(\"%.3f\" % time.time())'" "$WORK/stamps"
}
run() { local b="$1"; shift; "$b" "$RUNNER" "$@" 2>&1; }

for BASH_BIN in bash /bin/bash; do
  [[ -x "$(command -v "$BASH_BIN")" ]] || continue
  v="$("$BASH_BIN" -c 'echo ${BASH_VERSINFO[0]}.${BASH_VERSINFO[1]}')"
  echo "── $BASH_BIN ($v) ──"

  # T1 — 모두 통과하면 0
  D="$WORK/t1-$v"; for n in a b c; do mk "$D" "$n" "echo ok-$n"; done
  out="$(run "$BASH_BIN" --dir "$D" --jobs 3)"; rc=$?
  [[ $rc -eq 0 && "$(grep -c '^PASS' <<< "$out")" == 3 && "$out" == *"pass=3 fail=0"* ]] \
    && ok "T1 모두 통과 → 종료 0, 통과 줄 3" || fail "T1 rc=$rc: $out"

  # T2 — 하나라도 실패하면 1, 이름과 로그 전문
  D="$WORK/t2-$v"; mk "$D" a "echo ok"; mk "$D" b "echo ok"
  mk "$D" boom "echo first-line; echo UNIQUE-FAILURE-TEXT-42; exit 3"
  out="$(run "$BASH_BIN" --dir "$D" --jobs 3)"; rc=$?
  [[ $rc -ne 0 ]] && ok "T2 실패가 있으면 종료 코드 0 아님 ($rc)" || fail "T2 종료 코드 0"
  grep -Eq '^FAIL .*test-boom(\.sh)?$' <<< "$out" && grep -q 'FAIL test-boom' <<< "$out" \
    && ok "T2 실패한 시험 이름이 표와 로그 머리에 있다" || fail "T2 이름 없음: $out"
  grep -q 'first-line' <<< "$out" && grep -q 'UNIQUE-FAILURE-TEXT-42' <<< "$out" \
    && ok "T2 실패 로그 전문이 보인다" || fail "T2 로그 없음: $out"

  # T3 — serial 표시 시험은 다른 시험이 모두 끝난 뒤에 시작
  D="$WORK/t3-$v"; : > "$WORK/stamps"
  for n in p1 p2 p3; do mk "$D" "$n" "$(stamp "$n")"; done
  mk "$D" "a-serial" "# scv-test: serial
$(stamp serial)"
  run "$BASH_BIN" --dir "$D" --jobs 3 >/dev/null
  s_start="$(awk '$1=="serial" && $2=="start" {print $3}' "$WORK/stamps")"
  last_end="$(awk '$1!="serial" && $2=="end" {print $3}' "$WORK/stamps" | sort -n | tail -1)"
  [[ -n "$s_start" && -n "$last_end" ]] && awk -v s="$s_start" -v e="$last_end" 'BEGIN { exit !(s >= e) }' \
    && ok "T3 혼자 시험은 다른 시험이 다 끝난 뒤 시작 (겹침 0)" || fail "T3 겹침: serial=$s_start last_end=$last_end"

  # T4 · T5 — 동시에 돈다 / --jobs 1 이면 차례로
  D="$WORK/t4-$v"; for n in a b c d; do mk "$D" "$n" "sleep 2"; done
  t0="$(now)"; run "$BASH_BIN" --dir "$D" --jobs 4 >/dev/null; t1="$(now)"
  awk -v a="$t0" -v b="$t1" 'BEGIN { exit !(b - a < 7.5) }' \
    && ok "T4 2초 시험 4개를 동시 4로 7.5초 안에(차례로면 8초)" || fail "T4 느림: $t0 → $t1"
  t0="$(now)"; out="$(run "$BASH_BIN" --dir "$D" --jobs 1)"; t1="$(now)"
  awk -v a="$t0" -v b="$t1" 'BEGIN { exit !(b - a >= 8) }' && [[ "$out" == *"pass=4 fail=0 jobs=1"* ]] \
    && ok "T5 --jobs 1 이면 차례로(8초 이상), 통과 4" || fail "T5: $t0 → $t1 $out"

  # 잘못된 인자는 시험을 돌리지 않고 2
  run "$BASH_BIN" --jobs 0 >/dev/null; rc=$?
  [[ $rc -eq 2 ]] && ok "--jobs 0 은 거절(2)" || fail "--jobs 0 rc=$rc"
  out="$(run "$BASH_BIN" --dir "$WORK/empty-$v")"; rc=$?
  [[ $rc -ne 0 ]] && ok "없는 폴더는 실패로 끝난다" || fail "없는 폴더 rc=0"

  # T14 — 시험이 남긴 배경 프로그램을 그 시험이 끝날 때 끝낸다 (계획 20261112-wookiya1364-codex-choice-speed-limit)
  #   시험이 띄운 배경 프로그램은 시험이 끝나도 돈다. 한 러너에서 모든 시험을 돌리면 그것이 뒤에 오는 시간 시험과
  #   CPU 를 나눠 쓴다(2026-11-12 코덱스 검사: 훅이 뒤에서 띄운 일 넷이 남아 '선택 답 17번'이 0.8초 → 2.1초).
  #   가짜 시험 셋이 300초짜리 프로그램을 둘씩 남긴다(하나는 바로, 하나는 한 겹 안에서). 하나는 실패하고 하나는 혼자 돈다.
  D="$WORK/t14-$v"; P14="$WORK/t14-$v.pids"; : > "$P14"
  leak="$(printf '( sleep 300 </dev/null >/dev/null 2>&1 & echo $! >> "%s" )\n( bash -c '\''sleep 300 & echo $! >> "$0"; wait'\'' "%s" </dev/null >/dev/null 2>&1 & )\nsleep 0.5' "$P14" "$P14")"
  mk "$D" "a-leaky" "$leak"
  mk "$D" "b-leaky-fails" "$leak
exit 7"
  mk "$D" "c-leaky-serial" "# scv-test: serial
$leak"
  mk "$D" "d-clean" "echo ok"
  out="$(run "$BASH_BIN" --dir "$D" --jobs 2)"; rc=$?
  made="$(wc -l < "$P14" | tr -d ' ')"; alive=0
  for p in $(cat "$P14"); do kill -0 "$p" 2>/dev/null && alive=$((alive + 1)); done
  [[ "$made" == 6 && "$alive" == 0 ]] \
    && ok "T14 가짜 시험 셋이 남긴 프로그램 6개가 실행기가 끝난 뒤 0개" || fail "T14 남긴 것 $made 개 중 $alive 개가 살아 있다"
  [[ $rc -ne 0 && "$out" == *"pass=3 fail=1"* ]] && grep -q 'FAIL .*test-b-leaky-fails.sh' <<<"$out" \
    && ok "T14 뒷정리를 해도 시험의 종료 코드는 그대로 (통과 3 · 실패 1)" || fail "T14 rc=$rc: $out"
  [[ "$out" == *"시험이 끝난 뒤 남은 프로그램"*"개를 끝냈다"* ]] \
    && ok "T14 끝낸 것이 있으면 그 시험의 로그에 한 줄이 남는다" || fail "T14 로그에 한 줄 없음: $out"
  for p in $(cat "$P14"); do kill "$p" 2>/dev/null; done   # 실패했을 때 이 시험이 남기지 않게

  # T15 — --jobs 4 --retry-alone: 한 번에 4개까지 · serial 은 혼자 · 함께 돌다 실패한 것만 혼자 한 번 더
  #   시각을 재지 않고 파일로 센다: in/ = 지금 도는 시험, arr/ = 들어온 차례. 가짜 시험은 넷씩 모여야 지나간다(동시에 넷이 돌지 않으면 끝나지 않는다)
  #   세는 폴더는 고리를 돌 때마다 새것이다 — 리눅스에서는 bash 와 /bin/bash 가 같은 판이라 판 번호만으로는 앞의 것과 섞인다
  #   차례는 셸의 '없을 때만 만들기'(set -C)로 잡는다 — mkdir 로 잡지 않는다. Ubuntu 26.04 의 mkdir(Rust coreutils 0.11 앞의 판)는 둘이 동시에
  #   부르면 둘 다 성공으로 끝나, 같은 차례가 둘 생기고 넷이 모이지 않는다. 그러면 30초씩 여러 번 기다린다(2026-12-24 리눅스 6/6 이 10분을 넘김)
  turn=$((${turn:-0} + 1)); D="$WORK/t15-$v-$turn"; C="$D.count"; mkdir -p "$C/in" "$C/arr"
  many='ls "'"$C"'/in" | wc -l | tr -d " "'
  for n in 1 2 3 4 5 6 7 8; do mk "$D" "meet$n" ": > '$C/in/$n'; $many >> '$C/seen'; k=0
for i in 1 2 3 4 5 6 7 8; do ( set -C; : > '$C/arr/'\$i ) 2>/dev/null && { k=\$i; break; }; done
[ \$k != 0 ] || { echo '남은 차례가 없음'; exit 9; }
w=0; until [ -e '$C/arr/'\$(( (k + 3) / 4 * 4 )) ]; do w=\$((w + 1)); [ \$w -lt 300 ] || { echo '넷이 모이지 않음'; exit 9; }; sleep 0.1; done
rm -f '$C/in/$n'"; done
  mk "$D" "clash" "echo x >> '$C/clash'; [ \"\$(wc -l < '$C/clash')\" -ge 2 ] && [ \"\$($many)\" = 0 ] || { echo '  ✖ FAIL: 함께 돌아 흔들림'; exit 1; }"
  for n in 1 2; do mk "$D" "alone$n" "# scv-test: serial
$many >> '$C/serial'"; done
  out="$(run "$BASH_BIN" --dir "$D" --jobs 4 --retry-alone)"; rc=$?
  [[ "$(sort -n "$C/seen" | tail -1)" == 4 && "$(wc -l < "$C/seen" | tr -d ' ')" == 8 ]] \
    && ok "T15 함께 돈 수의 최댓값 4" || fail "T15 함께 돈 수: $(sort -n "$C/seen" | tr '\n' ' ') $out"
  [[ "$(sort -u "$C/serial" | tr -d '\n')" == 0 && "$(wc -l < "$C/serial" | tr -d ' ')" == 2 ]] \
    && ok "T15 혼자 돌아야 하는 시험이 도는 동안 다른 시험 0개" || fail "T15 혼자 시험과 겹친 수: $(tr '\n' ' ' < "$C/serial")"
  [[ $rc -eq 0 && "$(wc -l < "$C/clash" | tr -d ' ')" == 2 && "$(tail -1 <<<"$out")" == "run-focused: pass=11 fail=0 jobs=4 wall="* ]] \
    && ok "T15 함께 돌 때만 실패하는 시험은 혼자 한 번 더 돌아 통과 → 종료 0" || fail "T15 rc=$rc 돈 횟수 $(wc -l < "$C/clash"): $out"
  grep -q '^AGAIN  .*test-clash.sh — 함께 돌 때 실패, 혼자 통과 · .*함께 돌아 흔들림' <<<"$out" \
    && ok "T15 다시 돌린 시험과 앞의 까닭이 한 줄로 보인다" || fail "T15 AGAIN 줄 없음: $out"

  D="$WORK/t15b-$v-$turn"; C="$D.count"; mkdir -p "$C"
  mk "$D" "always" "echo x >> '$C/always'; echo REAL-FAILURE; exit 3"
  mk "$D" "alone" "# scv-test: serial
echo x >> '$C/alone'; exit 4"
  mk "$D" "good" "echo ok"
  out="$(run "$BASH_BIN" --dir "$D" --jobs 4 --retry-alone)"; rc=$?
  [[ $rc -eq 1 && "$(wc -l < "$C/always" | tr -d ' ')" == 2 && "$out" == *"pass=1 fail=2 jobs=4"* && "$out" == *"혼자 실패"* && "$out" == *REAL-FAILURE* ]] \
    && ok "T15 혼자서도 실패하면 진짜 실패 → 종료 1" || fail "T15 rc=$rc 돈 횟수 $(wc -l < "$C/always"): $out"
  [[ "$(wc -l < "$C/alone" | tr -d ' ')" == 1 ]] && ok "T15 처음부터 혼자 돈 시험은 다시 돌리지 않는다" || fail "T15 혼자 시험이 $(wc -l < "$C/alone")번 돌았다"
  : > "$C/always"; run "$BASH_BIN" --dir "$D" --jobs 4 >/dev/null; a="$(wc -l < "$C/always" | tr -d ' ')"
  : > "$C/always"; run "$BASH_BIN" --dir "$D" --jobs 1 --retry-alone >/dev/null; b="$(wc -l < "$C/always" | tr -d ' ')"
  [[ "$a$b" == 11 ]] && ok "T15 그 인자가 없거나 --jobs 1 이면 한 번만 돈다" || fail "T15 돈 횟수: 인자 없음 $a · --jobs 1 $b"
done

# T6 — classify · summarize 는 순수: 같은 입력 → 같은 출력, 파일을 만들지 않는다
echo "── T6 순수 함수 ──"
P="$WORK/pure"; mkdir -p "$P"
pure() { (cd "$P" && source "$RUNNER" && "$@"); }
IN="$(printf 'x/test-a.sh\t\nx/test-b.sh\tserial\n')"
a="$(pure rf_classify <<< "$IN")"; b="$(pure rf_classify <<< "$IN")"
[[ "$a" == "$b" && "$a" == "$(printf 'parallel\tx/test-a.sh\nserial\tx/test-b.sh')" ]] \
  && ok "T6 classify: 같은 입력 → 같은 출력" || fail "T6 classify: [$a]"
R="$(printf 'test-a\t0\t3\ntest-b\t1\t9\ntest-c\t0\t12\n')"
a="$(pure rf_summarize <<< "$R")"; b="$(pure rf_summarize <<< "$R")"
want="$(printf 'ROW\tPASS\t12\ttest-c\nROW\tFAIL\t9\ttest-b\nROW\tPASS\t3\ttest-a\nFAILED\ttest-b\nTOTAL\t2\t1')"
[[ "$a" == "$b" && "$a" == "$want" ]] && ok "T6 summarize: 오래 걸린 순 표 · 실패 목록 · 합계" || fail "T6 summarize: [$a]"
L="$(printf 'parallel\tx/tests/test-a.sh\nserial\tx/tests/test-b.sh\nparallel\tx/core/tests/test-a.sh')"
R="$(printf 'tests/test-a.sh\t1\t3\ntests/test-b.sh\t1\t9\ncore/tests/test-a.sh\t0\t2\n')"
a="$(pure rf_together "$L" <<< "$R")"; b="$(pure rf_together "$L" <<< "$R")"
[[ "$a" == "$b" && "$a" == "x/tests/test-a.sh" ]] && ok "T6 together: 함께 돌다 실패한 것만 (혼자 돈 실패 · 통과한 것은 빼고)" || fail "T6 together: [$a]"
[[ -z "$(ls -A "$P")" ]] && ok "T6 세 함수는 파일을 만들지 않는다" || fail "T6 파일 생김: $(ls -A "$P")"

# T12 — 조각 나누기: 빠짐 · 겹침 0, 고르게, 같은 입력 → 같은 출력
echo "── T12 조각 나누기 ──"
IN="$(for n in a b c d e f g h i j; do printf 'parallel\tx/core/tests/test-%s.sh\n' "$n"; done)"
TM="$(printf '# 주석 줄\ncore/tests/test-a.sh\t100\ncore/tests/test-b.sh\t40\ncore/tests/test-c.sh\t35\ncore/tests/test-d.sh\t30\ncore/tests/test-e.sh\t20\ncore/tests/test-f.sh\t10\ncore/tests/test-g.sh\t8\ncore/tests/test-h.sh\t6\ncore/tests/test-i.sh\t4\n')"
s1="$(pure rf_partition "$TM" 1 3 <<< "$IN")"; s2="$(pure rf_partition "$TM" 2 3 <<< "$IN")"; s3="$(pure rf_partition "$TM" 3 3 <<< "$IN")"
all="$(printf '%s\n%s\n%s\n' "$s1" "$s2" "$s3" | grep . | LC_ALL=C sort)"
[[ "$all" == "$(printf '%s\n' "$IN" | grep . | LC_ALL=C sort)" && -z "$(printf '%s\n' "$all" | uniq -d)" ]] \
  && ok "T12 세 조각을 합치면 원래 목록 — 빠짐 0 · 겹침 0" || fail "T12 합집합/겹침: [$all]"
[[ "$s1" == "$(printf 'parallel\tx/core/tests/test-a.sh')" ]] && ok "T12 가장 긴 시험(100초)은 혼자 첫 조각" || fail "T12 첫 조각: [$s1]"
load() { printf '%s\n' "$1" | TM="$TM" awk -F'\t' 'BEGIN{n=split(ENVIRON["TM"],L,"\n");for(i=1;i<=n;i++){split(L[i],f,"\t");w[f[1]]=f[2]}} NF>=2{k=$2; sub(/^.*\/core\//,"core/",k); s+=(k in w)?w[k]:5} END{print s+0}'; }
l2="$(load "$s2")"; l3="$(load "$s3")"; d=$(( l2 > l3 ? l2 - l3 : l3 - l2 ))
[[ -n "$l2" && -n "$l3" && "$l2" != 0 ]] && (( d <= 100 )) && ok "T12 나머지 두 조각 합 ${l2}초 · ${l3}초 — 차이 ≤ 가장 긴 시험" || fail "T12 고르지 않음: $l2 / $l3"
[[ "$(pure rf_partition "$TM" 2 3 <<< "$IN")" == "$s2" ]] && ok "T12 같은 입력 → 같은 조각" || fail "T12 결과가 바뀜"
[[ "$(pure rf_key /a/b/core/tests/test-x.sh)" == "core/tests/test-x.sh" && "$(pure rf_key repo/tests/test-y.sh)" == "tests/test-y.sh" ]] \
  && ok "T12 이름표: 어느 폴더에서 돌려도 core/tests/… · tests/…" || fail "T12 이름표"

# 조각 실행: 두 조각이 모든 시험을 한 번씩 돌린다(빈 시간 기록 — 모두 5초로 침)
D="$WORK/shard"; for n in a b c d e; do mk "$D" "$n" "echo ran-$n"; done
o1="$(bash "$RUNNER" --dir "$D" --shard 1/2 --timings /dev/null)"; r1=$?; o2="$(bash "$RUNNER" --dir "$D" --shard 2/2 --timings /dev/null)"; r2=$?
c1="$(grep -c '^PASS' <<< "$o1")"; c2="$(grep -c '^PASS' <<< "$o2")"
[[ $r1 -eq 0 && $r2 -eq 0 && $((c1 + c2)) -eq 5 && "$o1" == *"jobs=1 shard=1/2"* ]] \
  && ok "T12 조각 1/2 · 2/2 가 다섯 시험을 한 번씩 (${c1}+${c2}), 조각 안은 동시 1" || fail "T12 조각 실행: $o1 / $o2"
bash "$RUNNER" --dir "$D" --shard 3/2 >/dev/null 2>&1; [[ $? -eq 2 ]] && ok "T12 --shard 3/2 는 거절(2)" || fail "T12 3/2 허용"

# T13 — 재는 시험에는 혼자 돈다 표시가 있다 (계획 20261112-wookiya1364-release-verify-shards)
#   재는 명령을 실제로 돌리는 시험은 다른 시험과 겹쳐 돌면 잰 값이 틀어진다(붐비는 러너에서
#   '재지 못함', 다른 시험의 임시 폴더를 남은 것으로 봄). 벽시계 한도를 보는 시험도 같다.
echo "── T13 재는 시험의 혼자 돈다 표시 ──"
serial_missing() {  # <시험 폴더> — 표시가 있어야 하는데 없는 시험 파일의 이름(한 줄에 하나)
  local d="$1" f
  for f in "$d"/test-*.sh; do
    [[ -f "$f" ]] || continue
    grep -Eq 'scripts/(pure-bench|pipe-arrange)\.sh' "$f" || [[ "${f##*/}" == test-slow-pure-functions.sh ]] || continue
    grep -Eq '^# scv-test: serial([[:space:]]|$)' <<<"$(head -n 30 "$f")" || printf '%s\n' "${f##*/}"
  done
}
D="$WORK/marks"
t_bench="pure-bench"; t_arrange="pipe-arrange"   # 이름을 나눠 적는다 — 이 파일이 스스로 "재는 시험"으로 잡히지 않게
mk "$D" "measures" "PB=\"\$CORE/scripts/$t_bench.sh\"; echo ok"
mk "$D" "marked" "# scv-test: serial
PA=\"\$CORE/scripts/$t_arrange.sh\"; echo ok"
mk "$D" "plain" 'echo ok'
[[ "$(serial_missing "$D")" == "test-measures.sh" ]] \
  && ok "T13 재는 명령을 돌리는데 표시가 없는 시험만 잡는다 (test-measures.sh)" || fail "T13 가짜 폴더: [$(serial_missing "$D" | tr '\n' ' ')]"
miss="$(serial_missing "$HERE")"
[[ -z "$miss" ]] && ok "T13 이 폴더의 재는 시험은 모두 표시가 있다" || fail "T13 표시가 빠진 시험: $(printf '%s' "$miss" | tr '\n' ' ')"
n_marked="$(for f in "$HERE"/test-pure-bench-a.sh "$HERE"/test-pure-bench-b.sh "$HERE"/test-pure-bench-c.sh "$HERE"/test-pure-bench-d.sh "$HERE"/test-pipe-arrange.sh "$HERE"/test-slow-pure-functions.sh "$HERE"/test-turn-plan-check.sh; do [[ -f "$f" ]] && head -n 30 "$f" | grep -Ec '^# scv-test: serial([[:space:]]|$)'; done | awk '{ s += $1 } END { print s + 0 }')"
[[ "$n_marked" == 7 ]] && ok "T13 재는 시험 일곱(재는 명령 넷 · 엮음 고르기 · 느린 함수 · 턴 끝 검사)에 표시가 있다" || fail "T13 표시가 있는 재는 시험: $n_marked / 7"
# 재는 명령 시험은 넷으로 나뉘었다 — 옛 이름은 넷을 차례로 부르는 묶음이고, 실행기가 모으는 목록에는 넷만 있다
grep -Eq '^# scv-test: aggregate([[:space:]]|$)' <<<"$(head -n 30 "$HERE/test-pure-bench.sh")" \
  && ok "T13 옛 이름(test-pure-bench.sh)은 묶음 표시가 있다" || fail "T13 test-pure-bench.sh 에 묶음 표시가 없다 — 넷이 두 번 돈다"
listed="$(pure rf_list_tests "D:$HERE" | cut -f1 | sed 's#.*/##' | grep '^test-pure-bench' | tr '\n' ' ')"
[[ "$listed" == "test-pure-bench-a.sh test-pure-bench-b.sh test-pure-bench-c.sh test-pure-bench-d.sh " ]] \
  && ok "T13 실행기가 모으는 것은 넷뿐이다(묶음은 건너뜀)" || fail "T13 모은 것: [$listed]"

echo "test-run-focused: PASS=$PASS FAIL=$FAIL"
(( FAIL == 0 ))
