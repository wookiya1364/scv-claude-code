#!/usr/bin/env bash
# lib/model-prompting.sh — 모델별 프롬프팅의 순수부. 문자열을 받아 문자열을 낸다.
#
# "지금 모델의 공식 프롬프팅 가이드 원문을 읽어야 하나" 를 정하는 데 쓴다(매 턴 훅 · 등록 · 도움말이 묻는다). 코어는 모델
# 이름을 모른다 — 래퍼가 싣는 색인(INDEX.tsv)을 데이터로만 읽는다. 원문 파일과 색인은 래퍼에 있고,
# 호스트 프로필의 SCV_PROMPTING_GUIDES 가 그 폴더를 알려 준다.
#
# 색인 형식 (탭 구분, # 로 시작하는 줄과 빈 줄은 무시):
#   <모델 id>  <키>  <파일>  <원본 주소>  <가져온 날짜 YYYY-MM-DD>
#   *          <키>  <파일>  <원본 주소>  <날짜>        — 모든 모델에 붙는 공통 원문(있으면)
#   @refresh   <갱신 명령의 스크립트 경로(색인 폴더 기준)>
#
# 읽음 기록 (.help-guide, 한 줄): <맥락 지문>\x1f<정규화 모델 id>
#   맥락 지문(세션 상태 표식의 nonce)은 컨텍스트에 묶인 값이다 — 세션 전환 · 압축 · /clear · 재개에서 비워지고,
#   그 뒤 처음 읽음 표시를 할 때(mark) 새로 생긴다. 그래서 "같은 지문" = "같은 컨텍스트".
#
# 계약: core/contracts/purity.md · 규약: protocols/help/prompt-refine.md

_SCV_MP_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)"
# shellcheck source=metrics.sh
source "$_SCV_MP_LIB_DIR/metrics.sh"   # scv_mx_civil_to_minutes — 날짜 산술을 한 곳에서
# shellcheck source=text.sh
source "$_SCV_MP_LIB_DIR/text.sh"      # scv_lower — 맥 기본 bash 3.2 에서도 되는 소문자

