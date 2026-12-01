#!/usr/bin/env bash
# resume-recap.sh — 비운 직후 되찾기 블록의 문자열부 (v0.47.0+).
#
# 왜 있나: 대화를 지우거나 컨텍스트가 압축되거나 세션을 재개하면, 그 다음 턴의 모델은
# 방금까지 하던 계획·결정·대화를 모른다. 저널과 결정 로그에는 다 남아 있는데 다시
# 읽어 주는 것이 없었다. 세션 시작 훅 템플릿(template/hooks/on-session-start.sh)이
# 그 일을 하고, 여기는 그 훅의 순수부다 — 스위치 해석, 머리말, 활성 대화 고르기,
# 비운 뒤에 실을 끝부분 자르기.
#
# 여기 있는 것: 문자열을 받아 문자열을 돌려주는 함수들. 파일·표준출력·명령 실행은
# 전부 훅이 한다. 순수성 검사(check-purity.sh)가 그 경계를 지킨다.
#
# 코어는 호스트 중립이다 — 이 파일은 이벤트 이름도 matcher 값도 모른다. 어느 경우에
# 훅이 뜰지는 래퍼의 등록이 정한다.

# shellcheck source=switch.sh
declare -F scv_switch >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/switch.sh"

# 스위치 해석 — off 만 끈다. 값이 없거나 다른 값이면 켜져 있다. 기존 세 스위치
# (쉬운말·항상 라우팅·preflight)와 같은 규칙이라야 사용자가 규칙을 하나만 기억한다.
# 두 훅이 서로의 lib 에 묶이지 않게, 공용 구현은 어느 기능의 것도 아닌 lib/switch.sh 에 둔다.
# 같은 규칙의 구현은 lib/switch.sh 의 scv_switch 하나다 — 이 이름은 기존 호출을 위해 남긴다.
scv_resume_switch() { scv_switch "$@"; }

# @pure
# 역할: 컨텍스트가 비워진 이유 한 줄 머리말을 만든다 — source 값이 있으면 그대로 보여 주고 없으면 일반 문구
# 종류: 조립
# 예: clear → $'[SCV resume] The context was just reset (source: clear). Nothing was lost — below is what this project was in the\nmiddle of: active plans, recent decisions, and the active conversation. Continue\nfrom here instead of asking the user to repeat themselves. Switch:\nscv/scv_settings.json SCV_RESUME_RECAP=off.'
# 예: '' → $'[SCV resume] The context was just reset. Nothing was lost — below is what this project was in the\nmiddle of: active plans, recent decisions, and the active conversation. Continue\nfrom here instead of asking the user to repeat themselves. Switch:\nscv/scv_settings.json SCV_RESUME_RECAP=off.'
# 머리말 — 무슨 일로 비워졌는지 한 줄. 입력은 호스트가 stdin JSON 으로 준 source 값
# (있으면). 값이 없거나 모르는 값이면 일반 문구로 간다 — 호스트마다 값이 다를 수 있고,
# 여기서 값을 열거해 두면 코어가 호스트를 아는 셈이 된다. 값은 있으면 그대로 보여 줄 뿐.
scv_resume_header() {
  local src="${1:-}" why
  src="${src//[[:space:]]/}"
  src="${src//\"/}"
  if [[ -n "$src" ]]; then
    why="The context was just reset (source: ${src})."
  else
    why="The context was just reset."
  fi
  printf '%s\n' \
    "[SCV resume] ${why} Nothing was lost — below is what this project was in the" \
    "middle of: active plans, recent decisions, and the active conversation. Continue" \
    "from here instead of asking the user to repeat themselves. Switch:" \
    "scv/scv_settings.json SCV_RESUME_RECAP=off."
}

