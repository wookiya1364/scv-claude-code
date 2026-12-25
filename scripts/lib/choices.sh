#!/usr/bin/env bash
# lib/choices.sh — 고르게 할 때 규칙(contracts/choices.md)의 순수부. 효과(호스트 설정 읽기 · 경고 쓰기)는 scripts/choice-gate.sh.
#
#   scv_choice_line <도구 이름>                → 매 턴 안내 한 줄 | 빈 값(도구가 없으면)
#   scv_choice_plans_line <도구 이름>          → 질문마다 계획 이름을 적으라는 안내 한 줄 | 빈 값(도구가 없으면)
#   scv_answer_body <답>                       → 코드 블록과 인용 줄(다시 쓴 요청 등)을 뺀 본문
#   scv_asks_in_text <본문>                    → 1(글로 묻거나 번호로 고르게 하면서 끝남) | 0
#   scv_choice_gate <묻나> <도구 이름> <이미 전달> → ok | block | warn
#   scv_choice_reason <도구 이름>              → 막는 이유 한 줄
#   scv_choice_off_when <조건 이름=값> <지금 값> → 1(이 실행에는 선택지 도구가 없다) | 0
#
# 꺾쇠 글자는 쓰지 않는다 — 순수성 검사가 리다이렉션으로 본다(인용 표시는 \x3e 로 만든다).

# @pure
# 역할: 묻기 모드 설정 값을 all · ends 로 가른다 — every(대소문자 무관)만 all(결정마다 묻기), 없거나 다른 값은 ends(기본: 처음과 끝만 묻기)
# 종류: 판정/ask
# 예: "every" → "all"
# 예: " Every " → "all"
# 예: "" → "ends"
# 예: "ends" → "ends"
# 예: "all" → "ends"
# 0.107.0+ 기본이 ends 다(계획 20261129-wookiya1364-one-shot-loop). 0.97 ~ 0.106 은 기본값 all 을 설정 파일에 자동으로 적었으므로
# all 은 '고른 값'인지 '적힌 기본값'인지 가릴 수 없다 — 그래서 기본과 같이 읽고, 결정마다 묻기는 새 값 every 로 고른다.
scv_ask_mode() {
  local v="${1:-}"; v="${v//[[:space:]\"\']/}"
  case "$v" in [Ee][Vv][Ee][Rr][Yy]) printf 'all' ;; *) printf 'ends' ;; esac
}

# @pure
# 역할: 묻기 모드(all · ends)를 설정 파일에 적을 값으로 바꾼다 — all 은 every, 그 밖은 ends
# 종류: 변환/ask
# 예: "all" → "every"
# 예: "ends" → "ends"
# 예: "" → "ends"
scv_ask_mode_value() {
  case "${1:-}" in all) printf 'every' ;; *) printf 'ends' ;; esac
}

# @pure
# 역할: 묻기 모드와 묻는 자리로 이 자리에서 물을지(ask) 추천대로 정할지(recommend)를 고른다
# 종류: 판정/ask
# 예: all mid → "ask"
# 예: ends outline → "ask"
# 예: ends verify → "ask"
# 예: ends irreversible → "ask"
# 예: ends mid → "recommend"
# 예: ends first-run → "recommend"
# <all|ends> <outline|verify|irreversible|mid|first-run|archive> → ask | recommend. ends 는 처음(요구 · 계획 개요)과 끝(영상 · e2e 검증),
# 되돌릴 수 없는 일(배포 · 삭제 · 밖으로 보내기)만 묻는다 — 계획 20261120-wookiya1364-lean-loop. 모르는 자리는 묻는다.
scv_ask_policy() {
  local mode="${1:-all}" place="${2:-}"
  [[ "$mode" == "ends" ]] || { printf 'ask'; return 0; }
  case "$place" in mid|first-run|archive) printf 'recommend' ;; *) printf 'ask' ;; esac
}

# @pure
# 역할: 일하는 중에 나온 질문 도구 호출을 거절할지 정한다 — 처음과 끝만 묻는 방식에서, 이번 요청이 이미 파일을 바꿨고 아직 거절한 적이 없을 때만 거절
# 종류: 판정/ask
# 예: ends 3 0 → "deny"
# 예: ends 3 1 → "allow"
# 예: ends 0 0 → "allow"
# 예: all 3 0 → "allow"
# 예: ends x 0 → "allow"
# <all|ends> <이번 요청이 바꾼 파일 수> <이미 거절했나 0|1> → deny | allow. 파일을 바꾸기 전의 질문은 처음의 요구 묻기다. 한 번 거절된 뒤
# 다시 보낸 질문은 끝 검증이나 되돌릴 수 없는 일로 보고 통과시킨다 — 그 길을 막지 않는다(계획 20261129-wookiya1364-one-shot-loop).
scv_ask_midwork() {
  local mode="${1:-all}" n="${2:-0}" denied="${3:-0}"
  [[ "$mode" == "ends" && "$n" =~ ^[1-9][0-9]*$ && "$denied" != 1 ]] && { printf 'deny'; return 0; }
  printf 'allow'
}

