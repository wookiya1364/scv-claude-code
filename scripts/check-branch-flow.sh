#!/bin/sh
# branch-flow 강제 — main 으로 들어오는 PR 의 출발 가지 검사 (GitHub Actions / GitLab CI 공통)
#
# 입력(환경변수):
#   TARGET_BRANCH, SOURCE_BRANCH
#     GitHub Actions: github.base_ref / github.head_ref
#     GitLab CI:      CI_MERGE_REQUEST_TARGET_BRANCH_NAME / CI_MERGE_REQUEST_SOURCE_BRANCH_NAME
#
# 규칙 (see .github/BRANCHING.md):
#   main  <-  feat/* | fix/* | docs/* | chore/* | refactor/* | test/*
#   보호 대상은 main 하나다. 그 밖의 대상 가지는 검사하지 않는다.
#
# 의존성 없음(POSIX sh). 위반 시 exit 1로 파이프라인 실패.
set -eu

# @pure
# 역할: PR 의 출발 가지가 대상 가지로 들어와도 되는지 정한다 — main 만 보호하고 작업 가지 여섯 종류만 받는다
# 종류: 판정/release
# 예: main feat/x → "allow"
# 예: main chore/core-v1.2.3 → "allow"
# 예: main tmp/x → "deny feat/*, fix/*, docs/*, chore/*, refactor/*, test/*" [1]
# 예: main main → "deny feat/*, fix/*, docs/*, chore/*, refactor/*, test/*" [1]
# 예: epic/e1 tmp/x → "skip"
# <대상 가지> <출발 가지> → allow | skip(보호 대상이 아님) | deny <허용 목록>(종료 코드 1)
branch_flow_verdict() {
  case "${1:-}" in
    main)
      case "${2:-}" in
        feat/*|fix/*|docs/*|chore/*|refactor/*|test/*) printf 'allow\n' ;;
        *) printf 'deny feat/*, fix/*, docs/*, chore/*, refactor/*, test/*\n'; return 1 ;;
      esac ;;
    *) printf 'skip\n' ;;
  esac
}

TARGET="${TARGET_BRANCH:-}"
SOURCE="${SOURCE_BRANCH:-}"

if [ -z "$TARGET" ] || [ -z "$SOURCE" ]; then
  echo "ERROR: TARGET_BRANCH / SOURCE_BRANCH 가 설정되지 않았습니다." >&2
  exit 2
fi

echo "branch-flow 검사: '$SOURCE' -> '$TARGET'"

verdict="$(branch_flow_verdict "$TARGET" "$SOURCE")" || true
case "$verdict" in
  allow)
    echo "OK: '$SOURCE' -> '$TARGET' 허용됨."
    ;;
  skip)
    echo "보호 대상 타겟이 아님('$TARGET') — 검사 건너뜀."
    ;;
  *)
    echo "ERROR: '$SOURCE' -> '$TARGET' 병합은 금지입니다. 허용 소스: ${verdict#deny }" >&2
    exit 1
    ;;
esac
