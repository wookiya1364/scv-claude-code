#!/usr/bin/env bash
# help-state.sh — 세션 상태 표식의 순수부 (v0.49.0+) 와 답 모양 린트.
#
# 표식이 하는 일은 셋이다: 세션의 턴 수를 센다(드리프트 로그의 turn 칸), 매 턴 진단의 해시를 견줘 "바뀐 턴에만 전체,
# 아니면 한 줄" 이 되게 한다, 그리고 맥락 지문(nonce)을 둔다 — 모델별 가이드의 읽음 기록이 '같은 맥락인가'를 가리는 값이다.
# 0.109.0 까지는 넷째 일이 있었다: 도움말 규약 전문을 세션에 한 번만 읽게 하는 protocol 칸과
# N 턴마다 다시 읽기. 도움말이 모델별 재작성만 하게 되면서 그 전문이 없어져 칸도 뺐다(계획 20261130-wookiya1364-help-rewrite-only).
#
# 표식 한 줄 JSON: {"session":"<id>","turn":<n>,"diag":"<해시 앞 16자>","diag_at":"HH:MM","nonce":"<8자리 16진>"}
#   nonce = 이 맥락의 지문. 모델이 가이드 원문을 읽고 읽음 표시를 할 때 없으면 새로 만든다(효과부 help-state.sh ctx).
#   세션이 바뀌거나 맥락이 비워지면(요약 · 비움 · 재개) 비운다 — 그러면 읽음 기록의 지문과 달라져 원문을 다시 읽게 된다.
#   옛 표식에 남은 protocol 칸은 읽지 않는다(있어도 오류가 아니다).
#
# 순수: 문자열만 받아 문자열만 낸다. 파일 읽기·쓰기는 scripts/help-state.sh (효과부).
# 필드 구분자는 \x1f (단위 구분자) — 탭은 IFS 공백류라 빈 값이 밀린다.

# shellcheck source=switch.sh
declare -F scv_switch >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/switch.sh"
# shellcheck source=text.sh
declare -F scv_is_rewrite_quote >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/text.sh"