# @pure
# 역할: 일하는 중의 질문을 거절하는 이유 한 줄을 만든다(도구 이름이 비면 빈 값)
# 종류: 조립/ask
# 예: "" → ""
# 예: "AskTool" → "[SCV 묻기] 일하는 중의 질문이다 — 이 프로젝트는 처음(요구)과 끝(검증), 되돌릴 수 없는 일만 묻는다. 이 결정은 추천(가장 작은 변경으로 요청을 채우는 쪽)대로 하고 계속 일한 뒤, 끝 보고의 '제가 대신 정한 것'에 적어라. 끝 검증이거나 되돌릴 수 없는 일(PR · push · 새 판 · 삭제)이면 같은 질문을 AskTool 로 다시 보내라 — 두 번째는 통과한다."
scv_ask_midwork_reason() {
  local tool="${1:-}"
  [[ -n "$tool" ]] || return 0
  printf '%s' "[SCV 묻기] 일하는 중의 질문이다 — 이 프로젝트는 처음(요구)과 끝(검증), 되돌릴 수 없는 일만 묻는다. 이 결정은 추천(가장 작은 변경으로 요청을 채우는 쪽)대로 하고 계속 일한 뒤, 끝 보고의 '제가 대신 정한 것'에 적어라. 끝 검증이거나 되돌릴 수 없는 일(PR · push · 새 판 · 삭제)이면 같은 질문을 $tool 로 다시 보내라 — 두 번째는 통과한다."
}

# @pure
# 역할: 지금 묻기 모드와 명령 인자로 바꿀 모드를 고른다 — 인자가 ends · all 이면 그 값, 비었으면 뒤집기, 그 밖은 빈 값(잘못된 인자)
# 종류: 판정/ask
# 예: all "" → "ends"
# 예: ends "" → "all"
# 예: ends all → "all"
# 예: all ENDS → "ends"
# 예: all "maybe" → ""
# 첫 인자는 이미 가른 모드(all · ends)다 — 설정 값이 아니다.
scv_ask_mode_next() {
  local cur="${1:-}" arg="${2:-}"
  [[ "$cur" == "all" ]] || cur="ends"; arg="${arg//[[:space:]]/}"
  case "$arg" in
    "") [[ "$cur" == "ends" ]] && printf 'all' || printf 'ends' ;;
    [Ee][Nn][Dd][Ss]) printf 'ends' ;;
    [Aa][Ll][Ll]) printf 'all' ;;
    *) return 0 ;;
  esac
}

# @pure
# 역할: 선택지 도구 이름으로 매 턴 싣는 안내 한 줄을 만든다 (도구 이름이 비면 아무것도 내지 않는다; 전문은 도구 이름을 넣은 긴 한 줄)
# 종류: 조립
# 예: "" → ""
# <도구 이름> → 매 턴 안내 한 줄. 도구가 없으면 아무것도 내지 않는다(이 기능 전과 같은 출력).
scv_choice_line() {
  local tool="${1:-}" mode="${2:-all}"
  [[ -n "$tool" ]] || return 0
  if [[ "$mode" == "ends" ]]; then
    printf '%s\n' "[SCV choices · ends] Ask with $tool only at the start (requirements, plan outline), at the end (video/e2e verification) and before irreversible acts (deploy, delete, send): recommended option first. Every other decision, first-run check included: take your recommendation, go on, and list it in the end report's decisions-I-made. Summary box: recap only (contracts/choices.md)."
    return 0
  fi
  # 매 턴 실리는 줄 — 래퍼(요구 항목 블록 약 1.5KB)와 함께 매 턴 글 상한(test-help-rewrite-only 의 "매 턴 글 크기", 이어지는 턴 4,000B) 안. 요지만, 전문은 규칙 문서.
  printf '%s\n' "[SCV choices] Ask decisions with $tool, never in text: recommended option first; each option: how it avoids its own problems; over 4 questions, split; over 4 options, two steps; names, suggested values; cancelled, stop. Next step is no decision (bar first-run check): unblocked, go on; work done, state it unasked. Summary box: recap only. Box asks refused, text flagged (contracts/choices.md)."
}