# @pure
# 역할: 모델 id 를 앞뒤 공백 없이 소문자로 바꾸고 끝의 "[…]" 표기를 지운다
# 종류: 다듬기
# 예: "  Model-X-4[1m] " → "model-x-4"
# 예: "X-5" → "x-5"
# <원시 모델 id> → 정규화 id: 앞뒤 공백 제거 · 소문자 · 끝의 "[…]" 표기(예: 컨텍스트 길이) 제거.
# 소문자 바꾸기는 lib/text.sh 의 scv_lower(bash 3.2 에서도 되는 글자 표) 를 쓴다.
scv_mp_normalize_id() {
  local s="${1:-}"
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  s="${s%%\[*}"
  s="${s%"${s##*[![:space:]]}"}"
  scv_lower "$s"
}

# @pure
# 역할: 색인에서 모델 id 가 정확히 맞는 첫 행의 키 · 파일 · 날짜를 탭으로 잇는다
# 종류: 꺼내기
# 예: "m-2" $'m-1\tk1\tf1.md\tu\t2026-01-01\nm-2\tk2\tf2.md\tu\t2026-02-02' → $'k2\tf2.md\t2026-02-02'
# 예: "zz" $'m-1\tk1\tf1.md\tu\t2026-01-01\nm-2\tk2\tf2.md\tu\t2026-02-02' → ""
# <정규화 id> <색인 텍스트> → "<키>\t<파일>\t<가져온 날짜>" (정확히 일치하는 첫 행) 또는 빈 값.
# 접두어로 맞추지 않는다 — 앞이 같은 id(예: "x-5" 와 "x-5-5")가 있기 때문이다.
scv_mp_lookup() {
  local id="${1:-}" index="${2:-}" mid key file src fetched
  [[ -n "$id" ]] || return 0
  while IFS=$'\t' read -r mid key file src fetched || [[ -n "$mid" ]]; do
    [[ -z "$mid" || "$mid" == \#* || "$mid" == "*" || "$mid" == @* ]] && continue
    if [[ "$(scv_mp_normalize_id "$mid")" == "$id" && -n "$key" && -n "$file" ]]; then
      printf '%s\t%s\t%s' "$key" "$file" "$fetched"
      return 0
    fi
  done <<< "$index"
  return 0
}

# @pure
# 역할: 색인에서 모든 모델에 붙는 공통 원문의 파일과 날짜를 꺼낸다
# 종류: 꺼내기
# 예: $'*\tcommon\tc.md\tu\t2026-01-01' → $'c.md\t2026-01-01'
# 예: $'m-1\tk1\tf1.md\tu\t2026-01-01\nm-2\tk2\tf2.md\tu\t2026-02-02' → ""
# <색인 텍스트> → 공통 원문 "<파일>\t<가져온 날짜>" 또는 빈 값.
scv_mp_common() {
  local index="${1:-}" mid key file src fetched
  while IFS=$'\t' read -r mid key file src fetched || [[ -n "$mid" ]]; do
    if [[ "$mid" == "*" && -n "$file" ]]; then printf '%s\t%s' "$file" "$fetched"; return 0; fi
  done <<< "$index"
  return 0
}

# @pure
# 역할: 색인의 "@이름" 행(예: refresh)의 값을 꺼낸다
# 종류: 꺼내기
# 예: $'@refresh\tr.sh' refresh → "r.sh"
# 예: $'@refresh\tr.sh' other → ""
# <색인 텍스트> <이름> → "@<이름>" 행의 값 (예: refresh → 갱신 스크립트 경로) 또는 빈 값.
scv_mp_meta() {
  local index="${1:-}" name="${2:-}" mid val rest
  [[ -n "$name" ]] || return 0
  while IFS=$'\t' read -r mid val rest || [[ -n "$mid" ]]; do
    if [[ "$mid" == "@$name" && -n "$val" ]]; then printf '%s' "$val"; return 0; fi
  done <<< "$index"
  return 0
}

# @pure
# 역할: 읽음 기록 한 줄을 "지문 모델id" 두 칸으로 나눠 다듬는다(깨졌으면 빈 칸)
# 종류: 꺼내기
# 예: $'abc\x1fm-1' → $'abc\x1fm-1'
# 예: abc → $'\x1f'
# <읽음 기록 한 줄> → "<지문>\x1f<모델 id>" (깨졌으면 빈 필드).
scv_mp_read_parse() {
  local s="${1:-}" us=$'\x1f' nonce="" model=""
  if [[ "$s" == *"$us"* ]]; then nonce="${s%%"$us"*}"; model="${s#*"$us"}"; model="${model%%"$us"*}"; fi
  nonce="${nonce//[[:space:]]/}"; model="${model//[[:space:]]/}"
  printf '%s%s%s' "$nonce" "$us" "$model"
}

# @pure
# 역할: 색인 행 유무 · 읽음 기록 · 지금 지문 · 모델 id 로 원문을 읽어야 하는지(load · loaded · none) 정한다
# 종류: 판정/gate
# 예: 1 $'n1\x1fm' n1 m → "loaded"
# 예: 1 "" n1 m → "load"
# 예: 0 "" n1 m → "none"
# <색인에 행이 있나 0|1> <읽음 기록(파싱됨)> <지금 규약 지문> <지금 정규화 id> → load | loaded | none
#   none   : 행이 없다(모름 · 색인에 없음 · 끔).
#   loaded : 이 컨텍스트(같은, 비어 있지 않은 지문)에서 같은 모델 원문을 이미 읽었다.
#   load   : 그 밖 — 처음, 모델이 바뀜, 컨텍스트가 바뀜(지문이 다르거나 비었음), 기록이 지워짐·깨짐.
scv_mp_decision() {
  local have="${1:-0}" rec="${2:-}" nonce="${3:-}" id="${4:-}" us=$'\x1f' rnonce rmodel
  if [[ "$have" != "1" || -z "$id" ]]; then printf 'none'; return 0; fi
  rnonce="${rec%%"$us"*}"; rmodel="${rec#*"$us"}"
  if [[ -n "$rnonce" && "$rnonce" == "$nonce" && -n "$rmodel" && "$rmodel" == "$id" ]]; then printf 'loaded'; else printf 'load'; fi
}

# @pure
# 역할: 색인 폴더 안의 평범한 파일 이름이면 그대로, 경로 · 점 시작 · ".." 이면 빈 값을 낸다
# 종류: 판정
# 예: "guide-1.md" → "guide-1.md"
# 예: "../x" → ""
# <이름> → 색인 폴더 안의 평범한 파일 이름이면 그대로, 아니면 빈 값. 경로 구분자 · 점으로 시작 · ".." 금지 —
# 색인은 래퍼가 싣는 데이터지만, 그 값을 모델에게 "읽으라" 는 경로와 명령으로 내보내므로 폴더 밖을 가리키지 못하게 한다.
scv_mp_safe_name() {
  local n="${1:-}" ok="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-" c i
  [[ -n "$n" && "$n" != .* && "$n" != *..* ]] || return 0
  for (( i = 0; i < ${#n}; i++ )); do
    c="${n:i:1}"
    case "$ok" in *"$c"*) ;; *) return 0 ;; esac
  done
  printf '%s' "$n"
}

# @pure
# 역할: 가이드 원문 이름과 그 발췌본이 있는지로, help 가 읽게 할 파일 이름을 고른다
# 종류: 판정
# 예: best-practices.md 1 → "excerpt-best-practices.md"
# 예: best-practices.md 0 → "best-practices.md"
# <원문 이름> <발췌본 "excerpt-<원문 이름>" 이 폴더에 평범한 파일로 있나 0|1> → 읽힐 이름.
# v0.83.0+: 발췌본은 래퍼가 원문에서 기계적으로 뽑아 싣는 것(요구 항목 인용이 든 구역만, 원문 그대로) —
# 압축 · 세션 시작마다 다시 읽는 양을 줄인다. 원문 사본은 그대로 두고 검사의 기준으로 남는다.
scv_mp_read_name() {
  local n="${1:-}" has="${2:-0}"
  [[ -n "$n" ]] || return 0
  if [[ "$has" == "1" ]]; then printf 'excerpt-%s' "$n"; else printf '%s' "$n"; fi
}

# @pure
# 역할: 가져온 날짜부터 오늘까지 지난 일수를 센다(형식 오류면 빈 값)
# 종류: 세기
# 예: 2026-01-01 2026-01-11 → "10"
# 예: 2026-01-11 2026-01-01 → "0"
# <가져온 날짜 YYYY-MM-DD> <오늘 YYYY-MM-DD> → 경과 일수(정수) 또는 빈 값(형식 오류).
scv_mp_age_days() {
  local a b
  a="$(scv_mx_civil_to_minutes "${1:-} 00:00")"; b="$(scv_mx_civil_to_minutes "${2:-} 00:00")"
  [[ -n "$a" && -n "$b" ]] || return 0
  (( b >= a )) || { printf '0'; return 0; }
  printf '%s' $(( (b - a) / 1440 ))
}

# @pure
# 역할: 결정 · 키 · 경로 · 경과 일수로 help 의 GUIDE 출력 줄들을 만든다
# 종류: 조립
# 예: load k1 m.md c.md 5 90 "" "" → $'GUIDE: load k1\nGUIDE_FILE: m.md\nGUIDE_FILE: c.md\n'
# 예: loaded k1 "" "" 100 90 r.sh "" → $'GUIDE: loaded k1\nGUIDE_STALE: 100 days old (limit 90) — refresh: bash "r.sh"\n'
# 예: none → $'GUIDE: none\n'
# <결정> <키> <모델 원문 경로> <공통 원문 경로> <경과 일수> <기준 일수> <갱신 스크립트 경로> <빠진 파일>
#   → help 출력 줄들:
#   GUIDE: none | GUIDE: loaded <키> | GUIDE: load <키>
#   GUIDE_FILE: <경로>            (load 일 때, 모델 원문 다음 공통 원문)
#   GUIDE_STALE: <n> days old (limit <기준>) — refresh: bash "<스크립트>"   (경과가 기준을 넘을 때)
#   GUIDE_MISSING: <파일>        (색인엔 있는데 디스크에 없을 때 — 결정은 none)
scv_mp_guide_lines() {
  local dec="${1:-none}" key="${2:-}" mfile="${3:-}" cfile="${4:-}" age="${5:-}" max="${6:-90}" refresh="${7:-}" missing="${8:-}"
  [[ "$max" =~ ^[0-9]+$ ]] || max=90
  if [[ -n "$missing" ]]; then
    printf 'GUIDE: none\nGUIDE_MISSING: %s\n' "$missing"
    return 0
  fi
  case "$dec" in
    load)
      printf 'GUIDE: load %s\n' "$key"
      [[ -n "$mfile" ]] && printf 'GUIDE_FILE: %s\n' "$mfile"
      [[ -n "$cfile" ]] && printf 'GUIDE_FILE: %s\n' "$cfile" ;;
    loaded) printf 'GUIDE: loaded %s\n' "$key" ;;
    *) printf 'GUIDE: none\n'; return 0 ;;
  esac
  if [[ "$age" =~ ^[0-9]+$ ]] && (( age > max )); then
    if [[ -n "$refresh" ]]; then printf 'GUIDE_STALE: %s days old (limit %s) — refresh: bash "%s"\n' "$age" "$max" "$refresh"
    else printf 'GUIDE_STALE: %s days old (limit %s)\n' "$age" "$max"; fi
  fi
  return 0
}

# @pure
# 역할: 스위치 값을 on|off 로 정한다(기본 on, "off" 만 끈다)
# 종류: 판정
# 예: " OFF " → "off"
# 예: "" → "on"
# 예: yes → "on"
# 예: "off[1m]" → "off"
# <스위치 값> → on|off (기본 on; "off" 만 끈다, 대소문자·따옴표·공백 무시).
scv_mp_switch() {
  local v
  v="$(scv_mp_normalize_id "${1:-}")"; v="${v//\"/}"; v="${v//\'/}"; v="${v//[[:space:]]/}"
  if [[ "$v" == "off" ]]; then printf 'off'; else printf 'on'; fi
}

# @pure
# 역할: 프로필 값이 절대 경로면 그대로, 상대 경로면 코어 루트 아래 경로로 바꾼다
# 종류: 변환
# 예: /root guides → "/root/guides"
# 예: /root /abs/g → "/abs/g"
# 예: /root "" → ""
# <코어 루트> <프로필 값> → 색인 폴더 경로. 절대 경로면 그대로, 상대면 코어 루트 기준. 빈 값이면 빈 값.
scv_mp_guides_dir() {
  local root="${1:-}" v="${2:-}"
  [[ -n "$v" ]] || return 0
  case "$v" in
    /*) printf '%s' "$v" ;;
    *) printf '%s/%s' "${root%/}" "$v" ;;
  esac
}

# @pure
# 역할: 대화 기록의 모델 id 로 저널 화자 이름("assistant · id")을 만든다
# 종류: 조립
# 예: "claude-x-4[1m]" → "assistant · claude-x-4[1m]"
# 예: "a b!" → "assistant · ab"
# 예: "" → "assistant"
# <답한 모델 id(대화 기록에서)> → 저널 화자 이름: "assistant" 또는 "assistant · <id>".
# id 는 글자·숫자·. _ : - [ ] 만 남긴다 — 제목 줄에 들어가는 값이라 다른 글자는 버린다. 64자까지.
scv_mp_speaker_label() {
  local raw="${1:-}" out="" c i
  for (( i = 0; i < ${#raw} && ${#out} < 64; i++ )); do
    c="${raw:i:1}"
    case "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._:[]-" in *"$c"*) out+="$c" ;; esac
  done
  if [[ -n "$out" ]]; then printf 'assistant · %s' "$out"; else printf 'assistant'; fi
}

# ---------------------------------------------------------------- 결과로 판정 (v0.60.0+)
# 원문을 읽으라고 한 턴(도움말 · 등록이 GUIDE: load 를 낸 턴)에 읽음 표시가 없거나, 다시 쓴 요청을 기록했는데 답에 인용이 없으면
# 멈춤 훅이 다음 턴 경고를 예약한다. 판정은 여기, 읽고 쓰기는 model-prompting.sh stop.
# 이번 턴 기록 (.help-guide-turn, 한 줄): <지문>\x1f<정규화 모델 id>\x1f<결정 load|loaded>\x1f<키>

# @pure
# 역할: 이번 턴 기록 한 줄을 "지문 모델 결정 키" 로 나눈다(결정이 load|loaded 가 아니면 빈 값)
# 종류: 꺼내기
# 예: $'n\x1fm\x1fload\x1fk' → $'n\x1fm\x1fload\x1fk'
# 예: $'n\x1fm\x1fnone\x1fk' → ""
# <턴 기록 한 줄> → "<지문>\x1f<모델>\x1f<결정>\x1f<키>" (결정이 load|loaded 가 아니면 빈 값).
scv_mp_turn_parse() {
  local s="${1:-}" us=$'\x1f' nonce model dec key rest
  [[ "$s" == *"$us"*"$us"* ]] || return 0
  nonce="${s%%"$us"*}"; rest="${s#*"$us"}"
  model="${rest%%"$us"*}"; rest="${rest#*"$us"}"
  dec="${rest%%"$us"*}"; key=""; [[ "$rest" == *"$us"* ]] && key="${rest#*"$us"}"
  key="${key%%"$us"*}"
  case "$dec" in load|loaded) ;; *) return 0 ;; esac
  [[ -n "$model" ]] || return 0
  printf '%s%s%s%s%s%s%s' "$nonce" "$us" "$model" "$us" "$dec" "$us" "$key"
}

# @pure
# 역할: 이 컨텍스트에서 그 모델 원문을 이미 읽었는지 1|0 으로 정한다
# 종류: 판정
# 예: $'n\x1fm\x1fload\x1fk' $'n\x1fm' cur → "1"
# 예: $'n\x1fm\x1fload\x1fk' $'z\x1fm' cur → "0"
# 예: $'n\x1fm\x1fload\x1fk' $'cur\x1fm' cur → "1"
# <턴 기록(파싱됨)> <읽음 기록(파싱됨)> <지금 지문> → 1(이 컨텍스트에서 그 모델을 읽음) | 0.
# 읽음 기록의 지문이 턴 기록의 지문 또는 지금 지문과 같아야 한다 — 턴 기록은 읽음 표시보다 먼저 적혀 지문이 아직
# 없을 때의 것일 수 있어서 둘 다 본다. 빈 지문은 증거가 아니다.
scv_mp_was_read() {
  local turn="${1:-}" rec="${2:-}" cur="${3:-}" us=$'\x1f' tnonce tmodel rnonce rmodel
  tnonce="${turn%%"$us"*}"; tmodel="${turn#*"$us"}"; tmodel="${tmodel%%"$us"*}"
  rnonce="${rec%%"$us"*}"; rmodel="${rec#*"$us"}"; rmodel="${rmodel%%"$us"*}"
  if [[ -n "$rnonce" && -n "$rmodel" && "$rmodel" == "$tmodel" ]] \
     && { [[ "$rnonce" == "$tnonce" ]] || [[ "$rnonce" == "$cur" ]]; }; then
    printf '1'
  else
    printf '0'
  fi
}

# @pure
# 역할: 대화 블록에 "다시 쓴 요청" 단락이 있는지 1|0 으로 정한다
# 종류: 판정/gate
# 예: $'a\n**Rewritten request**: x' → "1"
# 예: "없음" → "0"
# <이번 턴 대화 블록 텍스트> → 1(다시 쓴 요청 단락이 있다) | 0. 라벨은 영문 또는 한국어.
scv_mp_rewrite_recorded() {
  local text="${1:-}" line
  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in
      "**Rewritten request**:"*|"**다시 쓴 요청**:"*) printf '1'; return 0 ;;
    esac
  done <<< "$text"
  printf '0'
}

# @pure
# 역할: 답 본문의 코드 블록 밖에 ">" 인용 줄이 있는지 1|0 으로 정한다
# 종류: 판정/answer
# 예: $'text\n> quote' → "1"
# 예: $'```\n> in code\n```' → "0"
# <답 본문> → 1(코드 블록 밖에 '>' 로 시작하는 인용 줄이 있다) | 0.
scv_mp_answer_has_quote() {
  local text="${1:-}" line fence=0 t q=$'\x3e'   # q = 인용 표시 문자 (순수성 검사가 글자 그대로를 방향 기호로 본다)
  while IFS= read -r line || [[ -n "$line" ]]; do
    t="${line#"${line%%[![:space:]]*}"}"
    if [[ "$t" == '```'* ]]; then fence=$(( 1 - fence )); continue; fi
    (( fence )) && continue
    [[ "${t:0:1}" == "$q" ]] && { printf '1'; return 0; }
  done <<< "$text"
  printf '0'
}

# @pure
# 역할: 결정 · 읽음 · 기록 · 인용 여부로 경고 판정(unread · unshown)을 낸다
# 종류: 판정/gate
# 예: load 0 0 "" → $'unread\n'
# 예: loaded 1 1 0 → $'unshown\n'
# 예: none 0 0 0 → ""
# <결정> <읽음 0|1> <다시 쓴 요청 기록됨 0|1> <답 인용 있음 0|1|""(답을 못 얻음)> → 판정 줄들: unread · unshown (없으면 빈 값).
scv_mp_turn_verdict() {
  local dec="${1:-}" read="${2:-0}" recorded="${3:-0}" quoted="${4:-}"
  case "$dec" in load|loaded) ;; *) return 0 ;; esac
  [[ "$dec" == "load" && "$read" != "1" ]] && printf 'unread\n'
  [[ "$recorded" == "1" && "$quoted" == "0" ]] && printf 'unshown\n'
  return 0
}

# @pure
# 역할: 판정 줄들을 다음 턴에 실을 경고 문장으로 바꾼다
# 종류: 조립
# 예: unshown k1 → $'[SCV 가이드] 직전 턴에 다시 쓴 요청을 기록만 하고 답에 보이지 않았다 — 이번 턴에는 답 맨 위에 전문을 인용으로 보여라.\n'
# 예: "" → ""
# <판정 줄들> <키> [<상세 줄들>] → 다음 턴에 실을 경고 문장들 (매 턴 훅이 지시 바로 뒤에 한 번 싣는다).
# 상세 줄(v0.60.1+)은 그 턴에 실제로 낸 `GUIDE_FILE:` · `GUIDE_MARK_CMD:` 줄 — 안 읽음 경고 뒤에 두 칸 들여 붙여,
# 그 출력을 보지 않고도 경고만으로 따라 할 수 있게 한다. 들여 쓴 줄은 초기화 때 경고와 함께 남는다(scv_mp_warn_keep).
scv_mp_warn_lines() {
  local verdicts="${1:-}" key="${2:-?}" detail="${3:-}" v d
  while IFS= read -r v || [[ -n "$v" ]]; do
    case "$v" in
      unread)  printf '%s\n' "[SCV 가이드] 직전 턴에 이 모델의 프롬프팅 가이드 원문($key)을 읽으라고 했지만 읽음 표시가 없다 — 이번 턴에 아래 원문을 끝까지 읽고 아래 명령을 실행한 뒤, 그 가이드로 요청을 다시 써라."
               while IFS= read -r d || [[ -n "$d" ]]; do [[ "$d" == *[![:space:]]* ]] && printf '  %s\n' "$d"; done <<< "$detail" ;;
      unshown) printf '%s\n' "[SCV 가이드] 직전 턴에 다시 쓴 요청을 기록만 하고 답에 보이지 않았다 — 이번 턴에는 답 맨 위에 전문을 인용으로 보여라." ;;
    esac
  done <<< "$verdicts"
  return 0
}

# @pure
# 역할: 경고 파일에서 "[SCV 가이드]" 줄과 그 뒤 두 칸 들여 쓴 줄만 남긴다
# 종류: 고르기
# 예: $'[SCV 가이드] a\n  detail\nother' → $'[SCV 가이드] a\n  detail\n'
# <경고 파일 내용> → 초기화(재개 · 압축 · 지우기) 뒤에도 남길 줄들: `[SCV 가이드]` 로 시작하는 줄과 그 뒤에 이어지는 두 칸
# 들여 쓴 줄. 나머지(답 모양 경고)는 버린다 — 규칙 전문은 어차피 다시 실리지만, 가이드 원문을 건너뛴 사실은
# 초기화로 사라지지 않는다(0.60.0 실측: 재개 훅이 경고를 지워 다음 턴 모델에게 닿지 않았다).
scv_mp_warn_keep() {
  local text="${1:-}" line keep=0
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == "[SCV 가이드]"* ]]; then keep=1; printf '%s\n' "$line"; continue; fi
    if (( keep )) && [[ "$line" == "  "* ]]; then printf '%s\n' "$line"; continue; fi
    keep=0
  done <<< "$text"
  return 0
}

# ---------------------------------------------------------------- 첫 턴 안내 (v0.61.0+)
# 매 턴 훅은 모델이 거르지 못하는 통로다(0.60.2 실측: 둘째 턴 훅의 경로 · 명령을 받자 원문을 읽었다). 훅 입력에는 모델
# 이름이 없으므로, 마지막으로 본 모델(등록 · 도움말이 받은 모델 id)의 원문 경로 · 표시 명령 기록(.help-guide-last)을 새 컨텍스트의 첫 턴에 싣는다.
# 기록: 첫 줄 = 모델 id 또는 "none", 둘째 줄부터 = 그때 정한 GUIDE_FILE · GUIDE_MARK_CMD 줄.

# @pure
# 역할: 기록된 가이드 경로 · 표시 명령을 지금 설치본 자리로 바꿔 쓴다
# 종류: 다듬기
# 예: $'m\nGUIDE_FILE: /old/1.0/prompting/g.md\nGUIDE_MARK_CMD: bash "/old/1.0/scripts/model-prompting.sh" mark --model "m"' /new/prompting /new/scripts/model-prompting.sh → $'m\nGUIDE_FILE: /new/prompting/g.md\nGUIDE_MARK_CMD: bash "/new/scripts/model-prompting.sh" mark --model "m"'
# 예: $'none' /new/prompting /new/s.sh → "none"
# <기록 전문> <지금 가이드 폴더> <지금 model-prompting.sh 경로> → 같은 모양의 기록. 폴더나 경로가 비면 그 줄은 그대로 둔다.
# 0.78.0+ — 설치본을 올린 뒤에도 기록에는 옛 버전 폴더 경로가 남아, 매 턴 훅이 옛 설치본의 가이드를 가리켰다(2026-11-03 실측 0.75.1).
scv_mp_guide_rebase() {
  local rec="${1:-}" dir="${2:-}" script="${3:-}" line out="" q='"' rest
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ -n "$dir" && "$line" == "GUIDE_FILE: "* ]]; then
      line="GUIDE_FILE: $dir/${line##*/}"
    elif [[ -n "$script" && "$line" == "GUIDE_MARK_CMD: bash $q"* ]]; then
      rest="${line#GUIDE_MARK_CMD: bash $q}"; rest="${rest#*$q}"
      line="GUIDE_MARK_CMD: bash $q$script$q$rest"
    fi
    out+="$line"$'\n'
  done <<< "$rec"
  printf '%s' "${out%$'\n'}"
}