# @pure
# 역할: 전문으로 실을 대화 하나를 고른다 — 구현 중인 계획에 이어진 대화 가운데 가장 최근에 손댄 것, 없으면 표시가 active 이고 기준 초 안에 손댄 것 가운데 가장 최근 것(동률이면 뒤 줄)
# 종류: 고르기
# 예: $'a.md\tactive\t100\nb.md\tpromoted\t50' "b.md" 200 300 → "b.md"
# 예: $'a.md\tactive\t100\nb.md\tpromoted\t50' "" 200 300 → "a.md"
# 예: $'a.md\tactive\t100' "" 1000 300 → ""
# 예: $'a.md\tactive\t5\nb.md\tactive\t9\nc.md\tdone\t99' "" 0 0 → "b.md"
# <"경로<TAB>표시<TAB>손댄 시각" 줄들> <계획에 이어진 경로 줄들> <지금 시각(에포크 초)> <기준 초> → 경로 하나(없으면 빈 글).
# 전에는 표시가 active 인 가장 최근 것만 골랐다. 끝난 대화가 active 로 남고, 일하던 대화는 계획으로 넘어가며 표시가
# 바뀌어 빠졌다(2026-11-13: active 7개가 모두 4 ~ 35일 전에 끝난 대화였다). 계획에 이어진 대화는 표시와 날짜를 보지 않는다.
# 시각은 정수로 견준다. 손댄 시각을 모르면(0) 오래됐다고 보지 않는다. 기준 초가 0 이하면 날짜를 보지 않는다.
# 숫자인지는 무늬(case)로 본다 — 정규식으로 줄마다 보면 나머지 대화 고르기가 1.22배 느려졌다(2026-11-13 재는 검사).
scv_resume_pick() {
  local lines="${1:-}" linked="${2:-}" now="${3:-0}" max="${4:-0}" path status mtime best="" best_m=-1 nl=$'\n'
  case "$now" in ''|*[!0-9]*) now=0 ;; esac
  case "$max" in ''|*[!0-9]*) max=0 ;; esac
  if [[ -n "$linked" ]]; then
    while IFS=$'\t' read -r path status mtime; do
      [[ -n "$path" && "$nl$linked$nl" == *"$nl$path$nl"* ]] || continue
      case "$mtime" in ''|*[!0-9]*) mtime=0 ;; esac
      if (( mtime >= best_m )); then best="$path"; best_m="$mtime"; fi
    done <<< "$lines"
    [[ -n "$best" ]] && { printf '%s' "$best"; return 0; }
  fi
  while IFS=$'\t' read -r path status mtime; do
    [[ -n "$path" && "$status" == "active" ]] || continue
    case "$mtime" in ''|*[!0-9]*) mtime=0 ;; esac
    (( max > 0 && mtime > 0 && now - mtime > max )) && continue
    if (( mtime >= best_m )); then best="$path"; best_m="$mtime"; fi
  done <<< "$lines"
  [[ -n "$best" ]] && printf '%s' "$best"
  return 0
}

