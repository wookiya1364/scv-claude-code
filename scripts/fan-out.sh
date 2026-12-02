#!/usr/bin/env bash
# fan-out.sh — 계획 하나를 여러 시안으로 만들었을 때: 계획의 확인으로 거르고, 살아남은 시안만 한 화면에 보이고,
# 사람이 하나를 고른 뒤 나머지를 버린 까닭을 결정 기록에 남긴다. 사람에게 묻지 않는다 — 고른 이름은 인자로 받는다.
#
# 시안을 나란히 만드는 일(작업 폴더 · 보조 에이전트)과 버린 시안의 가지 · 작업 폴더를 지우는 일은 호스트가 한다
# (protocols/work.md Step 5d-2). 시안 이름은 work.sh 가 VARIANT 줄로 낸다.
#
# Usage:
#   fan-out.sh board <계획 폴더> <시안 폴더들이 있는 폴더> [--out DIR] [--check CMD] [--evidence FILE] [--timeout 초]
#       시안마다(<폴더>/v1 …) 계획의 확인(TESTS.md 의 How to run, 또는 --check)을 그 시안 폴더 안에서 돌린다 — 한 시안의 확인이
#       --timeout 초(기본 600)를 넘으면 죽이고 그 시안은 떨어진다("확인이 한도 N초를 넘음").
#       <out>/board.html(살아남은 시안만) · <out>/fan-out.rows(확인 결과)를 쓰고 LIVE · KILL 줄을 낸다.
#       시안 폴더에 호스트가 남긴 것: evidence.txt(글 증거, 앞 20줄) · evidence.png|jpg|jpeg|gif|webp|svg(그림 증거, 3MB 까지 — 화면에
#       data 주소로 실려 파일 하나로 열린다) · cost.txt(든 값 한 줄 — 처음 두 숫자가 토큰 수 · 초). 없는 것은 화면에 적지 않는다.
#       종료 3 = 살아남은 시안이 없다(고를 것이 없다).
#   fan-out.sh pick <계획 폴더> <시안 이름|none> [--out DIR] [--why 글] [--author 이름] [--dry-run]
#       KEEP · KILL 줄과 결정 기록 글을 내고 <out>/record.txt 에 쓴다. 결정은 decisions-append.sh 로 쌓는다.
#       살아남지 못한 시안 · 두 번째 고르기는 거절한다(종료 2). --dry-run 은 아무것도 쓰지 않는다.
#   --out 기본: <계획 폴더>/fan-out · --evidence 기본: evidence.txt(시안 폴더 기준, 앞 20줄 — 그림은 같은 이름의 .png 등)
# 시안 수는 계획 머리의 variants → 설정(SCV_VARIANTS=on 이면 SCV_VARIANT_COUNT) 순서로 정한다(work.sh 와 같다).
#
# 판정은 lib/fan-out.sh 의 순수 함수가 하고, 여기는 읽기 · 확인 돌리기 · 쓰기만 한다.
# Exit: 0 됨 · 1 쓰지 못함 · 2 잘못된 인자나 거절 · 3 살아남은 시안 없음
set -uo pipefail
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
# shellcheck source=lib/fan-out.sh
source "$SCRIPT_DIR/lib/fan-out.sh"
# shellcheck source=lib/yaml.sh
source "$SCRIPT_DIR/lib/yaml.sh"
# shellcheck source=lib/attachment-scope.sh
source "$SCRIPT_DIR/lib/attachment-scope.sh"
# shellcheck source=lib/settings.sh
source "$SCRIPT_DIR/lib/settings.sh"

# @effect die
# 이유: 까닭을 표준 오류에 쓰고 종료 코드 2 로 끝낸다
die() { echo "✖ fan-out: $1" >&2; exit 2; }

# @effect kill_tree
# 이유: 프로세스와 그 자식들을 죽인다(자식부터) — 한도를 넘은 확인이 띄운 명령이 남아 계속 돌지 않게. 자식을 찾는 도구(pgrep)가 없으면 자신만 죽인다
kill_tree() {
  local p="$1" c
  if command -v pgrep >/dev/null 2>&1; then
    for c in $(pgrep -P "$p" 2>/dev/null); do kill_tree "$c"; done
  fi
  kill -9 "$p" 2>/dev/null
  return 0
}

