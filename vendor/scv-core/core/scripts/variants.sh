#!/usr/bin/env bash
# variants.sh — 여러 시안 스위치(SCV_VARIANTS)와 시안 수(SCV_VARIANT_COUNT)를 바꾼다 (계획 20261202-…-variants-toggle-pick).
#
#   variants.sh              지금 값을 알린다 — 아무것도 쓰지 않는다
#   variants.sh on|off       스위치를 켜거나 끈다
#   variants.sh count N      시안 수를 바꾼다(2~10, 10 보다 크면 10) — 스위치는 건드리지 않는다
#
# 출력: VARIANTS: <전> -> <후>   (바꾸지 않았으면 VARIANTS: <값>)  — 설정 파일 scv/scv_settings.json 의 값
#       VARIANT_COUNT: <전> -> <후>
#       COST: <시안 N개 · 토큰 약 N배>   스위치가 켜져 있을 때만(든 값을 알린다)
#       ENV_VALUE: <값> · ENV_COUNT: <값>   환경 변수 SCV_VARIANTS · SCV_VARIANT_COUNT 가 있으면 — 그 값이 설정 파일보다 우선한다
#       EFFECT: next-work     바꿨을 때만 — 다음에 계획을 구현할 때부터 바뀐다
# 쓰기는 settings-set.sh 하나로만 한다(다른 줄은 그대로). 판단은 lib/fan-out.sh 의 순수 함수. 사람에게 묻지 않는다.
# Exit: 0 됨 · 2 잘못된 인자(아무것도 쓰지 않음) · 1 쓰기 실패
set -uo pipefail
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
# shellcheck source=lib/fan-out.sh
source "$SCRIPT_DIR/lib/fan-out.sh" || exit 1

# @effect file_value
# 이유: 설정 파일에 적힌 값 하나를 읽는다 — 환경 변수는 뺀 채(파일 값만 본다)
file_value() { env -u SCV_VARIANTS -u SCV_VARIANT_COUNT bash "$SCRIPT_DIR/settings-set.sh" --get "$1" 2>/dev/null || true; }
# @effect lang_value
# 이유: 든 값 줄의 언어(SCV_LANG)를 설정 파일에서 읽는다
lang_value() { env -u SCV_LANG bash "$SCRIPT_DIR/settings-set.sh" --get SCV_LANG 2>/dev/null | tr -d '"[:space:]' || true; }
# @effect write_value
# 이유: 설정 파일에 KEY=VALUE 를 쓴다 — 실패하면 알리고 끝낸다
write_value() { bash "$SCRIPT_DIR/settings-set.sh" "$1=$2" >/dev/null || { echo "variants.sh: 설정 파일에 쓰지 못함" >&2; exit 1; }; }

ARG="${1:-}"; NEW_COUNT=""
case "$ARG" in
  "") ;;
  on|off) [[ $# -eq 1 ]] || { echo "variants.sh: $ARG 뒤에는 인자가 없다" >&2; exit 2; } ;;
  count)
    NEW_COUNT="${2:-}"; [[ $# -eq 2 ]] || { echo "variants.sh: count 는 값이 하나 필요하다(2~10)" >&2; exit 2; }
    [[ "$NEW_COUNT" =~ ^[0-9]+$ ]] || { echo "variants.sh: 시안 수는 숫자다(2~10) — 받은 값: $NEW_COUNT" >&2; exit 2; }
    if (( ${#NEW_COUNT} > 4 )); then NEW_COUNT=10; else NEW_COUNT=$(( 10#$NEW_COUNT )); fi
    (( NEW_COUNT >= 2 )) || { echo "variants.sh: 시안 수는 2 이상이다(한 시안이면 스위치를 끈다) — 받은 값: $NEW_COUNT" >&2; exit 2; }
    (( NEW_COUNT > 10 )) && NEW_COUNT=10 ;;
  *) echo "variants.sh: 인자는 on · off · count N (없으면 지금 값) — 받은 값: $ARG" >&2; exit 2 ;;
esac

RAW_SW="$(file_value SCV_VARIANTS)"; RAW_N="$(file_value SCV_VARIANT_COUNT)"
OLD_SET="$(scv_variants_setting "$RAW_SW" "$RAW_N")"
OLD_SW="${OLD_SET%% *}"; OLD_N="$(scv_variants_setting on "$RAW_N")"; OLD_N="${OLD_N#on }"
NEW_SW="$OLD_SW"; NEW_N="$OLD_N"
case "$ARG" in
  on|off) write_value SCV_VARIANTS "$ARG"; NEW_SW="$ARG" ;;
  count) write_value SCV_VARIANT_COUNT "$NEW_COUNT"; NEW_N="$NEW_COUNT" ;;
esac

if [[ "$OLD_SW" != "$NEW_SW" ]]; then printf 'VARIANTS: %s -> %s\n' "$OLD_SW" "$NEW_SW"; else printf 'VARIANTS: %s\n' "$NEW_SW"; fi
if [[ "$OLD_N" != "$NEW_N" ]]; then printf 'VARIANT_COUNT: %s -> %s\n' "$OLD_N" "$NEW_N"; else printf 'VARIANT_COUNT: %s\n' "$NEW_N"; fi
if [[ "$NEW_SW" == on ]]; then printf 'COST: %s\n' "$(scv_variants_cost_line "$NEW_N" "$(lang_value)")"; fi
[[ -z "${SCV_VARIANTS:-}" ]] || printf 'ENV_VALUE: %s\n' "${SCV_VARIANTS//\"/}"
[[ -z "${SCV_VARIANT_COUNT:-}" ]] || printf 'ENV_COUNT: %s\n' "${SCV_VARIANT_COUNT//\"/}"
[[ -z "$ARG" ]] || printf 'EFFECT: next-work\n'
exit 0
