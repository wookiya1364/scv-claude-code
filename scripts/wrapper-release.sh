#!/usr/bin/env bash
# wrapper-release.sh — 본체 릴리스를 실은 래퍼가 스스로 릴리스할 때의 두 판단: 래퍼의 판 번호와 릴리스 글.
#
#   wrapper-release.sh version <본체 번호> [<덧붙임>] [--tags-file FILE]
#   wrapper-release.sh notes <본체 번호> <래퍼 번호> [--notes-file FILE]
#
#   version  래퍼의 판 번호를 한 줄로 낸다. 덧붙임이 없으면 본체 번호 그대로, 있으면 <본체>-<덧붙임>.<N>
#            (N = 이미 있는 v<본체>-<덧붙임>.<n> 태그의 가장 큰 n + 1, 없으면 1).
#            --tags-file 은 이미 있는 태그 목록(줄마다 하나). 없으면 git ls-remote --tags origin 으로 읽는다.
#   notes    래퍼의 릴리스 글을 낸다. 본체 릴리스 글은 --notes-file 이나 표준 입력으로 받는다.
#
# 끝 코드: 0 · 1 번호를 읽을 수 없다(아무것도 내지 않는다) · 2 잘못된 인자, 또는 태그 목록 · 글 파일을 읽지 못함
#
# 덧붙임은 인자다 — 본체는 어느 래퍼가 부르는지 모른다. 판단은 순수 함수 둘이 하고, 읽기는 아래 입구가 한다.
# 다른 스크립트나 시험이 source 하면 함수만 내놓는다.
set -uo pipefail

# @pure
# 역할: 본체 판 번호에서 래퍼의 판 번호를 정한다 — 덧붙임이 없으면 본체 번호 그대로, 있으면 <본체>-<덧붙임>.<다음 차례>
# 종류: 변환/release
# 예: 1.2.3 '' '' → "1.2.3"
# 예: 1.2.3 host '' → "1.2.3-host.1"
# 예: 1.2.3 host $'v1.2.3-host.1\nv1.2.2-host.5' → "1.2.3-host.2"
# 예: 1.2.3 host $'v1.2.3-host.9\nv1.2.3-host.10' → "1.2.3-host.11"
# 예: 1.2 host '' → [1]
# <본체 번호> <덧붙임> <있는 태그들 — 줄마다 하나> → 래퍼 번호. 본체 번호 · 덧붙임을 읽을 수 없으면 아무것도 내지 않고 종료 코드 1.
wrapper_version_of() {
  local core="${1:-}" suffix="${2:-}" tags="${3:-}" t rest max=0
  local re='^[0-9]+\.[0-9]+\.[0-9]+$' sre='^[0-9A-Za-z]+$' nre='^[0-9]+$'
  [[ "$core" =~ $re ]] || return 1
  [[ -z "$suffix" ]] && { printf '%s\n' "$core"; return 0; }
  [[ "$suffix" =~ $sre ]] || return 1
  while IFS= read -r t; do
    t="${t//[[:space:]]/}"
    [[ "$t" == "v${core}-${suffix}."* ]] || continue
    rest="${t#"v${core}-${suffix}."}"
    [[ "$rest" =~ $nre ]] || continue
    (( 10#$rest > max )) && max=$((10#$rest))
  done <<< "$tags"
  printf '%s-%s.%s\n' "$core" "$suffix" "$((max + 1))"
}

# @pure
# 역할: 본체 릴리스 글(표준 입력)로 래퍼 릴리스 글을 만든다 — 제목, "Core <번호> 을 싣습니다." 한 문장, 본체 글이 있으면 빈 줄 뒤에 그 본문 그대로
# 종류: 조립/release
# 예: 1.2.3 1.2.3-host.1 <<< "" → $'# 1.2.3-host.1\n\nCore 1.2.3 을 싣습니다.'
# 예: 1.2.3 1.2.3 <<< $'## 바뀐 것\n- 하나' → $'# 1.2.3\n\nCore 1.2.3 을 싣습니다.\n\n## 바뀐 것\n- 하나'
# 예: '' 1.2.3 <<< "x" → [1]
# <본체 번호> <래퍼 번호> + 표준 입력(본체 글) → 래퍼 글. 본체 글이 비었거나 공백뿐이면 제목과 한 문장만 낸다(지어내지 않는다).
wrapper_notes_of() {
  local core="${1:-}" wrapper="${2:-}" line body="" seen=""
  [[ -n "$core" && -n "$wrapper" ]] || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    body+="$line"$'\n'
    [[ -n "${line//[[:space:]]/}" ]] && seen=1
  done
  printf '# %s\n\nCore %s 을 싣습니다.\n' "$wrapper" "$core"
  [[ -n "$seen" ]] && printf '\n%s' "$body"
  return 0
}

[[ "${BASH_SOURCE[0]}" == "$0" ]] || return 0

# @effect wr_usage
# 이유: 사용법을 표준 오류에 쓰고 끝낸다
wr_usage() { sed -n '4,5p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

MODE="${1:-}"; shift || true
ARGS=(); TAGS_FILE=""; NOTES_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --tags-file|--notes-file)
      [[ $# -ge 2 ]] || { echo "wrapper-release.sh: $1 needs a file" >&2; exit 2; }
      if [[ "$1" == --tags-file ]]; then TAGS_FILE="$2"; else NOTES_FILE="$2"; fi
      shift 2 ;;
    -h|--help) wr_usage ;;
    --*) echo "wrapper-release.sh: unknown flag: $1" >&2; wr_usage ;;
    *) ARGS+=("$1"); shift ;;
  esac
done

case "$MODE" in
  version)
    [[ ${#ARGS[@]} -ge 1 && ${#ARGS[@]} -le 2 ]] || wr_usage
    SUFFIX="${ARGS[1]:-}"; TAGS=""
    # 입구: 덧붙임이 있을 때만 태그 목록이 필요하다
    if [[ -n "$SUFFIX" ]]; then
      if [[ -n "$TAGS_FILE" ]]; then
        [[ -f "$TAGS_FILE" ]] || { echo "wrapper-release.sh: cannot read the tag list: $TAGS_FILE" >&2; exit 2; }
        TAGS="$(cat "$TAGS_FILE")"
      else
        REFS="$(git ls-remote --tags origin 2>/dev/null)" || { echo "wrapper-release.sh: cannot read the remote's tags (git ls-remote --tags origin)" >&2; exit 2; }
        TAGS="$(printf '%s\n' "$REFS" | sed -n 's#^.*refs/tags/##p' | sed 's/\^{}$//')"
      fi
    fi
    wrapper_version_of "${ARGS[0]}" "$SUFFIX" "$TAGS" ;;
  notes)
    [[ ${#ARGS[@]} -eq 2 ]] || wr_usage
    if [[ -n "$NOTES_FILE" ]]; then
      [[ -f "$NOTES_FILE" ]] || { echo "wrapper-release.sh: cannot read the notes file: $NOTES_FILE" >&2; exit 2; }
      wrapper_notes_of "${ARGS[0]}" "${ARGS[1]}" < "$NOTES_FILE"
    else
      wrapper_notes_of "${ARGS[0]}" "${ARGS[1]}"
    fi ;;
  *) wr_usage ;;
esac
