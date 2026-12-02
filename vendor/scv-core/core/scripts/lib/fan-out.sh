#!/usr/bin/env bash
# lib/fan-out.sh — 계획 하나를 여러 시안으로 만들어 하나를 고른다: 시안 이름 · 거르기 · 한 화면 · 버린 기록의 순수부.
#
# 흐름(양 끝만 바깥을 만진다 — fan-out.sh · work.sh · variants.sh):
#   설정 글 → scv_variants_setting ┐
#   계획 머리의 variants ───────────┴→ scv_variants_effective → scv_variants_cost_line  (이 계획의 시안 수 · 든 값 한 줄)
#   시안 수 → scv_fanout_names                                                        (work.sh 가 시안 줄로 싣는다)
#   시안마다 확인을 돌린 결과 → scv_fanout_row → scv_fanout_filter → scv_fanout_board   (fan-out.sh board)
#   고른 이름 → scv_fanout_verdicts → scv_fanout_lines · _discarded · _decision      (fan-out.sh pick)
#
# 줄 모양: 칸은 \x1f 로, 한 칸 안의 여러 줄(증거)은 \x1e 로 가른다 — 탭은 read 가 공백으로 보아 빈 칸을 삼킨다.
#   확인 결과 줄: 이름 · 접근 한 줄 · 종료 코드 · 까닭(확인 출력의 마지막 글 줄) · 증거 [· 든 값 한 줄 [· 증거 그림]]
#     든 값 · 증거 그림 칸은 있을 때만 붙는다(없으면 칸 자체가 없다 — 옛 줄 모양과 같다). 증거 그림 칸: 파일 이름(fan-out.rows) ·
#     화면을 만들 때는 data 주소(data:image/…) 또는 big:<KB>(너무 커서 싣지 않음)
#   판정 줄:      live(살아 있음) | keep(고름) | kill(고르지 않음) | drop(확인에서 떨어짐) · 이름 · 까닭 · 접근 한 줄
# 꺾쇠는 변수로 적는다 — 순수성 검사가 꺾쇠를 파일 읽기 · 쓰기와 가르지 못한다.

# shellcheck source=text.sh
declare -F scv_html_escape >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/text.sh"

# @pure
# 역할: 계획 이름 · 시안 수 · 접근 줄들로 시안마다 "이름 · 가지 · 접근 한 줄"(칸은 \x1f) 줄을 만든다 — 이름이 곧 시안 폴더 이름, 접근이 모자란 시안은 빈 칸
# 종류: 조립/fanout
# 예: greet 2 $'짧게\n길게' → $'v1\x1fvariant/greet/v1\x1f짧게\nv2\x1fvariant/greet/v2\x1f길게'
# 예: s 2 "짧게" → $'v1\x1fvariant/s/v1\x1f짧게\nv2\x1fvariant/s/v2\x1f'
# 예: s 0 "a" → ""
scv_fanout_names() {
  local slug="${1:-}" n="${2:-0}" hints="${3:-}" U=$'\x1f' nl=$'\n' i=1 hint out=""
  [[ "$n" =~ ^[0-9]+$ ]] || return 0
  {
    while (( i <= n )); do
      hint=""; IFS= read -r hint || true
      out+="${out:+$nl}v$i${U}variant/$slug/v$i${U}${hint//$U/ }"
      i=$(( i + 1 ))
    done
  } <<< "$hints"
  printf '%s' "$out"
}

