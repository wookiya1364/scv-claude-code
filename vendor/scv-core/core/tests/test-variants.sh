#!/usr/bin/env bash
# test-variants.sh — 설정을 켜면 계획의 구현이 여러 시안으로 나오고 끝에서 하나를 고르는 기능(계획 20261202-…-variants-toggle-pick)의
# 본체 시나리오 T1 ~ T10. 시안 거르기 · 고르기의 순수부 단위 시험은 test-fan-out-work.sh 가 맡는다(둘 다 돌린다).
#
#   T1 꺼져 있으면 전과 같다 · T2 설정 읽기 · T3 시안 수 정하기 · T4 variants.sh · T5 work.sh 의 시안 줄과 든 값 한 줄
#   T6 거르기 · 화면 · 든 값 · T7 그림 증거 · 시간 한도 · T8 고른 뒤 기록 · T9 전부 떨어지면 · T10 묻는 곳 하나
#
# 판정은 문자열 비교다. 자식 명령은 이 시험을 돌린 셸($BASH)로 띄운다 — /bin/bash 3.2 로 돌리면 3.2 로 본다(work.sh 만은 스스로 4+ 로 올라간다).
# Run: bash core/tests/test-variants.sh
set -uo pipefail

CORE="$( cd "$( dirname "${BASH_SOURCE[0]}" )/.." && pwd )"
LIB="$CORE/scripts/lib/fan-out.sh"
FO="$CORE/scripts/fan-out.sh"
VS="$CORE/scripts/variants.sh"
WORK_SH="$CORE/scripts/work.sh"
TOY_SH="$CORE/tests/fixtures/fan-out/make-toy.sh"
SLUG="20261202-demo-greeting"; PD="scv/promote/$SLUG"
U=$'\x1f'; NL=$'\n'

