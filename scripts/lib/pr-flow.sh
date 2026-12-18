#!/usr/bin/env bash
# pr-flow.sh — PR 도구(pr-helper.sh)의 순수 판단 (v0.63.0+).
#
#   scv_pr_base_branch   PR 을 어느 브랜치로 열까 — 에픽 > 설정 SCV_PR_BASE > origin 기본 브랜치 > main
#   scv_pr_stray_changes 커밋 안 된 변경 중 PR 도구가 올리지 않을 것 — 있으면 PR 도구는 아무것도 하지 않고 멈춘다
#
# 읽기(git 상태 · 설정)와 쓰기(스테이징 · 커밋 · 푸시)는 pr-helper.sh 가 한다. 여기는 문자열만 다룬다.

# @pure
# 역할: PR 대상 브랜치를 정한다 — 에픽 > 설정 값 > origin 기본 브랜치 > main 순
# 종류: 고르기
# 예: '' develop main → "develop"
# 예: e1 develop main → "epic/e1"
# 예: '' '' '' → "main"
# <에픽> <SCV_PR_BASE 값> <origin 기본 브랜치> → 대상 브랜치. 설정 값의 공백 · 따옴표는 뺀다.
scv_pr_base_branch() {
  local epic="${1:-}" setting="${2:-}" head="${3:-}"
  setting="${setting//[[:space:]]/}"; setting="${setting//\"/}"; setting="${setting//\'/}"
  if [[ -n "$epic" ]]; then printf 'epic/%s' "$epic"
  elif [[ -n "$setting" ]]; then printf '%s' "$setting"
  elif [[ -n "$head" ]]; then printf '%s' "$head"
  else printf 'main'
  fi
}

# @pure
# 역할: git 상태 기록에서 허용 경로 밖의 변경 경로만 줄마다 하나 낸다(끝이 / 인 허용 경로는 폴더)
# 종류: 고르기
# 예: $' M scv/a.md\n M src/x.sh' $'scv/' → "src/x.sh"
# <상태 기록> <허용 경로들 — 줄마다 하나, 끝이 / 면 폴더> → 허용 밖 경로, 줄마다 하나.
# 상태 기록은 `git -c core.quotepath=off status --porcelain -z` 의 NUL 을 줄바꿈으로 바꾼 것이다 — 경로가 그대로 온다
# (따옴표 · 8진수 이스케이프 없음 — 한글 폴더도, 이름 안의 " -> " 도 그대로). 이름 바뀜 · 복사(R/C)는 다음 줄이 원래
# 경로라 두 쪽을 모두 본다 — 코드를 SCV 폴더로 옮긴 변경은 지워지는 쪽이 밖이다. 경로 안의 줄바꿈은 지원하지 않는다.
scv_pr_stray_changes() {
  local records="${1:-}" allowed="${2:-}" line path xy orig_next=0 a ok
  while IFS= read -r line || [[ -n "$line" ]]; do
    if (( orig_next )); then
      path="$line"; orig_next=0
    else
      [[ ${#line} -gt 3 ]] || continue
      xy="${line:0:2}"; path="${line:3}"
      [[ "$xy" == *[RC]* ]] && orig_next=1
    fi
    [[ -n "$path" ]] || continue
    ok=0
    while IFS= read -r a || [[ -n "$a" ]]; do
      [[ -n "$a" ]] || continue
      if [[ "$a" == */ ]]; then
        [[ "$path" == "$a"* || "$path/" == "$a" ]] && ok=1
      else
        [[ "$path" == "$a" ]] && ok=1
      fi
      (( ok )) && break
    done <<< "$allowed"
    (( ok )) || printf '%s\n' "$path"
  done <<< "$records"
  return 0
}

# @pure
# 역할: PR 합치기 명령이 실패하며 낸 글을 보고 다시 해 볼지 정한다 — GitHub 서버의 잠깐 오류 · 5xx · 끊긴 연결이면 "again", 충돌 · 초안 · 필수 검사 같은 거절이거나 모르는 글이면 "stop"
# 종류: 판정
# 예: 'GraphQL: Something went wrong while executing your query on 2026-12-17T16:03:49Z.' → "again"
# 예: 'HTTP 502: Bad Gateway (https://api.github.com/graphql)' → "again"
# 예: 'GraphQL: Pull request is not mergeable: the merge commit cannot be cleanly created. (mergePullRequest)' → "stop"
# 예: 'GraphQL: Pull request is in draft state. Something went wrong? No. (mergePullRequest)' → "stop"
# 예: '' → "stop"
# <합치기 명령의 오류 글> → again | stop. 거절하는 말이 하나라도 있으면 서버 오류의 말이 함께 있어도 stop 이다.
scv_pr_merge_fail_kind() {
  local t="${1:-}"
  case "$t" in
    *"(mergePullRequest)"*|*"ot mergeable"*|*"raft"*|*"onflict"*|*"equired status"*|*"eview"*|*"rotected branch"*|*"olicy"*|*"ot found"*|*"HTTP 401"*|*"HTTP 403"*|*"HTTP 404"*|*"HTTP 405"*|*"HTTP 409"*|*"HTTP 422"*)
      printf 'stop' ;;
    *"omething went wrong while executing your query"*|*"HTTP 500"*|*"HTTP 502"*|*"HTTP 503"*|*"HTTP 504"*|*"Bad Gateway"*|*"ervice Unavailable"*|*"ateway Time"*|*"i/o timeout"*|*"onnection reset"*|*"onnection refused"*|*"unexpected EOF"*|*"TLS handshake timeout"*)
      printf 'again' ;;
    *) printf 'stop' ;;
  esac
}
