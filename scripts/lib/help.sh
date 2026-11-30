#!/usr/bin/env bash
# lib/help.sh — 도움말 스크립트(scripts/help.sh)의 순수부 (계획 20261130-wookiya1364-help-rewrite-only 6단계).
#
# 도움말은 모델별 재작성만 한다. 요청 없이 부르면 짧은 안내를 낸다: SCV 가 무엇인지 두 줄, 액션 목록, 어디로 가면 되는지
# (첫 설치는 /scv:install, 지금 일의 상태는 /scv:status). 안내의 틀이 여기 한 곳에 있다 — 액션 목록(자료)은 스크립트가 넘긴다.
# 글 안에 꺾쇠를 쓰지 않는다: 순수성 검사가 꺾쇠를 파일 읽기 · 쓰기와 가르지 못한다.

# @pure
# 역할: 요청 없이 부른 도움말의 짧은 안내 글을 만든다 — SCV 소개 두 줄, 받은 액션 목록, 갈 곳 두 줄(첫 설치 · 일의 상태). 언어가 korean 이면 소개와 갈 곳을 한국어로
# 종류: 조립/help
# 예: english "  action:x  X" → $'SCV — Standard · Cowork · Verify\n  One plan grammar (PLAN + TESTS per plan folder): raw material (scv/raw) is promoted into a plan (scv/promote).\n  A plan is archived (scv/archive) only when its tests pass, and archived tests keep running as regression.\n\nActions\n  action:x  X\n\nWhere to go\n  First-time setup  : /scv:install\n  State of the work : /scv:status'
# 예: korean "  action:x  X" → $'SCV — Standard · Cowork · Verify\n  계획 하나에 PLAN 과 TESTS 를 두고, 모은 자료(scv/raw)를 계획(scv/promote)으로 다듬어 넘긴다.\n  계획은 시험을 통과해야 보관(scv/archive)되고, 보관된 시험은 회귀 검사로 계속 돈다.\n\nActions\n  action:x  X\n\n어디로\n  처음 설치      : /scv:install\n  지금 일의 상태 : /scv:status'
# 예: "" "" → $'SCV — Standard · Cowork · Verify\n  One plan grammar (PLAN + TESTS per plan folder): raw material (scv/raw) is promoted into a plan (scv/promote).\n  A plan is archived (scv/archive) only when its tests pass, and archived tests keep running as regression.\n\nWhere to go\n  First-time setup  : /scv:install\n  State of the work : /scv:status'
# 첫 인자: 언어(korean · ko 면 한국어, 그 밖은 영어). 둘째 인자: 액션 목록 줄들(비면 목록 묶음을 뺀다 — 설명은 받은 그대로 싣는다).
scv_help_overview() {
  local lang="${1:-}" actions="${2:-}" ko=0
  [[ "$lang" == korean || "$lang" == ko ]] && ko=1
  printf '%s\n' "SCV — Standard · Cowork · Verify"
  if (( ko )); then
    printf '%s\n' "  계획 하나에 PLAN 과 TESTS 를 두고, 모은 자료(scv/raw)를 계획(scv/promote)으로 다듬어 넘긴다." \
      "  계획은 시험을 통과해야 보관(scv/archive)되고, 보관된 시험은 회귀 검사로 계속 돈다." ""
  else
    printf '%s\n' "  One plan grammar (PLAN + TESTS per plan folder): raw material (scv/raw) is promoted into a plan (scv/promote)." \
      "  A plan is archived (scv/archive) only when its tests pass, and archived tests keep running as regression." ""
  fi
  if [[ "$actions" == *[![:space:]]* ]]; then printf '%s\n' "Actions" "$actions" ""; fi
  if (( ko )); then
    printf '%s\n%s\n%s' "어디로" "  처음 설치      : /scv:install" "  지금 일의 상태 : /scv:status"
  else
    printf '%s\n%s\n%s' "Where to go" "  First-time setup  : /scv:install" "  State of the work : /scv:status"
  fi
}
