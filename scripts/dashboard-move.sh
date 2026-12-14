#!/usr/bin/env bash
# dashboard-move.sh — SCV 창(scv-dashboard)을 scv 와 같은 목록의 것 하나로 맞춘다.
#
# 왜: 대시보드는 예전에 따로 깔았다(scv-mods 목록). 이제 scv 의 목록에 대시보드가 있고 scv 가 그것을 의존으로 함께
# 설치한다. 옛 판을 깐 사람이 업데이트하면 두 판이 모두 켜진다(엔진은 같은 이름을 하나로 고르지 않는다 — 2.1.329 에서
# 측정). 그래서 업데이트 때 새 판을 먼저 설치하고, 그 뒤 옛 판을 삭제해 하나만 남긴다. 새 판 설치가 실패하면 옛 판을
# 지우지 않는다(대시보드가 0개가 되지 않게). 처음부터 새 판만 있는 사람에게는 설치 · 삭제 명령이 돌지 않는다.
# scv 의 목록에 대시보드 항목이 없는 버전에서는 아무것도 하지 않는다.
#
# 흐름(순수 단계는 가운데, 부수효과는 양 끝):
#   dash_read_installed · dash_read_listed(부수) → dash_copies(순수) → dash_move_plan(순수) → dash_run(부수)
#
# Usage:
#   dashboard-move.sh plan    [<scv 목록 이름>]  # 돌 명령만 보인다 (읽기만)
#   dashboard-move.sh apply   [<scv 목록 이름>]  # 옮기거나(옛 판이 있을 때) 새 판을 올린다 — /scv:mods · /scv:update
#   dashboard-move.sh move    [<scv 목록 이름>]  # 옛 판이 있을 때만 옮긴다 — 옛 버전의 업데이트가 새 넘김을 부를 때
#   dashboard-move.sh install [<scv 목록 이름>]  # /scv:mods-install scv-dashboard
#   dashboard-move.sh remove  [<scv 목록 이름>]  # /scv:mods-remove scv-dashboard — 어느 목록의 판이든 지운다
#   dashboard-move.sh bump-ref <marketplace.json> <버전>   # 대시보드 항목의 버전 · 태그를 바꾼다(릴리스용)
#   목록 이름을 빼면 이 스크립트 윗 폴더의 .claude-plugin/marketplace.json 의 name 을 쓴다.
#
# Env:
#   SCV_CLAUDE_BIN        claude 실행 파일 (기본 claude) — 시험용
#   SCV_MODS_MARKETPLACE  옛 판의 목록 출처 (기본 wookiya1364/scv-mods)
#
# Output (stdout, 한 줄에 하나):
#   DASHBOARD_STEP: <claude plugin 인자들> ok|fail
#   DASHBOARD: moved | updated | unchanged | none | skipped <이유> | failed <이유>
#
# Exit: 0 성공(할 일 없음 포함), 1 실패, 2 사용법 오류.

set -uo pipefail

DASH_MOD=scv-dashboard
DASH_CLAUDE_BIN="${SCV_CLAUDE_BIN:-claude}"
DASH_OLD_MKT="${SCV_MODS_MARKETPLACE:-wookiya1364/scv-mods}"; DASH_OLD_MKT="${DASH_OLD_MKT##*/}"; DASH_OLD_MKT="${DASH_OLD_MKT%.git}"
DASH_ROOT="$( cd "$( dirname "${BASH_SOURCE[0]}" )/.." && pwd )"

# 고정 폴더의 엔진 — 판을 옮긴 뒤 고정 폴더를 남은 판의 파일로 맞춘다.
# shellcheck source=live.sh
source "$DASH_ROOT/scripts/live.sh"

# ── 순수 단계 ────────────────────────────────────────────────────────────────

# @pure
# 역할: 설치 목록에서 대시보드 판을 골라 "<목록> <범위>" 줄로 낸다
# 종류: 고르기
# 예: ("scv-dashboard@scv-mods 0.34.0 user\nscv@scv-claude-code 0.124.0 user") → "scv-mods user"
# dash_copies <"<id> <버전> <범위>" 줄들> → "<목록> <범위>" 줄들
dash_copies() {
  printf '%s\n' "$1" | awk -v m="$DASH_MOD" 'NF { split($1, a, "@"); if (a[1] == m && a[2] != "") print a[2] " " ($3 == "" ? "-" : $3) }'
}