# @effect run_check
# 이유: 시안 폴더 안에서 확인 명령을 돌려 출력을 낸다 — 정한 시간(초)을 넘기면 죽이고 종료 코드 124 를 낸다. GNU timeout 이 없는 맥에서도 되게 지킴이를 직접 띄운다(시간을 넘겼는지는 지킴이가 죽이기 전에 남긴 표시 파일로 안다)
run_check() {
  local dir="$1" cmd="$2" secs="$3" outf mark fin pid w rc kids c
  outf="$(mktemp "${TMPDIR:-/tmp}/scv-fanout-out.XXXXXX")" || return 1
  mark="$outf.timeout"; fin="$outf.done"
  ( cd "$dir" && exec "$BASH" -c "$cmd" ) > "$outf" 2>&1 < /dev/null & pid=$!
  # 지킴이: 한도가 지나면 표시를 남기고 확인을 죽인다. 확인이 이미 끝났으면(끝 표시가 있으면) 아무것도 하지 않는다
  ( sleep "$secs"; [[ -e "$fin" ]] && exit 0; : > "$mark"; kill_tree "$pid" ) >/dev/null 2>&1 & w=$!
  wait "$pid" 2>/dev/null; rc=$?
  # 끝 표시를 먼저 남기고 지킴이는 부모부터 죽인다 — 자식(sleep)부터 죽이면 지킴이가 깨어나 끝난 확인에 한도 표시를 남길 수 있다
  : > "$fin"
  kids="$(command -v pgrep >/dev/null 2>&1 && pgrep -P "$w" 2>/dev/null || true)"
  kill -9 "$w" 2>/dev/null
  for c in $kids; do kill_tree "$c"; done
  wait "$w" 2>/dev/null
  if [[ -e "$mark" ]]; then rc=124; fi
  rm -f "$mark" "$fin"
  cat "$outf"; rm -f "$outf"
  return "$rc"
}

# @effect embed_images
# 이유: 확인 결과 줄들의 증거 그림 칸(파일 이름)을 화면에 실을 값으로 바꾼다 — 그림 파일을 읽어 data 주소로(3MB 를 넘으면 big:<KB>). 읽지 못하면 칸을 비운다
embed_images() {
  local base="$1" rows="$2" U=$'\x1f' name hint rc msg ev cost img f mime size out="" line
  while IFS= read -r line; do
    IFS="$U" read -r name hint rc msg ev cost img <<< "$line"
    if [[ -n "$img" && -f "${base%/}/$name/$img" ]]; then
      f="${base%/}/$name/$img"; size="$(wc -c < "$f" | tr -d '[:space:]')"
      case "${img##*.}" in png) mime=image/png ;; jpg|jpeg) mime=image/jpeg ;; gif) mime=image/gif ;; webp) mime=image/webp ;; *) mime=image/svg+xml ;; esac
      if (( size > 3145728 )); then img="big:$(( size / 1024 ))"
      else img="data:$mime;base64,$(base64 < "$f" | tr -d '\n')"; fi
      line="$name$U$hint$U$rc$U$msg$U$ev$U$cost$U$img"
    fi
    out+="${out:+$'\n'}$line"
  done <<< "$rows"
  printf '%s' "$out"
}

MODE="${1:-}"; PLAN_DIR="${2:-}"; ARG="${3:-}"
[[ "$MODE" == board || "$MODE" == pick ]] || { sed -n '2,26p' "$0" >&2; exit 2; }
[[ -n "$PLAN_DIR" && -n "$ARG" ]] || die "인자가 모자라다 — fan-out.sh $MODE <계획 폴더> <$([[ "$MODE" == board ]] && echo "시안 폴더들이 있는 폴더" || echo "시안 이름|none")>"
shift 3
OUT=""; CHECK=""; EVID="evidence.txt"; WHY=""; AUTHOR=""; DRY=0; LIMIT=600
while [[ $# -gt 0 ]]; do
  case "$1" in
    --out) OUT="${2:-}"; shift 2 || die "--out 에 값이 없다" ;;
    --check) CHECK="${2:-}"; shift 2 || die "--check 에 값이 없다" ;;
    --evidence) EVID="${2:-}"; shift 2 || die "--evidence 에 값이 없다" ;;
    --timeout) LIMIT="${2:-}"; shift 2 || die "--timeout 에 값이 없다"; [[ "$LIMIT" =~ ^[1-9][0-9]{0,5}$ ]] || die "--timeout 은 1 이상의 초다: $LIMIT" ;;
    --why) WHY="${2:-}"; shift 2 || die "--why 에 값이 없다" ;;
    --author) AUTHOR="${2:-}"; shift 2 || die "--author 에 값이 없다" ;;
    --dry-run) DRY=1; shift ;;
    *) die "모르는 인자: $1" ;;
  esac
done
PLAN_DIR="${PLAN_DIR%/}"; PLAN="$PLAN_DIR/PLAN.md"
[[ -f "$PLAN" ]] || die "계획이 없다: $PLAN"
[[ -n "$OUT" ]] || OUT="$PLAN_DIR/fan-out"
TITLE="$(yaml_get "$PLAN" title)"; SLUG="${PLAN_DIR##*/}"
COUNT="$(scv_variants_effective "$(yaml_get "$PLAN" variants)" "$(scv_variants_setting "$(settings_get SCV_VARIANTS 2>/dev/null)" "$(settings_get SCV_VARIANT_COUNT 2>/dev/null)")")"
(( COUNT >= 2 )) || die "이 계획은 여러 시안이 아니다 — 설정 SCV_VARIANTS=on(variants.sh on) 이거나 PLAN.md 머리에 variants: 2 이상을 적는다"

