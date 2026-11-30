#!/usr/bin/env bash
# lib/turn-record.sh — 턴 끝 훅이 쓰는 대화 기록의 순수부 (계획 20261130-wookiya1364-help-rewrite-only 2단계).
#
# 왜: 대화 기록(scv/conversations/ 의 Turn 블록)을 모델이 턴마다 손으로 썼다 — 긴 세션 30턴에서 한 턴 평균 5.2 KB 였고,
# 모델이 도움말을 건너뛰면 기록도 끊겼다. 재료는 훅에 이미 있다: 턴 시작 때 저장된 사용자 글, 등록이 저장한 다시 쓴 요청,
# 선택 답, 훅이 받는 마지막 답. 여기는 그 넷을 턴 블록 하나로 만드는 판단만 한다 — 읽기 · 가리기 · 쓰기는 turn-record.sh(효과부).
#
# 흐름: 턴 재료 읽기 → scv_rec_turn_kind → scv_rec_slug → scv_rec_file_pick → scv_rec_turn_number → scv_rec_trim
#       → scv_rec_turn_block → 가리기(journal-append.sh --redact-only) → 파일에 덧붙이기
#
# 꺾쇠 글자는 산술 괄호 안에서만 쓴다 — 순수성 검사가 그 밖의 꺾쇠를 파일 읽기 · 쓰기로 본다.

# @pure
# 역할: 이 턴의 종류를 가린다 — 자동 입력이거나 사용자 글이 없으면 auto, 다시 쓴 요청이 없으면 light, 둘 다 있으면 person
# 종류: 판정/turn
# 예: "버튼 추가해 줘" 0 "버튼을 추가한다" → "person"
# 예: "지금 뭐 해" 0 "" → "light"
# 예: "" 0 "" → "auto"
# 예: "앞 턴의 글" 1 "앞 턴의 등록" → "auto"
# <사용자 글> <자동 입력 0|1> <이 턴에 등록한 다시 쓴 요청> → person | auto | light.
scv_rec_turn_kind() {
  local user="${1:-}" auto="${2:-0}" rewrite="${3:-}"
  if [[ "$auto" == 1 || "$user" != *[![:space:]]* ]]; then printf 'auto'
  elif [[ "$rewrite" != *[![:space:]]* ]]; then printf 'light'
  else printf 'person'; fi
}

# @pure
# 역할: 이 턴을 대화 기록에 적을지 1|0 으로 정한다 — 일반 대화도 SCV 로 다루는 프로젝트는 늘 적고, 그 스위치를 끈 프로젝트는 사용자가 SCV 액션을 친 턴만 적는다
# 종류: 판정/turn
# 예: on "버튼 추가해 줘" "action:" → "1"
# 예: "" "버튼 추가해 줘" "action:" → "1"
# 예: off "버튼 추가해 줘" "action:" → "0"
# 예: off 'x:help "환불 버튼"' "x:" → "1"
# 예: off "" "action:" → "0"
# 예: off "아무 글" "" → "0"
# <SCV_ALWAYS_ON 값(off 만 끔)> <사용자 글> <이 호스트의 액션 이름 머리(예: "action:")> → 1 | 0.
# 스위치를 끈 프로젝트에서는 지금까지도 도움말 등 액션을 친 턴만 기록됐다 — 일반 대화까지 커밋되는 기록 폴더에 쌓지 않는다.
scv_rec_wanted() {
  local sw="${1:-}" user="${2:-}" pre="${3:-}"
  sw="${sw//[[:space:]\"\']/}"
  case "$sw" in
    [Oo][Ff][Ff]) [[ -n "$pre" && "$user" == *"$pre"* ]] && printf '1' || printf '0' ;;
    *) printf '1' ;;
  esac
}

# @pure
# 역할: 기록 글에 쓰는 고정 글(다시 쓴 요청 이름 · 자동 알림 · 멈춤 · 잘림 표시)을 언어에 맞춰 낸다
# 종류: 조립/turn
# 예: korean rewrite → "다시 쓴 요청"
# 예: korean auto → "(자동 알림 — 사용자 입력 아님)"
# 예: korean stopped → "(멈춤)"
# 예: english rewrite → "Rewritten request"
# 예: "" cut → "(the answer is cut here — longer than the record limit)"
# <언어> <rewrite|auto|stopped|cut> → 글. 한국어가 아니면 영어.
scv_rec_label() {
  case "${1:-}:${2:-}" in
    korean:rewrite|ko:rewrite) printf '%s' "다시 쓴 요청" ;;
    korean:auto|ko:auto) printf '%s' "(자동 알림 — 사용자 입력 아님)" ;;
    korean:stopped|ko:stopped) printf '%s' "(멈춤)" ;;
    korean:cut|ko:cut) printf '%s' "(답이 길어 여기서 잘림)" ;;
    *:rewrite) printf '%s' "Rewritten request" ;;
    *:auto) printf '%s' "(automatic notice — no user input)" ;;
    *:stopped) printf '%s' "(stopped)" ;;
    *:cut) printf '%s' "(the answer is cut here — longer than the record limit)" ;;
  esac
}