# @pure
# 역할: 새 컨텍스트 첫 턴에 실을 가이드 안내 블록을 만든다(싣지 않으면 빈 값) — 지난 모델을 알면 그 원문 경로를, 모르면 경로를 받는 명령을 싣는다
# 종류: 조립
# 예: on 0 0 $'m-1\nGUIDE_FILE: g.md' → $'[SCV 가이드] 이 컨텍스트에서 아직 이 모델의 프롬프팅 가이드 원문을 읽지 않았다 — 요청을 다시 써 등록하기 전에 아래 원문을 끝까지 읽고 아래 명령을 실행하라(지난 모델 m-1 기준 — 지금 모델이 다르면 등록 출력의 GUIDE 줄을 따르라).\n  GUIDE_FILE: g.md'
# 예: on 0 0 "" /s/mp.sh 1 → $'[SCV 가이드] 이 컨텍스트에서 아직 이 모델의 프롬프팅 가이드 원문을 읽지 않았다 — 요청을 다시 써 등록하기 전에 아래 명령으로 원문 경로를 받아 그 원문을 끝까지 읽고, 그 출력의 GUIDE_MARK_CMD 를 실행하라.\n  GUIDE_CMD: bash "/s/mp.sh" guide --model "{지금 모델 id}"'
# 예: on 0 0 "" → ""
# 예: on 1 0 "" /s/mp.sh 1 → ""
# 예: on 0 0 none /s/mp.sh 1 → ""
# <스위치 on|off> <읽음 0|1> <가이드 경고 예약됨 0|1> <기록 전문> [<등록 스크립트 경로> <가이드 색인 있음 0|1>] → 매 턴 훅이 실을 블록 (싣지 않으면 빈 값).
# 기록(지난 모델과 그 원문 경로)이 없는 새 프로젝트의 첫 턴에도 안내가 실리게 한다(계획 20261130-wookiya1364-help-rewrite-only 11단계):
# 도움말을 먼저 부르지 않게 된 뒤로는 등록 출력이 첫 안내였는데, 그때는 요청을 이미 다시 쓴 뒤다.
scv_mp_first_turn_lines() {
  local sw="${1:-on}" read="${2:-0}" warned="${3:-0}" rec="${4:-}" script="${5:-}" has="${6:-0}" model detail d
  [[ "$sw" == "on" && "$read" != "1" && "$warned" != "1" ]] || return 0
  model="${rec%%$'\n'*}"; detail=""; [[ "$rec" == *$'\n'* ]] && detail="${rec#*$'\n'}"
  model="${model//[[:space:]]/}"
  if [[ -n "$model" && "$model" != "none" && "$detail" == *[![:space:]]* ]]; then
    printf '%s\n' "[SCV 가이드] 이 컨텍스트에서 아직 이 모델의 프롬프팅 가이드 원문을 읽지 않았다 — 요청을 다시 써 등록하기 전에 아래 원문을 끝까지 읽고 아래 명령을 실행하라(지난 모델 $model 기준 — 지금 모델이 다르면 등록 출력의 GUIDE 줄을 따르라)."
    while IFS= read -r d || [[ -n "$d" ]]; do [[ "$d" == *[![:space:]]* ]] && printf '  %s\n' "$d"; done <<< "$detail"
    return 0
  fi
  # 기록이 아예 없을 때만이다 — "none"(가이드가 없는 모델을 본 기록)이나 경로 없는 기록에는 싣지 않는다.
  [[ "$has" == "1" && -n "$script" && "$rec" != *[![:space:]]* ]] || return 0
  printf '%s\n' "[SCV 가이드] 이 컨텍스트에서 아직 이 모델의 프롬프팅 가이드 원문을 읽지 않았다 — 요청을 다시 써 등록하기 전에 아래 명령으로 원문 경로를 받아 그 원문을 끝까지 읽고, 그 출력의 GUIDE_MARK_CMD 를 실행하라."
  printf '  GUIDE_CMD: bash "%s" guide --model "{지금 모델 id}"\n' "$script"
  return 0
}

# ---------------------------------------------------------------- 매 턴 다시 쓰기 · 등록 (v0.62.0+, 0.88.0 에 항목 표 없앰)
# 모든 사용자 메시지(길이와 무관)를 그 모델의 프롬프팅 가이드대로 다시 써 등록하게 하고, 등록 전 파일 쓰기와 등록 · 인용
# 없는 종료를 막는다. 0.88.0+: 요구 항목 표(checklist-<키>.tsv)와의 1:1 비교는 없다 — 다시 쓰는 법은 가이드만 정한다.
# 제출(등록) 형식: "scope\t-\t<이 턴에 바꿀 대상>" 한 줄과 "rewrite\t-\t<다시 쓴 요청>" 한 줄. 그 밖의 줄(옛 항목 줄)은 무시한다.

# @pure
# 역할: 색인에서 공통(*) 행의 키를 꺼낸다
# 종류: 꺼내기
# 예: $'*\tcommon\tc.md' → "common"
# 예: $'m-1\tk1\tf1.md\tu\t2026-01-01\nm-2\tk2\tf2.md\tu\t2026-02-02' → ""
# <색인 텍스트> → 공통(*) 행의 키 또는 빈 값.
scv_mp_common_key() {
  local index="${1:-}" mid key rest
  while IFS=$'\t' read -r mid key rest || [[ -n "$mid" ]]; do
    if [[ "$mid" == "*" && -n "$key" ]]; then printf '%s' "$key"; return 0; fi
  done <<< "$index"
  return 0
}