# @pure
# 역할: 표식 JSON 한 줄(깨져도 됨)을 \x1f 로 구분한 상태 필드 다섯 개(세션 · 턴 · 진단 해시 · 진단 시각 · 지문)로 풀어 낸다
# 종류: 꺼내기
# 예: '{"session":"s1","turn":3,"diag":"ab12","diag_at":"09:30","nonce":"deadbeef"}' → $'s1\x1f3\x1fab12\x1f09:30\x1fdeadbeef'
# 예: '{"session":"s1","protocol":1,"turn":3,"diag":"ab12","diag_at":"09:30","nonce":"deadbeef"}' → $'s1\x1f3\x1fab12\x1f09:30\x1fdeadbeef'
# 예: 'garbage' → $'\x1f0\x1f\x1f\x1f'
scv_hstate_parse() {
  local s="${1:-}" us=$'\x1f' session="" turn=0 diag="" diag_at="" nonce=""
  if [[ "$s" =~ \"session\":\"([^\"]*)\" ]]; then session="${BASH_REMATCH[1]}"; fi
  if [[ "$s" =~ \"turn\":([0-9]+) ]]; then turn="${BASH_REMATCH[1]}"; fi
  if [[ "$s" =~ \"diag\":\"([0-9a-f]*)\" ]]; then diag="${BASH_REMATCH[1]}"; fi
  if [[ "$s" =~ \"diag_at\":\"([0-9:]*)\" ]]; then diag_at="${BASH_REMATCH[1]}"; fi
  if [[ "$s" =~ \"nonce\":\"([0-9a-f]*)\" ]]; then nonce="${BASH_REMATCH[1]}"; fi
  printf '%s%s%s%s%s%s%s%s%s' "$session" "$us" "$turn" "$us" "$diag" "$us" "$diag_at" "$us" "$nonce"
}

# @pure
# 역할: \x1f 로 구분한 상태를 표식 JSON 한 줄로 만든다
# 종류: 조립
# 예: $'s1\x1f3\x1fab12\x1f09:30\x1fdeadbeef' → '{"session":"s1","turn":3,"diag":"ab12","diag_at":"09:30","nonce":"deadbeef"}'
# 세션 번호에 따옴표·역슬래시가 있으면 벗긴다 — 값이 아니라 식별자다.
scv_hstate_render() {
  local st="${1:-}" us=$'\x1f' session turn diag diag_at nonce
  IFS="$us" read -r session turn diag diag_at nonce <<<"$st"
  session="${session//\"/}"; session="${session//\\/}"
  printf '{"session":"%s","turn":%s,"diag":"%s","diag_at":"%s","nonce":"%s"}' \
    "$session" "${turn:-0}" "${diag:-}" "${diag_at:-}" "${nonce:-}"
}

# @pure
# 역할: 상태 · 세션 번호 · 사건(prompt|reset)으로 다음 상태를 낸다 — 턴 수를 세고, 맥락이 바뀌면 지문을 비운다
# 종류: 변환
# 예: $'s1\x1f3\x1fab12\x1f09:30\x1fdeadbeef' s1 prompt → $'s1\x1f4\x1fab12\x1f09:30\x1fdeadbeef'
# 예: $'s1\x1f3\x1fab12\x1f09:30\x1fdeadbeef' s2 prompt → $'s2\x1f1\x1f\x1f\x1f'
# 예: $'s1\x1f3\x1fab12\x1f09:30\x1fdeadbeef' s1 reset → $'s1\x1f3\x1fab12\x1f09:30\x1f'
# 예: $'s1\x1f3\x1fab12\x1f09:30\x1fdeadbeef' "" prompt → $'s1\x1f4\x1fab12\x1f09:30\x1fdeadbeef'
#   prompt: 세션이 다르면 세션을 갈고 턴 1 · 진단과 지문 비움. 같으면(또는 세션 번호가 비었으면) 턴 + 1.
#   reset : 지문 비움(요약 · 비움 · 재개 뒤 — 읽은 가이드가 맥락에서 사라졌다). 세션 · 턴 · 진단은 그대로.
scv_hstate_advance() {
  local st="${1:-}" sid="${2:-}" event="${3:-prompt}" us=$'\x1f'
  local session turn diag diag_at nonce
  IFS="$us" read -r session turn diag diag_at nonce <<<"$st"
  turn="${turn:-0}"
  case "$event" in
    reset) nonce="" ;;
    *)
      if [[ -n "$sid" && "$sid" != "$session" ]]; then
        session="$sid"; turn=1; diag=""; diag_at=""; nonce=""
      else
        turn=$((turn + 1))
      fi ;;
  esac
  printf '%s%s%s%s%s%s%s%s%s' "$session" "$us" "$turn" "$us" "$diag" "$us" "$diag_at" "$us" "$nonce"
}

# @pure
# 역할: 상태에 맥락 지문이 없을 때만 새 지문을 끼운다(있으면 그대로)
# 종류: 변환
# 예: $'s1\x1f3\x1fab12\x1f09:30\x1f' cafe0000 → $'s1\x1f3\x1fab12\x1f09:30\x1fcafe0000'
# 예: $'s1\x1f3\x1fab12\x1f09:30\x1fdeadbeef' cafe0000 → $'s1\x1f3\x1fab12\x1f09:30\x1fdeadbeef'
# 무작위 지문을 만드는 일은 효과부가 한다 — 여기는 받은 값을 끼울 뿐이다.
scv_hstate_with_nonce() {
  local st="${1:-}" new="${2:-}" us=$'\x1f' session turn diag diag_at nonce
  IFS="$us" read -r session turn diag diag_at nonce <<<"$st"
  [[ -n "$nonce" ]] || nonce="$new"
  printf '%s%s%s%s%s%s%s%s%s' "$session" "$us" "${turn:-0}" "$us" "$diag" "$us" "$diag_at" "$us" "${nonce:-}"
}

# @pure
# 역할: 상태에서 맥락 지문(nonce) 필드만 꺼낸다
# 종류: 꺼내기
# 예: $'s1\x1f3\x1fab12\x1f09:30\x1fdeadbeef' → "deadbeef"
scv_hstate_nonce() {
  local st="${1:-}" us=$'\x1f' session turn diag diag_at nonce
  IFS="$us" read -r session turn diag diag_at nonce <<<"$st"
  printf '%s' "${nonce:-}"
}

# @deterministic
# 역할: 진단 본문의 해시를 직전과 견줘 "full"(바뀜) 또는 "brief"(같음)와 새 상태를 \x1f 로 이어 낸다
# 종류: 판정
# 예: $'s1\x1f3\x1f\x1f\x1f' "diag text" 09:30 → $'full\x1fs1\x1f3\x1f99c262b5b4fbdc2a\x1f09:30\x1f'
# 상태 + 진단 본문 + 시각(HH:MM) → "mode\x1f<새 상태>". mode=full(바뀜·첫 턴) | brief(직전과 같음).
scv_hstate_diag() {
  local st="${1:-}" text="${2:-}" now="${3:-}" us=$'\x1f' session turn diag diag_at nonce h
  IFS="$us" read -r session turn diag diag_at nonce <<<"$st"
  h="$(printf '%s' "$text" | sha256sum | cut -c1-16)"
  if [[ -n "$diag" && "$h" == "$diag" ]]; then
    printf 'brief%s%s%s%s%s%s%s%s%s%s' "$us" "$session" "$us" "${turn:-0}" "$us" "$diag" "$us" "$diag_at" "$us" "${nonce:-}"
  else
    printf 'full%s%s%s%s%s%s%s%s%s%s' "$us" "$session" "$us" "${turn:-0}" "$us" "$h" "$us" "$now" "$us" "${nonce:-}"
  fi
}

# @pure
# 역할: 진단이 안 바뀐 턴에 진단 전체 대신 싣는 한 줄 알림을 만든다
# 종류: 조립
# 예: 09:30 → "[SCV preflight] 진단 변동 없음 — 마지막 전체 진단 09:30 과 같다 (바뀌면 전체가 다시 실린다)."
scv_hstate_brief_line() {
  local at="${1:-}"
  printf '[SCV preflight] 진단 변동 없음 — 마지막 전체 진단 %s 과 같다 (바뀌면 전체가 다시 실린다).' "${at:-?}"
}

# ---------------------------------------------------------------- 답 모양 린트 (v0.50.0+)
#
# 왜 있나: 규칙을 "읽었지만 흐릿해진" 상태는 모델의 주의를 잴 수 없어 직접 못 잡는다. 대신 행동으로 판정한다: 답의 골격이
# 계약을 벗어나면 규칙이 흐려진 신호로 본다. 결과는 다음 턴 경고 한 줄뿐이고, 그 경고가 남은 턴에는 매 턴 규칙 글이 전문으로
# 다시 실린다(model-prompting.sh rules) — 답을 막거나 고치지 않는다.
# 0.50.0 ~ 0.109.0 에는 신호가 하나 더 있었다: 모델이 매 턴 대화 기록에 지문을 적고 종료 훅이 표식과 견줬다(지문 메아리).
# 대화 기록을 턴 끝 훅이 쓰게 되면서(lib/turn-record.sh) 그 검사를 뺐다(계획 20261130-wookiya1364-help-rewrite-only 3단계).

# @pure
# 역할: 글에서 따옴표 · 괄호 안을 비워 인용문 속 마침표를 문장 끝으로 세지 않게 한다
# 종류: 다듬기
# 예: 'a "b. c" d' → "a   d"
# 첫 문단에서 따옴표(" " “ ” ‘ ’)와 괄호(( ) （ ）) 안을 비운다 — 인용문 안의 마침표를 문장 끝으로 세지 않기 위해.
# 짝이 안 맞는 기호는 그대로 둔다(그러면 0.50.0 과 같은 세기). 곧은 작은따옴표는 영어 축약형과 겹쳐 손대지 않는다.
scv_lint_strip_quoted() {
  local s="${1:-}" tail="" S pre rest out seg c pp='[()]'
  local -a stack=()
  # 정규식을 짝마다 처음부터 다시 돌리지 않는다. 따옴표는 오른쪽 끝에서부터 한 짝씩 잘라 내고,
  # 괄호는 왼쪽부터 한 번 훑으며 짝이 맞는 묶음을 빈칸 하나로 바꾼다. 답은 정규식으로 하던 때와 같다.
  while [[ "$s" == *\"*\"* ]]; do S="${s##*\"}"; pre="${s%\"*}"; s="${pre%\"*}"; tail=" $S$tail"; done
  s="$s$tail"; tail=""
  while [[ "$s" == *“*”* ]]; do S="${s##*”}"; pre="${s%”*}"; s="${pre%“*}"; tail=" $S$tail"; done
  s="$s$tail"; tail=""
  while [[ "$s" == *‘*’* ]]; do S="${s##*’}"; pre="${s%’*}"; s="${pre%‘*}"; tail=" $S$tail"; done
  s="$s$tail"; tail=""
  if [[ "$s" == *\(*\)* ]]; then
    rest="$s"; out=""
    while [[ "$rest" == *$pp* ]]; do
      seg="${rest%%$pp*}"; c="${rest:${#seg}:1}"; rest="${rest:${#seg}+1}"
      out+="$seg"
      if [[ "$c" == "(" ]]; then stack[${#stack[@]}]="$out"; out=""
      elif (( ${#stack[@]} )); then out="${stack[${#stack[@]}-1]} "; unset "stack[${#stack[@]}-1]"
      else out+=")"; fi
    done
    out+="$rest"
    # 닫히지 않은 여는 괄호는 그대로 남긴다
    while (( ${#stack[@]} )); do out="${stack[${#stack[@]}-1]}($out"; unset "stack[${#stack[@]}-1]"; done
    s="$out"
  fi
  while [[ "$s" == *（*）* ]]; do S="${s##*）}"; pre="${s%）*}"; s="${pre%（*}"; tail=" $S$tail"; done
  printf '%s' "$s$tail"
}

# @pure
# 역할: 한 덩어리 글의 문장 수를 센다 — 따옴표 · 괄호 안 마침표와 "0.49.1" 같은 숫자는 세지 않는다
# 종류: 세기
# 예: "결론이다. 둘째. 셋째." → "3"
# 예: '버전 0.49.1 이다 "a. b" 끝.' → "1"
# 예: "" → "0"
scv_lint_sentences() {
  local rest pat_end='^(.*)[.!?]([[:space:]].*)?$' n=0
  rest="$(scv_lint_strip_quoted "${1:-}")"; rest="${rest//.../.}"; rest="${rest//…/.}"
  while [[ "$rest" =~ $pat_end ]]; do rest="${BASH_REMATCH[1]}"; n=$((n + 1)); done
  printf '%s' "$n"
}

# @pure
# 역할: 불릿 한 줄이 존댓말 서술형('~습니다' · '~해요')으로 끝나면 1, 개조식 · 물음이면 0 을 낸다
# 종류: 판정/answer
# 예: "통과했습니다." → "1"
# 예: "README 검사 통과함" → "0"
# 예: "이대로 쓸까요?" → "0"
# 끝의 공백 · 마침표 · 느낌표 · 굵게 표시 · 닫는 괄호는 떼고 본다. 물음표로 끝나면 질문이라 예외. 한국어 어미만 본다.
scv_lint_bullet_polite() {
  local t="${1:-}"
  t="${t%"${t##*[![:space:]]}"}"
  [[ "$t" == *"?" || "$t" == *"？" ]] && { printf '0'; return 0; }
  while [[ "$t" == *"." || "$t" == *"!" || "$t" == *"。" || "$t" == *"*" || "$t" == *")" || "$t" == *"）" || "$t" == *" " ]]; do t="${t%?}"; done
  case "$t" in
    *니다|*세요|*어요|*아요|*해요|*예요|*에요|*지요|*죠) printf '1' ;;
    *) printf '0' ;;
  esac
}

# @pure
# 역할: 글에서 한글 글자가 한글 · 영문 글자 중 몇 퍼센트인지 센다(앞 4000바이트만)
# 종류: 세기
# 예: "로그인 버그를 고침" → "100"
# 예: "fixed the login bug" → "0"
# 예: "" → "0"
# 바이트로 센다(LC_ALL=C): 한글 음절의 첫 바이트(0xEA–0xED) 수와 ASCII 영문 글자 수. 맥 기본 bash 3.2 의 큰 글 치환이 느려 앞
# 4000바이트만 본다.
scv_lint_hangul_ratio() {
  local LC_ALL=C t="${1:-}" c x h=0 l=0 i=0 n step=40
  t="${t:0:4000}"; n=${#t}
  # 옛 셸(bash 3.2)은 긴 글에서 "무늬에 맞는 글자를 모두 지우기"가 길이의 제곱보다 느리다.
  # 40바이트씩 잘라 센다 — 바이트 단위라 어디서 잘라도 센 수는 같다. 새 셸은 통째로 해도 빨라 한 번에 한다.
  [[ ${BASH_VERSINFO[0]} -ge 4 ]] && step=4000
  while [[ $i -lt $n ]]; do
    c="${t:i:step}"; i=$((i + step))
    x="${c//[^$'\xea'-$'\xed']/}"; h=$((h + ${#x}))
    x="${c//[^A-Za-z]/}"; l=$((l + ${#x}))
  done
  if (( h + l == 0 )); then printf '0'; return 0; fi
  printf '%s' "$(( h * 100 / (h + l) ))"
}

# @pure
# 역할: 설정 언어가 한국어인데 답 글에 한글이 거의 없으면 위반 한 줄을 낸다
# 종류: 판정/answer
# 예: korean 0 50 → "lang-mismatch=0%"
# 예: korean 60 50 → ""
# 예: english 0 50 → ""
# <설정 언어> <한글 비율> <글자 수> → 위반 줄 | 빈 값. 글자 40개 미만의 짧은 답 · 한국어가 아닌 설정은 보지 않는다(0.77.0+).
scv_lint_lang_verdict() {
  local lang="${1:-}" ratio="${2:-0}" n="${3:-0}"
  [[ "$lang" == korean || "$lang" == ko ]] || return 0
  (( n >= 40 && ratio < 20 )) && printf 'lang-mismatch=%s%%\n' "$ratio"
  return 0
}

# @pure scv_lang_script
# 역할: 설정 언어 이름을 그 언어 글자의 UTF-8 첫 바이트 범위(16진 '시작-끝')로 바꾼다 — 글자로 가를 수 없는 언어는 빈 값
# 종류: 고르기
# 예: korean → "ea-ed"
# 예: japanese → "e3-e9"
# 예: zh → "e4-e9"
# 예: english → ""
# 예: spanish → ""
scv_lang_script() {
  case "${1:-}" in
    korean|ko) printf 'ea-ed' ;;
    japanese|ja) printf 'e3-e9' ;;
    chinese|zh) printf 'e4-e9' ;;
  esac
}

# @pure
# 역할: 마지막 답과 이번 턴 글 전체에서, 한국어 설정인데 거의 영어인 줄이 몇 개인지 위반 줄로 낸다(중간 보고까지 본다)
# 종류: 판정/answer
# 예: "결과임" "Now running the size checks for real, then the hook test." korean → "lang-mismatch-lines=1"
# 예: "결과임" "" korean → ""
# 예: "결과임" "Now the implementation." korean → "lang-mismatch-lines=1"
# 예: "결과임" "- npm test 통과함" korean → ""
# 예: "결과임" "- PR을 열었음: [owner/repo-name#420](https://github.com/owner/repo-name/pull/420)" korean → ""
# <마지막 답> <턴 글> <설정 언어> → lang-mismatch-lines 줄 | 빈 값. 코드 블록 · 인용 · 표 줄 · 백틱 안은 보지 않고, 글자 15개 이상인 줄만
# 본다(0.79.0+ — 40개일 때 'Now the implementation.' 같은 짧은 중간 보고가 빠졌다, 계획 lang-enforce-079 T7). 링크 · 주소도 뺀다.
# 줄마다 따로 보는 까닭: 긴 한국어 답 사이의 영어 한두 줄은 전체 비율로는 묻힌다(0.78.0+ — 2026-11-03 중간 보고가 세 번
# 영어로 샜는데 마지막 답만 보는 검사가 놓쳤다).
scv_lint_lang_turn() {
  local LC_ALL="${LC_ALL-}" last="${1:-}" turn="${2:-}" lang="${3:-}" line t pl infence=0 n=0
  local c x i len h l h4 l4 letters step=40 lo hi
  local re_link='^(.*)\[[^]]*\]\([^)]*\)(.*)$' re_url='^(.*)https?://[^[:space:]]*(.*)$'
  local -a pls=()
  # 0.99.0+ — 설정 언어의 글자(UTF-8 첫 바이트 범위)로 가른다: 한국어 한글 · 일본어 가나와 한자 · 중국어 한자(계획 lang-follow-setting).
  #   하위 셸 없이 고른다 — 이 함수는 줄마다 불린다(scv_lang_script 와 같은 범위).
  case "$lang" in
    korean|ko) lo=$'\xea'; hi=$'\xed' ;;
    japanese|ja) lo=$'\xe3'; hi=$'\xe9' ;;
    chinese|zh) lo=$'\xe4'; hi=$'\xe9' ;;
    *) return 0 ;;
  esac
  # 1) 줄을 다듬는다 — 글자 단위로(지금 로캘). 정규식은 맞을 수 있는 줄에서만 돌린다.
  while IFS= read -r line || [[ -n "$line" ]]; do
    t="${line#"${line%%[![:space:]]*}"}"
    if [[ "$t" == '```'* ]]; then infence=$(( 1 - infence )); continue; fi
    (( infence )) && continue
    [[ "$t" == $'\x3e'* || "$t" == \|* ]] && continue
    pl="$t"
    if [[ "$pl" == *\`*\`* ]]; then
      while [[ "$pl" =~ ^(.*)\`[^\`]*\`(.*)$ ]]; do pl="${BASH_REMATCH[1]} ${BASH_REMATCH[2]}"; done
    fi
    # 0.79.0+ — 링크([글](주소))와 맨 주소는 이름이다 — 세지 않는다(15자로 낮추자 'PR을 열었음: [저장소#420](https://…)' 가 걸렸다).
    if [[ "$pl" == *\[*\]\(*\)* ]]; then
      while [[ "$pl" =~ $re_link ]]; do pl="${BASH_REMATCH[1]} ${BASH_REMATCH[2]}"; done
    fi
    if [[ "$pl" == *http://* || "$pl" == *https://* ]]; then
      while [[ "$pl" =~ $re_url ]]; do pl="${BASH_REMATCH[1]} ${BASH_REMATCH[2]}"; done
    fi
    pls[${#pls[@]}]="$pl"
  done <<< "$turn"$'\n'"$last"
  (( ${#pls[@]} )) || return 0
  # 2) 글자를 센다 — 바이트 단위로. 줄마다 따로 띄우던 셸 둘(글자 수 · 한글 비율)을 없앴다.
  #    글자 수는 줄 전체에서, 한글 비율은 앞 4000바이트에서 본다(scv_lint_hangul_ratio 와 같은 셈).
  #    40바이트씩 잘라 센다 — 옛 셸은 긴 줄을 통째로 세면 길이의 제곱보다 느리다. 새 셸은 4000바이트씩 한다.
  [[ ${BASH_VERSINFO[0]} -ge 4 ]] && step=4000
  LC_ALL=C
  for pl in "${pls[@]}"; do
    len=${#pl}; i=0; h4=0; l4=0; letters=0
    while [[ $i -lt $len ]]; do
      [[ $i -ge 4000 && $letters -ge 15 ]] && break
      c="${pl:i:step}"
      x="${c//[^$lo-$hi]/}"; h=${#x}
      x="${c//[^A-Za-z]/}"; l=${#x}
      letters=$((letters + h + l))
      if [[ $i -lt 4000 ]]; then h4=$((h4 + h)); l4=$((l4 + l)); fi
      i=$((i + step))
    done
    (( letters >= 15 )) || continue
    if (( h4 + l4 == 0 )); then n=$((n + 1))
    elif [[ $(( h4 * 100 / (h4 + l4) )) -lt 20 ]]; then n=$((n + 1)); fi
  done
  (( n > 0 )) && printf 'lang-mismatch-lines=%s\n' "$n"
  return 0
}

# @pure
# 역할: 답 본문의 골격(다시 쓴 요청 위치 · 줄글 문단 길이 · 결론 줄과 불릿의 어미 · 긴 불릿 · 첫 내용의 코드값 · 결정표 추천 칸)이 계약을 벗어난 줄들을 낸다
# 종류: 판정/answer
# 예: $'> **다시 쓴 요청**: x\n\n**주제**\n- 결과임\n- 풀이함\n' → ""
# 예: $'결론이다. 둘째. 셋째.\n' → ""
# 예: $'결론이다. 둘째. 셋째.\n' 2 → "prose-long=3>2"
# 예: $'결론이다.\n\n> **다시 쓴 요청**: x\n' → "rewrite-not-top"
# 예: $'**주제**\n\n결론임.\n\n- 첫 문장임. 그래서 둘째 문장임.\n  이어 쓴 셋째 문장임.\n' 2 "" 6 → ""
# 답 본문 [+ 줄글 문단 문장 상한] [+ 설정 언어] [+ 불릿 문장 기준] → 위반 줄들 (없으면 빈 출력). 골격만 본다 — 내용은 판정하지 않는다. 본문: contracts/writing.md.
#   rewrite-not-top           다시 쓴 요청 인용이 있는데 답 맨 위가 아님
#   prose-long=<n>><cap>      줄글 문단의 문장 수가 둘째 인자(상한)를 넘음(첫 문단 하나만 알림) — 상한을 안 주면 보지 않는다.
#                             훅들은 0.96.0 부터 상한을 넘기지 않는다: 숫자로 박은 길이 규칙은 글을 뚝뚝 끊는다(Fable 5.2 가이드,
#                             계획 20261120-wookiya1364-rules-once-no-caps). 기능은 남겨 둔다(이 함수를 직접 부르는 쪽이 쓸 수 있게).
#   bullet-polite=<개수>      '~습니다' · '~해요' 로 끝나는 불릿 수(개조식 '~함 · ~임' 이 아님, 물음은 예외) — 문단 불릿은 그 끝을 본다
#   bullet-long=<n>><기준>    불릿 한 개의 문장 수가 넷째 인자(기준)를 넘음(첫 불릿 하나만 알림) — 기준을 안 주면 보지 않는다
#   lead-polite=<개수>        굵은 주제 바로 아래 결론 줄이 '~습니다' · '~해요' 로 끝남(물음은 예외)
#   lead-code=<값>            첫 내용 줄(불릿이나 줄글)의 코드값 (백틱 안 경로·버전·파일·설정 키)
#   decision-no-reco=<행>     결정표(| # | … |) 행의 셋째 열(추천)이 비어 있음
#   lang-mismatch=<n>%        셋째 인자(설정 언어)가 korean 인데 코드 · 인용 밖 글에 한글이 20% 미만(0.77.0+)
# 코드 블록 안은 보지 않는다. 근사이며, 오탐의 비용은 규칙 전문 한 번이다.
# 불릿 아래로 이어 쓴 줄(빈 줄 없이 이어진 줄, 빈 줄 뒤 들여 쓴 줄)은 그 불릿의 것으로 센다 — 줄글 문단이 아니다(0.94.0+).
scv_answer_lint() {
  local text="${1:-}" cap="${2:-0}" lang="${3:-}" bcap="${4:-0}" prose="" pl line t infence=0 seen=0 inquote=0 para="" first="" n polite=0 prose_done=0
  local intable=0 is_decision=0 row c1 c3 bt='`' gt=$'\x3e' pat_code pat_num rest tok bul="" bctx=0 afterbold=0 lead=0 blong_done=0 ends
  [[ "$cap" =~ ^[1-9][0-9]*$ ]] || cap=0
  [[ "$bcap" =~ ^[1-9][0-9]*$ ]] || bcap=0
  pat_code="${bt}([^${bt}]+)${bt}(.*)\$"
  pat_num='^[0-9]+[.)][[:space:]]'
  _scv_lint_flush() {
    if [[ -n "$bul" ]]; then   # 불릿 한 덩어리의 끝 — 이어 쓴 줄까지 합친 글로 어미와 길이를 본다
      [[ "$(scv_lint_bullet_polite "$bul")" == "1" ]] && polite=$((polite + 1))
      if (( bcap > 0 && ! blong_done )); then
        ends="${bul//[^.!?]/}"   # 문장 끝 글자가 기준보다 많을 때만 제대로 센다 — 짧은 불릿은 프로세스를 띄우지 않는다
        if (( ${#ends} > bcap )); then
          n="$(scv_lint_sentences "$bul")"
          (( n > bcap )) && { printf "bullet-long=%s${gt}%s\n" "$n" "$bcap"; blong_done=1; }
        fi
      fi
      bul=""
    fi
    [[ -n "$para" ]] || return 0
    [[ -z "$first" ]] && first="$para"
    if (( afterbold )); then   # 굵은 주제 바로 아래 줄글 = 결론 줄
      [[ "$(scv_lint_bullet_polite "$para")" == "1" ]] && lead=$((lead + 1))
      afterbold=0
    fi
    if (( cap > 0 && ! prose_done )); then
      n="$(scv_lint_sentences "$para")"
      (( n > cap )) && { printf "prose-long=%s${gt}%s\n" "$n" "$cap"; prose_done=1; }
    fi
    para=""
  }
  while IFS= read -r line || [[ -n "$line" ]]; do
    t="${line#"${line%%[![:space:]]*}"}"
    if [[ "$t" == '```'* ]]; then _scv_lint_flush; bctx=0; afterbold=0; infence=$((1 - infence)); continue; fi
    (( infence )) && continue
    if [[ -z "$t" ]]; then _scv_lint_flush; inquote=0; intable=0; (( bctx == 1 )) && bctx=2; continue; fi
    if (( ! seen )); then
      seen=1
      [[ "$(scv_is_rewrite_quote "$t")" == "1" ]] && { inquote=1; continue; }
    fi
    if [[ "${t:0:1}" == "$gt" ]]; then
      _scv_lint_flush; bctx=0; afterbold=0
      (( inquote )) && continue
      [[ "$(scv_is_rewrite_quote "$t")" == "1" ]] && printf 'rewrite-not-top\n'
      continue
    fi
    inquote=0
    pl="$t"; while [[ "$pl" =~ ^(.*)\`[^\`]*\`(.*)$ ]]; do pl="${BASH_REMATCH[1]} ${BASH_REMATCH[2]}"; done
    (( ${#prose} < 4000 )) && prose+="$pl "
    if [[ "$t" == \|* ]]; then
      _scv_lint_flush; bctx=0; afterbold=0
      if (( ! intable )); then
        intable=1; is_decision=0
        [[ "$t" =~ ^\|[[:space:]]*#[[:space:]]*\| ]] && is_decision=1
        continue
      fi
      (( is_decision )) || continue
      [[ "$t" =~ ^\|[[:space:]]*:?-+ ]] && continue
      row="${t#*|}"; c1="${row%%|*}"; row="${row#*|}"
      if [[ "$row" == *\|* ]]; then row="${row#*|}"; c3="${row%%|*}"; else c3=""; fi
      [[ "$c3" != *[![:space:]]* ]] && printf 'decision-no-reco=%s\n' "${c1//[[:space:]]/}"
      continue
    fi
    intable=0
    if [[ "$t" =~ $pat_num || "$t" == "- "* || "$t" == "* "* || "$t" == "+ "* ]]; then
      _scv_lint_flush; bctx=1; afterbold=0
      if [[ "$t" =~ $pat_num ]]; then t="${t#*[.)]}"; else t="${t:2}"; fi
      [[ -z "$first" ]] && first="$t"
      bul="$t"
      continue
    fi
    if [[ "$t" == \#* || "$t" == \*\** ]]; then
      _scv_lint_flush; bctx=0; afterbold=0
      [[ "$t" == \*\** ]] && afterbold=1
      continue
    fi
    # 불릿에 이어 쓴 줄: 빈 줄 없이 이어진 줄, 또는 빈 줄 뒤 들여 쓴 줄 — 그 불릿의 글이다.
    if (( bctx == 1 )) || { (( bctx == 2 )) && [[ "$line" == "  "* || "$line" == $'\t'* ]]; }; then
      bul="${bul:+$bul }$t"; bctx=1; continue
    fi
    bctx=0
    para="${para:+$para }$t"
  done <<<"$text"
  _scv_lint_flush
  unset -f _scv_lint_flush
  (( polite > 0 )) && printf 'bullet-polite=%s\n' "$polite"
  (( lead > 0 )) && printf 'lead-polite=%s\n' "$lead"
  if [[ -n "$lang" ]]; then
    local LC_ALL=C letters="${prose//[^A-Za-z$'\xea'-$'\xed']/}"
    scv_lint_lang_verdict "$lang" "$(scv_lint_hangul_ratio "$prose")" "${#letters}"
  fi
  rest="$first"
  while [[ "$rest" =~ $pat_code ]]; do
    tok="${BASH_REMATCH[1]}"; rest="${BASH_REMATCH[2]}"
    if [[ "$tok" == */* || "$tok" =~ ^[0-9]+\.[0-9]+ || "$tok" =~ ^[A-Z][A-Z0-9_]+$ || "$tok" =~ \.(sh|md|json|ya?ml|js|ts|py)$ ]]; then
      printf 'lead-code=%s\n' "$tok"
    fi
  done
  return 0
}

# @pure
# 역할: 답 글이 "긴 순서 글"인지 가린다 — 번호 순서가 4줄 이상 이어지거나, 화살표(→ · ->)가 하나만 든 줄이 3줄 이상. 코드 블록 · 표 · 인용 줄은 보지 않는다
# 종류: 판정/answer
# 예: $'1. 가\n2. 나\n3. 다\n4. 라' → "yes"
# 예: $'1. 가\n2. 나\n3. 다' → "no"
# 예: $'- 읽기 → 나누기\n- 나누기 → 묶기\n- 묶기 → 쓰기' → "yes"
# 예: $'```\n1. a\n2. b\n3. c\n4. d\n```' → "no"
# 예: "통과함." → "no"
scv_hs_seq_prose() {
  local text="${1:-}" line t rest incode=0 run=0 best=0 arrows=0 n pat_num='^[0-9]+[.)][[:space:]]' quote=$'\x3e' ascii=$'-\x3e'
  while IFS= read -r line; do
    t="${line#"${line%%[![:space:]]*}"}"
    if [[ "$t" == '```'* ]]; then incode=$((1 - incode)); continue; fi
    (( incode )) && continue
    [[ "$t" == "|"* || "${t:0:1}" == "$quote" ]] && continue
    if [[ "$t" =~ $pat_num ]]; then
      run=$((run + 1)); (( run <= best )) || best=$run
    elif [[ -n "$t" && "$line" == "$t" ]]; then
      run=0
    fi
    rest="${t//$ascii/→}"; n=0
    while [[ "$rest" == *→* ]]; do n=$((n + 1)); rest="${rest#*→}"; done
    (( n == 1 )) && arrows=$((arrows + 1))
  done <<< "$text"
  if (( 4 <= best || 3 <= arrows )); then printf 'yes'; else printf 'no'; fi
}

# @pure
# 역할: 답 글에 그림을 대신하는 것이 있는지 가린다 — 화살표가 둘 이상인 한 줄(A → B → C), 또는 표(| 줄 아래 |--- 줄)
# 종류: 판정/answer
# 예: $'흐름: 읽기 → 나누기 → 쓰기' → "yes"
# 예: $'| 항목 | 값 |\n|---|---|\n| a | 1 |' → "yes"
# 예: $'읽기 → 나누기\n그다음 쓰기' → "no"
# 예: "" → "no"
scv_hs_picture_shown() {
  local text="${1:-}" line t rest n prev="" ascii=$'-\x3e'
  while IFS= read -r line; do
    t="${line#"${line%%[![:space:]]*}"}"
    rest="${t//$ascii/→}"; n=0
    while [[ "$rest" == *→* ]]; do n=$((n + 1)); rest="${rest#*→}"; done
    (( 2 <= n )) && { printf 'yes'; return 0; }
    [[ "$prev" == "|"* && "$t" == "|"*-* && "${t//[|:[:space:]-]/}" == "" ]] && { printf 'yes'; return 0; }
    prev="$t"
  done <<< "$text"
  printf 'no'
}

# @pure
# 역할: 답 글이 흐름을 화살표 줄로 적었는지 가린다 — 화살표(→ · ->)가 둘 이상인 줄이 하나라도 있으면 yes. 코드 블록 · 표 · 인용 줄은 보지 않는다
# 종류: 판정/answer
# 예: $'흐름: 읽기 → 나누기 → 쓰기' → "yes"
# 예: $'읽기 → 나누기\n그다음 쓰기' → "no"
# 예: $'\x3e 요청: a → b → c\n결과만 적음' → "no"
# 예: $'```\na -\x3e b -\x3e c\n```' → "no"
# 예: $'| a → b → c | 1 |' → "no"
# 예: "" → "no"
scv_hs_flow_line() {
  local text="${1:-}" line t rest n incode=0 quote=$'\x3e' ascii=$'-\x3e'
  while IFS= read -r line; do
    t="${line#"${line%%[![:space:]]*}"}"
    if [[ "$t" == '```'* ]]; then incode=$((1 - incode)); continue; fi
    (( incode )) && continue
    [[ "$t" == "|"* || "${t:0:1}" == "$quote" ]] && continue
    rest="${t//$ascii/→}"; n=0
    while [[ "$rest" == *→* ]]; do n=$((n + 1)); rest="${rest#*→}"; done
    (( 2 <= n )) && { printf 'yes'; return 0; }
  done <<< "$text"
  printf 'no'
}

# @pure
# 역할: 그림 도구가 있는 세션에서 흐름을 글로만 보였는지 정한다 — 화살표 줄이 있고, 그 턴에 그림 도구를 0번 불렀고, 이 세션이 그 도구를 쓴 적이 있고(있다는 증거), 답이 600바이트 이상일 때만 picture=tool. 짧은 답은 글 그대로 둔다
# 종류: 판정/answer
# 예: yes 0 yes 900 → "picture=tool"
# 예: yes 1 yes 900 → ""
# 예: yes 0 no 900 → ""
# 예: yes 0 yes 200 → ""
# 예: no 0 yes 900 → ""
# 예: yes "" yes 900 → ""
scv_hs_picture_tool_due() {
  [[ "${1:-}" == yes && "${2:-}" == 0 && "${3:-}" == yes && "${4:-0}" =~ ^[0-9]+$ ]] && (( ${4:-0} >= 600 )) && printf 'picture=tool'
  return 0
}

# @pure
# 역할: 그림이 있어야 했는데 없었는지 정한다 — 긴 순서 글이고, 그 턴에 그림 도구를 0번 불렀고, 그림을 대신하는 것도 없을 때만 picture=1. 도구 호출 수를 모르면(빈 값) 잡지 않는다
# 종류: 판정/answer
# 예: yes 0 no → "picture=1"
# 예: yes 1 no → ""
# 예: yes 0 yes → ""
# 예: no 0 no → ""
# 예: yes "" no → ""
scv_hs_picture_due() {
  [[ "${1:-}" == yes && "${2:-}" == 0 && "${3:-}" == no ]] && printf 'picture=1'
  return 0
}

# @pure
# 역할: 린트 위반과 스위치로 규칙 전문을 다음 턴에 다시 실을지(1|0)와 다음 턴 경고 줄을 정한다
# 종류: 판정/gate
# 예: $'prose-long=4\x3e2' on → $'1\x1f[SCV 답 모양] 직전 답이 답 모양 계약을 벗어났다 (prose-long=4\x3e2) — 규칙 전문을 이번 턴에 다시 싣는다.'
# 예: "" on → $'0\x1f'
# 예: $'prose-long=4\x3e2' off → $'0\x1f'
# <린트 위반 줄들> <린트 스위치 on|off> [설정 언어 — 0.79.0+, 언어 위반이면 경고에 언어 이름]
#   → "<reload 0|1>\x1f<다음 턴 경고 줄들(\n 구분, 없으면 빈)>" (reload 1 = 경고를 남겨 다음 턴에 규칙 전문을 다시 싣는다)
# 판정만 한다 — 경고 파일 쓰기는 효과부(경고가 남은 턴에 매 턴 규칙 글이 전문으로 실린다). 스위치가 꺼져 있으면 아무것도 하지 않는다.
# 0.109.0 까지는 앞에 지문 메아리 판정과 그 스위치를 받았다 — 그 검사가 없어져 인자도 뺐다.
scv_drift_decide() {
  local viol="${1:-}" lsw="${2:-on}" lang="${3:-}" us=$'\x1f' reload=0 warn="" nviol=0 line name=""
  if [[ "$lsw" == "on" && "$viol" == *[![:space:]]* ]]; then
    while IFS= read -r line; do [[ "$line" == *[![:space:]]* ]] && nviol=$((nviol + 1)); done <<<"$viol"
    if (( nviol > 0 )); then
      reload=1
      warn="[SCV 답 모양] 직전 답이 답 모양 계약을 벗어났다 (${viol//$'\n'/ · }) — 규칙 전문을 이번 턴에 다시 싣는다."
      # 0.79.0+ — 언어가 어긋났으면 어느 언어로 쓸지 같은 줄에 적는다(전에는 언어 이름이 없어 고쳐지지 않았다, 2026-11-03 slay 세션).
      case "$lang" in korean|ko) name="한국어" ;; ""|english|en) name="" ;; *) name="$lang" ;; esac
      [[ -n "$name" && "$viol" == *lang-mismatch* ]] && warn+=" 답과 도구 사이 중간 보고를 모두 ${name}로 써라."
      # 0.94.0+ — 새 표시 둘은 무엇을 고칠지 말로 덧붙인다(표시 이름만으로는 알 수 없다).
      [[ "$viol" == *bullet-long* ]] && warn+=" 불릿 하나가 너무 길다 — 한 화면에 들어오게 생각을 나눠라."
      [[ "$viol" == *lead-polite* ]] && warn+=" 굵은 주제 아래 결론 줄은 개조식('~함 · ~임')으로 끝내라."
    fi
  fi
  printf '%s%s%s' "$reload" "$us" "$warn"
}

# @pure
# 역할: 시각 · 턴 · 위반 수 · reload 를 드리프트 로그 한 줄로 만든다
# 종류: 조립
# 예: 09:30 3 $'lead-missing\n' 1 → "09:30 turn=3 lint=1 reload=1"
# 예: 09:30 3 "" 0 host → "09:30 turn=3 lint=0 reload=0 src=host"
# <시각> <turn> <위반 줄들> <reload> [본문 출처] → 드리프트 로그 한 줄. 세션 뒤 "흐려진 턴" 을 세는 자료.
# 0.109.0 까지의 줄에는 turn 뒤에 echo=<지문 메아리 판정> 칸이 있었다 — 그 검사가 없어져 칸도 없다.
scv_drift_line() {
  local now="${1:-?}" turn="${2:-0}" viol="${3:-}" reload="${4:-0}" src="${5:-}" nviol=0 line
  while IFS= read -r line; do [[ "$line" == *[![:space:]]* ]] && nviol=$((nviol + 1)); done <<<"$viol"
  printf '%s turn=%s lint=%s reload=%s' "$now" "$turn" "$nviol" "$reload"
  # v0.51.0+: 린트가 본 본문의 출처. 안 주면 출처 칸 없이 낸다.
  [[ -n "$src" ]] && printf ' src=%s' "$src"
  return 0
}

# @pure
# 역할: 턴 스트림에서 마지막 사람 프롬프트 뒤의 어시스턴트 텍스트만 줄바꿈으로 이어 낸다
# 종류: 꺼내기
# 예: $'U\nA\x1fold\nU\nA\x1fnew1\x1esub\nA\x1fnew2\n' → $'new1\nsub\nnew2'
# 턴 스트림 → 이번 턴의 어시스턴트 텍스트. 스트림은 줄마다 "U"(사람이 쓴 프롬프트) 또는
# "A\x1f<텍스트, 줄바꿈은 \x1e>"(어시스턴트 텍스트 블록들). 마지막 U 이후의 A 만 줄바꿈으로 이어붙인다.
# U 가 하나도 없으면 빈값 — 창 안에서 턴 경계를 못 찾았으니 낡은 답을 볼 바에는 검사를 생략한다(안전 쪽).
# 도구 결과(tool_result)는 사람 프롬프트가 아니므로 효과부의 필터가 U 로 내지 않는다.
scv_turn_slice() {
  local stream="${1:-}" line buf="" seen=0 us=$'\x1f' rs=$'\x1e' t k
  local -a parts=()
  while IFS= read -r line; do
    case "$line" in
      U) seen=1; buf="" ;;
      A"$us"*)
        t="${line#A"$us"}"
        # \x1e → 줄바꿈. 패턴 치환(${t//…/…})을 쓰지 않는다 — 맥 기본 bash 3.2 는 큰 글(한 메시지 10만 바이트)의 치환에
        # 2분 넘게 걸렸다(2026-10-01 실측). 구분 글자로 나눠 다시 잇는다 — 히어스트링이 끝에 붙이는 줄바꿈 하나만 걷어 내면
        # 앞 · 뒤 · 연속 구분 글자까지 치환과 바이트로 같다.
        if [[ "$t" == *"$rs"* ]]; then
          parts=(); IFS="$rs" read -r -d '' -a parts <<<"$t" || true
          t=""; for (( k = 0; k < ${#parts[@]}; k++ )); do (( k )) && t+=$'\n'; t+="${parts[k]}"; done
          t="${t%$'\n'}"
        fi
        [[ "$t" == *[![:space:]]* ]] || continue
        [[ -n "$buf" ]] && buf+=$'\n'
        buf+="$t" ;;
    esac
  done <<<"$stream"
  (( seen )) || return 0
  printf '%s' "$buf"
}

# @pure
# 역할: 호스트가 넘긴 답을 먼저, 없으면 원본의 이번 턴 텍스트를 골라 "출처\x1f본문" 으로 낸다 (둘 다 없으면 none)
# 종류: 고르기
# 예: "host text" "turn text" → $'host\x1fhost text'
# 예: "" "" → $'none\x1f'
# <호스트가 넘긴 마지막 답> <원본의 이번 턴 텍스트> → "<src>\x1f<본문>". src ∈ host | transcript | none.
# 호스트 값이 1순위(공식 문서: 원본은 늦게 적힐 수 있다), 없으면 원본의 이번 턴, 그래도 없으면 none(린트 생략).
scv_stop_pick_source() {
  local host="${1:-}" turn="${2:-}" us=$'\x1f'
  if [[ "$host" == *[![:space:]]* ]]; then printf 'host%s%s' "$us" "$host"
  elif [[ "$turn" == *[![:space:]]* ]]; then printf 'transcript%s%s' "$us" "$turn"
  else printf 'none%s' "$us"; fi
}