# @pure
# 역할: 다시 쓴 요청에서 기록 파일 이름에 쓸 낱말 3~5개를 고른다 — 영문 소문자 낱말만, 모자라면 둘째 글(가지 이름 등)과 고정 낱말로 채운다
# 종류: 고르기/turn
# 예: "Add a refund button to the order screen" → "add-refund-button-order-screen"
# 예: "환불 버튼을 주문 화면에 추가해 달라" "feat/refund-button" → "feat-refund-button"
# 예: "환불 버튼을 주문 화면에 추가해 달라" → "talk-record-session"
# 예: "SCV 창의 PR 609 를 고친다" "main" → "scv-pr-main"
# 예: "Fix the fix of the Fix" "" → "fix-talk-record"
# <다시 쓴 요청> [모자랄 때 쓸 글] → 붙임표로 이은 낱말들. 낱말은 영문자로 시작하는 두 글자 이상의 영문 · 숫자이고 소문자로 바꾼다.
# 한글 등 다른 글자는 낱말을 가르는 자리로만 본다 — 파일 이름을 영문으로 두는 것은 git 이 다른 글자의 경로를 따옴표로 감싸 내고
# 맥과 리눅스가 글자를 다르게 저장하는 일을 피하려는 것이다. 흔한 관사 · 전치사와 이미 고른 낱말은 건너뛴다.
# 첫 글에서 5개까지, 3개가 안 되면 둘째 글에서 5개까지, 그래도 안 되면 고정 낱말(talk · record · session)로 3개까지 채운다.
scv_rec_slug() {
  local LC_ALL=C
  local up="ABCDEFGHIJKLMNOPQRSTUVWXYZ" lo="abcdefghijklmnopqrstuvwxyz"
  local src c pre w="" out="" n=0 i k cap
  for k in 1 2 3; do
    case "$k" in
      1) src="${1:-}"; src="${src:0:600}"; cap=5 ;;
      2) src="${2:-}"; src="${src:0:200}"; cap=5 ;;
      *) src="talk record session"; cap=3 ;;
    esac
    (( k == 1 || n < 3 )) || break
    src+=" "
    for (( i = 0; i < ${#src}; i++ )); do
      c="${src:i:1}"
      case "$c" in
        [A-Z]) pre="${up%%"$c"*}"; w+="${lo:${#pre}:1}" ;;
        [a-z]) w+="$c" ;;
        [0-9]) [[ -n "$w" ]] && w+="$c" ;;
        *)
          if (( ${#w} >= 2 )); then
            case "$w" in
              a|an|the|to|of|in|on|at|for|and|or|is|it|as|by|be|so|with|from|this|that) ;;
              *)
                case "-$out-" in
                  *"-$w-"*) ;;
                  *) out="${out:+$out-}${w:0:24}"; n=$(( n + 1 )) ;;
                esac ;;
            esac
          fi
          w=""
          (( n < cap )) || break ;;
      esac
    done
    w=""
  done
  printf '%s' "$out"
}

