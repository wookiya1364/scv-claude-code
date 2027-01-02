#!/usr/bin/env bash
# lib/plan-link.sh — 계획 밖 요구를 다루는 순수부. 파일 읽기 · 쓰기는 scripts/plan-link.sh.
#
# 같은 목표의 요구는 기존 계획에 단계를 넣고(append), 다른 목표의 요구는 기존 계획 A 를 보류로 바꾸고
# 새 계획 B 에 "끝나면 A 로 돌아감"을 적는다(pause · link). B 가 끝나면 A 를 다시 진행 중으로 돌린다(resume).
# 모든 변경은 PLAN.md 의 `## 변경 이력` 에 한 줄씩 남아, 계획 파일 하나로 멈춤 · 이유 · 복귀가 보인다.
# bash 3.2(맥 기본)에서도 돈다 — mapfile · 연관 배열 · ${v,,} 를 쓰지 않는다.
# 계획 20261109-wookiya1364-plan-pause-and-return.

# @pure
# 역할: PLAN.md 글의 앞머리에서 한 칸의 값을 꺼낸다 — 칸이 없거나 앞머리가 없으면 빈 값
# 종류: 꺼내기
# 예: $'---\nstatus: paused\npaused_by: b\n---\n# a' "paused_by" → "b"
# 예: $'---\nstatus: paused\n---' "return_to" → ""
# 예: "# a" "status" → ""
scv_plan_fm_get() {
  local text="${1:-}" key="${2:-}" line n=0 v
  [[ "$text" == ---* ]] || return 0
  while IFS= read -r line; do
    n=$((n + 1))
    (( n == 1 )) && continue
    [[ "$line" == "---" ]] && return 0
    if [[ "$line" == "$key:"* ]]; then
      v="${line#"$key":}"; v="${v# }"; v="${v#\"}"; v="${v%\"}"
      printf '%s' "$v"
      return 0
    fi
  done <<< "$text"
}

# @pure
# 역할: PLAN.md 글의 앞머리에서 한 칸을 바꾼다 — 칸이 없으면 앞머리 끝(닫는 --- 바로 앞)에 새로 둔다
# 종류: 변환
# 예: $'---\nstatus: planned\n---\n# a' "status" "paused" → $'---\nstatus: paused\n---\n# a'
# 예: $'---\nstatus: paused\n---\n# a' "paused_by" "b" → $'---\nstatus: paused\npaused_by: b\n---\n# a'
# 예: "# a" "status" "paused" → "# a"
# 앞머리가 없으면(첫 줄이 --- 가 아니면) 글을 그대로 돌려준다.
scv_plan_fm_set() {
  local text="${1:-}" key="${2:-}" val="${3:-}" line out="" n=0 in_fm=0 has=0 placed=0 body
  [[ "$text" == ---* ]] || { printf '%s' "$text"; return 0; }
  [[ -n "$(scv_plan_fm_has "$text" "$key")" ]] && has=1
  # 줄은 += 로 붙이고 끝의 줄바꿈은 마지막 글자만 보고 뗀다 — out="$out…" 은 붙일 때마다 글 전체를 다시 펼치고,
  # ${text%줄바꿈} 은 줄바꿈으로 끝나지 않는 글을 처음까지 훑어, 글이 4배면 시간이 8배를 넘었다(아래 네 함수도 같다).
  body="$text"; [[ "${text: -1}" == $'\n' ]] && body="${text%?}"
  while IFS= read -r line; do
    n=$((n + 1))
    if (( n == 1 )); then out="$line"; in_fm=1; continue; fi
    if (( in_fm )); then
      if [[ "$line" == "---" ]]; then
        in_fm=0
        (( has || placed )) || { out="$out"$'\n'"$key: $val"; placed=1; }
      elif [[ "$line" == "$key:"* ]]; then
        line="$key: $val"
      fi
    fi
    out+=$'\n'"$line"
  done <<< "$body"
  [[ "$text" == *$'\n' ]] && out="$out"$'\n'
  printf '%s' "$out"
}

# @pure
# 역할: PLAN.md 글의 앞머리에 그 칸이 있으면 "1" 을 낸다 — 값이 비어 있어도 칸이 있으면 "1"
# 종류: 판정
# 예: $'---\nstatus: paused\nresume_at:\n---' "resume_at" → "1"
# 예: $'---\nstatus: paused\n---' "resume_at" → ""
# 예: "# a" "status" → ""
scv_plan_fm_has() {
  local text="${1:-}" key="${2:-}" line n=0
  [[ "$text" == ---* ]] || return 0
  while IFS= read -r line; do
    n=$((n + 1))
    (( n == 1 )) && continue
    [[ "$line" == "---" ]] && return 0
    [[ "$line" == "$key:"* ]] && { printf '1'; return 0; }
  done <<< "$text"
}

# @pure
# 역할: PLAN.md 글의 앞머리에서 한 칸의 줄을 지운다 — 칸이 없으면 글을 그대로 돌려준다
# 종류: 변환
# 예: $'---\nstatus: paused\npaused_by: b\n---\n# a' "paused_by" → $'---\nstatus: paused\n---\n# a'
# 예: $'---\nstatus: paused\n---' "paused_by" → $'---\nstatus: paused\n---'
# 예: "# a" "status" → "# a"
scv_plan_fm_drop() {
  local text="${1:-}" key="${2:-}" line out="" n=0 in_fm=0 body
  [[ "$text" == ---* ]] || { printf '%s' "$text"; return 0; }
  body="$text"; [[ "${text: -1}" == $'\n' ]] && body="${text%?}"
  while IFS= read -r line; do
    n=$((n + 1))
    if (( n == 1 )); then out="$line"; in_fm=1; continue; fi
    if (( in_fm )); then
      [[ "$line" == "---" ]] && in_fm=0
      (( in_fm )) && [[ "$line" == "$key:"* ]] && continue
    fi
    out+=$'\n'"$line"
  done <<< "$body"
  [[ "$text" == *$'\n' ]] && out="$out"$'\n'
  printf '%s' "$out"
}

# @pure
# 역할: PLAN.md 글의 `## 변경 이력` 절 끝에 사건 하나를 붙인다 — 첫 줄은 "- " 항목, 나머지 줄은 "  - " 하위 항목, 사건 사이는 빈 줄. 절이 없으면 `## Links` 앞(없으면 글 끝)에 새로 만든다
# 종류: 조립
# 예: $'# a\n\n## 변경 이력\n\n- 1\n\n## Links\n' $'2\n이유: x' → $'# a\n\n## 변경 이력\n\n- 1\n\n- 2\n  - 이유: x\n\n## Links\n'
# 예: $'# a\n\n## Links\n' "1" → $'# a\n\n## 변경 이력\n\n- 1\n\n## Links\n'
# 예: "# a" "1" → $'# a\n\n## 변경 이력\n\n- 1'
scv_plan_history_add() {
  local text="${1:-}" entry="${2:-}" line out="" first=1 in_hist=0 has_hist=0 has_links=0 pending="" done_ins=0 block="" el n=0 body
  while IFS= read -r el; do
    n=$((n + 1))
    if (( n == 1 )); then block="- $el"; else block="$block"$'\n'"  - $el"; fi
  done <<< "$entry"
  case "$text" in *$'\n'"## 변경 이력"*|"## 변경 이력"*) has_hist=1 ;; esac
  case "$text" in *$'\n'"## Links"*|"## Links"*) has_links=1 ;; esac
  body="$text"; [[ "${text: -1}" == $'\n' ]] && body="${text%?}"
  while IFS= read -r line; do
    if (( has_hist )); then
      if (( in_hist )) && (( ! done_ins )) && [[ "$line" == "## "* ]]; then
        out="$out"$'\n\n'"$block$pending"; pending=""; done_ins=1; in_hist=0
      elif (( in_hist )) && [[ -z "$line" ]]; then
        pending="$pending"$'\n'; continue
      elif (( in_hist )) && [[ -n "$pending" ]]; then
        out+="$pending"; pending=""
      fi
      [[ "$line" == "## 변경 이력" ]] && in_hist=1
    elif (( has_links )) && (( ! done_ins )) && [[ "$line" == "## Links" ]]; then
      if (( first )); then out=$'## 변경 이력\n\n'"$block"$'\n'; else out="$out"$'\n'"## 변경 이력"$'\n\n'"$block"$'\n'; fi
      done_ins=1
      out="$out"$'\n'"$line"; first=0; continue
    fi
    if (( first )); then out="$line"; first=0; else out+=$'\n'"$line"; fi
  done <<< "$body"
  if (( ! done_ins )); then
    if (( has_hist )); then
      out="$out"$'\n\n'"$block"
    else
      out="$out"$'\n\n'"## 변경 이력"$'\n\n'"$block"
    fi
  fi
  [[ "$text" == *$'\n' ]] && out="$out"$'\n'
  printf '%s' "$out"
}

