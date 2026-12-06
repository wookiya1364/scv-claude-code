#!/usr/bin/env bash
# pr-precheck.sh — PR 을 만들기 전에 저장소가 정한 검사 명령을 돌린다.
#
# 저장소 설정(scv/scv_settings.json)의 SCV_PR_PRECHECK 에 명령을 적은 저장소에서만 돈다. 적지 않은 저장소에서는
# 아무 글도 내지 않고 종료 코드 0 으로 끝난다. PR 도구(pr-helper.sh)가 커밋 전에 부르고, 릴리스 전 빠른 검사의
# 명령 목록에도 넣을 수 있다 — 어느 길로 PR 을 올려도 같은 검사가 한 번은 돈다.
#
# 하는 일:
#   - 시작할 때 한 줄: 지난번에 걸린 초와 명령.
#   - 통과하면 한 줄. 명령의 출력은 보이지 않는다.
#   - 실패하면 실패한 시험 이름과 실패 줄 몇 줄, 전체 기록의 경로, 한 줄 요약을 오류 출력에 내고 종료 코드 1.
#   - 같은 내용(작업 폴더의 지문과 명령이 같음)으로 이미 통과했으면 다시 돌지 않고 한 줄만 낸다.
#
# 통과 기록은 저장소의 git 폴더 안 scv-pr-precheck 파일 한 줄이다 — 커밋되지 않고 작업 폴더마다 따로다.
# 검사 명령은 설정 파일에서 올린 다른 설정 키를 물려받지 않는다(시험이 저장소 설정에 흔들리지 않게).
#
# 파이프라인: 설정 읽기 → precheck_tree_key → scv_precheck_decide → scv_precheck_start_line → precheck_run
#             → scv_precheck_pass_line | scv_precheck_fail_summary → precheck_stamp_write
#   (scv_ 로 시작하는 넷은 lib/pr-precheck.sh 의 판단 · 글 만들기다. 여기는 읽기 · 돌리기 · 쓰기만 한다.)
#
# 쓰는 법: bash core/scripts/pr-precheck.sh        (인자 없음. 저장소 맨 위 폴더에서)
# 끝 값: 0 통과 · 건너뜀 · 다시 씀 / 1 검사 실패
# 맥(bash 3.2) · 리눅스 공통.
set -uo pipefail

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
# shellcheck source=lib/env.sh
source "$SCRIPT_DIR/lib/env.sh"
# shellcheck source=lib/pr-precheck.sh
source "$SCRIPT_DIR/lib/pr-precheck.sh"

PRECHECK_FAIL_LINES=8

# @effect precheck_tree_key
# 이유: git 으로 지금 작업 폴더 내용(커밋 안 된 것 · 새 파일 포함, 무시 목록 제외)의 지문을 뜬다 — 임시 색인을 만들었다 지운다
precheck_tree_key() {
  local gd idx key=""
  gd="$(git rev-parse --absolute-git-dir 2>/dev/null)" || return 0
  idx="$(mktemp "${TMPDIR:-/tmp}/scv-precheck-idx.XXXXXX" 2>/dev/null)" || return 0
  if [[ -f "$gd/index" ]]; then cp "$gd/index" "$idx" 2>/dev/null || rm -f "$idx"; else rm -f "$idx"; fi
  key="$(GIT_INDEX_FILE="$idx" git add -A :/ >/dev/null 2>&1 && GIT_INDEX_FILE="$idx" git write-tree 2>/dev/null)" || key=""
  rm -f "$idx" "$idx.lock"
  printf '%s' "$key"
}

# @effect precheck_stamp_file
# 이유: git 에 물어 통과 기록 파일의 경로를 낸다 — git 저장소가 아니면 빈 글
precheck_stamp_file() {
  local gd
  gd="$(git rev-parse --absolute-git-dir 2>/dev/null)" || return 0
  printf '%s/scv-pr-precheck' "$gd"
}

# @effect precheck_run
# 이유: 검사 명령을 돌려 출력을 기록 파일에 담고 걸린 초를 PRECHECK_SECS 에 적는다 — 설정 파일에서 올린 키는 명령에 넘기지 않는다
precheck_run() {
  local cmd="$1" log="$2" t0 rc=0 a
  local -a un=()
  while IFS= read -r a; do [[ -z "$a" ]] || un+=("$a"); done < <(env_settings_unset_args)
  t0="$(date +%s)"
  env ${un[@]+"${un[@]}"} bash -c "$cmd" < /dev/null > "$log" 2>&1 || rc=$?
  PRECHECK_SECS=$(( $(date +%s) - t0 ))
  return "$rc"
}

# @effect precheck_stamp_write
# 이유: 통과한 지문 · 걸린 초 · 명령을 통과 기록 파일에 한 줄로 적는다
precheck_stamp_write() {
  local file="$1" key="$2" secs="$3" cmd="$4"
  [[ -n "$file" && -n "$key" ]] || return 0
  printf '%s\t%s\t%s\n' "$key" "$secs" "$cmd" > "$file" 2>/dev/null || true
}

# @effect precheck_main
# 이유: 설정과 통과 기록을 읽고, 검사 명령을 돌리고, 결과 줄을 내고, 통과 기록을 쓴다
precheck_main() {
  env_load 2>/dev/null || true
  local cmd="${SCV_PR_PRECHECK:-}" lang="${SCV_LANG:-}" key stamp_file stamp="" verdict log rest secs
  [[ "$(scv_precheck_decide "$cmd" "" "")" != skip ]] || return 0

  key="$(precheck_tree_key)"
  stamp_file="$(precheck_stamp_file)"
  [[ -z "$stamp_file" || ! -f "$stamp_file" ]] || IFS= read -r stamp < "$stamp_file" || true
  verdict="$(scv_precheck_decide "$cmd" "$key" "$stamp")"

  if [[ "$verdict" == reuse ]]; then
    rest="${stamp#*$'\t'}"; secs="${rest%%$'\t'*}"
    scv_precheck_pass_line "$lang" "$secs" reused; printf '\n'
    return 0
  fi

  scv_precheck_start_line "$lang" "$cmd" "$stamp"; printf '\n'
  log="$(mktemp "${TMPDIR:-/tmp}/scv-precheck-log.XXXXXX")" || { echo "pr-precheck: cannot create a log file" >&2; return 1; }
  PRECHECK_SECS=0
  if precheck_run "$cmd" "$log"; then
    rm -f "$log"
    # 검사가 만든 파일까지 든 지금 내용으로 지문을 다시 뜬다 — 다음에 부르는 쪽이 보는 내용이 이것이다.
    precheck_stamp_write "$stamp_file" "$(precheck_tree_key)" "$PRECHECK_SECS" "$cmd"
    scv_precheck_pass_line "$lang" "$PRECHECK_SECS"; printf '\n'
    return 0
  fi
  {
    case "$lang" in korean|ko) printf '전체 기록: %s\n' "$log" ;; *) printf 'full log: %s\n' "$log" ;; esac
    scv_precheck_fail_summary "$lang" "$PRECHECK_FAIL_LINES" < "$log"
  } >&2
  return 1
}

precheck_main "$@"