# @pure
# 역할: 시안 하나의 확인 결과를 한 줄로 만든다 — 까닭은 확인 출력의 마지막 글 줄(200자까지), 증거는 앞 20줄을 \x1e 로 이음, 숫자가 아닌 종료 코드는 1, 든 값 · 증거 그림은 있을 때만 칸을 붙임
# 종류: 조립/fanout
# 예: v1 "짧게" 0 $'시작\n한 줄을 냄\n' "안녕" → $'v1\x1f짧게\x1f0\x1f한 줄을 냄\x1f안녕'
# 예: v2 h 1 "  빈 줄을 냄  " $'a\nb' → $'v2\x1fh\x1f1\x1f빈 줄을 냄\x1fa\x1eb'
# 예: v9 "" "?" "" "" → $'v9\x1f\x1f1\x1f\x1f'
# 예: v1 h 0 ok e "270000 312" → $'v1\x1fh\x1f0\x1fok\x1fe\x1f270000 312'
# 예: v1 h 0 ok e "" evidence.png → $'v1\x1fh\x1f0\x1fok\x1fe\x1f\x1fevidence.png'
scv_fanout_row() {
  local name="${1:-}" hint="${2:-}" rc="${3:-}" out="${4:-}" ev="${5:-}" cost="${6:-}" img="${7:-}" U=$'\x1f' R=$'\x1e' line t msg="" e="" n=0 tail=""
  [[ "$rc" =~ ^[0-9]+$ ]] || rc=1
  hint="${hint//$U/ }"; out="${out//$U/ }"; out="${out//$R/ }"; ev="${ev//$U/ }"; ev="${ev//$R/ }"
  cost="${cost//$U/ }"; cost="${cost//$R/ }"; img="${img//$U/ }"; img="${img//$R/ }"
  while IFS= read -r line; do
    t="${line#"${line%%[![:space:]]*}"}"; t="${t%"${t##*[![:space:]]}"}"
    [[ -n "$t" ]] && msg="$t"
  done <<< "$out"
  while IFS= read -r line && (( n < 20 )); do
    (( n > 0 )) && e+="$R"
    e+="$line"; n=$(( n + 1 ))
  done <<< "$ev"
  t="${cost#"${cost%%[![:space:]]*}"}"; cost="${t%"${t##*[![:space:]]}"}"
  if [[ -n "$img" ]]; then tail="$U$cost$U$img"; elif [[ -n "$cost" ]]; then tail="$U$cost"; fi
  printf '%s' "$name$U$hint$U$rc$U${msg:0:200}$U$e$tail"
}

# @pure
# 역할: 확인 결과 줄들에서 통과한 시안(pass — 종료 코드 0)이나 떨어진 시안(fail)의 줄만 고른다
# 종류: 고르기/fanout
# 예: pass $'v1\x1fa\x1f0\x1fok\x1fe\nv2\x1fb\x1f1\x1f빈 줄\x1f' → $'v1\x1fa\x1f0\x1fok\x1fe'
# 예: fail $'v1\x1fa\x1f0\x1fok\x1fe\nv2\x1fb\x1f1\x1f빈 줄\x1f' → $'v2\x1fb\x1f1\x1f빈 줄\x1f'
# 예: pass "" → ""
scv_fanout_filter() {
  local want="${1:-pass}" rows="${2:-}" U=$'\x1f' nl=$'\n' line name hint rc rest out="" got
  while IFS= read -r line; do
    IFS="$U" read -r name hint rc rest <<< "$line"
    [[ -n "$name" ]] || continue
    got=fail; [[ "$rc" == 0 ]] && got=pass
    [[ "$got" == "$want" ]] && out+="${out:+$nl}$line"
  done <<< "$rows"
  printf '%s' "$out"
}

# @pure
# 역할: 확인 결과 줄들과 고른 이름으로 시안마다 판정 줄을 낸다 — 고르기 전("")은 live · drop, 고른 뒤는 keep · kill · drop, none 은 아무것도 남기지 않음. 살아남지 못한 이름을 고르면 출력 없이 실패 1
# 종류: 판정/fanout
# 예: $'v1\x1fa\x1f0\x1fok\x1f\nv2\x1fb\x1f1\x1f빈 줄\x1f' "" → $'live\x1fv1\x1f확인 통과\x1fa\ndrop\x1fv2\x1f확인 실패 — 빈 줄\x1fb'
# 예: $'v1\x1fa\x1f0\x1fok\x1f\nv3\x1fc\x1f0\x1fok\x1f' v3 → $'kill\x1fv1\x1f고르지 않음\x1fa\nkeep\x1fv3\x1f고름\x1fc'
# 예: $'v1\x1fa\x1f0\x1fok\x1f' none → $'kill\x1fv1\x1f고르지 않음\x1fa'
# 예: $'v2\x1fb\x1f1\x1f빈 줄\x1f' v2 → [1]
scv_fanout_verdicts() {
  local rows="${1:-}" pick="${2:-}" U=$'\x1f' nl=$'\n' name hint rc msg ev out="" found=0 word why
  while IFS="$U" read -r name hint rc msg ev; do
    [[ -n "$name" ]] || continue
    if [[ "$rc" != 0 ]]; then word=drop; why="확인 실패 — ${msg:-종료 코드 $rc}"
    elif [[ -z "$pick" ]]; then word=live; why="확인 통과"
    elif [[ "$name" == "$pick" ]]; then word=keep; why="고름"; found=1
    else word=kill; why="고르지 않음"; fi
    out+="${out:+$nl}$word$U$name$U$why$U$hint"
  done <<< "$rows"
  [[ -z "$pick" || "$pick" == none || $found -eq 1 ]] || return 1
  printf '%s' "$out"
}

# @pure
# 역할: 판정 줄들을 사람과 호스트가 읽는 줄로 바꾼다 — "LIVE|KEEP|KILL: 이름 — 까닭 (접근 한 줄)", 확인에서 떨어진 시안도 KILL
# 종류: 조립/fanout
# 예: $'kill\x1fv1\x1f고르지 않음\x1fa\ndrop\x1fv2\x1f확인 실패 — 빈 줄\x1fb\nkeep\x1fv3\x1f고름\x1f' → $'KILL: v1 — 고르지 않음 (a)\nKILL: v2 — 확인 실패 — 빈 줄 (b)\nKEEP: v3 — 고름'
# 예: $'live\x1fv1\x1f확인 통과\x1fa' → "LIVE: v1 — 확인 통과 (a)"
# 예: "" → ""
scv_fanout_lines() {
  local v="${1:-}" U=$'\x1f' nl=$'\n' word name why hint out="" tag
  while IFS="$U" read -r word name why hint; do
    case "$word" in live) tag=LIVE ;; keep) tag=KEEP ;; kill|drop) tag=KILL ;; *) continue ;; esac
    out+="${out:+$nl}$tag: $name — $why${hint:+ ($hint)}"
  done <<< "$v"
  printf '%s' "$out"
}