# @pure
# 역할: PLAN.md 글의 Suggested path(옛 계획은 Steps) 단계를 "번호<탭>표시<탭>글" 줄로 꺼낸다 — 표시는 done · doing · blocked · 빈 값
# 종류: 꺼내기
# 예: $'## Suggested path\n\n1. [x] 준비 — a\n2. 만들기 — `b`\n\n## Links' → $'1\tdone\t준비 — a\n2\t\t만들기 — `b`'
# 예: $'## Steps\n1. 🔄 하기' → $'1\tdoing\t하기'
# 예: "# a" → ""
scv_plan_steps() {
  local text="${1:-}" line in_sec=0 out="" num rest mark
  local re='^([0-9]+)\. (.*)$'
  while IFS= read -r line; do
    if [[ "$line" == "## "* ]]; then
      in_sec=0
      [[ "$line" == "## Suggested path"* || "$line" == "## Steps"* ]] && in_sec=1
      continue
    fi
    (( in_sec )) || continue
    [[ "$line" =~ $re ]] || continue
    num="${BASH_REMATCH[1]}"; rest="${BASH_REMATCH[2]}"; mark=""
    case "$rest" in
      "[x] "*|"[X] "*) mark=done; rest="${rest:4}" ;;
      "✅ "*) mark=done; rest="${rest#✅ }" ;;
      "[~] "*) mark=doing; rest="${rest:4}" ;;
      "🔄 "*) mark=doing; rest="${rest#🔄 }" ;;
      "[!] "*) mark=blocked; rest="${rest:4}" ;;
      "⛔ "*) mark=blocked; rest="${rest#⛔ }" ;;
    esac
    [[ -n "$out" ]] && out="$out"$'\n'
    out="$out$num"$'\t'"$mark"$'\t'"$rest"
  done <<< "$text"
  printf '%s' "$out"
}

# @pure
# 역할: 계획에 새 단계를 붙여도 되는지 정한다 — 마지막 단계가 끝난 계획은 길이 끝난 것이라 붙이지 않는다(끝 표시는 가장 새 진행 줄의 "끝", 진행 줄이 없으면 단계 줄의 끝 표시)
# 종류: 판정/gate
# 예: $'## Suggested path\n\n1. [x] a\n2. b' → "pass"
# 예: $'## Suggested path\n\n1. [x] a\n2. [x] b' → "마지막 단계(2단계)가 끝난 계획이다"
# 예: $'## Suggested path\n\n1. a\n2. b\n\n## 변경 이력\n\n- **d 진행** — 2단계 시작: x\n- **d 진행** — 2단계 끝: y' → "마지막 단계(2단계)가 끝난 계획이다"
# 예: $'## Suggested path\n\n1. a\n2. b\n\n## 변경 이력\n\n- **d 진행** — 2단계 끝: y\n- **d 진행** — 2단계 시작: 다시' → "pass"
# 예: "# a" → "pass"
# <PLAN.md 글> → pass | 거절 까닭. 앞 단계가 열려 있어도 마지막 단계가 끝났으면 거절이다 — 길의 끝(끝 확인)을 지난 계획이다.
scv_plan_append_gate() {
  local text="${1:-}" steps last num mark line state=""
  steps="$(scv_plan_steps "$text")"
  [[ -n "$steps" ]] || { printf 'pass'; return 0; }
  last="${steps##*$'\n'}"
  num="${last%%$'\t'*}"; mark="${last#*$'\t'}"; mark="${mark%%$'\t'*}"
  local re="^- \*\*[^ ]+ 진행\*\* — ${num}단계 (시작|끝|막힘):"
  while IFS= read -r line; do
    [[ "$line" =~ $re ]] && state="${BASH_REMATCH[1]}"
  done <<< "$text"
  if [[ "$state" == "끝" || ( -z "$state" && "$mark" == done ) ]]; then
    printf '마지막 단계(%s단계)가 끝난 계획이다' "$num"
  else
    printf 'pass'
  fi
}

# @pure
# 역할: 계획의 단계마다 마지막 상태를 "번호<탭>상태" 줄로 낸다 — 상태는 변경 이력의 가장 새 진행 줄(시작 · 끝 · 막힘 · 확인 기다림), 진행 줄이 없으면 단계 줄의 표시(끝 · 시작 · 막힘), 그것도 없으면 없음
# 종류: 꺼내기/settle
# 예: $'## Suggested path\n\n1. a\n2. b\n\n## 변경 이력\n\n- **d 진행** — 1단계 끝: x\n- **d 진행** — 2단계 확인 기다림: y' → $'1\t끝\n2\t확인 기다림'
# 예: $'## Suggested path\n\n1. [x] a\n2. b' → $'1\t끝\n2\t없음'
# 예: $'## Suggested path\n\n1. a\n\n## 변경 이력\n\n- **d 진행** — 1단계 끝: x\n- **d 진행** — 1단계 시작: 다시' → $'1\t시작'
# 예: "# a" → ""
scv_plan_step_last() {
  local text="${1:-}" steps row num mark st line out="" re said=""
  steps="$(scv_plan_steps "$text")"
  [[ -n "$steps" ]] || return 0
  # 진행 줄만 먼저 골라 둔다 — 단계마다 글 전체를 다시 훑으면 이력이 긴 계획에서 초 단위로 느렸다
  while IFS= read -r line; do
    [[ "$line" == "- **"*" 진행** — "* ]] && said+="$line"$'\n'
  done <<< "$text"
  while IFS= read -r row; do
    num="${row%%$'\t'*}"; mark="${row#*$'\t'}"; mark="${mark%%$'\t'*}"
    case "$mark" in done) st=끝 ;; doing) st=시작 ;; blocked) st=막힘 ;; *) st=없음 ;; esac
    re="^- \*\*[^ ]+ 진행\*\* — ${num}단계 (시작|끝|막힘|확인 기다림):"
    while IFS= read -r line; do
      [[ "$line" =~ $re ]] && st="${BASH_REMATCH[1]}"
    done <<< "$said"
    [[ -n "$out" ]] && out+=$'\n'
    out+="$num"$'\t'"$st"
  done <<< "$steps"
  printf '%s' "$out"
}

# @pure
# 역할: 계획을 지금 어떻게 할지 정한다 — 단계가 모두 끝이면 "닫기"(사람에게 묻지 않고 완료로), 끝과 확인 기다림만 있으면 "확인 전 번호,번호"(만들기는 끝 — 완료로 보내고 볼 것은 따로 모은다), 끝 기록이 빠진 듯한 단계가 섞이면 "묻기 번호,번호"(모아서 묻는다), 하나라도 시작 · 막힘 · 없음이거나 단계가 없으면 "그대로"(할 일이 남은 계획은 닫지 않는다)
# 종류: 판정/settle
# 예: $'## Suggested path\n\n1. a\n2. b\n\n## 변경 이력\n\n- **d 진행** — 1단계 끝: x\n- **d 진행** — 2단계 끝: y' → "닫기"
# 예: $'## Suggested path\n\n1. a\n2. b\n3. c\n\n## 변경 이력\n\n- **d 진행** — 1단계 끝: x\n- **d 진행** — 2단계 확인 기다림: y\n- **d 진행** — 3단계 확인 기다림: z' → "확인 전 2,3"
# 예: $'## Suggested path\n\n1. a\n2. b\n\n## 변경 이력\n\n- **d 진행** — 1단계 끝: x\n- **d 진행** — 2단계 시작: y' → "그대로"
# 예: $'## Suggested path\n\n1. a\n2. b\n\n## 변경 이력\n\n- **d 진행** — 1단계 끝: x' → "그대로"
# 예: $'## Suggested path\n\n1. a\n2. b\n3. c\n\n## 변경 이력\n\n- **d 진행** — 1단계 시작: x\n- **d 진행** — 3단계 끝: z' → "묻기 1,2"
# 예: "# a" → "그대로"
scv_plan_settle_verdict() {
  local rows ask open=""
  rows="$(scv_plan_step_last "${1:-}")"
  [[ -n "$rows" ]] || { printf '그대로'; return 0; }
  # 낱말째 견준다 — 맥 기본 bash 3.2 는 대괄호 속 한글을 바르게 견주지 못한다
  case "$rows" in *$'\t'시작*|*$'\t'막힘*|*$'\t'없음*) open=yes ;; esac
  ask="$(scv_plan_ask_steps "$1")"
  if [[ -n "$ask" && -z "$open" ]]; then printf '확인 전 %s' "$ask"; elif [[ -n "$ask" ]]; then printf '묻기 %s' "$ask"; elif [[ -n "$open" ]]; then printf '그대로'; else printf '닫기'; fi
}

# @pure
# 역할: 단계가 모두 끝난 계획을 완료로 넘겨도 되는 상태인지 정한다 — 하는 중인 상태(planned · in_progress · testing)와 스크립트가 만든 계획(origin: auto)의 draft 는 pass, 그 밖은 넘기지 않는 까닭 한 줄
# 종류: 판정/settle
# 예: $'---\nstatus: in_progress\n---\n# a' → "pass"
# 예: $'---\nstatus: draft\norigin: auto\n---\n# a' → "pass"
# 예: $'---\nstatus: draft\n---\n# a' → "상태 칸이 'draft' 다 — planned · in_progress · testing 과, 스크립트가 만든 계획(origin: auto)의 draft 만 완료로 넘긴다"
# 예: $'---\nstatus: paused\norigin: auto\n---\n# a' → "보류된 계획이다(paused) — 다시 이어 간 뒤에 닫는다"
# 예: $'---\nstatus: done\n---\n# a' → "이미 닫힌 계획이다(done)"
# 예: "# a" → "상태(status) 칸이 없거나 비었다 — in_progress 로 적은 뒤 다시 한다"
scv_plan_settle_gate() {
  local text="${1:-}" status
  status="$(scv_plan_fm_get "$text" status)"
  [[ "$status" != draft || "$(scv_plan_fm_get "$text" origin)" != auto ]] || status=in_progress
  case "$status" in
    planned|in_progress|testing) printf 'pass' ;;
    paused) printf '보류된 계획이다(paused) — 다시 이어 간 뒤에 닫는다' ;;
    done|obsolete|superseded|archived) printf '이미 닫힌 계획이다(%s)' "$status" ;;
    "") printf '상태(status) 칸이 없거나 비었다 — in_progress 로 적은 뒤 다시 한다' ;;
    *) printf "상태 칸이 '%s' 다 — planned · in_progress · testing 과, 스크립트가 만든 계획(origin: auto)의 draft 만 완료로 넘긴다" "$status" ;;
  esac
}

