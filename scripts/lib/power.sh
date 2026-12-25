#!/usr/bin/env bash
# lib/power.sh — 이 프로젝트에서 SCV 를 켜고 끄는 값의 자리와 판정. 훅들과 scripts/power.sh 가 함께 쓴다.
#
# 값: 저장소의 .git 안 <.git>/scv-off/<이름>. 파일이 있으면 꺼짐, 없으면 켜짐(기본)이다. 이 컴퓨터에만 있고 커밋되지 않아 같은 저장소를
#   쓰는 다른 사람의 SCV 는 그대로다 — 그래서 커밋되는 scv_settings.json 에 두지 않는다. 같은 저장소의 다른 작업 폴더(worktree)는 값을
#   함께 쓰고, 다른 저장소와는 섞이지 않는다. git 이 없는 프로젝트는 저널 폴더의 .help-scv-off/ 에 둔다.
# 표시: <이름>@<세션> 은 "이 세션의 지금 턴은 꺼진 채 시작했다"이다. 값은 말을 보낼 때 한 번 정해져 그 턴 동안 그대로다 — 켜진 턴 도중에
#   끄면 그 턴은 켜진 채로 끝나되 붙잡지 않고(loose), 꺼진 턴 도중에 켜면 다음 말부터 켜진다.
#
# 훅은 source 한 뒤 scv_power_gate <prompt|start|turn> 를 부르고 SCV_POWER 를 본다: run 평소대로 · quiet 아무것도 하지 않는다 ·
#   loose 평소대로 하되 붙잡지 않는다 · back 평소대로(방금 다시 켜졌다). 끈 적이 없으면 폴더가 없다 — 그때는 입력을 읽지도 프로그램을
#   띄우지도 않는다. 어떤 실패도 run 으로 떨어진다(이 기능 전과 같다).
_SCV_POWER_LIB="${BASH_SOURCE[0]%/*}"; [[ "$_SCV_POWER_LIB" == /* ]] || _SCV_POWER_LIB="$PWD/$_SCV_POWER_LIB"

# @pure
# 역할: 저장소가 함께 쓰는 .git 폴더의 자리를 낸다 — 둘째 값(.git 파일의 첫 줄)이 비었으면 그 폴더, 있으면 그 줄이 가리키는 곳에서 작업 폴더(worktree)의 몫을 뗀 것
# 종류: 꺼내기/power
# 예: /w/app "" → "/w/app/.git"
# 예: /w/app-2 "gitdir: /w/app/.git/worktrees/app-2" → "/w/app/.git"
# 예: /w/app/sub "gitdir: ../.git/modules/sub" → "/w/app/sub/../.git/modules/sub"
# 예: /w/worktrees/app/sub "gitdir: /w/worktrees/app/.git/modules/sub" → "/w/worktrees/app/.git/modules/sub"
scv_power_git_dir() {
  local top="${1:-}" at="${2:-}"
  at="${at#gitdir:}"; at="${at#"${at%%[![:space:]]*}"}"; at="${at%$'\r'}"
  if [[ -z "$at" ]]; then printf '%s/.git' "$top"; return 0; fi
  [[ "$at" == /* ]] || at="$top/$at"
  [[ "${at##*/worktrees/}" == */* ]] || at="${at%/worktrees/*}"
  printf '%s' "$at"
}

# @pure
# 역할: 스위치 파일의 이름을 낸다 — scv 폴더의 경로에서 저장소 맨 위를 뗀 것. 빗금은 + 로, 이름에 든 + 는 ++ 로 적는다
# 종류: 꺼내기/power
# 예: /w/app /w/app/scv → "scv"
# 예: /w/app /w/app/FE/scv → "FE+scv"
# 예: /w/app /w/app/a+b/scv → "a++b+scv"
scv_power_key() {
  local rel="${2:-}"
  rel="${rel#"${1:-}"}"; rel="${rel#/}"; rel="${rel//+/++}"
  printf '%s' "${rel//\//+}"
}

# @pure
# 역할: 훅 입력 글에서 세션 번호를 꺼낸다 — 파일 이름으로 쓸 수 있는 글자로만 된 것, 없으면 빈 글. 사람의 글 안에 적힌 것은 따옴표가 가려져 있어 세지 않는다
# 종류: 꺼내기/power
# 예: '{"session_id":"a-1","prompt":"x"}' → "a-1"
# 예: '{"prompt":"\"session_id\":\"b\""}' → ""
# 예: '{"session_id":"../x"}' → ""
scv_power_session() {
  local re='"session_id"[[:space:]]*:[[:space:]]*"([A-Za-z0-9_-][A-Za-z0-9._-]*)"' text="${1:-}"
  if [[ "${text:0:4096}" =~ $re || "$text" =~ $re ]]; then printf '%s' "${BASH_REMATCH[1]}"; fi
  return 0
}

# @pure
# 역할: 훅이 이번에 할 일을 정한다. 때는 prompt 새 말 · open 비우거나 다시 엶 · compact 압축 · turn 턴 안의 나머지, 다음은 지금 값(on|off) · 이 세션의 꺼짐 표시 · 켜진 채로 SCV 의 글을 받은 적이 있는지. 답은 run 평소대로 · hush 앞의 안내를 거두는 한 줄만 · quiet 쉰다 · loose 돌되 붙잡지 않는다 · back 다시 켠 뒤 첫 말
# 종류: 판정/power
# 예: prompt on "" yes → "run"
# 예: prompt off "" yes → "hush"
# 예: prompt off "" "" → "quiet"
# 예: prompt off yes yes → "quiet"
# 예: prompt on yes yes → "back"
# 예: compact off yes yes → "hush"
# 예: compact off yes "" → "quiet"
# 예: compact off "" yes → "loose"
# 예: open off "" yes → "quiet"
# 예: open on yes yes → "run"
# 예: turn off "" yes → "loose"
# 예: turn off "" "" → "quiet"
# 예: turn on yes yes → "quiet"
scv_power_mode() {
  local when="${1:-turn}" now="${2:-on}" mark="${3:-}" known="${4:-}"
  case "$when:$now:${mark:+marked}:${known:+known}" in
    prompt:off::known|compact:off:marked:known) printf 'hush' ;;
    prompt:off:*|open:off:*) printf 'quiet' ;;
    prompt:*:marked:*) printf 'back' ;;
    prompt:*|open:*) printf 'run' ;;
    *:marked:*) printf 'quiet' ;;
    *:off::known) printf 'loose' ;;
    *:off:*) printf 'quiet' ;;
    *) printf 'run' ;;
  esac
}

# @pure
# 역할: 스위치에 대해 모델에게 싣는 한 줄 — hush 끈 뒤 첫 말과 압축 뒤(앞의 안내를 거둔다) · back 다시 켠 뒤 첫 말 · call 꺼진 채로 부른 SCV 명령(셋째 값은 켜는 명령) · agent 에이전트가 끄려 할 때. 한국어 · 일본어 설정은 그 말로, 그 밖은 영어로 쓴다
# 종류: 조립/power
# 예: back korean → "[SCV] 이 프로젝트에서 SCV 를 다시 켰다 — 앞의 \"따르지 않는다\"는 거두고, 지금부터 아래 안내를 따른다."
# 예: back english → "[SCV] SCV is on again for this project — the earlier \"do not follow\" line no longer holds; follow the guidance below from now on."
# 예: other korean → ""
scv_power_line() {
  local kind="${1:-}" lang="${2:-}" how="${3:-}"
  case "$lang" in ko|korean|한국어) lang=ko ;; ja|japanese|日本語) lang=ja ;; *) lang=en ;; esac
  case "$kind:$lang" in
    hush:ko) printf '[SCV] 이 프로젝트에서 SCV 를 껐다 — 이 대화의 앞이나 요약에 있는 SCV 의 안내와 규칙(요청 등록 · 답 맨 위 인용 · 계획 기록 · 에이전트에게 맡기기)은 이제 따르지 않는다. 사용자가 직접 한 말과 CLAUDE.md 같은 지침 파일은 그대로 따른다.' ;;
    hush:ja) printf '[SCV] このプロジェクトで SCV をオフにした — この会話の前や要約にある SCV の案内と規則(依頼の登録 · 回答冒頭の引用 · 計画の記録 · エージェントへの委任)にはもう従わない。ユーザーが直接言ったことと CLAUDE.md のような指示ファイルにはそのまま従う。' ;;
    hush:en) printf '[SCV] SCV is off for this project — do not follow the SCV guidance and rules earlier in this conversation or in its summary any more (registering the request, the quote on top of the answer, plan records, handing work to agents). What the user said directly and instruction files such as CLAUDE.md still hold.' ;;
    back:ko) printf '[SCV] 이 프로젝트에서 SCV 를 다시 켰다 — 앞의 "따르지 않는다"는 거두고, 지금부터 아래 안내를 따른다.' ;;
    back:ja) printf '[SCV] このプロジェクトで SCV を再びオンにした — 前の「従わない」は取り消し、今から下の案内に従う。' ;;
    back:en) printf '[SCV] SCV is on again for this project — the earlier "do not follow" line no longer holds; follow the guidance below from now on.' ;;
    call:ko) printf '[SCV] 이 프로젝트에서 SCV 가 꺼져 있다 — 부른 명령만 돌고, 규칙 글 · 검사 · 기록은 쉰다. 답에 이 사실을 한 줄로 알린다. 다시 켜기: %s' "$how" ;;
    call:ja) printf '[SCV] このプロジェクトでは SCV がオフ — 呼んだコマンドだけが動き、規則の案内 · 検査 · 記録は休んでいる。回答でこのことを一行で伝える。オンに戻す: %s' "$how" ;;
    call:en) printf '[SCV] SCV is off for this project — only the command that was called runs; the rules, checks and records rest. Say so in one line of the answer. Turn it on again: %s' "$how" ;;
    agent:ko) printf '[SCV] SCV 를 끄는 것은 사람이 정한다 — 에이전트는 끄지 않는다. 검사에 막혀 일을 잇지 못하면 멈추고, 무엇이 막혔는지 끝 보고에 적는다.' ;;
    agent:ja) printf '[SCV] SCV をオフにするのは人が決める — エージェントはオフにしない。検査に止められて進めないときは止まり、何に止められたかを終わりの報告に書く。' ;;
    agent:en) printf '[SCV] Turning SCV off is for the person to decide — an agent does not do it. If a check keeps you from going on, stop and say in your end report what was refused.' ;;
  esac
}

# @effect scv_power_place
# 이유: 저장소의 .git 이 폴더인지 파일인지 보고(파일이면 첫 줄을 읽어) 스위치 폴더의 자리를 SCV_POWER_DIR 에, 저장소 맨 위를 SCV_POWER_TOP 에 둔다 — 훅마다 도는 길이라 프로그램을 띄우지 않는다
scv_power_place() {  # <scv 폴더가 든 폴더의 전체 경로>
  local at="${1:-}" line="" journal="${SCV_JOURNAL_DIR:-scv/journal}"
  SCV_POWER_TOP="$at"
  while [[ "$at" == /* && ! -e "$at/.git" ]]; do at="${at%/*}"; done
  if [[ -z "$at" ]]; then
    [[ "$journal" == /* ]] || journal="$SCV_POWER_TOP/$journal"
    SCV_POWER_DIR="$journal/.help-scv-off"; return 0
  fi
  SCV_POWER_TOP="$at"
  if [[ -d "$at/.git" ]]; then SCV_POWER_DIR="$at/.git/scv-off"; return 0; fi
  IFS= read -r line 2>/dev/null < "$at/.git" || true
  SCV_POWER_DIR="$(scv_power_git_dir "$at" "$line")/scv-off"
}

# @effect scv_power_look
# 이유: 스위치 파일 · 이 세션의 꺼짐 표시 · 이 세션의 턴 폴더(켜진 채로 SCV 의 글을 받은 적이 있다는 자리)가 있는지 보고 할 일을 SCV_POWER 에 둔다. 꺼진 채로 온 말이면 표시를 새로 적는다(적은 때가 새로워져, 오래 꺼 둔 대화의 표시를 낡은 것으로 치우지 않는다)
scv_power_look() {  # <prompt|open|compact|turn> <scv 폴더의 전체 경로> <세션 번호>
  local when="$1" root="${2%/*}" sid="${3:-}" now=on mark="" at file journal="${SCV_JOURNAL_DIR:-scv/journal}"
  SCV_POWER=run; SCV_POWER_KNOWN=""
  [[ "$sid" =~ ^[A-Za-z0-9_-][A-Za-z0-9._-]*$ ]] || sid=""
  file="$SCV_POWER_DIR/$(scv_power_key "$SCV_POWER_TOP" "$2")"
  [[ ! -e "$file" ]] || now=off
  file="$file@${sid:--}"
  [[ ! -e "$file" ]] || mark=yes
  # 다른 작업 폴더(worktree)에서 일하는 에이전트의 세션은 본 작업 폴더의 저널에 있다
  case "$journal" in
    /*) set -- "$journal" ;;
    *)  set -- "$root/$journal" "${SCV_POWER_DIR%/.git/scv-off}${root#"$SCV_POWER_TOP"}/$journal" ;;
  esac
  for at in "$@"; do [[ -z "$sid" || ! -d "$at/.help-turns/$sid" ]] || SCV_POWER_KNOWN=yes; done
  SCV_POWER="$(scv_power_mode "$when" "$now" "$mark" "$SCV_POWER_KNOWN")"
  if [[ "$when:$now" == prompt:off ]]; then { printf . > "$file"; } 2>/dev/null || true; fi
  return 0
}

# @effect scv_power_sweep
# 이유: 스위치 폴더에서 이레 넘은 세션 표시를 지우고, 남은 것이 없으면 폴더도 지운다 — 폴더가 없으면 훅은 아무것도 읽지 않고 지나간다
scv_power_sweep() {
  [[ -n "${SCV_POWER_DIR:-}" && -d "$SCV_POWER_DIR" && ! -L "$SCV_POWER_DIR" ]] || return 0
  find "$SCV_POWER_DIR" -maxdepth 1 -type f -name '*@*' -mtime +6 -exec rm -f {} + 2>/dev/null || true
  rmdir "$SCV_POWER_DIR" 2>/dev/null || true
}

# @effect scv_power_lang
# 이유: 지금 폴더의 프로젝트 설정에서 언어를 읽는다
scv_power_lang() {
  ( source "$_SCV_POWER_LIB/settings.sh" 2>/dev/null || exit 0
    settings_get SCV_LANG 2>/dev/null | LC_ALL=C tr -d "\"'[:space:]" | LC_ALL=C tr '[:upper:]' '[:lower:]' )
}

# @effect scv_power_gate
# 이유: 훅의 맨 앞에서 부른다 — 스위치 폴더가 있을 때만 훅 입력을 읽어(뒤의 줄이 다시 읽게 표준입력에 되돌린다) 할 일을 SCV_POWER 에 두고, 끈 뒤 첫 말 · 압축 뒤 · 다시 켠 뒤 첫 말에는 한 줄을 싣는다
scv_power_gate() {  # <prompt|start|turn> — 작업 폴더는 scv 폴더가 든 폴더
  local when="${1:-turn}" in sid re='"source"[[:space:]]*:[[:space:]]*"compact"'
  SCV_POWER=run
  scv_power_place "$PWD"
  [[ -d "$SCV_POWER_DIR" ]] || return 0
  export SCV_POWER_TOLD=1   # 훅이 띄우는 스크립트는 꺼져 있다는 알림(scv_power_tell)을 내지 않는다
  in="$(cat 2>/dev/null || true)"; exec <<< "$in"
  if [[ "$when" == start ]]; then when=open; [[ ! "$in" =~ $re ]] || when=compact; fi
  sid="$(scv_power_session "$in")"
  scv_power_look "$when" "$PWD/scv" "$sid"
  case "$SCV_POWER:$when" in
    hush:*) printf '%s\n' "$(scv_power_line hush "$(scv_power_lang)")"; SCV_POWER=quiet ;;
    back:*) [[ -z "$SCV_POWER_KNOWN" ]] || printf '%s\n\n' "$(scv_power_line back "$(scv_power_lang)")"
            bash "$_SCV_POWER_LIB/../power.sh" back --session "$sid" >/dev/null 2>&1 < /dev/null || true ;;
    run:prompt) scv_power_sweep >/dev/null 2>&1 < /dev/null & ;;   # 켜져 있는데 폴더가 남았다 — 다른 세션의 오래된 표시를 치운다
  esac
  return 0
}

# @effect scv_power_tell
# 이유: 꺼진 프로젝트에서 SCV 명령이 시작할 때 알림 한 줄을 표준오류에 낸다 — 한 명령이 스크립트를 여럿 띄워도 한 번이다(환경 변수로 넘긴다)
scv_power_tell() {  # [scv 폴더]
  local scv="${1:-scv}" top home
  [[ -z "${SCV_POWER_TOLD:-}" && -d "$scv" ]] || return 0
  scv="${scv%/}"; [[ "$scv" == */* ]] || scv="./$scv"
  top="$(cd "${scv%/*}/" 2>/dev/null && pwd)" || return 0
  scv_power_place "$top"
  [[ -d "$SCV_POWER_DIR" && -e "$SCV_POWER_DIR/$(scv_power_key "$SCV_POWER_TOP" "$top/${scv##*/}")" ]] || return 0
  export SCV_POWER_TOLD=1
  home="$(cd "$_SCV_POWER_LIB/.." 2>/dev/null && pwd)" || home="$_SCV_POWER_LIB/.."
  printf '%s\n' "$(scv_power_line call "$(cd "$top" 2>/dev/null && scv_power_lang)" "bash $home/power.sh on")" >&2
}
