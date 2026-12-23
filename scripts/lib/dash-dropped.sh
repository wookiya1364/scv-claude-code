#!/usr/bin/env bash
# lib/dash-dropped.sh — 켜 둔 대시보드(단계 보고 도구를 주는 모드)가 세션에서 빠졌는지 가리는 순수부.
# 읽기 · 상태 파일 쓰기는 scripts/step-report.sh 의 gone 이 맡는다(계획 20261223-wookiya1364-dashboard-dropped-notice).

# @pure
# 역할: 켜짐 표시와 설정 글들(뒤의 것이 이긴다)로 대시보드를 켜 두었는지 가린다 — 이름만 견주고 @ 뒤의 배포처 이름과 빈칸은 견주지 않는다(배포처는 옮겨진다). "이름@배포처": true 꼴이 아닌 표시는 off
# 종류: 판정/turn
# 예: '"d@m": true' '{"p": {"d@m": true}}' → "on"
# 예: '"d@m": true' '{"p": {"d@m": true}}' '{"p": {"d@m":false}}' → "off"
# 예: '"d@m": true' '{"p": {"d@m": false}}' '{"p": {"d@m": true}}' → "on"
# 예: '"d@m": true' '{"p": {"d@m": true}}' '{"p": {}}' → "on"
# 예: '"d@m": true' '{"p": {"d@new-place": true}}' → "on"
# 예: '"d@m": true' '{"p": {"other-d@m": true}}' → "off"
# 예: '"d@m": true' '{}' → "off"
# 예: "" '{"p": {"d@m": true}}' → "off"
scv_dash_on() {
  local mark="${1:-}" got="off" text name re='^"([A-Za-z0-9_-]+)@[^"]*":true$'
  mark="${mark//[[:space:]]/}"
  [[ "$mark" =~ $re ]] || { printf 'off'; return 0; }
  name="${BASH_REMATCH[1]}"
  local yes="\"$name@[^\"]*\":true" no="\"$name@[^\"]*\":false"
  shift
  for text in "$@"; do
    text="${text//[[:space:]]/}"
    if [[ "$text" =~ $yes ]]; then got="on"
    elif [[ "$text" =~ $no ]]; then got="off"; fi
  done
  printf '%s' "$got"
}

# @pure
# 역할: 홈 아래 호스트 설정 파일 경로에서 같은 이름의 프로젝트 설정 파일 둘(공유용 · 개인용)의 상대 경로를 만든다 — 홈 아래가 아니면 빈 글
# 종류: 조립/turn
# 예: "~/.host/settings.json" → $'.host/settings.json\n.host/settings.local.json'
# 예: "~/.host/conf" → ".host/conf"
# 예: "/etc/host/settings.json" → ""
scv_dash_project_files() {
  local p="${1:-}"
  [[ "$p" == "~/"* ]] || return 0
  p="${p#\~/}"
  printf '%s' "$p"
  [[ "$p" == *.json ]] && printf '\n%s.local.json' "${p%.json}"
  return 0
}

# @pure
# 역할: 기록 크기 · 지난번에 읽은 곳 · 지난 상태 · 한 번에 읽을 한도로 이번에 읽기 시작할 곳과 이어받을 상태를 낸다 — 처음부터 다 읽을 수 있으면 fresh, 앞을 못 보면 unsure
# 종류: 판정/turn
# 예: 100 "" "" 1000 → $'0\tfresh'
# 예: 5000 "" "" 1000 → $'4000\tunsure'
# 예: 5000 4800 gone 1000 → $'4800\tgone'
# 예: 5000 1000 fresh 1000 → $'4000\tunsure'
# 예: 5000 1000 here 1000 → $'4000\there'
# 예: 300 900 gone 1000 → $'0\tfresh'
scv_dash_from() {
  local size="${1:-0}" last="${2:-}" state="${3:-}" cap="${4:-0}" from
  [[ "$size" =~ ^[0-9]+$ ]] || size=0
  [[ "$cap" =~ ^[0-9]+$ ]] || cap=0
  if ! [[ "$last" =~ ^[0-9]+$ && -n "$state" ]] || (( last > size )); then last=0; state="fresh"; fi
  from="$last"
  if (( size - last > cap )); then
    from=$(( size - cap ))
    [[ "$state" == fresh ]] && state="unsure"
  fi
  printf '%s\t%s' "$from" "$state"
}