# @pure
# 역할: 선택지 도구 이름으로, 묻는 세션이 질문마다 어느 계획의 일인지 적는 법 한 줄을 만든다 — 답이 그 계획에 적히게(contracts/choices.md 11; 도구 이름이 비면 아무것도 내지 않는다)
# 종류: 조립
# 예: "" → ""
# 예: "PickTool" → "[SCV choices] Name each question's plan in metadata.source, in order: login-fix+new-menu,login-fix,- (no date-author; - = no plan; omit while it is not made yet)."
# 사람은 이 칸이 다 적혀야 질문을 본다 — 그래서 짧은 이름만 적게 하고(질문 셋에 토큰 30개쯤), 줄도 160바이트 안팎으로 둔다.
scv_choice_plans_line() {
  [[ -n "${1:-}" ]] || return 0
  printf '%s\n' "[SCV choices] Name each question's plan in metadata.source, in order: login-fix+new-menu,login-fix,- (no date-author; - = no plan; omit while it is not made yet)."
}

# @pure
# 역할: 답에서 코드 블록(``` 울타리 안)과 인용 줄을 빼고 본문만 남긴다
# 종류: 다듬기
# 예: $'a?\n> quoted?\n```\ncode?\n```\nb\n' → $'a?\nb'
# <답> → 코드 블록(``` 울타리 안)과 인용 줄을 뺀 본문. 인용 속 물음표(다시 쓴 요청 등)는 질문이 아니다.
scv_answer_body() {
  local text="${1:-}" line t fence=0 q=$'\x3e' out=""
  while IFS= read -r line || [[ -n "$line" ]]; do
    t="${line#"${line%%[![:space:]]*}"}"
    if [[ "$t" == '```'* ]]; then fence=$(( 1 - fence )); continue; fi
    (( fence )) && continue
    [[ "${t:0:1}" == "$q" ]] && continue
    out+="$line"$'\n'
  done <<< "$text"
  printf '%s' "$out"
}

