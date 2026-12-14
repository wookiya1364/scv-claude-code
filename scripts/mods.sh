#!/usr/bin/env bash
# mods.sh — /scv:mods · /scv:mods-install · /scv:mods-remove 의 엔진: SCV 모드 업데이트 · 목록 · 설치 · 삭제.
#
# 모드(예: scv-dashboard — 데스크톱 앱의 SCV 칸)는 별도 마켓(기본 wookiya1364/scv-mods, 공개 — 로그인 없이 설치)에서 오는 Claude Code
# 플러그인이다. 사람이 기억해야 했던 일 — 마켓 추가 · 설치 · 마켓 갱신 + 업데이트 두 줄 · 인증 · 다시 불러오기 — 을
# 한 명령으로 묶는다. 바꾸는 일은 모두 Claude Code CLI(`claude plugin …`)로만 하고 ~/.claude/plugins 를 직접 고치지
# 않는다. 프로젝트 파일은 건드리지 않는다.
#
# 흐름(순수 단계는 가운데, 부수효과는 양 끝):
#   read_state(부수) → mods_plan(순수) → run_steps(부수) → read_state(부수) → mods_summary(순수)
#
# Usage (사람은 인자를 치지 않는다 — 스킬이 선택 창에서 고른 이름을 넘긴다):
#   mods.sh                 # /scv:mods — 설치된 모드 전부 업데이트, 그다음 목록
#   mods.sh list            # 목록만 (아무것도 바꾸지 않음)
#   mods.sh candidates      # /scv:mods-install 의 보기: 설치 가능한 모드 (마켓이 없으면 먼저 추가)
#   mods.sh install <mod>
#   mods.sh update  [<mod>]
#   mods.sh remove  <mod>
#
# Env:
#   SCV_MODS_MARKETPLACE  마켓 출처 (기본 wookiya1364/scv-mods). 마켓 이름은 마지막 경로 조각.
#   SCV_CLAUDE_BIN        claude 실행 파일 (기본 claude) — 시험용.
#
# Output (stdout, parseable, 한 줄에 하나):
#   MODS_MARKETPLACE: <name> (<source>) present|absent
#   MOD: <name> installed <version>|available
#   STEP: <claude plugin 인자들> ok|fail
#   RESULT: <name> installed <ver> | updated <old> -> <new> | up-to-date <ver> | removed | failed <reason>
#           (같은 모드가 두 범위 이상에 깔려 있으면 범위마다 한 줄, 끝에 " [<범위>]" — 0.94.1+)
#           | renamed <new> | gone          (새로고침 때 새로 받은 마켓에 없는 모드 — 업데이트하지 않는다)
#   NEXT: <할 일 한 줄>                    (인증 · 다시 불러오기)
#
# Exit: 0 성공, 1 실패(단계 실패 · 상태를 못 읽음), 2 사용법 오류.

set -uo pipefail

CLAUDE_BIN="${SCV_CLAUDE_BIN:-claude}"
MKT_SOURCE="${SCV_MODS_MARKETPLACE:-wookiya1364/scv-mods}"
MKT_NAME="${MKT_SOURCE##*/}"; MKT_NAME="${MKT_NAME%.git}"
MODS_ROOT="$( cd "$( dirname "${BASH_SOURCE[0]}" )/.." && pwd )"

# 고정 폴더의 엔진 — 업데이트 뒤 고정 폴더에 놓인 모드를 새 버전의 파일로 맞춘다(열린 세션이 스스로 다시 읽는다).
# shellcheck source=live.sh
source "$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )/live.sh"

usage() { echo 'usage: mods.sh [list | candidates | install <mod> | update [<mod>] | remove <mod>]' >&2; exit 2; }

# ── 순수 단계 ────────────────────────────────────────────────────────────────

# mods_update_lines <installed_lines> <mkt_name> [<mod>] → "update <mod>@<mkt>[ -s <범위>]" 줄들
#   한 범위에만 깔린 모드는 범위 없이 한 줄(지금까지와 같은 명령). 두 범위 이상에 깔려 있으면 범위마다 한 줄 —
#   범위 없이 부르면 명령줄이 한쪽만 고르기 때문이다.
mods_update_lines() {
  printf '%s\n' "$1" | awk -v n="$2" -v only="${3:-}" '
    NF && (only == "" || $1 == only) { c[$1]++; k++; M[k] = $1; S[k] = $3 }
    END { for (i = 1; i != k + 1; i++) {
            if (c[M[i]] != 1 && S[i] != "" && S[i] != "-") print "update " M[i] "@" n " -s " S[i]
            else if (!seen[M[i]]++) print "update " M[i] "@" n } }'
}