# @pure
# 역할: 옛 판 · 새 판의 자리를 보고 돌 claude plugin 명령을 정한다 — 새 판 설치가 먼저, 옛 판 삭제는 그 뒤
# 종류: 판정
# 예: ("scv-claude-code", "scv-mods", "scv-mods user") → "install scv-dashboard@scv-claude-code -s user\nuninstall scv-dashboard@scv-mods -s user"
# 예: ("scv-claude-code", "scv-mods", "scv-claude-code user") → "update scv-dashboard@scv-claude-code -s user"
# 예: ("scv-claude-code", "scv-mods", "scv-claude-code user\nscv-mods user") → "uninstall scv-dashboard@scv-mods -s user"
# dash_move_plan <새 목록> <옛 목록> <dash_copies 줄들> → 명령 줄들 (할 일 없으면 빈 출력)
dash_move_plan() {
  printf '%s\n' "$3" | awk -v new="$1" -v old="$2" -v m="$DASH_MOD" '
    NF { if ($1 == new) N[$2] = 1; else if ($1 == old) { O[$2] = 1; ko++; OK[ko] = $2 } }
    END {
      if (ko == 0) { for (s in N) u[++ku] = s; for (i = 1; i != ku + 1; i++) print "update " m "@" new (u[i] == "-" ? "" : " -s " u[i]); exit }
      for (i = 1; i != ko + 1; i++) if (!(OK[i] in N)) print "install " m "@" new (OK[i] == "-" ? "" : " -s " OK[i])
      for (i = 1; i != ko + 1; i++) print "uninstall " m "@" old (OK[i] == "-" ? "" : " -s " OK[i])
    }'
}

# @pure
# 역할: 대시보드를 새로 깔 때의 명령 — scv 목록의 판이 없으면 그것을 깔고, 옛 판이 있으면 그 뒤 지운다
# 종류: 판정
# 예: ("scv-claude-code", "scv-mods", "") → "install scv-dashboard@scv-claude-code"
# 예: ("scv-claude-code", "scv-mods", "scv-claude-code user") → ""
# dash_install_plan <새 목록> <옛 목록> <dash_copies 줄들> → 명령 줄들
dash_install_plan() {
  if printf '%s\n' "$3" | awk -v o="$2" -v n="$1" '$1 == o || $1 == n { f = 1 } END { exit !f }'; then
    dash_move_plan "$1" "$2" "$3" | grep -v '^update '
  else
    echo "install $DASH_MOD@$1"
  fi
  return 0
}

# @pure
# 역할: 돈 명령과 결과로 끝 줄을 정한다
# 종류: 조립
# 예: ("install x\nuninstall y", "") → "DASHBOARD: moved"
# 예: ("", "") → "DASHBOARD: unchanged"
# dash_result <명령 줄들> <실패한 명령|빈 값> → "DASHBOARD: …" 한 줄
dash_result() {
  if [[ -n "$2" ]]; then echo "DASHBOARD: failed ${2%% *}"
  elif printf '%s\n' "$1" | grep -q '^uninstall '; then echo "DASHBOARD: moved"
  elif printf '%s\n' "$1" | grep -q '^update '; then echo "DASHBOARD: updated"
  else echo "DASHBOARD: unchanged"; fi
}

# @pure
# 역할: marketplace.json 글에서 대시보드 항목의 버전과 태그만 새 버전으로 바꾼다 — 다른 글자는 그대로
# 종류: 바꾸기
# 예: ('… "name": "scv-dashboard", "version": "0.34.0", … "ref": "scv-dashboard--v0.34.0" …', "0.35.0") → 같은 글, 두 곳만 0.35.0
# dash_bump_ref <글> <버전> → 새 글
dash_bump_ref() {
  printf '%s' "$1" | DASH_VER="$2" awk -v m="\"name\": \"$DASH_MOD\"" '
    BEGIN { v = ENVIRON["DASH_VER"] }
    index($0, m) { inside = 1 }
    inside && /"version": "[^"]*"/ && !dv { sub(/"version": "[^"]*"/, "\"version\": \"" v "\""); dv = 1 }
    inside && /"ref": "[^"]*"/ && !dr { sub(/"ref": "[^"]*"/, "\"ref\": \"scv-dashboard--v" v "\""); dr = 1 }
    { print }'
}

# ── 부수효과 (양 끝) ─────────────────────────────────────────────────────────

# @effect dash_read_installed
# 이유: claude plugin list 를 실행해 설치된 플러그인을 읽는다
# dash_read_installed → "<id> <버전> <범위>" 줄들. 못 읽으면 1.
dash_read_installed() {
  local inst
  inst="$("$DASH_CLAUDE_BIN" plugin list --json 2>/dev/null)" || return 1
  printf '%s' "$inst" | jq -r '((if type == "object" then .installed else . end) // [])[]
    | "\(.id // "") \(.version // "unknown") \(.scope // "-")"' 2>/dev/null
}