# @pure
# 역할: 답이 사용자에게 글로 고르게 하거나 묻는 꼴로 끝나면 1, 아니면 0 을 낸다
# 종류: 판정/answer
# 예: $'작업을 끝냈다.\n어느 쪽으로 할까요?' → "1"
# 예: $'작업을 끝냈다.' → "0"
# 예: $'둘 중 번호로 답해 주세요.\n1. A\n2. B' → "1"
# <본문> → 1 | 0. 답이 사용자에게 고르게 하거나 묻는 글로 끝나는가:
#   (a) 요청하는 말(끝 두 문단에서) — 번호로 답해 달라 · 골라 / 정해 / 선택해 달라 · "'다 추천대로'라고"(한 · 영 · 일). 요청형만 본다 —
#       "다 추천대로 반영했습니다" 같은 평서문은 잡지 않는다.
#   (b) 끝 두 문단에 결정 표 — 머리에 질문 · 추천 칸이 있고, 고른 것 · 답 · 결과 칸은 없다(되짚는 표는 정보다). 표 뒤에 안내
#       문단이 한 번 더 붙어도 잡는다(설치본 실측 2026-10-02 — "정해 주실 것" 줄 · 결정 표 · "…정해지면 …" 안내).
#   (c) 실제 끝 줄이 물음표로 끝남 — 끝에 붙은 보기 목록(1. · - · ①)은 건너뛰고 그 앞 줄을 본다. 끝의 괄호 덧붙임
#       "(추천: 예)" · 굵게 · 따옴표 · 이모티콘은 걷어 내고 본다. 걷는 것은 글자 그대로의 꼬리라 로캘과 무관하다.
#       표의 행으로 끝나는 답은 (c) 를 보지 않는다 — 표 안의 물음표는 정보다.
#   (d) 끝 문단의 줄(표 줄 제외, 끝 40줄 — 목록 줄도 본다) 가운데 사용자에게 묻는 물음표가 있는 줄(scv_choice_q_after)의 뒤 글 —
#       그 줄의 나머지와 아래 줄들 — 이 묻는 꼴이다(scv_choice_q_asks): "…할까요? 추천은 …입니다." · "다음 행동: …할까요? 추천은 예." /
#       "검증 기준: …" · "…할까요?" / "추천은 A." · "Should I …? CI is green. Let me know." 앞 문단이 그런 물음표로 끝나고 빈 줄 뒤
#       끝 문단이 이어지는 꼴("…할까요?" / 빈 줄 / "추천은 …")도 본다.
#   (a) 와 (d) 는 실제 답 모음(로컬 원본 230턴)에서 놓친 모양으로 넓혔다 — 질문 뒤 추천 문장, "답해 주시면 됩니다",
#       "할지 알려 주세요", "라고 해 주세요", 한 줄 보기 목록 "[1] … / [2] …" (2026-10-01 실측).
# 본문 중간의 물음표, 평서문으로 끝나는 답, 정보 표, "필요하면 말씀해 주세요" · "언제든지 알려 주세요" 같은 제안 · 맺음 인사는
# 묻는 것이 아니다. 빈 줄(문단 경계)은 ASCII 공백만으로 이뤄진 줄이다 — 로캘에 따라 문단이 달라지지 않게.
scv_asks_in_text() {
  local body="${1:-}" line t cue hit=0 nc=0 n=0 i last="" para="" ppara="" reset=0 prev pre after="" np=0 pq="" rest="" j k
  local -a PL=()
  local item_re='^([-*+]|[0-9]+[.)]|\([0-9]+\)|\[[0-9]+\]|①|②|③|④|⑤|⑥|⑦|⑧|⑨|⑩)[[:space:]]'
  local -a L=()
  while IFS= read -r line || [[ -n "$line" ]]; do
    if _scv_choice_blank "$line"; then reset=1; continue; fi
    if (( reset )); then ppara="$para"; para=""; reset=0; fi
    para+="$line"$'\n'
    L[n]="$line"; n=$((n + 1))
  done <<< "$body"
  (( n )) || { printf '0'; return 0; }
  i=$((n - 1))
  while (( i > 0 )); do
    t="${L[i]#"${L[i]%%[![:space:]]*}"}"
    [[ "$t" =~ $item_re ]] || break
    i=$((i - 1))
  done
  last="${L[i]}"
  shopt -q nocasematch && nc=1
  shopt -s nocasematch
  for cue in "번호로 답해 주세요" "번호로 답해주세요" "번호로 답해 줘" "번호만 알려 주세요" "번호만 알려주세요" \
             "번호로 알려 주세요" "번호로 알려주세요" "추천대로'라고" "추천대로라고" "골라 주세요" "골라주세요" \
             "정해 주세요" "정해주세요" "선택해 주세요" "선택해주세요" "결정해 주세요" "결정해주세요" \
             "answer by number" "reply with the number" "answer with the number" "reply with a number" \
             "let me know which" "which one would you" "which would you prefer" "which do you prefer" \
             "please choose" "please pick" "please select" "please decide" \
             "番号でお答え" "番号で答えて" "番号でご回答" "選んでください" "決めてください" "お選びください" \
             "답해 주시면" "답해주시면" "답해 주세요" "답해주세요" "라고 해 주세요" "라고 해주세요" \
             "지 알려 주세요" "지 알려주세요" "지 알려 주시면" "지 알려주시면" "지 말씀해 주세요" "지 말씀해주세요" \
             "let me know whether" "tell me which" "tell me whether" "か教えてください" "とお答えください"; do
    if [[ "$para" == *"$cue"* || "$ppara" == *"$cue"* || "$last" == *"$cue"* ]]; then
      # "언제든지 알려 주세요" · "얼마든지 말씀해 주세요" 는 맺음 인사다 — "…할지 · …인지 알려 주세요" 만 묻는 말이다
      if [[ "$cue" == "지 "* ]]; then
        _scv_choice_cue_real "$para" "$cue" || _scv_choice_cue_real "$ppara" "$cue" || _scv_choice_cue_real "$last" "$cue" || continue
      fi
      hit=1; break
    fi
  done
  if (( ! hit )); then
    while IFS= read -r line || [[ -n "$line" ]]; do
      t="${line#"${line%%[![:space:]]*}"}"
      [[ "${t:0:1}" == "|" ]] || continue
      if [[ "$t" == *"질문"* || "$t" == *"question"* || "$t" == *"質問"* ]] \
         && [[ "$t" == *"추천"* || "$t" == *"recommend"* || "$t" == *"推奨"* ]] \
         && [[ "$t" != *"고른"* && "$t" != *"답"* && "$t" != *"결과"* && "$t" != *"chosen"* && "$t" != *"answer"* \
               && "$t" != *"result"* && "$t" != *"選んだ"* && "$t" != *"結果"* ]]; then hit=1; break; fi
    done <<< "$ppara"$'\n'"$para"
  fi
  (( nc )) || shopt -u nocasematch
  if (( ! hit )); then
    t="${last#"${last%%[![:space:]]*}"}"
    if [[ "${t:0:1}" != "|" ]]; then
      prev=""
      while [[ "$t" != "$prev" ]]; do
        prev="$t"
        t="${t%"${t##*[![:space:]]}"}"
        case "$t" in
          *':-)') t="${t%???}" ;;
          *'**'|*'__'|*':)'|*';)'|*'^^') t="${t%??}" ;;
          *'*'|*'_'|*'"'|*"'"|*'`'|*'~'|*'!'|*'.') t="${t%?}" ;;
          *'ㅎㅎ') t="${t%'ㅎㅎ'}" ;;
          *'ㅋㅋ') t="${t%'ㅋㅋ'}" ;;
          *'」') t="${t%'」'}" ;;
          *'』') t="${t%'』'}" ;;
          *'”') t="${t%'”'}" ;;
          *'’') t="${t%'’'}" ;;
          *'🙂') t="${t%'🙂'}" ;;
          *'😊') t="${t%'😊'}" ;;
          *'😀') t="${t%'😀'}" ;;
          *'🙏') t="${t%'🙏'}" ;;
          *'👍') t="${t%'👍'}" ;;
          *')')
            if [[ "$t" == *"("* ]]; then
              pre="${t%(*}"
              if [[ "$pre" == *[![:space:]]* ]]; then t="$pre"; else t="${t#(}"; t="${t%)}"; fi
            fi ;;
        esac
      done
      case "$t" in *'?'|*'？') hit=1 ;; esac
    fi
  fi
  if (( ! hit )); then
    while IFS= read -r line || [[ -n "$line" ]]; do
      t="${line#"${line%%[![:space:]]*}"}"
      [[ "${t:0:1}" == "|" ]] && continue
      _scv_choice_blank "$t" && continue
      PL[np]="$t"; np=$((np + 1))
    done <<< "$para"
    pq=""
    while IFS= read -r line || [[ -n "$line" ]]; do
      t="${line#"${line%%[![:space:]]*}"}"
      [[ "${t:0:1}" == "|" ]] && continue
      _scv_choice_blank "$t" && continue
      pq="$t"
    done <<< "$ppara"
    k=$np; j=0; rest=""
    while (( k > 0 && j < 40 )); do
      k=$((k - 1)); j=$((j + 1)); line="${PL[k]}"
      if [[ "$line" == *'?'* || "$line" == *'？'* ]] && after="$(scv_choice_q_after "$line")"; then
        [[ "$(scv_choice_q_asks "$after$rest")" == 1 ]] && { hit=1; break; }
      fi
      rest=$'\n'"$line$rest"
    done
    if (( ! hit && k == 0 )) && [[ "$pq" == *'?'* || "$pq" == *'？'* ]] && after="$(scv_choice_q_after "$pq")" \
       && ! _scv_choice_has_text "$after"; then
      [[ "$(scv_choice_q_asks "$rest")" == 1 ]] && hit=1
    fi
  fi
  printf '%s' "$hit"
}

