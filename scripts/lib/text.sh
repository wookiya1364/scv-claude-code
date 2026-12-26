#!/usr/bin/env bash
# lib/text.sh — 여러 기능이 같이 쓰는 글자 다듬기. 어느 기능의 것도 아니다.
#
# 맥 기본 bash 는 3.2 라 ${v,,} 가 없다(bash 4 부터). 그 문법을 쓴 곳들이 맥에서 조용히 깨졌다 —
# 기록 색인 종류 맞추기 · 결정 이름 · 작성자 이름(2026-11-01 순수함수 사전 검사가 찾음).

# @pure
# 역할: ASCII 대문자만 소문자로 바꾼다 — 공백 · 한글 · 기호는 그대로(맥 기본 bash 3.2 에서도 됨)
# 종류: 다듬기
# 예: " AbC-1 " → " abc-1 "
# 예: "한글 OK" → "한글 ok"
# 예: "" → ""
# 글자 범위([A-Z])는 쓰지 않는다 — bash 3.2 는 UTF-8 지역 설정에서 [A-Z] 가 소문자까지 맞춘다.
# 대문자 26자를 그대로 적어 표로 바꾼다(model-prompting 의 id 정규화에서 옮겨 옴).
scv_lower() {
  local s="${1:-}" up="ABCDEFGHIJKLMNOPQRSTUVWXYZ" lo="abcdefghijklmnopqrstuvwxyz" out="" c i head
  for (( i = 0; i < ${#s}; i++ )); do
    c="${s:i:1}"
    case "$up" in
      *"$c"*) head="${up%%"$c"*}"; out+="${lo:${#head}:1}" ;;
      *) out+="$c" ;;
    esac
  done
  printf '%s' "$out"
}

# git 은 탭 · 따옴표 · 역슬래시 · 줄바꿈이 든 파일 이름을 "a\tb" 처럼 따옴표로 바꿔 적는다(core.quotepath=off 면 한글은 그대로).
_SCV_AWK_GIT_NAMES='BEGIN { m["a"] = "\007"; m["b"] = "\b"; m["t"] = tab; m["v"] = "\013"; m["f"] = "\f"; m["r"] = "\r"; m["\""] = "\""; m["\\"] = "\\" }
    function plain(s,   out, i, c) {
      out = ""
      while ((i = index(s, "\\")) != 0) {
        out = out substr(s, 1, i - 1); c = substr(s, i + 1, 1)
        if (c ~ /[0-7]/) { out = out sprintf("%c", substr(s, i + 1, 1) * 64 + substr(s, i + 2, 1) * 8 + substr(s, i + 3, 1)); s = substr(s, i + 4) }
        else if (c in m) { out = out m[c]; s = substr(s, i + 2) }
        else return ""
      }
      return out s
    }
    { at = 0; if (substr($0, 1, 1) == ":") at = index($0, "\t")
      name = substr($0, at + 1)
      if (length(name) != 1 && name ~ /^".*"$/ && (p = plain(substr(name, 2, length(name) - 2))) != "") print substr($0, 1, at) p; else print }'

# @deterministic
# 역할: git 이 따옴표로 바꿔 적은 파일 이름 줄들을 진짜 이름으로 되돌린다 — 이름 속 탭은 둘째 값으로 바꾼다(안 주면 탭 그대로). 커밋 기록의 줄(: 로 시작)은 첫 탭 뒤가 이름이다. 줄바꿈이 든 이름은 한 줄로 적을 수 없어 그대로 둔다
# 종류: 변환
# 예: $'a.js\n"t\\tb.js"' → $'a.js\nt\tb.js'
# 예: '"t\tb.js"' " " → "t b.js"
# 예: '"q\"u\\x.js"' → 'q"u\x.js'
# 예: $':100644 100644 aa bb M\t"q\\"u.js"' → $':100644 100644 aa bb M\tq"u.js'
# 예: '"a\nb"' → '"a\nb"'
# 예: "" → ""
scv_git_names() {
  # 따옴표로 바뀐 이름은 드물다 — 없으면 그대로 낸다
  case "${1:-}" in *\"*) ;; *) printf '%s' "${1:-}"; return 0 ;; esac
  printf '%s\n' "$1" | SCV_TAB="${2:-$'\t'}" LC_ALL=C awk 'BEGIN { tab = ENVIRON["SCV_TAB"] }
    '"$_SCV_AWK_GIT_NAMES" | LC_ALL=C awk 'NR != 1 { printf "\n" } { printf "%s", $0 }'
}

# @pure
# 역할: 글을 바이트 수 한도에서 자르되 글자 중간에서는 자르지 않는다 — 걸친 글자는 통째로 뺀다. 깨진 글자가 든 줄은 맥의 sed 가 읽지 못한다
# 종류: 변환
# 예: "가나다" 7 → "가나"
# 예: "가나다" 6 → "가나"
# 예: "a가" 3 → "a"
# 예: "abc" 2 → "ab"
# 예: "가" 10 → "가"
# 예: "" 5 → ""
scv_cut_bytes() {
  local LC_ALL=C s="${1:-}" n="${2:-0}" next
  next="${s:n:1}"; s="${s:0:n}"
  case "$next" in
    [$'\x80'-$'\xbf'])   # 자른 자리 뒤가 글자의 이어지는 바이트다 — 그 글자의 첫 바이트까지 뺀다
      while [[ "$s" == *[$'\x80'-$'\xbf'] ]]; do s="${s%?}"; done
      s="${s%?}" ;;
  esac
  printf '%s' "$s"
}