# mods_plan <op> <mod> <mkt_name> <mkt_source> <mkt_present:0|1> <installed_lines>
#   installed_lines: "<mod> <version> [<범위>]" 줄들 (이 마켓의 설치된 모드 — 범위가 다르면 줄도 따로)
#   → stdout: 실행할 claude plugin 인자 줄들 (탭 없이 공백 구분, 순서대로)
mods_plan() {
  local op=$1 mod=$2 name=$3 src=$4 present=$5 installed=$6
  local has_mod=0
  if [[ -n "$mod" ]] && printf '%s\n' "$installed" | awk -v m="$mod" '$1 == m { f = 1 } END { exit !f }'; then has_mod=1; fi
  case "$op" in
    list) return 0 ;;
    install)
      if [[ $present -eq 0 ]]; then echo "marketplace add $src"; fi
      if [[ $has_mod -eq 1 ]]; then
        echo "marketplace update $name"; mods_update_lines "$installed" "$name" "$mod"
      else
        [[ $present -eq 1 ]] && echo "marketplace update $name"
        echo "install $mod@$name"
      fi ;;
    update)
      [[ $present -eq 1 ]] || return 0
      echo "marketplace update $name"
      if [[ -n "$mod" ]]; then
        [[ $has_mod -eq 1 ]] && mods_update_lines "$installed" "$name" "$mod"
      else
        mods_update_lines "$installed" "$name"
      fi ;;
    remove)
      [[ $has_mod -eq 1 ]] && echo "uninstall $mod@$name" ;;
  esac
  return 0
}

# mods_split <installed_lines> <catalog_lines>
#   catalog_lines: "plugin <name>" · "rename <old> <new>" 줄들 (받아 둔 마켓 목록). 비어 있으면(못 읽음) 전부 keep.
#   → stdout: "keep <mod> <version>" · "renamed <mod> <new>" · "gone <mod>" 줄들
mods_split() {
  local installed=$1 catalog=$2
  if [[ -z "$catalog" ]]; then printf '%s\n' "$installed" | awk 'NF { print "keep " $0 }'; return 0; fi
  # 여러 줄 값은 -v 대신 환경으로 넘긴다 — BSD awk 는 -v 값의 줄바꿈을 거부한다.
  printf '%s\n' "$installed" | MODS_CAT="$catalog" awk '
    BEGIN { n = split(ENVIRON["MODS_CAT"], L, "\n"); for (i = 1; i <= n; i++) { split(L[i], f, " ")
              if (f[1] == "plugin") p[f[2]] = 1; else if (f[1] == "rename") r[f[2]] = f[3] } }
    NF { if ($1 in p) print "keep " $0; else if ($1 in r) print "renamed " $1 " " r[$1]; else print "gone " $1 }'
}

# mods_moved <split_lines> <installed_after_lines> → 마켓에서 빠진 모드의 RESULT: / NEXT: 줄들
mods_moved() {
  local split=$1 after=$2 line kind m new need=0
  while IFS= read -r line; do
    read -r kind m new <<<"$line"
    case "$kind" in
      renamed) echo "RESULT: $m renamed $new"
               printf '%s\n' "$after" | awk -v n="$new" '$1 == n { f = 1 } END { exit !f }' || need=1 ;;
      gone)    echo "RESULT: $m gone"; need=1 ;;
    esac
  done <<<"$split"
  if [[ $need -eq 1 ]]; then
    echo "NEXT: 마켓에서 이름이 바뀌었거나 빠진 모드다 — /scv:mods-install 로 새 모드를 설치하고, 목록에 옛 모드가 남아 있으면 /scv:mods-remove 로 지운다"
  fi
  return 0
}

# mods_drop_moved <installed_lines> <split_lines> → 옮겨진(renamed · gone) 모드를 뺀 설치 줄들
mods_drop_moved() {
  printf '%s\n' "$1" | MODS_SPLIT="$2" awk '
    BEGIN { n = split(ENVIRON["MODS_SPLIT"], L, "\n"); for (i = 1; i <= n; i++) { split(L[i], f, " "); if (f[1] == "renamed" || f[1] == "gone") d[f[2]] = 1 } }
    NF && !($1 in d)'
}