# @pure
# 역할: 묻는지 · 도구 이름 · 이미 전달 여부로 ok | block | warn 중 하나를 정한다 (도구가 없으면 늘 ok)
# 종류: 판정/gate
# 예: 1 ChoiceTool 0 → $'block'
# 예: 1 ChoiceTool 1 → $'warn'
# 예: 1 "" 0 → "ok"
# <묻나 0|1> <도구 이름> <이미 전달 0|1> → ok | block | warn. 도구가 없으면 늘 ok(이 기능 전과 같다).
# 이미 전달했으면 막지 않는다 — 같은 턴 한 번, 다음 턴 경고로 넘긴다. 세 번째 값은 종료 훅이 검사마다 준다(v0.64.2+, 이 검사가
# 이번 턴에 이유를 이미 냈나 — lib/stop-gates.sh). 그 전에는 호스트의 "이미 계속 중" 값 하나를 세 검사가 함께 썼다.
scv_choice_gate() {
  local asks="${1:-0}" tool="${2:-}" active="${3:-0}"
  [[ -n "$tool" && "$asks" == "1" ]] || { printf 'ok'; return 0; }
  if [[ "$active" == "1" ]]; then printf 'warn'; else printf 'block'; fi
}

# @pure
# 역할: 글로 묻고 끝낸 턴을 막을 때 모델에게 보이는 이유 한 줄(규칙 요지)을 만든다
# 종류: 조립
# 예: ChoiceTool → $'[SCV 선택지] 사용자에게 고르게 하거나 묻는 글로 턴을 끝냈다 — ChoiceTool 로 다시 물어라: 결정 하나에 질문 하나, 첫 보기가 추천, 보기마다 그 보기가 부를 문제를 막는 방법, 질문이 4개를 넘으면 중요한 것부터 나눠 연달아, 보기가 4개를 넘으면 두 단계로. 고를 것이 아니면 질문 없이 끝내라(contracts/choices.md).'
# <도구 이름> → 막는 이유 한 줄 — 모델이 이것만 읽고 바로 다시 물을 수 있게 규칙 요지를 담는다.
scv_choice_reason() {
  local tool="${1:-the choice tool}"
  printf '%s' "[SCV 선택지] 사용자에게 고르게 하거나 묻는 글로 턴을 끝냈다 — $tool 로 다시 물어라: 결정 하나에 질문 하나, 첫 보기가 추천, 보기마다 그 보기가 부를 문제를 막는 방법, 질문이 4개를 넘으면 중요한 것부터 나눠 연달아, 보기가 4개를 넘으면 두 단계로. 고를 것이 아니면 질문 없이 끝내라(contracts/choices.md)."
}