# @pure
# 역할: 가이드 폴더 후보 경로들을 한 줄씩 낸다(절대 경로면 하나, 상대면 위로 세 단계까지)
# 종류: 조립
# 예: /r /abs → $'/abs\n'
# 예: /r prompting → $'/r/prompting\n/r/../prompting\n/r/../../prompting\n/r/../../../prompting\n'
# <코어 루트> <프로필 값> → 가이드 폴더 후보들(한 줄에 하나, 앞에서부터 시도). 절대 경로면 그것 하나. 상대 경로면 코어 루트
# 기준과, 그 위로 세 단계까지 — 클로드 래퍼는 플러그인 최상위 기준 값(prompting)을 쓰는데 훅은 벤더 코어에서 돈다.
scv_mp_guides_candidates() {
  local root="${1:-}" v="${2:-}" up="" i
  [[ -n "$v" ]] || return 0
  case "$v" in /*) printf '%s\n' "$v"; return 0 ;; esac
  root="${root%/}"
  for i in 0 1 2 3; do
    printf '%s%s/%s\n' "$root" "$up" "$v"
    up="$up/.."
  done
  return 0
}

# @pure
# 역할: 색인에 가이드 행(모델 행이나 공통 행)이 하나라도 있는지 1|0 으로 정한다
# 종류: 판정
# 예: $'# c\n@holder\tX\n*\tcommon\tc.md\tu\t2026-01-01' → "1"
# 예: $'# c\n@holder\tX' → "0"
# <색인 텍스트> → 1(가이드 행이 있다 — 이 호스트는 다시 쓰기 · 등록 장치를 쓴다) | 0. 주석 · 빈 줄 · @ 줄은 세지 않는다.
# 0.88.0+: 장치를 켜는 근거가 요구 항목 표 파일에서 가이드 색인으로 바뀌었다(표 파일은 더 없다).
scv_mp_has_guides() {
  local index="${1:-}" mid key file rest
  while IFS=$'\t' read -r mid key file rest || [[ -n "$mid" ]]; do
    [[ -z "$mid" || "$mid" == \#* || "$mid" == @* ]] && continue
    [[ -n "$key" && -n "$file" ]] && { printf '1'; return 0; }
  done <<< "$index"
  printf '0'
}

# @pure
# 역할: 제출 텍스트에 다시 쓴 요청과 범위가 있는지 보고 빠진 줄들을 낸다(통과면 빈 값)
# 종류: 판정/gate
# 예: $'scope\tmsg\tv\nrewrite\t-\tr' → ""
# 예: $'a\tmsg\tv\nscope\t-\tv\nrewrite\t-\tr' → ""
# 예: '' → $'missing scope\nmissing rewrite\n'
# <제출 텍스트> → 문제 줄들(없으면 빈 값 = 통과): "missing scope" · "missing rewrite". 값이 공백뿐이면 없는 것으로 본다.
# 0.88.0+: 요구 항목 표와 견주지 않는다 — scope · rewrite 밖의 줄(옛 모양의 항목 줄)은 상태 칸이 무엇이든 무시한다.
scv_mp_register_problems() {
  local sub="${1:-}" id st val rw=0 sc=0 out=""
  while IFS=$'\t' read -r id st val || [[ -n "$id" ]]; do
    [[ -z "$id" || "$id" == \#* ]] && continue
    case "$id" in
      rewrite) [[ "$val" == *[![:space:]]* ]] && rw=1 ;;
      scope) [[ "$val" == *[![:space:]]* ]] && sc=1 ;;
    esac
  done <<< "$sub"
  (( sc )) || out="${out}missing scope"$'\n'
  (( rw )) || out="${out}missing rewrite"$'\n'
  printf '%s' "$out"
}

# @pure
# 역할: 등록 글의 '요청에 없는 일' 줄에서 보탠 일이 있는지 본다 — 비었거나 없음을 뜻하는 말이면 none, 그 밖은 added
# 종류: 판정/gate
# 예: "없음" → "none"
# 예: "none" → "none"
# 예: " - " → "none"
# 예: "" → "none"
# 예: "전 스테이지 승률을 다시 측정" → "added"
# 0.107.0+ (계획 20261129-wookiya1364-one-shot-loop): 한 실제 세션에서 다시 쓴 요청에 요청에 없던 1시간짜리 측정이 들어갔고 등록이 그대로 받았다.
# 하려던 일을 따로 적게 하고, 적힌 것이 있으면 등록을 거절한다 — 하지 말고 끝 보고에 '하지 않은 것'으로 적게.
scv_mp_not_asked() {
  local v="${1:-}"
  v="${v#"${v%%[![:space:]]*}"}"; v="${v%"${v##*[![:space:]]}"}"; v="${v%.}"
  case "$v" in ""|"-"|"없음"|"없다"|"none"|"None"|"NONE"|"nothing"|"n/a"|"N/A"|"なし") printf 'none' ;; *) printf 'added' ;; esac
}

# @pure
# 역할: 등록 글의 검증 줄에서 예상 시간을 초로 읽는다 — 줄에 적힌 마지막 '수 + 단위'(초 · 분 · 시간 · s · m · h), 없으면 빈 값
# 종류: 꺼내기/register
# 예: "같은 판을 전후로 한 번씩 · 30초" → "30"
# 예: "관련 시험 2분" → "120"
# 예: "전체 측정 (약 1시간)" → "3600"
# 예: "unit tests, 90s" → "90"
# 예: "e2e 10m" → "600"
# 예: "1분 30초" → "30"
# 예: "시험을 돌린다" → ""
# 여러 개가 적혀 있으면 마지막 것을 읽는다 — 가장 싼 확인 하나의 시간을 적는 줄이다. 단위 앞뒤의 공백 하나는 받는다.
scv_mp_verify_seconds() {
  local v="${1:-}" n u rest
  local re='([0-9]+)[[:space:]]?(초|분|시간|seconds|second|secs|sec|minutes|minute|mins|min|hours|hour|hrs|hr|s|m|h)([^[:alnum:]]|$)'
  rest="$v"; n=""; u=""
  while [[ "$rest" =~ $re ]]; do
    n="${BASH_REMATCH[1]}"; u="${BASH_REMATCH[2]}"
    rest="${rest#*"${BASH_REMATCH[0]}"}"
  done
  [[ -n "$n" ]] || return 0
  case "$u" in
    초|seconds|second|secs|sec|s) printf '%s' "$((10#$n))" ;;
    분|minutes|minute|mins|min|m) printf '%s' "$((10#$n * 60))" ;;
    *) printf '%s' "$((10#$n * 3600))" ;;
  esac
}

# @pure
# 역할: 제출 텍스트에서 rewrite 행의 값(다시 쓴 요청)을 꺼낸다
# 종류: 꺼내기
# 예: $'a\tmsg\tv\nrewrite\t-\t다시 쓴 글' → "다시 쓴 글"
# 예: $'a\tmsg\tv' → ""
# <제출 텍스트> → 다시 쓴 요청 한 줄(rewrite 행의 값) 또는 빈 값.
scv_mp_register_rewrite() {
  local sub="${1:-}" id st val
  while IFS=$'\t' read -r id st val || [[ -n "$id" ]]; do
    [[ "$id" == "rewrite" && "$val" == *[![:space:]]* ]] && { printf '%s' "$val"; return 0; }
  done <<< "$sub"
  return 0
}

# ---------------------------------------------------------------- 자동 입력 턴 (v0.63.0+)
# 호스트가 스스로 보낸 입력(배경 작업 완료 알림 등)은 사람 턴이 아니다 — 태그 이름은 래퍼 호스트 설정 SCV_AUTO_PROMPT_TAGS 가 준다.

# @pure
# 역할: 프롬프트가 알림 태그 블록뿐이면 auto, 사람이 쓴 글이 섞이면 human 으로 정한다
# 종류: 판정/answer
# 예: "<task-notification>done</task-notification>" "task-notification" → "auto"
# 예: "hi <task-notification>x</task-notification>" "task-notification" → "human"
# <프롬프트> <태그 이름 목록(공백으로 나눔)> → auto | human. 입력이 태그 블록과 공백만으로 이뤄질 때만 auto — 앞뒤 공백을 빼고
# 목록의 "<이름>" · "<이름 " 으로 시작하고 "</이름>" 으로 끝나며, 어느 닫는 태그 뒤에도(공백 다음) 태그가 아닌 글이 오지 않아야
# 한다. 알림 앞 · 뒤 · 사이에 사람이 쓴 글이 있으면 사람 턴이다(그 요청은 등록돼야 한다). 실제 알림 입력은 태그 블록 하나뿐이다
# (2026-10-01 작업 기록 7건으로 확인). 판별이 틀리면 안전한 쪽(이전 동작)으로 간다.
# 속도: 앞뒤는 1024자 창에서만 보고(공백 제거 관용구는 공백이 길면 제곱 시간 — 창을 넘는 공백이면 사람 턴), 닫는 태그 뒤 검사는
# 정규식 검색 한 번(64KB 에 약 12ms, bash 3.2 · 5 측정 — 패턴으로 잘라 내기는 같은 길이에 약 2초라 쓰지 않는다).
# 태그 이름은 영문 · 숫자 · _ · - 만 받는다(정규식 · 글로브 글자가 든 이름은 무시). 꺾쇠는 글자 코드로 적는다(순수성 검사가
# < > 를 리다이렉션으로 본다). 목록은 직접 나눈다 — 따옴표 없는 전개는 글로브를 탄다.
scv_mp_prompt_kind() {
  local p="${1:-}" list="${2:-}" pfx="${3:-}" sfx="${4:-}" rest t lt=$'\x3c' gt=$'\x3e' w=1024 s e re names="" head=0 tail=0 x
  # (v0.65.0+) 호스트가 태그 블록을 감싸는 글(프로필 SCV_AUTO_PROMPT_PREFIX · SCV_AUTO_PROMPT_SUFFIX — 예: 다른 세션이 보낸 메시지의
  # 머리 한 줄과 끝의 안내문)은 사람이 쓴 글이 아니다. 머리는 맨 앞에 있을 때만, 끝 안내문은 마지막 2048자 안에서 마지막 닫는 태그
  # 바로 뒤(공백만 사이)에 있을 때만 걷어 낸다. 그 밖은 이 기능 전과 같은 판별.
  if [[ -n "$pfx" ]]; then
    s="${p:0:$w}"; s="${s#"${s%%[![:space:]]*}"}"
    [[ "$s" == "$pfx"* ]] && { x="${p#"${p%%[![:space:]]*}"}"; p="${x#"$pfx"}"; }
  fi
  if [[ -n "$sfx" && ${#p} -gt 0 ]]; then
    e="$p"; [[ ${#p} -gt 2048 ]] && e="${p:${#p}-2048}"
    if [[ "$e" == *"$sfx"* ]]; then
      x="${e%"$sfx"*}"                                     # 창 안 마지막 안내문 앞까지
      t="${x%"${x##*[![:space:]]}"}"                        # 그 앞의 공백을 걷은 끝이 닫는 태그여야 한다
      if [[ "$t" == *"$lt/"*"$gt" && "${t##*"$lt/"}" =~ ^[A-Za-z0-9_-]+$gt$ ]]; then p="${p:0:$(( ${#p} - ${#e} + ${#x} ))}"; fi
    fi
  fi
  s="${p:0:$w}"; e="$p"; [[ ${#p} -gt $w ]] && e="${p:${#p}-$w}"
  s="${s#"${s%%[![:space:]]*}"}"; e="${e%"${e##*[![:space:]]}"}"
  [[ -n "$s" && -n "$e" ]] || { printf 'human'; return 0; }
  rest="$list"
  while [[ -n "$rest" ]]; do
    rest="${rest#"${rest%%[![:space:]]*}"}"
    [[ -n "$rest" ]] || break
    t="${rest%%[[:space:]]*}"; rest="${rest#"$t"}"
    [[ "$t" =~ ^[A-Za-z0-9_-]+$ ]] || continue
    names="$names $t"
    [[ "$s" == "$lt$t$gt"* || "$s" == "$lt$t "* ]] && head=1
    [[ "$e" == *"$lt/$t$gt" ]] && tail=1
  done
  (( head && tail )) || { printf 'human'; return 0; }
  for t in $names; do
    re="$lt/$t$gt[[:space:]]*[^[:space:]$lt]"
    [[ "$p" =~ $re ]] && { printf 'human'; return 0; }
  done
  printf 'auto'
}

# ---------------------------------------------------------------- 다시 쓴 요청의 SCV 원칙 (v0.63.0+)
# 원칙 문구는 contracts/rewrite-principle.md 한 곳에만 있다. 여기는 그 본문을 받아 고르고 붙이는 판단만 한다.

# @pure
# 역할: 코어 루트로 원칙 파일 후보 경로 두 개를 한 줄씩 낸다
# 종류: 조립
# 예: /core → $'/core/contracts/rewrite-principle.md\n/core/vendor/scv-core/core/contracts/rewrite-principle.md\n'
# 예: /core rewrite-ste.md → $'/core/contracts/rewrite-ste.md\n/core/vendor/scv-core/core/contracts/rewrite-ste.md\n'
# 예: "" → ""
# <코어 루트> [<계약 파일 이름, 기본 rewrite-principle.md>] → 후보(한 줄에 하나): 코어 루트 아래, 그다음 래퍼가 벤더링한
# 코어 아래 — 투영된 플러그인 루트에서 도는 스크립트도 벤더 사본의 계약 파일을 찾는다. 0.84.1+: 낱말 목록(rewrite-ste.md)도
# 이 후보로 찾는다 — 0.84.0 은 코어 루트만 보아 래퍼 설치본의 help 에 목록이 실리지 않았다.
scv_mp_principle_candidates() {
  local root="${1:-}" name="${2:-rewrite-principle.md}"
  [[ -n "$root" ]] || return 0
  root="${root%/}"
  printf '%s\n' "$root/contracts/$name" "$root/vendor/scv-core/core/contracts/$name"
}

# @pure
# 역할: SCV_LANG 값을 원칙 구역 이름(korean · english · japanese)으로 바꾼다
# 종류: 변환
# 예: ko → "korean"
# 예: "" → "english"
# 예: FR → "fr"
# <SCV_LANG 값> → 원칙 구역 이름(korean | english | japanese | 소문자 그대로). 짧은 표기(ko · en · ja)도 받는다.
scv_mp_principle_lang() {
  local v
  v="$(scv_mp_normalize_id "${1:-}")"; v="${v//\"/}"; v="${v//\'/}"
  case "$v" in
    ko|kr|korean) printf 'korean' ;;
    en|english|"") printf 'english' ;;
    ja|jp|japanese) printf 'japanese' ;;
    *) printf '%s' "$v" ;;
  esac
}

# @pure
# 역할: 원칙 파일 본문에서 이름이 맞는 구역의 전문을 꺼낸다
# 종류: 꺼내기
# 예: $'<!-- principle:english -->\nEN text\n<!-- principle:korean -->\nKO text' korean → "KO text"
# 예: $'<!-- principle:english -->\nEN text' korean → ""
# 예: $'<!-- ste:korean -->\nKO list' korean ste → "KO list"
# <원칙 파일 본문> <구역 이름> [<구역 종류, 기본 principle>] → 그 구역(표식 줄 + 전문, 끝 줄바꿈 없음). 없으면 빈 값.
# 0.84.0+: 종류 ste 는 contracts/rewrite-ste.md 의 다시 쓴 요청 낱말 목록 구역이다.
scv_mp_principle_pick() {
  # 꺾쇠는 글자 코드로 적는다 — 순수성 검사가 < > 를 파일 리다이렉션으로 본다(scv_mp_answer_shows_rewrite 와 같은 방식).
  local body="${1:-}" want="${2:-}" kind="${3:-principle}" line name on=0 out="" open close
  open=$'\x3c'"!-- $kind:"; close=" --"$'\x3e'
  [[ -n "$want" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == "$open"*"$close" ]]; then
      (( on )) && break
      name="${line#"$open"}"; name="${name%"$close"}"
      [[ "$name" == "$want" ]] && on=1
      continue
    fi
    (( on )) && out="$out$line"$'\n'
  done <<< "$body"
  printf '%s' "${out%$'\n'}"
}

# @pure
# 역할: 원칙 파일 본문에서 언어에 맞는 구역을 꺼낸다(없으면 english 구역)
# 종류: 꺼내기
# 예: $'<!-- principle:english -->\nEN text\n<!-- principle:korean -->\nKO text' ko → "KO text"
# 예: $'<!-- principle:english -->\nEN text' ja → "EN text"
# <원칙 파일 본문> <SCV_LANG 값> → 그 언어의 구역. 구역이 없는 언어는 english 구역, 그것도 없으면 빈 값.
scv_mp_principle_section() {
  local body="${1:-}" lang out
  lang="$(scv_mp_principle_lang "${2:-}")"
  out="$(scv_mp_principle_pick "$body" "$lang")"
  [[ -n "$out" ]] || out="$(scv_mp_principle_pick "$body" english)"
  printf '%s' "$out"
}

# @pure
# 역할: 구역에서 표식 줄과 통로별 해로운 변경 줄을 뺀 원칙 전문을 낸다
# 종류: 다듬기
# 예: $'tag: [P]\nbody\nharm-text: x' → "body"
# 예: plain → "plain"
# <구역> → 원칙 전문(표식 줄과 통로별 해로운 변경 줄 "harm-choice: " · "harm-text: " · "harm-none: " 을 뺀 나머지).
# 표식 줄이 없으면 구역 전체에서 통로별 줄만 뺀다. 통로별 줄이 없는 구역은 이 기능 전과 같은 값이다.
scv_mp_principle_text() {
  local sec="${1:-}" first body line out=""
  first="${sec%%$'\n'*}"
  case "$first" in
    "tag: "*) [[ "$sec" == *$'\n'* ]] || return 0; body="${sec#*$'\n'}" ;;
    *) body="$sec" ;;
  esac
  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in "harm-choice: "*|"harm-text: "*|"harm-none: "*) continue ;; esac
    out="$out$line"$'\n'
  done <<< "$body"
  printf '%s' "${out%$'\n'}"
}

# @pure
# 역할: 구역에서 통로(choice|text|none)에 맞는 "harm-" 줄의 값을 꺼낸다
# 종류: 꺼내기
# 예: $'tag: t\nharm-choice: C\nharm-text: T' choice → "C"
# 예: $'harm-text: T' none → ""
# <구역> <choice|text|none> → 그 통로의 해로운 변경 줄("harm-<통로>: " 뒤). 모르는 통로는 text, 줄이 없으면 빈 값.
# 통로는 실체 보여 주기와 같은 판단(scv_show_real_channel — choice-gate.sh tool · unattended)으로 고른다(2026-10-08).
scv_mp_harm_line() {
  local sec="${1:-}" ch="${2:-text}" line
  case "$ch" in choice|text|none) ;; *) ch="text" ;; esac
  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in "harm-$ch: "?*) printf '%s' "${line#"harm-$ch: "}"; return 0 ;; esac
  done <<< "$sec"
  return 0
}

# @pure
# 역할: 답의 코드 블록 밖 인용 줄에 다시 쓴 요청이 보이는지 1|0 으로 정한다
# 종류: 판정/answer
# 예: $'> **다시 쓴 요청**: 무엇을 한다' '무엇을 한다' → "1"
# 예: $'본문만' '무엇을 한다' → "0"
# <답 본문> <다시 쓴 요청> → 1(코드 블록 밖 인용 줄에 다시 쓴 요청이 보인다) | 0. 인용 줄이 "다시 쓴 요청" · "Rewritten request"
# 라벨을 담거나, 다시 쓴 요청의 앞 16글자(공백 제외)를 담으면 보인 것으로 본다.
scv_mp_answer_shows_rewrite() {
  local text="${1:-}" rw="${2:-}" line t fence=0 q=$'\x3e' key="" flat c rest win=32 len
  # 열쇠는 다시 쓴 요청에서 공백을 뺀 앞 16자다 — 요청 전체에서 공백을 지우지 않고 16자가 찰 때까지만 본다.
  len=${#rw}
  while :; do
    key="${rw:0:win}"; key="${key//[[:space:]]/}"
    (( ${#key} >= 16 || win >= len )) && break
    win=$((win * 2))
  done
  key="${key:0:16}"
  while IFS= read -r line || [[ -n "$line" ]]; do
    t="${line#"${line%%[![:space:]]*}"}"
    if [[ "$t" == '```'* ]]; then fence=$(( 1 - fence )); continue; fi
    (( fence )) && continue
    [[ "${t:0:1}" == "$q" ]] || continue
    case "$t" in *"다시 쓴 요청"*|*"Rewritten request"*) printf '1'; return 0 ;; esac
    [[ -n "$key" ]] || continue
    # 인용 줄에서 공백을 지운다 — 옛 셸은 긴 줄을 통째로 하면 느려서 24자씩 잘라 한다(글자 하나짜리 무늬라 답은 같다).
    flat=""; rest="$t"
    while [[ -n "$rest" ]]; do c="${rest:0:24}"; rest="${rest:24}"; flat+="${c//[[:space:]]/}"; done
    [[ "$flat" == *"$key"* ]] && { printf '1'; return 0; }
  done <<< "$text"
  printf '0'
}

# @pure
# 역할: 원칙 전문을 이번 등록에 다시 실을지(full) 한 줄만 실을지(short) 정한다
# 종류: 판정/gate
# 예: "" abc → "full"
# 예: abc abc → "short"
# 예: abc "" → "full"
# <이 세션에 원칙을 실었을 때의 표시> <지금 값> → full | short. 두 값이 같고 비어 있지 않을 때만 한 줄로 줄인다 — 표시가 지워지면
# (압축 · 비움 · 재개) 전문을 한 번 다시 싣는다(0.77.0+, 매 턴 글 줄이기 — 사용자 결정 2026-11-02).
scv_mp_principle_show() {
  local seen="${1:-}" nonce="${2:-}"
  if [[ -n "$nonce" && "$seen" == "$nonce" ]]; then printf 'short'; else printf 'full'; fi
}

# @pure
# 역할: 답 맨 위의 다시 쓴 요청 인용('> **다시 쓴 요청**: …' 또는 영어 '> **Rewritten request**: …')에서 인용 글을 꺼낸다
# 종류: 꺼내기
# 예: $'> **다시 쓴 요청**: 버튼을 고친다.\n\n**주제**' → "버튼을 고친다."
# 예: $'\n> **Rewritten request**: fix it\n' → "fix it"
# 예: $'**주제**\n> **다시 쓴 요청**: x' → ""
# 가벼운 루프(SCV_LEAN_LOOP=on, 0.97.0+)에서 종료 훅이 이 글로 등록한다 — 모델이 등록 명령을 따로 부르지 않는다. 첫 내용 줄만 본다.
scv_mp_quote_rewrite() {
  local line t q=$'\x3e' ko en
  ko="$q **다시 쓴 요청**: "; en="$q **Rewritten request**: "
  while IFS= read -r line; do
    t="${line#"${line%%[![:space:]]*}"}"
    [[ -n "$t" ]] || continue
    case "$t" in
      "$ko"*) printf '%s' "${t#"$ko"}" ;;
      "$en"*) printf '%s' "${t#"$en"}" ;;
    esac
    return 0
  done <<< "${1:-}"
}

# @pure
# 역할: 매 턴 규칙 글(언어 · 확인 범위 · 답 모양 · 선택 · 실물 보여 주기)을 이번 턴에 전문으로 실을지(full) 한 줄로 줄일지(short) 정한다
# 종류: 판정
# 예: "n1" "n1" 0 → "short"
# 예: "n1" "n2" 0 → "full"
# 예: "n1" "n1" 1 → "full"
# 예: "" "" 0 → "full"
# <이 맥락에 실었다는 표시> <비교할 값> <남은 경고가 있는지 0|1> → full | short. 0.97.1+ 부르는 쪽은 맥락 표시(대화 요약 · 비움 ·
# 재개 때 지워짐)를 두 칸에 같이 넘긴다 — 비었으면 전문. 직전 답에 규칙 어김 경고가 남았으면 그 턴도 전문. 계획 rules-once-no-caps.
scv_mp_rules_show() {
  [[ "${3:-0}" == "1" ]] && { printf 'full'; return 0; }
  scv_mp_principle_show "${1:-}" "${2:-}"
}

# @pure
# 역할: 경고 글에 원칙 검사가 남긴 줄("[SCV 원칙]")이 있는지 가른다
# 종류: 판정/gate
# 예: $'[SCV 직전 답] [SCV 원칙] 문제 표 없이 다시 써라.\n' → "1"
# 예: $'[SCV 확인 범위] 끝 보고에 고칠 것\n' → "0"
# 예: "" → "0"
# <이 세션의 경고 글> → 1 | 0. 원칙 글 전문을 다시 실을 턴을 가른다 — 직전 답이 원칙을 어겼을 때만이다. 다른 경고(확인 범위 ·
# 글로 물음)는 세지 않는다: 실제 세션에서 경고 턴이 32% 라, 모두 세면 원칙 글이 줄지 않는다(계획 principle-once-context).
scv_mp_warn_has_principle() {
  local line
  while IFS= read -r line; do
    [[ "$line" == *"[SCV 원칙]"* ]] && { printf '1'; return 0; }
  done <<< "${1:-}"
  printf '0'
}

# @pure
# 역할: 등록 · 보임 · 이미 전달 · 맨 위 인용으로 종료를 허용할지(ok · block · warn) 정한다
# 종류: 판정/gate
# 예: 1 1 0 1 → "ok"
# 예: 0 "" 0 "" → "block"
# 예: 0 "" 1 "" → "warn"
# <등록됨 0|1> <보임 0|1|""(답을 못 얻음)> <이미 전달 0|1> [<맨 위 인용 0|1|"">] → ok | block | warn.
# 이미 전달했으면 절대 막지 않는다(같은 턴 한 번) — 다음 턴 경고로 넘긴다. 답을 못 얻었으면 "보임" 은 판정하지 않는다.
# 세 번째 값은 종료 훅이 검사마다 준다(v0.64.2+, lib/stop-gates.sh) — 그 전에는 호스트의 "이미 계속 중" 값이었다.
# 네 번째 값은 다시 쓴 요청 인용이 답 맨 위에 있나(0.76.0+, 그 전에는 '이렇게 이해하고 일함' 한 줄) — 빈 값이면 판정하지 않는다.
scv_mp_stop_gate() {
  local reg="${1:-0}" shown="${2:-}" active="${3:-0}" top="${4:-}" bad=0
  [[ "$reg" == "1" ]] || bad=1
  [[ "$shown" == "0" ]] && bad=1
  [[ "$reg" == "1" && "$top" == "0" ]] && bad=1
  (( bad )) || { printf 'ok'; return 0; }
  [[ "$active" == "1" ]] && printf 'warn' || printf 'block'
}

# ---------------------------------------------------------------- 일 내내 맞는 다시 쓴 요청 (v0.65.0+)
# 계획 20261003-wookiya1364-rewrite-stays-current. 이번 턴 상태는 세션마다 따로 둔다(scv/journal/.help-turns/<세션>/), 선택 창
# 답 뒤 첫 편집 전에 다시 등록하게 하고, 마지막 등록의 범위(scope) 칸이 변경을 막으면 프로젝트 파일 편집을 막는다. 답 맨 위에
# 전문 인용을 보인다(0.76.0+ — 그 전에는 맨 위 한 줄 + 결론 뒤 인용). 가이드 원문 다시 읽기는 대화 기록(마지막 압축 경계 뒤의 읽음 표시)으로 정한다.

# @pure
# 역할: 세션 id 가 폴더 이름으로 안전하면 그대로, 아니면 빈 값을 낸다
# 종류: 판정
# 예: "sess-1" → "sess-1"
# 예: "a/b" → ""
# 예: "a..b" → "a..b"
# <세션 id 원문> → 세션 폴더 이름. 영문 · 숫자 · . _ - 만으로 된 64자 이하이고 점으로 시작하지 않을 때만 그대로, 아니면 빈 값
# (빈 값 = 프로젝트 공용 자리 — 이 기능 전과 같다). 다른 글자를 지워 맞추지 않는다 — 서로 다른 세션이 한 폴더로 겹치지 않게.
scv_mp_session_key() {
  local raw="${1:-}" ok="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-" c i
  [[ -n "$raw" && ${#raw} -le 64 && "$raw" != .* ]] || return 0
  for (( i = 0; i < ${#raw}; i++ )); do
    c="${raw:i:1}"
    case "$ok" in *"$c"*) ;; *) return 0 ;; esac
  done
  printf '%s' "$raw"
}

# @pure
# 역할: 저널 폴더와 세션 이름으로 이번 턴 상태 폴더 경로를 만든다(이름이 비면 저널 폴더)
# 종류: 조립
# 예: scv/journal sess-1 → "scv/journal/.help-turns/sess-1"
# 예: scv/journal "" → "scv/journal"
# <저널 폴더> <세션 폴더 이름> → 이번 턴 상태를 두는 폴더. 이름이 비면 저널 폴더 그대로(공용).
scv_mp_turn_dir() {
  local j="${1:-scv/journal}" k="${2:-}"
  j="${j%/}"
  if [[ -n "$k" ]]; then printf '%s/.help-turns/%s' "$j" "$k"; else printf '%s' "$j"; fi
}

# @pure
# 역할: 넘겨받은 폴더가 저널 폴더나 그 아래 세션 폴더면 그대로, 아니면 저널 폴더를 낸다
# 종류: 판정
# 예: scv/journal scv/journal/.help-turns/s1 → "scv/journal/.help-turns/s1"
# 예: scv/journal /etc → "scv/journal"
# <저널 폴더> <넘겨받은 폴더> → 그 폴더가 저널 폴더 자신이거나 그 아래 세션 폴더(.help-turns/<이름>)면 그대로, 아니면 저널 폴더.
# 종료 훅이 고른 폴더를 다른 스크립트에 넘길 때 — 엉뚱한 곳에 쓰지 않게 모양만 본다.
scv_mp_turn_dir_ok() {
  local j="${1:-scv/journal}" d="${2:-}" name
  j="${j%/}"; d="${d%/}"
  [[ "$d" == "$j" ]] && { printf '%s' "$j"; return 0; }
  name="${d#"$j/.help-turns/"}"
  if [[ "$name" != "$d" && -n "$(scv_mp_session_key "$name")" ]]; then printf '%s' "$d"; else printf '%s' "$j"; fi
}

# @pure
# 역할: 등록 첫 줄에서 세 번째 칸(차례)을 꺼낸다
# 종류: 꺼내기
# 예: $'t\x1fm\x1f7' → "7"
# 예: $'t\x1fm' → ""
# <등록 첫 줄(표\x1f모델[\x1f차례])> → 차례(등록마다 새로 생기는 값). 없으면 빈 값(이 기능 전 형식).
scv_mp_reg_seq() {
  local line="${1:-}" us=$'\x1f' rest
  [[ "$line" == *"$us"*"$us"* ]] || return 0
  rest="${line#*"$us"}"; rest="${rest#*"$us"}"
  printf '%s' "${rest%%"$us"*}"
}

# @pure
# 역할: 이번 턴 등록 상태로 파일 쓰기를 허용할지(ok · unregistered · answered · forbidden) 정한다
# 종류: 판정/gate
# 예: tok1 "" "" 0 0 → "unregistered"
# 예: tok1 $'tok1\x1fm\x1f3' '' 1 1 → "forbidden"
# 예: "" "" "" 0 0 → "ok"
# <이번 턴 표> <등록 첫 줄> <답 기록 줄(표\x1f차례)> <범위 금지 0|1> <프로젝트 파일 0|1> → ok | unregistered | answered | forbidden.
#   unregistered: 이번 턴 등록이 없다(이 기능 전과 같은 거절).
#   answered    : 이번 턴의 마지막 등록 뒤에 선택 창 답이 왔다 — 다시 등록(범위가 그대로면 --keep)해야 편집한다.
#   forbidden   : 마지막 등록의 범위 칸이 변경을 막는데 프로젝트 파일(SCV 기록 폴더 밖)을 편집하려 한다.
# 표가 비면 판정할 것이 없다(ok).
scv_mp_write_gate() {
  local tok="${1:-}" reg="${2:-}" ans="${3:-}" forbid="${4:-0}" code="${5:-0}" us=$'\x1f' atok aseq
  [[ -n "$tok" ]] || { printf 'ok'; return 0; }
  [[ "${reg%%"$us"*}" == "$tok" ]] || { printf 'unregistered'; return 0; }
  if [[ "$ans" == *"$us"* ]]; then
    atok="${ans%%"$us"*}"; aseq="${ans#*"$us"}"; aseq="${aseq%%"$us"*}"
    [[ "$atok" == "$tok" && "$aseq" == "$(scv_mp_reg_seq "$reg")" ]] && { printf 'answered'; return 0; }
  fi
  [[ "$forbid" == "1" && "$code" == "1" ]] && { printf 'forbidden'; return 0; }
  printf 'ok'
}

# @pure
# 역할: 제출 텍스트(탭 구분)에서 항목 id 의 값을 꺼낸다
# 종류: 꺼내기
# 예: $'a\tmsg\tv1\nb\tna\tv2' b → "v2"
# 예: $'a\tmsg\tv1' z → ""
# <제출 텍스트(탭 구분)> <항목 id> → 그 항목의 값(첫 줄). 없으면 빈 값.
scv_mp_register_value() {
  local sub="${1:-}" want="${2:-}" id st val
  [[ -n "$want" ]] || return 0
  while IFS=$'\t' read -r id st val || [[ -n "$id" ]]; do
    [[ "$id" == "$want" ]] && { printf '%s' "$val"; return 0; }
  done <<< "$sub"
  return 0
}

# @pure
# 역할: 범위 칸이 변경을 막는 첫머리면 그 문구를, 아니면 빈 값을 낸다
# 종류: 판정/gate
# 예: "읽기 전용 — 코드는 안 건드림" → "읽기 전용"
# 예: "파일은 바꾸지 않고 새 문서만" → ""
# <범위(scope) 칸 값> → 변경을 막는 첫머리(맞은 문구) 또는 빈 값. 칸의 **첫머리**만 보고, 문구 뒤가 끝 · 줄표 · 쌍점 · 쉼표 ·
# 마침표 · 괄호 · 빗금일 때만 맞는다 — 문장 중간의 부분 금지('설정 파일은 바꾸지 않는다', '다른 실패는 보고만')나 이어지는 말
# ('파일은 바꾸지 않고 새 문서만', '조회만 하고 결과를 기록', 'No changes to the API')을 전체 금지로 오판하지 않게. 칸 어디든 예외를
# 말하면('except', 'other than', '말고', '외에', '빼고', '제외', '以外') 막지 않는다. 변경 없는 턴의 범위는 '변경 없음 — …' 으로
# 시작한다(매 턴 블록). 앞의 '범위:' · 'scope:' 이름표와 꾸밈 글자(* _ `)는 건너뛴다. 영어는 대소문자를 가리지 않는다.
scv_mp_scope_forbid() {
  local v="${1:-}" p low="" rest up="ABCDEFGHIJKLMNOPQRSTUVWXYZ" lo="abcdefghijklmnopqrstuvwxyz" c q
  v="${v//\*/}"; v="${v//\`/}"
  v="${v#"${v%%[![:space:]_]*}"}"
  case "$v" in "범위:"*|"범위 :"*|"scope:"*|"Scope:"*|"SCOPE:"*) v="${v#*:}" ;; esac
  v="${v#"${v%%[![:space:]_]*}"}"
  # 예외 낱말은 글 어디에 있어도 된다. 글 전체를 한 글자씩 소문자로 바꾸지 않고,
  # 영어 낱말은 대소문자를 함께 적은 무늬로 찾는다(A~Z 만 소문자로 보던 것과 같은 답).
  case "$v" in
    *[eE][xX][cC][eE][pP][tT]*|*[oO][tT][hH][eE][rR]" "[tT][hH][aA][nN]*|*[oO][uU][tT][sS][iI][dD][eE]" "[oO][fF]*|*[bB][eE][sS][iI][dD][eE][sS]*) return 0 ;;
    *"말고"*|*"외에"*|*"빼고"*|*"제외"*|*"以外"*|*"を除"*) return 0 ;;
  esac
  # 첫머리 문구는 글 머리에서만 본다 — 견줄 문구의 길이만큼만, 필요해질 때 소문자로 바꿔 둔다(low).
  # (문구를 함수 안의 배열에 담지 않는다 — bash 3.2 는 그런 배열의 메모리를 부를 때마다 조금씩 흘린다.)
  for p in "변경 없음" "변경없음" "읽기 전용" "읽기만 한다" "읽기만" "보고만 한다" "보고만" "조회만 한다" "조회만" \
           "제안만 한다" "제안만" "설명만 한다" "설명만" \
           "아무것도 바꾸지 않는다" "아무것도 바꾸지 않음" "아무것도 바꾸지 않습니다" \
           "파일 · 코드는 바꾸지 않는다" "파일 · 코드는 바꾸지 않음" "파일·코드는 바꾸지 않는다" "파일 · 코드를 바꾸지 않는다" \
           "파일과 코드는 바꾸지 않는다" "파일은 바꾸지 않는다" "파일은 바꾸지 않음" "파일을 바꾸지 않는다" \
           "파일은 수정하지 않는다" "파일을 수정하지 않는다" \
           "no changes" "no file changes" "no edits" "make no changes" "change nothing" "read-only" "report only" "suggest only" \
           "do not change any file" "do not change any files" "don't change any file" "don't change any files" \
           "do not modify any file" "do not modify any files" "don't modify any file" "don't modify any files" \
           "変更なし" "読み取り専用" "報告のみ" "提案のみ" "読むだけ" "ファイルは変更しない" "何も変更しない"; do
    while [[ ${#low} -lt ${#p} && ${#low} -lt ${#v} ]]; do
      c="${v:${#low}:1}"
      case "$up" in *"$c"*) q="${up%%"$c"*}"; low+="${lo:${#q}:1}" ;; *) low+="$c" ;; esac
    done
    [[ "$low" == "$p"* ]] || continue
    # 문구 뒤는 원래 글에서 본다 — 뒤따르는 글자는 문장 부호만 보므로 대소문자와 상관없다.
    rest="${v:${#p}}"; rest="${rest#"${rest%%[![:space:]]*}"}"
    case "$rest" in ""|"—"*|"–"*|"-"*|":"*|"："*|","*|"，"*|"、"*|"."*|"。"*|";"*|"("*|"（"*|"/"*|")"*)
      printf '%s' "$p"; return 0 ;;
    esac
  done
  return 0
}

