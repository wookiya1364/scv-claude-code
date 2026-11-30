#!/usr/bin/env bash
# lib/install.sh — 첫 설치(/scv:install)의 순수부 (계획 20261130-wookiya1364-help-rewrite-only 5단계).
#
# 첫 설치는 네 가지를 한 번에 끝낸다: 수화(scv/ 아래 흐름 파일) · 설정 파일 · 언어 · 필요한 도구 점검.
# 여기 함수들은 받은 값만 본다 — 프로젝트를 읽고 쓰는 일은 scripts/install.sh 한 곳이 한다.
#   진단 읽기(입구) → scv_install_steps → 설치 단계 실행(출구) → scv_install_report
# 글 안에 꺾쇠를 쓰지 않는다: 순수성 검사가 꺾쇠를 파일 읽기 · 쓰기와 가르지 못한다.

declare -F scv_lower >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/text.sh"

# @pure
# 역할: 사용자가 고른 언어 글을 설정에 적을 값으로 다듬는다 — 앞뒤 빈칸을 떼고 영문은 소문자로, 세 언어의 다른 이름은 한 이름으로, 설정에 못 적을 글은 빈 값
# 종류: 다듬기/install
# 예: "Korean" → "korean"
# 예: " 한국어 (Korean) " → "korean"
# 예: "日本語" → "japanese"
# 예: "EN" → "english"
# 예: "Spanish" → "spanish"
# 예: "" → ""
# 예: $'a\nb' → ""
# 예: 'x"y' → ""
# 예: "a=b" → ""
# 예: '<language>' → ""
# 못 적을 글: 줄바꿈 · 탭 · 따옴표 · 역빗금 · 등호 · 달러 · 백틱 · 꺾쇠(채우지 않은 자리 표시)가 든 글, 40자를 넘는 글.
scv_install_lang() {
  local s="${1:-}" lt=$'\x3c' gt=$'\x3e'
  s="${s#"${s%%[![:space:]]*}"}"; s="${s%"${s##*[![:space:]]}"}"
  [[ -n "$s" ]] || return 0
  case "$s" in
    *$'\n'*|*$'\r'*|*$'\t'*|*\"*|*\'*|*\\*|*=*|*\$*|*\`*|*"$lt"*|*"$gt"*) return 0 ;;
  esac
  s="$(scv_lower "$s")"
  case "$s" in
    english|en|"english (english)") printf 'english' ;;
    korean|ko|kr|한국어|"한국어 (korean)") printf 'korean' ;;
    japanese|ja|jp|日本語|"日本語 (japanese)") printf 'japanese' ;;
    *) if (( ${#s} <= 40 )); then printf '%s' "$s"; fi ;;
  esac
  return 0
}

# @pure
# 역할: 첫 설치의 진단(수화 여부 · 지금 언어 · 설정 파일 · 없는 도구 · 고른 언어)을 차례대로 할 일 줄들로 바꾼다 — 할 일이 없으면 빈 값
# 종류: 고르기/install
# 예: no "" no "" korean → $'hydrate\nsettings\nlang\tkorean'
# 예: no "" no "gh ffmpeg" "" → $'hydrate\nsettings\nlang-ask\ntools\tgh ffmpeg'
# 예: yes korean yes "" "" → ""
# 예: yes korean yes "" japanese → ""
# 예: yes "" yes "jq" english → $'lang\tenglish\ntools\tjq'
# 예: no english yes "" "" → "hydrate"
# 예: conflict "" yes "" korean → $'hydrate-blocked\nlang\tkorean'
# 예: "" "" "" "" "" → $'hydrate\nsettings\nlang-ask'
# 수화 여부: yes · no · conflict(상태 파일이 어긋나 SCV 가 고르지 않는 때) — 그 밖의 값은 no 로 읽는다. 설정 파일: yes 가 아니면 없음.
# 줄 모양: 할 일 이름, 덧붙일 값이 있으면 탭 뒤에. 이미 정해진 언어는 고른 언어가 달라도 바꾸지 않는다(사용자가 정한 값이다).
# lang-ask 는 언어가 없는데 고른 값도 없는 때다 — 사용자에게 한 번 물어 다시 돌려야 한다.
scv_install_steps() {
  local hydrated="${1:-}" lang_now="${2:-}" settings="${3:-}" missing="${4:-}" lang_want="${5:-}" out=""
  case "$hydrated" in
    yes) : ;;
    conflict) out+=$'hydrate-blocked\n' ;;
    *) out+=$'hydrate\n' ;;
  esac
  [[ "$settings" == "yes" ]] || out+=$'settings\n'
  if [[ -z "$lang_now" ]]; then
    if [[ -n "$lang_want" ]]; then out+="lang"$'\t'"$lang_want"$'\n'; else out+=$'lang-ask\n'; fi
  fi
  [[ -z "$missing" ]] || out+="tools"$'\t'"$missing"$'\n'
  printf '%s' "${out%$'\n'}"
}

