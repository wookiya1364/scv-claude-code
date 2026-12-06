#!/usr/bin/env bash
# flow.sh — 검토 자료의 효과부: 흐름 자료를 읽어 그림 페이지를 쓰고, 명령을 실제로 돌려 기록하고, 기록에서 재생 화면을 쓴다.
#
#   flow.sh check  <계획 폴더|이름>                      흐름 자료(FLOW.json)의 틀린 점을 낸다
#   flow.sh page   <계획 폴더|이름> [--title T]          evidence/flow.html — 만들기 전에 보는 흐름 그림
#   flow.sh page   --flow <파일> --out <파일> [--title T] 계획 폴더가 생기기 전(윤곽 질문 전)의 흐름 그림
#   flow.sh run    <계획 폴더|이름> [--node a,b] [--mark '글=a,b']… [--label 이름] -- <명령…>
#                                                        명령을 돌려 출력 · 끝 코드 · 칸들을 TRACE.jsonl 에 적는다
#   flow.sh replay <계획 폴더|이름>                      evidence/replay.html — 만든 뒤에 보는 재생 화면
#   flow.sh state  <계획 폴더|이름>                      MARK · FLOW(ok|missing|bad) · REPLAY(ok|missing|stale) 세 줄
#
# 판정과 글 만들기는 lib/flow.sh 의 순수 함수가 하고, 여기는 읽고 돌리고 쓰기만 한다.
# 기록(TRACE.jsonl)은 이 스크립트만 쓴다 — 출력은 꾸미지 않고, 기록의 가림 필터를 거쳐 끝부분을 그대로 싣는다.
# Exit: 0 됨 · 1 자료가 틀리거나 없음 · 2 잘못된 인자 · run 은 돌린 명령의 끝 코드
# 계획 20261206-wookiya1364-review-flow-replay-gallery.
set -uo pipefail
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
# shellcheck source=lib/flow.sh
source "$SCRIPT_DIR/lib/flow.sh"
# shellcheck source=lib/plan-link.sh
declare -F scv_plan_fm_get >/dev/null 2>&1 || source "$SCRIPT_DIR/lib/plan-link.sh"

# @effect usage
# 이유: 사용법을 표준 오류에 쓰고 끝낸다
usage() { sed -n '3,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,3\}//' >&2; exit 2; }

# @effect need_jq
# 이유: jq 가 있는지 보고, 없으면 표준 오류에 알리고 끝낸다
need_jq() { command -v jq >/dev/null 2>&1 || { echo "✖ jq 가 필요하다 — 설치한 뒤 다시 돌린다" >&2; exit 1; }; }

# @effect plan_dir
# 이유: 계획 폴더를 찾는다 — 폴더 경로 그대로, 아니면 promote 폴더 아래의 이름(파일 시스템을 읽음)
plan_dir() {
  local a="${1:-}" root="${PROMOTE_DIR:-scv/promote}"
  [[ -n "$a" ]] || return 1
  if [[ -d "$a" ]]; then printf '%s' "${a%/}"; return 0; fi
  [[ -d "$root/$a" ]] && { printf '%s' "$root/$a"; return 0; }
  return 1
}

# @effect plan_title
# 이유: 계획 글의 제목을 읽는다(없으면 폴더 이름)
plan_title() {
  local d="$1" t=""
  [[ -f "$d/PLAN.md" ]] && t="$(scv_plan_fm_get "$(head -c 16384 "$d/PLAN.md")" title)"
  printf '%s' "${t:-$(basename "$d")}"
}

# @effect flow_state
# 이유: 계획 폴더의 파일들을 읽어 표시 · 흐름 그림 · 재생 화면의 상태를 낸다(파일의 시각을 견줌)
flow_state() {
  local d="$1" mark="" fl=missing rp=missing
  [[ -f "$d/PLAN.md" ]] && mark="$(scv_plan_fm_get "$(head -c 16384 "$d/PLAN.md")" review_visual)"
  if [[ -f "$d/FLOW.json" ]]; then
    if [[ -n "$(scv_flow_check "$(cat "$d/FLOW.json")")" ]]; then fl=bad
    elif [[ -f "$d/evidence/flow.html" ]]; then fl=ok; fi
  fi
  if [[ -s "$d/TRACE.jsonl" && -f "$d/evidence/replay.html" ]]; then
    if [[ "$d/TRACE.jsonl" -nt "$d/evidence/replay.html" ]]; then rp=stale; else rp=ok; fi
  fi
  printf 'MARK: %s\nFLOW: %s\nREPLAY: %s\n' "$mark" "$fl" "$rp"
}

# @effect redact
# 이유: 표준입력의 글을 기록의 가림 필터에 거친다(필터가 없으면 그대로)
redact() {
  if [[ -f "$SCRIPT_DIR/journal-append.sh" ]]; then bash "$SCRIPT_DIR/journal-append.sh" --redact-only 2>/dev/null || cat
  else cat; fi
}

cmd="${1:-}"; [[ -n "$cmd" ]] || usage; shift
need_jq