# @pure
# 역할: 답의 첫 내용 줄(구분 줄로 나뉜 조각마다)이 다시 쓴 요청 인용인지 1|0 으로 정한다
# 종류: 판정/answer
# 예: $'> **다시 쓴 요청**: 정리\n\n**결과**' → "1"
# 예: $'결론이다.\n\n> **다시 쓴 요청**: 정리' → "0"
# 예: $'끝났음\n\x1d\n> **다시 쓴 요청**: 정리\n중간 보고' → "1"
# 종료 훅은 마지막 메시지와 이번 턴 답 전부를 구분 줄(\x1d 한 글자)로 이어 준다 — 조각마다 첫 내용 줄 하나만 보고, 하나라도
# 인용이면 1. 마지막 메시지 맨 위든 이번 턴 첫 메시지 맨 위든 사용자가 먼저 보는 자리다. 한 줄 판정은 lib/text.sh scv_is_rewrite_quote.
scv_mp_answer_rewrite_on_top() {
  local text="${1:-}" line t want=1 gs=$'\x1d'
  while IFS= read -r line || [[ -n "$line" ]]; do
    t="${line#"${line%%[![:space:]]*}"}"
    [[ "$t" == "$gs" ]] && { want=1; continue; }
    [[ -z "$t" ]] && continue
    (( want )) || continue
    want=0
    [[ "$(scv_is_rewrite_quote "$t")" == "1" ]] && { printf '1'; return 0; }
  done <<< "$text"
  printf '0'
}