# @pure
# 역할: 비운 뒤에 실을 대화 하나를 표시와 상관없이 고른다 — 기준 초 안에 손댄 것 가운데 가장 최근 것(동률이면 뒤 줄), 손댄 시각을 모르는 것은 고르지 않는다
# 종류: 고르기
# 예: $'a.md\tactive\t100\nb.md\tpromoted\t150' 200 300 → "b.md"
# 예: $'a.md\tpromoted\t100' 1000 300 → ""
# 예: $'a.md\tpromoted\t0' 1000 300 → ""
# <"경로<TAB>표시<TAB>손댄 시각" 줄들> <지금 시각(에포크 초)> <기준 초> → 경로 하나(없으면 빈 글).
# scv_resume_pick 이 아무것도 고르지 못한 비운 뒤에만 쓴다. 대시보드는 가장 최근 대화 기록이 있으면 대화를 비우는데,
# 그 기록이 계획으로 넘어가 표시가 promoted 로 바뀌고 계획의 원자료 목록에도 없으면 고를 것이 없어, 새 대화가 기록 없이
# 시작했다(2026-11-25 실제 세션: 29턴 · 31,914자 기록이 실리지 않았다). 표시 칸이 비면 읽을 때 칸이 당겨진다 — 그때는
# 표시 자리의 숫자를 손댄 시각으로 본다. 기준 초가 0 이하면 날짜를 보지 않는다.
scv_resume_pick_recent() {
  local lines="${1:-}" now="${2:-0}" max="${3:-0}" path status mtime best="" best_m=-1
  case "$now" in ''|*[!0-9]*) now=0 ;; esac
  case "$max" in ''|*[!0-9]*) max=0 ;; esac
  while IFS=$'\t' read -r path status mtime; do
    [[ -n "$path" ]] || continue
    if [[ -z "$mtime" ]]; then case "$status" in ''|*[!0-9]*) ;; *) mtime="$status" ;; esac; fi
    case "$mtime" in ''|*[!0-9]*) mtime=0 ;; esac
    (( mtime > 0 )) || continue
    (( max > 0 && now - mtime > max )) && continue
    if (( mtime >= best_m )); then best="$path"; best_m="$mtime"; fi
  done <<< "$lines"
  [[ -n "$best" ]] && printf '%s' "$best"
  return 0
}

# @pure
# 역할: 고른 경로를 뺀 나머지 active 경로들을 한 줄씩 낸다 — 기준 초보다 오래 손대지 않은 것은 빼고(그것은 따로 알린다)
# 종류: 고르기
# 예: $'a.md\tactive\t5\nb.md\tactive\t9' b.md → "a.md"
# 예: $'a.md\tactive\t5\nb.md\tactive\t900' b.md 1000 300 → ""
# 나머지 활성 대화 — 고른 것을 뺀 active 경로들을 한 줄에 하나씩. 전문은 싣지 않고
# 경로만 — 가장 최근 것 하나만 전문이라는 것이 계획의 결정이다.
scv_resume_other_active() {
  local lines="${1:-}" chosen="${2:-}" now="${3:-0}" max="${4:-0}" line path status mtime
  case "$now" in ''|*[!0-9]*) now=0 ;; esac
  case "$max" in ''|*[!0-9]*) max=0 ;; esac
  while IFS=$'\t' read -r path status mtime; do
    [[ -n "$path" && "$status" == "active" ]] || continue
    [[ "$path" == "$chosen" ]] && continue
    case "$mtime" in ''|*[!0-9]*) mtime=0 ;; esac
    (( max > 0 && mtime > 0 && now - mtime > max )) && continue
    printf '%s\n' "$path"
  done <<< "$lines"
  return 0
}

# @pure
# 역할: 표시가 active 인데 기준 초보다 오래 손대지 않은 대화의 경로들을 한 줄씩 낸다(고른 경로는 빼고) — 끝났을 가능성이 큰 대화
# 종류: 고르기
# 예: $'a.md\tactive\t5\nb.md\tactive\t900' "" 1000 300 → "a.md"
# 예: $'a.md\tactive\t5' a.md 1000 300 → ""
# 예: $'a.md\tactive\t0\nb.md\tdone\t5' "" 1000 300 → ""
scv_resume_stale() {
  local lines="${1:-}" chosen="${2:-}" now="${3:-0}" max="${4:-0}" path status mtime
  case "$now$max" in ''|*[!0-9]*) return 0 ;; esac
  [[ -n "$now" && -n "$max" ]] || return 0
  (( max > 0 )) || return 0
  while IFS=$'\t' read -r path status mtime; do
    [[ -n "$path" && "$status" == "active" && "$path" != "$chosen" ]] || continue
    case "$mtime" in ''|*[!0-9]*) mtime=0 ;; esac
    (( mtime > 0 && now - mtime > max )) && printf '%s\n' "$path"
  done <<< "$lines"
  return 0
}

