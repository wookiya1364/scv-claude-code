#!/bin/sh
# relay.sh — 넘김: 열린 세션의 훅과 명령 글이 다시 불러오기 없이 지금 설치된 가장 새 버전으로 돈다.
#
# 왜: Claude Code 는 세션이 시작할 때 플러그인의 훅 목록과 명령 글을 읽어 두고, 버전이 올라가도 다시 불러오기 전에는
# 읽어 둔 옛 버전 폴더의 것을 쓴다. 다시 불러오기는 사람의 입력에서만 돈다. 그래서 훅 명령을 이 스크립트 한 줄로 두면,
# 옛 폴더에 남아 있는 이 스크립트가 설치 기록에서 가장 새 버전의 폴더를 찾아 그 안의 진짜 훅을 돌린다. 명령 글에는 이
# 스크립트를 부르는 한 줄을 둔다 — 옛 버전을 읽어 둔 세션에서만 새 버전의 글을 알려 준다.
#
# 턴: 턴을 여는 훅(--turn)이 고른 폴더를 세션마다 적어 두고, 그 턴의 다른 훅과 명령 글은 적힌 폴더를 쓴다 — 턴 도중에
# 버전이 올라가도 앞뒤가 어긋나지 않는다. 세션 값(CLAUDE_CODE_SESSION_ID)이 없으면 적지 않고 매번 고른다.
#
# 넘기지 않는 때: 설치 기록을 읽지 못함 · 같은 설치 자리의 더 새 버전이 없음 · 그 폴더에 넘김 스크립트가 없음 · 개발
# 폴더에서 돎(설치 자리가 아님) — 모두 지금 폴더의 것을 그대로 쓴다. 훅 목록 · 명령의 이름과 설명이 바뀐 릴리스는 넘김으로
# 닿지 않는다(verdict 가 changed 로 답하고, 그때만 다시 불러온다).
#
# 가벼운 셸(sh)로 쓴다 — 훅마다 한 번씩 더 뜨는 셸이라 뜨는 값이 싸야 하고, 턴 도중의 훅은 다른 프로그램을 띄우지 않는다.
#
# Usage:
#   relay.sh root                                       # 이 부름이 쓸 폴더 (읽기만)
#   relay.sh hook [--turn] [NAME=VALUE …] -- <폴더 기준 스크립트> [인자 …]
#                                                       # VALUE 가 @/ 로 시작하면 고른 폴더 기준의 경로
#   relay.sh skill <action>                             # 옛 세션에만 새 글의 알림을 낸다
#   relay.sh shape <폴더>                               # 세션이 시작할 때 읽히는 것들의 지문
#   relay.sh verdict <옛 폴더> <새 폴더>                # RELAY: same | changed | none
#   relay.sh prune                                      # 오래된 턴 표시 · 새 글 파일을 지운다
#
# Env:
#   CLAUDE_CODE_SESSION_ID   세션 값 (Claude Code 가 훅 · 셸 도구 · 명령 글의 명령에 넣어 준다)
#   SCV_RELAY_CONFIG_DIR     설정 폴더 (기본 $CLAUDE_CONFIG_DIR, 없으면 ~/.claude) — 시험용

RELAY_CONTRACT=1
RELAY_INLINE_MAX=24000

# ── 순수 단계 ────────────────────────────────────────────────────────────────

# @pure
# 역할: 버전 둘을 점으로 나눈 숫자로 견줘 앞의 것이 더 새 버전인지 답한다
# 종류: 견주기
# 예: ("0.10.0", "0.9.9") → 참
# 예: ("0.123.0", "0.123.0") → 거짓
# relay_ver_gt <버전> <버전> → 끝 값 0(앞이 더 새 버전) | 1
relay_ver_gt() {
  relay_a=$1; relay_b=$2
  while :; do
    relay_x=${relay_a%%.*}; relay_y=${relay_b%%.*}
    relay_x=${relay_x%%[!0-9]*}; relay_y=${relay_y%%[!0-9]*}
    [ "${relay_x:-0}" -gt "${relay_y:-0}" ] && return 0
    [ "${relay_x:-0}" -lt "${relay_y:-0}" ] && return 1
    case "$relay_a" in *.*) relay_a=${relay_a#*.} ;; *) relay_a= ;; esac
    case "$relay_b" in *.*) relay_b=${relay_b#*.} ;; *) relay_b= ;; esac
    [ -z "$relay_a" ] && [ -z "$relay_b" ] && return 1
  done
}