# @pure
# 역할: 사람에게 확인받을 단계 번호를 "번호,번호"로 낸다 — 확인 기다림인 단계, 그리고 끝났다는 기록이 빠진 듯한 단계(시작만 있거나 기록이 없는데 번호가 더 큰 단계가 이미 끝이거나 확인 기다림). 맨 뒤쪽에 시작 · 막힘 · 없음이 남아 있으면 할 일이 남은 계획이라 빈 값
# 종류: 꺼내기/settle
# 예: $'## Suggested path\n\n1. a\n2. b\n3. c\n\n## 변경 이력\n\n- **d 진행** — 1단계 시작: x\n- **d 진행** — 3단계 끝: z' → "1,2"
# 예: $'## Suggested path\n\n1. a\n2. b\n3. c\n\n## 변경 이력\n\n- **d 진행** — 1단계 끝: x\n- **d 진행** — 2단계 확인 기다림: y\n- **d 진행** — 3단계 시작: z' → ""
# 예: $'## Suggested path\n\n1. a\n2. b\n\n## 변경 이력\n\n- **d 진행** — 1단계 끝: x\n- **d 진행** — 2단계 끝: y' → ""
# 예: "# a" → ""
scv_plan_ask_steps() {
  local rows row n st top=0 ask="" open=0
  rows="$(scv_plan_step_last "${1:-}")"
  [[ -n "$rows" ]] || return 0
  while IFS= read -r row; do
    n="${row%%$'\t'*}"; st="${row#*$'\t'}"
    [[ "$st" == 끝 || "$st" == "확인 기다림" ]] && top="$n"
  done <<< "$rows"
  while IFS= read -r row; do
    n="${row%%$'\t'*}"; st="${row#*$'\t'}"
    case "$st" in
      "확인 기다림") ask="$ask${ask:+,}$n" ;;
      끝) ;;
      *) if (( n < top )); then ask="$ask${ask:+,}$n"; else open=1; fi ;;
    esac
  done <<< "$rows"
  (( open )) || printf '%s' "$ask"
}

# @pure
# 역할: 계획을 완료로 넘긴다 — status 를 done 으로 바꾸고 변경 이력에 "완료" 한 줄을 붙인다(보관은 하지 않는다). 셋째 값은 그 줄에 적을 까닭이고, 비면 모든 단계가 끝난 것이다
# 종류: 변환
# 예: $'---\nstatus: in_progress\n---\n# a' "2026-12-22" → $'---\nstatus: done\n---\n# a\n\n## 변경 이력\n\n- **2026-12-22 완료** — 모든 단계가 끝나 완료로 넘김'
# 예: "# a" "2026-12-22" "사람이 확인해" → $'# a\n\n## 변경 이력\n\n- **2026-12-22 완료** — 사람이 확인해 완료로 넘김'
scv_plan_mark_settled() {
  local text="${1:-}" day="${2:-}" why="${3:-모든 단계가 끝나}" out
  out="$(scv_plan_fm_set "$text" status done; printf x)"; out="${out%x}"
  scv_plan_history_add "$out" "**$day 완료** — $why 완료로 넘김"
}

# @pure
# 역할: 만들기가 끝나고 사람의 확인만 남은 계획을 완료로 넘긴다 — status 를 done 으로 바꾸고, 아직 안 본 단계 번호를 look 칸에 적고, 변경 이력에 사람이 확인하기 전임을 밝힌 "완료" 한 줄을 붙인다. 볼 것이 적힌 확인 기다림 줄은 그대로 둔다. 받는 값은 글 · 단계 번호들 · 날짜
# 종류: 변환/settle
# 예: $'---\nstatus: in_progress\n---\n# a' "2,3" "2026-12-22" → $'---\nstatus: done\nlook: 2,3\n---\n# a\n\n## 변경 이력\n\n- **2026-12-22 완료** — 만들기 끝 · 사람 확인 전(2,3단계)'
scv_plan_mark_look() {
  local text="${1:-}" steps="${2:-}" day="${3:-}"
  text="$(scv_plan_fm_set "$text" status done; printf x)"; text="${text%x}"
  text="$(scv_plan_fm_set "$text" look "$steps"; printf x)"; text="${text%x}"
  scv_plan_history_add "$text" "**$day 완료** — 만들기 끝 · 사람 확인 전(${steps}단계)"
}

# @pure
# 역할: 완료된 계획에서 사람이 아직 안 본 단계 번호(look 칸)를 낸다 — 완료가 아니거나 볼 것이 없으면 빈 값
# 종류: 꺼내기/settle
# 예: $'---\nstatus: done\nlook: 2,3\n---\n# a' → "2,3"
# 예: $'---\nstatus: in_progress\nlook: 2,3\n---\n# a' → ""
# 예: $'---\nstatus: done\n---\n# a' → ""
scv_plan_look_steps() {
  [[ "$(scv_plan_fm_get "${1:-}" status)" == done ]] || return 0
  scv_plan_fm_get "$1" look
}

# @deterministic
# 역할: 이 계획의 일을 맡은 에이전트가 아직 도는지 지휘 장부의 줄로 본다 — 돌면 "yes", 없으면 "no". 맡은 에이전트는 장부에서 지금 이 계획을 받은 것과, 계획에 기록을 적었고 아직 다른 계획을 받지 않은 것이다. 뒤에서 도는 일을 기다린다며 끝난 에이전트는 도는 것이고, 하루 넘게 소식이 없거나 사람이 손으로 적은 띄움 줄뿐이면 도는 것으로 보지 않는다. 받는 값: 계획 글 · 계획 이름 · 장부 줄 · 지금 시각(초)
# 종류: 판정/settle
# 예: "" P $'launch\t1\ts\tA\tP\t-\t일\t-\tauto' 9 → "yes"
# 예: "" P $'launch\t1\ts\tA\tP\t-\t일\t-\tauto\nend\t3\ts\tA\tP\t-\tauto\t-\t고침' 9 → "no"
# 예: "" P $'launch\t1\ts\tA\tP\t-\t일\t-\tauto\nend\t3\ts\tA\tP\t-\tauto\tsaid:wait\t기다림' 9 → "yes"
# 예: "" P $'launch\t1\ts\tA\tP\t-\t일\t-\tauto' 99999 → "no"
# 예: "" P $'launch\t1\ts\tA\tP\t-\t일\t-\t-' 9 → "no"
# 예: "  - 에이전트: A" P $'launch\t1\ts\tA\ttemp-1\t-\t일\t-\tauto' 9 → "yes"
# 예: "  - 에이전트: A" P $'launch\t1\ts\tA\tP\t-\t일\t-\tauto\nmade\t2\ts\tA\tQ\t-\t-\t-\t-' 9 → "no"
# 예: "" P "" 9 → "no"
scv_plan_busy() {
  printf '%s\n\034\n%s\n' "${1:-}" "${3:-}" | LC_ALL=C awk -F'\t' -v slug="${2:-}" -v now="${4:-0}" '
    $0 == "\034" { ledger = 1; next }
    !ledger { if ($0 ~ /^  - 에이전트: [A-Za-z0-9_-]+$/) { sub(/^  - 에이전트: /, ""); wrote[$0] = 1 }; next }
    $4 == "" || $4 == "-" { next }
    { news[$4] = $2 }
    $1 == "launch" || $1 == "made" { at[$4] = $5 }
    $1 == "launch" { run[$4] = ($9 == "auto" || $9 == "session") }
    $1 == "resume" { run[$4] = 1 }
    $1 == "end" { run[$4] = ($8 == "said:wait") }
    $1 == "close" { run[$4] = 0 }
    END {
      for (a in run) if (run[a] && ((now - news[a] <= 86400)) && (at[a] == slug || ((a in wrote) && at[a] ~ /^(-|temp-.*)?$/))) busy = 1
      printf "%s", busy ? "yes" : "no"
    }' 2>/dev/null
}

# @pure
# 역할: 단계를 시작했거나 끝냈는데 계획이 아직 planned 면 in_progress 로 바꾼다 — 진행 줄도 단계 표시도 없으면(시작도 안 한 계획) 그대로 두고, 다른 상태도 그대로
# 종류: 변환
# 예: $'---\nstatus: planned\n---\n# a\n\n- **d 진행** — 1단계 시작: x' → $'---\nstatus: in_progress\n---\n# a\n\n- **d 진행** — 1단계 시작: x'
# 예: $'---\nstatus: planned\n---\n## Steps\n1. [x] a\n2. b' → $'---\nstatus: in_progress\n---\n## Steps\n1. [x] a\n2. b'
# 예: $'---\nstatus: planned\n---\n## Steps\n1. a\n2. b' → $'---\nstatus: planned\n---\n## Steps\n1. a\n2. b'
# 예: $'---\nstatus: paused\n---\n- **d 진행** — 1단계 시작: x' → $'---\nstatus: paused\n---\n- **d 진행** — 1단계 시작: x'
# 예: "# a" → "# a"
scv_plan_status_up() {
  local text="${1:-}" line up="" re='^- \*\*[^ ]+ 진행\*\* — [0-9]+[a-z]?단계 (시작|끝|막힘|확인 기다림):'
  if [[ "$(scv_plan_fm_get "$text" status)" == planned ]]; then
    while IFS= read -r line; do [[ "$line" =~ $re ]] && { up=1; break; }; done <<< "$text"
    [[ -n "$up" ]] || case "$(scv_plan_step_last "$text")" in *$'\t'끝*|*$'\t'시작*|*$'\t'막힘*) up=1 ;; esac
  fi
  if [[ -n "$up" ]]; then scv_plan_fm_set "$text" status in_progress; else printf '%s' "$text"; fi
}