# @pure
# 역할: 판정 줄들에서 버린 시안(kill · drop)을 결정 기록의 '버린 대안' 한 줄로 잇는다 — "이름(접근) — 까닭; …"
# 종류: 조립/fanout
# 예: $'kill\x1fv1\x1f고르지 않음\x1fa\ndrop\x1fv2\x1f확인 실패 — 빈 줄\x1fb\nkeep\x1fv3\x1f고름\x1fc' → "v1(a) — 고르지 않음; v2(b) — 확인 실패 — 빈 줄"
# 예: $'keep\x1fv1\x1f고름\x1fa' → ""
scv_fanout_discarded() {
  local v="${1:-}" U=$'\x1f' word name why hint out=""
  while IFS="$U" read -r word name why hint; do
    [[ "$word" == kill || "$word" == drop ]] || continue
    out+="${out:+; }$name${hint:+($hint)} — $why"
  done <<< "$v"
  printf '%s' "$out"
}

# @pure
# 역할: 계획 제목 · 판정 줄들 · 사람이 적은 까닭으로 결정 기록의 제목 · 판정 · 근거 세 줄을 만든다 — 고른 시안이 있으면 adopted, 없으면 not-needed
# 종류: 조립/fanout
# 예: "인사말" $'kill\x1fv1\x1f고르지 않음\x1fa\ndrop\x1fv2\x1f확인 실패 — 빈 줄\x1fb\nkeep\x1fv3\x1f고름\x1fc' "" → $'인사말 — 시안 v3 고름\nadopted\n시안 3개를 나란히 만들어 계획의 확인으로 걸렀다(통과 2 · 탈락 1). 사람이 고른 시안: v3(c).'
# 예: "인사말" $'kill\x1fv1\x1f고르지 않음\x1f' "길다" → $'인사말 — 고른 시안 없음\nnot-needed\n시안 1개를 나란히 만들어 계획의 확인으로 걸렀다(통과 1 · 탈락 0). 사람이 고른 시안: 없음. 까닭: 길다'
scv_fanout_decision() {
  local title="${1:-}" v="${2:-}" say="${3:-}" U=$'\x1f' word name why hint total=0 failed=0 kept="" khint="" text
  while IFS="$U" read -r word name why hint; do
    [[ -n "$name" ]] || continue
    total=$(( total + 1 ))
    [[ "$word" == drop ]] && failed=$(( failed + 1 ))
    [[ "$word" == keep ]] && { kept="$name"; khint="$hint"; }
  done <<< "$v"
  text="시안 ${total}개를 나란히 만들어 계획의 확인으로 걸렀다(통과 $(( total - failed )) · 탈락 $failed). 사람이 고른 시안: "
  if [[ -n "$kept" ]]; then
    printf '%s\n%s\n%s' "$title — 시안 $kept 고름" adopted "$text$kept${khint:+($khint)}.${say:+ 까닭: $say}"
  else
    printf '%s\n%s\n%s' "$title — 고른 시안 없음" not-needed "${text}없음.${say:+ 까닭: $say}"
  fi
}