# @pure
# 역할: 설치 기록의 한 줄에서 설치 폴더를 읽는다 — 그 줄이 아니면 빈 답
# 종류: 읽기
# 예: "        \"installPath\": \"/h/cache/m/scv/0.124.0\"," → "/h/cache/m/scv/0.124.0"
# relay_line_path <줄> → 폴더 경로 | 빈 답
relay_line_path() {
  case "$1" in
    *'"installPath"'*) relay_p=${1#*'"installPath"'}; relay_p=${relay_p#*'"'}; printf '%s\n' "${relay_p%%'"'*}" ;;
  esac
}

# @pure
# 역할: 두 폴더가 같은 설치 자리의 버전 폴더들인지 답한다 — 부모 폴더가 같고, 설치 자리(plugins/cache) 아래다
# 종류: 견주기
# 예: ("/h/plugins/cache/m/scv/0.123.0", "/h/plugins/cache/m/scv/0.124.0") → 참
# 예: ("/work/scv-claude-code", "/h/plugins/cache/m/scv/0.124.0") → 거짓
# relay_same_cache <폴더> <폴더> → 끝 값 0 | 1
relay_same_cache() {
  [ "${1%/*}" = "${2%/*}" ] || return 1
  case "${1%/*}" in */cache/*) return 0 ;; esac
  return 1
}

# @pure
# 역할: 옛 버전을 읽어 둔 세션에 보일 알림의 머리 글을 만든다 — 새 글이 바로 이어지는 꼴(inline)과 파일을 읽으라는 꼴(file)
# 종류: 조립
# 예: ("0.123.0", "0.124.0", "file", "/c/scv-live/.body/0.124.0/work.md") → "> **SCV relay notice.** … read the whole file `/c/…/work.md` …"
# relay_notice <옛 버전> <새 버전> <inline|file> [<파일>] → 알림 글
relay_notice() {
  printf '%s\n' "> **SCV relay notice.** This session loaded SCV $1 when it started, and SCV $2 is installed now."
  if [ "$3" = file ]; then
    printf '%s\n' "> The text below this notice is the older SCV $1 text of this action: do not follow it. First read the whole file \`$4\` with the Read tool — it is the SCV $2 text of this action — then follow that file."
  else
    printf '%s\n' "> The SCV $2 text of this action follows this notice. Follow it, down to the line that starts with \`--- end of the SCV $2 text\`."
  fi
}

# @pure
# 역할: 새 글이 끝나는 자리의 줄을 만든다 — 그 아래의 옛 글을 따르지 말라고 알린다
# 종류: 조립
# 예: ("0.123.0", "0.124.0") → "--- end of the SCV 0.124.0 text --- (everything below this line is the older SCV 0.123.0 text: do not follow it)"
# relay_end_line <옛 버전> <새 버전> → 한 줄
relay_end_line() { printf '%s\n' "--- end of the SCV $2 text --- (everything below this line is the older SCV $1 text: do not follow it)"; }

# ── 부수효과 ─────────────────────────────────────────────────────────────────

# @effect relay_paths
# 이유: 이 스크립트가 놓인 폴더와 환경 값을 읽어 지금 폴더 · 설정 폴더 · 세션 값을 정한다
# relay_paths <$0> → RELAY_OWN · RELAY_CFG · RELAY_SID 를 채운다
relay_paths() {
  relay_d=${1%/*}; [ "$relay_d" = "$1" ] && relay_d=.
  case "$relay_d" in /*) ;; *) relay_d=$(cd "$relay_d" 2>/dev/null && pwd) ;; esac
  RELAY_OWN=${relay_d%/scripts}
  RELAY_CFG=${SCV_RELAY_CONFIG_DIR:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}}
  RELAY_SID=${CLAUDE_CODE_SESSION_ID:-}
  case "$RELAY_SID" in *[!A-Za-z0-9_-]*) RELAY_SID= ;; esac
}

# @effect relay_pick
# 이유: 설치 기록 파일을 읽고 후보 폴더가 있는지 본다
# relay_pick → RELAY_ROOT 를 채운다: 같은 설치 자리의 가장 새 버전 폴더(넘김 스크립트가 있는 것), 없으면 지금 폴더
relay_pick() {
  RELAY_ROOT=$RELAY_OWN
  relay_reg="$RELAY_CFG/plugins/installed_plugins.json"
  [ -r "$relay_reg" ] || return 0
  relay_best=${RELAY_OWN##*/}
  while IFS= read -r relay_line || [ -n "$relay_line" ]; do
    case "$relay_line" in *'"installPath"'*) ;; *) continue ;; esac
    relay_c=${relay_line#*'"installPath"'}; relay_c=${relay_c#*'"'}; relay_c=${relay_c%%'"'*}
    relay_same_cache "$RELAY_OWN" "$relay_c" || continue
    relay_ver_gt "${relay_c##*/}" "$relay_best" || continue
    [ -f "$relay_c/scripts/relay.sh" ] || continue
    RELAY_ROOT=$relay_c; relay_best=${relay_c##*/}
  done < "$relay_reg"
  return 0
}

# @effect relay_resolve
# 이유: 세션마다 적어 둔 폴더를 읽고, 턴을 여는 부름이면 새로 골라 적는다
# relay_resolve <턴을 여는 부름이면 1> → RELAY_ROOT 를 채운다
relay_resolve() {
  relay_mark=
  [ -n "$RELAY_SID" ] && relay_mark="$RELAY_CFG/scv-live/.turn/$RELAY_SID"
  if [ -z "$1" ] && [ -n "$relay_mark" ] && [ -r "$relay_mark" ]; then
    relay_pinned=
    IFS= read -r relay_pinned < "$relay_mark" || :
    if [ -n "$relay_pinned" ] && [ -f "$relay_pinned/scripts/relay.sh" ]; then RELAY_ROOT=$relay_pinned; return 0; fi
  fi
  relay_pick
  if [ -n "$1" ] && [ -n "$relay_mark" ]; then
    [ -d "${relay_mark%/*}" ] || mkdir -p "${relay_mark%/*}" 2>/dev/null
    printf '%s\n' "$RELAY_ROOT" > "$relay_mark" 2>/dev/null || :
  fi
  return 0
}

# @effect relay_hook
# 이유: 환경 값을 채우고 고른 폴더의 훅 스크립트로 넘어간다(이 프로세스가 그 훅이 된다)
# relay_hook [--turn] [NAME=VALUE …] -- <폴더 기준 스크립트> [인자 …]
relay_hook() {
  relay_turn=
  if [ "${1:-}" = --turn ]; then relay_turn=1; shift; fi
  relay_resolve "$relay_turn"
  # 새 버전에 그 훅이 없으면(걷어낸 훅) 지금 폴더의 것을 지금 폴더의 값들로 돌린다 — 값을 채우기 전에 정한다.
  relay_rel=; relay_seen=
  for relay_arg in "$@"; do
    if [ -n "$relay_seen" ]; then relay_rel=$relay_arg; break; fi
    [ "$relay_arg" = -- ] && relay_seen=1
  done
  [ -n "$relay_rel" ] || { echo 'usage: relay.sh hook [--turn] [NAME=VALUE …] -- <script> [args]' >&2; return 2; }
  [ -f "$RELAY_ROOT/$relay_rel" ] || RELAY_ROOT=$RELAY_OWN
  while [ "$1" != -- ]; do
    relay_n=${1%%=*}; relay_v=${1#*=}
    case "$relay_n" in ''|[0-9]*|*[!A-Za-z0-9_]*) shift; continue ;; esac
    case "$relay_v" in @/*) relay_v="$RELAY_ROOT${relay_v#@}" ;; esac
    export "$relay_n=$relay_v"
    shift
  done
  shift 2
  CLAUDE_PLUGIN_ROOT=$RELAY_ROOT; export CLAUDE_PLUGIN_ROOT
  exec bash "$RELAY_ROOT/$relay_rel" "$@"
}

# @effect relay_version
# 이유: 버전 폴더의 VERSION 파일을 읽는다
# relay_version <폴더> → RELAY_VER 를 채운다 (파일이 없으면 폴더 이름)
relay_version() {
  RELAY_VER=
  [ -r "$1/VERSION" ] && { IFS= read -r RELAY_VER < "$1/VERSION" || :; }
  [ -n "$RELAY_VER" ] || RELAY_VER=${1##*/}
}

