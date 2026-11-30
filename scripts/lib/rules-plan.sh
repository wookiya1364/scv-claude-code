#!/usr/bin/env bash
# lib/rules-plan.sh — 세션에 한 번 싣는 규칙 글의 계획 세 줄 (계획 20261130-wookiya1364-help-rewrite-only 4단계).
#
# 왜: 고치기 전에 계획부터 쓰라는 안내, 진행 중인 계획 밖의 요청을 계획에 남기라는 규칙, 지난 작업을 찾는 자리는 도움말 본문과
# 그 갈래 글에 있었다 — 턴마다 도움말을 불러 다시 읽어야 닿는 자리다. 도움말을 재작성만 남기면 그 안내가 닿을 길이 없어진다.
# 그래서 세 줄로 줄여, 매 턴 훅이 규칙 전문을 싣는 턴(세션의 첫 턴 · 요약 · 비움 · 재개 뒤)에 함께 싣는다.
# 여기는 글만 만든다 — 언제 싣는지는 훅(on-user-prompt.sh)이 규칙 글과 같은 판단으로 정한다.

# @pure
# 역할: 세션에 한 번 싣는 계획 안내 세 줄을 만든다 — 고치기 전에 계획 쓰기로 넘기기, 계획 밖 요청을 계획에 남기기, 지난 작업을 계획에서 찾기
# 종류: 조립/turn
# 예: korean ends "/scv:promote" → $'[SCV 계획] 목표 · 범위 · 확인 방법이 분명한 일은 코드를 고치기 전에 계획부터 쓴다 — /scv:promote 에 넘긴다(되묻지 않는다).\n[SCV 계획] 진행 중인 계획 밖의 요청은 계획에 남긴다 — 작은 변경은 한 줄, 같은 목표면 그 계획에 덧붙이고, 다른 목표면 새 계획. 흔적 없이 고치지 않는다.\n[SCV 계획] 지난 작업은 보관된 계획(scv/archive)과 진행 중인 계획(scv/promote)에서 직접 찾는다.'
# 예: korean all "/scv:promote" → $'[SCV 계획] 목표 · 범위 · 확인 방법이 분명한 일은 코드를 고치기 전에 /scv:promote 에 넘길지 먼저 묻는다.\n[SCV 계획] 진행 중인 계획 밖의 요청은 계획에 남긴다 — 작은 변경은 한 줄, 같은 목표면 그 계획에 덧붙이고, 다른 목표면 새 계획. 흔적 없이 고치지 않는다.\n[SCV 계획] 지난 작업은 보관된 계획(scv/archive)과 진행 중인 계획(scv/promote)에서 직접 찾는다.'
# 예: english ends "" → $'[SCV plan] When goal, scope and a way to check are clear, hand the work to the plan-writing action before editing code (do not ask back).\n[SCV plan] A request outside the plan in progress is recorded in a plan — one line for a small change, appended to that plan for the same goal, a new plan for another goal. Never done without a trace.\n[SCV plan] Look up past work directly in the archived plans (scv/archive) and the plans in progress (scv/promote).'
# <언어> <묻기 방식 all|ends> [계획 쓰기 액션의 이름] → 세 줄(끝 줄바꿈 없음). 한국어가 아니면 영어.
# 묻기 방식이 ends(기본 — 처음과 끝만 묻기)면 되묻지 않고 넘기고, all(결정마다 묻기)이면 넘길지 먼저 묻는다.
# 액션 이름을 안 주면 "계획 쓰기 액션"이라고 적는다 — 이름은 호스트마다 달라 부르는 쪽이 넘긴다.
scv_rules_plan_lines() {
  local lang="${1:-}" ask="${2:-ends}" ref="${3:-}"
  case "$lang" in
    korean|ko)
      [[ -n "$ref" ]] || ref="계획 쓰기 액션"
      if [[ "$ask" == all ]]; then printf '%s\n' "[SCV 계획] 목표 · 범위 · 확인 방법이 분명한 일은 코드를 고치기 전에 ${ref} 에 넘길지 먼저 묻는다."
      else printf '%s\n' "[SCV 계획] 목표 · 범위 · 확인 방법이 분명한 일은 코드를 고치기 전에 계획부터 쓴다 — ${ref} 에 넘긴다(되묻지 않는다)."; fi
      printf '%s\n' "[SCV 계획] 진행 중인 계획 밖의 요청은 계획에 남긴다 — 작은 변경은 한 줄, 같은 목표면 그 계획에 덧붙이고, 다른 목표면 새 계획. 흔적 없이 고치지 않는다."
      printf '%s' "[SCV 계획] 지난 작업은 보관된 계획(scv/archive)과 진행 중인 계획(scv/promote)에서 직접 찾는다." ;;
    *)
      [[ -n "$ref" ]] || ref="the plan-writing action"
      if [[ "$ask" == all ]]; then printf '%s\n' "[SCV plan] When goal, scope and a way to check are clear, ask whether to hand the work to ${ref} before editing code."
      else printf '%s\n' "[SCV plan] When goal, scope and a way to check are clear, hand the work to ${ref} before editing code (do not ask back)."; fi
      printf '%s\n' "[SCV plan] A request outside the plan in progress is recorded in a plan — one line for a small change, appended to that plan for the same goal, a new plan for another goal. Never done without a trace."
      printf '%s' "[SCV plan] Look up past work directly in the archived plans (scv/archive) and the plans in progress (scv/promote)." ;;
  esac
}
