#!/usr/bin/env bash
# power.sh — 이 프로젝트에서 SCV 를 켜고 끈다(기본 켬). 끄면 SCV 가 저절로 하는 일 — 규칙 글 · 검사 · 기록 — 이 모두 쉰다.
#
#   power.sh                          지금 값을 본다
#   power.sh off | on                 값을 바꾼다 — 다음 메시지부터 적용된다(지금 턴은 하던 대로 끝난다)
#   … --project-dir <폴더>            그 폴더가 든 프로젝트의 값(없으면 지금 폴더) — 앞에 두어도 뒤에 두어도 된다
#   power.sh back --session <세션>    훅만 부른다 — 다시 켠 뒤 그 세션의 첫 말에서, 꺼져 있던 동안의 일을 따지지 않게 앞 턴의 표시를 지운다
#
# 답(보기 · off · on 모두 같은 두 줄, 바꾼 뒤의 값):
#   SCV: on | off
#   SCV_FILE: <전체 경로>             이 파일이 있으면 꺼짐, 없으면 켜짐. 자리와 까닭은 lib/power.sh 머리말
# 이 프로젝트에서만, 이 컴퓨터에서만 꺼진다. 사람이 직접 부른 SCV 명령은 꺼져 있어도 돈다(꺼져 있다고 한 줄로 알린다).
# Exit: 0 했다 · 1 하지 못했다(값은 그대로, 이유 한 줄은 표준오류) · 2 모르는 인자
set -uo pipefail
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
# shellcheck source=lib/power.sh
source "$SCRIPT_DIR/lib/power.sh" || exit 1

# @effect usage
# 이유: 사용법을 표준오류에 내고 끝낸다(끝 값 2)
usage() { echo "usage: power.sh [on|off] [--project-dir <폴더>]" >&2; exit 2; }

CMD=""; DIR="."; SESSION=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    on|off|back) [[ -z "$CMD" ]] || usage; CMD="$1"; shift ;;
    --project-dir) [[ -n "${2:-}" ]] || usage; DIR="$2"; shift 2 ;;
    --session) SESSION="${2:-}"; shift; [[ $# -eq 0 ]] || shift ;;
    *) usage ;;
  esac
done
[[ "$SESSION" =~ ^[A-Za-z0-9_-][A-Za-z0-9._-]*$ ]] || SESSION=""   # 파일 이름이 되는 값이다 — 경로가 섞인 것은 쓰지 않는다

# @effect project_root
# 이유: 폴더에서 위로 올라가며 scv/ 가 든 폴더를 찾는다 — 훅과 같은 규칙이다(저장소의 맨 위나 / 에서 멈춘다)
project_root() {
  local at
  at="$(cd "$1" 2>/dev/null && pwd)" || return 1
  while [[ ! -d "$at/scv" ]]; do
    [[ -n "$at" && "$at" != "/" && ! -e "$at/.git" ]] || return 1
    at="${at%/*}"
  done
  printf '%s' "$at"
}

# @effect value
# 이유: 스위치 파일이 있는지 보고 지금 값 두 줄을 낸다
value() {
  if [[ -e "$FILE" ]]; then echo "SCV: off"; else echo "SCV: on"; fi
  echo "SCV_FILE: $FILE"
}

# @effect forget
# 이유: 다시 켜진 뒤 이 세션의 첫 말이다 — 앞 턴의 번호 · 사진 · 맡겨 둔 답을 지워 꺼져 있던 동안 바뀐 파일을 이 턴의 것으로 세지 않게 하고, 실었다는 표시를 지워 규칙을 전문으로 다시 싣게 하고, 도는 에이전트의 바탕을 지금 모습으로 새로 찍는다(뒤에서). 꺼짐 표시는 맨 뒤에 지운다
forget() {
  local dir=""
  dir="$(bash "$SCRIPT_DIR/model-prompting.sh" session ${SESSION:+--session "$SESSION"} 2>/dev/null | sed -n 's/^TURN_DIR: //p' | head -n 1)"
  [[ -n "$dir" ]] || dir="${SCV_JOURNAL_DIR:-scv/journal}"
  bash "$SCRIPT_DIR/help-state.sh" reset --turn-dir "$dir" >/dev/null 2>&1 < /dev/null || true
  if [[ -d "$dir" && ! -L "$dir" ]]; then
    [[ -L "$dir/.turn-plan" ]] || rm -rf "$dir/.turn-plan" 2>/dev/null || true
    rm -f "$dir/.help-rec-answer" "$dir/.help-rec-choices" 2>/dev/null || true
  fi
  [[ -z "$SESSION" ]] || { bash "$SCRIPT_DIR/record.sh" renew --session "$SESSION" >/dev/null 2>&1 < /dev/null & }
  rm -f "$FILE@${SESSION:--}" 2>/dev/null || true
}

ROOT="$(project_root "$DIR")" || { echo "power.sh: SCV 를 쓰는 프로젝트가 아니다 — $DIR" >&2; exit 1; }
scv_power_place "$ROOT"
FILE="$SCV_POWER_DIR/$(scv_power_key "$SCV_POWER_TOP" "$ROOT/scv")"
RC=0
case "$CMD" in
  off)
    { mkdir -p "$SCV_POWER_DIR" && date +%s > "$FILE"; } 2>/dev/null || true
    [[ -e "$FILE" ]] || { echo "power.sh: 끄지 못했다 — 쓸 수 없는 자리다: $FILE" >&2; RC=1; }
    ;;
  on)
    rm -f "$FILE" 2>/dev/null || true
    [[ ! -e "$FILE" ]] || { echo "power.sh: 켜지 못했다 — 지울 수 없는 파일이다: $FILE" >&2; RC=1; }
    scv_power_sweep
    ;;
  back)
    cd "$ROOT" || exit 1
    forget; scv_power_sweep
    exit 0
    ;;
esac
value
exit "$RC"