# @effect relay_body
# 이유: 새 버전의 명령 글 파일을 읽어 머리(제목 · 인자 칸)를 떼고, 폴더 자리표를 그 폴더로 바꿔 낸다
# relay_body <명령 글 파일> <폴더> → 글 (stdout)
relay_body() {
  RELAY_BODY_ROOT=$2 awk '
    BEGIN { root = ENVIRON["RELAY_BODY_ROOT"]; mark = "${CLAUDE_PLUGIN_ROOT}"; n = 0 }
    { n++; L[n] = $0; if (!cut && $0 == "</scv-action-arguments>") cut = n }
    END {
      if (!cut && L[1] ~ /^# /) cut = 1
      for (i = cut + 1; i != n + 1; i++) {
        line = L[i]; out = ""
        while ((at = index(line, mark)) != 0) { out = out substr(line, 1, at - 1) root; line = substr(line, at + length(mark)) }
        print out line
      }
    }' "$1"
}

# @effect relay_skill
# 이유: 고른 폴더의 명령 글을 읽고, 긴 글이면 설정 폴더 아래에 새 글의 파일을 쓴다
# relay_skill <action> → 옛 버전을 읽어 둔 세션이면 알림(과 새 글), 아니면 아무것도 내지 않는다
relay_skill() {
  case "${1:-}" in ''|*[!a-z0-9-]*) return 0 ;; esac
  relay_resolve ""
  [ "$RELAY_ROOT" != "$RELAY_OWN" ] || return 0
  relay_src="$RELAY_ROOT/protocols/$1.md"
  [ -r "$relay_src" ] || return 0
  relay_version "$RELAY_OWN"; relay_old=$RELAY_VER
  relay_version "$RELAY_ROOT"; relay_new=$RELAY_VER
  [ "$relay_old" != "$relay_new" ] || return 0
  relay_text=$(relay_body "$relay_src" "$RELAY_ROOT") || return 0
  [ -n "$relay_text" ] || return 0
  if [ "${#relay_text}" -le "$RELAY_INLINE_MAX" ]; then
    relay_notice "$relay_old" "$relay_new" inline
    printf '\n%s\n\n' "$relay_text"
    relay_end_line "$relay_old" "$relay_new"
    return 0
  fi
  case "$relay_new" in ''|*[!A-Za-z0-9._-]*) return 0 ;; esac
  relay_file="$RELAY_CFG/scv-live/.body/$relay_new/$1.md"
  if [ ! -s "$relay_file" ]; then
    mkdir -p "${relay_file%/*}" 2>/dev/null || return 0
    printf '%s\n' "$relay_text" > "$relay_file.tmp.$$" 2>/dev/null && mv -f "$relay_file.tmp.$$" "$relay_file" 2>/dev/null || { rm -f "$relay_file.tmp.$$" 2>/dev/null; return 0; }
  fi
  relay_notice "$relay_old" "$relay_new" file "$relay_file"
}