# mods_summary <op> <mod> <before_lines> <after_lines> <failed_step> <fail_text>
#   before/after: "<mod> <version> [<범위>]" 줄들. failed_step 이 비어 있지 않으면 실패.
#   설치 · 업데이트 결과는 범위별로 견준다 — 한 모드가 두 범위 이상에 있으면 줄 끝에 " [<범위>]" 를 붙인다.
#   → stdout: RESULT: / NEXT: 줄들
mods_summary() {
  local op=$1 mod=$2 before=$3 after=$4 failed=$5 ftext=$6
  local targets m old new
  if [[ -n "$failed" ]]; then
    echo "RESULT: ${mod:-all} failed $failed"
    # 마켓 단계는 저장소를 받는다 — 'not found' 도 권한 없음일 수 있다. 모드 단계의 'not found' 는 마켓에 그
    # 이름이 없다는 뜻(이름이 바뀌었거나 빠짐)이라 인증 안내가 원인과 맞지 않는다.
    local auth='auth|permission denied|could not read|403|terminal prompts disabled'
    if [[ "$failed" != marketplace* ]] && ! printf '%s' "$ftext" | grep -qiE "$auth" \
        && printf '%s' "$ftext" | grep -qiE 'not found'; then
      echo "NEXT: ${failed#* } 은(는) 모드 마켓에 없다 — 이름이 바뀌었거나 빠졌다: /scv:mods-install 로 새 모드를 설치하고, 목록에 옛 모드가 남아 있으면 /scv:mods-remove 로 지운다"
    elif printf '%s' "$ftext" | grep -qiE "$auth|not found|404|repository"; then
      echo "NEXT: 모드 마켓($MKT_SOURCE)을 읽지 못했다 — 비공개 마켓이면 이 컴퓨터에 github 읽기 권한을 준다: gh auth login 다음 gh auth setup-git (또는 SSH 키), 그 뒤 다시 실행"
    fi
    return 0
  fi
  [[ "$op" == list ]] && return 0
  if [[ -n "$mod" ]]; then targets="$mod"; else targets="$(printf '%s\n' "$before" | awk 'NF && !s[$1]++ { print $1 }')"; fi
  if [[ -z "$targets" ]]; then echo "RESULT: none (설치된 모드 없음)"; return 0; fi
  for m in $targets; do
    old="$(printf '%s\n' "$before" | awk -v m="$m" '$1 == m { print $2 }')"
    new="$(printf '%s\n' "$after"  | awk -v m="$m" '$1 == m { print $2 }')"
    case "$op" in
      remove)
        if [[ -z "$old" ]]; then echo "RESULT: $m not-installed"
        elif [[ -z "$new" ]]; then echo "RESULT: $m removed"
        else echo "RESULT: $m failed still-installed"; fi ;;
      install|update)
        MODS_BEFORE="$before" MODS_AFTER="$after" awk -v m="$m" -v op="$op" '
          function note(line, into,   f, s) {
            split(line, f, " "); if (f[1] != m) return
            s = (f[3] == "") ? "-" : f[3]
            if (!(s in ord)) { k++; ord[s] = k; S[k] = s }
            if (into == "old") old[s] = f[2]; else new[s] = f[2]
          }
          BEGIN {
            n = split(ENVIRON["MODS_BEFORE"], B, "\n"); for (i = 1; i != n + 1; i++) note(B[i], "old")
            n = split(ENVIRON["MODS_AFTER"], A, "\n");  for (i = 1; i != n + 1; i++) note(A[i], "new")
            if (!k) {
              if (op == "update") print "RESULT: " m " not-installed (설치: /scv:mods-install)"
              else print "RESULT: " m " failed not-installed-after-run"
              exit
            }
            for (i = 1; i != k + 1; i++) {
              s = S[i]; tag = (k != 1 && s != "-") ? " [" s "]" : ""
              if (!(s in new)) print "RESULT: " m " failed not-installed-after-run" tag
              else if (!(s in old)) print "RESULT: " m " installed " new[s] tag
              else if (old[s] == new[s]) print "RESULT: " m " up-to-date " new[s] tag
              else print "RESULT: " m " updated " old[s] " -> " new[s] tag
            }
          }' ;;
    esac
  done
  if [[ "$(printf '%s\n' "$before" | awk 'NF' | sort)" != "$(printf '%s\n' "$after" | awk 'NF' | sort)" ]]; then
    echo "NEXT: 열린 세션에서 /reload-plugins 를 실행하거나 새 세션을 연다 — 그래야 바뀐 모드가 돈다"
  fi
}

# ── 부수효과 (양 끝) ─────────────────────────────────────────────────────────

