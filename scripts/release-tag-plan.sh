#!/usr/bin/env bash
# release-tag-plan.sh — 릴리스 버튼의 판단: 판 번호 파일에 적힌 번호로 낼 태그를 정하거나 거절한다.
#
#   release-tag-plan.sh [--version-file FILE] [--tags-file FILE]
#
#   --version-file  판 번호 파일 (기본: 지금 폴더의 VERSION)
#   --tags-file     이미 있는 태그 목록 — 줄마다 태그 이름 하나. 없으면 git ls-remote --tags origin 으로 읽는다
#
# 출력(한 줄):
#   tag v1.2.3                       낼 태그                      (끝 코드 0)
#   refuse already-released v1.2.3   이미 나간 번호 — 내지 않는다   (끝 코드 1)
#   refuse version-unreadable        판 번호를 읽지 못함            (끝 코드 1)
# 끝 코드 2: 잘못된 인자, 또는 태그 목록을 읽지 못함 — 사실을 모르면 판단하지 않는다.
#
# 판단은 순수 함수 release_tag_plan 이 하고, 읽기(판 번호 파일 · 태그 목록)는 아래 입구가 한다.
# 다른 스크립트나 시험이 source 하면 함수만 내놓는다.
set -uo pipefail

# @pure
# 역할: 판 번호와 이미 있는 태그 목록으로 낼 태그를 정하거나 거절한다 — 이미 나간 번호 · 읽을 수 없는 번호는 내지 않는다
# 종류: 판정/release
# 예: 1.2.3 $'v1.2.1\nv1.2.2' → "tag v1.2.3"
# 예: 1.2.3 '' → "tag v1.2.3"
# 예: 1.2.3 $'v1.2.2\nv1.2.3' → "refuse already-released v1.2.3" [1]
# 예: '' v1.2.3 → "refuse version-unreadable" [1]
# 예: 1.2 '' → "refuse version-unreadable" [1]
# 예: 1.2.3-host.2 v1.2.3-host.1 → "tag v1.2.3-host.2"
# <판 번호 글> <있는 태그들 — 줄마다 하나> → "tag v<번호>" | "refuse <이유>"(종료 코드 1). 번호 앞뒤의 공백 · 줄바꿈은 뺀다.
release_tag_plan() {
  local version="${1:-}" tags="${2:-}" t re='^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z]+(\.[0-9A-Za-z]+)*)?$'
  version="${version#"${version%%[![:space:]]*}"}"
  version="${version%"${version##*[![:space:]]}"}"
  [[ "$version" =~ $re ]] || { printf 'refuse version-unreadable\n'; return 1; }
  while IFS= read -r t; do
    t="${t//[[:space:]]/}"
    [[ "$t" == "v$version" ]] && { printf 'refuse already-released v%s\n' "$version"; return 1; }
  done <<< "$tags"
  printf 'tag v%s\n' "$version"
}

[[ "${BASH_SOURCE[0]}" == "$0" ]] || return 0

VERSION_FILE="VERSION"; TAGS_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --version-file|--tags-file)
      [[ $# -ge 2 ]] || { echo "release-tag-plan.sh: $1 needs a file" >&2; exit 2; }
      if [[ "$1" == --version-file ]]; then VERSION_FILE="$2"; else TAGS_FILE="$2"; fi
      shift 2 ;;
    -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "release-tag-plan.sh: unknown argument: $1" >&2; exit 2 ;;
  esac
done

# 입구: 두 사실을 읽는다. 판 번호 파일이 없으면 빈 글로 넘긴다 — "읽지 못함"은 순수 단계가 판정한다.
VERSION_TEXT=""
[[ -f "$VERSION_FILE" ]] && VERSION_TEXT="$(cat "$VERSION_FILE" 2>/dev/null)"
if [[ -n "$TAGS_FILE" ]]; then
  [[ -f "$TAGS_FILE" ]] || { echo "release-tag-plan.sh: cannot read the tag list: $TAGS_FILE" >&2; exit 2; }
  TAGS="$(cat "$TAGS_FILE")"
else
  REFS="$(git ls-remote --tags origin 2>/dev/null)" || { echo "release-tag-plan.sh: cannot read the remote's tags (git ls-remote --tags origin)" >&2; exit 2; }
  TAGS="$(printf '%s\n' "$REFS" | sed -n 's#^.*refs/tags/##p' | sed 's/\^{}$//')"
fi

release_tag_plan "$VERSION_TEXT" "$TAGS"
