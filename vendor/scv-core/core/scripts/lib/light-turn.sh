#!/usr/bin/env bash
# lib/light-turn.sh — 질문 · 진행 확인으로 보이는 턴(가벼운 턴)의 순수부 (0.107.0+, 계획 20261129-wookiya1364-one-shot-loop).
#
# 왜: "지금 뭐 하고 있어" 한마디에도 도움말 호출 · 요청 등록 · 대화 기록이 붙어 도구 3번 · 약 40초가 들었다(실제 세션 3일, 사용자 글 59개
# 가운데 16개가 진행 확인). 일을 시키는 글이 아니면 바로 답하면 된다 — 매 턴 훅이 이 판정으로 도움말 지시 대신 한 줄만 싣고,
# 도움말을 부른 것으로 표시해 첫 도구가 막히지 않게 한다. 파일을 바꾸는 편집은 여전히 등록 없이는 거절되고, 바뀐 파일이 있으면
# 턴 끝 검사가 그대로 본다 — 가벼운 턴이 그 두 안전장치를 풀지 않는다.

# 고쳐 달라는 단서 판정은 결과 보여 주기 판정(같은 폴더의 show-real.sh)의 것을 그대로 쓴다.
# shellcheck source=show-real.sh
source "$(dirname "${BASH_SOURCE[0]}")/show-real.sh"

# @pure
# 역할: 사람 메시지가 일을 시키는 글이 아니라 질문 · 진행 확인으로 보이는지 1 또는 0 으로 낸다 — 한 줄이고 짧고(200바이트 안), 고쳐 달라는 단서와 시키는 끝말이 없고, 물음표로 끝나거나 진행을 묻는 말이 있을 때만 1
# 종류: 판정/turn
# 예: "지금 뭐 하고 있어" → "1"
# 예: "이 값이 몇이야?" → "1"
# 예: "어디까지 됐어" → "1"
# 예: "what are you doing" → "1"
# 예: "이 값을 반으로 고쳐 줘" → "0"
# 예: "로그인 버튼 추가해 줘" → "0"
# 예: "이거 왜 안 돼?" → "0"
# 예: "확인해봐" → "0"
# 예: "테스트 돌려줄래?" → "0"
# 예: "" → "0"
# <사람 메시지> → 1 | 0. 틀리게 0 이면 지금과 같고(도움말 · 등록), 틀리게 1 이어도 편집은 등록 없이는 거절된다 — 그래서 좁게 잡는다.
scv_light_turn() {
  local m="${1:-}" t cue nc=0 hit=0 LC_ALL=C
  t="${m#"${m%%[![:space:]]*}"}"; t="${t%"${t##*[![:space:]]}"}"
  [[ -n "$t" && ${#t} -le 200 && "$t" != *$'\n'* ]] || { printf '0'; return 0; }
  [[ "$(scv_show_real_is_correction "$t")" == 1 ]] && { printf '0'; return 0; }
  shopt -q nocasematch && nc=1
  shopt -s nocasematch
  for cue in "해 줘" "해줘" "해라" "해봐" "해 봐" "하자" "주세요" "줄래" "돌려" "만들어" "추가" "지워" "삭제" "please " "let's " "してください" "して"; do
    [[ "$t" == *"$cue"* ]] && { hit=2; break; }
  done
  if (( hit == 0 )); then
    case "$t" in *"?"|*"？") hit=1 ;; esac
    if (( hit == 0 )); then
      for cue in "지금 뭐" "뭐 하고" "뭐하고" "뭐해" "어디까지" "진행 상황" "진행상황" "얼마나 남" "언제 끝" "다 됐" "끝났어" \
                 "status" "progress" "what are you doing" "how far" "are you done" "進捗" "どこまで" "いま何"; do
        [[ "$t" == *"$cue"* ]] && { hit=1; break; }
      done
    fi
  fi
  (( nc )) || shopt -u nocasematch
  if (( hit == 1 )); then printf '1'; else printf '0'; fi
}

# @pure
# 역할: 가벼운 턴에 싣는 안내 한 줄을 만든다(언어에 따라)
# 종류: 조립/turn
# 예: korean → "[SCV 가벼운 턴] 질문 · 진행 확인으로 보인다 — 도움말 호출 · 요청 등록 · 대화 기록 없이 글로 바로 답하고 턴을 끝내라(선택 창으로 되묻지 않는다). 파일을 바꿔야 하는 일이면 그때 도움말 액션과 등록부터 하라."
# 예: english → "[SCV light turn] This reads as a question or a progress check — answer in text right away and end the turn, with no help call, no registration and no conversation record (do not answer with the choice tool). If it turns out to need a file change, call the help action and register first."
scv_light_turn_line() {
  case "${1:-}" in
    korean|ko) printf '%s' "[SCV 가벼운 턴] 질문 · 진행 확인으로 보인다 — 도움말 호출 · 요청 등록 · 대화 기록 없이 글로 바로 답하고 턴을 끝내라(선택 창으로 되묻지 않는다). 파일을 바꿔야 하는 일이면 그때 도움말 액션과 등록부터 하라." ;;
    *) printf '%s' "[SCV light turn] This reads as a question or a progress check — answer in text right away and end the turn, with no help call, no registration and no conversation record (do not answer with the choice tool). If it turns out to need a file change, call the help action and register first." ;;
  esac
}