# @effect dash_read_listed
# 이유: 받아 둔 scv 목록 파일을 읽어 대시보드 항목이 있는지 본다
# dash_read_listed <목록 이름> → 있으면 0, 없거나 못 읽으면 1
dash_read_listed() {
  local loc
  loc="$("$DASH_CLAUDE_BIN" plugin marketplace list --json 2>/dev/null \
    | jq -r --arg n "$1" '.[] | select(.name == $n) | .installLocation // empty' 2>/dev/null)"
  [[ -n "$loc" && -f "$loc/.claude-plugin/marketplace.json" ]] || return 1
  jq -e --arg m "$DASH_MOD" 'any((.plugins // [])[]; .name == $m)' "$loc/.claude-plugin/marketplace.json" >/dev/null 2>&1
}

# @effect dash_store_copy
# 이유: 옛 판이 모아 둔 값($.store — 갤러리 · 설정)을 새 판의 파일로 복사한다. 엔진은 설치 이름(<모드>@<목록>)마다
#   파일을 따로 두어(plugins/store/<모드>_<목록>-<이름의 sha256 앞 12자>.json — 2.1.329 에서 확인), 그대로면 새 판이 빈
#   값으로 시작한다. 새 판의 파일이 이미 있으면 덮지 않는다.
# dash_store_copy <옛 목록> <새 목록> → 출력 없음
dash_store_copy() {
  local dir="$LIVE_CONFIG_DIR/plugins/store" from to
  from="$dir/${DASH_MOD}_$1-$(dash_sha12 "$DASH_MOD@$1").json"; to="$dir/${DASH_MOD}_$2-$(dash_sha12 "$DASH_MOD@$2").json"
  [[ -f "$from" && ! -e "$to" ]] || return 0
  cp "$from" "$to.scv-tmp" 2>/dev/null && mv -f "$to.scv-tmp" "$to" 2>/dev/null || rm -f "$to.scv-tmp"
  return 0
}

# @effect dash_sha12
# 이유: 글의 sha256 을 셈하는 프로그램(shasum · sha256sum)을 돌린다
# dash_sha12 <글> → sha256 16진 앞 12자
dash_sha12() {
  if command -v shasum >/dev/null 2>&1; then printf '%s' "$1" | shasum -a 256 | cut -c1-12
  else printf '%s' "$1" | sha256sum | cut -c1-12; fi
}

# @effect dash_run
# 이유: claude plugin 명령을 차례로 돈다 — 설치가 실패하면 그 뒤(옛 판 삭제)는 돌지 않는다
# dash_run <명령 줄들> → DASHBOARD_STEP: 줄들, 끝에 "FAILED <명령>"(실패했을 때)
dash_run() {
  local step out
  while IFS= read -r step; do
    [[ -n "$step" ]] || continue
    # shellcheck disable=SC2086 # 단계는 공백으로 나뉜 인자다(값에 공백 없음).
    if out="$("$DASH_CLAUDE_BIN" plugin $step 2>&1)"; then echo "DASHBOARD_STEP: $step ok"
    else echo "DASHBOARD_STEP: $step fail"; echo "FAILED $step"; return 1; fi
  done <<<"$1"
  return 0
}

# ── 진입 ────────────────────────────────────────────────────────────────────

# @effect dash_wait_update
# 이유: 프로세스 목록을 읽고 기다린다
# dash_wait_update <옛 폴더> → 그 폴더의 update.sh 가 끝날 때까지(최대 DASH_WAIT_MAX 초) 기다린다.
#   옛 업데이트는 넘김 판정 뒤에 옛 모드 단계를 돌며 옛 판(@scv-mods)을 찾는다 — 그 전에 지우면 결과 끝에
#   "실패" 한 줄이 남는다(0.123.3). 그래서 옮기기는 옛 업데이트가 끝난 뒤에 한다.
#   pgrep 은 쓰지 않는다 — macOS(BSD) 의 pgrep 은 부른 쪽의 조상 프로세스를 빼고 찾는데, 옛 업데이트가 바로 그 조상이다.
#   찾을 글은 환경으로 넘겨 awk 자신의 명령 줄에 나오지 않게 한다.
dash_wait_update() {
  local n=0 max=${DASH_WAIT_MAX:-170}
  while ps ax -o command= 2>/dev/null | DASH_P="$1/scripts/update.sh" awk 'index($0, ENVIRON["DASH_P"]) { f = 1 } END { exit !f }' \
        && (( n < max )); do sleep 1; n=$((n + 1)); done
  return 0
}