# @pure
# 역할: 종료를 막는 이유 한 줄을 만든다(빠진 쪽을 이름으로 말한다)
# 종류: 조립
# 예: 1 1 0 tok1 x.sh m s1 → "다시 쓴 요청 인용이 답 맨 위에 없다 — '> **다시 쓴 요청**: …'(REWRITE 줄 그대로)을 답의 첫 줄로 옮겨라."
# 예: 1 0 0 tok1 x.sh m s1 → "이번 턴에 등록한 다시 쓴 요청을 답에 보이지 않았다 — 답 맨 위에 '> **다시 쓴 요청**: …'(REWRITE 줄 그대로)을 인용으로 보여라."
# <등록됨 0|1> <전문 보임 0|1|""> <맨 위 인용 0|1|""> <이번 턴 표> <스크립트 경로> <모델 id> <세션 id> → 종료를 막는 이유 한 줄
# (머리말 없이). 빠진 쪽(인용 자체 · 맨 위 자리)을 이름으로 말한다.
scv_mp_stop_reason() {
  # 꺾쇠는 글자 코드로 적는다 — 순수성 검사가 글자 그대로를 리다이렉션으로 본다.
  local reg="${1:-0}" shown="${2:-}" top="${3:-}" tok="${4:-}" cmd="${5:-model-prompting.sh}" model="${6:-}" sess="${7:-}" s="" m q=$'\x3e'
  m="${model:-$'\x3c'지금 모델 id$'\x3e'}"; [[ -n "$sess" ]] && s=" --session \"$sess\""
  if [[ "$reg" != "1" ]]; then
    printf '%s' "이번 턴($tok)의 요청을 다시 써 등록하지 않았다 — 이 모델의 프롬프팅 가이드대로 다시 쓰고, bash \"$cmd\" register --model \"$m\"$s 로 등록한 뒤(stdin: scope | - | 바꿀 대상, rewrite | - | 다시 쓴 요청), 답 맨 위에 다시 쓴 요청 전문을 인용으로 보이고 그것으로 답하라."
  elif [[ "$shown" == "0" ]]; then
    printf '%s' "이번 턴에 등록한 다시 쓴 요청을 답에 보이지 않았다 — 답 맨 위에 '$q **다시 쓴 요청**: …'(REWRITE 줄 그대로)을 인용으로 보여라."
  else
    printf '%s' "다시 쓴 요청 인용이 답 맨 위에 없다 — '$q **다시 쓴 요청**: …'(REWRITE 줄 그대로)을 답의 첫 줄로 옮겨라."
  fi
}

# @pure
# 역할: 편집 거절 판정에 맞는 사유 한 줄을 만든다(ok 면 빈 값)
# 종류: 조립
# 예: answered tok1 x.sh m s1 → $'SCV 프롬프트: 마지막 등록 뒤에 선택 창 답이 왔다 — 편집 전에 다시 등록하라. 범위가 바뀌었으면 bash "x.sh" register --model "m" --session "s1" (전체 다시), 그대로면 bash "x.sh" register --keep --session "s1" (한 줄). 그다음 다시 시도하라.'
# 예: ok tok1 → ""
# <판정 ok|unregistered|answered|forbidden> <이번 턴 표> <스크립트 경로> <모델 id> <세션 id> <맞은 금지 문구> → 편집 거절 사유 한 줄
# (ok 면 빈 값). 다시 등록하는 명령을 그대로 준다.
scv_mp_gate_reason() {
  local v="${1:-ok}" tok="${2:-}" cmd="${3:-model-prompting.sh}" model="${4:-}" sess="${5:-}" hit="${6:-}" m s=""
  m="${model:-$'\x3c'지금 모델 id$'\x3e'}"; [[ -n "$sess" ]] && s=" --session \"$sess\""   # 꺾쇠는 글자 코드로(순수성 검사)
  case "$v" in
    unregistered)
      printf '%s' "SCV 프롬프트: 이번 턴($tok)의 요청을 아직 다시 써 등록하지 않아 파일 쓰기를 거절한다. 먼저 이 모델의 프롬프팅 가이드대로 다시 쓰고, bash \"$cmd\" register --model \"$m\"$s 로 등록한 뒤(stdin: scope | - | 바꿀 대상, rewrite | - | 다시 쓴 요청) 다시 시도하라." ;;
    answered)
      printf '%s' "SCV 프롬프트: 마지막 등록 뒤에 선택 창 답이 왔다 — 편집 전에 다시 등록하라. 범위가 바뀌었으면 bash \"$cmd\" register --model \"$m\"$s (전체 다시), 그대로면 bash \"$cmd\" register --keep$s (한 줄). 그다음 다시 시도하라." ;;
    forbidden)
      printf '%s' "SCV 프롬프트: 마지막 등록의 범위(scope) 칸이 변경을 막는다('$hit') — 범위가 바뀌었으면 다시 등록하라: bash \"$cmd\" register --model \"$m\"$s (범위 칸에 이번에 바꿀 것을 적는다). 그다음 다시 시도하라." ;;
  esac
  return 0
}

# @pure
# 역할: 하위 에이전트의 쓰기를 거절하는 사유 한 줄을 만든다(answered · forbidden 이 아니면 빈 값)
# 종류: 조립
# 예: forbidden "읽기만" → "SCV 프롬프트(하위 에이전트): 이 세션의 마지막 등록의 범위(scope) 칸이 변경을 막는다('읽기만') — 하위 에이전트는 등록하지 않는다. 이 편집은 하지 말고 리드에게 돌려보내라(범위가 바뀌었으면 리드가 다시 등록한다)."
# 예: ok "" → ""
# <판정 answered|forbidden> <맞은 금지 문구> → 하위 에이전트(훅 입력의 에이전트 id)의 쓰기를 거절하는 사유 한 줄(그 밖이면 빈 값).
# 하위 에이전트는 등록하지 않는다 — 고칠 사람은 리드라서, 편집을 멈추고 리드에게 돌려보내라고 말한다.
scv_mp_gate_reason_sub() {
  local v="${1:-}" hit="${2:-}"
  case "$v" in
    answered)
      printf '%s' "SCV 프롬프트(하위 에이전트): 이 세션의 마지막 등록 뒤에 선택 창 답이 왔는데 아직 다시 등록하지 않았다 — 하위 에이전트는 등록하지 않는다. 이 편집은 하지 말고 리드에게 돌려보내라(리드가 다시 등록한 뒤 다시 맡긴다)." ;;
    forbidden)
      printf '%s' "SCV 프롬프트(하위 에이전트): 이 세션의 마지막 등록의 범위(scope) 칸이 변경을 막는다('$hit') — 하위 에이전트는 등록하지 않는다. 이 편집은 하지 말고 리드에게 돌려보내라(범위가 바뀌었으면 리드가 다시 등록한다)." ;;
  esac
  return 0
}

# @pure
# 역할: 한 호출의 결과 바이트를 그 호출이 든 가이드 파일들에 크기 비율로 나눈다
# 종류: 세기
# 예: 'g.md' 900 'g.md=1000 c.md=500' → 'g.md=900'
# 예: 'g.md+c.md' 1500 'g.md=1000 c.md=500' → 'g.md=1000 c.md=500'
# 예: 'x.md' 900 'g.md=1000' → ""
# <이름들("+" 구분)> <결과 바이트> <크기 표("이름=바이트" 공백 구분)> → 이름마다 더할 바이트("이름=바이트" 공백 구분).
# 크기 표에 없는 이름은 뺀다. 이름이 하나면 결과 바이트 전부를, 여럿이면 크기 비율로 나눈다(소수는 버린다).
scv_mp_guide_credit() {
  local names="${1:-}" bytes="${2:-0}" sizes="${3:-}" n s total=0 out="" known="" rest
  [[ "$bytes" =~ ^[0-9]+$ ]] || return 0
  rest="$names+"
  while [[ -n "$rest" ]]; do
    n="${rest%%+*}"; rest="${rest#*+}"
    [[ -n "$n" && " $sizes " == *" $n="* ]] || continue
    s="${sizes#*" $n="}"; [[ " $sizes" == " $n="* ]] && s="${sizes#"$n="}"; s="${s%% *}"
    [[ "$s" =~ ^[0-9]+$ ]] && (( s > 0 )) || continue
    known="${known:+$known }$n=$s"; total=$(( total + s ))
  done
  (( total > 0 )) || return 0
  for n in $known; do
    s="${n#*=}"; n="${n%%=*}"
    if [[ "$known" == *" "* ]]; then out="${out:+$out }$n=$(( bytes * s / total ))"; else out="$n=$bytes"; fi
  done
  printf '%s' "$out"
}

