#!/usr/bin/env bash
# live.sh — 고정 폴더의 엔진: 모드를 늘 같은 자리의 폴더에서 읽히게 하고, 업데이트 뒤 그 폴더를 새 버전으로 맞춘다.
#
# 왜: 설치한 모드는 버전마다 다른 폴더에 깔려, 올린 뒤 열린 세션마다 다시 불러오기를 입력해야 새 버전이 돈다. 그 명령은
# 사람의 입력에서만 돌아 단추가 대신할 수 없다. Claude Code 는 사용자 설정의 환경 칸 두 줄(CLAUDE_CODE_PLUGIN_DIRS ·
# CLAUDE_CODE_PLUGIN_DIR_WATCH)이 가리키는 폴더의 모드를 읽고 지켜본다 — 그 폴더의 파일이 바뀌면 열린 세션 모두가 입력 없이
# 스스로 다시 읽는다. 같은 이름의 설치본이 함께 있으면 폴더의 것 하나만 돈다(설치본은 새 버전을 받는 길로 남는다).
#
# 하는 일: on — 고정 폴더를 만들어 설치본의 파일을 옮기고 설정에 두 줄을 더한다(세션을 한 번 새로 열어야 듣는다).
#          sync — 고정 폴더를 지금 설치본과 맞춘다(모드 엔진이 업데이트 뒤에 부른다). off — 폴더를 지우고 두 줄을 뺀다.
# 설정 파일은 두 줄만 고친다 — 다른 줄은 글자 하나 바꾸지 않고, 고치기 전 파일을 옆에 남기고, 읽지 못하는 꼴이면 손대지
# 않고 더할 두 줄을 알려 준다. ~/.claude/plugins 는 읽기만 한다.
#
# 흐름(순수 단계는 가운데, 부수효과는 양 끝):
#   live_installed · live_listing(부수) → live_copy_plan(순수) → live_apply(부수)
#   live_read_settings(부수) → live_env_add | live_env_remove(순수) → live_write_settings(부수)
#
# Usage:
#   live.sh status [<mod>]   # 읽기만
#   live.sh on <mod>
#   live.sh sync [<mod>]     # 고정 폴더가 있는 모드만 (없으면 아무 줄도 내지 않는다)
#   live.sh off <mod>
#
# Env:
#   SCV_MODS_MARKETPLACE  마켓 출처 (기본 wookiya1364/scv-mods)
#   SCV_CLAUDE_BIN        claude 실행 파일 (기본 claude) — 시험용
#   SCV_LIVE_CONFIG_DIR   설정 폴더 (기본 $CLAUDE_CONFIG_DIR, 없으면 ~/.claude) — 시험용
#
# Output (stdout, parseable, 한 줄에 하나):
#   LIVE: <mod> on <폴더> | off | synced <버전> | unchanged | failed <이유>
#   NEXT: <할 일 한 줄>
#
# Exit: 0 성공, 1 실패, 2 사용법 오류.

set -uo pipefail

LIVE_CLAUDE_BIN="${SCV_CLAUDE_BIN:-claude}"
LIVE_CONFIG_DIR="${SCV_LIVE_CONFIG_DIR:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}}"
LIVE_MKT="${SCV_MODS_MARKETPLACE:-wookiya1364/scv-mods}"; LIVE_MKT="${LIVE_MKT##*/}"; LIVE_MKT="${LIVE_MKT%.git}"
LIVE_DIRS_KEY=CLAUDE_CODE_PLUGIN_DIRS
LIVE_WATCH_KEY=CLAUDE_CODE_PLUGIN_DIR_WATCH

# ── 순수 단계 ────────────────────────────────────────────────────────────────

# @pure
# 역할: 모드의 고정 폴더가 설 자리를 정한다 — 설정 폴더 아래 scv-live/<모드>
# 종류: 조립
# 예: ("/home/u/.claude", "scv-dashboard") → "/home/u/.claude/scv-live/scv-dashboard"
# live_dir_of <설정 폴더> <모드> → 폴더 경로
live_dir_of() { printf '%s/scv-live/%s\n' "${1%/}" "$2"; }

# @pure
# 역할: 폴더 목록의 구분자를 운영체제 이름으로 고른다 — 윈도우는 ';', 그 밖은 ':'
# 종류: 고르기
# 예: "Darwin" → ":"
# 예: "MINGW64_NT-10.0" → ";"
# live_sep_of <uname -s 의 값> → 구분자
live_sep_of() { case "${1:-}" in MINGW*|MSYS*|CYGWIN*|Windows*) echo ';' ;; *) echo ':' ;; esac; }