# @pure
# 역할: 닫는 요약 도구에 질문을 넣은 호출을 거절할 때 모델에게 보이는 이유 한 줄을 만든다
# 종류: 조립/choice
# 예: ChoiceTool → $'[SCV 선택지] 요약 도구에 질문을 넣었다 — 질문은 ChoiceTool 로 한다: 고를 것이면 지금 ChoiceTool 을 먼저 불러라(결정 하나에 질문 하나, 첫 보기가 추천). 답을 받은 뒤 요약 도구는 질문 없이 다시 불러라. 고를 것이 아니거나 이 프로젝트의 묻기 방식이 묻지 않는 결정이면 추천대로 진행하고 질문을 빼고 다시 불러라. 닫는 글에서도 글로 묻지 말 것(contracts/choices.md).'
# <도구 이름> → 거절 이유 한 줄(0.102.0+, 가드 Rule S). 닫는 글이 나오기 전의 자리라 답이 늦어지지도 두 번 보이지도 않는다 —
# 실제 세션에서 글로 물으며 끝난 12턴 중 10턴이 요약 도구에 질문과 버튼을 넣은 턴이었다.
scv_summary_ask_reason() {
  local tool="${1:-the choice tool}"
  printf '%s' "[SCV 선택지] 요약 도구에 질문을 넣었다 — 질문은 $tool 로 한다: 고를 것이면 지금 $tool 을 먼저 불러라(결정 하나에 질문 하나, 첫 보기가 추천). 답을 받은 뒤 요약 도구는 질문 없이 다시 불러라. 고를 것이 아니거나 이 프로젝트의 묻기 방식이 묻지 않는 결정이면 추천대로 진행하고 질문을 빼고 다시 불러라. 닫는 글에서도 글로 묻지 말 것(contracts/choices.md)."
}

# @pure
# 역할: "이름=값" 조건과 지금 그 이름의 환경 값이 같으면 1(선택지 도구가 없는 실행), 아니면 0 을 낸다
# 종류: 판정/gate
# 예: HEADLESS=1 1 → "1"
# 예: HEADLESS=1 0 → "0"
# 예: "" 1 → "0"
# <조건 "이름=값"> <지금 그 이름의 환경 값> → 1 | 0. 호스트가 선택지 도구를 빼는 실행(사람이 답할 수 없는 헤드리스 등)을
# 호스트 설정의 조건으로 알아본다 — 조건이 비었거나 모양이 틀리면 0(지금처럼 도구가 있다고 본다).
scv_choice_off_when() {
  local spec="${1:-}" now="${2:-}" name want
  [[ "$spec" == *=* ]] || { printf '0'; return 0; }
  name="${spec%%=*}"; want="${spec#*=}"
  [[ "$name" =~ ^[A-Za-z_][A-Za-z0-9_]*$ && -n "$want" ]] || { printf '0'; return 0; }
  [[ "$now" == "$want" ]] && printf '1' || printf '0'
}

# @pure
# 역할: 줄이 빈 줄(ASCII 공백 · NBSP · 전각 공백뿐)이면 성공(0), 아니면 실패(1)로 알린다
# 종류: 판정/answer
# 예: "   " → ""
# 예: "a" → [1]
# <줄> → 0(빈 줄: ASCII 공백 · NBSP · 전각 공백뿐) | 1. 로캘과 무관하다 — [[:space:]] 는 로캘마다 NBSP 를 다르게 본다.
_scv_choice_blank() {
  local t="${1:-}" k=0
  [[ "$t" == *[!$' \t\r\v\f']* ]] || return 0
  while (( k < 16 )); do
    k=$((k + 1))
    case "$t" in
      '') return 0 ;;
      [$' \t\r\v\f']*) t="${t#?}" ;;
      $'\xc2\xa0'*) t="${t#$'\xc2\xa0'}" ;;
      '　'*) t="${t#'　'}" ;;
      $'\xe2\x80\x82'*) t="${t#$'\xe2\x80\x82'}" ;;
      $'\xe2\x80\x83'*) t="${t#$'\xe2\x80\x83'}" ;;
      $'\xe2\x80\x89'*) t="${t#$'\xe2\x80\x89'}" ;;
      $'\xe2\x80\x8b'*) t="${t#$'\xe2\x80\x8b'}" ;;
      *) return 1 ;;
    esac
  done
  return 1
}