case "$cmd" in
  check)
    D="$(plan_dir "${1:-}")" || { echo "✖ 계획 폴더를 찾지 못했다: ${1:-}" >&2; exit 2; }
    [[ -f "$D/FLOW.json" ]] || { echo "✖ 흐름 자료가 없다: $D/FLOW.json" >&2; exit 1; }
    bad="$(scv_flow_check "$(cat "$D/FLOW.json")")"
    [[ -z "$bad" ]] && { echo "FLOW: ok"; exit 0; }
    printf '%s\n' "$bad" >&2; exit 1
    ;;

  page)
    D=""; flow=""; out=""; title=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --flow) flow="${2:-}"; shift 2 || usage ;;
        --out) out="${2:-}"; shift 2 || usage ;;
        --title) title="${2:-}"; shift 2 || usage ;;
        *) D="$(plan_dir "$1")" || { echo "✖ 계획 폴더를 찾지 못했다: $1" >&2; exit 2; }; shift ;;
      esac
    done
    [[ -n "$D" ]] && { flow="${flow:-$D/FLOW.json}"; out="${out:-$D/evidence/flow.html}"; }
    [[ -n "$flow" && -n "$out" ]] || usage
    [[ -f "$flow" ]] || { echo "✖ 흐름 자료가 없다: $flow" >&2; exit 1; }
    json="$(cat "$flow")"
    bad="$(scv_flow_check "$json")"
    [[ -z "$bad" ]] || { echo "✖ 흐름 자료가 틀렸다 — 고친 뒤 다시 돌린다:" >&2; printf '%s\n' "$bad" >&2; exit 1; }
    [[ -n "$title" ]] || title="$(printf '%s' "$json" | jq -r '.title // empty')"
    [[ -n "$title" || -z "$D" ]] || title="$(plan_title "$D")"
    [[ "$out" == */* ]] && { mkdir -p "${out%/*}" || exit 1; }
    scv_flow_page "${title:-흐름}" "$json" > "$out" || exit 1
    echo "FLOW_PAGE: $out"
    ;;

  run)
    D="$(plan_dir "${1:-}")" || { echo "✖ 계획 폴더를 찾지 못했다: ${1:-}" >&2; exit 2; }
    shift
    nodes=""; marks=""; label=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --node) nodes="${2:-}"; shift 2 || usage ;;
        --mark) marks+="${marks:+$'\n'}${2:-}"; shift 2 || usage ;;
        --label) label="${2:-}"; shift 2 || usage ;;
        --) shift; break ;;
        *) usage ;;
      esac
    done
    [[ $# -gt 0 ]] || usage
    [[ -n "$nodes" || -n "$marks" ]] || { echo "✖ 이 실행이 지나는 칸을 --node 나 --mark 로 알려야 한다" >&2; exit 2; }
    [[ -f "$D/FLOW.json" ]] || { echo "✖ 흐름 자료가 없다: $D/FLOW.json" >&2; exit 1; }
    json="$(cat "$D/FLOW.json")"
    known="$(printf '%s' "$json" | jq -r '.nodes[].id')"
    named="$(printf '%s\n%s\n' "$nodes" "$(printf '%s\n' "$marks" | sed 's/^.*=//')" | tr ',' '\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | grep -v '^$' | sort -u)"
    while IFS= read -r one; do
      [[ -z "$one" ]] && continue
      printf '%s\n' "$known" | grep -qxF -- "$one" || { echo "✖ 흐름 자료에 없는 칸이다: $one — 명령을 돌리지 않았다" >&2; exit 2; }
    done <<< "$named"
    tmp="$(mktemp)"; trap 'rm -f "$tmp"' EXIT
    "$@" 2>&1 | tee "$tmp"
    code="${PIPESTATUS[0]}"
    here="$(pwd -P)"; home_mark='~'
    text="$(tail -c 65536 "$tmp" | redact)"
    text="${text//$here\//}"; text="${text//$PWD\//}"; text="${text//$HOME/$home_mark}"
    shown="$*"; shown="${shown//$here\//}"; shown="${shown//$PWD\//}"; shown="${shown//$HOME/$home_mark}"
    at="$(date '+%Y-%m-%dT%H:%M:%S%z')"
    lines="$(scv_flow_events "$at" "$label" "$shown" "$text" "$code" "$nodes" "$marks")"
    [[ -n "$lines" ]] && printf '%s\n' "$lines" >> "$D/TRACE.jsonl"
    n=0; [[ -n "$lines" ]] && n="$(printf '%s\n' "$lines" | grep -c .)"
    echo "TRACE: $D/TRACE.jsonl +${n}단계 (끝 코드 $code)" >&2
    exit "$code"
    ;;

  replay)
    D="$(plan_dir "${1:-}")" || { echo "✖ 계획 폴더를 찾지 못했다: ${1:-}" >&2; exit 2; }
    [[ -f "$D/FLOW.json" ]] || { echo "✖ 흐름 자료가 없다: $D/FLOW.json" >&2; exit 1; }
    [[ -s "$D/TRACE.jsonl" ]] || { echo "✖ 기록이 없다 — 시험과 실행을 flow.sh run 으로 돌린 뒤 다시 만든다: $D/TRACE.jsonl" >&2; exit 1; }
    json="$(cat "$D/FLOW.json")"
    bad="$(scv_flow_check "$json")"
    [[ -z "$bad" ]] || { echo "✖ 흐름 자료가 틀렸다:" >&2; printf '%s\n' "$bad" >&2; exit 1; }
    trace="$(cat "$D/TRACE.jsonl")"
    out="$D/evidence/replay.html"
    mkdir -p "$D/evidence" || exit 1
    scv_flow_replay_page "$(plan_title "$D")" "$json" "$trace" > "$out" || exit 1
    left="$(scv_flow_unvisited "$json" "$trace" | tr '\n' ' ')"
    echo "REPLAY: $out"
    echo "STEPS: $(printf '%s\n' "$trace" | grep -c .)"
    echo "UNVISITED: ${left% }"
    ;;

  state)
    D="$(plan_dir "${1:-}")" || { echo "✖ 계획 폴더를 찾지 못했다: ${1:-}" >&2; exit 2; }
    flow_state "$D"
    ;;

  *) usage ;;
esac