# @deterministic
# 역할: 설정 글에 고정 폴더를 읽고 지켜보게 하는 두 줄을 더한다 — 이미 있으면 그대로, 다른 폴더가 적혀 있으면 뒤에 붙인다. 있던 줄은 바꾸지 않는다
# 종류: 조립
# 예: ("{\n  \"model\": \"x\"\n}", "/d", ":") → "{\n  \"env\": {\n    \"CLAUDE_CODE_PLUGIN_DIRS\": \"/d\",\n    \"CLAUDE_CODE_PLUGIN_DIR_WATCH\": \"1\"\n  },\n  \"model\": \"x\"\n}"
# live_env_add <설정 글> <폴더> <구분자> → 설정 글. 읽지 못하는 꼴(환경 칸이 한 줄에 든 글 등)이면 출력 없이 1.
live_env_add() {
  printf '%s\n' "$1" | awk -v dir="$2" -v sep="$3" -v dk="$LIVE_DIRS_KEY" -v wk="$LIVE_WATCH_KEY" '
    function lead(s) { match(s, /^[ \t]*/); return substr(s, 1, RLENGTH) }
    function nextline(i,   j) { for (j = i + 1; j != n + 1; j++) if (L[j] !~ /^[ \t]*$/) return j; return 0 }
    function has(val,   k, m, P) { m = split(val, P, sep); for (k = 1; k != m + 1; k++) if (P[k] == dir) return 1; return 0 }
    { n++; L[n] = $0 }
    END {
      q = sprintf("%c", 34)
      for (i = 1; i != n + 1; i++) {
        if (index(L[i], q dk q)) dline = i
        if (index(L[i], q wk q)) wline = i
        if (!eline && L[i] ~ /^[ \t]*"env"[ \t]*:/) eline = i
      }
      if (dline) {
        if (split(L[dline], Q, q) != 5) exit 1
        if (!has(Q[4])) L[dline] = Q[1] q Q[2] q Q[3] q Q[4] (Q[4] == "" ? "" : sep) dir q Q[5]
      } else { k++; ADD[k] = q dk q ": " q dir q }
      if (!wline) { k++; ADD[k] = q wk q ": " q "1" q }
      if (!k) { for (i = 1; i != n + 1; i++) print L[i]; exit 0 }
      if (eline && L[eline] ~ /\{[ \t]*$/) {
        j = nextline(eline); if (!j) exit 1
        empty = (L[j] ~ /^[ \t]*\}/); ind = empty ? lead(L[eline]) "  " : lead(L[j])
        for (i = 1; i != n + 1; i++) {
          print L[i]
          if (i == eline) for (a = 1; a != k + 1; a++) print ind ADD[a] ((empty && a == k) ? "" : ",")
        }
        exit 0
      }
      if (eline && L[eline] ~ /"env"[ \t]*:[ \t]*\{[ \t]*\}[ \t]*,?[ \t]*$/) {
        ind = lead(L[eline]); tail = L[eline]; sub(/^.*\{[ \t]*/, "", tail)
        for (i = 1; i != n + 1; i++) {
          if (i != eline) { print L[i]; continue }
          print ind q "env" q ": {"
          for (a = 1; a != k + 1; a++) print ind "  " ADD[a] (a == k ? "" : ",")
          print ind tail
        }
        exit 0
      }
      if (eline) exit 1
      f = nextline(0); if (!f) exit 1
      if (L[f] ~ /^[ \t]*\{[ \t]*\}[ \t]*$/ && !nextline(f)) {
        print "{"; print "  " q "env" q ": {"
        for (a = 1; a != k + 1; a++) print "    " ADD[a] (a == k ? "" : ",")
        print "  }"; print "}"
        exit 0
      }
      if (L[f] !~ /^[ \t]*\{[ \t]*$/) exit 1
      j = nextline(f); if (!j) exit 1
      empty = (L[j] ~ /^[ \t]*\}/); ind = empty ? "  " : lead(L[j])
      for (i = 1; i != n + 1; i++) {
        print L[i]
        if (i != f) continue
        print ind q "env" q ": {"
        for (a = 1; a != k + 1; a++) print ind "  " ADD[a] (a == k ? "" : ",")
        print ind "}" (empty ? "" : ",")
      }
    }'
}

# @deterministic
# 역할: 설정 글에서 고정 폴더를 뺀다 — 다른 폴더가 남으면 그 줄과 지켜보기 줄은 두고, 남는 폴더가 없으면 두 줄을(칸이 비면 칸도) 지운다
# 종류: 조립
# 예: ("{\n  \"env\": {\n    \"CLAUDE_CODE_PLUGIN_DIRS\": \"/d\",\n    \"CLAUDE_CODE_PLUGIN_DIR_WATCH\": \"1\"\n  },\n  \"model\": \"x\"\n}", "/d", ":") → "{\n  \"model\": \"x\"\n}"
# live_env_remove <설정 글> <폴더> <구분자> → 설정 글. 읽지 못하는 꼴이면 출력 없이 1.
live_env_remove() {
  printf '%s\n' "$1" | awk -v dir="$2" -v sep="$3" -v dk="$LIVE_DIRS_KEY" -v wk="$LIVE_WATCH_KEY" '
    function prevline(i,   j) { for (j = i - 1; j != 0; j--) if (!(j in GONE) && L[j] !~ /^[ \t]*$/) return j; return 0 }
    function nextline(i,   j) { for (j = i + 1; j != n + 1; j++) if (!(j in GONE) && L[j] !~ /^[ \t]*$/) return j; return 0 }
    function drop(i,   p, x) {
      GONE[i] = 1; x = nextline(i); p = prevline(i)
      if (x && p && L[x] ~ /^[ \t]*\}/ && L[p] !~ /[\{\[][ \t]*$/) sub(/,[ \t]*$/, "", L[p])
    }
    { n++; L[n] = $0 }
    END {
      q = sprintf("%c", 34)
      for (i = 1; i != n + 1; i++) {
        if (index(L[i], q dk q)) dline = i
        if (index(L[i], q wk q)) wline = i
        if (!eline && L[i] ~ /^[ \t]*"env"[ \t]*:[ \t]*\{[ \t]*$/) eline = i
      }
      if (dline) {
        if (split(L[dline], Q, q) != 5) exit 1
        m = split(Q[4], P, sep); rest = ""; found = 0
        for (k = 1; k != m + 1; k++) { if (P[k] == dir) { found = 1; continue } rest = rest (rest == "" ? "" : sep) P[k] }
        if (found && rest != "") L[dline] = Q[1] q Q[2] q Q[3] q rest q Q[5]
        if (found && rest == "") {
          drop(dline); if (wline) drop(wline)
          if (eline) {
            x = nextline(eline)
            if (x && L[x] ~ /^[ \t]*\}/) { last = (L[x] !~ /,[ \t]*$/); GONE[eline] = 1; GONE[x] = 1
              p = prevline(eline); y = nextline(x)
              if (last && p && y && L[y] ~ /^[ \t]*\}/ && L[p] !~ /[\{\[][ \t]*$/) sub(/,[ \t]*$/, "", L[p]) }
          }
        }
      }
      for (i = 1; i != n + 1; i++) if (!(i in GONE)) print L[i]
    }'
}

# @deterministic
# 역할: 새 버전의 파일과 고정 폴더의 파일을 견줘 쓸 것과 지울 것을 고른다 — 내용이 같은 파일은 빼고, 앞서 쓰지 않은 파일(엔진이 만든 것)은 지우지 않는다
# 종류: 계획
# 예: ("1-1 a\n9-9 b", "1-1 a\n2-2 b\n3-3 c", "a\nb\nc") → "W b\nD c"
# live_copy_plan <새 버전 목록 "지문 경로"> <고정 폴더 목록 "지문 경로"> <앞서 쓴 경로들> → "W <경로>" · "D <경로>" 줄들
live_copy_plan() {
  LIVE_SRC="${1:-}" LIVE_DST="${2:-}" LIVE_PREV="${3:-}" awk '
    BEGIN {
      n = split(ENVIRON["LIVE_DST"], D, "\n")
      for (i = 1; i != n + 1; i++) { p = D[i]; h = p; sub(/ .*$/, "", h); sub(/^[^ ]* /, "", p); if (D[i] != "") dst[p] = h }
      n = split(ENVIRON["LIVE_SRC"], S, "\n")
      for (i = 1; i != n + 1; i++) {
        if (S[i] == "") continue
        p = S[i]; h = p; sub(/ .*$/, "", h); sub(/^[^ ]* /, "", p); src[p] = 1
        if (!(p in dst) || dst[p] != h) print "W " p
      }
      n = split(ENVIRON["LIVE_PREV"], P, "\n")
      for (i = 1; i != n + 1; i++) if (P[i] != "" && !(P[i] in src)) print "D " P[i]
    }'
}

# @pure
# 역할: 모드 엔진의 결과 줄에서, 올라간 모드가 모두 고정 폴더로 맞춰졌으면 "다시 불러오라"는 안내 줄을 "할 일 없음"으로 바꾼다
# 종류: 조립
# 예: ("RESULT: m updated 1 -> 2\nNEXT: 열린 세션에서 /reload-plugins 를 실행하거나 …", "LIVE: m synced 2") → "RESULT: m updated 1 -> 2\nNEXT: 고정 폴더의 모드는 열린 세션이 스스로 다시 읽는다 — 할 일 없음"
# live_next_filter <모드 엔진의 결과 줄들> <LIVE: 줄들> → 결과 줄들
live_next_filter() {
  LIVE_SUM="${1:-}" LIVE_LINES="${2:-}" awk '
    BEGIN {
      n = split(ENVIRON["LIVE_LINES"], V, "\n")
      for (i = 1; i != n + 1; i++) { split(V[i], f, " "); if (f[1] == "LIVE:" && f[3] == "synced") live[f[2]] = 1 }
      n = split(ENVIRON["LIVE_SUM"], S, "\n"); all = 1; any = 0
      for (i = 1; i != n + 1; i++) { split(S[i], f, " "); if (f[1] == "RESULT:" && f[3] == "updated") { any = 1; if (!(f[2] in live)) all = 0 } }
      for (i = 1; i != n + 1; i++) {
        if (S[i] == "" && i == n) continue
        if (any && all && S[i] ~ /^NEXT: .*reload-plugins/) print "NEXT: 고정 폴더의 모드는 열린 세션이 스스로 다시 읽는다 — 할 일 없음"
        else print S[i]
      }
    }'
}

# ── 부수효과 (양 끝) ─────────────────────────────────────────────────────────

# @effect live_listing
# 이유: 폴더의 파일을 읽어 내용 지문을 만든다
# live_listing <폴더> → "지문 경로" 줄들 (엔진의 표시 파일 · 엔진이 만든 타입 폴더는 뺀다)
live_listing() {
  [[ -d "$1" ]] || return 0
  ( cd "$1" && find . -type f ! -name .in_use ! -name .orphaned_at ! -path './.claude-plugin/types/*' ! -path './node_modules/*' 2>/dev/null \
      | LC_ALL=C sort | while IFS= read -r f; do printf '%s %s\n' "$(cksum < "$f" | tr -s ' \t' '--' | sed 's/-$//')" "${f#./}"; done )
}

# @effect live_installed
# 이유: claude plugin list 를 실행해 설치본의 버전과 폴더를 읽는다
# live_installed <모드> → "<버전> <폴더>" 한 줄 (켜진 설치본, 사용자 범위 먼저). 없으면 빈 출력, 못 읽으면 1.
#   모드 목록의 설치본과 scv 목록의 설치본(scv 가 의존으로 함께 깐 대시보드 — 0.123.3+)을 모두 읽고, scv 목록의 것을 먼저 고른다.
live_installed() {
  local inst
  inst="$("$LIVE_CLAUDE_BIN" plugin list --json 2>/dev/null)" || return 1
  printf '%s' "$inst" | jq -r --arg m "$1" --arg old "$1@$LIVE_MKT" '
    ((if type == "object" then .installed else . end) // [])
    | map(select(((.id // "") | startswith($m + "@")) and .enabled != false and ((.installPath // "") != "")))
    | (map(select(.id != $old)) + map(select(.id == $old)))
    | (map(select(.scope == "user")) + .) | .[0] // empty | "\(.version // "unknown") \(.installPath)"' 2>/dev/null
}

# @effect live_apply
# 이유: 고른 파일을 고정 폴더에 쓰고 지운다
# live_apply <새 버전 폴더> <고정 폴더> <계획 줄들> → 출력 없음. 쓰다 실패하면 1.
live_apply() {
  local src=$1 dst=$2 op p
  while read -r op p; do
    [[ -n "$p" ]] || continue
    case "$p" in /*|*..*) continue ;; esac
    if [[ "$op" == W ]]; then
      mkdir -p "$dst/$(dirname "$p")" && cp "$src/$p" "$dst/$p.scv-live-tmp" && mv -f "$dst/$p.scv-live-tmp" "$dst/$p" || return 1
    elif [[ "$op" == D ]]; then rm -f "$dst/$p"; fi
  done <<<"$3"
  return 0
}

# @effect live_sync_one
# 이유: 설치본과 고정 폴더를 읽어 견주고, 고정 폴더의 파일을 바꾼다
# live_sync_one <모드> [<force>] → LIVE: 줄 하나. 고정 폴더가 없고 force 도 없으면 아무 줄도 내지 않는다.
live_sync_one() {
  local mod=$1 force=${2:-} dst info ver src plan prev seen
  dst="$(live_dir_of "$LIVE_CONFIG_DIR" "$mod")"; seen="$LIVE_CONFIG_DIR/scv-live/.files-$mod"
  [[ -d "$dst" || -n "$force" ]] || return 0
  info="$(live_installed "$mod")" || { echo "LIVE: $mod failed state-unreadable"; return 1; }
  [[ -n "$info" ]] || { echo "LIVE: $mod failed not-installed"; return 1; }
  ver="${info%% *}"; src="${info#* }"
  [[ -d "$src" ]] || { echo "LIVE: $mod failed install-folder-missing"; return 1; }
  prev="$(cat "$seen" 2>/dev/null || true)"
  plan="$(live_copy_plan "$(live_listing "$src")" "$(live_listing "$dst")" "$prev")"
  if [[ -z "$plan" && -d "$dst" ]]; then echo "LIVE: $mod unchanged"; return 0; fi
  mkdir -p "$dst" && live_apply "$src" "$dst" "$plan" || { echo "LIVE: $mod failed write"; return 1; }
  live_listing "$src" | sed 's/^[^ ]* //' > "$seen"
  echo "LIVE: $mod synced $ver"
}

# @effect live_sync_all
# 이유: 고정 폴더가 있는 모드를 모두 맞춘다
# live_sync_all [<모드>] → LIVE: 줄들. 하나라도 실패하면 1.
live_sync_all() {
  local only=${1:-} d m rc=0
  for d in "$LIVE_CONFIG_DIR"/scv-live/*/; do
    [[ -d "$d" ]] || continue
    m="$(basename "$d")"
    [[ -z "$only" || "$only" == "$m" ]] || continue
    live_sync_one "$m" || rc=1
  done
  return $rc
}

# @effect live_native_dir
# 이유: 윈도우의 셸 경로를 프로그램이 읽는 경로로 바꾼다(cygpath)
# live_native_dir <폴더> → 설정 파일에 적을 경로
live_native_dir() {
  if [[ "$(live_sep_of "$(uname -s 2>/dev/null)")" == ';' ]] && command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s\n' "$1"; fi
}

# @effect live_write_settings
# 이유: 설정 파일을 고친다 — 두 줄 밖의 값이 그대로인지 확인한 뒤에만, 고치기 전 파일을 옆에 남기고
# live_write_settings <앞 글> <뒤 글> → 출력 없음. 뒤 글이 바른 JSON 이 아니거나 두 줄 밖의 값이 달라졌으면 쓰지 않고 1.
live_write_settings() {
  local file="$LIVE_CONFIG_DIR/settings.json" before=$1 after=$2 a b
  local f='del(.env[$d], .env[$w]) | if ((.env // {}) | length) == 0 then del(.env) else . end'
  a="$(printf '%s' "$before" | jq -S --arg d "$LIVE_DIRS_KEY" --arg w "$LIVE_WATCH_KEY" "$f" 2>/dev/null)" || return 1
  b="$(printf '%s' "$after" | jq -S --arg d "$LIVE_DIRS_KEY" --arg w "$LIVE_WATCH_KEY" "$f" 2>/dev/null)" || return 1
  [[ "$a" == "$b" ]] || return 1
  [[ "$before" == "$after" ]] && return 0
  mkdir -p "$LIVE_CONFIG_DIR" || return 1
  [[ -f "$file" ]] && { cp "$file" "$file.scv-live-backup" || return 1; }
  printf '%s\n' "$after" > "$file.scv-live-tmp" && mv -f "$file.scv-live-tmp" "$file"
}

# @effect live_env_state
# 이유: 설정 파일을 읽어 두 줄이 고정 폴더를 가리키는지 본다
# live_env_state <설정에 적는 폴더 경로> → on | off
live_env_state() {
  local file="$LIVE_CONFIG_DIR/settings.json" sep
  sep="$(live_sep_of "$(uname -s 2>/dev/null)")"
  if [[ -f "$file" ]] && jq -e --arg d "$LIVE_DIRS_KEY" --arg w "$LIVE_WATCH_KEY" --arg p "$1" --arg s "$sep" \
      '((.env[$d] // "") | split($s) | index($p)) != null and (.env[$w] // "") == "1"' "$file" >/dev/null 2>&1; then echo on; else echo off; fi
}

# @effect live_main
# 이유: 고정 폴더와 설정 파일을 읽고 고친다
live_main() {
  local op=${1:-status} mod=${2:-} dst text new sep native
  case "$op" in
    status|sync) ;;
    on|off) [[ -n "$mod" ]] || { echo 'usage: live.sh [status [<mod>] | on <mod> | sync [<mod>] | off <mod>]' >&2; return 2; } ;;
    *) echo 'usage: live.sh [status [<mod>] | on <mod> | sync [<mod>] | off <mod>]' >&2; return 2 ;;
  esac
  command -v jq >/dev/null 2>&1 || { echo "LIVE: ${mod:-all} failed jq-missing"; echo "NEXT: jq 를 설치한다 (/scv:install-deps)"; return 1; }
  sep="$(live_sep_of "$(uname -s 2>/dev/null)")"
  if [[ "$op" == sync ]]; then live_sync_all "$mod"; return $?; fi
  if [[ "$op" == status ]]; then
    local d m any=""
    for d in "$LIVE_CONFIG_DIR"/scv-live/*/; do
      [[ -d "$d" ]] || continue
      m="$(basename "$d")"; [[ -z "$mod" || "$mod" == "$m" ]] || continue
      dst="${d%/}"; any=1
      if [[ "$(live_env_state "$(live_native_dir "$dst")")" == on ]]; then echo "LIVE: $m on $dst"; else echo "LIVE: $m off"; fi
    done
    [[ -n "$any" || -z "$mod" ]] || echo "LIVE: $mod off"
    return 0
  fi
  dst="$(live_dir_of "$LIVE_CONFIG_DIR" "$mod")"; native="$(live_native_dir "$dst")"
  text="$(cat "$LIVE_CONFIG_DIR/settings.json" 2>/dev/null || true)"; [[ -n "$text" ]] || text='{}'
  if [[ "$op" == on ]]; then
    command -v "$LIVE_CLAUDE_BIN" >/dev/null 2>&1 || { echo "LIVE: $mod failed claude-cli-missing"; return 1; }
    if ! new="$(live_env_add "$text" "$native" "$sep")" || [[ -z "$new" ]] || ! printf '%s' "$new" | jq -e . >/dev/null 2>&1; then
      echo "LIVE: $mod failed settings-unreadable"
      echo "NEXT: 설정 파일($LIVE_CONFIG_DIR/settings.json)의 꼴을 읽지 못해 손대지 않았다 — 환경 칸(env)에 두 줄을 직접 더한 뒤 다시 실행한다: \"$LIVE_DIRS_KEY\": \"$native\" 와 \"$LIVE_WATCH_KEY\": \"1\""
      return 1
    fi
    local out
    out="$(live_sync_one "$mod" force)" || { printf '%s\n' "$out"; return 1; }
    if ! live_write_settings "$text" "$new"; then
      echo "LIVE: $mod failed settings-not-written"
      echo "NEXT: 설정 파일을 고치지 못했다 — 환경 칸(env)에 두 줄을 직접 더한다: \"$LIVE_DIRS_KEY\": \"$native\" 와 \"$LIVE_WATCH_KEY\": \"1\""
      return 1
    fi
    echo "LIVE: $mod on $dst"
    echo "NEXT: 세션을 한 번 새로 열면 그때부터 듣는다 — 그 뒤로는 업데이트가 열린 세션 모두에 입력 없이 적용된다"
    return 0
  fi
  # off
  if ! new="$(live_env_remove "$text" "$native" "$sep")" || [[ -z "$new" ]] || ! live_write_settings "$text" "$new"; then
    echo "LIVE: $mod failed settings-not-written"
    echo "NEXT: 설정 파일을 고치지 못했다 — 환경 칸(env)의 $LIVE_DIRS_KEY 에서 $native 를 직접 뺀다"
    return 1
  fi
  case "$dst" in */scv-live/?*) rm -rf "$dst"; rm -f "$LIVE_CONFIG_DIR/scv-live/.files-$mod" ;; esac
  echo "LIVE: $mod off"
  echo "NEXT: 새로 여는 세션부터 설치본이 돈다 — 열린 세션은 닫을 때까지 지금 읽어 둔 것으로 돈다"
}

# source 될 때는(모드 엔진 · 시험) 함수만 싣는다.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then live_main "$@"; exit $?; fi