# @pure
# 역할: 글에 공백 · 굵게 · 닫는 괄호 말고 실제 글자가 있으면 성공(0), 없으면 실패(1)로 알린다
# 종류: 판정/answer
# 예: "a" → ""
# 예: "  ** " → [1]
# <글> → 0(공백 · 굵게 · 닫는 괄호 말고 글이 있다) | 1.
_scv_choice_has_text() {
  local t="${1:-}"
  [[ "$t" == *[!$' \t\r\v\f*_)']* ]]
}

# @pure
# 역할: 글 속 요청 말이 "언제든지 · 얼마든지" 같은 맺음 인사가 아닌 진짜 요청이면 성공(0), 맺음 인사뿐이면 실패(1)로 알린다
# 종류: 판정/answer
# 예: "무엇인지 알려 주세요" "알려 주세요" → ""
# 예: "언제든지 알려 주세요" "알려 주세요" → [1]
# <글> <요청 말> → 0(맺음 인사가 아닌 요청이 한 군데라도 있다) | 1. "언제든지 · 얼마든지 알려 주세요" 처럼 "든" · "든지" 바로
# 뒤에 오는 것은 맺음 인사다 — 자리마다 본다(한 글에 진짜 요청과 맺음 인사가 같이 있어도 요청을 놓치지 않게).
_scv_choice_cue_real() {
  local s="${1:-}" cue="${2:-}" pre k=0
  while [[ "$s" == *"$cue"* ]] && (( k < 8 )); do
    k=$((k + 1)); pre="${s%%"$cue"*}"
    [[ "$pre" == *든 || "$pre" == *든지 || "$pre" == *"든지 " ]] || return 0
    s="${s#*"$cue"}"
  done
  return 1
}

