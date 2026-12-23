#!/usr/bin/env bash
# step-report.sh — 구현 중인 계획이 있고 호스트에 단계 보고 도구가 있으면, 매 턴 훅에 실을 안내 한 줄을 낸다.
#
#   step-report.sh line [<scv 폴더>]    (기본 scv)
#
# 입력: 호스트 프로필 SCV_STEP_TOOL(래퍼가 준다), <scv>/promote/*/PLAN.md 의 status. 판단은 lib/step-report.sh 의 순수함수가 하고
# 여기는 읽기와 출력만 한다. 도구가 없거나 구현 중인 계획이 없으면 아무것도 내지 않는다. 어떤 실패도 exit 0.
#
#   step-report.sh gone --session <id> --transcript <기록 파일> [--kind human|auto]
#
# 켜 둔 대시보드가 이 세션에서 빠졌으면(앱이 도중에 내렸거나 비운 뒤 목록에 없음) 되살리는 법 한 줄을 낸다 — 한 번 빠질 때 한 번,
# 자동 턴에 알렸으면 사람 턴에 한 번 더. 켜짐은 SCV_STEP_TOOL_ON_FILE · SCV_STEP_TOOL_ON_MARK 와 프로젝트의 같은 이름 설정으로,
# 빠짐은 대화 기록의 도구 목록 변화 줄로 본다(지난번에 본 곳 다음만). 판단은 lib/dash-dropped.sh 의 순수함수가 한다.
set -u
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" 2>/dev/null && pwd )" || exit 0
# shellcheck source=lib/step-report.sh
source "$SCRIPT_DIR/lib/step-report.sh" 2>/dev/null || exit 0
# shellcheck source=lib/host-profile.sh
source "$SCRIPT_DIR/lib/host-profile.sh" 2>/dev/null || exit 0

case "${1:-}" in
  line)
    TOOL="${SCV_STEP_TOOL:-}"
    [[ -n "$TOOL" ]] || exit 0
    SCV_DIR="${2:-scv}"
    rows=""
    for plan in "$SCV_DIR"/promote/*/PLAN.md; do
      [[ -f "$plan" ]] || continue
      status="$(awk '/^---/{n++; next} n==1 && /^status:/{sub(/^status:[ \t]*/, ""); print; exit}' "$plan" 2>/dev/null)"
      rows="$rows$(basename "$(dirname "$plan")")"$'\t'"$status"$'\n'
    done
    out="$(scv_step_line "$TOOL" "$(scv_step_active_plan "$rows")" "$(scv_step_active_count "$rows")")"
    [[ -n "$out" ]] && printf '%s\n' "$out"
    ;;
  gone)
    shift
    session=""; transcript=""; kind="human"
    while (( $# > 1 )); do
      case "$1" in
        --session) session="$2" ;;
        --transcript) transcript="$2" ;;
        --kind) kind="$2" ;;
      esac
      shift 2
    done
    TOOL="${SCV_STEP_TOOL:-}"; MARK="${SCV_STEP_TOOL_ON_MARK:-}"; ONF="${SCV_STEP_TOOL_ON_FILE:-}"
    [[ -n "$TOOL" && -n "$MARK" && -n "$ONF" && -n "$session" && -f "$transcript" ]] || exit 0
    # shellcheck source=lib/dash-dropped.sh
    source "$SCRIPT_DIR/lib/dash-dropped.sh" 2>/dev/null || exit 0
    user="$(head -c 262144 "${ONF/#\~/$HOME}" 2>/dev/null)"
    shared=""; own=""
    { IFS= read -r shared; IFS= read -r own; } <<< "$(scv_dash_project_files "$ONF")"
    [[ -n "$shared" && -f "$shared" ]] && shared="$(head -c 262144 "$shared" 2>/dev/null)" || shared=""
    [[ -n "$own" && -f "$own" ]] && own="$(head -c 262144 "$own" 2>/dev/null)" || own=""
    [[ "$(scv_dash_on "$MARK" "$user" "$shared" "$own")" == on ]] || exit 0
    # shellcheck source=lib/model-prompting.sh
    source "$SCRIPT_DIR/lib/model-prompting.sh" 2>/dev/null || exit 0
    key="$(scv_mp_session_key "$session")"
    [[ -n "$key" ]] || exit 0
    dir="$(scv_mp_turn_dir "${SCV_JOURNAL_DIR:-scv/journal}" "$key")"
    memo="$dir/.dash-gone"
    # 세션 자리는 첫 사람 턴이 만든다 — 여기서 만들면 '사람 메시지를 받은 세션' 판정이 흐려진다.
    [[ -d "$dir" && ! -L "$dir" && ! -L "$memo" ]] || exit 0
    last=""; state=""; told=""
    [[ -f "$memo" ]] && IFS=$'\t' read -r last state told < "$memo"
    size="$(wc -c < "$transcript" 2>/dev/null | tr -d '[:space:]')"
    [[ "$size" =~ ^[0-9]+$ ]] || exit 0
    IFS=$'\t' read -r from state <<< "$(scv_dash_from "$size" "$last" "$state" "${SCV_DASH_READ_MAX:-16777216}")"
    marks=""
    if (( size > from )); then
      marks="$(scv_dash_marks "$(tail -c "+$((from + 1))" "$transcript" 2>/dev/null | head -c "$((size - from))" \
        | LC_ALL=C grep -F -- '"deferred_tools_delta"' | tail -n 200)" "$TOOL")"
    fi
    state="$(scv_dash_state "$marks" "$state")"
    before="$(scv_dash_told_before "$marks" "$told")"
    after="$(scv_dash_told_after "$state" "$before" "$kind")"
    # 적지 못하면 알리지 않는다 — 되풀이를 막을 수 없다.
    { printf '%s\t%s\t%s\n' "$size" "$state" "$after" > "$memo"; } 2>/dev/null || exit 0
    out="$(scv_dash_line "$state" "$before" "$after" "/reload-plugins")"
    [[ -n "$out" ]] && printf '%s\n' "$out"
    ;;
  *) echo "usage: step-report.sh line [<scv dir>] | gone --session <id> --transcript <file> [--kind human|auto]" >&2 ;;
esac
exit 0