# @pure
# 역할: 스크립트가 저절로 만든 계획(origin: auto)인데 적힌 단계가 하나도 없으면 그 상태(status)를 낸다 — 단계가 있거나 사람이 쓴 계획이면 빈 값
# 종류: 판정/settle
# 예: $'---\nstatus: draft\norigin: auto\n---\n# a' → "draft"
# 예: $'---\nstatus: draft\norigin: auto\n---\n## Suggested path\n\n1. a' → ""
# 예: $'---\nstatus: draft\n---\n# a' → ""
scv_plan_auto_bare() {
  [[ "$(scv_plan_fm_get "${1:-}" origin)" == auto && -z "$(scv_plan_steps "$1")" ]] || return 0
  scv_plan_fm_get "$1" status
}

# @deterministic
# 역할: 단계가 없는 자동 계획의 일이 끝났는지 지휘 장부의 줄로 정한다. 맡은 에이전트(계획의 "에이전트:" 줄에 적힌 것과, 장부에서 이 계획을 받은 것)가 모두 할 일을 마치고 끝났으면 "닫기", 하나라도 돌거나 뒤에서 도는 일을 기다리면 "도는 중", 할 일을 남기고 끝났거나 하루 넘게 소식이 없거나 사람의 확인을 기다리면 "남음 까닭", 장부에 없으면 "모름 까닭". 다른 계획으로 옮겨 간 에이전트는 이 계획에 남긴 일이 없는 것이다. "닫기" 밑의 줄들은 에이전트의 마지막 말이다(끝 갈래가 적히지 않은 옛 줄이 있어 부르는 쪽이 말로 한 번 더 본다). 받는 값: 계획 글 · 계획 이름 · 장부 줄 · 지금 시각(초)
# 종류: 판정/settle
# 예: "  - 에이전트: A" P $'launch\t1\ts\tA\ttemp-1\t-\t일\t-\tauto\nmade\t2\ts\tA\tP\t-\t-\t-\t-\nend\t3\ts\tA\ttemp-1\t-\tauto\t-\t고침' 9 → $'닫기\n고침'
# 예: "  - 에이전트: A" P $'made\t2\ts\tA\tP\t-\t-\t-\t-\nend\t3\ts\tA\tP\t-\tauto\t-\t고침\nresume\t4\ts\tA\tP\t-\tresumed\t-\t또' 9 → "도는 중"
# 예: "  - 에이전트: A" P $'made\t2\ts\tA\tP\t-\t-\t-\t-\nend\t3\ts\tA\tP\t-\tauto\tsaid:wait\t기다림' 9 → "도는 중"
# 예: "  - 에이전트: A" P $'made\t2\ts\tA\tP\t-\t-\t-\t-\nend\t3\ts\tA\tP\t-\tauto\tsaid:wait\t기다림' 99999 → "남음 하루 넘게 소식이 없는 에이전트가 있음"
# 예: "  - 에이전트: A" P $'made\t2\ts\tA\tP\t-\t-\t-\t-\nend\t3\ts\tA\tP\t-\tauto\tsaid:left\t둘이 남음' 9 → "남음 에이전트의 마지막 말: 둘이 남음"
# 예: "" P $'made\t2\ts\tA\tP\t-\t-\t-\t-\nmade\t3\ts\tA\tQ\t-\t-\t-\t-\nend\t4\ts\tA\tQ\t-\tauto\tsaid:left\t남음' 9 → "닫기"
# 예: $'- **d 진행** — 1단계 확인 기다림: x\n  - 에이전트: A' P $'made\t2\ts\tA\tP\t-\t-\t-\t-\nend\t3\ts\tA\tP\t-\tauto\t-\t보냄' 9 → "남음 1단계 확인 기다림"
# 예: "  - 에이전트: A" P "" 9 → "모름 맡은 에이전트가 끝났는지 지휘 장부에 없다"
scv_plan_auto_verdict() {
  printf '%s\n\034\n%s\n' "${1:-}" "${3:-}" | LC_ALL=C awk -F'\t' -v slug="${2:-}" -v now="${4:-0}" '
    function take(a) { if (!(a in mine)) { mine[a] = 1; ids[++n] = a } }
    $0 == "\034" { ledger = 1; next }
    !ledger && /^  - 에이전트: [A-Za-z0-9_-]+$/ { sub(/^  - 에이전트: /, ""); take($0); next }
    !ledger && /^- \*\*[^*]* 진행\*\* — [0-9]/ {
      sub(/^- \*\*[^*]* 진행\*\* — /, ""); step = $0 + 0; sub(/^[0-9]+[a-z]?단계 /, "")
      if (step in held) delete held[step]
      if (/^확인 기다림:/) held[step] = "확인 기다림"
      if (/^막힘:/) held[step] = "막힘"
    }
    !ledger || $4 == "" || $4 == "-" { next }
    { a = $4; known[a] = 1; news[a] = $2 }
    $1 == "launch" || $1 == "made" {
      at[a] = $5
      # 훅이 적은 띄움 줄만 센다 — 손으로 적은 줄의 이름은 끝 줄이 오지 않는 이름일 수 있다
      if ($5 == slug && ($1 == "made" || $9 == "auto" || $9 == "session")) take(a)
    }
    $1 == "launch" || $1 == "resume" { run[a] = 1; stop[a] = "" }
    $1 == "stop" { stop[a] = $7 }
    $1 == "permit" || $1 == "refuse" { stop[a] = "" }
    $1 == "end" { run[a] = 0; said[a] = $8; word[a] = $9 }
    $1 == "close" { run[a] = 0; stop[a] = ""; said[a] = "-"; word[a] = "닫힘" }
    END {
      for (i = 1; ((i <= n)); i++) {
        a = ids[i]
        if (!known[a]) { lost = 1; continue }
        if (!run[a] && at[a] != "" && at[a] != slug && at[a] !~ /^(-|temp-.*)$/) continue
        if (run[a] || said[a] == "said:wait") {
          if ((now - news[a] > 86400)) left = "하루 넘게 소식이 없는 에이전트가 있음"; else busy = 1
        } else if (stop[a] != "") left = "허가를 기다림: " stop[a]
        else if (word[a] == "" || word[a] == "-" || word[a] == "auto") left = "끝 보고 없이 끝난 에이전트가 있음"
        else if (said[a] ~ /^said:/) left = "에이전트의 마지막 말: " word[a]
        else if (word[a] != "닫힘") words = words "\n" word[a]
      }
      for (step in held) if (first == "" || ((step + 0 < first + 0))) first = step
      if (first != "" && left == "") left = first "단계 " held[first]
      if (busy) printf "도는 중"
      else if (left != "") printf "남음 %s", left
      else if (lost || !n) printf "모름 맡은 에이전트가 끝났는지 지휘 장부에 없다"
      else printf "닫기%s", words
    }' 2>/dev/null
}

# @pure
# 역할: 닫힌 계획에 할 일이 다시 생겼을 때 다시 연다 — 완료(done)를 단계가 아직 없는 자동 계획(origin: auto)이면 draft 로, 그 밖이면 in_progress 로 되돌리고, 안 본 단계(look) 칸을 지운다. 다른 상태는 글을 그대로 낸다
# 종류: 변환/settle
# 예: $'---\nstatus: done\n---\n# a' → $'---\nstatus: in_progress\n---\n# a'
# 예: $'---\nstatus: done\norigin: auto\n---\n# a' → $'---\nstatus: draft\norigin: auto\n---\n# a'
# 예: $'---\nstatus: done\norigin: auto\n---\n## Suggested path\n\n1. a' → $'---\nstatus: in_progress\norigin: auto\n---\n## Suggested path\n\n1. a'
# 예: $'---\nstatus: done\nlook: 2\n---\n# a' → $'---\nstatus: in_progress\n---\n# a'
# 예: $'---\nstatus: paused\n---\n# a' → $'---\nstatus: paused\n---\n# a'
scv_plan_reopen() {
  local text="${1:-}" back=in_progress
  if [[ "$(scv_plan_fm_get "$text" status)" != done ]]; then printf '%s' "$text"; return 0; fi
  [[ -z "$(scv_plan_auto_bare "$text")" ]] || back=draft
  text="$(scv_plan_fm_drop "$text" look; printf x)"; text="${text%x}"
  scv_plan_fm_set "$text" status "$back"
}

