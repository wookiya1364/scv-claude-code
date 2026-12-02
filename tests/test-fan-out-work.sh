#!/usr/bin/env bash
# test-fan-out-work.sh — 계획에 시안 수(variants)를 적으면: work 가 시안 이름을 내고, 계획의 확인으로 거르고,
# 살아남은 시안만 한 화면에 보이고, 하나를 고른 뒤 나머지를 버린 기록을 남기는지 본다.
#
# 계약: core/contracts/purity.md · core/contracts/choices.md("Ask only at the ends") · core/contracts/decisions.md
# 판정은 전부 문자열 비교다. 자식 명령은 이 시험을 돌린 셸($BASH)로 띄운다 — /bin/bash 3.2 로 돌리면 3.2 로 본다
# (work.sh 만은 스스로 bash 4+ 로 올라간다).
#
# Run: bash core/tests/test-fan-out-work.sh
set -uo pipefail

CORE="$( cd "$( dirname "${BASH_SOURCE[0]}" )/.." && pwd )"
LIB="$CORE/scripts/lib/fan-out.sh"
FO="$CORE/scripts/fan-out.sh"
WORK_SH="$CORE/scripts/work.sh"
TOY_SH="$CORE/tests/fixtures/fan-out/make-toy.sh"
SLUG="20261202-demo-greeting"
U=$'\x1f'; R=$'\x1e'; NL=$'\n'