# @deterministic
# 역할: 글이 정한 글자 수보다 길면 끝부분만 남긴다 — 남긴 부분 안의 첫 머리 줄("## " 로 시작하는 줄)에서 시작하고, 머리 줄이 없으면 끝에서 글자 수만큼 그대로(짧으면 받은 글 그대로)
# 종류: 다듬기
# 예: $'## Turn 1\nabc\n## Turn 2\ndef' 16 → $'## Turn 2\ndef'
# 예: $'## Turn 1\nabc\n## Turn 2\ndef' 100 → $'## Turn 1\nabc\n## Turn 2\ndef'
# 예: $'abc\ndef\nghi' 5 → $'f\nghi'
# 예: "가나다라마바사" 3 → "마바사"
# 예: "가나다" 0 → "가나다"
# <기록 글> <최대 글자 수> → 끝부분 글. 돌려주는 글은 언제나 받은 글의 끝과 같다(중간을 빼지 않는다).
# 비운 뒤 새 대화에 기록 전체를 실으면 방금 비운 컨텍스트가 다시 찬다 — 끝부분만 싣고 전체는 파일의 자리로 알린다.
# 글자는 바이트로 센다(LC_ALL=C): 이어지는 바이트(0x80 ~ 0xBF)를 뺀 바이트 수가 글자 수라, 언어 설정이 없는 환경에서도
# 한글 한 글자를 셋으로 세지 않고 맥과 리눅스에서 같은 자리에서 잘린다. 줄바꿈도 한 글자다.
# 셸이 센 길이(글자든 바이트든)가 한도 이하면 글자 수도 한도 이하라 awk 를 띄우지 않는다.
# 한도가 0 · 숫자가 아님 · 없음이면 자르지 않는다 — 자를 기준이 없다.
# awk 안에서 꺾쇠를 쓰지 않는다(넘었는지는 나눗셈의 몫으로): 순수성 검사가 꺾쇠를 파일 읽기 · 쓰기와 가르지 못한다.
scv_resume_tail() {
  local text="${1:-}" max="${2:-0}"
  case "$max" in ''|*[!0-9]*) max=0 ;; esac
  max=$((10#$max))
  if (( max == 0 || ${#text} <= max )); then printf '%s' "$text"; return 0; fi
  printf '%s\n' "$text" | LC_ALL=C awk -v max="$max" '
    function chars(s,   t) { t = s; gsub(/[\200-\277]/, "", t); return length(t) }
    function last(s, n,   p, k) {
      p = length(s) + 1; k = 0
      while (p != 1 && k != n) { p--; if (substr(s, p, 1) !~ /[\200-\277]/) k++ }
      return substr(s, p)
    }
    { L[NR] = $0 }
    END {
      used = 0
      for (i = NR; i != 0; i--) {
        c = chars(L[i]) + (i != NR)
        if (int((used + c) / (max + 1)) != 0) break
        used += c
      }
      from = i + 1; part = 0
      if (i != 0) {
        for (j = from; j != NR + 1; j++) if (substr(L[j], 1, 3) == "## ") break
        if (j != NR + 1) from = j
        else if (i == NR) { pre = last(L[i], max); part = 1 }
        else if (max - used != 0) { pre = last(L[i], max - used - 1); part = 1 }
      }
      sep = ""
      if (part) { printf "%s", pre; sep = "\n" }
      for (j = from; j != NR + 1; j++) { printf "%s%s", sep, L[j]; sep = "\n" }
    }'
}

# @pure
# 역할: 세션을 시작할 때 실을 기록을 고른다 — 뒤에 준 후보(이 세션이 잇는 기록, 가장 최근에 손댄 기록, 지금 순서로 고른 것)를 차례로 보고 줄 목록에 있는 첫 번째 경로를 돌려준다
# 종류: 고르기
# 예: $'a.md\tactive\t5\nb.md\tpromoted\t9' b.md "" a.md → "b.md"
# 예: $'a.md\tactive\t5\nb.md\tpromoted\t9' "" b.md a.md → "b.md"
# 예: $'a.md\tactive\t5' gone.md "" a.md → "a.md"
# 예: $'a.md\tactive\t5' "" "" "" → ""
# <"경로<TAB>표시<TAB>손댄 시각" 줄들> <후보 경로>… → 경로 하나(없으면 빈 글).
# 0.93.3 의 순서(계획에 이어진 대화가 먼저)는 대화 기록을 손으로 쓰던 때의 것이다. 0.110.0 부터 턴 끝 훅이 세션마다 한 파일에
# 턴을 적으므로 "방금까지 적던 기록"은 정해져 있다 — 이 세션이 잇는 파일이고, 그것을 아직 모르면 가장 최근에 손댄 파일이다.
# 계획에 이어진 옛 대화가 그 앞에 서면 새 대화는 방금 한 일 대신 며칠 전 대화를 받는다(2026-12-01 실제 세션: 비우기 3번이
# 모두 전날 기록을 실었다). 후보가 줄 목록에 없으면(지워졌거나 다른 폴더) 건너뛴다 — 없는 파일을 싣지 않는다.
scv_resume_live_pick() {
  local lines="${1:-}" c path rest
  shift || true
  for c in "$@"; do
    [[ -n "$c" ]] || continue
    while IFS=$'\t' read -r path rest; do
      if [[ "$path" == "$c" ]]; then printf '%s' "$c"; return 0; fi
    done <<< "$lines"
  done
  return 0
}

# @deterministic
# 역할: 전체 한도에서 이미 실을 글들의 글자 수(글마다 줄바꿈 하나를 더해)를 뺀 남은 글자 수를 낸다 — 모자라면 0
# 종류: 세기
# 예: 100 "가나다" → "96"
# 예: 100 "abc" "de" → "93"
# 예: 5 "가나다라마바" → "0"
# 예: 100 → "100"
# <전체 한도(글자)> <실을 글>… → 남은 글자 수.
# 앱은 훅이 싣는 글이 10,000자를 넘으면 앞 2KB 만 모델에게 보이고 나머지는 파일로 돌린다(2026-12-01 실제 실행: 10,000자는
# 그대로, 10,001자는 잘림 — 바이트가 아니라 글자 수). 기록의 끝부분은 머리 글과 목록을 뺀 나머지 자리에만 싣는다.
# 글자는 scv_resume_tail 과 같은 방식으로 센다(이어지는 바이트를 뺀 바이트 수) — 언어 설정과 상관없이 같은 값이다.
scv_resume_budget() {
  local limit="${1:-0}" n
  case "$limit" in ''|*[!0-9]*) limit=0 ;; esac
  limit=$((10#$limit))
  shift || true
  if (( $# == 0 )); then printf '%s' "$limit"; return 0; fi
  n="$(printf '%s\n' "$@" | LC_ALL=C awk '{ t = $0; gsub(/[\200-\277]/, "", t); n += length(t) + 1 } END { print n + 0 }')"
  case "$n" in ''|*[!0-9]*) n=0 ;; esac
  if (( limit > n )); then printf '%s' $(( limit - n )); else printf '0'; fi
}

# @deterministic
# 역할: 기록 글에서 마지막 턴("## Turn " 으로 시작하는 마지막 머리 줄부터 끝까지)을 뽑는다 — 정한 글자 수보다 길면 앞부분과 끝부분만 남기고 가운데에 줄임 표시 한 줄을 넣는다(턴 머리가 없으면 빈 글)
# 종류: 다듬기
# 예: $'## Turn 1\nabc\n## Turn 2\ndef' 100 → $'## Turn 2\ndef'
# 예: $'## Turn 1\nabc\n## Turn 2\ndef' 0 → $'## Turn 2\ndef'
# 예: $'abc\ndef' 100 → ""
# <가림 필터를 거친 기록 글> <최대 글자 수> → 마지막 턴 글.
# 새 대화가 가장 먼저 알아야 하는 것은 방금 턴이다: 사용자가 한 말, 다시 쓴 요청, 답의 끝(다음 할 일이 적히는 자리).
# 이 덩어리를 실리는 글의 맨 위에 둔다 — 앱의 한도가 더 줄어 글이 잘려도 앞부분에 남는다.
# 길면 앞 2/5(사용자 글 쪽)와 뒤 3/5(답의 끝 쪽)를 남긴다. 줄 단위로 남기고, 한 줄이 너무 길면 그 줄의 앞이나 끝만 남긴다.
# 한도가 0 · 숫자가 아님 · 없음이면 줄이지 않는다. 글자는 scv_resume_tail 과 같은 방식으로 센다.
# awk 안에서 꺾쇠를 쓰지 않는다(넘었는지는 나눗셈의 몫으로): 순수성 검사가 꺾쇠를 파일 읽기 · 쓰기와 가르지 못한다.
scv_resume_last_turn() {
  local text="${1:-}" max="${2:-0}"
  case "$max" in ''|*[!0-9]*) max=0 ;; esac
  max=$((10#$max))
  [[ "$text" == *"## Turn "* ]] || return 0
  printf '%s\n' "$text" | LC_ALL=C awk -v max="$max" '
    function chars(s,   t) { t = s; gsub(/[\200-\277]/, "", t); return length(t) }
    function over(a, b) { return int(a / (b + 1)) != 0 }
    function last(s, n,   p, k) {
      p = length(s) + 1; k = 0
      while (p != 1 && k != n) { p--; if (substr(s, p, 1) !~ /[\200-\277]/) k++ }
      return substr(s, p)
    }
    function first(s, n,   p, k, len) {
      len = length(s); p = 0; k = 0
      while (p != len && k != n) { p++; if (substr(s, p, 1) !~ /[\200-\277]/) k++ }
      while (p != len && substr(s, p + 1, 1) ~ /[\200-\277]/) p++
      return substr(s, 1, p)
    }
    { L[NR] = $0; if (substr($0, 1, 8) == "## Turn ") at = NR }
    END {
      if (!at) exit
      total = 0
      for (j = at; j != NR + 1; j++) total += chars(L[j]) + (j != at)
      if (max == 0 || !over(total, max)) {
        sep = ""
        for (j = at; j != NR + 1; j++) { printf "%s%s", sep, L[j]; sep = "\n" }
        exit
      }
      mark = "[... the middle of this turn is left out here - the record file has all of it ...]"
      room = max - chars(mark) - 2
      if (over(chars(mark) + 2, max)) room = 0
      h = int(room * 2 / 5); t = room - h
      used = 0; he = at - 1; hpart = ""
      for (j = at; j != NR + 1; j++) {
        c = chars(L[j]) + (j != at)
        if (over(used + c, h)) { left = h - used - (j != at); if (int(left / 40) != 0) { hpart = first(L[j], left); he = j } break }
        used += c; he = j
      }
      used = 0; ts = NR + 1; tpart = ""
      for (j = NR; j != he; j--) {
        c = chars(L[j]) + (j != NR)
        if (over(used + c, t)) { left = t - used - (j != NR); if (int(left / 40) != 0) tpart = last(L[j], left); break }
        used += c; ts = j
      }
      sep = ""
      for (j = at; j != he + 1; j++) {
        if (j == he && hpart != "") printf "%s%s", sep, hpart; else printf "%s%s", sep, L[j]
        sep = "\n"
      }
      printf "%s%s", sep, mark; sep = "\n"
      if (tpart != "") printf "%s%s", sep, tpart
      for (j = ts; j != NR + 1; j++) printf "%s%s", sep, L[j]
    }'
}