if [[ "$MODE" == board ]]; then
  [[ -d "$ARG" ]] || die "시안 폴더들이 있는 폴더가 없다: $ARG"
  [[ -n "$CHECK" ]] || CHECK="$(attachment_scope_read_test_command "$PLAN_DIR/TESTS.md" 2>/dev/null || true)"
  [[ -n "${CHECK//[[:space:]]/}" ]] || die "확인 명령이 없다 — $PLAN_DIR/TESTS.md 의 '## How to run' 또는 --check"
  ROWS=""
  while IFS=$'\x1f' read -r name _branch hint; do
    dir="${ARG%/}/$name"; ev=""; cost=""; img=""
    if [[ -d "$dir" ]]; then
      out="$(run_check "$dir" "$CHECK" "$LIMIT")"; rc=$?
      [[ $rc -eq 124 ]] && out="확인이 한도 ${LIMIT}초를 넘음"
      [[ -f "$dir/$EVID" ]] && ev="$(head -n 20 "$dir/$EVID")"
      [[ -f "$dir/cost.txt" ]] && cost="$(head -n 1 "$dir/cost.txt")"
      for ext in png jpg jpeg gif webp svg; do
        [[ -f "$dir/${EVID%.*}.$ext" ]] && { img="${EVID%.*}.$ext"; break; }
      done
    else
      out="시안 폴더가 없다"; rc=127
    fi
    ROWS+="${ROWS:+$'\n'}$(scv_fanout_row "$name" "$hint" "$rc" "$out" "$ev" "$cost" "$img")"
  done <<< "$(scv_fanout_names "$SLUG" "$COUNT" "$(yaml_get_list "$PLAN" variant_hints)")"
  LIVE="$(scv_fanout_filter pass "$ROWS")"
  mkdir -p "$OUT" || exit 1
  printf '%s\n' "$ROWS" > "$OUT/fan-out.rows" || exit 1
  scv_fanout_board "$TITLE" "$(embed_images "$ARG" "$LIVE")" "$COUNT" > "$OUT/board.html" || exit 1
  echo "BOARD: $OUT/board.html"
  scv_fanout_lines "$(scv_fanout_verdicts "$ROWS" "")"; echo
  [[ -n "$LIVE" ]] || exit 3
  exit 0
fi

[[ -f "$OUT/fan-out.rows" ]] || die "확인 결과가 없다 — 먼저 fan-out.sh board 를 돌린다: $OUT/fan-out.rows"
[[ -e "$OUT/record.txt" ]] && die "이미 골랐다 — 버린 기록이 있다: $OUT/record.txt"
ROWS="$(cat "$OUT/fan-out.rows")"
VERDICTS="$(scv_fanout_verdicts "$ROWS" "$ARG")" \
  || die "고를 수 없는 시안: $ARG — LIVE 줄의 이름이나 none 만 고른다"$'\n'"$(scv_fanout_lines "$(scv_fanout_verdicts "$ROWS" "")")"
{ IFS= read -r D_TITLE; IFS= read -r D_VERDICT; IFS= read -r D_WHY; } <<< "$(scv_fanout_decision "$TITLE" "$VERDICTS" "$WHY")"
SCV_ROOT="${PLAN_DIR%/*}"; SCV_ROOT="${SCV_ROOT%/*}"; DEC="$SCV_ROOT/DECISIONS.md"
ARGS=(--title "$D_TITLE" --key "$SLUG-pick" --verdict "$D_VERDICT" --why "$D_WHY" --refs "$PLAN_DIR/PLAN.md · $OUT/board.html")
DISCARDED="$(scv_fanout_discarded "$VERDICTS")"
[[ -n "$DISCARDED" ]] && ARGS+=(--discarded "$DISCARDED")
[[ -n "$AUTHOR" ]] && ARGS+=(--author "$AUTHOR")
if [[ $DRY -eq 1 ]]; then
  ENTRY="$(SCV_DIR="$SCV_ROOT" "$BASH" "$SCRIPT_DIR/decisions-append.sh" "${ARGS[@]}" --dry-run)" || exit 1
else
  BEFORE="$(wc -c 2>/dev/null < "$DEC" | tr -d '[:space:]')"
  SCV_DIR="$SCV_ROOT" "$BASH" "$SCRIPT_DIR/decisions-append.sh" "${ARGS[@]}" > /dev/null \
    || { echo "✖ fan-out: 결정 기록을 쓰지 못했다 — 아무 시안도 버리지 않는다" >&2; exit 1; }
  ENTRY="$(tail -c "+$(( ${BEFORE:-0} + 1 ))" "$DEC")"
fi
RECORD="$(scv_fanout_lines "$VERDICTS")"$'\n'"=== decision record ($DEC) ==="$'\n'"$ENTRY"
[[ $DRY -eq 1 ]] || { printf '%s\n' "$RECORD" > "$OUT/record.txt" || exit 1; }
printf '%s\n' "$RECORD"