# @effect relay_shape
# 이유: 세션이 시작할 때 읽히는 파일들(훅 목록 · 명령의 머리말 · 에이전트 글 · 플러그인 글)을 읽어 지문을 낸다
# relay_shape <폴더> → 지문 한 줄. 사용자가 고른 모델 줄과 버전 줄은 견주지 않는다.
relay_shape() {
  [ -r "$1/hooks/hooks.json" ] || return 1
  command -v cksum >/dev/null 2>&1 || return 1
  {
    cat "$1/hooks/hooks.json"
    for relay_f in "$1"/agents/*.md "$1"/commands/*.md "$1/.mcp.json"; do
      [ -f "$relay_f" ] || continue
      printf '== %s\n' "${relay_f#"$1"/}"; cat "$relay_f"
    done
    for relay_f in "$1"/skills/*/SKILL.md; do
      [ -f "$relay_f" ] || continue
      printf '== %s\n' "${relay_f#"$1"/}"
      awk 'NR == 1 && $0 == "---" { on = 1; next } on && $0 == "---" { exit } on && $0 !~ /^model:/ { print }' "$relay_f"
    done
    grep -v '"version"' "$1/.claude-plugin/plugin.json"
    grep '^RELAY_CONTRACT=' "$1/scripts/relay.sh"
  } 2>/dev/null | cksum
}