PASS=0; FAIL=0
ok()   { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✖ FAIL: $1"; FAIL=$((FAIL + 1)); }
N=0; BAD=0
eq() {  # <이름> <기대> <실제>
  N=$((N + 1))
  [[ "$2" == "$3" ]] || { BAD=$((BAD + 1)); echo "      ✖ $1: expected [$2] got [$3]"; }
}
group() { if [[ $BAD -eq 0 && $N -gt 0 ]]; then ok "OK [$1] $N/$N"; else fail "[$1] $BAD/$N 어긋남"; fi; N=0; BAD=0; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-fanout.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT
# shellcheck source=../scripts/lib/fan-out.sh
[[ -f "$LIB" ]] && source "$LIB"
call() { "$@" 2>/dev/null; }   # 함수가 아직 없어도 시험은 끝까지 간다(빨강에서 줄마다 실패가 보이게)

ROWS="v1${U}가장 짧게${U}0${U}한 줄을 냄${U}안녕하세요${NL}v2${U}설정 파일로${U}1${U}빈 줄을 냄${U}${NL}v3${U}언어별 인사${U}0${U}한 줄을 냄${U}GREET_LANG=en → Hello"

echo "T2. 시안 이름 — 이름(= 시안 폴더 이름) · 가지 · 접근 한 줄"
eq "names 3" "v1${U}variant/greet/v1${U}가장 짧게${NL}v2${U}variant/greet/v2${U}설정 파일로${NL}v3${U}variant/greet/v3${U}언어별 인사" \
  "$(call scv_fanout_names greet 3 "가장 짧게${NL}설정 파일로${NL}언어별 인사")"
eq "names 접근이 모자라면 빈 칸" "v1${U}variant/s/v1${U}짧게${NL}v2${U}variant/s/v2${U}" "$(call scv_fanout_names s 2 "짧게")"
eq "names 0" "" "$(call scv_fanout_names s 0 "a")"
group T2

echo
echo "T3. 확인 결과 한 줄 — 마지막 글 줄이 까닭, 증거는 여러 줄을 한 칸에"
eq "row 통과" "v1${U}가장 짧게${U}0${U}한 줄을 냄${U}안녕하세요" "$(call scv_fanout_row v1 "가장 짧게" 0 "시작${NL}한 줄을 냄${NL}" "안녕하세요")"
eq "row 실패 · 증거 두 줄" "v2${U}h${U}1${U}빈 줄을 냄${U}a${R}b" "$(call scv_fanout_row v2 h 1 "  빈 줄을 냄  " "a${NL}b")"
eq "row 종료 코드가 숫자가 아니면 실패" "v9${U}${U}1${U}${U}" "$(call scv_fanout_row v9 "" "?" "" "")"
eq "row 칸 가르는 글자는 지운다" "v1${U}a b${U}0${U}c d${U}e f" "$(call scv_fanout_row v1 "a${U}b" 0 "c${U}d" "e${R}f")"
group T3

echo
echo "T4. 거르기 · 판정 · 버린 기록 — 고를 수 있는 값 전부"
eq "filter pass" "v1${U}가장 짧게${U}0${U}한 줄을 냄${U}안녕하세요${NL}v3${U}언어별 인사${U}0${U}한 줄을 냄${U}GREET_LANG=en → Hello" "$(call scv_fanout_filter pass "$ROWS")"
eq "filter fail" "v2${U}설정 파일로${U}1${U}빈 줄을 냄${U}" "$(call scv_fanout_filter fail "$ROWS")"
eq "filter 빈 입력" "" "$(call scv_fanout_filter pass "")"
V_OPEN="live${U}v1${U}확인 통과${U}가장 짧게${NL}drop${U}v2${U}확인 실패 — 빈 줄을 냄${U}설정 파일로${NL}live${U}v3${U}확인 통과${U}언어별 인사"
V_V3="kill${U}v1${U}고르지 않음${U}가장 짧게${NL}drop${U}v2${U}확인 실패 — 빈 줄을 냄${U}설정 파일로${NL}keep${U}v3${U}고름${U}언어별 인사"
V_V1="keep${U}v1${U}고름${U}가장 짧게${NL}drop${U}v2${U}확인 실패 — 빈 줄을 냄${U}설정 파일로${NL}kill${U}v3${U}고르지 않음${U}언어별 인사"
V_NONE="kill${U}v1${U}고르지 않음${U}가장 짧게${NL}drop${U}v2${U}확인 실패 — 빈 줄을 냄${U}설정 파일로${NL}kill${U}v3${U}고르지 않음${U}언어별 인사"
eq "verdicts 고르기 전" "$V_OPEN" "$(call scv_fanout_verdicts "$ROWS" "")"
eq "verdicts v3" "$V_V3" "$(call scv_fanout_verdicts "$ROWS" v3)"
eq "verdicts v1" "$V_V1" "$(call scv_fanout_verdicts "$ROWS" v1)"
eq "verdicts none" "$V_NONE" "$(call scv_fanout_verdicts "$ROWS" none)"
eq "verdicts 떨어진 시안은 못 고른다" "|1" "$(call scv_fanout_verdicts "$ROWS" v2)|$?"
eq "verdicts 없는 시안은 못 고른다" "|1" "$(call scv_fanout_verdicts "$ROWS" v7)|$?"
eq "lines v3" "KILL: v1 — 고르지 않음 (가장 짧게)${NL}KILL: v2 — 확인 실패 — 빈 줄을 냄 (설정 파일로)${NL}KEEP: v3 — 고름 (언어별 인사)" "$(call scv_fanout_lines "$V_V3")"
eq "lines 고르기 전" "LIVE: v1 — 확인 통과 (가장 짧게)${NL}KILL: v2 — 확인 실패 — 빈 줄을 냄 (설정 파일로)${NL}LIVE: v3 — 확인 통과 (언어별 인사)" "$(call scv_fanout_lines "$V_OPEN")"
eq "discarded v3" "v1(가장 짧게) — 고르지 않음; v2(설정 파일로) — 확인 실패 — 빈 줄을 냄" "$(call scv_fanout_discarded "$V_V3")"
eq "discarded 고르기 전에는 떨어진 시안만" "v2(설정 파일로) — 확인 실패 — 빈 줄을 냄" "$(call scv_fanout_discarded "$V_OPEN")"
eq "decision v3" "인사말 — 시안 v3 고름${NL}adopted${NL}시안 3개를 나란히 만들어 계획의 확인으로 걸렀다(통과 2 · 탈락 1). 사람이 고른 시안: v3(언어별 인사)." "$(call scv_fanout_decision "인사말" "$V_V3" "")"
eq "decision 사람의 까닭" "인사말 — 시안 v1 고름${NL}adopted${NL}시안 3개를 나란히 만들어 계획의 확인으로 걸렀다(통과 2 · 탈락 1). 사람이 고른 시안: v1(가장 짧게). 까닭: 짧아서" "$(call scv_fanout_decision "인사말" "$V_V1" "짧아서")"
eq "decision none" "인사말 — 고른 시안 없음${NL}not-needed${NL}시안 3개를 나란히 만들어 계획의 확인으로 걸렀다(통과 2 · 탈락 1). 사람이 고른 시안: 없음." "$(call scv_fanout_decision "인사말" "$V_NONE" "")"
group T4

echo
echo "T5. 한 화면 — 살아남은 시안만, 휴대폰 · 밝은 화면 · 어두운 화면, 파일 하나로"
HTML="$(call scv_fanout_board "인사말 <한 줄> & 끝" "$(call scv_fanout_filter pass "$ROWS")" 3)"
has() { [[ "$HTML" == *"$1"* ]] && echo 1 || echo 0; }
eq "첫 줄" "$(printf '\x3c!doctype html\x3e')" "$(printf '%s\n' "$HTML" | head -n 1)"
eq "한국어" 1 "$(has 'lang="ko"')"
eq "휴대폰 너비" 1 "$(has 'name="viewport" content="width=device-width, initial-scale=1"')"
eq "어두운 화면" 1 "$(has 'prefers-color-scheme:dark')"
eq "제목의 꺾쇠 · & 는 글자로" 1 "$(has '인사말 &lt;한 줄&gt; &amp; 끝')"
eq "v1 있음" 1 "$(has "$(printf '\x3ch2\x3ev1\x3c/h2\x3e')")"
eq "v3 있음" 1 "$(has "$(printf '\x3ch2\x3ev3\x3c/h2\x3e')")"
eq "v2 없음" 0 "$(has 'v2')"
eq "떨어진 시안의 접근도 없음" 0 "$(has '설정 파일로')"
eq "접근 한 줄" 1 "$(has '언어별 인사')"
eq "확인 결과" 1 "$(has '확인 통과 — 한 줄을 냄')"
eq "증거" 1 "$(has 'GREET_LANG=en → Hello')"
eq "떨어진 수" 1 "$(has '시안 3개 가운데 1개가 확인에서 떨어졌다')"
eq "밖에서 불러오는 것 없음" 0 "$(printf '%s' "$HTML" | grep -cE 'https?://|src=|@import|[[:space:]]href=' || true)"
eq "두 번 만들면 같다" "$HTML" "$(call scv_fanout_board "인사말 <한 줄> & 끝" "$(call scv_fanout_filter pass "$ROWS")" 3)"
eq "만든 시안이 없으면 빈 값" "" "$(call scv_fanout_board "t" "" 0)"
HTML0="$(call scv_fanout_board "t" "" 2)"
eq "살아남은 시안이 없으면 그렇게 적는다" 1 "$([[ "$HTML0" == *"살아남은 시안이 없다"* ]] && echo 1 || echo 0)"
HTMLX="$(call scv_fanout_board "t" "$ROWS" 3)"
eq "떨어진 줄을 넘겨도 그리지 않는다" 0 "$([[ "$HTMLX" == *"v2"* ]] && echo 1 || echo 0)"
group T5

echo
echo "T6. work.sh — 시안 수를 적은 계획에만 시안 줄을 싣는다"
TOY="$WORK/toy"; "$BASH" "$TOY_SH" "$TOY" >/dev/null 2>&1
OUT="$(cd "$TOY" && "$BASH" "$WORK_SH" "$SLUG" 2>/dev/null)"
eq "VARIANTS 줄" "VARIANTS: 3" "$(printf '%s\n' "$OUT" | grep '^VARIANTS: ')"
eq "VARIANT 줄 셋" "VARIANT: v1 | branch: variant/$SLUG/v1 | folder: v1 | hint: 가장 짧게${NL}VARIANT: v2 | branch: variant/$SLUG/v2 | folder: v2 | hint: 설정 파일로${NL}VARIANT: v3 | branch: variant/$SLUG/v3 | folder: v3 | hint: 언어별 인사" \
  "$(printf '%s\n' "$OUT" | grep '^VARIANT: ')"
PLAIN="$WORK/plain"; "$BASH" "$TOY_SH" "$PLAIN" >/dev/null 2>&1
grep -v '^variants: ' "$PLAIN/scv/promote/$SLUG/PLAN.md" > "$PLAIN/p.md" && mv "$PLAIN/p.md" "$PLAIN/scv/promote/$SLUG/PLAN.md"
OUT_NONE="$(cd "$PLAIN" && "$BASH" "$WORK_SH" "$SLUG" 2>/dev/null)"
eq "적지 않은 계획에는 시안 줄이 없다" 0 "$(printf '%s\n' "$OUT_NONE" | grep -c 'VARIANT' || true)"
eq "적지 않은 계획도 평소 줄은 그대로" 1 "$(printf '%s\n' "$OUT_NONE" | grep -c '^PLAN_FILE: ' || true)"
printf 'variants: 1\n' > "$PLAIN/one"; awk 'NR==FNR { add = $0; next } { print } /^kind:/ { print add }' "$PLAIN/one" "$PLAIN/scv/promote/$SLUG/PLAN.md" > "$PLAIN/p.md" && mv "$PLAIN/p.md" "$PLAIN/scv/promote/$SLUG/PLAN.md"
eq "variants: 1 은 적지 않은 것과 같다" "$OUT_NONE" "$(cd "$PLAIN" && "$BASH" "$WORK_SH" "$SLUG" 2>/dev/null)"
group T6

echo
echo "T7. 처음부터 끝까지 — 시안 셋 가운데 하나는 확인에 실패, v3 을 고른다(묻는 곳 없이, 입력은 닫아 둠)"
PD="scv/promote/$SLUG"
B_OUT="$(cd "$TOY" && "$BASH" "$FO" board "$PD" variants < /dev/null 2>&1)"; B_RC=$?
eq "board 종료" 0 "$B_RC"
eq "board 출력" "BOARD: $PD/fan-out/board.html${NL}LIVE: v1 — 확인 통과 (가장 짧게)${NL}KILL: v2 — 확인 실패 — 빈 줄을 냄 (설정 파일로)${NL}LIVE: v3 — 확인 통과 (언어별 인사)" "$B_OUT"
BF="$TOY/$PD/fan-out/board.html"
eq "화면 파일에 v1 · v3" "1 1" "$(grep -c "$(printf '\x3ch2\x3ev1\x3c')" "$BF" 2>/dev/null) $(grep -c "$(printf '\x3ch2\x3ev3\x3c')" "$BF" 2>/dev/null)"
eq "화면 파일에 v2 없음" 0 "$(grep -c 'v2' "$BF" 2>/dev/null || true)"
eq "화면 파일에 떨어진 수" 1 "$(grep -c '시안 3개 가운데 1개가 확인에서 떨어졌다' "$BF" 2>/dev/null || true)"
cp "$BF" "$WORK/board-1.html" 2>/dev/null
( cd "$TOY" && "$BASH" "$FO" board "$PD" variants < /dev/null >/dev/null 2>&1 )
eq "다시 만들어도 같은 화면" 0 "$(cmp -s "$BF" "$WORK/board-1.html"; echo $?)"
DEC="$TOY/scv/DECISIONS.md"; D_BEFORE="$(cat "$DEC")"

D_OUT="$(cd "$TOY" && "$BASH" "$FO" pick "$PD" v3 --dry-run < /dev/null 2>&1)"; D_RC=$?
eq "미리 보기 종료" 0 "$D_RC"
eq "미리 보기는 아무것도 쓰지 않는다" "$D_BEFORE|0" "$(cat "$DEC")|$([[ -e "$TOY/$PD/fan-out/record.txt" ]] && echo 1 || echo 0)"
X_OUT="$(cd "$TOY" && "$BASH" "$FO" pick "$PD" v2 < /dev/null 2>&1)"; X_RC=$?
eq "떨어진 시안을 고르면 거절(2), 기록 없음" "2|$D_BEFORE" "$X_RC|$(cat "$DEC")"
eq "거절하며 고를 수 있는 시안을 말한다" 1 "$([[ "$X_OUT" == *"LIVE: v1 "*"LIVE: v3 "* ]] && echo 1 || echo 0)"

P_OUT="$(cd "$TOY" && "$BASH" "$FO" pick "$PD" v3 --author demo < /dev/null 2>&1)"; P_RC=$?
eq "pick 종료" 0 "$P_RC"
eq "남길 것 · 버릴 것" "KILL: v1 — 고르지 않음 (가장 짧게)${NL}KILL: v2 — 확인 실패 — 빈 줄을 냄 (설정 파일로)${NL}KEEP: v3 — 고름 (언어별 인사)" "$(printf '%s\n' "$P_OUT" | grep -E '^(KEEP|KILL): ')"
REC="$TOY/$PD/fan-out/record.txt"
eq "기록 파일 = 출력" "$P_OUT" "$(cat "$REC" 2>/dev/null)"
D_NEW="$(cat "$DEC")"; D_NEW="${D_NEW#"$D_BEFORE"}"
eq "결정 기록 머리" 1 "$(printf '%s\n' "$D_NEW" | grep -cE '^## \[[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}\] demo — 인사말 한 줄을 만드는 스크립트 — 시안 v3 고름$' || true)"
eq "결정 기록 판정" 1 "$(printf '%s\n' "$D_NEW" | grep -cx -- '- verdict: adopted' || true)"
eq "결정 기록 버린 대안" 1 "$(printf '%s\n' "$D_NEW" | grep -cx -- '- discarded alternatives: v1(가장 짧게) — 고르지 않음; v2(설정 파일로) — 확인 실패 — 빈 줄을 냄' || true)"
eq "결정 기록 까닭" 1 "$(printf '%s\n' "$D_NEW" | grep -cF -- '- why: 시안 3개를 나란히 만들어 계획의 확인으로 걸렀다(통과 2 · 탈락 1). 사람이 고른 시안: v3(언어별 인사).' || true)"
eq "결정 기록 가리키는 곳" 1 "$(printf '%s\n' "$D_NEW" | grep -cx -- "- refs: $PD/PLAN.md · $PD/fan-out/board.html" || true)"
eq "기록 파일에 결정 기록 글이 그대로" 1 "$([[ -n "$D_NEW" && "$(cat "$REC" 2>/dev/null)" == *"${D_NEW#"$NL"}"* ]] && echo 1 || echo 0)"
eq "색인 한 줄" 1 "$(grep -c "^decision$(printf '\t')" "$TOY/scv/INDEX.tsv" 2>/dev/null || true)"
A_OUT="$(cd "$TOY" && "$BASH" "$FO" pick "$PD" v1 < /dev/null 2>&1)"; A_RC=$?
eq "두 번째 고르기는 거절(2), 기록은 하나" "2|1" "$A_RC|$(grep -c '^## \[' "$DEC")"
group T7

echo
echo "T8. 전부 떨어지면 고르지 않는다 · 아무 시안도 고르지 않기"
ALLBAD="$WORK/allbad"; "$BASH" "$TOY_SH" "$ALLBAD" >/dev/null 2>&1
Z_OUT="$(cd "$ALLBAD" && "$BASH" "$FO" board "$PD" variants --check 'echo 안 됨; exit 4' < /dev/null 2>&1)"; Z_RC=$?
eq "살아남은 시안이 없으면 종료 3" 3 "$Z_RC"
eq "그래도 화면은 그 사실을 적는다" 1 "$(grep -c '살아남은 시안이 없다' "$ALLBAD/$PD/fan-out/board.html" 2>/dev/null || true)"
NOPE="$WORK/nope"; "$BASH" "$TOY_SH" "$NOPE" >/dev/null 2>&1
( cd "$NOPE" && "$BASH" "$FO" board "$PD" variants < /dev/null >/dev/null 2>&1 )
N_OUT="$(cd "$NOPE" && "$BASH" "$FO" pick "$PD" none --why "둘 다 길다" --author demo < /dev/null 2>&1)"; N_RC=$?
eq "none 종료" 0 "$N_RC"
eq "none 은 전부 버린다" "3 0" "$(printf '%s\n' "$N_OUT" | grep -c '^KILL: ') $(printf '%s\n' "$N_OUT" | grep -c '^KEEP: ')"
eq "none 의 판정과 까닭" "1 1" "$(grep -cx -- '- verdict: not-needed' "$NOPE/scv/DECISIONS.md") $(grep -c '까닭: 둘 다 길다' "$NOPE/scv/DECISIONS.md")"
rm -rf "$NOPE/variants/v3"
( cd "$NOPE" && rm -rf "$PD/fan-out" && "$BASH" "$FO" board "$PD" variants < /dev/null > "$WORK/missing.out" 2>&1 )
eq "만들어지지 않은 시안은 떨어진 시안이다" 1 "$(grep -c '^KILL: v3 — 확인 실패 — 시안 폴더가 없다' "$WORK/missing.out" || true)"
( cd "$PLAIN" && "$BASH" "$FO" board "$PD" "$TOY/variants" < /dev/null >/dev/null 2>&1 ); eq "시안 수를 적지 않은 계획은 거절(2)" 2 "$?"
group T8

echo
echo "T9. 순수함수 검사 · 규약 글"
if "$BASH" "$CORE/scripts/check-purity.sh" "$LIB" >/dev/null 2>&1 && [[ "$("$BASH" "$CORE/scripts/check-purity.sh" --list "$LIB" 2>/dev/null | grep -c 'scv_fanout_')" -ge 8 ]]; then ok "OK [T9] 순수부 선언 8개 이상, 위반 없음"; else fail "[T9] 순수함수 검사"; fi
W="$CORE/protocols/work.md"
n=0; for w in 'variants' 'VARIANT:' 'fan-out.sh" board' 'fan-out.sh" pick' 'the one end question'; do grep -qF -- "$w" "$W" && n=$((n + 1)); done
if [[ $n -eq 5 ]]; then ok "OK [T9] work 규약에 시안 수 · 거르기 · 고르기 · 묻는 곳 하나가 적혀 있음"; else fail "[T9] work 규약 글 $n/5"; fi
if ! grep -nE '(^|[^a-z_])read[[:space:]]+-p|/dev/tty' "$FO" >/dev/null 2>&1 && [[ -f "$FO" ]]; then ok "OK [T9] 명령은 사람에게 묻지 않는다(입력을 기다리는 줄 0)"; else fail "[T9] 명령에 입력을 기다리는 줄이 있거나 명령이 없다"; fi

echo
echo "────────────────────────────────"
echo "PASS=$PASS FAIL=$FAIL"
[[ $FAIL -eq 0 ]]