# @pure
# 역할: 대화 기록의 사건 줄들을 접어 가이드 파일마다 모델에게 간 바이트를 쌓는다(경계 "B" 는 모두 비운다)
# 종류: 꺼내기
# 예: '' $'C\x1ft1\x1fg.md\nO\x1ft1\x1f900' 'g.md=1000' → 'r:g.md:900'
# 예: 'r:g.md:900' 'B' 'g.md=1000' → ""
# 예: '' $'C\x1ft1\x1fg.md' 'g.md=1000' → 'p:t1:g.md'
# <상태(공백 구분 낱말)> <사건 줄들> <크기 표> → 새 상태. 상태의 낱말: "r:<이름>:<쌓인 바이트>" = 그 파일을 든 호출들의 결과 글 크기,
# "p:<호출 id>:<이름들>" = 결과를 아직 못 본 호출(다음 훑기가 이어받는다). 사건 줄(효과부가 대화 기록에서 차례대로 뽑는다):
# "B" = 요약 경계 — 상태를 비운다(경계 앞의 읽기는 그 뒤 컨텍스트에 없다). "C\x1f<id>\x1f<이름들>" = 가이드 파일을 이름으로 든
# 도구 호출. "O\x1f<id>\x1f<바이트>" = 그 호출의 결과 글 크기 — 기다리던 호출이면 나눠 쌓는다. 모르는 줄 · 모르는 id 는 버린다.
scv_mp_guide_fold() {
  local st="${1:-}" ev="${2:-}" sizes="${3:-}" line kind id val us=$'\x1f' w new names add a n cur
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == "B" ]]; then st=""; continue; fi
    kind="${line%%"$us"*}"; [[ "$kind" == "C" || "$kind" == "O" ]] || continue
    id="${line#*"$us"}"; val="${id#*"$us"}"; id="${id%%"$us"*}"
    [[ -n "$id" && -n "$val" && "$id$val" != *[[:space:]:\*\?\[]* ]] || continue
    if [[ "$kind" == "C" ]]; then
      [[ " $st " == *" p:$id:"* ]] || st="${st:+$st }p:$id:$val"
      continue
    fi
    names=""; new=""
    for w in $st; do
      if [[ "$w" == "p:$id:"* ]]; then names="${w#p:"$id":}"; else new="${new:+$new }$w"; fi
    done
    [[ -n "$names" ]] || continue
    st="$new"; add="$(scv_mp_guide_credit "$names" "$val" "$sizes")"
    for a in $add; do
      n="${a%%=*}"; a="${a#*=}"; cur=0; new=""
      for w in $st; do
        if [[ "$w" == "r:$n:"* ]]; then cur="${w##*:}"; [[ "$cur" =~ ^[0-9]+$ ]] || cur=0; else new="${new:+$new }$w"; fi
      done
      st="${new:+$new }r:$n:$(( cur + a ))"
    done
  done <<< "$ev"
  printf '%s' "$st"
}

# @pure
# 역할: 필요한 가이드 파일 중 모델에게 간 글이 크기의 90% 에 못 미친 것의 이름을 고른다
# 종류: 꺼내기
# 예: 'r:g.md:900' 'g.md=1000 c.md=500' → 'c.md'
# 예: 'r:g.md:899' 'g.md=1000' → 'g.md'
# 예: 'r:g.md:900 r:c.md:450' 'g.md=1000 c.md=500' → ""
# <상태> <필요한 파일의 크기 표> → 덜 읽은 이름들(공백 구분, 표의 차례). 크기를 모르는 파일(0 · 숫자 아님)은 따지지 않는다.
scv_mp_guide_missing() {
  local st="${1:-}" need="${2:-}" e n s w got out=""
  for e in $need; do
    n="${e%%=*}"; s="${e#*=}"
    [[ -n "$n" && "$s" =~ ^[0-9]+$ ]] && (( s > 0 )) || continue
    got=0
    for w in $st; do [[ "$w" == "r:$n:"* ]] && { got="${w##*:}"; [[ "$got" =~ ^[0-9]+$ ]] || got=0; }; done
    (( got * 100 >= s * 90 )) || out="${out:+$out }$n"
  done
  printf '%s' "$out"
}

# @pure
# 역할: 필요한 가이드 파일을 모두 읽었으면 loaded, 덜 읽은 것이 있으면 load 로 정한다
# 종류: 판정/gate
# 예: 'r:g.md:950' 'g.md=1000' → "loaded"
# 예: '' 'g.md=1000' → "load"
# 예: N 'g.md=1000' → ""
# <상태 또는 "N"(판단 못 함)> <필요한 파일의 크기 표> → loaded(마지막 요약 경계 뒤에 필요한 글이 모델에게 갔다) | load | 빈 값
# (판단 못 함 · 따질 파일 없음 — 이 기능 전의 판단으로 간다).
scv_mp_guide_decide() {
  local st="${1:-}" need="${2:-}"
  [[ "$st" != "N" && "$need" == *=[0-9]* ]] || return 0
  if [[ -z "$(scv_mp_guide_missing "$st" "$need")" ]]; then printf 'loaded'; else printf 'load'; fi
}

# @pure
# 역할: 가이드를 읽지 않은 표시 · 등록을 거절하는 글을 만든다 — 마지막 한 줄에 읽을 파일과 다음 할 일을 담는다
# 종류: 조립
# 예: mark /g/a.md → $'GUIDE_MARK: refused — no record that the guide text reached you in this context (not read yet, cut short, or its output thrown away)\nNEXT: read in full (already printed in full by this same tool call? then read nothing more), then run this mark command again in a later tool call: /g/a.md'
# 예: register "" → ""
# <mark | register> <덜 읽은 파일 경로들(줄마다 하나)> → 거절 글(경로가 없으면 빈 값). 결과를 마지막 한 줄만 보는 모델이
# 있어, 마지막 줄 하나만으로 무엇을 읽고 무엇을 다시 할지 알 수 있게 한다. 읽기와 표시 · 등록을 한 호출에 넣으면 그 호출의
# 결과가 아직 기록에 없어 거절된다 — 그때는 다시 읽지 말고 다음 호출에서 다시 하라고 같은 줄에 적는다.
scv_mp_guide_refuse_lines() {
  local kind="${1:-mark}" paths="${2:-}" p flat=""
  while IFS= read -r p || [[ -n "$p" ]]; do [[ "$p" == *[![:space:]]* ]] && flat="${flat:+$flat }$p"; done <<< "$paths"
  [[ -n "$flat" ]] || return 0
  if [[ "$kind" == "register" ]]; then
    printf '%s\n' "REGISTER: refused — read this model's prompting guide first; no record that its text reached you in this context (not read yet, cut short, or its output thrown away)"
    while IFS= read -r p || [[ -n "$p" ]]; do [[ "$p" == *[![:space:]]* ]] && printf 'GUIDE_FILE: %s\n' "$p"; done <<< "$paths"
    printf '%s\n' "NEXT: read in full (already printed in full by this same tool call? then read nothing more), then register again with the same stdin in a later tool call: $flat"
  else
    printf '%s\n' "GUIDE_MARK: refused — no record that the guide text reached you in this context (not read yet, cut short, or its output thrown away)"
    printf '%s\n' "NEXT: read in full (already printed in full by this same tool call? then read nothing more), then run this mark command again in a later tool call: $flat"
  fi
}

# @pure
# 역할: 예약된 경고 글이 가이드 파일 줄을 싣고 있는지 1|0 으로 정한다
# 종류: 판정/gate
# 예: $'[SCV 가이드] 직전 턴에 …\n  GUIDE_FILE: /g/a.md' → "1"
# 예: '[SCV 가이드] 직전 턴: 다시 쓴 요청을 답에 보이지 않았다' → "0"
# <경고 글> → 1 | 0. 머리글이 같아도 내용이 다른 경고(다시 쓴 요청을 보이지 않음)는 가이드 안내를 대신하지 못한다 —
# 읽을 파일(GUIDE_FILE) 이나 경로를 받는 명령(GUIDE_CMD) 줄이 실제로 있을 때만 "이미 실린다"로 본다.
scv_mp_warn_carries_guide() {
  local text="${1:-}" line
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line#"${line%%[![:space:]]*}"}"
    [[ "$line" == "GUIDE_FILE: "* || "$line" == "GUIDE_CMD: "* ]] && { printf '1'; return 0; }
  done <<< "$text"
  printf '0'
}

# @pure
# 역할: 답에 "문제 표"(위치 · 깨지는 것 칸 등)가 있는지 1|0 으로 정한다
# 종류: 판정/answer
# 예: $'| 위치 | 깨지는 것 |\n|---|---|' → "1"
# 예: "문제 없음" → "0"
# <답> → 1 | 0. (v0.64.0+) 코드 블록 · 인용 줄 밖에 문제 표 머리('위치' 와 '깨지는 것' 칸)나 '생길 수 있는 문제' 칸이
# 있는가 — 한국어 · 영어 · 일본어. SCV 원칙은 문제를 따로 보이지 않고 해결책 안에서 막는다(사용자 결정 2026-10-01).
scv_mp_answer_has_problem_table() {
  local text="${1:-}" line t fence=0 q=$'\x3e' hit=0 nc=0
  shopt -q nocasematch && nc=1
  shopt -s nocasematch
  while IFS= read -r line || [[ -n "$line" ]]; do
    t="${line#"${line%%[![:space:]]*}"}"
    if [[ "$t" == '```'* ]]; then fence=$(( 1 - fence )); continue; fi
    (( fence )) && continue
    [[ "${t:0:1}" == "$q" ]] && continue
    [[ "${t:0:1}" == "|" ]] || continue
    if [[ "$t" == *"생길 수 있는 문제"* || "$t" == *"possible problems"* || "$t" == *"起こりうる問題"* ]] \
       || [[ "$t" == *"위치"* && "$t" == *"깨지는 것"* ]] \
       || [[ "$t" == *"location"* && "$t" == *"what breaks"* ]] \
       || [[ "$t" == *"場所"* && "$t" == *"壊れるもの"* ]]; then hit=1; break; fi
  done <<< "$text"
  (( nc )) || shopt -u nocasematch
  printf '%s' "$hit"
}

# @pure
# 역할: 문제 표 · 스위치 · 이미 전달 여부로 종료를 허용할지(ok · block · warn) 정한다
# 종류: 판정/gate
# 예: 1 on 0 → "block"
# 예: 1 on 1 → "warn"
# 예: 0 on 0 → "ok"
# <문제 표 있음 0|1> <원칙 스위치 on|off> <이미 전달 0|1> → ok | block | warn. 같은 턴 한 번 — 이미 전달했으면 다음 턴 경고
# (세 번째 값은 v0.64.2+ 종료 훅이 검사마다 준다 — lib/stop-gates.sh).
scv_mp_principle_gate() {
  local hit="${1:-0}" sw="${2:-on}" active="${3:-0}"
  [[ "$sw" == "on" && "$hit" == "1" ]] || { printf 'ok'; return 0; }
  if [[ "$active" == "1" ]]; then printf 'warn'; else printf 'block'; fi
}

# @pure
# 역할: 문제 표를 넣어 막힐 때 모델에게 주는 원칙 요지 한 줄을 낸다
# 종류: 조립
# 예: → "[SCV 원칙] 답에 문제 표나 '생길 수 있는 문제' 칸을 넣었다 — 문제는 보여 주지 말고 해결책 안에서 막아 다시 써라: '단위 | 해결책 | 추천' 세 칸, 방법마다 그 방법이 부를 문제를 막는 길을 담고, 정할 것은 선택지로 묻고, 남는 한계는 추천 칸 이유에 한 줄(contracts/rewrite-principle.md)."
# → 막는 이유 한 줄. 모델이 이것만 읽고 다시 쓸 수 있게 원칙 요지를 담는다.
scv_mp_principle_reason() {
  printf '%s' "[SCV 원칙] 답에 문제 표나 '생길 수 있는 문제' 칸을 넣었다 — 문제는 보여 주지 말고 해결책 안에서 막아 다시 써라: '단위 | 해결책 | 추천' 세 칸, 방법마다 그 방법이 부를 문제를 막는 길을 담고, 정할 것은 선택지로 묻고, 남는 한계는 추천 칸 이유에 한 줄(contracts/rewrite-principle.md)."
}

# @pure
# 역할: 매 턴 훅이 싣는 "가이드대로 다시 쓰기 · 등록" 지시 블록을 만든다(스위치 off · 토큰 없음이면 빈 값)
# 종류: 조립
# 예: on tok1 m-1 x.sh → $'[SCV 프롬프트] 이 턴 메시지(짧아도)를 이 모델의 프롬프팅 가이드대로 다시 써 등록한 뒤 일하라 — 등록 전 파일 쓰기는 거절, 등록 · 인용 없는 종료는 차단. 선택 창 답 뒤 첫 편집 전에 다시 등록(범위 그대로면 register --keep).\n  요청에 없는 요구는 보태지 않는다. 빠진 것은 대화 · 저장소에서 채우고 출처를 밝힌다 → bash "x.sh" register --model "m-1" (stdin 두 줄: "scope | - | 이 턴에 바꿀 대상" + "rewrite | - | 다시 쓴 요청"; 바꾸면 + "not_asked | - | 없음"(요청에 없는 일은 하지 말고 끝 보고에 적는다 — 이 칸에 일을 적으면 거절) · "verify | - | 가장 싼 확인 · 숫자로 적은 시간(예: 시험 한 번 · 30초)"; 안 바꾸는 턴은 scope 값을 \'변경 없음 — …\' 으로 시작) → 답 맨 위에 \'> **다시 쓴 요청**: …\' 전문 인용, 그 아래 굵은 주제 + 개조식 불릿(contracts/writing.md), 그것으로 일한다.\n'
# 예: off tok1 → ""
# <스위치> <토큰> <모델 id 또는 ""> <스크립트 경로> [<세션 id>] → 매 턴 훅이 싣는 블록(스위치 off · 토큰 없음이면 빈 값).
# 토큰은 싣지 않는다 — 같은 상태면 출력이 늘 같아야 한다(등록은 표 파일을 스스로 읽는다). 세션 id(v0.65.0+)는 등록 명령에 그대로
# 싣는다 — 한 저장소의 여러 세션 중 이 세션 자리에 등록되게(같은 세션이면 늘 같다).
# 0.88.0+: 요구 항목을 나열하지 않는다 — 다시 쓰는 법은 그 모델의 가이드가 정하고, 등록은 범위와 다시 쓴 요청 두 줄이다.
# 요청 밖 칸의 보기는 "없음" 그대로다(계획 20261130-wookiya1364-help-rewrite-only 12단계): 보기가 "요청 밖"이던 때 모델은 그 칸에
# 안 할 일을 적었고 등록은 그것을 하려는 일로 읽어 거절했다 — 같은 요청 18번 가운데 15번이 그렇게 한 번씩 되돌려졌다. 확인 칸은 시간을 숫자로 적으라고 밝힌다.
scv_mp_turn_block() {
  local sw="${1:-on}" tok="${2:-}" model="${3:-}" cmd="${4:-model-prompting.sh}" sess="${5:-}" q=$'\x3e' s=""
  [[ "$sw" == "on" && -n "$tok" ]] || return 0
  local ph='{지금 모델 id}' mid   # 기본값을 따로 둔다 — "${x:-{…\}}" 의 \} 를 bash 3.2 는 글자 그대로 남긴다(5 는 지운다)
  mid="${model:-$ph}"; [[ -n "$sess" ]] && s=" --session \"$sess\""
  printf '%s\n' "[SCV 프롬프트] 이 턴 메시지(짧아도)를 이 모델의 프롬프팅 가이드대로 다시 써 등록한 뒤 일하라 — 등록 전 파일 쓰기는 거절, 등록 · 인용 없는 종료는 차단. 선택 창 답 뒤 첫 편집 전에 다시 등록(범위 그대로면 register --keep)."
  printf '%s\n' "  요청에 없는 요구는 보태지 않는다. 빠진 것은 대화 · 저장소에서 채우고 출처를 밝힌다 → bash \"$cmd\" register --model \"$mid\"$s (stdin 두 줄: \"scope | - | 이 턴에 바꿀 대상\" + \"rewrite | - | 다시 쓴 요청\"; 바꾸면 + \"not_asked | - | 없음\"(요청에 없는 일은 하지 말고 끝 보고에 적는다 — 이 칸에 일을 적으면 거절) · \"verify | - | 가장 싼 확인 · 숫자로 적은 시간(예: 시험 한 번 · 30초)\"; 안 바꾸는 턴은 scope 값을 '변경 없음 — …' 으로 시작) → 답 맨 위에 '$q **다시 쓴 요청**: …' 전문 인용, 그 아래 굵은 주제 + 개조식 불릿(contracts/writing.md), 그것으로 일한다."
  return 0
}