# @effect relay_verdict
# 이유: 두 버전 폴더의 지문을 읽어 견준다
# relay_verdict <옛 폴더> <새 폴더> → "RELAY: none"(옛 버전에 넘김이 없음) | "RELAY: same"(열린 세션에 그대로 닿음) | "RELAY: changed"(다시 불러와야 함)
relay_verdict() {
  if [ ! -f "$1/scripts/relay.sh" ] || [ ! -f "$2/scripts/relay.sh" ]; then echo "RELAY: none"; return 0; fi
  # 지문을 내지 못하면(도구가 없음 · 훅 목록을 읽지 못함) 같다고 하지 않는다 — 다시 불러오는 쪽이 안전하다.
  relay_one=$(relay_shape "$1") || relay_one=
  relay_two=$(relay_shape "$2") || relay_two=
  if [ -n "$relay_one" ] && [ "$relay_one" = "$relay_two" ]; then echo "RELAY: same"; else echo "RELAY: changed"; fi
}

# @effect relay_prune
# 이유: 설정 폴더 아래에 쌓인 옛 파일을 지운다 — 7일 넘게 안 쓴 세션의 턴 표시, 30일 넘은 새 글 파일
# relay_prune → 출력 없음 (업데이트 엔진이 올린 뒤 한 번 부른다)
relay_prune() {
  [ -d "$RELAY_CFG/scv-live/.turn" ] && find "$RELAY_CFG/scv-live/.turn" -type f -mtime +7 -exec rm -f {} + 2>/dev/null
  [ -d "$RELAY_CFG/scv-live/.body" ] && find "$RELAY_CFG/scv-live/.body" -type f -mtime +30 -exec rm -f {} + 2>/dev/null
  return 0
}

# @effect relay_main
# 이유: 고른 폴더의 훅을 돌리거나 글을 낸다
relay_main() {
  relay_paths "$0"
  relay_op=${1:-}
  [ $# -gt 0 ] && shift
  case "$relay_op" in
    root) relay_resolve ""; printf '%s\n' "$RELAY_ROOT" ;;
    hook) relay_hook "$@" ;;
    skill) relay_skill "$@" ;;
    shape) [ -n "${1:-}" ] && relay_shape "$1" ;;
    verdict) [ -n "${2:-}" ] || return 2
             # 옛 버전의 업데이트 엔진이 새 버전에서 부르는 단 하나의 스크립트가 이것이다 — 그래서 대시보드를 scv 목록의
             # 판 하나로 옮기는 일(옛 판이 있을 때만)도 여기서 띄운다. 옛 업데이트가 끝난 뒤에 돌도록 뒤에서 기다리고,
             # 출력은 버려 판정 줄만 낸다(0.123.3+, 기다림 0.123.4+).
             if [ -f "$2/scripts/dashboard-move.sh" ] && [ -z "${SCV_RELAY_NO_DASHBOARD:-}" ]; then
               nohup bash "$2/scripts/dashboard-move.sh" move-after "$1" </dev/null >/dev/null 2>&1 &
             fi
             relay_verdict "$1" "$2" ;;
    prune) relay_prune ;;
    *) echo 'usage: relay.sh root | hook [--turn] [NAME=VALUE …] -- <script> [args] | skill <action> | shape <dir> | verdict <old> <new> | prune' >&2; return 2 ;;
  esac
}

# source 될 때는(시험) 함수만 싣는다.
case "${0##*/}" in relay.sh) relay_main "$@" ;; esac