# plugin_lines <claude plugin list --json 출력> <고르기> <지금 폴더(줄바꿈으로 여럿)> → "<이름> <버전> <범위|->" 줄들
#   고르기: "=<id>" 는 그 id 하나, "@<마켓>" 은 그 마켓의 플러그인 전부.
#   project · local 범위 설치본은 그 프로젝트 폴더가 지금 폴더(또는 그 윗 폴더)일 때만 싣는다 — 목록에는 다른 프로젝트의
#   설치본도 함께 나오지만(2.1.322 에서 확인) 명령줄이 닿는 것은 지금 프로젝트뿐이다. 지금 폴더는 here_dirs 가 낸다.
#   /scv:update 의 엔진(update.sh)도 이 함수를 쓴다.
plugin_lines() {
  printf '%s' "$1" | jq -r --arg pick "$2" --arg here "$3" '
    (if type == "object" then .installed else . end) // []
    | .[] | (.id // "") as $id
    | select(if ($pick | startswith("=")) then $id == ($pick | ltrimstr("=")) else ($id | endswith($pick)) end)
    | (.scope // "") as $s | (.projectPath // "") as $pp
    | select(((($s == "project") or ($s == "local")) | not) or ($pp == "")
             or any($here | split("\n")[]; . == $pp or startswith($pp + "/")))
    | "\($id | sub("@.*$"; "")) \(.version // "unknown") \(if $s == "" then "-" else $s end)"' 2>/dev/null
}

# here_dirs → 지금 폴더를 적힌 그대로와 실제 경로(심볼릭 링크를 푼 것)로 한 줄씩 — 설치 기록은 어느 쪽으로도 적힐 수 있다.
here_dirs() { printf '%s\n%s' "$PWD" "$(pwd -P)"; }

# read_state → stdout 첫 줄 present(0|1), 이후 "<mod> <version> <범위|->" 줄들. 실패 시 1.
read_state() {
  local mk inst
  mk="$("$CLAUDE_BIN" plugin marketplace list --json 2>/dev/null)" || return 1
  inst="$("$CLAUDE_BIN" plugin list --json 2>/dev/null)" || return 1
  printf '%s' "$mk" | jq -e 'type == "array"' >/dev/null 2>&1 || return 1
  if printf '%s' "$mk" | jq -e --arg n "$MKT_NAME" 'any(.[]; .name == $n)' >/dev/null 2>&1; then echo 1; else echo 0; fi
  plugin_lines "$inst" "@$MKT_NAME" "$(here_dirs)"
}

# read_catalog → 받아 둔 마켓 목록의 "plugin <name>" · "rename <old> <new>" 줄들 (읽기만 — 못 읽으면 빈 출력)
read_catalog() {
  local loc
  loc="$("$CLAUDE_BIN" plugin marketplace list --json 2>/dev/null \
    | jq -r --arg n "$MKT_NAME" '.[] | select(.name == $n) | .installLocation // empty' 2>/dev/null)"
  [[ -n "$loc" && -f "$loc/.claude-plugin/marketplace.json" ]] || return 0
  jq -r '((.plugins // [])[] | "plugin \(.name)"), ((.renames // {}) | to_entries[] | "rename \(.key) \(.value)")' \
    "$loc/.claude-plugin/marketplace.json" 2>/dev/null
}

# read_available → "<mod>" 줄들 (이 마켓에서 설치 가능한, 아직 안 깐 모드)
#   다른 목록에서 깐 같은 이름(scv 가 함께 깐 대시보드 — 0.123.3+)도 깐 것으로 본다 — 두 벌이 되지 않게.
read_available() {
  "$CLAUDE_BIN" plugin list --json --available 2>/dev/null \
    | jq -r --arg n "$MKT_NAME" '[(.installed // [])[] | (.id // "") | sub("@.*$"; "")] as $have
        | (.available // [])[] | select(.marketplaceName == $n) | .name | select(. as $m | $have | index($m) | not)' 2>/dev/null
}

# @effect read_home_dashboard
# 이유: claude plugin list 를 실행해 scv 목록에서 깐 대시보드를 읽는다
# read_home_dashboard → "scv-dashboard <버전> <범위|->" 줄들 (scv 목록에 대시보드가 없거나 깔리지 않았으면 빈 출력)
read_home_dashboard() {
  local home
  home="$(jq -r '.name // empty' "$MODS_ROOT/.claude-plugin/marketplace.json" 2>/dev/null)"
  [[ -n "$home" && "$home" != "$MKT_NAME" ]] || return 0
  plugin_lines "$("$CLAUDE_BIN" plugin list --json 2>/dev/null)" "=scv-dashboard@$home" "$(here_dirs)"
}

# @effect run_dashboard
# 이유: 대시보드 엔진(dashboard-move.sh)을 돌린다 — scv 목록에 대시보드가 없는 버전에서는 아무 줄도 내지 않는다
# run_dashboard <op> → DASHBOARD 줄들. 엔진의 종료 코드를 그대로 돌려준다.
run_dashboard() {
  local out rc=0
  out="$(SCV_CLAUDE_BIN="$CLAUDE_BIN" "${BASH:-bash}" "$MODS_ROOT/scripts/dashboard-move.sh" "$1" 2>&1)" || rc=$?
  printf '%s\n' "$out" | grep -qE '^DASHBOARD: skipped' && return 0
  [[ -n "$out" ]] && printf '%s\n' "$out"
  return $rc
}

# print_list <present> <installed_lines> → MOD: 줄들
print_list() {
  MODS_LINES="$2" awk 'BEGIN { n = split(ENVIRON["MODS_LINES"], L, "\n")
      for (i = 1; i != n + 1; i++) { split(L[i], f, " "); if (f[1] != "") c[f[1]]++ }
      for (i = 1; i != n + 1; i++) { split(L[i], f, " "); if (f[1] == "") continue
        print "MOD: " f[1] " installed " f[2] ((c[f[1]] != 1 && f[3] != "" && f[3] != "-") ? " [" f[3] "]" : "") } }'
  if [[ $1 -eq 1 ]]; then read_available | awk 'NF { print "MOD: " $1 " available" }'
  else echo "NEXT: 모드 마켓이 아직 없다 — 설치: /scv:mods-install"; fi
}

# ── 진입 ────────────────────────────────────────────────────────────────────

main() {
  local op=${1:-refresh} mod=${2:-}
  case "$op" in
    refresh|list|candidates) ;;
    install|remove) [[ -n "$mod" ]] || usage ;;
    update) ;;
    *) usage ;;
  esac
  command -v jq >/dev/null 2>&1 || { echo "RESULT: ${mod:-all} failed jq-missing"; echo "NEXT: jq 를 설치한다 (/scv:install-deps)"; return 1; }
  command -v "$CLAUDE_BIN" >/dev/null 2>&1 || { echo "RESULT: ${mod:-all} failed claude-cli-missing"; return 1; }

  local state present before
  state="$(read_state)" || { echo "RESULT: ${mod:-all} failed state-unreadable"; echo "NEXT: claude plugin list --json 이 읽히지 않는다 — Claude Code 버전을 확인한다"; return 1; }
  present="$(printf '%s\n' "$state" | sed -n 1p)"
  before="$(printf '%s\n' "$state" | sed -n '2,$p')"
  echo "MODS_MARKETPLACE: $MKT_NAME ($MKT_SOURCE) $([[ $present -eq 1 ]] && echo present || echo absent)"

  if [[ "$op" == list ]]; then
    print_list "$present" "$(printf '%s\n%s' "$before" "$(read_home_dashboard)")"
    return 0
  fi
  # 대시보드는 scv 목록에 있으면 거기서 깔고 지운다 — 모드 목록에서 또 깔면 두 벌이 된다(0.123.3+).
  if [[ "$mod" == scv-dashboard && ( "$op" == install || "$op" == remove ) ]]; then
    local dout drc=0 dbefore dafter
    dbefore="$(printf '%s\n%s' "$(printf '%s\n' "$before" | awk '$1 == "scv-dashboard"')" "$(read_home_dashboard)" | awk 'NF')"
    dout="$(run_dashboard "$op")" || drc=1
    if [[ -n "$dout" ]]; then
      printf '%s\n' "$dout"
      dafter="$(printf '%s\n%s' "$(read_state | sed -n '2,$p' | awk '$1 == "scv-dashboard"')" "$(read_home_dashboard)" | awk 'NF')"
      if [[ $drc -ne 0 ]]; then mods_summary "$op" "$mod" "" "" "$(printf '%s\n' "$dout" | sed -n 's/^DASHBOARD_STEP: \(.*\) fail$/\1/p' | tail -1)" ""
      else mods_summary "$op" "$mod" "$dbefore" "$dafter" "" ""; fi
      return $drc
    fi
  fi
  if [[ "$op" == candidates ]]; then
    # 마켓이 있어도 새로 받는다 — 받아 둔 옛 목록에서 고르면 새 모드 · 바뀐 이름이 보이지 않는다.
    local first="marketplace update $MKT_NAME"
    [[ $present -eq 1 ]] || first="marketplace add $MKT_SOURCE"
    # shellcheck disable=SC2086 # 단계는 공백으로 나뉜 인자다(값에 공백 없음).
    if out="$("$CLAUDE_BIN" plugin $first 2>&1)"; then echo "STEP: $first ok"
    else echo "STEP: $first fail"; mods_summary install "" "" "" "$first" "$out"; return 1; fi
    read_available | awk 'NF { print "MOD: " $1 " available" }'
    return 0
  fi
  local relist=""
  if [[ "$op" == refresh ]]; then op=update; relist=1; fi

  local steps step out failed="" ftext="" split="" kept="$before"
  steps="$(mods_plan "$op" "$mod" "$MKT_NAME" "$MKT_SOURCE" "$present" "$before")"
  if [[ "$op" == update && $present -eq 1 ]]; then
    # 마켓을 먼저 새로 받고, 새 목록에 없는 모드(이름이 바뀌었거나 빠짐)는 업데이트하지 않는다.
    if out="$("$CLAUDE_BIN" plugin marketplace update "$MKT_NAME" 2>&1)"; then echo "STEP: marketplace update $MKT_NAME ok"
    else echo "STEP: marketplace update $MKT_NAME fail"; mods_summary "$op" "$mod" "$before" "" "marketplace update $MKT_NAME" "$out"; return 1; fi
    split="$(mods_split "$before" "$(read_catalog)")"
    kept="$(printf '%s\n' "$split" | awk '$1 == "keep" { sub(/^keep /, ""); print }')"
    if [[ -n "$mod" ]] && ! printf '%s\n' "$kept" | awk -v m="$mod" '$1 == m { f = 1 } END { exit !f }'; then
      split="$(printf '%s\n' "$split" | awk -v m="$mod" '$2 == m')"
    fi
    steps="$(mods_plan "$op" "$mod" "$MKT_NAME" "$MKT_SOURCE" "$present" "$kept" | grep -v '^marketplace ')"
  fi
  while IFS= read -r step; do
    [[ -n "$step" ]] || continue
    # shellcheck disable=SC2086 # 단계는 공백으로 나뉜 인자다(값에 공백 없음).
    if out="$("$CLAUDE_BIN" plugin $step 2>&1)"; then echo "STEP: $step ok"
    else echo "STEP: $step fail"; failed="$step"; ftext="$out"; break; fi
  done <<<"$steps"

  local after=""
  if [[ -z "$failed" ]]; then
    after="$(read_state | sed -n '2,$p')"
  fi
  local moved=""
  [[ -n "$split" && -z "$failed" ]] && moved="$(mods_moved "$split" "$after")"
  # 옮겨진 모드만 있었으면 "설치된 모드 없음" 대신 그 결과만 낸다.
  local sum="" live=""
  if [[ -n "$failed" || -n "$kept" || -z "$moved" ]]; then
    sum="$(mods_summary "$op" "$mod" "$kept" "$(mods_drop_moved "$after" "$split")" "$failed" "$ftext")"
  fi
  # 고정 폴더가 있는 모드는 새 버전의 파일로 맞춘다 — 올라간 모드가 모두 맞춰졌으면 "다시 불러오라"는 안내를 내지 않는다.
  if [[ "$op" == update && -z "$failed" ]]; then live="$(live_sync_all "$mod")" || true; fi
  [[ -n "$sum" ]] && live_next_filter "$sum" "$live"
  [[ -n "$live" ]] && printf '%s\n' "$live"
  [[ -n "$moved" ]] && printf '%s\n' "$moved"
  [[ -z "$failed" ]] || return 1
  # scv 목록의 대시보드: 옛 판(모드 목록)이 있으면 새 판을 깔고 옛 판을 지워 하나만 남기고, 없으면 새 판을 올린다.
  local drc=0
  if [[ "$op" == update && ( -z "$mod" || "$mod" == scv-dashboard ) ]]; then run_dashboard apply || drc=1; fi
  if [[ -n "$relist" ]]; then print_list "$present" "$(printf '%s\n%s' "$(read_state | sed -n '2,$p')" "$(read_home_dashboard)")"; fi
  return $drc
}

# source 될 때는(시험) 함수만 싣는다.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then main "$@"; exit $?; fi