# @pure
# 역할: 에이전트의 일이 끝나 저절로 닫힌 자동 계획(단계 없음)을 다시 열고 변경 이력에 "다시 엶" 한 줄을 붙인다 — 사람이 확인해 닫은 것과 그 밖의 계획은 글을 그대로 낸다
# 종류: 변환/settle
# 예: $'---\nstatus: done\norigin: auto\n---\n## 변경 이력\n\n- **d 완료** — 맡은 에이전트의 일이 모두 끝나 완료로 넘김' "e" → $'---\nstatus: draft\norigin: auto\n---\n## 변경 이력\n\n- **d 완료** — 맡은 에이전트의 일이 모두 끝나 완료로 넘김\n\n- **e 다시 엶** — 맡은 에이전트의 일이 아직 끝나지 않음'
# 예: $'---\nstatus: done\norigin: auto\n---\n- **d 완료** — 사람이 확인해 완료로 넘김' "e" → $'---\nstatus: done\norigin: auto\n---\n- **d 완료** — 사람이 확인해 완료로 넘김'
# 예: $'---\nstatus: done\n---\n- **d 완료** — 맡은 에이전트의 일이 모두 끝나 완료로 넘김' "e" → $'---\nstatus: done\n---\n- **d 완료** — 맡은 에이전트의 일이 모두 끝나 완료로 넘김'
scv_plan_auto_reopen() {
  local text="${1:-}" line by="" out
  if [[ "$(scv_plan_auto_bare "$text")" == done ]]; then
    while IFS= read -r line; do [[ "$line" == "- **"*" 완료** — "* ]] && by="$line"; done <<< "$text"
  fi
  if [[ "$by" != *"맡은 에이전트의 일이 모두 끝나"* ]]; then printf '%s' "$text"; return 0; fi
  out="$(scv_plan_reopen "$text"; printf x)"
  scv_plan_history_add "${out%x}" "**${2:-} 다시 엶** — 맡은 에이전트의 일이 아직 끝나지 않음"
}

# @pure
# 역할: 사람이 확인했다고 한 계획의 확인받을 단계(확인 기다림 · 끝 기록이 빠진 듯한 단계)마다 "끝" 진행 줄을 붙인다 — 그 단계가 끝으로 바뀐다
# 종류: 변환
# 예: $'## Suggested path\n\n1. a\n2. b\n\n## 변경 이력\n\n- **d 진행** — 1단계 끝: x\n- **d 진행** — 2단계 확인 기다림: y' "2026-12-22" → $'## Suggested path\n\n1. a\n2. b\n\n## 변경 이력\n\n- **d 진행** — 1단계 끝: x\n- **d 진행** — 2단계 확인 기다림: y\n\n- **2026-12-22 진행** — 2단계 끝: 사람이 확인함'
# 예: $'## Suggested path\n\n1. a' "2026-12-22" → $'## Suggested path\n\n1. a'
scv_plan_accept_review() {
  local text="${1:-}" day="${2:-}" ask n
  ask="$(scv_plan_ask_steps "$text")"
  [[ -n "$ask" ]] || { printf '%s' "$text"; return 0; }
  while IFS= read -r n; do
    text="$(scv_plan_history_add "$text" "**$day 진행** — ${n}단계 끝: 사람이 확인함"; printf x)"; text="${text%x}"
  done <<< "${ask//,/$'\n'}"
  printf '%s' "$text"
}

# @pure
# 역할: 단계가 하나도 없는 계획에 첫 단계를 적는다 — 비어 있는 Suggested path(옛 계획은 Steps) 절이 있으면 그 머리 바로 밑에, 없으면 절을 새로 만들어 `## 변경 이력` 앞(없으면 `## Links` 앞, 그것도 없으면 글 끝)에 둔다
# 종류: 변환
# 예: $'# a\n\n## 변경 이력\n\n- 1\n\n## Links\n' "b" → $'# a\n\n## Suggested path\n\n1. b\n\n## 변경 이력\n\n- 1\n\n## Links\n'
# 예: $'# a\n\n## Suggested path\n\n## Links\n' "b" → $'# a\n\n## Suggested path\n\n1. b\n\n## Links\n'
# 예: "# a" "b" → $'# a\n\n## Suggested path\n\n1. b'
scv_plan_first_step() {
  local text=$'\n'"${1:-}" step="${2:-}" at="" mark pre post end=""
  for mark in "## Suggested path" "## Steps" "## 변경 이력" "## Links"; do
    [[ "$text" == *$'\n'"$mark"* ]] && { at="$mark"; break; }
  done
  if [[ -z "$at" ]]; then
    [[ "$text" == *$'\n' ]] && { text="${text%?}"; end=$'\n'; }
    printf '%s' "${text#?}"$'\n\n'"## Suggested path"$'\n\n'"1. $step$end"
    return 0
  fi
  pre="${text%%$'\n'"$at"*}"$'\n'; pre="${pre#?}"; post="${text#*$'\n'"$at"}"
  case "$at" in
    "## Suggested path"|"## Steps")
      at="$at${post%%$'\n'*}"; [[ "$post" == *$'\n'* ]] && post=$'\n'"${post#*$'\n'}" || post=""
      printf '%s' "$pre$at"$'\n\n'"1. $step$post" ;;
    *) printf '%s' "$pre## Suggested path"$'\n\n'"1. $step"$'\n\n'"$at$post" ;;
  esac
}

# @pure
# 역할: Suggested path 의 after 번 단계 뒤에 새 단계를 끼우고 뒤 단계 번호를 하나씩 민다 — after 가 마지막 번호 이상이면 맨 끝, 0 이면 맨 앞. 단계가 하나도 없는 계획이면 첫 단계로 적는다(절이 없으면 만든다)
# 종류: 변환
# 예: $'## Suggested path\n\n1. [x] a\n2. b\n\n## Links' 1 "c" → $'## Suggested path\n\n1. [x] a\n2. c\n3. b\n\n## Links'
# 예: $'## Suggested path\n1. a' 5 "c" → $'## Suggested path\n1. a\n2. c'
# 예: $'## Suggested path\n1. a' 0 "c" → $'## Suggested path\n1. c\n2. a'
# 예: $'# a\n\n## Links' 2 "c" → $'# a\n\n## Suggested path\n\n1. c\n\n## Links'
# 단계 글은 바꾸지 않는다 — 번호만 민다. 끝난 단계([x])도 글은 그대로다.
scv_plan_insert_step() {
  local text="${1:-}" after="${2:-0}" step="${3:-}" line out="" first=1 in_sec=0 last=0 num rest body
  local re='^([0-9]+)\. (.*)$'
  local row
  while IFS= read -r row; do [[ -n "$row" ]] && last="${row%%$'\t'*}"; done <<< "$(scv_plan_steps "$text")"
  (( last )) || { scv_plan_first_step "$text" "$step"; return 0; }
  (( after > last )) && after="$last"
  body="$text"; [[ "${text: -1}" == $'\n' ]] && body="${text%?}"
  while IFS= read -r line; do
    if [[ "$line" == "## "* ]]; then
      in_sec=0
      [[ "$line" == "## Suggested path"* || "$line" == "## Steps"* ]] && in_sec=1
    elif (( in_sec )) && [[ "$line" =~ $re ]]; then
      num="${BASH_REMATCH[1]}"; rest="${BASH_REMATCH[2]}"
      if (( after == 0 && num == 1 )); then
        line="1. $step"$'\n'"2. $rest"
      elif (( num > after )); then
        line="$((num + 1)). $rest"
      elif (( num == after )); then
        line="$line"$'\n'"$((after + 1)). $step"
      fi
    fi
    if (( first )); then out="$line"; first=0; else out+=$'\n'"$line"; fi
  done <<< "$body"
  [[ "$text" == *$'\n' ]] && out="$out"$'\n'
  printf '%s' "$out"
}

# @pure
# 역할: 단계를 after 번 뒤에 끼운 뒤, 변경 이력의 진행 줄("- **날짜 진행** — M단계 …")에서 M 이 after 보다 크면 M+1 로 민다 — 옛 진행 기록이 새 단계에 붙지 않게(0.87.4). 진행 줄이 아닌 줄은 그대로
# 종류: 변환
# 예: $'- **d 진행** — 3a단계 막힘: k\n- **d 진행** — 2단계 끝: j' 2 → $'- **d 진행** — 4a단계 막힘: k\n- **d 진행** — 2단계 끝: j'
# 예: $'- **d 추가** — 1단계 뒤에 새 단계' 0 → $'- **d 추가** — 1단계 뒤에 새 단계'
# 예: $'# a\n본문 3단계' 1 → $'# a\n본문 3단계'
scv_plan_shift_progress() {
  local text="${1:-}" after="${2:-0}" line out="" first=1 head num tail body
  local re='^(- \*\*[^*]* 진행\*\* — )([0-9]+)([a-z]?단계 .*)$'
  body="$text"; [[ "${text: -1}" == $'\n' ]] && body="${text%?}"
  while IFS= read -r line; do
    if [[ "$line" =~ $re ]]; then
      head="${BASH_REMATCH[1]}"; num="${BASH_REMATCH[2]}"; tail="${BASH_REMATCH[3]}"
      (( num > after )) && line="$head$((num + 1))$tail"
    fi
    if (( first )); then out="$line"; first=0; else out+=$'\n'"$line"; fi
  done <<< "$body"
  [[ "$text" == *$'\n' ]] && out="$out"$'\n'
  printf '%s' "$out"
}

