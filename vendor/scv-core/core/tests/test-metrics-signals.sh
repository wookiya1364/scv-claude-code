#!/usr/bin/env bash
# test-metrics-signals.sh — 신호 세 가지(뒤에 다시 손본 계획 · 답을 기다린 시간 · 재고)가 값대로 나오고
# 상태 화면 끝에 세 줄로 붙는지 본다 (계획 20261202-wookiya1364-three-signals-gauge — T1–T9).
#
# 판정은 문자열 비교다. 기록은 모두 여기서 만든 가짜다. 본체 사본만 있는 자리(래퍼가 싣는 core/ 폴더)에는
# 저장소의 순수함수 사전(scv/core/catalog)이 없다 — 그 부분은 건너뛰고 그렇게 적는다.
#
# Run: bash core/tests/test-metrics-signals.sh
set -uo pipefail

CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(cd "$CORE/.." && pwd)"
LIB="$CORE/scripts/lib/metrics.sh"
METRICS="$CORE/scripts/metrics.sh"
STATUS="$CORE/scripts/status.sh"
FIX="$CORE/tests/fixtures/metrics"

PASS=0; FAIL=0
ok()   { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✖ FAIL: $1"; FAIL=$((FAIL + 1)); }
eq()   { if [[ "$2" == "$3" ]]; then ok "$1"; else fail "$1 — 나온 것 [$2] · 기대 [$3]"; fi; }
have() { declare -F "$1" >/dev/null 2>&1; }
# 함수가 아직 없으면 "(함수 없음)" 을 낸다 — 없는 함수를 불러 셸 오류 글이 기대값과 섞이지 않게
call() { if have "$1"; then "$@"; else printf '(함수 없음: %s)' "$1"; fi; }

# 부르는 쪽의 환경이 가짜 프로젝트의 자리 · 언어 · 호스트 설정을 바꾸지 않게 한다
unset SCV_DIR SCV_LANG SCV_HOST_PROFILE SCV_SETTINGS_FILE SCV_SETTINGS_SECRET_FILE

[[ -f "$LIB" ]] || { echo "✖ 순수부가 없다: $LIB"; exit 1; }
# shellcheck source=../scripts/lib/metrics.sh
source "$LIB"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/scv-signals.XXXXXX")"; trap 'rm -rf "$TMP"' EXIT
T=$'\t'

# 저장소 전체가 있는 자리인가(본체 사본만 있으면 0) — 본체가 저장소의 core/ 이고 그 옆에 순수함수 사전이 있을 때만
REPO=0
[[ "$CORE" == "$ROOT/core" && -d "$ROOT/scv/core/catalog/pure" && -f "$ROOT/README.md" ]] && REPO=1

# 보관 순서의 재발 여부 줄을 만든다: <전체 수> <재발한 자리들(빈칸으로 나눔)>
marks() {
  local n="$1" hits=" ${2:-} " i out=""
  for (( i = 1; i <= n; i++ )); do
    if [[ "$hits" == *" $i "* ]]; then out+="p$i${T}1"$'\n'; else out+="p$i${T}0"$'\n'; fi
  done
  printf '%s' "$out"
}
# 추세 요약 하나를 세 줄의 첫 줄로 바꿔 본다(추세 낱말을 보려고)
line1() { call scv_mx_signal_lines "$1" none none "$2" 1 7 | sed -n 1p; }

# ---------------------------------------------------------------- T1 되돌린 비율의 추세
echo "T1. 되돌린 비율의 추세 — 자리 잡은 창과 그 앞 창만 견주고, 2개 이상 다를 때만 방향을 말한다"
# 100줄 · 창 30: 가장 새 창 = 71–100, 자리 잡은 창 = 41–70, 그 앞 창 = 11–40, 더 오래된 것 = 1–10 (1 = 가장 오래된 것)
UP="$(marks 100 "5 20 45 50 55 60 65 70 80 90")"   # 그 앞 1/30 · 자리 잡은 6/30 · 가장 새 2/30
DOWN="$(marks 100 "15 25 35 50")"                  # 그 앞 3/30 · 자리 잡은 1/30 · 가장 새 0/30 — 딱 2개 차이
FLAT="$(marks 100 "12 38 44 66 71 75 80 90 99")"   # 그 앞 2/30 · 자리 잡은 2/30 · 가장 새 5/30
SHORT="$(marks 89 "5 40 70")"                      # 89줄 — 창 셋(90줄)이 안 찬다
S_UP="$(call scv_mx_followup_trend "$UP" 30)"
S_DOWN="$(call scv_mx_followup_trend "$DOWN" 30)"
S_FLAT="$(call scv_mx_followup_trend "$FLAT" 30)"
S_SHORT="$(call scv_mx_followup_trend "$SHORT" 30)"
eq "오르는 중 — 전체 10/100 · 가장 새 2/30 · 자리 잡은 6/30 · 그 앞 1/30" "$S_UP" "10${T}100${T}2${T}30${T}6${T}30${T}1${T}30${T}up"
eq "내리는 중 — 전체 4/100 · 가장 새 0/30 · 자리 잡은 1/30 · 그 앞 3/30" "$S_DOWN" "4${T}100${T}0${T}30${T}1${T}30${T}3${T}30${T}down"
eq "그대로 — 전체 9/100 · 가장 새 5/30 · 자리 잡은 2/30 · 그 앞 2/30" "$S_FLAT" "9${T}100${T}5${T}30${T}2${T}30${T}2${T}30${T}flat"
eq "자료 부족 — 89줄(있는 만큼의 창은 센다: 그 앞 창은 29줄)" "$S_SHORT" "3${T}89${T}1${T}30${T}1${T}30${T}1${T}29${T}short"
# 가장 새 창 안에서만 다시 손본 계획이 늘어도 방향은 바뀌지 않는다
S_DOWN_NEW="$(call scv_mx_followup_trend "$(marks 100 "15 25 35 50 72 76 81 85 88 93 97 100")" 30)"
eq "가장 새 창에만 8개가 늘어도 내리는 중 그대로" "$S_DOWN_NEW" "12${T}100${T}8${T}30${T}1${T}30${T}3${T}30${T}down"
eq "가장 새 창이 0/30 이든 30/30 이든 방향은 같다" \
  "$(call scv_mx_followup_trend "$(marks 100 "20 45 50 55")" 30 | cut -f9)/$(call scv_mx_followup_trend "$(marks 100 "20 45 50 55 71 72 73 74 75 76 77 78 79 80 81 82 83 84 85 86 87 88 89 90 91 92 93 94 95 96 97 98 99 100")" 30 | cut -f9)" "up/up"
eq "더 오래된 줄(1–10)은 방향에 쓰이지 않는다" "$(call scv_mx_followup_trend "$(marks 100 "1 2 3 4 5 6 7 8 9 10 20 45")" 30 | cut -f5-9)" "1${T}30${T}1${T}30${T}flat"
eq "딱 90줄이면 추세가 나온다" "$(call scv_mx_followup_trend "$(marks 90 "1 31")" 30)" "2${T}90${T}0${T}30${T}1${T}30${T}1${T}30${T}flat"
eq "20줄뿐 — 가장 새 창만 있다" "$(call scv_mx_followup_trend "$(marks 20 "2 9 17")" 30)" "3${T}20${T}3${T}20${T}0${T}0${T}0${T}0${T}short"
eq "40줄 — 자리 잡은 창은 10줄, 그 앞 창은 없다" "$(call scv_mx_followup_trend "$(marks 40 "3 15 40")" 30)" "3${T}40${T}2${T}30${T}1${T}10${T}0${T}0${T}short"
# 계획 하나로는 방향 낱말이 뒤집히지 않는다 — 차이가 1개 이하면 그대로, 2개부터 방향을 말한다
eq "1개 많음(그 앞 1/30 · 자리 잡은 2/30) — 그대로" "$(call scv_mx_followup_trend "$(marks 100 "20 45 50")" 30)" "3${T}100${T}0${T}30${T}2${T}30${T}1${T}30${T}flat"
eq "1개 적음(그 앞 2/30 · 자리 잡은 1/30) — 그대로" "$(call scv_mx_followup_trend "$(marks 100 "15 25 50")" 30)" "3${T}100${T}0${T}30${T}1${T}30${T}2${T}30${T}flat"
eq "2개 많음(그 앞 1/30 · 자리 잡은 3/30) — 오르는 중" "$(call scv_mx_followup_trend "$(marks 100 "20 45 50 55")" 30)" "4${T}100${T}0${T}30${T}3${T}30${T}1${T}30${T}up"
eq "2개 적음(그 앞 3/30 · 자리 잡은 1/30) — 내리는 중" "$(call scv_mx_followup_trend "$DOWN" 30 | cut -f5-9)" "1${T}30${T}3${T}30${T}down"
S_TODAY="$(call scv_mx_followup_trend "$(marks 174 "15 28 29 40 41 42 77 101")" 30)"
eq "이 저장소의 2026-12-02 자리(174줄 중 15 28 29 40 41 42 77 101) — 0/30 대 1/30 은 그대로" "$S_TODAY" "8${T}174${T}0${T}30${T}0${T}30${T}1${T}30${T}flat"
eq "그 자리의 줄" "$(line1 "$S_TODAY" korean)" "뒤에 다시 손본 계획: 전체 8/174 · 자리 잡은 30개 0/30 · 그 앞 30개 1/30 · 그대로 (차이 1개 이하) (가장 새 30개 0/30 은 아직 일러 뺌)"
eq "줄이 없으면 자료 없음" "$(call scv_mx_followup_trend "" 30)" "none"
eq "같은 입력 두 번 — 같은 출력" "$(call scv_mx_followup_trend "$UP" 30)" "$S_UP"
eq "낱말: 오르는 중" "$(line1 "$S_UP" korean)" "뒤에 다시 손본 계획: 전체 10/100 · 자리 잡은 30개 6/30 · 그 앞 30개 1/30 · 오르는 중 (가장 새 30개 2/30 은 아직 일러 뺌)"
eq "낱말: 내리는 중" "$(line1 "$S_DOWN" korean)" "뒤에 다시 손본 계획: 전체 4/100 · 자리 잡은 30개 1/30 · 그 앞 30개 3/30 · 내리는 중 (가장 새 30개 0/30 은 아직 일러 뺌)"
eq "낱말: 그대로" "$(line1 "$S_FLAT" korean)" "뒤에 다시 손본 계획: 전체 9/100 · 자리 잡은 30개 2/30 · 그 앞 30개 2/30 · 그대로 (차이 1개 이하) (가장 새 30개 5/30 은 아직 일러 뺌)"
eq "영어: 그대로" "$(line1 "$S_FLAT" english)" "Plans reworked later: all 9/100 · settled 30 2/30 · 30 before them 2/30 · steady (differs by 1 or less) (newest 30 5/30 left out, too early)"
eq "영어: 내리는 중" "$(line1 "$S_DOWN" english)" "Plans reworked later: all 4/100 · settled 30 1/30 · 30 before them 3/30 · falling (newest 30 0/30 left out, too early)"
eq "낱말: 자료 부족 — 있는 창은 그대로 보인다" "$(line1 "$S_SHORT" korean)" "뒤에 다시 손본 계획: 전체 3/89 · 자리 잡은 30개 1/30 · 그 앞 29개 1/29 · 추세는 자료 부족 (가장 새 30개 1/30 은 아직 일러 뺌)"
eq "낱말: 자료 부족 — 가장 새 창뿐" "$(line1 "3${T}20${T}3${T}20${T}0${T}0${T}0${T}0${T}short" korean)" "뒤에 다시 손본 계획: 전체 3/20 · 추세는 자료 부족 (가장 새 20개 3/20 은 아직 일러 뺌)"
eq "영어: 자료 부족" "$(line1 "3${T}40${T}2${T}30${T}1${T}10${T}0${T}0${T}short" english)" "Plans reworked later: all 3/40 · settled 10 1/10 · trend: not enough data (newest 30 2/30 left out, too early)"
eq "옛 모양(일곱 칸)의 요약은 자료 없음" "$(line1 "7${T}40${T}6${T}30${T}1${T}10${T}up" korean)" "뒤에 다시 손본 계획: 자료 없음"

# ---------------------------------------------------------------- T2 답을 기다린 시간 — 짝짓기
echo "T2. 답을 기다린 시간 — 짝짓기"
DAY1=$'### [10:00:00] assistant · m1\n### [10:01:30] user\n### [10:05:00] assistant · m1\n### [10:06:00] assistant\n### [10:16:00] user\n### [10:17:00] user\n'
eq "답 바로 다음의 사람 글만 짝 — 90 · 600" "$(call scv_mx_reply_gaps "$DAY1")" $'90\n600'
eq "머리줄이 없으면 빈 값" "$(call scv_mx_reply_gaps "")" ""
eq "다른 화자의 글이 끼면 짝이 아니다" \
  "$(call scv_mx_reply_gaps $'### [10:00:00] assistant\n### [10:00:20] gear\n### [10:00:50] user\n')" ""

# ---------------------------------------------------------------- T3 날과 자동 알림
echo "T3. 답을 기다린 시간 — 날과 자동 알림"
# 사용자 글의 머리줄 뒤에는 탭과 그 글의 첫 줄이 올 수 있다(계기판의 입구가 저널에서 그렇게 뽑는다).
# 자동 알림인지는 그 첫 줄이 호스트가 알려 준 꼬리표 이름으로 시작하는지로 가린다.
LT=$'\x3c'; GT=$'\x3e'
NOTE="${LT}task-notification${GT}"
TWO="# Journal — 2026-12-01 — a
### [23:50:00] assistant · m1
# Journal — 2026-12-02 — a
### [00:10:00] user${T}밤을 넘긴 글
### [09:00:00] assistant · m1
### [09:01:00] user${T}${NOTE}
### [09:02:00] user${T}알림 뒤에 온 사람의 글
### [09:10:00] assistant · m1
### [09:10:40] user${T}바로 답한 글
"
eq "날을 넘는 짝 없음 · 자동 알림과 그 뒤의 글은 짝이 아님 — 40 하나" \
  "$(call scv_mx_reply_gaps "$TWO" "task-notification other-tag")" "40"
AFTER="# Journal — 2026-12-02 — a
### [10:00:00] assistant
### [10:00:05] user${T}${LT}task-notification id=\"7\"${GT}
### [10:00:30] assistant · m1
### [10:02:30] user${T}알림의 답을 보고 쓴 글
### [11:00:00] assistant
### [11:00:09] user${T}${LT}b${GT}꼬리표처럼 생긴 사람의 글
### [12:00:00] assistant
### [12:00:07] user${T}${LT}task-notification-extra${GT}이름이 더 긴 다른 꼬리표
"
eq "알림에 한 답 다음의 사람 글은 짝 · 목록에 없는 꼬리표는 사람 글 — 120 · 9 · 7" \
  "$(call scv_mx_reply_gaps "$AFTER" "task-notification")" $'120\n9\n7'
eq "꼬리표 이름을 모르면 가리지 못한다 — 알림도 사람 글로 센다" \
  "$(call scv_mx_reply_gaps "$TWO" "")" $'60\n40'
WEEK="# Journal — 2026-12-01 — a
### [09:00:00] assistant
### [09:00:11] user
# Journal — 2026-12-02 — a
### [09:00:00] assistant
### [09:00:22] user
# Journal — 2026-12-08 — a
### [09:00:00] assistant
### [09:00:33] user
# Journal — 2026-12-09 — a
### [09:00:00] assistant
### [09:00:44] user
"
eq "최근 7일만 — 오늘 12-08 이면 12-02 부터 12-08 까지" \
  "$(call scv_mx_reply_gaps "$WEEK" "" 2026-12-08 7)" $'22\n33'
eq "오늘 날짜를 주지 않으면 모든 날" "$(call scv_mx_reply_gaps "$WEEK")" $'11\n22\n33\n44'
G_FILT="$(call scv_mx_gap_summary "$(call scv_mx_reply_gaps "$TWO" "task-notification")")"
G_MIX="$(call scv_mx_gap_summary "$(call scv_mx_reply_gaps "$TWO" "")")"
eq "가렸을 때의 줄에는 표시가 없다" \
  "$(call scv_mx_signal_lines none "$G_FILT" none korean 1 7 | sed -n 2p)" \
  "답을 기다린 시간: 중앙값 40초 · 열에 아홉 번째 값 40초 · 1번 (최근 7일)"
eq "가리지 못했을 때는 줄 끝에 '자동 알림 포함'" \
  "$(call scv_mx_signal_lines none "$G_MIX" none korean 0 7 | sed -n 2p)" \
  "답을 기다린 시간: 중앙값 50초 · 열에 아홉 번째 값 1분 · 2번 (최근 7일) · 자동 알림 포함"
eq "가렸는지 알려 주지 않으면 가리지 못한 것으로 적는다" \
  "$(call scv_mx_signal_lines none "$G_MIX" none english | sed -n 2p)" \
  "Wait for a reply: median 50s · 9 in 10 within 1m · 2 replies · automatic notices included"

# ---------------------------------------------------------------- T4 초 목록의 요약
echo "T4. 초 목록의 요약"
TEN=$'10\n20\n30\n40\n50\n60\n70\n80\n90\n100\n'
S_GAP="$(call scv_mx_gap_summary "$TEN")"
eq "개수 10 · 중앙값 55 · 열에 아홉 번째 값 90" "$S_GAP" "10${T}55${T}90"
eq "순서가 섞여도 같다" "$(call scv_mx_gap_summary $'100\n30\n10\n90\n50\n70\n20\n80\n60\n40\n')" "10${T}55${T}90"
eq "한 개짜리 — 개수 1 과 그 값" "$(call scv_mx_gap_summary "42")" "1${T}42${T}42"
eq "빈 목록 — 자료 없음" "$(call scv_mx_gap_summary "")" "none"
eq "숫자가 아닌 줄은 세지 않는다" "$(call scv_mx_gap_summary $'7\nx\n\n9\n')" "2${T}8${T}9"

# ---------------------------------------------------------------- T5 재고
echo "T5. 재고"
OPEN="testing${T}2026-11-27
in_progress${T}2026-11-30
in_progress${T}2026-12-01
planned${T}2026-12-02
"
S_INV="$(call scv_mx_inventory "$OPEN" 2026-12-02)"
eq "수 4 · 가장 오래된 것 5일 · testing 1 · in_progress 2 · planned 1" "$S_INV" "4${T}5${T}testing 1,in_progress 2,planned 1"
eq "계획이 없으면 자료 없음" "$(call scv_mx_inventory "" 2026-12-02)" "none"
eq "해를 넘는 날짜 — 3일" "$(call scv_mx_inventory "planned${T}2025-12-30" 2026-01-02)" "1${T}3${T}planned 1"
eq "만든 날을 모르는 계획은 수에만 든다" "$(call scv_mx_inventory "planned${T}-"$'\n'"-${T}2026-12-01" 2026-12-02)" "2${T}1${T}planned 1,- 1"
eq "만든 날을 하나도 모르면 나이 자리는 -" "$(call scv_mx_inventory "planned${T}-" 2026-12-02)" "1${T}-${T}planned 1"
BODY="$(awk '/^scv_mx_inventory\(\)/ { on = 1 } on { print } on && /^}$/ { exit }' "$LIB")"
if [[ -n "$BODY" ]]; then
  eq "함수의 글에 시계를 읽는 명령(date)이 0번" "$(grep -c 'date' <<< "$BODY")" "0"
else
  fail "scv_mx_inventory 의 글을 찾지 못했다"
fi

# ---------------------------------------------------------------- T6 세 줄
echo "T6. 세 줄"
KO="뒤에 다시 손본 계획: 전체 10/100 · 자리 잡은 30개 6/30 · 그 앞 30개 1/30 · 오르는 중 (가장 새 30개 2/30 은 아직 일러 뺌)
답을 기다린 시간: 중앙값 55초 · 열에 아홉 번째 값 1분 30초 · 10번 (최근 7일)
재고: 열린 계획 4개 · testing 1 · in_progress 2 · planned 1 · 가장 오래된 것 5일"
EN="Plans reworked later: all 10/100 · settled 30 6/30 · 30 before them 1/30 · rising (newest 30 2/30 left out, too early)
Wait for a reply: median 55s · 9 in 10 within 1m 30s · 10 replies (last 7 days)
Open plans: 4 · testing 1 · in_progress 2 · planned 1 · oldest 5 days"
OUT_KO="$(call scv_mx_signal_lines "$S_UP" "$S_GAP" "$S_INV" korean 1 7)"
OUT_EN="$(call scv_mx_signal_lines "$S_UP" "$S_GAP" "$S_INV" english 1 7)"
eq "한국어 세 줄" "$OUT_KO" "$KO"
eq "영어 세 줄" "$OUT_EN" "$EN"
eq "영어에 한국어 글자가 남지 않는다" "$(LC_ALL=C grep -c $'[\xea-\xed][\x80-\xbf][\x80-\xbf]' <<< "$OUT_EN")" "0"
eq "언어를 모르면 영어" "$(call scv_mx_signal_lines "$S_UP" "$S_GAP" "$S_INV" "" 1 7)" "$EN"
NONE_KO="$(call scv_mx_signal_lines none none none korean 1 7)"
eq "자료가 없으면 줄마다 자료 없음" "$NONE_KO" $'뒤에 다시 손본 계획: 자료 없음\n답을 기다린 시간: 자료 없음\n재고: 자료 없음'
eq "자료가 없을 때 숫자를 적지 않는다(0 포함)" "$(grep -c '[0-9]' <<< "$NONE_KO")" "0"
eq "영어 — 자료 없음" "$(call scv_mx_signal_lines none none none english 0 7)" $'Plans reworked later: no data\nWait for a reply: no data\nOpen plans: no data'
eq "빈 요약도 자료 없음" "$(call scv_mx_signal_lines "" "" "" korean)" $'뒤에 다시 손본 계획: 자료 없음\n답을 기다린 시간: 자료 없음\n재고: 자료 없음'
eq "긴 시간은 분 · 시간으로 적는다" \
  "$(call scv_mx_signal_lines none "232${T}88${T}2100" none korean 1 7 | sed -n 2p)" \
  "답을 기다린 시간: 중앙값 1분 28초 · 열에 아홉 번째 값 35분 · 232번 (최근 7일)"
eq "한 시간이 넘으면 초는 적지 않는다" \
  "$(call scv_mx_signal_lines none "3${T}3600${T}3725" none english 1 7 | sed -n 2p)" \
  "Wait for a reply: median 1h · 9 in 10 within 1h 2m · 3 replies (last 7 days)"
eq "상태가 적히지 않은 계획 · 나이를 모르는 재고" \
  "$(call scv_mx_signal_lines none none "2${T}-${T}planned 1,- 1" korean | sed -n 3p)" \
  "재고: 열린 계획 2개 · planned 1 · 표기 없음 1"
eq "영어 — 하나일 때" \
  "$(call scv_mx_signal_lines none "1${T}5${T}5" "1${T}1${T}- 1" english 1 7 | sed -n '2,3p')" \
  $'Wait for a reply: median 5s · 9 in 10 within 5s · 1 reply (last 7 days)\nOpen plans: 1 · unlabeled 1 · oldest 1 day'

# ---------------------------------------------------------------- 가짜 프로젝트 (T7 · T8)
# 보관된 계획 100개(뒤에 다시 손본 계획 10개 — T1 의 "오르는 중"과 같은 자리: 5 · 20 · 45 50 55 60 65 70 · 80 90),
# 답 → 사람 글 10쌍(10초 … 100초), 열린 계획 4개. <저널 파일의 날(YYYYMMDD)> 과 <만든 날 넷> 을 받아 그 날짜로 만든다.
make_project() {  # <폴더> <저널 날> <열린 계획의 만든 날 넷>
  local dir="$1" jday="$2" i slug st obs g hh mm ss
  shift 2
  mkdir -p "$dir/scv/archive" "$dir/scv/journal" "$dir/scv/promote"
  printf '{ "SCV_LANG": "korean" }\n' > "$dir/scv/scv_settings.json"
  {
    echo "archives:"
    for (( i = 1; i <= 100; i++ )); do
      slug="$(printf '20260101-a-p%03d' "$i")"
      st="done"; obs=""
      # 4번은 5번이, 19번은 20번이 대신한다(5번 · 20번이 뒤에 다시 손본 계획이다)
      case "$i" in 4|19) st="obsolete"; obs="$(printf '20260101-a-p%03d' $(( i + 1 )))" ;; esac
      echo "  - slug: $slug"; echo "    status: $st"
      [[ -n "$obs" ]] && echo "    obsoleted_by: $obs"
      mkdir -p "$dir/scv/archive/$slug"
      {
        echo "---"; echo "title: p$i"; echo "status: $st   # 보관됨"
        # 아래 번호는 앞 계획을 고친 계획이다(supersedes 가 비어 있지 않다)
        case "$i" in
          45|50|70|80) echo "supersedes: [20260101-a-p001]" ;;
          55|60|65|90) echo "supersedes:"; echo "  - 20260101-a-p001" ;;
          *) echo "supersedes: []" ;;
        esac
        echo "---"; echo ""; echo "# p$i"; echo "supersedes: [본문의 낱말은 세지 않는다]"
      } > "$dir/scv/archive/$slug/PLAN.md"
    done
  } > "$dir/scv/archive/INDEX.yaml"
  {
    echo "# Journal — ${jday:0:4}-${jday:4:2}-${jday:6:2} — a"; echo ""
    echo "> append-only"
    for (( g = 1; g <= 10; g++ )); do
      hh=$(( 9 + g )); mm=0; ss=$(( g * 10 ))
      (( ss >= 60 )) && { mm=$(( ss / 60 )); ss=$(( ss % 60 )); }
      printf '\n### [%02d:00:00] assistant · m1\n\n답 %s\n' "$hh" "$g"
      printf '\n### [%02d:%02d:%02d] user\n\n사람의 글 %s\n둘째 줄\n' "$hh" "$mm" "$ss" "$g"
    done
  } > "$dir/scv/journal/${jday}-a.md"
  i=0
  for st in testing in_progress in_progress planned; do
    i=$(( i + 1 ))
    mkdir -p "$dir/scv/promote/2026120${i}-a-open${i}"
    printf -- '---\ntitle: open %s\nstatus: %s\ncreated_at: %s\n---\n\n# open\n' "$i" "$st" "$1" > "$dir/scv/promote/2026120${i}-a-open${i}/PLAN.md"
    shift
  done
}
# 자동 알림의 꼬리표를 아는 호스트 설정 · 모르는 호스트 설정
printf 'SCV_AUTO_PROMPT_TAGS=task-notification\n' > "$TMP/host-tags.env"
: > "$TMP/host-none.env"