# @pure
# 역할: 제출 텍스트를 탭 구분 세 칸으로 맞춘다(" | " 도 받고 앞뒤 공백을 자른다)
# 종류: 다듬기
# 예: $'a | msg | v\n\nb\tna\tv2' → $'a\tmsg\tv\nb\tna\tv2\n'
# <제출 텍스트> → 탭 구분으로 맞춘 제출. 탭이 없는 줄은 " | " 로 나눈다(앞 두 번만 — 값에는 | 가 들어갈 수 있다). 앞뒤 공백은 잘라낸다.
scv_mp_register_normalize() {
  local sub="${1:-}" line a b c sep=" | "
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" != *[![:space:]]* ]] && continue
    if [[ "$line" != *$'\t'* && "$line" == *"$sep"*"$sep"* ]]; then
      a="${line%%"$sep"*}"; line="${line#*"$sep"}"; b="${line%%"$sep"*}"; c="${line#*"$sep"}"
    else
      IFS=$'\t' read -r a b c <<< "$line"
    fi
    a="${a#"${a%%[![:space:]]*}"}"; a="${a%"${a##*[![:space:]]}"}"
    b="${b#"${b%%[![:space:]]*}"}"; b="${b%"${b##*[![:space:]]}"}"
    c="${c#"${c%%[![:space:]]*}"}"; c="${c%"${c##*[![:space:]]}"}"
    printf '%s\t%s\t%s\n' "$a" "$b" "$c"
  done <<< "$sub"
  return 0
}

# ---------------------------------------------------------------- 권장 effort 요청 (0.89.0+)
# 모델의 공식 가이드가 권하는 effort 와 이 세션의 effort 가 다르면 한 번 묻게 한다. 표(EFFORT.tsv)는 래퍼가 가이드 폴더에 싣는다:
# <모델 id><TAB><권장 값><TAB><조건 또는 -><TAB><근거 문장(공식 문서 그대로)><TAB><출처 파일>. 표가 없으면 아무 일도 없다.
# 계획 20261111-wookiya1364-recommended-effort-ask.

# @pure
# 역할: effort 값 낱말이 맞는지 가려, 맞으면 소문자로 낸다(아니면 빈 값)
# 종류: 판정
# 예: "High" → "high"
# 예: "banana" → ""
# 예: "" → ""
scv_mp_effort_word() {
  local v
  v="$(scv_mp_normalize_id "${1:-}")"; v="${v//\"/}"; v="${v//[[:space:]]/}"
  case "$v" in low|medium|high|xhigh|max) printf '%s' "$v" ;; *) printf '' ;; esac
}

# @pure
# 역할: 권장 effort 표에서 이 모델의 줄을 골라 "권장<TAB>조건<TAB>근거<TAB>출처" 로 낸다(줄이 없거나 값 낱말이 틀리면 빈 값)
# 종류: 고르기
# 예: $'# c\nm-a\thigh\t-\tStart at high.\ta.md' "m-a" → $'high\t-\tStart at high.\ta.md'
# 예: $'m-a\thigh\t-\tStart at high.\ta.md' "m-b" → ""
# 예: $'m-a\tfast\t-\tx\ta.md' "m-a" → ""
scv_mp_effort_row() {
  local table="${1:-}" id="${2:-}" mid rec cond quote src rest
  [[ -n "$id" ]] || return 0
  while IFS=$'\t' read -r mid rec cond quote src rest || [[ -n "$mid" ]]; do
    [[ -z "$mid" || "$mid" == \#* || "$mid" == @* ]] && continue
    [[ "$mid" == "$id" ]] || continue
    rec="$(scv_mp_effort_word "$rec")"
    [[ -n "$rec" && -n "$quote" ]] || return 0
    printf '%s\t%s\t%s\t%s' "$rec" "${cond:--}" "$quote" "${src:-}"
    return 0
  done <<< "$table"
  return 0
}

# @pure
# 역할: 세션 기록에서 뽑은 줄들("키":"값" 꼴)에서 마지막 값을 꺼내 effort 낱말이면 낸다(없으면 빈 값)
# 종류: 고르기
# 예: $'"k":"low"\n"k":"high"' "k" → "high"
# 예: '"k":"banana"' "k" → ""
# 예: '"a":"low"' "k" → ""
# 예: '"k":"low"' "" → ""
scv_mp_effort_from_log() {
  local text="${1:-}" key="${2:-}" pat rest
  [[ "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || return 0
  pat="\"$key\":\""
  [[ "$text" == *"$pat"* ]] || return 0
  rest="${text##*"$pat"}"
  scv_mp_effort_word "${rest%%\"*}"
}

# @pure
# 역할: 물은 조건 파일 글에서 이 조건의 상태를 꺼낸다 — asked(물었다) · shown:N(줄을 N번 실었다) · 빈 값(처음)
# 종류: 고르기
# 예: $'m|high|medium|shown:2\nx|low|high|asked' "m|high|medium" → "shown:2"
# 예: $'x|low|high|asked' "x|low|high" → "asked"
# 예: "m|high|medium" "m|high|medium" → "asked"
# 예: "" "m|high|medium" → ""
# 0.89.1 까지의 줄(조건만 적힌 줄)은 '물었다'로 읽는다.
scv_mp_effort_state_of() {
  local text="${1:-}" key="${2:-}" line out=""
  [[ -n "$key" ]] || return 0
  while IFS= read -r line; do
    case "$line" in
      "$key"|"$key|asked") out="asked" ;;
      "$key|shown:"*) [[ "${line##*|shown:}" =~ ^[0-9]+$ ]] && out="shown:${line##*|shown:}" ;;
    esac
  done <<< "$text"
  printf '%s' "$out"
}

# @pure
# 역할: 물은 조건 파일 글에서 이 조건의 줄을 새 상태로 바꿔 낸다 — shown 은 실은 횟수를 하나 올리고, asked 는 '물었다'로 올린다(줄은 50개까지)
# 종류: 변환
# 예: "" "m|high|medium" shown → "m|high|medium|shown:1"
# 예: "m|high|medium|shown:1" "m|high|medium" shown → "m|high|medium|shown:2"
# 예: $'a|low|high|asked\nm|high|medium|shown:2' "m|high|medium" asked → $'a|low|high|asked\nm|high|medium|asked'
# 예: "m|high|medium|asked" "m|high|medium" shown → "m|high|medium|asked"
scv_mp_effort_state_next() {
  local text="${1:-}" key="${2:-}" ev="${3:-}" line out="" st n=0 cnt=0 new
  [[ -n "$key" ]] || { printf '%s' "$text"; return 0; }
  st="$(scv_mp_effort_state_of "$text" "$key")"
  case "$ev" in
    asked) new="$key|asked" ;;
    *) if [[ "$st" == "asked" ]]; then new="$key|asked"
       else [[ "$st" == shown:* ]] && n="${st#shown:}"; new="$key|shown:$((n + 1))"; fi ;;
  esac
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    case "$line" in "$key"|"$key|asked"|"$key|shown:"*) continue ;; esac
    out="$out$line"$'\n'; cnt=$((cnt + 1))
  done <<< "$text"
  out="$out$new"
  while (( cnt >= 50 )); do out="${out#*$'\n'}"; cnt=$((cnt - 1)); done
  printf '%s' "$out"
}

# @pure
# 역할: 그 턴에 effort 를 실제로 물었는지 가린다 — 선택 창 질문 글에 effort 가 있거나, 답 글에 effort · 지금 값 · 권장 값 · 물음표가 함께 있으면 1
# 종류: 판정
# 예: "" "effort 를 high 로 바꾸시겠어요?" medium high → "1"
# 예: "effort 는 low 인데 권장은 high. high 로 바꿀까요, low 그대로 둘까요?" "" low high → "1"
# 예: "effort 를 high 로 올렸습니다." "" low high → "0"
# 예: "파일은 한 줄입니다." "" low high → "0"
# <답 글> <선택 창 질문 글> <지금 값> <권장 값>. 글자로만 가린다 — 다르게 물은 것은 못 알아볼 수 있다(그러면 한 번 더 실린다).
scv_mp_effort_asked_in() {
  local a q now="${3:-}" rec="${4:-}"
  a="$(scv_lower "${1:-}")"; q="$(scv_lower "${2:-}")"
  [[ "$q" == *effort* ]] && { printf '1'; return 0; }
  if [[ -n "$now" && -n "$rec" && "$a" == *effort* && "$a" == *"$rec"* && "$a" == *"$now"* ]] && [[ "$a" == *'?'* || "$a" == *'？'* ]]; then
    printf '1'; return 0
  fi
  printf '0'
}

# @pure
# 역할: effort 를 물을지 정한다 — off(꺼짐) · unknown(값이나 표를 모름) · same(권장과 같음) · asked(물었거나 세 번 실었다) · ask
# 종류: 판정
# 예: on high $'medium\t-\tq\ts' "" m → "ask"
# 예: on high $'medium\t-\tq\ts' "asked" m → "asked"
# 예: on high $'medium\t-\tq\ts' "shown:2" m → "ask"
# 예: on high $'medium\t-\tq\ts' "shown:3" m → "asked"
# 예: on medium $'medium\t-\tq\ts' "" m → "same"
# 예: on "" $'medium\t-\tq\ts' "" m → "unknown"
# 예: on high "" "" m → "unknown"
# 예: off high $'medium\t-\tq\ts' "" m → "off"
# <스위치> <지금 값> <권장 줄> <이 조건의 상태(scv_mp_effort_state_of)> <모델 id>. 줄이 실렸는데 모델이 묻지 않은 턴은 다음 턴에
# 다시 싣는다 — 모두 세 번까지(0.89.2). 그 전에는 줄을 실은 것만으로 물었다고 적었다.
scv_mp_effort_verdict() {
  local sw="${1:-}" now="${2:-}" row="${3:-}" st="${4:-}" id="${5:-}" rec
  [[ "$(scv_mp_switch "$sw")" == "on" ]] || { printf 'off'; return 0; }
  now="$(scv_mp_effort_word "$now")"; rec="${row%%$'\t'*}"
  [[ -n "$now" && -n "$row" && -n "$id" ]] || { printf 'unknown'; return 0; }
  [[ "$now" == "$rec" ]] && { printf 'same'; return 0; }
  [[ "$st" == "asked" ]] && { printf 'asked'; return 0; }
  if [[ "$st" == shown:* && "${st#shown:}" =~ ^[0-9]+$ ]] && (( ${st#shown:} >= 3 )); then printf 'asked'; return 0; fi
  printf 'ask'
}

# @pure
# 역할: effort 를 한 번 물으라는 안내 줄을 만든다(판정이 ask 가 아니면 빈 값) — 바꾸는 것은 사용자
# 종류: 조립
# 예: same m high $'medium\t-\tq\ts' choice → ""
# 예: ask m high "" choice → ""
# <판정> <모델 id> <지금 값> <권장 줄> <확인 통로 choice|text>. 근거 문장은 표의 글자 그대로 싣는다.
scv_mp_effort_block() {
  local v="${1:-}" id="${2:-}" now="${3:-}" row="${4:-}" ch="${5:-text}" rec cond quote src how
  [[ "$v" == "ask" && -n "$row" ]] || return 0
  IFS=$'\t' read -r rec cond quote src <<< "$row"
  case "$ch" in
    choice) how="선택 창으로 한 번 물어라 — 첫 보기(추천) '$rec 로 바꿈', 둘째 '$now 그대로'" ;;
    *) how="글 질문 한 번으로 물어라 — '$rec 로 바꿀까요, $now 그대로 둘까요?'" ;;
  esac
  printf '[SCV effort] 이 세션의 effort 는 %s 인데, 이 모델(%s)의 공식 프롬프팅 가이드가 권하는 값은 %s 이다. 이번 답의 끝에서 %s. 바꾸는 것은 사용자다 — 값을 직접 바꾸지 말고, 사용자가 바꾸기를 고르면 바꾸는 법만 알려라. 이미 물었으면 다시 묻지 않는다.\n' "$now" "$id" "$rec" "$how"
  printf '근거(%s): "%s"' "${src:-공식 가이드}" "$quote"
  [[ -n "$cond" && "$cond" != "-" ]] && printf '\n조건: %s' "$cond"
  return 0
}