# @pure
# 역할: 끝난 단계 n 의 요건이 바뀌었을 때 맨 끝에 붙일 "다시 하기" 단계 글을 만든다 — 원래 단계의 " — " 뒤 꼬리는 그대로 둔다
# 종류: 조립
# 예: $'## Suggested path\n1. [x] 검사 추가 — `checkA`\n2. b' 1 → $'다시 하기: 검사 추가 — `checkA`'
# 예: $'## Suggested path\n1. [x] 준비' 1 → "다시 하기: 준비 — 1단계를 바뀐 요건으로 다시 함"
# 예: $'## Suggested path\n1. a' 3 → ""
scv_plan_redo_step() {
  local text="${1:-}" n="${2:-}" row rest name tail
  local found="" r2
  while IFS= read -r r2; do [[ "${r2%%$'\t'*}" == "$n" ]] && { found="$r2"; break; }; done <<< "$(scv_plan_steps "$text")"
  row="$found"
  [[ -n "$row" ]] || return 0
  rest="${row#*$'\t'}"; rest="${rest#*$'\t'}"
  if [[ "$rest" == *" — "* ]]; then
    name="${rest%% — *}"; tail="${rest#* — }"
  else
    name="$rest"; tail="${n}단계를 바뀐 요건으로 다시 함"
  fi
  printf '다시 하기: %s — %s' "$name" "$tail"
}

# @pure
# 역할: 계획 A 를 보류로 바꾼다 — status: paused · paused_by · resume_at 칸과 변경 이력 "보류" 사건 하나(먼저 할 계획 제목 · 다시 시작 단계 · 이유)
# 종류: 변환
# 예: $'---\nstatus: in_progress\n---\n# a' "b" "로그 정리" 2 "2026-11-09" "다른 목표" → $'---\nstatus: paused\npaused_by: b\nresume_at: 2\n---\n# a\n\n## 변경 이력\n\n- **2026-11-09 보류** — 먼저 할 계획: 로그 정리\n  - 다시 시작: 2단계부터\n  - 이유: 다른 목표'
# 예: "# a" "b" "b" 1 "2026-11-09" "x" → $'# a\n\n## 변경 이력\n\n- **2026-11-09 보류** — 먼저 할 계획: b\n  - 다시 시작: 1단계부터\n  - 이유: x'
scv_plan_mark_pause() {
  local text="${1:-}" by="${2:-}" title="${3:-}" at="${4:-}" day="${5:-}" why="${6:-}"
  text="$(scv_plan_fm_set "$text" status paused; printf x)"; text="${text%x}"
  text="$(scv_plan_fm_set "$text" paused_by "$by"; printf x)"; text="${text%x}"
  text="$(scv_plan_fm_set "$text" resume_at "$at"; printf x)"; text="${text%x}"
  scv_plan_history_add "$text" "**$day 보류** — 먼저 할 계획: $title"$'\n'"다시 시작: ${at}단계부터"$'\n'"이유: $why"
}

# @pure
# 역할: 새 계획 B 에 끝나면 돌아갈 계획 A 를 적는다 — return_to 칸과 변경 이력 "연결" 사건 하나(돌아갈 계획 제목 · 이유)
# 종류: 변환
# 예: $'---\nstatus: planned\n---\n# b' "a" "결제 화면" "2026-11-09" "다른 목표" → $'---\nstatus: planned\nreturn_to: a\n---\n# b\n\n## 변경 이력\n\n- **2026-11-09 연결** — 끝나면 돌아갈 계획: 결제 화면\n  - 이유: 다른 목표'
# 예: "# b" "a" "a" "2026-11-09" "x" → $'# b\n\n## 변경 이력\n\n- **2026-11-09 연결** — 끝나면 돌아갈 계획: a\n  - 이유: x'
scv_plan_link_return() {
  local text="${1:-}" to="${2:-}" title="${3:-}" day="${4:-}" why="${5:-}"
  text="$(scv_plan_fm_set "$text" return_to "$to"; printf x)"; text="${text%x}"
  scv_plan_history_add "$text" "**$day 연결** — 끝나면 돌아갈 계획: $title"$'\n'"이유: $why"
}

# @pure
# 역할: 새 계획 B 에 나온 곳(하던 계획 A)을 적는다 — came_from 칸과 변경 이력 "연결" 사건 하나(나온 곳의 제목 · 이유). A 는 멈추지 않는다
# 종류: 변환
# 예: $'---\nstatus: planned\n---\n# b' "a" "결제 화면" "2026-12-16" "함께 돈다" → $'---\nstatus: planned\ncame_from: a\n---\n# b\n\n## 변경 이력\n\n- **2026-12-16 연결** — 나온 곳: 결제 화면\n  - 이유: 함께 돈다'
# 예: "# b" "a" "a" "2026-12-16" "x" → $'# b\n\n## 변경 이력\n\n- **2026-12-16 연결** — 나온 곳: a\n  - 이유: x'
scv_plan_link_origin() {
  local text="${1:-}" from="${2:-}" title="${3:-}" day="${4:-}" why="${5:-}"
  text="$(scv_plan_fm_set "$text" came_from "$from"; printf x)"; text="${text%x}"
  scv_plan_history_add "$text" "**$day 연결** — 나온 곳: $title"$'\n'"이유: $why"
}

# @pure
# 역할: 하던 계획 A 에 여기서 나온 계획 B 를 변경 이력 "갈래" 사건 하나로 적는다 — 상태와 머리 칸은 그대로 둔다
# 종류: 변환
# 예: "# a" "로그 정리" "2026-12-16" "x" → $'# a\n\n## 변경 이력\n\n- **2026-12-16 갈래** — 여기서 나온 계획: 로그 정리\n  - 이유: x'
scv_plan_note_offshoot() {
  local text="${1:-}" title="${2:-}" day="${3:-}" why="${4:-}"
  scv_plan_history_add "$text" "**$day 갈래** — 여기서 나온 계획: $title"$'\n'"이유: $why"
}

# @pure
# 역할: 보류였던 계획 A 를 진행 중으로 되돌린다 — paused_by · resume_at 칸을 지우고 변경 이력 "재개" 사건 하나(끝난 계획 제목 · 다시 시작 단계)
# 종류: 변환
# 예: $'---\nstatus: paused\npaused_by: b\nresume_at: 2\n---\n# a' "로그 정리" "2026-11-10" → $'---\nstatus: in_progress\n---\n# a\n\n## 변경 이력\n\n- **2026-11-10 재개** — 끝난 계획: 로그 정리\n  - 다시 시작: 2단계부터'
# 예: $'---\nstatus: paused\n---\n# a' "b" "2026-11-10" → $'---\nstatus: in_progress\n---\n# a\n\n## 변경 이력\n\n- **2026-11-10 재개** — 끝난 계획: b\n  - 다시 시작: 1단계부터'
scv_plan_mark_resume() {
  local text="${1:-}" title="${2:-}" day="${3:-}" at
  at="$(scv_plan_fm_get "$text" resume_at)"; [[ -n "$at" ]] || at=1
  text="$(scv_plan_fm_set "$text" status in_progress; printf x)"; text="${text%x}"
  text="$(scv_plan_fm_drop "$text" paused_by; printf x)"; text="${text%x}"
  text="$(scv_plan_fm_drop "$text" resume_at; printf x)"; text="${text%x}"
  scv_plan_history_add "$text" "**$day 재개** — 끝난 계획: $title"$'\n'"다시 시작: ${at}단계부터"
}

# @pure
# 역할: `## Goals / Non-Goals` 절에서 Goals 또는 Non-Goals 아래 항목들을 한 줄씩 꺼낸다
# 종류: 꺼내기
# 예: $'## Goals / Non-Goals\n\n- **Goals**\n  - 가\n- **Non-Goals**\n  - 나\n  - 다\n\n## X' "Non-Goals" → $'나\n다'
# 예: $'## Goals / Non-Goals\n- **Goals**\n  - 가' "Goals" → "가"
# 예: "# a" "Goals" → ""
scv_plan_goal_items() {
  local text="${1:-}" which="${2:-Goals}" line in_sec=0 in_list=0 out="" item
  while IFS= read -r line; do
    if [[ "$line" == "## "* ]]; then
      in_sec=0; in_list=0
      [[ "$line" == "## Goals"* ]] && in_sec=1
      continue
    fi
    (( in_sec )) || continue
    case "$line" in
      "- **$which**"*) in_list=1; continue ;;
      "- **"*) in_list=0; continue ;;
    esac
    (( in_list )) || continue
    [[ "$line" =~ ^[[:space:]]+-[[:space:]]+(.*)$ ]] || continue
    item="${BASH_REMATCH[1]}"
    [[ -n "$out" ]] && out="$out"$'\n'
    out="$out$item"
  done <<< "$text"
  printf '%s' "$out"
}