# @pure
# 역할: 한 줄이 다시 쓴 요청 인용 줄(> **다시 쓴 요청**: · > **Rewritten request**: · > **書き直した依頼**:)인지 1|0 으로 정한다
# 종류: 판정/answer
# 예: "> **다시 쓴 요청**: 정리해 줘" → "1"
# 예: "  >Rewritten request: fix" → "1"
# 예: "다시 쓴 요청: 인용 아님" → "0"
# 예: "> 다른 인용" → "0"
# 앞 공백 · 인용 기호 뒤 공백 · 꾸밈 글자(* _)는 무시한다. 이름표 목록은 이곳 하나다 —
# 다시 쓴 요청이 맨 위에 있는지 보는 판정(model-prompting)과 답 모양 검사(help-state)가 같이 쓴다.
scv_is_rewrite_quote() {
  local t="${1:-}" q=$'\x3e' w win=64 len
  len=${#t}
  # 판정에는 줄 머리만 있으면 된다(가장 긴 문구가 17자). 긴 줄 전체에서 * 와 _ 를 지우지 않고,
  # 머리 토막에서 답이 정해질 때까지만 본다 — 모자라면 토막을 4배로 늘린다.
  while :; do
    w="${t:0:win}"
    w="${w#"${w%%[![:space:]]*}"}"
    if [[ -n "$w" ]]; then
      [[ "${w:0:1}" == "$q" ]] || { printf '0'; return 0; }
      w="${w:1}"; w="${w//\*/}"; w="${w//_/}"; w="${w#"${w%%[![:space:]]*}"}"
    fi
    (( ${#w} >= 17 || win >= len )) && break
    win=$((win * 4))
  done
  case "$w" in
    "다시 쓴 요청"*|"Rewritten request"*|"rewritten request"*|"書き直した依頼"*) printf '1' ;;
    *) printf '0' ;;
  esac
}

# @pure
# 역할: 글을 HTML 본문에 그대로 넣을 수 있게 & 와 꺾쇠를 글자 표기(&amp; · &lt; · &gt;)로 바꾼다
# 종류: 다듬기
# 예: "a & b" → "a &amp; b"
# 예: $'\x3cb\x3e굵게' → "&lt;b&gt;굵게"
# 예: "" → ""
# 꺾쇠는 변수로 적는다 — 순수성 검사가 꺾쇠를 파일 읽기 · 쓰기와 가르지 못한다. 바꿀 글은 따옴표 안에 둔다(bash 5.2+ 는 따옴표 밖의 & 를 맞춘 글로 읽는다).
scv_html_escape() {
  local s="${1:-}" lt=$'\x3c' gt=$'\x3e' amp='&amp;' elt='&lt;' egt='&gt;'
  s=${s//&/"$amp"}; s=${s//"$lt"/"$elt"}; s=${s//"$gt"/"$egt"}
  printf '%s' "$s"
}