_SCV_DASH_JQ='fromjson? | objects | select(.isSidechain != true) | .attachment? | objects
  | select(.type == "deferred_tools_delta")
  | if ((.removedNames // []) | index($t)) then "-"
    elif ((.addedNames // []) | index($t)) then "+"
    elif ([.[] | arrays | index($t)] | any(. != null)) then empty
    elif ((.addedNames // []) | length) > 0 then "."
    else empty end'

# @deterministic
# 역할: 대화 기록 줄들에서 도구 목록이 바뀐 줄만 차례로 읽어 그 도구가 더해짐(+) · 빠짐(-) · 목록에 없음(.) 의 글자 줄을 낸다 — 글 속에 같은 이름이 든 줄 · 하위 에이전트의 줄 · 깨진 줄은 세지 않는다
# 종류: 꺼내기/turn
# 예: $'{"attachment":{"type":"deferred_tools_delta","addedNames":["a","t"]}}\n{"attachment":{"type":"deferred_tools_delta","removedNames":["t"]}}' t → "+-"
# 예: '{"attachment":{"type":"deferred_tools_delta","addedNames":["a"]}}' t → "."
# 예: '{"type":"user","message":{"content":"deferred_tools_delta removedNames t"}}' t → ""
# 예: $'broken\n{"attachment":{"type":"deferred_tools_delta","addedNames":[]}}' t → ""
scv_dash_marks() {
  local lines="${1:-}" tool="${2:-}"
  [[ -n "$lines" && -n "$tool" ]] || return 0
  printf '%s\n' "$lines" | jq -R -j --arg t "$tool" "$_SCV_DASH_JQ" 2>/dev/null || true
}

# @pure
# 역할: 더해짐 · 빠짐 · 없음의 글자 줄과 지난 상태로 지금 상태를 낸다 — 있음(here) · 빠짐(gone) · 처음부터 없음(missing) · 아직 모름(fresh · unsure). 처음부터 없음은 기록을 처음부터 보았을 때만 말한다
# 종류: 판정/turn
# 예: "+-" fresh → "gone"
# 예: "-+" here → "here"
# 예: "." fresh → "missing"
# 예: "." unsure → "unsure"
# 예: "." here → "here"
# 예: "" gone → "gone"
scv_dash_state() {
  local marks="${1:-}" state="${2:-unsure}" i
  for (( i = 0; i < ${#marks}; i++ )); do
    case "${marks:i:1}" in
      +) state="here" ;;
      -) state="gone" ;;
      .) [[ "$state" == fresh ]] && state="missing" ;;
    esac
  done
  printf '%s' "$state"
}

# @pure
# 역할: 이번에 읽은 글자 줄에 더해짐이 있으면 지난 알림을 잊는다(none) — 돌아왔다가 또 빠지면 다시 알리게 한다
# 종류: 다듬기/turn
# 예: "+-" human → "none"
# 예: "-" human → "human"
# 예: "" auto → "auto"
# 예: "" "" → "none"
scv_dash_told_before() {
  [[ "${1:-}" == *+* ]] && { printf 'none'; return 0; }
  case "${2:-}" in auto|human) printf '%s' "$2" ;; *) printf 'none' ;; esac
}

# @pure
# 역할: 상태 · 이제까지 알린 정도 · 이번 턴 종류로 이 턴 뒤의 알린 정도를 낸다 — 빠졌을 때만 나아간다. 자동 턴에 알린 것은 사람 턴에 한 번 더 알린다
# 종류: 판정/turn
# 예: gone none human → "human"
# 예: gone none auto → "auto"
# 예: gone auto auto → "auto"
# 예: missing auto human → "human"
# 예: gone human auto → "human"
# 예: here none human → "none"
scv_dash_told_after() {
  local state="${1:-}" told="${2:-none}" kind="${3:-human}"
  case "$state" in gone|missing) ;; *) printf '%s' "$told"; return 0 ;; esac
  if [[ "$told" == human || "$kind" != auto ]]; then printf 'human'; else printf 'auto'; fi
}

# @pure
# 역할: 상태와 알린 정도의 앞뒤로 되살리는 법 한 줄을 만든다 — 앞뒤가 같으면(이미 알렸거나 알릴 것이 없으면) 빈 글
# 종류: 조립/notice
# 예: gone none human "/again" → "[SCV 대시보드] 켜 둔 대시보드가 이 세션에서 빠졌다(창과 명령이 함께 사라진다). 이번 답에서 사람에게 한 번만, 사람의 언어로 알려라 — 대시보드가 꺼졌고, 입력창에 /again 를 치면 돌아온다. 네가 대신 칠 수 없고, 빠진 까닭은 모르니 지어내지 마라."
# 예: missing auto human "/again" → "[SCV 대시보드] 켜 둔 대시보드가 이 세션에 없다(창과 명령이 함께 사라진다). 이번 답에서 사람에게 한 번만, 사람의 언어로 알려라 — 대시보드가 꺼졌고, 입력창에 /again 를 치면 돌아온다. 네가 대신 칠 수 없고, 빠진 까닭은 모르니 지어내지 마라."
# 예: gone human human "/again" → ""
# 예: here none none "/again" → ""
scv_dash_line() {
  local what="이 세션에서 빠졌다"
  [[ "${2:-}" != "${3:-}" && -n "${4:-}" ]] || return 0
  [[ "${1:-}" == missing ]] && what="이 세션에 없다"
  printf '[SCV 대시보드] 켜 둔 대시보드가 %s(창과 명령이 함께 사라진다). 이번 답에서 사람에게 한 번만, 사람의 언어로 알려라 — 대시보드가 꺼졌고, 입력창에 %s 를 치면 돌아온다. 네가 대신 칠 수 없고, 빠진 까닭은 모르니 지어내지 마라.' "$what" "$4"
}