# @pure
# 역할: 이 세션이 쓸 기록 파일을 정한다 — 짝이 있으면 그 파일, 이어받은 앞 세션의 파일, 비운 뒤 앞 세션을 모르면 가장 최근 파일(6시간 안), 없으면 새 이름
# 종류: 고르기/turn
# 예: s1 $'s0\ta.md\t100\ns1\tb.md\t200' "" 300 20261130-170000 add-refund-button → $'b.md\t0'
# 예: s2 $'s1\tb.md\t200' "s1" 300 20261130-170000 x-y-z → $'b.md\t0'
# 예: s2 $'s1\tb.md\t200\ns2\t@clear\t250' "" 300 20261130-170000 x-y-z → $'b.md\t0'
# 예: s2 $'s1\tb.md\t200\ns2\t@clear\t250' "" 90000 20261130-170000 x-y-z → $'20261130-170000-x-y-z.md\t1'
# 예: s2 $'s1\tb.md\t200\ns2\t@clear\t250' "s9" 300 20261130-170000 x-y-z → $'20261130-170000-x-y-z.md\t1'
# 예: s3 $'s1\tb.md\t200\ns2\t@clear\t250' "s2" 300 20261130-170000 x-y-z → $'b.md\t0'
# 예: s2 $'s1\tb.md\t200' "" 300 20261130-170000 add-refund-button → $'20261130-170000-add-refund-button.md\t1'
# 예: "" $'-\tb.md\t200' "" 300 20261130-170000 x-y-z → $'b.md\t0'
# <세션> <세션-파일 표> <이어받은 앞 세션들(빈칸 · 줄바꿈으로 나눔)> <지금(초)> <날짜-시각> <낱말> → "파일 이름<TAB>새 파일 0|1".
# 표의 줄은 "세션<TAB>파일 이름<TAB>적은 때(초)" 이고 뒤 줄이 새것이다. "세션<TAB>@clear<TAB>때" 는 '이 세션은 비운 뒤에 열렸는데
# 앞 세션을 모른다'는 표시다(세션 시작 훅이 남긴다). 차례: (1) 이 세션의 짝 (2) 앞 세션의 짝 — 호스트가 앞 세션을 알려 줄 때
# (3) 앞 세션을 모르고 비운 뒤 표시가 있으면 — 또는 앞 세션이 그런 표시만 남기고 한 턴도 없이 다시 비워졌으면 — 6시간 안에 적힌
# 가장 최근 파일 (4) 새 파일 "<날짜-시각>-<낱말>.md".
# 세션 번호를 주지 않는 호스트(세션 "-")는 짝이 6시간 안에 적혔을 때만 잇는다 — 아니면 파일 하나가 끝없이 길어진다.
# 파일 이름에 빗금이 있거나 .md 로 끝나지 않는 줄은 버린다.
scv_rec_file_pick() {
  local sid="${1:--}" table="${2:-}" parents="${3:-}" now="${4:-0}" stamp="${5:-}" slug="${6:-}"
  local s f t own="" ownt=0 par="" last="" lastt=0 hint=0 phint=0 win=21600
  [[ -n "$sid" ]] || sid="-"
  case "$now" in ''|*[!0-9]*) now=0 ;; esac
  parents=" ${parents//$'\n'/ } "
  while IFS=$'\t' read -r s f t; do
    [[ -n "$s" && -n "$f" ]] || continue
    case "$t" in ''|*[!0-9]*) t=0 ;; esac
    if [[ "$f" == "@clear" ]]; then
      [[ "$s" == "$sid" ]] && hint=1
      [[ "$parents" == *" $s "* ]] && phint=1
      continue
    fi
    [[ "$f" != */* && "$f" == *.md ]] || continue
    if [[ "$s" == "$sid" ]]; then own="$f"; ownt="$t"; fi
    [[ "$parents" == *" $s "* ]] && par="$f"
    last="$f"; lastt="$t"
  done <<< "$table"
  if [[ -n "$own" && "$sid" == "-" ]] && (( ownt == 0 || now - ownt > win )); then own=""; fi
  if [[ -n "$own" ]]; then printf '%s\t0' "$own"
  elif [[ -n "$par" ]]; then printf '%s\t0' "$par"
  elif [[ -n "$last" ]] && { [[ "${parents// /}" == "" && "$hint" == 1 ]] || [[ "$phint" == 1 ]]; } && (( lastt > 0 && now - lastt <= win )); then printf '%s\t0' "$last"
  else printf '%s-%s.md\t1' "$stamp" "$slug"; fi
}

# @pure
# 역할: 기록 글의 마지막 턴 제목("## Turn <번호>")을 찾아 다음 턴 번호를 낸다 — 제목이 없으면 1
# 종류: 세기/turn
# 예: $'## Turn 1 — a\n글\n## Turn 2 — b\n글' → "3"
# 예: $'---\nslug: x\n---\n' → "1"
# 예: $'## Turn 7 — a\nprotocol: ab12cd34\n\n**User**: x' → "8"
# 예: $'## Turn 3 — a\n## Turn around\n' → "4"
# <기록 글(파일의 끝부분이면 된다)> → 다음 번호. 줄을 한 번 훑어 마지막 제목만 본다 — 파일 전체가 아니라 끝부분을 받으면 파일 길이와 상관없다.
# 옛 판이 쓴 protocol: 줄은 보지 않는다(있어도 없어도 같은 번호).
scv_rec_turn_number() {
  local LC_ALL=C
  local line n last=0
  while IFS= read -r line; do
    case "$line" in
      "## Turn "[0-9]*)
        n="${line#"## Turn "}"; n="${n%%[!0-9]*}"; n="${n:0:9}"
        [[ -n "$n" ]] && last=$(( 10#$n )) ;;
    esac
  done <<< "${1:-}"
  printf '%s' "$(( last + 1 ))"
}

# @pure
# 역할: 답 글 맨 앞의 "다시 쓴 요청" 인용 문단을 뗀다 — 기록에는 그 요청이 따로 한 줄로 실리므로 같은 글이 두 번 적히지 않게. 맨 앞이 그 인용이 아니면 받은 글 그대로
# 종류: 다듬기/turn
# 예: $'> **다시 쓴 요청**: 버튼을 더해 달라\n\n**결과**\n됐음' "버튼을 더해 달라" → $'**결과**\n됐음'
# 예: $'> **Rewritten request**: add a button\n> (filled: none)\n\nDone' "add a button" → "Done"
# 예: $'> 다른 인용\n\n본문' "버튼을 더해 달라" → $'> 다른 인용\n\n본문'
# 예: $'**결과**\n됐음' "버튼을 더해 달라" → $'**결과**\n됐음'
# 예: $'> **다시 쓴 요청**: 버튼을 더해 달라' "버튼을 더해 달라" → ""
# 예: $'> **다시 쓴 요청**: 버튼을 더해 달라\n\n본문' "" → $'> **다시 쓴 요청**: 버튼을 더해 달라\n\n본문'
# <답 글> <다시 쓴 요청> → 답 글. 인용 표시는 8진 값(076)으로 견준다 — 그 글자를 그대로 쓰면 검사가 파일 쓰기로 읽는다. 첫 줄이 굵은 이름표로 시작하는 인용이고 다시 쓴 요청의 앞 12자를 담고 있을 때만 뗀다(이어지는 인용 줄과 그 뒤 빈 줄까지).
scv_rec_answer_body() {
  local a="${1:-}" rw="${2:-}" first rest key nl=$'\n' q=$'\076'
  [[ "$rw" == *[![:space:]]* ]] || { printf '%s' "$a"; return 0; }
  key="${rw:0:12}"
  first="${a%%"$nl"*}"
  if [[ "$first" != "$q **"*'**:'* || "$first" != *"$key"* ]]; then printf '%s' "$a"; return 0; fi
  [[ "$a" == *"$nl"* ]] || return 0
  rest="${a#*"$nl"}"
  while [[ "$rest" == "$q"* ]]; do
    if [[ "$rest" == *"$nl"* ]]; then rest="${rest#*"$nl"}"; else rest=""; fi
  done
  while [[ "$rest" == "$nl"* ]]; do rest="${rest#"$nl"}"; done
  printf '%s' "$rest"
}

# @pure
# 역할: 글이 한도(바이트)를 넘으면 한도 안으로 자르고 끝에 잘림 표시 한 줄을 붙인다 — 넘지 않으면 받은 글 그대로
# 종류: 다듬기/turn
# 예: "짧은 답" 65536 "(잘림)" → "짧은 답"
# 예: "abcdefghijklmnopqrstuvwxyz" 20 "(cut)" → $'abcdefghij\n(cut)'
# 예: "가나다라마바사아자차" 20 "(cut)" → $'가나다\n(cut)'
# 예: $'```\nabcdefghijklmnopqrstuvwxyz' 24 "(cut)" → $'```\nabcdefghij\n```\n(cut)'
# 예: "abc" 0 "(cut)" → "abc"
# <글> <한도(바이트)> [잘림 표시 줄] → 글. 돌려주는 글은 표시 줄까지 더해 한도 이하다(한도가 표시 줄보다 작으면 표시 줄만).
# 자른 자리가 글자 가운데면 그 글자를 통째로 버린다(한글 한 글자는 3바이트). 자른 글 안에서 코드 블록(```)이 열린 채면
# 닫는 줄을 붙인다 — 열린 채 두면 기록 파일의 뒤 턴들이 코드 블록 안으로 들어간다. 한도가 0 · 숫자 아님이면 자르지 않는다.
scv_rec_trim() {
  local LC_ALL=C
  local text="${1:-}" max="${2:-0}" mark="${3:-(cut)}" keep cut v k line fences=0
  case "$max" in ''|*[!0-9]*) max=0 ;; esac
  max=$(( 10#$max ))
  if (( max == 0 || ${#text} <= max )); then printf '%s' "$text"; return 0; fi
  keep=$(( max - ${#mark} - 5 ))
  (( keep > 0 )) || keep=0
  cut="${text:0:keep}"
  # 끝이 글자 가운데면 이어지는 바이트(128~191)를 걷고, 그 글자의 첫 바이트(192 이상)도 걷는다.
  for k in 1 2 3 4; do
    [[ -n "$cut" ]] || break
    v="$(printf '%d' "'${cut:${#cut}-1:1}")"; (( v < 0 )) && v=$(( v + 256 ))
    if (( v >= 128 && v <= 191 )); then cut="${cut:0:${#cut}-1}"
    elif (( v >= 192 )); then cut="${cut:0:${#cut}-1}"; break
    else break; fi
  done
  while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"
    [[ "$line" == '```'* ]] && fences=$(( fences + 1 ))
  done <<< "$cut"
  (( fences % 2 == 1 )) && cut+=$'\n```'
  printf '%s\n%s' "$cut" "$mark"
}

# @pure
# 역할: 새 기록 파일의 머리말(slug · started_at · status: active · promoted_to: null)을 만든다
# 종류: 조립/turn
# 예: add-refund-button 2026-11-30T17:00:00+09:00 → $'---\nslug: add-refund-button\nstarted_at: 2026-11-30T17:00:00+09:00\nstatus: active\npromoted_to: null\n---'
# <낱말> <시작한 때> → 머리말 글(끝 줄바꿈 없음). 모델이 손으로 쓰던 머리말과 같은 네 칸이다.
scv_rec_frontmatter() {
  printf -- '---\nslug: %s\nstarted_at: %s\nstatus: active\npromoted_to: null\n---' "${1:-}" "${2:-}"
}

# @pure
# 역할: 턴 블록 글을 만든다 — 제목, **User** 줄, 선택 답 줄들, 다시 쓴 요청 줄(사람의 턴만), 호스트 이름 줄에 답(없으면 멈춤 표시)
# 종류: 조립/turn
# 예: 4 2026-11-30T17:00:00+09:00 person "버튼 추가" "버튼을 추가한다" "" "추가함" "Host" korean → $'## Turn 4 — 2026-11-30T17:00:00+09:00\n\n**User**: 버튼 추가\n\n**다시 쓴 요청**: 버튼을 추가한다\n\n**Host**: 추가함'
# 예: 5 t light "지금 뭐 해" "" "" "시험 중" "Host" korean → $'## Turn 5 — t\n\n**User**: 지금 뭐 해\n\n**Host**: 시험 중'
# 예: 6 t auto "" "" "" "알림 받음" "Host" korean → $'## Turn 6 — t\n\n**User**: (자동 알림 — 사용자 입력 아님)\n\n**Host**: 알림 받음'
# 예: 7 t light "멈춰" "" "" "" "Host" korean → $'## Turn 7 — t\n\n**User**: 멈춰\n\n**Host**: (멈춤)'
# 예: 8 t person "골라" "고른다" $'어느 것?\x1f첫째\n언제?\x1f지금' "함" "Host" english → $'## Turn 8 — t\n\n**User**: 골라\n→ (어느 것?) 첫째\n→ (언제?) 지금\n\n**Rewritten request**: 고른다\n\n**Host**: 함'
# 예: 9 t light "a" "" "" $'x\n## Turn 99 — y' "Host" "" → $'## Turn 9 — t\n\n**User**: a\n\n**Host**: x\n\\## Turn 99 — y'
# <번호> <때> <종류 person|auto|light> <사용자 글> <다시 쓴 요청> <선택 답 줄들("질문\x1f답")> <답> <호스트 이름> <언어> → 블록 글(끝 줄바꿈 없음).
# 모양은 모델이 쓰던 블록과 같다 — 비운 뒤 이어받기가 그대로 읽는다. 지문 줄(protocol:)은 쓰지 않는다.
# 글 안의 줄 머리 "## Turn " 은 앞에 역빗금을 붙인다 — 다음 번호를 셀 때 글 안의 줄을 턴 제목으로 읽지 않게.
scv_rec_turn_block() {
  local n="${1:-1}" when="${2:-}" kind="${3:-person}" user="${4:-}" rewrite="${5:-}" choices="${6:-}" answer="${7:-}" host="${8:-}" lang="${9:-}"
  local out q a line nl=$'\n' head=$'\n''## Turn ' esc=$'\n''\## Turn '
  [[ -n "$host" ]] || host="Claude Code"
  [[ "$kind" == auto ]] && user="$(scv_rec_label "$lang" auto)"
  [[ "$answer" == *[![:space:]]* ]] || answer="$(scv_rec_label "$lang" stopped)"
  [[ "$user" == *"$head"* ]] && user="${user//"$head"/$esc}"
  [[ "$rewrite" == *"$head"* ]] && rewrite="${rewrite//"$head"/$esc}"
  [[ "$answer" == *"$head"* ]] && answer="${answer//"$head"/$esc}"
  out="## Turn ${n} — ${when}${nl}${nl}**User**: ${user}"
  while IFS= read -r line; do
    [[ "$line" == *$'\x1f'* ]] || continue
    q="${line%%$'\x1f'*}"; a="${line#*$'\x1f'}"
    out+="${nl}→ (${q}) ${a}"
  done <<< "$choices"
  if [[ "$kind" == person && "$rewrite" == *[![:space:]]* ]]; then
    out+="${nl}${nl}**$(scv_rec_label "$lang" rewrite)**: ${rewrite}"
  fi
  out+="${nl}${nl}**${host}**: ${answer}"
  printf '%s' "$out"
}

# @pure
# 역할: 턴을 기록하지 못했을 때 남길 한 줄을 만든다 — 다음 턴에 실을 알림(next) 또는 저널에 남길 줄(journal), 이유와 언어에 따라
# 종류: 조립/turn
# 예: write korean → "[SCV 기록] 지난 턴을 기록하지 못함(기록 파일에 쓰지 못함) — 대화 기록에 그 턴이 없다. 사용자에게 한 줄로 알려라."
# 예: filter korean → "[SCV 기록] 지난 턴을 기록하지 못함(비밀 값 가리기 실패) — 대화 기록에 그 턴이 없다. 사용자에게 한 줄로 알려라."
# 예: write english → "[SCV record] The last turn could not be recorded (could not write the record file) — it is missing from the conversation record. Tell the user in one line."
# 예: filter korean journal → "[SCV 기록] 이 턴의 대화 기록을 쓰지 못함 — 비밀 값 가리기 실패"
# <이유 filter|write> <언어> [next|journal] → 한 줄. 모델에게 기록을 대신 쓰라고 하지 않는다 — 기록은 훅의 일이다.
scv_rec_miss_line() {
  local why="${1:-write}" lang="${2:-}" where="${3:-next}" k e
  case "$why" in
    filter) k="비밀 값 가리기 실패"; e="the redaction filter failed" ;;
    *) k="기록 파일에 쓰지 못함"; e="could not write the record file" ;;
  esac
  case "$where:$lang" in
    journal:korean|journal:ko) printf '%s' "[SCV 기록] 이 턴의 대화 기록을 쓰지 못함 — ${k}" ;;
    journal:*) printf '%s' "[SCV record] This turn's conversation record was not written — ${e}" ;;
    *:korean|*:ko) printf '%s' "[SCV 기록] 지난 턴을 기록하지 못함(${k}) — 대화 기록에 그 턴이 없다. 사용자에게 한 줄로 알려라." ;;
    *) printf '%s' "[SCV record] The last turn could not be recorded (${e}) — it is missing from the conversation record. Tell the user in one line." ;;
  esac
}

# @pure
# 역할: 때 글 끝의 시간대(+0900 꼴)에 쌍점을 넣어 +09:00 꼴로 바꾼다 — 그 꼴이 아니면 받은 글 그대로
# 종류: 다듬기/turn
# 예: "2026-11-30T17:00:00+0900" → "2026-11-30T17:00:00+09:00"
# 예: "2026-11-30T17:00:00-0330" → "2026-11-30T17:00:00-03:30"
# 예: "2026-11-30T17:00:00" → "2026-11-30T17:00:00"
# 예: "2026-11-30T17:00:00+09:00" → "2026-11-30T17:00:00+09:00"
# 맥과 리눅스의 date 가 함께 아는 꼴(%z)은 쌍점이 없다 — 기록 파일의 때는 쌍점이 있는 꼴로 맞춘다.
scv_rec_when() {
  local w="${1:-}"
  case "$w" in
    *[+-][0-9][0-9][0-9][0-9]) printf '%s:%s' "${w:0:${#w}-2}" "${w:${#w}-2}" ;;
    *) printf '%s' "$w" ;;
  esac
}
