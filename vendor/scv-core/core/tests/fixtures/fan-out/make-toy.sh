#!/usr/bin/env bash
# make-toy.sh — 여러 시안 고르기 시험 · 시연에 쓰는 장난감 프로젝트를 만든다.
#
#   make-toy.sh <빈 폴더>
#
# 목표 하나("인사말 한 줄을 만드는 스크립트")와 다 만든 시안 셋(v1 · v2 · v3). 시안마다 greet.sh · check.sh(계획의 확인) ·
# evidence.txt(출력 한 줄). v1 · v3 은 확인을 통과하고(종료 0), v2 는 빈 줄을 내서 떨어진다(종료 1, "빈 줄을 냄").
# 계획은 시안 수와 시안마다의 접근 한 줄을 적는다: v1 "가장 짧게" · v2 "설정 파일로" · v3 "언어별 인사".
set -euo pipefail
T="${1:?make-toy.sh <빈 폴더>}"
SLUG="20261202-demo-greeting"
P="$T/scv/promote/$SLUG"
mkdir -p "$P" "$T/scv/archive" "$T/scv/raw" "$T/variants/v1" "$T/variants/v2" "$T/variants/v3"

cat > "$T/scv/DECISIONS.md" <<'EOF'
# DECISIONS

<!-- append entries below this line — never edit or delete existing ones -->
EOF

cat > "$P/PLAN.md" <<'EOF'
---
title: 인사말 한 줄을 만드는 스크립트
slug: 20261202-demo-greeting
author: demo
created_at: 2026-12-02
status: planned
tags: [demo]
kind: feature
variants: 3
variant_hints:
  - 가장 짧게
  - 설정 파일로
  - 언어별 인사
---

# 인사말 한 줄을 만드는 스크립트

## Guardrails

- 출력은 한 줄이다. 빈 줄은 인사말이 아니다.

## Exit criteria

- `bash check.sh` 가 종료 코드 0 으로 끝난다.

## Suggested path

1. greet.sh 를 쓴다 — 인사말 한 줄을 낸다
EOF

cat > "$P/TESTS.md" <<'EOF'
## How to run
```bash
bash check.sh
```

## Pass criteria

- 종료 코드 0, 마지막 줄 "한 줄을 냄"
EOF

CHECK='#!/usr/bin/env bash
out="$(bash "$(dirname "$0")/greet.sh")"
if [[ -z "${out//[[:space:]]/}" ]]; then echo "빈 줄을 냄"; exit 1; fi
if [[ "$out" == *$'"'"'\n'"'"'* ]]; then echo "여러 줄을 냄"; exit 1; fi
echo "한 줄을 냄"'
for v in v1 v2 v3; do printf '%s\n' "$CHECK" > "$T/variants/$v/check.sh"; done

cat > "$T/variants/v1/greet.sh" <<'EOF'
#!/usr/bin/env bash
echo "안녕하세요"
EOF
echo "안녕하세요" > "$T/variants/v1/evidence.txt"

cat > "$T/variants/v2/greet.sh" <<'EOF'
#!/usr/bin/env bash
greeting=""
[[ -f "$(dirname "$0")/greet.conf" ]] && greeting="$(sed -n 's/^greeting=//p' "$(dirname "$0")/greet.conf")"
echo "$greeting"
EOF
echo "" > "$T/variants/v2/evidence.txt"

cat > "$T/variants/v3/greet.sh" <<'EOF'
#!/usr/bin/env bash
case "${GREET_LANG:-ko}" in
  en) echo "Hello" ;;
  ja) echo "こんにちは" ;;
  *)  echo "안녕하세요" ;;
esac
EOF
echo "GREET_LANG=en → Hello" > "$T/variants/v3/evidence.txt"
echo "TOY: $T (계획 scv/promote/$SLUG · 시안 variants/v1 v2 v3)"