# @pure
# 역할: 요건 글 하나를 맞대기 좋게 다듬는다 — 끝의 부정 말(안 함 · 하지 않음 · 않는다 · 금지)과 문장 부호 · 앞뒤 공백을 떼고, 단계 꼬리(" — " 뒤)를 뗀다
# 종류: 다듬기
# 예: "결제 한도 변경 안 함" → "결제 한도 변경"
# 예: "끝난 단계를 다시 쓰거나 지우는 일 — 아무거나" → "끝난 단계를 다시 쓰거나 지우는 일"
# 예: "  화면 만들기.  " → "화면 만들기"
scv_plan_norm_req() {
  local s="${1:-}" prev=""
  s="${s%% — *}"
  while [[ "$s" != "$prev" ]]; do
    prev="$s"
    s="${s#"${s%%[![:space:]]*}"}"; s="${s%"${s##*[![:space:]]}"}"
    s="${s%.}"; s="${s%。}"
    s="${s% 안 함}"; s="${s% 안 한다}"; s="${s% 하지 않음}"; s="${s% 하지 않는다}"; s="${s% 않음}"; s="${s% 않는다}"; s="${s% 금지}"
  done
  printf '%s' "$s"
}

# @pure
# 역할: 앞쪽 충돌 검사 — B 의 Goals 항목이 A 의 Non-Goals(충돌) 또는 A 의 남은 단계(겹침)와 글자로 겹치는 것을 한 줄씩 낸다
# 종류: 판정
# 예: $'## Goals / Non-Goals\n- **Non-Goals**\n  - 결제 한도 변경 안 함' $'## Goals / Non-Goals\n- **Goals**\n  - 결제 한도 변경' → "충돌 · A 가 하지 않기로 함: 결제 한도 변경 안 함 ↔ B 목표: 결제 한도 변경"
# 예: $'## Suggested path\n1. [x] 준비\n2. 화면 만들기 — `x`' $'## Goals / Non-Goals\n- **Goals**\n  - 화면 만들기' → $'겹침 · A 2단계: 화면 만들기 — `x` ↔ B 목표: 화면 만들기'
# 예: $'## Goals / Non-Goals\n- **Non-Goals**\n  - 가' $'## Goals / Non-Goals\n- **Goals**\n  - 나' → ""
# 글자 겹침(한쪽이 다른 쪽을 품음)만 본다 — 뜻의 충돌은 모델이 판단한다. 다듬은 글이 2자 미만이면 보지 않는다.
scv_plan_conflict_before() {
  local a="${1:-}" b="${2:-}" goal ng g n row num mark rest r i first=1
  local goals nongoals steps
  local -a ng_raw=() ng_norm=() st_num=() st_rest=() st_norm=()
  goals="$(scv_plan_goal_items "$b" Goals)"
  nongoals="$(scv_plan_goal_items "$a" Non-Goals)"
  steps="$(scv_plan_steps "$a")"
  # A 쪽 글은 목표마다 다시 다듬지 않는다 — 한 번만 다듬어 배열에 둔다.
  while IFS= read -r ng; do
    n="$(scv_plan_norm_req "$ng")"
    (( ${#n} >= 2 )) || continue
    ng_raw[${#ng_raw[@]}]="$ng"; ng_norm[${#ng_norm[@]}]="$n"
  done <<< "$nongoals"
  while IFS= read -r row; do
    [[ -n "$row" ]] || continue
    num="${row%%$'\t'*}"; r="${row#*$'\t'}"; mark="${r%%$'\t'*}"; rest="${r#*$'\t'}"
    [[ "$mark" == done ]] && continue
    n="$(scv_plan_norm_req "$rest")"
    (( ${#n} >= 2 )) || continue
    st_num[${#st_num[@]}]="$num"; st_rest[${#st_rest[@]}]="$rest"; st_norm[${#st_norm[@]}]="$n"
  done <<< "$steps"
  (( ${#ng_norm[@]} + ${#st_norm[@]} )) || return 0
  # 답 줄은 큰 글 하나에 붙이지 않고 나오는 대로 낸다.
  while IFS= read -r goal; do
    g="$(scv_plan_norm_req "$goal")"
    (( ${#g} >= 2 )) || continue
    for (( i = 0; i != ${#ng_norm[@]}; i++ )); do
      n="${ng_norm[i]}"
      if [[ "$g" == *"$n"* || "$n" == *"$g"* ]]; then
        if (( first )); then first=0; else printf '\n'; fi
        printf '%s' "충돌 · A 가 하지 않기로 함: ${ng_raw[i]} ↔ B 목표: $goal"
      fi
    done
    for (( i = 0; i != ${#st_norm[@]}; i++ )); do
      n="${st_norm[i]}"
      if [[ "$g" == *"$n"* || "$n" == *"$g"* ]]; then
        if (( first )); then first=0; else printf '\n'; fi
        printf '%s' "겹침 · A ${st_num[i]}단계: ${st_rest[i]} ↔ B 목표: $goal"
      fi
    done
  done <<< "$goals"
}

# @pure
# 역할: 뒤쪽 충돌 검사 — B 가 바꾼 파일 경로가 A 의 끝나지 않은 단계 글에 나오면 "겹침 · A n단계 · 파일" 줄을 낸다
# 종류: 판정
# 예: $'## Suggested path\n1. [x] core/a.sh 고침\n2. core/a.sh 와 core/b.sh 손봄' $'core/a.sh\ncore/c.sh' → "겹침 · A 2단계 · core/a.sh"
# 예: $'## Suggested path\n1. 문서 고침' "core/a.sh" → ""
# 예: $'## Suggested path\n1. a' "" → ""
scv_plan_conflict_after() {
  local a="${1:-}" files="${2:-}" row num r mark rest f first=1
  local -a fl=()
  # 파일 목록은 단계마다 다시 줄로 나누지 않는다 — 한 번만 나눠 배열에 둔다.
  while IFS= read -r f; do
    [[ -n "$f" ]] && fl[${#fl[@]}]="$f"
  done <<< "$files"
  (( ${#fl[@]} )) || return 0
  # 답 줄은 큰 글 하나에 붙이지 않고 나오는 대로 낸다.
  while IFS= read -r row; do
    [[ -n "$row" ]] || continue
    num="${row%%$'\t'*}"; r="${row#*$'\t'}"; mark="${r%%$'\t'*}"; rest="${r#*$'\t'}"
    [[ "$mark" == done ]] && continue
    for f in "${fl[@]}"; do
      if [[ "$rest" == *"$f"* ]]; then
        if (( first )); then first=0; else printf '\n'; fi
        printf '%s' "겹침 · A ${num}단계 · $f"
      fi
    done
  done <<< "$(scv_plan_steps "$a")"
}

# ── 두 일을 가르고 합친다 (계획 20261127-wookiya1364-dashboard-motion-cards-two-jobs) ──
# 진행 중인 계획 A 가 있는데 목표가 다른 일 B 가 오고 두 일이 같은 파일을 고치지 않으면, A 를 멈추지 않고 가른다:
# A 는 따로 만든 폴더에서 이어 가고 B 는 원래 폴더에서 한다. 둘 다 끝나면 합치고, 가를 때 적어 둔 확인 결과와
# 합친 뒤의 결과를 비교한다. 깃 · 확인 명령 · 파일 쓰기는 scripts/plan-link.sh.

# @pure
# 역할: 두 일을 갈라도 되는지 본다 — 새 일이 고칠 파일이 하던 계획의 남은 단계 글에 나오거나 하던 일이 고칠 파일과 같으면 "겹침 · …" 줄을, 새 일의 파일 목록이 비어 있으면 "알 수 없음 · …" 줄을 낸다(줄이 없으면 가를 수 있다)
# 종류: 판정
# 예: $'## Suggested path\n1. [x] a.sh 준비\n2. b.sh 손봄' "" "b.sh" → "겹침 · A 2단계 · b.sh"
# 예: $'## Suggested path\n1. 문서' "x.sh" $'x.sh\ny.sh' → "겹침 · 두 일이 함께 고침 · x.sh"
# 예: $'## Suggested path\n1. 문서' "" "" → "알 수 없음 · 새 일이 고칠 파일 목록이 비어 있다"
# 예: $'## Suggested path\n1. 문서' "a.sh" "b.sh" → ""
scv_plan_split_check() {
  local a="${1:-}" own="${2:-}" theirs="${3:-}" f g hits first=1 n=0
  while IFS= read -r f; do [[ -n "$f" ]] && n=$((n + 1)); done <<< "$theirs"
  if (( n == 0 )); then printf '%s' "알 수 없음 · 새 일이 고칠 파일 목록이 비어 있다"; return 0; fi
  hits="$(scv_plan_conflict_after "$a" "$theirs")"
  if [[ -n "$hits" ]]; then printf '%s' "$hits"; first=0; fi
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    while IFS= read -r g; do
      [[ -n "$g" && "$f" == "$g" ]] || continue
      if (( first )); then first=0; else printf '\n'; fi
      printf '%s' "겹침 · 두 일이 함께 고침 · $f"
    done <<< "$own"
  done <<< "$theirs"
}

# @pure
# 역할: 계획 글에 가름을 적는다 — split_with · split_on 칸과 변경 이력 "가름" 사건 하나. 따로 만든 폴더로 가는 계획(자리를 넘겨받음)에는 split_at · split_dir · split_branch · split_base 칸도 적는다
# 종류: 변환
# 예: $'---\nstatus: in_progress\n---\n# a' "b" "피해" 2 "2026-11-09 10:30" "다른 목표" "/w/r.split-a" "scv-split/a" "abc" → $'---\nstatus: in_progress\nsplit_with: b\nsplit_on: 2026-11-09 10:30\nsplit_at: 2\nsplit_dir: /w/r.split-a\nsplit_branch: scv-split/a\nsplit_base: abc\n---\n# a\n\n## 변경 이력\n\n- **2026-11-09 가름** — 함께 하는 일: 피해\n  - 가른 단계: 2단계\n  - 갈라진 때: 10:30\n  - 이 일의 자리: 따로 만든 폴더 /w/r.split-a\n  - 이유: 다른 목표'
# 예: $'---\nstatus: planned\n---\n# b' "a" "체력" 2 "2026-11-09 10:30" "다른 목표" → $'---\nstatus: planned\nsplit_with: a\nsplit_on: 2026-11-09 10:30\n---\n# b\n\n## 변경 이력\n\n- **2026-11-09 가름** — 함께 하는 일: 체력\n  - 갈라진 때: 10:30\n  - 이 일의 자리: 원래 폴더\n  - 이유: 다른 목표'
scv_plan_mark_split() {
  local text="${1:-}" with="${2:-}" title="${3:-}" at="${4:-}" on="${5:-}" why="${6:-}" dir="${7:-}" branch="${8:-}" base="${9:-}" entry
  text="$(scv_plan_fm_set "$text" split_with "$with"; printf x)"; text="${text%x}"
  text="$(scv_plan_fm_set "$text" split_on "$on"; printf x)"; text="${text%x}"
  entry="**${on%% *} 가름** — 함께 하는 일: $title"
  if [[ -n "$dir" ]]; then
    text="$(scv_plan_fm_set "$text" split_at "$at"; printf x)"; text="${text%x}"
    text="$(scv_plan_fm_set "$text" split_dir "$dir"; printf x)"; text="${text%x}"
    text="$(scv_plan_fm_set "$text" split_branch "$branch"; printf x)"; text="${text%x}"
    text="$(scv_plan_fm_set "$text" split_base "$base"; printf x)"; text="${text%x}"
    entry="$entry"$'\n'"가른 단계: ${at}단계"$'\n'"갈라진 때: ${on#* }"$'\n'"이 일의 자리: 따로 만든 폴더 $dir"
  else
    entry="$entry"$'\n'"갈라진 때: ${on#* }"$'\n'"이 일의 자리: 원래 폴더"
  fi
  scv_plan_history_add "$text" "$entry"$'\n'"이유: $why"
}

# @pure
# 역할: 확인 명령의 출력에서 값 줄("이름: 숫자로 시작하는 값")을 "이름<탭>값" 줄로 꺼낸다 — '#' 로 시작하는 줄과 이름이 60자를 넘는 줄은 건너뛰고, 같은 이름이 여러 번이면 마지막 값만 남긴다
# 종류: 꺼내기
# 예: $'보스: 10\n시험 통과' → $'보스\t10'
# 예: $'# 확인 명령 끝 코드 0 · 2026-11-09 10:30\n체력: 1,000\n체력: 900 남음' → $'체력\t900 남음'
# 예: $'12:30 시작\n상태: 통과' → ""
scv_plan_result_values() {
  local text="${1:-}" line name value i found out=""
  local -a names=() values=()
  local re='^[[:space:]]*([^:#[:space:]][^:]*):[[:space:]]+([-+]?[0-9].*)$'
  while IFS= read -r line; do
    [[ "$line" =~ $re ]] || continue
    name="${BASH_REMATCH[1]}"; value="${BASH_REMATCH[2]}"
    name="${name%"${name##*[![:space:]]}"}"; value="${value%"${value##*[![:space:]]}"}"
    (( ${#name} <= 60 )) || continue
    found=0
    for (( i = 0; i != ${#names[@]}; i++ )); do
      if [[ "${names[i]}" == "$name" ]]; then values[i]="$value"; found=1; break; fi
    done
    (( found )) || { names[${#names[@]}]="$name"; values[${#values[@]}]="$value"; }
  done <<< "$text"
  for (( i = 0; i != ${#names[@]}; i++ )); do
    [[ -n "$out" ]] && out="$out"$'\n'
    out="$out${names[i]}"$'\t'"${values[i]}"
  done
  printf '%s' "$out"
}

# @pure
# 역할: 적어 둔 확인 결과 글의 첫 줄("# 확인 명령 끝 코드 N · …")에서 끝 코드를 꺼낸다 — 그 줄이 없으면 빈 값
# 종류: 꺼내기
# 예: $'# 확인 명령 끝 코드 0 · 2026-11-09 10:30\n보스: 10' → "0"
# 예: $'# 확인 명령 끝 코드 12 · x' → "12"
# 예: "보스: 10" → ""
scv_plan_result_code() {
  local first="${1%%$'\n'*}"
  local re='^# 확인 명령 끝 코드 ([0-9]+)( |$)'
  [[ "$first" =~ $re ]] && printf '%s' "${BASH_REMATCH[1]}"
  return 0
}

# @pure
# 역할: 가를 때와 합친 뒤의 확인 결과를 비교한다 — 값 줄의 값이 달라진 것을 "이름 옛값 → 새값" 줄로 내고(한쪽에만 있는 이름은 없는 쪽을 "(없음)"으로), 통과와 실패가 바뀌었으면 "확인 명령 통과 → 실패" 줄을 낸다
# 종류: 판정
# 예: "보스: 10" "보스: 5" → "보스 10 → 5"
# 예: $'보스: 10\n체력: 1000' $'체력: 1000\n보스: 10' → ""
# 예: "보스: 10" "ok" → "보스 10 → (없음)"
# 예: $'# 확인 명령 끝 코드 0 · t\nok' $'# 확인 명령 끝 코드 1 · t\nok' → "확인 명령 통과 → 실패"
scv_plan_results_diff() {
  local old="${1:-}" new="${2:-}" ov nv row r2 name value other first=1 oc nc
  ov="$(scv_plan_result_values "$old")"; nv="$(scv_plan_result_values "$new")"
  while IFS= read -r row; do
    [[ -n "$row" ]] || continue
    name="${row%%$'\t'*}"; value="${row#*$'\t'}"; other="(없음)"
    while IFS= read -r r2; do
      [[ "${r2%%$'\t'*}" == "$name" ]] && { other="${r2#*$'\t'}"; break; }
    done <<< "$nv"
    [[ "$other" == "$value" ]] && continue
    if (( first )); then first=0; else printf '\n'; fi
    printf '%s' "$name $value → $other"
  done <<< "$ov"
  while IFS= read -r row; do
    [[ -n "$row" ]] || continue
    name="${row%%$'\t'*}"; value="${row#*$'\t'}"; other=""
    while IFS= read -r r2; do
      [[ "${r2%%$'\t'*}" == "$name" ]] && { other=1; break; }
    done <<< "$ov"
    [[ -n "$other" ]] && continue
    if (( first )); then first=0; else printf '\n'; fi
    printf '%s' "$name (없음) → $value"
  done <<< "$nv"
  oc="$(scv_plan_result_code "$old")"; nc="$(scv_plan_result_code "$new")"
  if [[ -n "$oc" && -n "$nc" ]] && { [[ "$oc" == 0 && "$nc" != 0 ]] || [[ "$oc" != 0 && "$nc" == 0 ]]; }; then
    if (( first )); then first=0; else printf '\n'; fi
    if [[ "$oc" == 0 ]]; then printf '%s' "확인 명령 통과 → 실패"; else printf '%s' "확인 명령 실패 → 통과"; fi
  fi
}

# @pure
# 역할: 계획 글에 합침을 적는다 — split_* 칸을 지우고 joined_with · joined_on 칸(달라진 결과가 있으면 joined_changed, 가른 단계가 있던 계획에는 joined_at 칸도)과 변경 이력 "합침" 사건 하나(함께 한 일 제목 · 같은 줄 충돌 없음 · 달라진 결과)를 둔다
# 종류: 변환
# 예: $'---\nstatus: in_progress\nsplit_with: b\nsplit_on: 2026-11-09 10:30\nsplit_at: 2\nsplit_dir: /w\nsplit_branch: s\nsplit_base: abc\n---\n# a' "b" "피해" "2026-11-09 11:00" "보스 10 → 5" → $'---\nstatus: in_progress\njoined_with: b\njoined_on: 2026-11-09 11:00\njoined_changed: 보스 10 → 5\njoined_at: 2\n---\n# a\n\n## 변경 이력\n\n- **2026-11-09 합침** — 함께 한 일: 피해\n  - 합친 때: 11:00\n  - 같은 줄 충돌 없음\n  - 달라진 결과 1개: 보스 10 → 5'
# 예: $'---\nstatus: planned\nsplit_with: a\nsplit_on: 2026-11-09 10:30\n---\n# b' "a" "체력" "2026-11-09 11:00" "" → $'---\nstatus: planned\njoined_with: a\njoined_on: 2026-11-09 11:00\n---\n# b\n\n## 변경 이력\n\n- **2026-11-09 합침** — 함께 한 일: 체력\n  - 합친 때: 11:00\n  - 같은 줄 충돌 없음\n  - 달라진 결과 없음'
scv_plan_mark_join() {
  local text="${1:-}" with="${2:-}" title="${3:-}" on="${4:-}" changed="${5:-}" note="${6:-}" at key line n=0 flat="" entry
  at="$(scv_plan_fm_get "$text" split_at)"
  for key in split_with split_on split_at split_dir split_branch split_base; do
    text="$(scv_plan_fm_drop "$text" "$key"; printf x)"; text="${text%x}"
  done
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    n=$((n + 1)); flat="$flat${flat:+ · }$line"
  done <<< "$changed"
  text="$(scv_plan_fm_set "$text" joined_with "$with"; printf x)"; text="${text%x}"
  text="$(scv_plan_fm_set "$text" joined_on "$on"; printf x)"; text="${text%x}"
  if (( n )); then text="$(scv_plan_fm_set "$text" joined_changed "$flat"; printf x)"; text="${text%x}"; fi
  if [[ -n "$at" ]]; then text="$(scv_plan_fm_set "$text" joined_at "$at"; printf x)"; text="${text%x}"; fi
  entry="**${on%% *} 합침** — 함께 한 일: $title"$'\n'"합친 때: ${on#* }"$'\n'"같은 줄 충돌 없음"
  [[ -n "$note" ]] && entry="$entry"$'\n'"$note"
  if (( n )); then entry="$entry"$'\n'"달라진 결과 ${n}개: $flat"; else entry="$entry"$'\n'"달라진 결과 없음"; fi
  scv_plan_history_add "$text" "$entry"
}