# @pure
# 역할: 줄에서 사용자에게 묻는 마지막 문장 끝 물음표 뒤의 글을 꺼낸다 (그런 물음표가 없으면 아무것도 내지 않고 실패 1)
# 종류: 꺼내기
# 예: "할까요? 추천은 예." → " 추천은 예."
# 예: "끝났다." → [1]
# <줄> → 그 줄에서 사용자에게 묻는 마지막 '문장 끝 물음표' 뒤의 글. 없으면 아무것도 내지 않고 1.
#   줄은 끝 2000바이트만 본다(바이트로 자른다 — 로캘과 무관, 큰 글에서 패턴 자르기가 제곱으로 느려지지 않게).
#   건너뛰는 물음표: 코드 조각(`…`) 안(앞의 백틱이 홀수), 뒤가 닫는 따옴표(옮겨 적은 질문), 뒤가 공백 · 줄 끝 · 괄호 · 굵게 ·
#   NBSP · 전각 공백이 아닌 것(주소의 ?id=), 반말 · 혼잣말 물음("…나?" · "…까?" — "…습니까?" 는 존댓말, "…のか？"),
#   "왜 · Why · なぜ" 로 여는 물음(스스로 묻고 답하는 설명). 전각 물음표(？)는 뒤에 띄어 쓰지 않아도 문장 끝이다.
scv_choice_q_after() {
  local x="${1:-}" head after k=0 f1 f2 a1 a2 q c qs
  local -a bt=()
  # 500글자 이하는 어느 로캘이든 2000바이트 이하(UTF-8 은 글자당 4바이트까지) — 자를 일이 없어 하위 셸을 띄우지 않는다
  (( ${#x} > 500 )) && x="$(LC_ALL=C; if (( ${#x} > 2000 )); then printf '%s' "${x: -2000}"; else printf '%s' "$x"; fi)"
  head="$x"
  while (( k < 8 )); do
    k=$((k + 1)); f1=0; f2=0; a1=""; a2=""
    [[ "$head" == *'?'* ]] && { a1="${head##*\?}"; f1=1; }
    [[ "$head" == *'？'* ]] && { a2="${head##*'？'}"; f2=1; }
    (( f1 || f2 )) || return 1
    if (( f2 )) && { (( ! f1 )) || (( ${#a2} <= ${#a1} )); }; then q='？'; head="${head%'？'*}"; else q='?'; head="${head%\?*}"; fi
    after="${x:${#head}}"; after="${after:${#q}}"
    bt=(); IFS='`' read -r -d '' -a bt <<<"$head" || true
    (( ${#bt[@]} % 2 == 0 )) && continue
    c="${after:0:1}"
    case "$c" in "'"|'"'|'`') continue ;; esac
    [[ "$after" == "”"* || "$after" == "’"* || "$after" == "」"* || "$after" == "』"* ]] && continue
    if [[ "$q" == '?' ]]; then
      case "$c" in ''|' '|$'\t'|')'|'('|'*'|'_') ;; *) [[ "$after" == $'\xc2\xa0'* || "$after" == '　'* ]] || continue ;; esac
    fi
    case "$head" in *니까) ;; *나|*까|*가|*지|*니|*냐|*래|*대|*のか|*だろうか|*かな) continue ;; esac
    # 물음 문장의 처음 — 앞 문장 끝 · 줄 머리 꾸밈(목록 · 굵게 · 이름표) 뒤
    qs="${head##*. }"; qs="${qs##*! }"; qs="${qs##*\? }"; qs="${qs##*。}"; qs="${qs##*: }"; qs="${qs##*：}"
    qs="${qs#"${qs%%[!$' \t*_#\x3e-']*}"}"
    case "$qs" in '왜 '*|'Why '*|'why '*|'なぜ'*|'どうして'*|'How come'*|'how come'*) continue ;; esac
    printf '%s' "$after"; return 0
  done
  return 1
}

# @pure
# 역할: 물음표 뒤 글이 사용자에게 답을 요청하거나 추천을 달고 있으면 1, 바로 답이 오는 혼잣말 질문이면 0 을 낸다
# 종류: 판정/answer
# 예: " 추천은 A입니다." → "1"
# 예: "네, 그렇습니다." → "0"
# <물음표 뒤 글 — 같은 줄의 나머지와 아래 줄들> → 1 | 0. 앞 2000바이트만 본다. 바로 답이 오면("네, …" · "Yes — …") 혼잣말
# 질문이라 0. 요청("알려 주세요" · "let me know" · "여쭤봅니다" …)이 조건부 제안("If you need …" · "필요하면 …" · "언제든지 …")이
# 아닌 문장에 있거나, 분명한 추천 말("추천은" · "(추천" · "I recommend" · "I'd suggest" · "おすすめは" · "권장합니다" …)이 있으면 1.
scv_choice_q_asks() {
  local a="${1:-}" t cue nc=0 hit=0 k=0 pre sen
  (( ${#a} > 500 )) && a="$(LC_ALL=C; if (( ${#a} > 2000 )); then printf '%s' "${a:0:2000}"; else printf '%s' "$a"; fi)"
  t="$a"
  while (( k < 16 )); do
    k=$((k + 1))
    case "$t" in
      [$' \t\r\v\f\n*_)']*) t="${t#?}" ;;
      $'\xc2\xa0'*) t="${t#$'\xc2\xa0'}" ;;
      '　'*) t="${t#'　'}" ;;
      *) break ;;
    esac
  done
  shopt -q nocasematch && nc=1
  shopt -s nocasematch
  for cue in "네," "네." "네!" "네:" "네 —" "네—" "예," "예." "예!" "예:" "예 —" "예—" "아니요" "아니오" "아뇨" \
             "Yes," "Yes." "Yes!" "Yes:" "Yes —" "Yes—" "Yes -" "No," "No." "No!" "No:" "No —" "No—" "No -" "はい" "いいえ"; do
    [[ "$t" == "$cue"* ]] && { (( nc )) || shopt -u nocasematch; printf '0'; return 0; }
  done
  for cue in "추천은" "추천:" "추천 :" "(추천" "（추천" "추천합니다" "를 추천" "을 추천" "제 추천" \
             "권장합니다" "를 권장" "을 권장" "권장은" "권장:" "(권장" \
             "i recommend" "i'd recommend" "i would recommend" "my recommendation" "(recommended" "recommended:" "recommendation:" \
             "i suggest" "i'd suggest" "i would suggest" "my suggestion" \
             "おすすめは" "おすすめします" "がおすすめ" "をおすすめ" "推奨は" "(推奨" "（推奨" "推奨します"; do
    [[ "$t" == *"$cue"* ]] && { hit=1; break; }
  done
  if (( ! hit )); then
    for cue in "알려 주세요" "알려주세요" "알려 주시면" "알려주시면" "말씀해 주세요" "말씀해주세요" "말씀해 주시면" "말씀해주시면" \
               "답해 주세요" "답해주세요" "여쭤" "여쭙" "let me know" "tell me" "教えてください" "お知らせください"; do
      [[ "$t" == *"$cue"* ]] || continue
      pre="${t%%"$cue"*}"
      sen="${pre##*. }"; sen="${sen##*! }"; sen="${sen##*\? }"; sen="${sen##*$'\n'}"; sen="${sen##*。}"
      case "$sen" in *"if "*|*"If "*|*필요하면*|*필요하시면*|*원하시면*|*있으면*|*언제든*|*얼마든*|*"anything else"*|*궁금한*) continue ;; esac
      hit=1; break
    done
  fi
  (( nc )) || shopt -u nocasematch
  printf '%s' "$hit"
}