# @effect dash_main
# 이유: 설치 상태를 읽고 명령을 돌린 뒤 고정 폴더를 남은 판으로 맞춘다
dash_main() {
  local op=${1:-plan}
  case "$op" in
    bump-ref)
      [[ -f "${2:-}" && -n "${3:-}" ]] || { echo 'usage: dashboard-move.sh bump-ref <marketplace.json> <version>' >&2; return 2; }
      local text; text="$(cat "$2")"; dash_bump_ref "$text" "$3" > "$2.tmp" && mv -f "$2.tmp" "$2"
      return $? ;;
    move-after)
      # 넘김 판정이 뒤에서 띄운다: 옛 업데이트가 끝나기를 기다린 뒤 move 와 같다.
      [[ -n "${2:-}" ]] || return 2
      dash_wait_update "$2"; dash_main move; return $? ;;
    plan|apply|move|install|remove) ;;
    *) echo 'usage: dashboard-move.sh plan|apply|move|install|remove [<marketplace>] | move-after <old folder> | bump-ref <marketplace.json> <version>' >&2; return 2 ;;
  esac
  local mkt=${2:-}
  [[ -n "$mkt" ]] || mkt="$(jq -r '.name // empty' "$DASH_ROOT/.claude-plugin/marketplace.json" 2>/dev/null)"
  command -v jq >/dev/null 2>&1 || { echo "DASHBOARD: skipped jq-missing"; return 0; }
  command -v "$DASH_CLAUDE_BIN" >/dev/null 2>&1 || { echo "DASHBOARD: skipped claude-cli-missing"; return 0; }
  [[ -n "$mkt" ]] || { echo "DASHBOARD: skipped marketplace-unknown"; return 0; }
  dash_read_listed "$mkt" || { echo "DASHBOARD: skipped not-listed"; return 0; }
  local inst copies steps out failed=""
  inst="$(dash_read_installed)" || { echo "DASHBOARD: failed state-unreadable"; return 1; }
  copies="$(dash_copies "$inst")"
  case "$op" in
    install) steps="$(dash_install_plan "$mkt" "$DASH_OLD_MKT" "$copies")" ;;
    remove)  steps="$(printf '%s\n' "$copies" | awk -v m="$DASH_MOD" 'NF { print "uninstall " m "@" $1 ($2 == "-" ? "" : " -s " $2) }')" ;;
    *)       [[ -n "$copies" ]] || { echo "DASHBOARD: none"; return 0; }
             steps="$(dash_move_plan "$mkt" "$DASH_OLD_MKT" "$copies")" ;;
  esac
  # move: 옛 판이 있을 때만 돈다 — 새 판만 있는 사람에게는 아무 명령도 돌지 않는다.
  if [[ "$op" == move ]] && ! printf '%s\n' "$steps" | grep -q '^uninstall '; then echo "DASHBOARD: unchanged"; return 0; fi
  if [[ "$op" == plan ]]; then printf '%s\n' "$steps" | awk 'NF { print "DASHBOARD_PLAN: " $0 }'; return 0; fi
  [[ -n "$steps" ]] || { echo "DASHBOARD: unchanged"; return 0; }
  # 새 판을 깔거나 올리기 전에 scv 목록을 새로 받는다 — 받아 둔 옛 목록이면 옛 태그를 깐다.
  if printf '%s\n' "$steps" | grep -qE '^(install|update) '; then
    "$DASH_CLAUDE_BIN" plugin marketplace update "$mkt" >/dev/null 2>&1 || true
  fi
  # 옛 판을 지우는 길이면, 지우기 전에 옛 판이 모아 둔 값을 새 판의 자리로 옮겨 둔다.
  [[ "$op" != remove ]] && printf '%s\n' "$steps" | grep -q "^uninstall $DASH_MOD@$DASH_OLD_MKT" && dash_store_copy "$DASH_OLD_MKT" "$mkt"
  out="$(dash_run "$steps")" || failed="$(printf '%s\n' "$out" | sed -n 's/^FAILED //p' | tail -1)"
  printf '%s\n' "$out" | grep -v '^FAILED ' | grep -v '^$'
  dash_result "$steps" "$failed"
  [[ -z "$failed" ]] || return 1
  # 고정 폴더(있을 때만)를 남은 판의 파일로 맞춘다 — 열린 세션이 스스로 다시 읽는다.
  [[ "$op" == remove ]] || live_sync_all "$DASH_MOD" || true
  return 0
}

# source 될 때는(시험) 함수만 싣는다.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then dash_main "$@"; exit $?; fi