# @pure
# 역할: 단계별 결과 줄들(단계 · 결과 · 덧붙일 말을 탭으로 나눔)을 끝 보고 글로 만든다 — 첫 줄이 전체 판정(done · already · incomplete · failed)
# 종류: 조립/install
# 예: $'hydrate\talready\nsettings\talready\nlang\talready\tkorean\ntools\tok' → $'INSTALL: already — everything was already set up, nothing changed\n  hydrate   already\n  settings  already\n  lang      already   korean\n  tools     ok'
# 예: $'hydrate\tdone\nsettings\tdone\nlang\tdone\tkorean\ntools\tmissing\tgh ffmpeg' → $'INSTALL: done — first-time setup finished\n  hydrate   done      SCV workflow files added under scv/ (files already there were kept)\n  settings  done      scv/scv_settings.json created with every key at its default\n  lang      done      korean\n  tools     missing   gh ffmpeg — /scv:install-deps shows the install commands'
# 예: $'hydrate\tdone\nsettings\talready\nlang\tneed\ntools\tok' → $'INSTALL: incomplete — the language is not set yet\n  hydrate   done      SCV workflow files added under scv/ (files already there were kept)\n  settings  already\n  lang      need      not set — ask the user once, then run again with --lang LANGUAGE\n  tools     ok'
# 예: $'hydrate\tfailed\tno write access\nsettings\talready\nlang\tkept\tenglish\ntools\tok' → $'INSTALL: failed — a step could not finish\n  hydrate   failed    no write access\n  settings  already\n  lang      kept      english — already set, not changed (change it with scripts/settings-set.sh SCV_LANG=LANGUAGE)\n  tools     ok'
# 예: "" → "INSTALL: already — everything was already set up, nothing changed"
# 결과 이름: done(이번에 함) · already(되어 있었음) · kept(정해진 값을 지킴) · need(사용자 답이 필요) · blocked · failed · ok · missing(도구).
# 전체 판정: failed · blocked 가 하나라도 있으면 failed, 아니고 need 가 있으면 incomplete, 아니고 done 이 있으면 done, 그 밖은 already.
# 없는 도구는 판정을 바꾸지 않는다 — 설치는 사용자의 기기를 바꾸는 일이라 다른 명령(install-deps)이 사용자에게 묻고 한다.
scv_install_report() {
  local rows="${1:-}" line step res detail note body="" bad=0 need=0 did=0 head
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    step="${line%%$'\t'*}"; res=""; detail=""
    if [[ "$line" == *$'\t'* ]]; then
      res="${line#*$'\t'}"
      if [[ "$res" == *$'\t'* ]]; then detail="${res#*$'\t'}"; res="${res%%$'\t'*}"; fi
    fi
    note="$detail"
    case "$step:$res" in
      hydrate:done) did=1; note="SCV workflow files added under scv/ (files already there were kept)" ;;
      hydrate:blocked) bad=1; note="state files disagree — reconcile them first; nothing was written${detail:+ ($detail)}" ;;
      settings:done) did=1; note="scv/scv_settings.json created with every key at its default" ;;
      lang:done) did=1 ;;
      lang:need) need=1; note="not set — ask the user once, then run again with --lang LANGUAGE" ;;
      lang:kept) note="$detail — already set, not changed (change it with scripts/settings-set.sh SCV_LANG=LANGUAGE)" ;;
      tools:missing) note="$detail — /scv:install-deps shows the install commands" ;;
      *:failed) bad=1 ;;
      *:done) did=1 ;;
    esac
    if [[ -n "$note" ]]; then body+="$(printf '  %-9s %-9s %s' "$step" "$res" "$note")"$'\n'
    else body+="$(printf '  %-9s %s' "$step" "$res")"$'\n'; fi
  done <<< "$rows"
  if [[ $bad -eq 1 ]]; then head="INSTALL: failed — a step could not finish"
  elif [[ $need -eq 1 ]]; then head="INSTALL: incomplete — the language is not set yet"
  elif [[ $did -eq 1 ]]; then head="INSTALL: done — first-time setup finished"
  else head="INSTALL: already — everything was already set up, nothing changed"; fi
  body="${body%$'\n'}"
  printf '%s' "$head${body:+$'\n'$body}"
}

# @pure
# 역할: 수화되지 않은 프로젝트의 진단에 실을 한 줄을 만든다 — 첫 설치 명령을 가리킨다. 수화됐거나 알 수 없으면 빈 값
# 종류: 조립/install
# 예: 0 → "  This directory is not hydrated yet — run /scv:install once (workflow files, settings, language, tool check)."
# 예: no "x:install" → "  This directory is not hydrated yet — run x:install once (workflow files, settings, language, tool check)."
# 예: 1 → ""
# 예: yes → ""
# 예: "" → ""
# 첫 인자: 수화 여부(0 · no = 안 됨, 그 밖 = 됨 · 모름). 둘째 인자: 이 호스트에서 그 명령을 부르는 이름(없으면 /scv:install).
# 진단의 다른 줄처럼 두 칸 들여 쓴다. 한 줄만 낸다 — 일부러 수화하지 않은 프로젝트의 진단이 길어지지 않게.
scv_first_run_line() {
  local hydrated="${1:-}" ref="${2:-/scv:install}"
  case "$hydrated" in
    0|no) printf '  This directory is not hydrated yet — run %s once (workflow files, settings, language, tool check).' "$ref" ;;
  esac
  return 0
}
