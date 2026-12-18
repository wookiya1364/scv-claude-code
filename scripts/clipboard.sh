#!/usr/bin/env bash
# clipboard.sh — 글 · 이미지 · 영상 여러 개를 macOS 클립보드에 한 번에 올린다(NSPasteboard writeObjects, JXA).
# 사람이 앱의 입력창에서 우클릭 붙여넣기(또는 ⌘V)로 한 번에 붙일 때용 — 에이전트의 백그라운드 조작은
# 클립보드 붙여넣기가 막히니, 에이전트는 글을 app_type 으로, 파일을 첨부 단추나 폴더로 넣는다. 계획 20261218-wookiya1364-agent-screen-control-clipboard.
#
#   clipboard.sh [--text <글>] [<파일>…]     인자 순서대로 한 번에 올린다(이전 클립보드 내용은 지워진다)
#   clipboard.sh --print [--text <글>] [<파일>…]   올리지 않고 만들 JXA 글만 보인다
#
# 판단과 글은 lib/clipboard.sh 의 순수 함수, 여기는 파일 확인 · OS 확인 · osascript 실행만 한다.
# 출력: CLIPBOARD: <항목 수> items
# Exit: 0 올림 · 1 없는 파일 · 올리기 실패 · 2 macOS 가 아님 · 잘못된 인자
set -uo pipefail
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
# shellcheck source=lib/clipboard.sh
source "$SCRIPT_DIR/lib/clipboard.sh" || exit 1

# @effect clip_abs
# 이유: 지금 작업 폴더를 읽어 상대 경로를 절대 경로로 바꾼다
clip_abs() {
  case "$1" in /*) printf '%s' "$1" ;; *) printf '%s/%s' "$PWD" "$1" ;; esac
}

PRINT=0
[[ "${1:-}" == "--print" ]] && { PRINT=1; shift; }
[[ $# -gt 0 ]] || { echo "clipboard.sh: 올릴 것이 없다 — --text <글> 또는 파일 경로를 준다" >&2; exit 2; }
ARGS=()
while [[ $# -gt 0 ]]; do
  if [[ "$1" == "--text" ]]; then
    [[ $# -ge 2 ]] || { echo "clipboard.sh: --text 뒤에 글이 없다" >&2; exit 2; }
    ARGS+=("--text" "$2"); shift 2
  else
    [[ -f "$1" ]] || { echo "clipboard.sh: 파일이 없다 — $1" >&2; exit 1; }
    ARGS+=("$(clip_abs "$1")"); shift
  fi
done
ROWS="$(scv_clip_items "${ARGS[@]}")"
JXA="$(scv_clip_jxa "$ROWS")"
if [[ "$PRINT" == 1 ]]; then printf '%s\n' "$JXA"; exit 0; fi
[[ "$(uname -s)" == "Darwin" ]] || { echo "clipboard.sh: macOS 전용 — 이 OS 에서는 올리지 않는다" >&2; exit 2; }
OUT="$(osascript -l JavaScript -e "$JXA" 2>&1)" || { echo "clipboard.sh: 올리기 실패 — $OUT" >&2; exit 1; }
[[ "$OUT" == "ok" ]] || { echo "clipboard.sh: 올리기 실패 — $OUT" >&2; exit 1; }
printf 'CLIPBOARD: %s items\n' "$(grep -c . <<<"$ROWS")"
exit 0