# @pure
# 역할: 제목 · 확인을 통과한 시안의 줄들 · 만든 시안 수로 한 화면(HTML 글 하나, 휴대폰 너비 · 밝은 화면 · 어두운 화면)을 만든다 — 시안마다 접근 · 확인 결과 · 든 값(있을 때만) · 증거(글 · 그림), 떨어진 시안은 수만 적는다
# 종류: 조립/fanout
# <제목> <확인 결과 줄들> <만든 시안 수> → HTML 글. 종료 코드가 0 이 아닌 줄은 넘겨도 그리지 않는다. 만든 시안이 없으면(0) 빈 값. 같은 입력이면 바이트까지 같은 글.
# 든 값 칸은 scv_variants_cost_text 가 읽을 수 있을 때만 적는다(지어내지 않는다). 증거 그림 칸이 data:image/ 주소면 그림으로, big:<KB> 면 너무 커서 싣지 않았다는 글 한 줄로 그린다.
# 예: "t" "" 0 → ""
scv_fanout_board() {
  local title="${1:-}" rows="${2:-}" total="${3:-0}" U=$'\x1f' R=$'\x1e' nl=$'\n' L=$'\x3c' G=$'\x3e'
  local name hint rc msg ev cost img cards="" live=0 gone sum foot="" ctext
  [[ "$total" =~ ^[1-9][0-9]*$ ]] || return 0
  while IFS="$U" read -r name hint rc msg ev cost img; do
    [[ -n "$name" && "$rc" == 0 ]] || continue
    live=$(( live + 1 ))
    cards+="${L}article class=\"card\"${G}${L}h2${G}$(scv_html_escape "$name")${L}/h2${G}"
    cards+="${L}p class=\"hint\"${G}$(scv_html_escape "${hint:-접근을 적지 않음}")${L}/p${G}"
    cards+="${L}p class=\"ok\"${G}확인 통과${msg:+ — $(scv_html_escape "$msg")}${L}/p${G}"
    ctext="$(scv_variants_cost_text "$cost")"
    [[ -n "$ctext" ]] && cards+="${L}p class=\"cost\"${G}$(scv_html_escape "$ctext")${L}/p${G}"
    cards+="${L}p class=\"lab\"${G}증거${L}/p${G}${L}pre${G}$(scv_html_escape "${ev:-(증거 없음)}")${L}/pre${G}"
    case "$img" in
      data:image/*) cards+="${L}img src=\"$img\" alt=\"증거 그림\"${G}" ;;
      big:*) cards+="${L}p class=\"lab\"${G}증거 그림이 너무 크다(${img#big:} KB) — 화면에 싣지 않았다${L}/p${G}" ;;
    esac
    cards+="${L}/article${G}$nl"
  done <<< "$rows"
  cards="${cards//$R/$nl}"
  gone=$(( total - live )); (( gone < 0 )) && gone=0
  if (( live == 0 )); then sum="살아남은 시안이 없다 — 시안 ${total}개가 모두 확인에서 떨어졌다."
  elif (( gone == 0 )); then sum="시안 ${live}개가 모두 계획의 확인을 통과했다."
  else sum="시안 ${total}개 가운데 ${gone}개가 확인에서 떨어졌다. 살아남은 ${live}개를 보인다."; fi
  (( live > 0 )) && foot="${L}p class=\"foot\"${G}하나를 고르면 나머지는 버리고, 버린 까닭을 결정 기록에 남긴다.${L}/p${G}$nl"
  printf '%s\n' "${L}!doctype html${G}"
  printf '%s\n' "${L}html lang=\"ko\"${G}${L}head${G}${L}meta charset=\"utf-8\"${G}${L}meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"${G}"
  printf '%s\n' "${L}title${G}시안 고르기 — $(scv_html_escape "$title")${L}/title${G}" "${L}style${G}"
  printf '%s\n' ':root{color-scheme:light dark;--bg:#fcfcfb;--fg:#0b0b0b;--sub:#52514e;--card:#fff;--line:#e3e2de;--ok:#1a7f37;--code:#f3f2ee}'
  printf '%s\n' '@media (prefers-color-scheme:dark){:root{--bg:#141413;--fg:#f2f1ed;--sub:#a8a7a2;--card:#1e1e1c;--line:#34332f;--ok:#56d364;--code:#262623}}'
  printf '%s\n' '*{box-sizing:border-box}'
  printf '%s\n' 'body{margin:0;padding:24px 16px;background:var(--bg);color:var(--fg);font:16px/1.6 -apple-system,"Apple SD Gothic Neo","Noto Sans KR",system-ui,sans-serif}'
  printf '%s\n' 'main{max-width:760px;margin:0 auto}' 'h1{font-size:20px;line-height:1.35;margin:0 0 6px}'
  printf '%s\n' '.sum,.foot{color:var(--sub);margin:0 0 20px}' '.foot{font-size:14px;margin:20px 0 0}'
  printf '%s\n' '.cards{display:grid;gap:12px;grid-template-columns:repeat(auto-fit,minmax(260px,1fr))}'
  printf '%s\n' '.card{background:var(--card);border:1px solid var(--line);border-radius:12px;padding:16px;min-width:0}'
  printf '%s\n' '.card h2{font-size:18px;margin:0}' '.hint{color:var(--sub);margin:0 0 12px}'
  printf '%s\n' '.ok{color:var(--ok);font-weight:600;margin:0 0 10px}' '.lab{font-size:13px;color:var(--sub);margin:0 0 4px}'
  printf '%s\n' '.cost{color:var(--sub);font-size:14px;margin:0 0 10px}' '.card img{display:block;max-width:100%;height:auto;margin-top:10px;border:1px solid var(--line);border-radius:8px}'
  printf '%s\n' 'pre{margin:0;padding:10px 12px;background:var(--code);border-radius:8px;white-space:pre-wrap;word-break:break-word;font:14px/1.5 ui-monospace,Menlo,monospace}'
  printf '%s\n' "${L}/style${G}${L}/head${G}${L}body${G}${L}main${G}"
  printf '%s\n' "${L}h1${G}$(scv_html_escape "$title")${L}/h1${G}" "${L}p class=\"sum\"${G}$sum${L}/p${G}"
  (( live > 0 )) && printf '%s\n%s%s\n%s' "${L}section class=\"cards\"${G}" "$cards" "${L}/section${G}" "$foot"
  printf '%s\n' "${L}/main${G}${L}/body${G}${L}/html${G}"
}

# @pure
# 역할: 설정 두 값(SCV_VARIANTS · SCV_VARIANT_COUNT)에서 스위치와 시안 수를 읽는다 — 켜짐이면 "on N", 그 밖(없음 · off · 틀린 글자)은 "off". 시안 수가 숫자가 아니거나 2보다 작으면 3, 10보다 크면 10
# 종류: 판정/variants
# 예: on "" → "on 3"
# 예: on 5 → "on 5"
# 예: off 5 → "off"
# 예: "" "" → "off"
# 예: on abc → "on 3"
# 예: on 0 → "on 3"
# 예: on 1 → "on 3"
# 예: on 99 → "on 10"
# 예: ' "ON" ' ' "4" ' → "on 4"
# 따옴표 · 빈칸은 지우고 읽는다. off 일 때도 시안 수는 읽을 수 있다 — scv_variants_setting on <시안 수> 로 되묻는다(variants.sh).
scv_variants_setting() {
  local sw="${1:-}" n="${2:-}"
  sw="${sw//\"/}"; sw="${sw//[[:space:]]/}"; n="${n//\"/}"; n="${n//[[:space:]]/}"
  case "$sw" in on|ON|On|oN) ;; *) printf 'off'; return 0 ;; esac
  if [[ "$n" =~ ^[0-9]{1,4}$ ]]; then n=$(( 10#$n )); else n=3; fi
  (( n >= 2 )) || n=3
  (( n > 10 )) && n=10
  printf 'on %s' "$n"
}

# @pure
# 역할: 이 계획을 몇 시안으로 만들지 정한다 — 계획 머리의 variants(1 이상의 숫자, 뒤의 주석은 무시, 10 으로 자름)가 있으면 그 값, 아니면 설정이 켜져 있을 때 설정의 시안 수, 아니면 1(한 시안)
# 종류: 판정/variants
# 예: "" off → "1"
# 예: "" "on 3" → "3"
# 예: 4 off → "4"
# 예: 1 "on 3" → "1"
# 예: 2 "on 5" → "2"
# 예: 셋 "on 3" → "3"
# 예: 99 off → "10"
# 예: 0 "on 3" → "3"
# 예: "3 # 시안 셋" off → "3"
# 설정 인자는 scv_variants_setting 의 출력("on N" 또는 "off") 그대로다.
scv_variants_effective() {
  local plan="${1:-}" set="${2:-off}" v
  if [[ "$plan" =~ ^([0-9]{1,4})([[:space:]]+#.*)?$ ]]; then
    v=$(( 10#${BASH_REMATCH[1]} ))
    if (( v >= 1 )); then (( v > 10 )) && v=10; printf '%s' "$v"; return 0; fi
  fi
  if [[ "$set" =~ ^on[[:space:]]+([0-9]{1,2})$ ]]; then printf '%s' "$(( 10#${BASH_REMATCH[1]} ))"; else printf '1'; fi
}

# @pure
# 역할: 시안 수에서 든 값을 알리는 한 줄을 만든다 — 한 시안의 몇 배가 드는지. 언어가 korean(또는 ko)이면 한국어, 그 밖은 영어. 시안 수가 2보다 작거나 숫자가 아니면 빈 값
# 종류: 조립/variants
# 예: 3 korean → "시안 3개 · 토큰 약 3배"
# 예: 10 ko → "시안 10개 · 토큰 약 10배"
# 예: 2 english → "2 variants · about 2× the tokens"
# 예: 4 "" → "4 variants · about 4× the tokens"
# 예: 1 korean → ""
# 예: x korean → ""
scv_variants_cost_line() {
  local n="${1:-}" lang="${2:-}"
  [[ "$n" =~ ^[0-9]{1,2}$ ]] || return 0
  n=$(( 10#$n ))
  (( n >= 2 )) || return 0
  case "$lang" in
    korean|Korean|ko) printf '시안 %s개 · 토큰 약 %s배' "$n" "$n" ;;
    *) printf '%s variants · about %s× the tokens' "$n" "$n" ;;
  esac
}

# @pure
# 역할: 호스트가 시안 폴더에 남긴 든 값 한 줄(cost.txt: 처음 두 숫자 = 토큰 수 · 초)을 화면에 적을 글로 바꾼다 — 읽을 수 없으면(숫자가 둘이 아님) 빈 값, 지어내지 않는다
# 종류: 조립/variants
# 예: "270000 312" → "든 토큰 270,000 · 시간 5분 12초"
# 예: "tokens=910 seconds=45" → "든 토큰 910 · 시간 45초"
# 예: "270,000 토큰 · 3600초" → "든 토큰 270,000 · 시간 1시간 0분"
# 예: "5000" → ""
# 예: "많이 들었다" → ""
# 예: "" → ""
# 숫자 안의 쉼표는 지우고 소수점 아래는 버린다. 셋째 숫자부터는 읽지 않는다.
scv_variants_cost_text() {
  local rest="${1:-}" nums=() k tok sec ss mm hh t="" i len
  while [[ "$rest" =~ ([0-9][0-9,]*)(\.[0-9]+)?(.*)$ ]] && (( ${#nums[@]} < 2 )); do
    k="${BASH_REMATCH[1]//,/}"; rest="${BASH_REMATCH[3]}"
    [[ "$k" =~ ^[0-9]{1,12}$ ]] || return 0
    nums+=( "$(( 10#$k ))" )
  done
  (( ${#nums[@]} == 2 )) || return 0
  tok="${nums[0]}"; sec="${nums[1]}"
  len=${#tok}
  for (( i = 0; i < len; i++ )); do
    t+="${tok:i:1}"
    [[ $(( (len - i - 1) % 3 )) -eq 0 && $i -ne $(( len - 1 )) ]] && t+=","
  done
  if (( sec < 60 )); then ss="${sec}초"
  elif (( sec < 3600 )); then mm=$(( sec / 60 )); ss="${mm}분 $(( sec % 60 ))초"
  else hh=$(( sec / 3600 )); mm=$(( (sec % 3600) / 60 )); ss="${hh}시간 ${mm}분"; fi
  printf '든 토큰 %s · 시간 %s' "$t" "$ss"
}