PASS=0; FAIL=0
ok()   { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✖ FAIL: $1"; FAIL=$((FAIL + 1)); }
skip() { echo "  - SKIP: $1"; }
N=0; BAD=0
eq() {  # <이름> <기대> <실제>
  N=$((N + 1))
  [[ "$2" == "$3" ]] || { BAD=$((BAD + 1)); echo "      ✖ $1: expected [$2] got [$3]"; }
}
group() { if [[ $BAD -eq 0 && $N -gt 0 ]]; then ok "OK [$1] $N/$N"; else fail "[$1] $BAD/$N 어긋남"; fi; N=0; BAD=0; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-variants.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT
# shellcheck source=../scripts/lib/fan-out.sh
[[ -f "$LIB" ]] && source "$LIB"
call() { "$@" 2>/dev/null; }   # 함수가 아직 없어도 시험은 끝까지 간다(빨강에서 줄마다 실패가 보이게)
count_of() { printf '%s\n' "$1" | grep -c -- "$2" || true; }

# @effect settings_of
# 이유: 임시 프로젝트의 설정 파일에 줄을 쓴다 — 인자는 KEY=VALUE 들, 파일은 jq 의 모양(들여쓰기 2)이라 settings-set.sh 가 다시 써도 다른 줄이 그대로다
settings_of() {
  local d="$1"; shift
  mkdir -p "$d/scv"
  { echo '{'; echo '  "SCV_LANG": "korean",'; local kv; for kv in "$@"; do printf '  "%s": "%s",\n' "${kv%%=*}" "${kv#*=}"; done; echo '  "PROJECT_NAME": "demo"'; echo '}'; } > "$d/scv/scv_settings.json"
}

# ---------------------------------------------------------------- T1
echo "T1. 꺼져 있으면 전과 같다 — work.sh 출력 · 매 턴 훅 출력이 바이트까지 같다"
T1D="$WORK/t1"; "$BASH" "$TOY_SH" "$T1D" >/dev/null 2>&1
grep -v '^variants: \|^variant_hints:\|^  - ' "$T1D/$PD/PLAN.md" > "$T1D/p.md" && mv "$T1D/p.md" "$T1D/$PD/PLAN.md"
OUT_PLAIN="$(cd "$T1D" && "$BASH" "$WORK_SH" "$SLUG" 2>/dev/null)"
eq "시안 줄 없음(설정 없음)" 0 "$(count_of "$OUT_PLAIN" 'VARIANT')"
eq "평소 줄은 있다" 1 "$(count_of "$OUT_PLAIN" '^PLAN_FILE: ')"
settings_of "$T1D" SCV_VARIANTS=off SCV_VARIANT_COUNT=5
eq "SCV_VARIANTS=off 이면 설정 없을 때와 같다" "$OUT_PLAIN" "$(cd "$T1D" && "$BASH" "$WORK_SH" "$SLUG" 2>/dev/null)"
settings_of "$T1D" SCV_VARIANTS=banana
eq "틀린 값은 꺼짐" "$OUT_PLAIN" "$(cd "$T1D" && "$BASH" "$WORK_SH" "$SLUG" 2>/dev/null)"
rm -f "$T1D/scv/scv_settings.json"
# 고치기 전(기준 시안)과 견준다 — 기준은 SCV_T1_BASE(기본 origin/main)의 core/. git 이 없거나 기준을 못 읽으면 이 견줌만 건너뛴다.
BASE_CORE=""
REPO="$(git -C "$CORE" rev-parse --show-toplevel 2>/dev/null || true)"
if [[ -n "$REPO" && "$REPO" != "$CORE" ]] && git -C "$REPO" cat-file -e "${SCV_T1_BASE:-origin/main}:core/scripts/work.sh" 2>/dev/null; then
  mkdir -p "$WORK/base" && git -C "$REPO" archive "${SCV_T1_BASE:-origin/main}" core TEMPLATE_VERSION VERSION | tar -x -C "$WORK/base" 2>/dev/null && BASE_CORE="$WORK/base/core"
fi
if [[ -n "$BASE_CORE" ]]; then
  OLD_OUT="$(cd "$T1D" && "$BASH" "$BASE_CORE/scripts/work.sh" "$SLUG" 2>/dev/null)"
  NEW_OUT="$(cd "$T1D" && "$BASH" "$WORK_SH" "$SLUG" 2>/dev/null)"
  eq "work.sh 출력 = 고치기 전(바이트)" "$(printf '%s' "$OLD_OUT" | wc -c | tr -d ' ')" "$(printf '%s' "$NEW_OUT" | wc -c | tr -d ' ')"
  eq "work.sh 출력 글자까지 같다" "$OLD_OUT" "$NEW_OUT"
  # 매 턴 훅 — 같은 프로젝트 · 같은 요청 · 같은 세션으로 두 본체의 훅을 돌려 견준다
  PROF="$CORE/tests/fixtures/model-prompting/profile.env"
  if command -v jq >/dev/null 2>&1 && [[ -f "$PROF" && -f "$BASE_CORE/template/hooks/on-user-prompt.sh" ]]; then
    hook() {  # <core> <이름> → 훅 출력(프로젝트 사본을 따로 써서 한 번째 턴끼리 견준다)
      rm -rf "$WORK/hproj"; cp -R "$T1D" "$WORK/hproj"   # 같은 자리 이름이라 출력 안의 경로도 같다
      ( cd "$WORK/hproj" && jq -cn --arg p "일 하나를 구현해 줘" '{prompt:$p,session_id:"t1"}' \
          | SCV_RULES_ONCE=off SCV_HOST_PROFILE="$PROF" SCV_GUARD_STATE="$WORK/gs-$2" CLAUDE_PLUGIN_ROOT="$1" bash "$1/template/hooks/on-user-prompt.sh" 2>/dev/null )
    }
    H_OLD="$(hook "$BASE_CORE" old)"; H_NEW="$(hook "$CORE" new)"
    eq "매 턴 훅 출력이 비어 있지 않다(견줄 것이 있다)" 1 "$([[ -n "$H_OLD" ]] && echo 1 || echo 0)"
    eq "매 턴 훅 출력 크기(바이트)" "$(printf '%s' "$H_OLD" | wc -c | tr -d ' ')" "$(printf '%s' "$H_NEW" | wc -c | tr -d ' ')"
    eq "매 턴 훅 출력이 글자까지 같다" "$H_OLD" "$H_NEW"
  else
    skip "T1 매 턴 훅 견줌 — jq 나 시험용 프로필이 없다"
  fi
else
  skip "T1 고치기 전과의 견줌 — 기준(${SCV_T1_BASE:-origin/main})을 읽을 수 없다(본체 사본만 있는 자리 등)"
fi
group T1

# ---------------------------------------------------------------- T2
echo
echo "T2. scv_variants_setting — 스위치와 시안 수 읽기(켜짐은 'on N', 꺼짐은 'off')"
eq "on · 시안 수 없음" "on 3" "$(call scv_variants_setting on "")"
eq "on · 5" "on 5" "$(call scv_variants_setting on 5)"
eq "off · 5" "off" "$(call scv_variants_setting off 5)"
eq "값 없음" "off" "$(call scv_variants_setting "" "")"
eq "on · 글자" "on 3" "$(call scv_variants_setting on abc)"
eq "on · 0" "on 3" "$(call scv_variants_setting on 0)"
eq "on · 1" "on 3" "$(call scv_variants_setting on 1)"
eq "on · 99" "on 10" "$(call scv_variants_setting on 99)"
eq "on · 2 (아래 끝)" "on 2" "$(call scv_variants_setting on 2)"
eq "on · 10 (위 끝)" "on 10" "$(call scv_variants_setting on 10)"
eq "큰따옴표 · 대문자 · 빈칸을 견딘다" "on 4" "$(call scv_variants_setting ' "ON" ' ' "4" ')"
eq "스위치가 틀린 글자면 꺼짐" "off" "$(call scv_variants_setting yes 5)"
eq "같은 입력에 같은 출력" "$(call scv_variants_setting on 7)" "$(call scv_variants_setting on 7)"
group T2

# ---------------------------------------------------------------- T3
echo
echo "T3. scv_variants_effective — 계획의 시안 수가 설정을 이긴다"
eq "계획 없음 · 꺼짐" 1 "$(call scv_variants_effective "" off)"
eq "계획 없음 · 켜짐 3" 3 "$(call scv_variants_effective "" "on 3")"
eq "계획 4 · 꺼짐" 4 "$(call scv_variants_effective 4 off)"
eq "계획 1 · 켜짐 3" 1 "$(call scv_variants_effective 1 "on 3")"
eq "계획 2 · 켜짐 5" 2 "$(call scv_variants_effective 2 "on 5")"
eq "계획 글자 · 켜짐 3" 3 "$(call scv_variants_effective 셋 "on 3")"
eq "계획 글자 · 꺼짐" 1 "$(call scv_variants_effective 셋 off)"
eq "계획 99 는 10 으로 자른다" 10 "$(call scv_variants_effective 99 off)"
eq "계획 0 은 값이 아니다" 3 "$(call scv_variants_effective 0 "on 3")"
eq "계획 값 뒤의 주석을 견딘다" 3 "$(call scv_variants_effective "3 # 시안 셋" off)"
group T3
eq "cost 3 korean" "시안 3개 · 토큰 약 3배" "$(call scv_variants_cost_line 3 korean)"
eq "cost 10 korean" "시안 10개 · 토큰 약 10배" "$(call scv_variants_cost_line 10 korean)"
eq "cost 2 english" "2 variants · about 2× the tokens" "$(call scv_variants_cost_line 2 english)"
eq "cost 언어가 없으면 영어" "4 variants · about 4× the tokens" "$(call scv_variants_cost_line 4 "")"
eq "cost 1 은 줄이 없다" "" "$(call scv_variants_cost_line 1 korean)"
eq "cost 글자는 줄이 없다" "" "$(call scv_variants_cost_line x korean)"
group T3-cost

# ---------------------------------------------------------------- T4
echo
echo "T4. variants.sh — 켜기 · 끄기 · 시안 수, 다른 줄은 그대로"
if ! command -v jq >/dev/null 2>&1 && ! command -v python3 >/dev/null 2>&1; then
  skip "T4 jq 도 python3 도 없다 — settings-set.sh 가 쓸 수 없다"
else
  P4="$WORK/p4"; mkdir -p "$P4"; settings_of "$P4" SCV_ASK_MODE=ends SCV_WORDS=on SCV_PR_BASE=develop
  val() { ( cd "$P4" && "$BASH" "$CORE/scripts/settings-set.sh" --get "$1" ); }
  other() { grep -v 'SCV_VARIANT' "$P4/scv/scv_settings.json" | sed -e 's/,$//' ; }   # 두 값 줄 말고 남는 줄(쉼표 차이는 지운다)
  OTHER0="$(other)"
  run4() { ( cd "$P4" && "$BASH" "$VS" "$@" < /dev/null 2>&1 ); }
  R0="$(run4)"; R0_RC=$?
  eq "인자 없이: 값을 알린다" "VARIANTS: off${NL}VARIANT_COUNT: 3" "$R0"
  eq "인자 없이: 아무것도 쓰지 않는다" "||$OTHER0" "$(val SCV_VARIANTS)|$(val SCV_VARIANT_COUNT)|$(other)"
  R1="$(run4 on)"
  eq "on → 설정 on · (시안 수 줄 없음)" "on||$OTHER0" "$(val SCV_VARIANTS)|$(val SCV_VARIANT_COUNT)|$(other)"
  eq "on 의 답에 든 값 줄(3)" 1 "$(count_of "$R1" '^COST: 시안 3개 · 토큰 약 3배$')"
  R2="$(run4 count 5)"
  eq "count 5 → on · 5" "on|5|$OTHER0" "$(val SCV_VARIANTS)|$(val SCV_VARIANT_COUNT)|$(other)"
  eq "count 5 의 답에 든 값 줄(5)" 1 "$(count_of "$R2" '^COST: 시안 5개 · 토큰 약 5배$')"
  R3="$(run4 count 99)"
  eq "count 99 → on · 10" "on|10|$OTHER0" "$(val SCV_VARIANTS)|$(val SCV_VARIANT_COUNT)|$(other)"
  eq "count 99 의 답에 든 값 줄(10)" 1 "$(count_of "$R3" '^COST: 시안 10개 · 토큰 약 10배$')"
  R4="$(run4 off)"
  eq "off → off · 10" "off|10|$OTHER0" "$(val SCV_VARIANTS)|$(val SCV_VARIANT_COUNT)|$(other)"
  eq "off 의 답에는 든 값 줄이 없다" 0 "$(count_of "$R4" '^COST:')"
  R5="$(run4)"
  eq "인자 없이(켜짐이 아닐 때)" "VARIANTS: off${NL}VARIANT_COUNT: 10" "$R5"
  run4 on >/dev/null; R6="$(run4)"
  eq "인자 없이(켜짐) — 든 값 줄도 알린다" "VARIANTS: on${NL}VARIANT_COUNT: 10${NL}COST: 시안 10개 · 토큰 약 10배" "$R6"
  BEFORE="$(cat "$P4/scv/scv_settings.json")"
  ( cd "$P4" && "$BASH" "$VS" count 1 >/dev/null 2>&1 ); eq "count 1 은 거절(2)" 2 "$?"
  ( cd "$P4" && "$BASH" "$VS" count abc >/dev/null 2>&1 ); eq "count 글자는 거절(2)" 2 "$?"
  ( cd "$P4" && "$BASH" "$VS" count >/dev/null 2>&1 ); eq "count 에 값이 없으면 거절(2)" 2 "$?"
  ( cd "$P4" && "$BASH" "$VS" maybe >/dev/null 2>&1 ); eq "모르는 인자는 거절(2)" 2 "$?"
  eq "거절하면 설정을 건드리지 않는다" "$BEFORE" "$(cat "$P4/scv/scv_settings.json")"
  P4B="$WORK/p4b"; mkdir -p "$P4B"
  ( cd "$P4B" && "$BASH" "$VS" on < /dev/null >/dev/null 2>&1 ); eq "설정 파일이 없어도 on 이 된다" "on" "$(cd "$P4B" && "$BASH" "$CORE/scripts/settings-set.sh" --get SCV_VARIANTS)"
  ( cd "$P4" && SCV_VARIANTS=off "$BASH" "$VS" < /dev/null > "$WORK/env.out" 2>&1 )
  eq "환경 변수가 설정 파일보다 우선한다 — 알린다" 1 "$(count_of "$(cat "$WORK/env.out")" '^ENV_VALUE: off$')"
fi
group T4

# ---------------------------------------------------------------- T5
echo
echo "T5. work.sh — 설정이 켜지면 시안 줄과 든 값 한 줄"
T5D="$WORK/t5"; "$BASH" "$TOY_SH" "$T5D" >/dev/null 2>&1
PL5="$T5D/$PD/PLAN.md"
grep -v '^variants: \|^variant_hints:\|^  - ' "$PL5" > "$T5D/p.md" && mv "$T5D/p.md" "$PL5"
settings_of "$T5D" SCV_VARIANTS=on SCV_VARIANT_COUNT=3
O5="$(cd "$T5D" && "$BASH" "$WORK_SH" "$SLUG" 2>/dev/null)"
eq "VARIANTS 줄" "VARIANTS: 3" "$(printf '%s\n' "$O5" | grep '^VARIANTS: ')"
eq "VARIANT 줄 셋(접근 없음)" "VARIANT: v1 | branch: variant/$SLUG/v1 | folder: v1 | hint: ${NL}VARIANT: v2 | branch: variant/$SLUG/v2 | folder: v2 | hint: ${NL}VARIANT: v3 | branch: variant/$SLUG/v3 | folder: v3 | hint: " "$(printf '%s\n' "$O5" | grep '^VARIANT: ')"
eq "든 값 한 줄(3배)" 1 "$(count_of "$O5" '시안 3개 · 토큰 약 3배')"
eq "시안 줄은 TESTS_FILE 뒤" 1 "$(printf '%s\n' "$O5" | awk '/^TESTS_FILE:/ {t=NR} /^VARIANTS:/ {v=NR} END {print (t>0 && v>t) ? 1 : 0}')"
# 접근 줄을 주면
awk '{print} /^kind:/ {print "variant_hints:"; print "  - 가장 짧게"; print "  - 설정 파일로"; print "  - 언어별 인사"}' "$PL5" > "$T5D/p.md" && mv "$T5D/p.md" "$PL5"
eq "접근 줄을 주면 시안마다 실린다" "VARIANT: v1 | branch: variant/$SLUG/v1 | folder: v1 | hint: 가장 짧게${NL}VARIANT: v2 | branch: variant/$SLUG/v2 | folder: v2 | hint: 설정 파일로${NL}VARIANT: v3 | branch: variant/$SLUG/v3 | folder: v3 | hint: 언어별 인사" "$(cd "$T5D" && "$BASH" "$WORK_SH" "$SLUG" 2>/dev/null | grep '^VARIANT: ')"
# 계획 머리의 시안 수가 설정을 이긴다
awk '{print} /^kind:/ {print "variants: 1"}' "$PL5" > "$T5D/p.md" && mv "$T5D/p.md" "$PL5"
O5_1="$(cd "$T5D" && "$BASH" "$WORK_SH" "$SLUG" 2>/dev/null)"
eq "variants: 1 이면 시안 줄도 든 값 줄도 없다" 0 "$(count_of "$O5_1" 'VARIANT\|한 시안의 약')"
settings_of "$T5D" SCV_VARIANTS=off
eq "variants: 1 은 설정이 꺼진 같은 계획과 같은 출력" "$O5_1" "$(cd "$T5D" && "$BASH" "$WORK_SH" "$SLUG" 2>/dev/null)"
settings_of "$T5D" SCV_VARIANTS=on SCV_VARIANT_COUNT=3
sed -i.bak 's/^variants: 1$/variants: 2/' "$PL5" 2>/dev/null; rm -f "$PL5.bak"
O5_2="$(cd "$T5D" && "$BASH" "$WORK_SH" "$SLUG" 2>/dev/null)"
eq "계획의 variants: 2 가 설정(3)을 이긴다" "VARIANTS: 2" "$(printf '%s\n' "$O5_2" | grep '^VARIANTS: ')"
eq "그때 든 값 줄은 2배" 1 "$(count_of "$O5_2" '시안 2개 · 토큰 약 2배')"
# 설정이 꺼져 있어도 계획이 시안 수를 적으면 만든다(시제품과 같음)
settings_of "$T5D" SCV_VARIANTS=off
eq "설정 꺼짐 + 계획 2 → 시안 둘" "VARIANTS: 2" "$(cd "$T5D" && "$BASH" "$WORK_SH" "$SLUG" 2>/dev/null | grep '^VARIANTS: ')"
group T5

# ---------------------------------------------------------------- T6
echo
echo "T6. fan-out.sh board — 확인으로 거르고 살아남은 시안만, 든 값은 있는 시안에만"
T6D="$WORK/t6"; "$BASH" "$TOY_SH" "$T6D" >/dev/null 2>&1
printf '270000 312\n' > "$T6D/variants/v1/cost.txt"
B6="$(cd "$T6D" && "$BASH" "$FO" board "$PD" variants < /dev/null 2>&1)"; B6_RC=$?
eq "종료 0" 0 "$B6_RC"
eq "LIVE 둘" 2 "$(count_of "$B6" '^LIVE: ')"
eq "KILL 하나(까닭 포함)" 1 "$(count_of "$B6" '^KILL: v2 — 확인 실패 — 빈 줄을 냄')"
H6="$(cat "$T6D/$PD/fan-out/board.html" 2>/dev/null)"
has6() { [[ "$H6" == *"$1"* ]] && echo 1 || echo 0; }
eq "화면에 v1 · v3 · 떨어진 수" "1 1 1" "$(has6 "$(printf '\x3ch2\x3ev1\x3c/h2\x3e')") $(has6 "$(printf '\x3ch2\x3ev3\x3c/h2\x3e')") $(has6 '시안 3개 가운데 1개가 확인에서 떨어졌다')"
eq "화면에 v2 가 없다" 0 "$(printf '%s' "$H6" | grep -c 'v2' || true)"
eq "v1 의 칸에 든 토큰과 시간" 1 "$(has6 '든 토큰 270,000 · 시간 5분 12초')"
eq "든 값은 v1 에만(한 번)" 1 "$(printf '%s' "$H6" | grep -c '든 토큰' || true)"
ROWS6="$(cat "$T6D/$PD/fan-out/fan-out.rows" 2>/dev/null)"
eq "fan-out.rows 에 시안 셋(떨어진 시안 포함)" 3 "$(printf '%s\n' "$ROWS6" | grep -c '^v[0-9]' || true)"
# cost.txt 가 읽을 수 없는 모양이면 지어내지 않는다
T6E="$WORK/t6e"; "$BASH" "$TOY_SH" "$T6E" >/dev/null 2>&1
printf '많이 들었다\n' > "$T6E/variants/v1/cost.txt"; printf '5000\n' > "$T6E/variants/v3/cost.txt"
( cd "$T6E" && "$BASH" "$FO" board "$PD" variants < /dev/null >/dev/null 2>&1 )
eq "읽을 수 없는 cost.txt · 숫자 하나뿐인 cost.txt 는 칸에 적지 않는다" 0 "$(grep -c '든 토큰' "$T6E/$PD/fan-out/board.html" || true)"
group T6

# ---------------------------------------------------------------- T7
echo
echo "T7. 그림 증거 · 확인의 시간 한도"
T7D="$WORK/t7"; "$BASH" "$TOY_SH" "$T7D" >/dev/null 2>&1
printf '\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDRtoy-pixels' > "$T7D/variants/v1/evidence.png"
mkdir -p "$T7D/variants/v4"; : > "$T7D/variants/v4/.keep"
# 느린 시안: v3 의 확인이 한도를 넘게 돈다(자식도 하나 띄운다 — 남지 않아야 한다)
printf '#!/usr/bin/env bash\nsleep 30 &\nwait\n' > "$T7D/variants/v3/check.sh"
T7S="$(date +%s)"
B7="$(cd "$T7D" && "$BASH" "$FO" board "$PD" variants --timeout 2 < /dev/null 2>&1)"; B7_RC=$?
T7E="$(date +%s)"
eq "종료 0(v1 이 살아남음)" 0 "$B7_RC"
eq "한도를 넘은 시안은 KILL 줄에 까닭과 함께" 1 "$(count_of "$B7" '^KILL: v3 — 확인 실패 — 확인이 한도 2초를 넘음')"
eq "나머지 시안의 결과는 그대로(v1 LIVE · v2 KILL)" "1 1" "$(count_of "$B7" '^LIVE: v1 ') $(count_of "$B7" '^KILL: v2 — 확인 실패 — 빈 줄을 냄')"
eq "한도 2초 — 기다린 시간이 15초 안" 1 "$([[ $(( T7E - T7S )) -lt 15 ]] && echo 1 || echo 0)"
H7="$(cat "$T7D/$PD/fan-out/board.html" 2>/dev/null)"
eq "그림 증거가 화면에 그림으로(1개)" 1 "$(printf '%s' "$H7" | grep -o '<img ' | wc -l | tr -d ' ')"
eq "그림은 파일 하나로 열리게(data 주소)" 1 "$(printf '%s' "$H7" | grep -c 'src="data:image/png;base64,' || true)"
eq "밖에서 불러오는 주소는 없다" 0 "$(printf '%s' "$H7" | grep -cE 'https?://|@import|[[:space:]]href=' || true)"
eq "그림 증거가 없는 시안 · 글 증거만 있는 시안은 그림이 없다(v3 는 떨어졌다)" 1 "$(printf '%s' "$H7" | grep -o '<img ' | wc -l | tr -d ' ')"
# 글 증거와 그림 증거 둘 다 있는 시안 — 둘 다 싣는다
eq "v1 의 글 증거도 함께" 1 "$([[ "$H7" == *"안녕하세요"* ]] && echo 1 || echo 0)"
# 너무 큰 그림은 싣지 않고 그렇다고 적는다(지어낸 그림 없음)
T7B="$WORK/t7b"; "$BASH" "$TOY_SH" "$T7B" >/dev/null 2>&1
head -c 3500000 /dev/zero > "$T7B/variants/v1/evidence.png"
B7B="$(cd "$T7B" && "$BASH" "$FO" board "$PD" variants < /dev/null 2>&1)"; B7B_RC=$?
eq "큰 그림이 있어도 거르기는 끝까지 돈다(종료 0)" 0 "$B7B_RC"
eq "큰 그림이 있는 시안도 확인을 통과하면 살아남는다(v1 LIVE)" 1 "$(count_of "$B7B" '^LIVE: v1 ')"
[[ "$B7B_RC" == 0 && "$B7B" == *"LIVE: v1 "* ]] || printf '      거르기 출력:\n%s\n' "$B7B" | sed 's/^/      /'
eq "한도(3MB)를 넘는 그림은 싣지 않는다" 0 "$(grep -o '<img ' "$T7B/$PD/fan-out/board.html" | wc -l | tr -d ' ')"
eq "싣지 못한 까닭을 적는다" 1 "$(grep -c '증거 그림이 너무 크다' "$T7B/$PD/fan-out/board.html" || true)"
# 끝난 확인에 한도 표시가 붙지 않는다 — 지킴이를 끄는 틈(자식부터 죽이면 지킴이가 깨어남)을 되풀이해 두드린다
T7C="$WORK/t7c"; "$BASH" "$TOY_SH" "$T7C" >/dev/null 2>&1; false_limit=0
for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
  B7C="$(cd "$T7C" && "$BASH" "$FO" board "$PD" variants --timeout 37 < /dev/null 2>&1)"
  [[ "$B7C" == *"한도 37초를 넘음"* ]] && false_limit=$(( false_limit + 1 ))
done
eq "빨리 끝난 확인은 열두 번 돌려도 한도를 넘었다고 하지 않는다" 0 "$false_limit"
eq "지킴이가 남지 않는다" 0 "$(pgrep -f 'sleep 37' 2>/dev/null | wc -l | tr -d ' ')"
group T7

# ---------------------------------------------------------------- T8
echo
echo "T8. fan-out.sh pick — 남길 시안 · 버릴 시안 · 기록, 거절"
T8D="$WORK/t8"; "$BASH" "$TOY_SH" "$T8D" >/dev/null 2>&1
( cd "$T8D" && "$BASH" "$FO" board "$PD" variants < /dev/null >/dev/null 2>&1 )
DEC8="$T8D/scv/DECISIONS.md"; D8_BEFORE="$(cat "$DEC8")"
X8="$(cd "$T8D" && "$BASH" "$FO" pick "$PD" v2 < /dev/null 2>&1)"; X8_RC=$?
eq "떨어진 시안(v2)을 고르면 거절 2 · 기록 없음" "2|$D8_BEFORE" "$X8_RC|$(cat "$DEC8")"
P8="$(cd "$T8D" && "$BASH" "$FO" pick "$PD" v3 --author demo < /dev/null 2>&1)"; P8_RC=$?
eq "pick 종료 0" 0 "$P8_RC"
eq "KEEP 1줄(v3)" 1 "$(count_of "$P8" '^KEEP: v3 — 고름')"
eq "KILL 2줄(v1 고르지 않음 · v2 확인 실패 까닭)" "1 1" "$(count_of "$P8" '^KILL: v1 — 고르지 않음') $(count_of "$P8" '^KILL: v2 — 확인 실패 — 빈 줄을 냄')"
eq "결정 기록 항목 1개" 1 "$(grep -c '^## \[' "$DEC8")"
eq "결정 기록에 버린 시안과 까닭 한 항목" 1 "$(grep -cF -- '- discarded alternatives: v1(' "$DEC8")"
A8="$(cd "$T8D" && "$BASH" "$FO" pick "$PD" v1 < /dev/null 2>&1)"; A8_RC=$?
eq "두 번째 고르기는 거절 2 · 기록은 그대로 1개" "2|1" "$A8_RC|$(grep -c '^## \[' "$DEC8")"
N8D="$WORK/t8n"; "$BASH" "$TOY_SH" "$N8D" >/dev/null 2>&1
( cd "$N8D" && "$BASH" "$FO" board "$PD" variants < /dev/null >/dev/null 2>&1 )
NN8="$(cd "$N8D" && "$BASH" "$FO" pick "$PD" none --why "둘 다 길다" --author demo < /dev/null 2>&1)"; NN8_RC=$?
eq "none 종료 0 · KILL 3 · KEEP 0" "0 3 0" "$NN8_RC $(count_of "$NN8" '^KILL: ') $(count_of "$NN8" '^KEEP: ')"
eq "none 의 판정은 not-needed(고른 시안 있을 때 adopted 와 다름)" "1 0" "$(grep -cx -- '- verdict: not-needed' "$N8D/scv/DECISIONS.md") $(grep -cx -- '- verdict: adopted' "$N8D/scv/DECISIONS.md")"
# 설정만 켜진 프로젝트(계획에 시안 수 없음)에서도 board · pick 이 돈다
S8="$WORK/t8s"; "$BASH" "$TOY_SH" "$S8" >/dev/null 2>&1
grep -v '^variants: \|^variant_hints:\|^  - ' "$S8/$PD/PLAN.md" > "$S8/p.md" && mv "$S8/p.md" "$S8/$PD/PLAN.md"
settings_of "$S8" SCV_VARIANTS=on SCV_VARIANT_COUNT=3
( cd "$S8" && "$BASH" "$FO" board "$PD" variants < /dev/null >/dev/null 2>&1 ); eq "설정이 켜진 프로젝트 — board 종료 0" 0 "$?"
group T8

# ---------------------------------------------------------------- T9
echo
echo "T9. 살아남은 시안이 없으면 — 종료 3, 화면은 그 사실과 떨어진 수만"
T9D="$WORK/t9"; "$BASH" "$TOY_SH" "$T9D" >/dev/null 2>&1
B9="$(cd "$T9D" && "$BASH" "$FO" board "$PD" variants --check 'echo 안 됨; exit 4' < /dev/null 2>&1)"; B9_RC=$?
eq "종료 3" 3 "$B9_RC"
eq "LIVE 줄 없음 · KILL 셋" "0 3" "$(count_of "$B9" '^LIVE: ') $(count_of "$B9" '^KILL: ')"
H9="$(cat "$T9D/$PD/fan-out/board.html" 2>/dev/null)"
eq "화면: 살아남은 시안 없음 · 떨어진 수" "1 1" "$([[ "$H9" == *"살아남은 시안이 없다"* ]] && echo 1 || echo 0) $([[ "$H9" == *"시안 3개가 모두"* ]] && echo 1 || echo 0)"
eq "화면에 시안 이름이 없다" 0 "$(printf '%s' "$H9" | grep -c '<h2>' || true)"
group T9

# ---------------------------------------------------------------- T10
echo
echo "T10. 사람에게 묻는 곳은 한 번 — 규약 글 · 입력을 닫고 돌린 끝 코드"
W="$CORE/protocols/work.md"
SEC="$(awk '/^### Step 5d-2/ {f=1; next} /^### / {f=0} f' "$W" 2>/dev/null)"
eq "규약에 변형 절이 있다" 1 "$([[ -n "$SEC" ]] && echo 1 || echo 0)"
eq "묻는 자리(ask which variant)가 하나" 1 "$(count_of "$SEC" 'ask which variant')"
eq "그 자리는 끝 질문 안이다" 1 "$(printf '%s\n' "$SEC" | grep 'ask which variant' | grep -c 'single end call of "Ask at the ends"' || true)"
eq "그 밖에 사람에게 묻는 문장이 없다(만드는 쪽은 묻지 않는다고 적혀 있다)" 0 "$(printf '%s\n' "$SEC" | grep -v 'ask which variant' | grep -iE 'ask(s)? (the )?(person|user)' | grep -vc 'nothing' || true)"
eq "설정 · 시안 수 · 든 값을 알리는 말이 있다" 3 "$(for w in SCV_VARIANTS VARIANT_COST 'cost.txt'; do grep -qF -- "$w" <<< "$SEC" && echo x; done | wc -l | tr -d ' ')"
eq "스크립트에 입력을 기다리는 줄이 없다" 0 "$(grep -cE '(^|[^a-z_])read[[:space:]]+-p|/dev/tty' "$FO" "$VS" 2>/dev/null | awk -F: '{s+=$NF} END {print s+0}')"
eq "board 를 입력을 닫고 돌려 T6 과 같은 끝 코드" "$B6_RC" "$(cd "$T6D" && "$BASH" "$FO" board "$PD" variants < /dev/null >/dev/null 2>&1; echo $?)"
eq "pick 을 입력을 닫고 돌려 T8 과 같은 끝 코드" "$P8_RC" "$(cd "$WORK" && T10D="$WORK/t10" && "$BASH" "$TOY_SH" "$T10D" >/dev/null 2>&1 && cd "$T10D" && "$BASH" "$FO" board "$PD" variants < /dev/null >/dev/null 2>&1; "$BASH" "$FO" pick "$PD" v3 --author demo < /dev/null >/dev/null 2>&1; echo $?)"
group T10

echo
echo "────────────────────────────────"
echo "PASS=$PASS FAIL=$FAIL"
[[ $FAIL -eq 0 ]]