# ---------------------------------------------------------------- T7 상태 화면
echo "T7. 상태 화면에 세 줄이 붙고, 계기판을 못 읽으면 건너뛴다"
TODAY="$(date +%Y-%m-%d)"; TODAY8="${TODAY//-/}"
P7="$TMP/p7"; make_project "$P7" "$TODAY8" "$TODAY" "$TODAY" "$TODAY" "$TODAY"
run_status() {  # <본체 폴더> → 출력(끝 코드는 $?)
  ( cd "$P7" && SCV_HOST_PROFILE="$TMP/host-tags.env" SCV_AUTOSYNC=off bash "$1/scripts/status.sh" 2>/dev/null )
}
OUT_ON="$(run_status "$CORE")"; RC_ON=$?
SIG="$(cd "$P7" && SCV_HOST_PROFILE="$TMP/host-tags.env" bash "$METRICS" --signals --today "$TODAY" 2>/dev/null)"
eq "계기판 명령이 세 줄을 낸다" "$(grep -c . <<< "$SIG")" "3"
HEAD_LINE="[scv signals — rework · reply wait · open plans]"
eq "상태 화면에 신호 절 제목이 한 번" "$(grep -cF "$HEAD_LINE" <<< "$OUT_ON")" "1"
TAIL4="$(tail -n 4 <<< "$OUT_ON")"
eq "상태 화면의 끝이 신호 절 — 제목과 세 줄" "$TAIL4" "$HEAD_LINE"$'\n'"$(sed 's/^/  /' <<< "$SIG")"
# 계기판의 순수부를 못 읽는 본체 사본
mkdir -p "$TMP/core2"
cp -R "$CORE/scripts" "$TMP/core2/scripts"
for f in TEMPLATE_VERSION TEMPLATE_DIGEST VERSION CORE_API; do [[ -f "$CORE/$f" ]] && cp "$CORE/$f" "$TMP/core2/$f"; done
OUT_COPY="$(run_status "$TMP/core2")"
eq "본체 사본의 상태 화면은 원본과 같다" "$OUT_COPY" "$OUT_ON"
rm -f "$TMP/core2/scripts/lib/metrics.sh"
OUT_OFF="$(run_status "$TMP/core2")"; RC_OFF=$?
eq "못 읽으면 신호 절이 없다" "$(grep -cF "[scv signals" <<< "$OUT_OFF")" "0"
eq "못 읽으면 신호 줄이 0개" "$(grep -cE '뒤에 다시 손본 계획|답을 기다린 시간|재고:|Plans reworked later|Wait for a reply|Open plans:' <<< "$OUT_OFF")" "0"
eq "끝 코드는 전과 같다" "$RC_ON/$RC_OFF" "0/0"
eq "신호 절 앞의 출력은 글자 그대로 같다(신호 절을 뺀 것 = 못 읽을 때의 출력)" \
  "$OUT_ON" "$OUT_OFF"$'\n\n'"$HEAD_LINE"$'\n'"$(sed 's/^/  /' <<< "$SIG")"
rm -f "$TMP/core2/scripts/metrics.sh"
OUT_GONE="$(run_status "$TMP/core2")"; RC_GONE=$?
eq "계기판 명령이 없어도 상태 화면은 전과 같이 끝난다" "$RC_GONE|$OUT_GONE" "0|$OUT_OFF"
# 기록이 하나도 없는 프로젝트 — 신호 절을 조용히 건너뛴다
mkdir -p "$TMP/empty/scv/raw"
OUT_EMPTY="$(cd "$TMP/empty" && SCV_AUTOSYNC=off bash "$STATUS" 2>/dev/null)"; RC_EMPTY=$?
eq "기록이 없는 프로젝트에는 신호 절이 없다" "$RC_EMPTY/$(grep -cF "[scv signals" <<< "$OUT_EMPTY")" "0/0"

# ---------------------------------------------------------------- T8 있는 지표는 그대로
echo "T8. 있는 지표는 그대로다"
OUT="$(SCV_DIR="$FIX/scv" bash "$METRICS" 2>&1)"; RC=$?
if [[ $RC -eq 0 ]] && diff -u "$FIX/expected.txt" <(printf '%s\n' "$OUT") >/dev/null; then ok "인자 없는 표가 전과 같다"; else fail "인자 없는 표가 달라졌다 (끝 코드 $RC)"; fi
OUT="$(SCV_DIR="$FIX/scv" bash "$METRICS" --tsv 2>&1)"; RC=$?
if [[ $RC -eq 0 ]] && diff -u "$FIX/expected.tsv" <(printf '%s\n' "$OUT") >/dev/null; then ok "--tsv 가 전과 같다"; else fail "--tsv 가 달라졌다 (끝 코드 $RC)"; fi
if bash "$CORE/tests/test-metrics.sh" >"$TMP/test-metrics.out" 2>&1; then ok "있는 계기판 시험이 통과한다"; else fail "있는 계기판 시험이 실패한다"; tail -n 5 "$TMP/test-metrics.out" | sed 's/^/      /'; fi
P8="$TMP/p8"; make_project "$P8" 20261201 2026-11-27 2026-11-30 2026-12-01 2026-12-02
# 언어는 가짜 프로젝트의 설정 파일(korean)에서 온다. 설정 파일을 읽을 도구(jq · python3)가 없는 자리에서는 환경으로 준다.
KO_ENV="SCV_SIGNALS_TEST=1"
if ! command -v jq >/dev/null 2>&1 && ! command -v python3 >/dev/null 2>&1; then
  KO_ENV="SCV_LANG=korean"; echo "  · 설정 파일을 읽을 도구가 없다 — 언어를 환경 변수로 준다"
fi
sig8() { ( cd "$P8" && env "$KO_ENV" "$@" bash "$METRICS" --signals --today 2026-12-02 2>/dev/null ); }
OUT="$(sig8 SCV_HOST_PROFILE="$TMP/host-tags.env")"; RC=$?
eq "--signals 가 T6 과 같은 세 줄을 낸다(끝 코드 0)" "$RC|$OUT" "0|$KO"
eq "--signals — 영어" "$(sig8 SCV_HOST_PROFILE="$TMP/host-tags.env" SCV_LANG=english)" "$EN"
eq "꼬리표를 모르는 호스트에서는 '자동 알림 포함'" \
  "$(sig8 SCV_HOST_PROFILE="$TMP/host-none.env" | sed -n 2p)" \
  "답을 기다린 시간: 중앙값 55초 · 열에 아홉 번째 값 1분 30초 · 10번 (최근 7일) · 자동 알림 포함"
# 자동 알림 하나를 저널에 더한다 — 꼬리표를 아는 호스트에서는 값이 그대로, 모르는 호스트에서는 섞인다
printf '\n### [20:59:00] assistant\n\n답\n\n### [20:59:01] user\n\n%s\n끝났다\n%s\n' "$NOTE" "${LT}/task-notification${GT}" >> "$P8/scv/journal/20261201-a.md"
eq "자동 알림은 세지 않는다(꼬리표를 아는 호스트)" "$(sig8 SCV_HOST_PROFILE="$TMP/host-tags.env" | sed -n 2p)" "$(sed -n 2p <<< "$KO")"
eq "꼬리표를 모르면 자동 알림까지 센다 — 11번" \
  "$(sig8 SCV_HOST_PROFILE="$TMP/host-none.env" | sed -n 2p)" \
  "답을 기다린 시간: 중앙값 50초 · 열에 아홉 번째 값 1분 30초 · 11번 (최근 7일) · 자동 알림 포함"
eq "오늘이 8일 뒤면 답을 기다린 시간은 자료 없음" \
  "$(cd "$P8" && env "$KO_ENV" bash "$METRICS" --signals --today 2026-12-09 2>/dev/null | sed -n 2p)" "답을 기다린 시간: 자료 없음"
eq "같은 입력 두 번 — 같은 출력" "$(sig8 SCV_HOST_PROFILE="$TMP/host-tags.env")" "$(sig8 SCV_HOST_PROFILE="$TMP/host-tags.env")"
BEFORE="$(cd "$P8" && find . -type f | LC_ALL=C sort | while IFS= read -r f; do printf '%s\n' "$f"; cat "$f"; done | shasum)"
sig8 SCV_HOST_PROFILE="$TMP/host-tags.env" >/dev/null
AFTER_SUM="$(cd "$P8" && find . -type f | LC_ALL=C sort | while IFS= read -r f; do printf '%s\n' "$f"; cat "$f"; done | shasum)"
eq "어떤 파일도 쓰지 않는다" "$AFTER_SUM" "$BEFORE"
OUT="$(cd "$TMP/empty" && bash "$METRICS" --signals --today 2026-12-02 2>/dev/null)"; RC=$?
eq "기록이 없으면 아무 줄도 내지 않고 끝 코드 0" "$RC|$OUT" "0|"
bash "$METRICS" --signals --today 12/02 >/dev/null 2>&1; eq "날짜 모양이 아니면 끝 코드 2" "$?" "2"

# ---------------------------------------------------------------- T9 본체 사본 · 순수함수 사전
echo "T9. 본체 사본만 있는 자리에서도 돈다"
if bash "$CORE/scripts/check-purity.sh" "$LIB" >/dev/null 2>&1; then ok "순수함수 검사 통과"; else fail "순수함수 검사 실패"; bash "$CORE/scripts/check-purity.sh" "$LIB" 2>&1 | sed 's/^/      /'; fi
NEW_FNS="scv_mx_followup_trend scv_mx_reply_gaps scv_mx_gap_summary scv_mx_inventory scv_mx_signal_lines"
n=0; for fn in $NEW_FNS; do have "$fn" && n=$((n + 1)); done
eq "새 함수 다섯이 순수부에 있다" "$n" "5"
if [[ $REPO -eq 1 ]]; then
  n=0; for fn in $NEW_FNS; do grep -rqx "### $fn" "$ROOT/scv/core/catalog/pure" 2>/dev/null && n=$((n + 1)); done
  eq "새 함수 다섯이 순수함수 사전에 실려 있다" "$n" "5"
else
  echo "  · 건너뜀: 순수함수 사전에 실렸는지 — 본체 사본만 있는 자리라 저장소의 사전(scv/core/catalog)이 없다"
fi

echo
echo "── $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
