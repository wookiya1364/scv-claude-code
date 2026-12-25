#!/usr/bin/env bash
# Workspace guard — deny writes that no SCV action accounts for.
#
# Contract: core/contracts/guard.md. Read it before changing any rule here; the
# consistency test in the repo's tests/ reads the same file and fails when this
# script and the shipped documents disagree.
#
# Registration is the wrapper's job. It passes SCV_GUARD_MODE per hook entry so
# this file never names a host, an event, or a tool:
#
#   SCV_GUARD_MODE=mint        an action is starting — record a receipt, never deny
#   SCV_GUARD_MODE=gate-write  an editor-style write — may deny
#   SCV_GUARD_MODE=gate-bash   a shell command — mints on an action script, else may deny
#   SCV_GUARD_MODE=gate-any    any tool (0.80.0+) — the rules that look at a tool call itself, not at a
#                              path: Rule W (long foreground waits), Rule S (a question in the
#                              closing-summary tool), Rule Q (a question in the middle of the work);
#                              never mints, never checks paths
#
# Optional environment, all supplied by the wrapper:
#   SCV_GUARD           off        disable entirely (process env only — never a file,
#                                  or the agent could exempt itself in one line; the one
#                                  value read from a file is the person's project switch,
#                                  scripts/power.sh — it never frees the turn it was used
#                                  in and is refused to a subagent)
#   SCV_GUARD_STATE     <dir>      where receipts live; defaults under the temp dir
#   SCV_GUARD_ACTIONS   <regex>    action ids the host may report (mint mode)
#   SCV_GUARD_SCRIPTS   <dirs>     action-script directories, colon-separated;
#                                  a shell call into any of them mints
#   SCV_GUARD_EXEMPT    <paths>    colon-separated extra exempt paths (host config)
#   SCV_GUARD_RULE_B    off        keep Rule A only
#   SCV_HELP_FIRST_ALLOW <regex>   retired with Rule H ("help first") — a wrapper may still pass it;
#                                  it is accepted and ignored
#   SCV_GUARD_RULE_D    off        skip the function-declaration check (Rule D, 0.81.0+)
#   SCV_SUMMARY_ASK     <tool>=<field>  the host's closing-summary tool and the input field that carries
#                                  a question for the user (Rule S, 0.102.0+ — gate-any only)
#   SCV_WAIT_FIELD      <field>    the tool-input field that carries a wait in milliseconds
#                                  (Rule W, 0.104.0+ — default wait_for_output_ms)
#   SCV_BACKGROUND_FIELD <field>   the tool-input field that says a command runs in the background
#                                  (Rule W — default run_in_background)
#   SCV_BACKGROUND_FIRST off       skip Rule W (also a project setting)
#
# Failure policy: open on two inputs, and only those two — an empty payload, and no
# JSON reader on the machine. Both print one line to stderr and allow. The host
# already proceeds when a hook is missing or times out, so an adversary deletes this
# file rather than corrupting it; closing on unreadable input buys almost nothing,
# while one bug here would deny every write in every project.
#
# The receipt store is the exception and it fails CLOSED — loudly. mint() stays
# best-effort (a broken store must not turn the mint hook into a denial), but a
# mint that cannot record prints one stderr line naming the store, and a gate
# that denies because the store is unusable names the store path and
# SCV_GUARD_STATE in its reason instead of telling the user to run an action —
# running one mints into the same broken store and cannot help. Closed is
# deliberate: a shell tool can chmod the store, and failing open there would
# let one command switch the guard off. Full account in core/contracts/guard.md.

set -uo pipefail

allow()  { [[ -z "${_scv_tc_due:-}" ]] || turn_photo; exit 0; }   # a photo still due is taken last (turn plan check, below)
notice() { printf 'scv-guard: %s\n' "$1" >&2; }
give_up() { notice "$1 — allowing"; exit 0; }

[[ "${SCV_GUARD:-}" == "off" ]] && allow

MODE="${SCV_GUARD_MODE:-gate-write}"

PAYLOAD="$(cat 2>/dev/null || true)"
[[ -n "$PAYLOAD" ]] || give_up "empty payload"

# ---------- payload reading -------------------------------------------------
# jq when present, python otherwise. Both are optional: with neither, allow.
if command -v jq >/dev/null 2>&1; then
  field() { printf '%s' "$PAYLOAD" | jq -r "$1 // empty" 2>/dev/null; }
elif command -v python3 >/dev/null 2>&1; then
  field() {
    printf '%s' "$PAYLOAD" | python3 -c '
import json, sys
path = sys.argv[1].lstrip(".").split(".")
try:
    cur = json.load(sys.stdin)
except Exception:
    sys.exit(0)
for key in path:
    if not isinstance(cur, dict) or key not in cur:
        sys.exit(0)
    cur = cur[key]
if cur is None:
    sys.exit(0)
print(cur if isinstance(cur, str) else json.dumps(cur))
' "$1" 2>/dev/null
  }
else
  give_up "no JSON reader available"
fi

CWD="$(field '.cwd')"
[[ -n "$CWD" && -d "$CWD" ]] || CWD="$PWD"

# ---------- scope gate: inert wherever SCV is not adopted -------------------
# Walk up from the payload's directory. Testing `-d scv` against the current
# directory instead would silently disable the guard for any caller one level
# down, which is the failure a path-based check invites.
find_root() {
  local dir="$1"
  while [[ -n "$dir" && "$dir" != "/" ]]; do
    for name in scv .scv; do
      if [[ -d "$dir/$name" ]] \
         && [[ -d "$dir/$name/promote" || -d "$dir/$name/archive" \
            || -d "$dir/$name/raw" || -f "$dir/$name/PROMOTE.md" ]]; then
        printf '%s' "$dir/$name"; return 0
      fi
    done
    dir="$(dirname "$dir")"
  done
  return 1
}
SCV_ROOT="$(find_root "$CWD" || true)"
[[ -n "$SCV_ROOT" ]] || allow
PROJECT_ROOT="$(dirname "$SCV_ROOT")"

# ---------- receipts --------------------------------------------------------
STATE_DIR="${SCV_GUARD_STATE:-${TMPDIR:-/tmp}/scv-guard}"
SESSION="$(field '.session_id')"
[[ -n "$SESSION" ]] || SESSION="nosession"
# One receipt per (session, project): a receipt earned in one checkout must not
# unlock a different one.
if command -v cksum >/dev/null 2>&1; then
  PROJECT_KEY="$(printf '%s' "$PROJECT_ROOT" | cksum | tr -cd '0-9' | cut -c1-12)"
else
  PROJECT_KEY="$(printf '%s' "$PROJECT_ROOT" | tr -cd '[:alnum:]' | tail -c 24)"
fi
RECEIPT="$STATE_DIR/${SESSION}-${PROJECT_KEY}"

# Minting stays best-effort — a broken store must not turn the mint hook into
# a denial — but it is no longer silent. Silence was the bug: with nothing
# recorded, has_receipt stays false for the whole session, both rules refuse
# everything, and the deny message used to say "run an action", which mints
# into the same broken store and cannot help.
mint() {
  if ! mkdir -p "$STATE_DIR" 2>/dev/null; then
    notice "receipt store $STATE_DIR cannot be created — no receipt is being recorded (point SCV_GUARD_STATE at a writable directory)"
    return 0
  fi
  { printf '%s\n' "$1" >> "$RECEIPT"; } 2>/dev/null \
    || notice "receipt store $RECEIPT is not writable — no receipt is being recorded (point SCV_GUARD_STATE at a writable directory)"
}
has_receipt() { [[ -s "$RECEIPT" ]]; }
store_usable() {
  mkdir -p "$STATE_DIR" 2>/dev/null || return 1
  [[ -w "$STATE_DIR" ]] || return 1
  # The directory can be fine while the receipt file itself is not — that
  # shape is just as unusable, and deserves the same honest deny reason.
  [[ ! -e "$RECEIPT" || -w "$RECEIPT" ]]
}

# Why a broken store fails CLOSED: the receipt's absence is what denies, and a
# shell tool can chmod the store — failing open here would let one command
# switch the guard off. The price of closing is paid in candor instead: the
# deny reason below names the store, not the workflow.
STORE_DENY_SUFFIX=""
store_deny_reason() {
  printf 'SCV guard: the receipt store at %s cannot be written, so no action can record itself and every guarded write is refused. This is a machine problem, not a workflow one — fix the directory permissions or point SCV_GUARD_STATE at a writable path.' "$STATE_DIR"
}

# ---------- a receipt survives a clear ---------------------------------------
# Clearing the conversation gives the session a new id, and the receipt is keyed by the id: the first edit
# after a clear was refused although the work went on from the same plan (seen in a real session,
# 2026-12-02). The host writes the earlier session's id at the head of the new transcript (`derived-from`,
# the line scripts/turn-record.sh reads to continue the conversation record). When this session has no
# receipt and an earlier session has one for this project, this session takes it over — once, as a line in
# its own receipt. No earlier session, or none with a receipt: nothing changes and the rules deny as before.

# @pure
# 역할: 앞 세션 번호 후보에서 이 세션 자신 · 빈 줄 · 파일 이름으로 쓸 수 없는 것을 뺀다
# 종류: 고르기
# 예: $'a-1\n../x\nme' me → "a-1"
# 예: "" me → ""
# <후보 줄들> <이 세션 번호> → 남은 번호 줄들. 번호는 허가 파일 이름에 들어가므로 글자 · 숫자 · - · _ 만 허용한다.
scv_guard_parent_ids() {
  local line me="${2:-}"
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -n "$line" && "$line" != "$me" ]] || continue
    case "$line" in *[!A-Za-z0-9_-]*) continue ;; esac
    printf '%s\n' "$line"
  done <<< "${1:-}"
  return 0
}

# @effect inherit_receipt
# 이유: 대화 기록 머리에서 앞 세션 번호를 읽고, 그 세션의 허가 기록이 이 프로젝트에 있으면 이 세션의 허가 기록에 한 줄을 적는다
inherit_receipt() {
  local tr ids id
  command -v jq >/dev/null 2>&1 || return 1
  tr="$(field '.transcript_path')"
  [[ -n "$tr" && -f "$tr" && -r "$tr" ]] || return 1
  ids="$(head -n 40 "$tr" 2>/dev/null | LC_ALL=C grep -F '"derived-from"' 2>/dev/null \
    | jq -Rr 'fromjson? | select(.type? == "derived-from") | .sessions[]? | (.id? // empty) | strings' 2>/dev/null | head -n 8)"
  while IFS= read -r id; do
    [[ -n "$id" ]] || continue
    if [[ -s "$STATE_DIR/${id}-${PROJECT_KEY}" && ! -L "$STATE_DIR/${id}-${PROJECT_KEY}" ]]; then
      mint "inherited from $id"
      return 0
    fi
  done <<< "$(scv_guard_parent_ids "$ids" "$SESSION")"
  return 1
}

ACTIONS_RE="${SCV_GUARD_ACTIONS:-help|status|promote|work|codegen|deck|update|regression|report|sync|install-deps|install|workspace|handoff|set-models|routine|mods-install|mods-remove|mods|channel|ask-mode|catalog-source|gear|words}"

# ---------- scripts directory -------------------------------------------------
# Where the helper scripts live (turn-check.sh, choice-gate.sh, model-prompting.sh, lib/): the first
# entry of SCV_GUARD_SCRIPTS, else the scripts folder beside this hook.
_scv_mp_dir="${SCV_GUARD_SCRIPTS:-}"; _scv_mp_dir="${_scv_mp_dir%%:*}"
[[ -n "$_scv_mp_dir" ]] || _scv_mp_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../scripts" 2>/dev/null && pwd)"

# ---------- the project switch (0.138.0+) ------------------------------------
# A person can switch SCV off for this one project (scripts/power.sh). The switch is read once per message and kept for that turn
# (lib/power.sh): while it is off this hook has no opinion, in any mode. Switched off in the middle of a turn, the rules hold until
# that turn ends. The value lives in a file, so an agent could free itself in one line — gate-bash refuses that below.
SCV_POWER=run
# shellcheck disable=SC1090
if source "$_scv_mp_dir/lib/power.sh" 2>/dev/null; then
  scv_power_place "$PROJECT_ROOT"
  if [[ -d "$SCV_POWER_DIR" ]]; then
    _scv_pw_sid="$SESSION"; [[ "$SESSION" != nosession ]] || _scv_pw_sid=""
    scv_power_look turn "$SCV_ROOT" "$_scv_pw_sid"
  fi
fi
[[ "$SCV_POWER" != quiet ]] || allow

deny() {
  # Collapse to one line, strip every remaining control character, then escape
  # backslash and quote. Building the JSON by hand keeps this dependency-free —
  # but the reason is NOT a fixed string: it embeds the payload's own path and
  # environment-derived values, and a raw control character in either would
  # make this output unparseable, which the host treats as no decision at all.
  # An attacker who can name a file can name it with a control character, so
  # the stripping is load-bearing, not cosmetic.
  local msg
  msg="$(printf '%s' "$1" | tr '\n' ' ' | LC_ALL=C tr -d '\000-\037' | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')"
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' "$msg"
  exit 0
}

# ---------- turn plan check (0.87.0+) ----------------------------------------
# 턴 끝 계획 기록 검사(scripts/turn-check.sh)의 도구 앞 몫: (1) 명령이 계획 기록 명령이면 이번 턴 영수증을 남긴다,
# (2) 쓰기 도구는 적힌 파일을, 셸 명령은 돌기 전 모습을 적어 이 세션이 쓴 파일만 세게 한다. 막지 않는다 — 어떤 실패도 그냥 넘어간다.
# 순서(0.138.0+): 막는 검사가 모두 끝난 뒤에 찍는다(allow 가 마지막에 부름). 커밋하지 않은 파일이 많고 크면 찍기가 훅의 한도(5초)를 넘길 수
# 있는데, 먼저 찍으면 막는 검사가 돌기 전에 훅이 끊겨 명령이 그냥 지나간다. 막힌 명령은 돌지 않으므로 찍지도 않는다.
# 셸 명령이 아닌 도구의 gate-any 만 먼저 찍는다: 물음 검사(Rule Q · F)가 앞 명령이 바꾼 파일까지 세고, 되돌릴 수 없는 일은 셸 명령뿐이다.

# @effect turn_photo
# 이유: 이 도구 부름의 영수증 · 단계 표시 · 사진을 적는다(turn-check.sh). 훅 둘이 같은 부름을 보면 부름 번호로 먼저 온 쪽만 찍는다
turn_photo() {
  ( cd "$PROJECT_ROOT" 2>/dev/null || exit 0
    [[ "$_scv_tc_cmd" != *plan-link.sh* ]] || printf '%s' "$_scv_tc_cmd" | bash "$_scv_tc_sh" receipt --session "$SESSION"
    bash "$_scv_tc_sh" touch --session "$SESSION" --call "$(field '.tool_use_id')" --tool "$_scv_tc_tool" --kind "$_scv_tc_kind" \
      ${_scv_tc_paths[@]+"${_scv_tc_paths[@]}"}
  ) >/dev/null 2>&1 || true
}
_scv_tc_sh="$_scv_mp_dir/turn-check.sh"
if [[ -f "$_scv_tc_sh" && "$SESSION" != nosession && -d "$PROJECT_ROOT" ]] \
   && { declare -F scv_tc_tool_kind >/dev/null 2>&1 || source "$_scv_mp_dir/lib/turn-check.sh" 2>/dev/null; }; then
  _scv_tc_cmd="$(field '.tool_input.command')"
  _scv_tc_paths=()
  for _scv_tc_k in '.tool_input.file_path' '.tool_input.path' '.tool_input.notebook_path'; do
    _scv_tc_p="$(field "$_scv_tc_k")"; [[ -n "$_scv_tc_p" ]] && _scv_tc_paths+=("$_scv_tc_p")
  done
  if [[ -n "$_scv_tc_cmd" ]]; then
    while IFS= read -r _scv_tc_p; do [[ -n "$_scv_tc_p" ]] && _scv_tc_paths+=("$_scv_tc_p"); done < <(
      printf '%s\n' "$_scv_tc_cmd" | grep -oE '(^|[;&|[:space:]])(cd|-C)[[:space:]]+"?/[^"[:space:];&|]+' 2>/dev/null \
        | sed -E 's/^.*(cd|-C)[[:space:]]+"?//' | head -n 10)
  fi
  _scv_tc_tool="$(field '.tool_name')"
  # 도구 종류는 입력 칸 모양으로 정한다(도구 이름은 호스트마다 다름): 명령 글 → 셸, 경로 + 쓸 내용 → 쓰기, 그 밖 → 읽기.
  # 읽기 도구는 폴더도 파일도 세지 않지만, 앞 셸 명령의 정산을 위해 touch 는 늘 부른다.
  _scv_tc_body=""
  if [[ -z "$_scv_tc_cmd" ]]; then
    for _scv_tc_k in '.tool_input.content' '.tool_input.old_string' '.tool_input.new_string' '.tool_input.edits' '.tool_input.new_source'; do
      [[ -n "$(field "$_scv_tc_k")" ]] && { _scv_tc_body=1; break; }
    done
  fi
  _scv_tc_p1=""; [[ ${#_scv_tc_paths[@]} -gt 0 ]] && _scv_tc_p1="${_scv_tc_paths[0]}"
  _scv_tc_kind="$(scv_tc_tool_kind "$_scv_tc_cmd" "$_scv_tc_p1" "$_scv_tc_body")"
  if [[ "$MODE" == gate-any && "$_scv_tc_kind" != shell ]]; then turn_photo; else _scv_tc_due=1; fi
  # 0.119.0+ 코드 파일은 쓰기 도구로: 셸 명령이 프로젝트의 코드 파일을 고치려 하면 막는다(같은 명령의 두 번째는 지나감).
  if [[ "$_scv_tc_kind" == shell && -n "$_scv_tc_cmd" ]]; then
    _scv_tc_why="$( (cd "$PROJECT_ROOT" && printf '%s' "$_scv_tc_cmd" | bash "$_scv_tc_sh" shell-gate --session "$SESSION" 2>/dev/null | head -c 2048) || true)"
    [[ -n "$_scv_tc_why" ]] && deny "$_scv_tc_why"
  fi
  # 0.122.0+ 계획은 액션으로: 아직 없는 계획 글(PLAN.md)을 검토 표시 없이 쓰려 하면 한 번 막는다 — 쓰기 도구도 셸 명령도.
  # 계획 글을 건드리지 않는 도구 부름은 스크립트를 띄우지 않는다(글자 비교 하나).
  if [[ "$_scv_tc_kind" == write && "$_scv_tc_p1" == */PLAN.md ]]; then
    _scv_tc_why="$( (cd "$PROJECT_ROOT" && field '.tool_input.content' | bash "$_scv_tc_sh" plan-gate --session "$SESSION" "$_scv_tc_p1" 2>/dev/null | head -c 2048) || true)"
    [[ -n "$_scv_tc_why" ]] && deny "$_scv_tc_why"
  elif [[ "$_scv_tc_kind" == shell && "$_scv_tc_cmd" == *PLAN.md* ]]; then
    _scv_tc_why="$( (cd "$PROJECT_ROOT" && printf '%s' "$_scv_tc_cmd" | bash "$_scv_tc_sh" plan-gate --session "$SESSION" 2>/dev/null | head -c 2048) || true)"
    [[ -n "$_scv_tc_why" ]] && deny "$_scv_tc_why"
  fi
  # 0.118.0+ 단계 신호 먼저: 대시보드가 켜졌고 진행 중 계획이 있는데 이번 턴에 단계 신호가 없으면 scv 밖 파일의 첫 쓰기를 한 번 막는다.
  if [[ "$_scv_tc_kind" == write && -n "$_scv_tc_p1" ]]; then
    _scv_tc_why="$( (cd "$PROJECT_ROOT" && bash "$_scv_tc_sh" write-gate --session "$SESSION" --transcript "$(field '.transcript_path')" "$_scv_tc_p1" 2>/dev/null | head -c 2048) || true)"
    [[ -n "$_scv_tc_why" ]] && deny "$_scv_tc_why"
    # 0.120.0+ 흐름 그림 먼저: 표시(review_visual)가 있는 진행 중 계획에 만들기 전 흐름 그림이 없으면 scv 밖 파일의 쓰기를 막는다.
    _scv_tc_why="$( (cd "$PROJECT_ROOT" && bash "$_scv_tc_sh" flow-gate --session "$SESSION" "$_scv_tc_p1" 2>/dev/null | head -c 2048) || true)"
    [[ -n "$_scv_tc_why" ]] && deny "$_scv_tc_why"
  fi
fi
# ---------- /turn plan check ---------------------------------------------------
# A shell command that runs an SCV action's entry script (help.sh, work.sh, promote-helper.sh, ...)
# from an SCV install (a path with "scv" in it — a project's own help.sh does not count). The per-turn
# registration and other helper scripts live beside them and must not count.
is_action_script() {
  grep -qE "scv[^[:space:]]*/(${ACTIONS_RE})(-helper)?\.sh([^a-z-]|$)" <<<"$1"
}

# ---------- mint mode: an action is starting --------------------------------
if [[ "$MODE" == "mint" ]]; then
  reported="$(field '.tool_input.skill')"
  [[ -n "$reported" ]] || reported="$(field '.command_name')"
  [[ -n "$reported" ]] || reported="$(field '.tool_input.command_name')"
  if [[ -n "$reported" ]]; then
    # Hosts spell the id with their own prefix; match the id itself.
    if grep -qE "(^|[^a-z-])(${ACTIONS_RE})([^a-z-]|$)" <<<"$reported"; then
      mint "$reported"
    fi
  fi
  allow
fi

# ---------- path extraction -------------------------------------------------
# Editor-style tools name the file. Patch-style tools do not: the whole patch
# arrives as one command string, and the target only appears inside it.
targets() {
  local p
  for key in '.tool_input.file_path' '.tool_input.path' '.tool_input.notebook_path'; do
    p="$(field "$key")"
    [[ -n "$p" ]] && printf '%s\n' "$p"
  done
  local cmd; cmd="$(field '.tool_input.command')"
  # Three separate expressions, not one alternation: BSD sed has no \| in a basic
  # regex, so the GNU form matched nothing on macOS and every patch sailed past
  # both rules while the Linux job stayed green.
  [[ -n "$cmd" ]] && printf '%s\n' "$cmd" | sed -n \
    -e 's/^\*\*\* Add File: //p' \
    -e 's/^\*\*\* Update File: //p' \
    -e 's/^\*\*\* Delete File: //p'
}

abspath() {
  case "$1" in
    /*) printf '%s' "$1" ;;
    *)  printf '%s/%s' "${CWD%/}" "$1" ;;
  esac
}

is_exempt() {
  local rel="$1"
  case "$rel" in
    *.md|.gitignore|.gitattributes|LICENSE) return 0 ;;
    */.gitignore|*/.gitattributes|*/LICENSE) return 0 ;;
  esac
  local extra="${SCV_GUARD_EXEMPT:-}"
  if [[ -n "$extra" ]]; then
    local IFS=':'
    for e in $extra; do
      [[ -n "$e" && "$rel" == $e ]] && return 0
    done
  fi
  return 1
}


PLAN_FILES='PLAN.md TESTS.md WRAPUP.md FEATURE_ARCHITECTURE.md'

# ---------- gate-any: rules that look at the tool call itself ---------------------------------------
# Runs on every tool the wrapper registers it on. It never mints and never checks paths.
# Until 0.109.0 this mode also carried Rule H: every tool was refused until the turn had called the help
# action. Help was forced so that the conversation record would not stop; the turn-end hook writes that
# record now, so the rule is gone (contracts/guard.md, "Rule H"). SCV_HELP_FIRST_ALLOW is ignored.
if [[ "$MODE" == "gate-any" ]]; then
  # ---------- Rule W (0.104.0+): long work runs in the background, not behind a foreground wait ----
  # While the model sits in a long wait, a new message from the person interrupts the work and the plan
  # does not reach its end (a real session, 2026-11-25: a 200-second wait was cut off). A tool call that
  # carries a long wait value, or a shell command not sent to the background that sleeps to wait, is
  # refused here — before it runs, so nothing is redone — with the way out: run it in the background and
  # read the result when the notice comes. The decision is a pure function (lib/wait-gate.sh). The wait
  # field and the background field are named by the wrapper when its host uses other names
  # (SCV_WAIT_FIELD, SCV_BACKGROUND_FIELD). Off: project setting or environment SCV_BACKGROUND_FIRST=off.
  _scv_wf="${SCV_WAIT_FIELD:-wait_for_output_ms}"; _scv_bf="${SCV_BACKGROUND_FIELD:-run_in_background}"
  if [[ "$PAYLOAD" == *sleep* || "$PAYLOAD" == *"\"$_scv_wf\""* ]] && [[ "$_scv_wf" =~ ^[A-Za-z_][A-Za-z0-9_]*$ && "$_scv_bf" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] \
     && [[ "${SCV_BACKGROUND_FIRST:-}" != off && -f "$_scv_mp_dir/lib/wait-gate.sh" ]] \
     && ! grep -qE '"SCV_BACKGROUND_FIRST"[[:space:]]*:[[:space:]]*"[Oo][Ff][Ff]"' "$SCV_ROOT/scv_settings.json" 2>/dev/null; then
    _scv_wwhy="$( source "$_scv_mp_dir/lib/wait-gate.sh" 2>/dev/null || exit 0
      scv_wait_reason "$(scv_wait_kind "$(field ".tool_input.$_scv_wf")" "$(field ".tool_input.$_scv_bf")" "$(field '.tool_input.command')")" )"
    [[ -n "${_scv_wwhy//[[:space:]]/}" ]] && deny "$_scv_wwhy"
  fi
  _scv_skill="$(field '.tool_input.skill')"
  # An SCV action starting (a skill call, or a shell command that runs an action's entry script) is
  # neither a summary nor a choice call — it passes here, as it always did.
  if [[ -n "$_scv_skill" ]] && grep -qE "(^|[^a-z-])(${ACTIONS_RE})([^a-z-]|$)" <<<"$_scv_skill"; then
    allow
  fi
  _scv_cmd="$(field '.tool_input.command')"
  if [[ -n "$_scv_cmd" ]] && is_action_script "$_scv_cmd"; then allow; fi
  _scv_tool="$(field '.tool_name')"
  # ---------- Rule S (0.102.0+): a question goes to the choice tool, not the closing-summary tool ----
  # Some hosts give the model a closing-summary tool that can carry a question with reply buttons. In one
  # real session 12 turns ended by asking in text, and 10 of them had put that question into the summary
  # tool instead of the choice tool. This is the moment before the closing text is written, so refusing
  # here costs no wait and repeats no answer. The wrapper names the tool and its question field in
  # SCV_SUMMARY_ASK="<tool>=<field>" (core names neither). No choice tool for this run — none on the
  # host, the project switch off, or nobody to answer — means no opinion: the call passes.
  _scv_sa="${SCV_SUMMARY_ASK:-}"
  if [[ -n "$_scv_tool" && "$_scv_sa" == "$_scv_tool="* && "${_scv_sa#*=}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
    _scv_sq="$(field ".tool_input.${_scv_sa#*=}")"
    if [[ "$_scv_sq" == *[![:space:]]* && -f "$_scv_mp_dir/choice-gate.sh" && -d "$PROJECT_ROOT" ]]; then
      _scv_swhy="$( (cd "$PROJECT_ROOT" && bash "$_scv_mp_dir/choice-gate.sh" summary 2>/dev/null | head -c 2048) || true)"
      [[ -n "${_scv_swhy//[[:space:]]/}" ]] && deny "$_scv_swhy"
    fi
  fi
  # ---------- Rule Q (0.107.0+): a question in the middle of the work is refused once ----------------
  # In a project that asks only at the start and the end (the default), a call to the choice tool after
  # this request has already changed files is a mid-work question: one real session asked 56 times in three
  # days. It is refused once, before anything is shown, with the way on: take the recommendation and list it
  # in the end report. The same question sent again passes — the end check and an act that cannot be undone
  # are never blocked. The decision is a pure function (lib/choices.sh); turn-check.sh reads this turn's
  # state and names the choice tool from the host profile. No choice tool, another ask mode, or any failure
  # means no opinion: the call passes. Off: environment SCV_GUARD_RULE_Q=off, or SCV_ASK_MODE=every.
  if [[ -n "$_scv_tool" && -z "$_scv_cmd" && "${SCV_GUARD_RULE_Q:-}" != off && -f "$_scv_tc_sh" && "$SESSION" != nosession && -d "$PROJECT_ROOT" ]]; then
    _scv_qwhy="$( (cd "$PROJECT_ROOT" && bash "$_scv_tc_sh" ask --session "$SESSION" --tool "$_scv_tool" 2>/dev/null | head -c 2048) || true)"
    [[ -n "${_scv_qwhy//[[:space:]]/}" ]] && deny "$_scv_qwhy"
  fi
  # ---------- Rule F (0.120.0+): the end question is asked with the replay page -------------------
  # A plan that carries review_visual: replay is checked by a person on its replay page (the real log beside
  # the flow picture). A call to the choice tool after this session changed files, while such a plan in
  # progress has no replay page or one older than its run record, is refused once per turn with the two
  # commands that make it. The decision is a pure function (lib/flow.sh). Off: SCV_REVIEW_VISUAL=off.
  if [[ -n "$_scv_tool" && -z "$_scv_cmd" && -f "$_scv_tc_sh" && "$SESSION" != nosession && -d "$PROJECT_ROOT" ]]; then
    _scv_fwhy="$( (cd "$PROJECT_ROOT" && bash "$_scv_tc_sh" end-gate --session "$SESSION" --tool "$_scv_tool" 2>/dev/null | head -c 2048) || true)"
    [[ -n "${_scv_fwhy//[[:space:]]/}" ]] && deny "$_scv_fwhy"
  fi
  # ---------- Rule L: the lead session hands work over instead of doing it --------------------------
  # The person waits for this session to be free. Each tool use of the main session is marked in the turn's
  # folder (handed · call · shell · wrote); the third working tool without a hand-over is refused once, with
  # the way on. A subagent's tools are neither marked nor refused, the transcript is never read, and the same
  # call sent again passes. The kinds and the limit are pure functions (lib/lead.sh), the marks are written by
  # lead.sh. An agent started in the foreground keeps the session busy: it is not a hand-over.
  # Off: settings SCV_LEAD=off, or SCV_LEAD_STOP_AT=0 (marks only).
  if [[ -n "$_scv_tool" && "$SESSION" != nosession && -f "$_scv_mp_dir/lead.sh" && -d "$PROJECT_ROOT" && -z "$(field '.agent_id')" ]]; then
    _scv_lkeys=",$(field '.tool_input | (keys + (if .run_in_background == false then ["foreground"] else [] end)) | join(",")'),"
    _scv_ldir="$PROJECT_ROOT/${SCV_JOURNAL_DIR:-scv/journal}"
    [[ -d "$_scv_ldir/.help-turns/$SESSION" ]] && _scv_ldir="$_scv_ldir/.help-turns/$SESSION"
    _scv_lm=$'\n'; [[ -f "$_scv_ldir/.lead-marks" && ! -L "$_scv_ldir/.lead-marks" ]] && _scv_lm=$'\n'"$(<"$_scv_ldir/.lead-marks")"$'\n'
    # Nothing left to count: a gear turn, or a turn that was already refused or handed over and whose mark of this
    # kind is there. The person waits for every program started here, so none is started then.
    _scv_lskip=""
    if [[ -s "$_scv_ldir/.gear-turn" ]]; then _scv_lskip=1
    elif [[ "$_scv_lm" == *$'\nhanded\n'* || "$_scv_lm" == *$'\nstopped\n'* ]]; then
      case "$_scv_lkeys" in
        *,prompt,*|*,message,*) ;;
        *,command,*) [[ "$_scv_lm" == *$'\nshell\n'* ]] && _scv_lskip=1 ;;
        *,content,*|*,new_string,*|*,edits,*|*,new_source,*) [[ "$_scv_lm" == *$'\nwrote\n'* ]] && _scv_lskip=1 ;;
        *,file_path,*|*,path,*|*,pattern,*|*,query,*|*,url,*) _scv_lskip=1 ;;
      esac
    fi
    if [[ -z "$_scv_lskip" ]]; then
      _scv_lkeys="${_scv_lkeys#,}"
      _scv_lwhy="$( (cd "$PROJECT_ROOT" && bash "$_scv_mp_dir/lead.sh" mark --session "$SESSION" --tool "$_scv_tool" \
        --keys "${_scv_lkeys%,}" --command "${_scv_cmd:0:4096}" 2>/dev/null | head -c 2048) || true)"
      [[ -n "${_scv_lwhy//[[:space:]]/}" ]] && deny "$_scv_lwhy"
    fi
  fi
  allow
fi

# ---------- gate-bash: an action script mints; obvious writes are checked ----
if [[ "$MODE" == "gate-bash" ]]; then
  cmd="$(field '.tool_input.command')"
  [[ -n "$cmd" ]] || allow
  # 0.124.0+ — 지휘 방식: 하위 에이전트의 되돌릴 수 없는 명령(PR · 푸시 · 릴리스 · 지우기)은 사람의 허가가 지휘 장부에
  # 적힌 뒤에만 돈다. 사람의 삭제 요청으로 받은 지울 허가의 파일만 지우는 명령은 지나간다(에이전트의 폴더를 함께 넘긴다).
  # 지휘 장부가 없으면 프로그램을 띄우지 않는다. 판정과 글은 scripts/lead.sh gate-cmd 가 한다.
  _scv_lagent="$(field '.agent_id')"
  if [[ -n "$_scv_lagent" && -f "$_scv_mp_dir/lead.sh" && -d "$PROJECT_ROOT" \
        && -s "$PROJECT_ROOT/${SCV_JOURNAL_DIR:-scv/journal}/.lead-ledger" ]]; then
    _scv_lwhy="$( (cd "$PROJECT_ROOT" && bash "$_scv_mp_dir/lead.sh" gate-cmd --session "$SESSION" --agent "$_scv_lagent" \
      --transcript "$(field '.transcript_path')" --cwd "$CWD" --call "$(field '.tool_use_id')" --command "$cmd" 2>/dev/null | head -c 2048) || true)"
    [[ -n "${_scv_lwhy//[[:space:]]/}" ]] && deny "$_scv_lwhy"
  fi
  # 0.129.0+ — 하위 에이전트의 가이드 읽음 표시 · 요청 등록: 에이전트의 읽기는 에이전트의 기록에 있어 이 세션의 기록에서
  # 찾을 수 없고, 받아 주면 이 세션의 등록을 덮는다. 등록이 필요 없다고 알리고 맡은 일을 이어서 하게 한다.
  if [[ -n "$_scv_lagent" && "$cmd" == *model-prompting.sh* && "${SCV_GUARD_RULE_P:-on}" != "off" ]]; then
    _scv_lwhy="$( source "$_scv_mp_dir/lib/lead.sh" 2>/dev/null || exit 0
      [[ "$(scv_lead_agent_registers "$cmd")" != 1 ]] || scv_lead_agent_register_text )"
    [[ -n "${_scv_lwhy//[[:space:]]/}" ]] && deny "$_scv_lwhy"
  fi
  # 0.138.0+ — SCV 를 끄는 것은 사람이 정한다: 하위 에이전트가 끄면 저를 막는 검사를 한 줄로 푸는 셈이다(머리말의 SCV_GUARD 와 같은
  # 까닭). 값을 보는 것 · 켜는 것 · 그 스크립트를 읽는 것은 지나간다. 이름만 같은 프로젝트의 스크립트(서버 전원 등)는 SCV 의 것이 아니므로,
  # SCV 의 폴더가 명령에 보일 때만 본다.
  if [[ -n "$_scv_lagent" && "$cmd" == *power.sh* && ( "$cmd" == *scv* || "$cmd" == *core/scripts* ) ]]; then
    _scv_lwhy="$( source "$_scv_mp_dir/lib/lead.sh" 2>/dev/null || exit 0
      [[ -z "$(scv_lead_switches_off "$cmd")" ]] || { cd "$PROJECT_ROOT" && scv_power_line agent "$(scv_power_lang)"; } )"
    [[ -n "${_scv_lwhy//[[:space:]]/}" ]] && deny "$_scv_lwhy"
  fi
  # Colon-separated list; each entry keeps the original fixed-string match.
  # One directory was not enough in the field: an adapter's own action scripts
  # live outside the vendored core/scripts, and with a single value the
  # adapter-owned actions could never mint (the contract requires that they
  # can). A fixed string per entry stays deliberate — no globs, no regex, no
  # escaping surface.
  scripts_dirs="${SCV_GUARD_SCRIPTS:-}"
  if [[ -n "$scripts_dirs" ]]; then
    IFS=':' read -r -a _scv_mint_dirs <<< "$scripts_dirs"
    for _scv_dir in "${_scv_mint_dirs[@]}"; do
      # Trim, then require an absolute path. A whitespace-only entry (one
      # stray space in a hand-written list) is a fixed string every command
      # contains — it would mint on anything. A relative entry is a fragment
      # with the same problem. Absolute paths also mean a path that itself
      # contains ':' splits into pieces this filter drops, instead of into
      # loose substrings that match broadly.
      _scv_dir="${_scv_dir#"${_scv_dir%%[![:space:]]*}"}"
      _scv_dir="${_scv_dir%"${_scv_dir##*[![:space:]]}"}"
      [[ "$_scv_dir" == /* ]] || continue
      if grep -qF -- "$_scv_dir" <<<"$cmd"; then
        mint "script"
        allow
      fi
    done
  fi
  # A patch delivered through a shell tool still names its target.
  :
fi

# ---------- Rule P (v0.62.0+): this turn's request must be registered first ---
# Model-prompting: every user message is rewritten by the answering model's
# guide and registered (scope + rewrite) before any editor-style write. The
# decision lives in model-prompting.sh gate (it prints a reason, or nothing);
# no prompting guides, no turn token, switch off, or any failure → no opinion.
# v0.65.0+: the decision also sees whose write this is and what it touches — the
# session id (each session judges by its own registration), the subagent id (a
# subagent received no person's message: no opinion), and whether any target is a
# project file outside the SCV tree (a registration whose scope forbids changes
# refuses those; SCV's own records stay writable).
if [[ "$MODE" == "gate-write" && "${SCV_GUARD_RULE_P:-on}" != "off" ]]; then
  _scv_mp_dir="${SCV_GUARD_SCRIPTS:-}"; _scv_mp_dir="${_scv_mp_dir%%:*}"
  [[ -n "$_scv_mp_dir" ]] || _scv_mp_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../scripts" 2>/dev/null && pwd)"
  if [[ -f "$_scv_mp_dir/model-prompting.sh" && -d "$PROJECT_ROOT" ]]; then
    _scv_mp_args=(gate --agent "$(field '.agent_id')")
    _scv_mp_sid="$(field '.session_id')"
    [[ -n "$_scv_mp_sid" ]] && _scv_mp_args+=(--session "$_scv_mp_sid")
    _scv_mp_code=0
    while IFS= read -r raw; do
      [[ -n "$raw" ]] || continue
      abs="$(abspath "$raw")"
      [[ "$abs" == "$PROJECT_ROOT"/* && "$abs" != "$SCV_ROOT"/* ]] && { _scv_mp_code=1; break; }
    done < <(targets)
    _scv_mp_args+=(--code "$_scv_mp_code")
    _scv_mp_why="$(cd "$PROJECT_ROOT" && bash "$_scv_mp_dir/model-prompting.sh" "${_scv_mp_args[@]}" 2>/dev/null | head -c 2048 || true)"
    [[ -n "${_scv_mp_why//[[:space:]]/}" ]] && deny "$_scv_mp_why"
  fi
fi

# ---------- Rule D (0.81.0+): every function declares pure or effect ---------
# A function written without `@pure` (role · kind · example) or `@effect` (one-line reason) was invisible to
# the catalog check, and a long session skipped the small ones. In gate-write mode the guard rebuilds the file
# as it will be after this edit and asks scripts/pure-declare.sh whether the edit adds a function that declares
# neither. The before/after build reads the payload only (Write content, Edit/MultiEdit replacements, a patch's
# added file); anything it cannot rebuild gets no opinion. SCV_GUARD_RULE_D=off disables this rule alone.
if [[ "$MODE" == "gate-write" && "${SCV_GUARD_RULE_D:-on}" != "off" ]] && command -v python3 >/dev/null 2>&1; then
  _scv_pd="$_scv_mp_dir/pure-declare.sh"
  if [[ -f "$_scv_pd" ]]; then   # 하위 에이전트가 쓰는 코드도 같다 — 누가 쓰든 함수는 선언을 갖는다
    _scv_pdw="$(mktemp -d "${TMPDIR:-/tmp}/scv-pd.XXXXXX" 2>/dev/null)" || _scv_pdw=""
    if [[ -n "$_scv_pdw" ]]; then
      # Writes "<rel path>\t<before file or ->\t<after file>" per rebuildable target.
      printf '%s' "$PAYLOAD" | python3 -c '
import json, os, sys
out, cwd, root = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    p = json.load(sys.stdin)
except Exception:
    sys.exit(0)
ti = p.get("tool_input") or {}
def absp(x): return x if os.path.isabs(x) else os.path.join(cwd, x)
jobs = []
fp = ti.get("file_path") or ti.get("path")
if fp:
    a = absp(fp)
    old = open(a, encoding="utf-8", errors="replace").read() if os.path.isfile(a) else None
    new = None
    if isinstance(ti.get("content"), str):
        new = ti["content"]
    elif isinstance(ti.get("old_string"), str) and old is not None:
        new = old.replace(ti["old_string"], ti.get("new_string", ""), -1 if ti.get("replace_all") else 1)
    elif isinstance(ti.get("edits"), list) and old is not None:
        new = old
        for e in ti["edits"]:
            if isinstance(e, dict) and isinstance(e.get("old_string"), str):
                new = new.replace(e["old_string"], e.get("new_string", ""), -1 if e.get("replace_all") else 1)
    if new is not None:
        jobs.append((a, old, new))
cmd = ti.get("command") or ti.get("input") or ""
if isinstance(cmd, str) and "*** Add File: " in cmd:
    cur, buf = None, []
    for line in cmd.splitlines() + ["*** End"]:
        if line.startswith("*** "):
            if cur: jobs.append((absp(cur), None, "\n".join(buf) + "\n"))
            cur, buf = (line[len("*** Add File: "):].strip() if line.startswith("*** Add File: ") else None), []
        elif cur is not None and line.startswith("+"):
            buf.append(line[1:])
with open(os.path.join(out, "jobs.tsv"), "w") as j:
    for i, (a, old, new) in enumerate(jobs):
        if not a.startswith(root + "/"): continue
        bf = "-"
        if old is not None:
            bf = os.path.join(out, "b%d" % i); open(bf, "w").write(old)
        af = os.path.join(out, "a%d" % i); open(af, "w").write(new)
        j.write("%s\t%s\t%s\n" % (os.path.relpath(a, root), bf, af))
' "$_scv_pdw" "$CWD" "$PROJECT_ROOT" 2>/dev/null
      _scv_pdwhy=""
      if [[ -f "$_scv_pdw/jobs.tsv" ]]; then
        while IFS=$'\t' read -r _rel _bf _af; do
          [[ -n "$_rel" ]] || continue
          _a=(gate --file "$_rel" --after "$_af"); [[ "$_bf" != "-" ]] && _a+=(--before "$_bf")
          # 0.98.0+ — 사전이 원본인 프로젝트(사전 폴더의 SOURCE): 코드에 주석을 넣는 편집은 거절한다(계획 comments-to-catalog).
          # 끄기(action:catalog-source off · SCV_CATALOG_SOURCE=off)는 주석 막기만 푼다 — 사전은 원본(SOURCE) 그대로.
          if [[ -f "$PROJECT_ROOT/scv/core/catalog/pure/SOURCE" && -f "$_scv_mp_dir/code-comments.py" ]] \
             && [[ "$(cd "$PROJECT_ROOT" && bash "$_scv_mp_dir/settings-set.sh" --get SCV_CATALOG_SOURCE 2>/dev/null | tr -d '"[:space:]' | tr '[:upper:]' '[:lower:]')" != off ]]; then
            _w="$(python3 -I "$_scv_mp_dir/code-comments.py" "${_a[@]}" 2>/dev/null | head -c 2048)"
            [[ -n "$_w" ]] && { _scv_pdwhy="$_w"; break; }
          fi
          _w="$(cd "$PROJECT_ROOT" && bash "$_scv_pd" "${_a[@]}" 2>/dev/null | head -c 2048)"
          [[ -n "$_w" ]] && { _scv_pdwhy="$_w"; break; }
        done < "$_scv_pdw/jobs.tsv"
      fi
      rm -rf "$_scv_pdw" 2>/dev/null
      [[ -n "$_scv_pdwhy" ]] && deny "$_scv_pdwhy"
    fi
  fi
fi

# A session that began with a clear takes over the earlier session's receipt before the two receipt rules look.
has_receipt || inherit_receipt || true

# ---------- Rule T (0.120.0+): a plan's run record is written by the recorder only ----------------
# TRACE.jsonl holds what a command really printed, tied to the boxes of the plan's flow picture; the replay
# page a person checks is built from it. A record written by hand would show output that never ran, so an
# editor-style write to it is refused — the recorder (flow.sh run) appends to it from a shell command.
if [[ "$MODE" == "gate-write" ]]; then
  while IFS= read -r raw; do
    [[ -n "$raw" ]] || continue
    abs="$(abspath "$raw")"
    [[ "${abs##*/}" == TRACE.jsonl && "$abs" == "$SCV_ROOT/promote/"* ]] || continue
    deny "SCV guard: TRACE.jsonl 은 기록기만 쓴다 — 명령을 flow.sh run <계획> --node <칸들> -- <명령> 으로 돌리면 실제 출력이 기록된다. 손으로 쓴 기록은 돌리지 않은 출력을 재생 화면에 보이게 한다."
  done < <(targets)
fi

# ---------- Rule A: creating a plan file needs a receipt --------------------
while IFS= read -r raw; do
  [[ -n "$raw" ]] || continue
  abs="$(abspath "$raw")"
  base="${abs##*/}"
  case " $PLAN_FILES " in
    *" $base "*) ;;
    *) continue ;;
  esac
  # Only inside the workflow tree, and only creation.
  [[ "$abs" == "$SCV_ROOT/promote/"* ]] || continue
  [[ -e "$abs" ]] && continue
  has_receipt && continue
  store_usable || deny "$(store_deny_reason)"
  deny "SCV guard: ${base} may not be created by hand. Run the promote action first — it scaffolds this file, consumes the raw material, and records where the plan came from. A hand-written plan folder looks identical but has no provenance."
done < <(targets)

# ---------- 지휘 방식: 에이전트가 고치는 파일 -------------------------------
# 하위 에이전트의 쓰기가 위의 판정을 지나왔으면 그 파일을 적는다 — 본 세션의 매 턴 글이 "고치는 파일"로 보여, 같은 파일의 말이 오면
# 새로 띄우지 않고 그 에이전트에게 이어 말하게 한다. 본 세션의 쓰기이거나 지휘 장부가 없으면 프로그램을 띄우지 않는다. 막지 않는다.
if [[ "${_scv_tc_kind:-}" == write && -n "${_scv_tc_p1:-}" && -s "$PROJECT_ROOT/${SCV_JOURNAL_DIR:-scv/journal}/.lead-ledger" && -f "$_scv_mp_dir/lead.sh" ]]; then
  _scv_ed_agent="$(field '.agent_id')"
  [[ -n "$_scv_ed_agent" ]] && { (cd "$PROJECT_ROOT" && bash "$_scv_mp_dir/lead.sh" edited --session "$SESSION" --agent "$_scv_ed_agent" "$_scv_tc_p1" >/dev/null 2>&1) || true; }
  # 계획 20261222-wookiya1364-plan-code-match: 임시 계획의 에이전트가 처음 코드를 고치면 같은 목표의 계획에 붙이거나 자동 계획을 만든다.
  [[ -n "$_scv_ed_agent" && "${SCV_RECORD_CHECK:-on}" != "off" && -f "$_scv_mp_dir/record.sh" ]] && { (cd "$PROJECT_ROOT" && bash "$_scv_mp_dir/record.sh" edit-first --session "$SESSION" --agent "$_scv_ed_agent" "$_scv_tc_p1" >/dev/null 2>&1) || true; }
fi

# ---------- 지휘 방식: 에이전트가 만든 새 계획 (0.125.0+) -------------------
# 하위 에이전트가 아직 없는 계획 글을 쓰려 하고 위의 판정을 모두 지나왔으면(거절된 쓰기는 여기 오지 않는다) 그 사실을 지휘 장부에
# 한 번 적는다 — 창이 그 에이전트의 상자와 끝난 일에 새 계획 이름을 보인다. 이 세션 자신의 부름이거나 지휘 장부가 없으면 프로그램을
# 띄우지 않는다. 판정과 쓰기는 scripts/lead.sh plan-made 가 한다. 막지 않는다 — 어떤 실패도 그냥 넘어간다.
if [[ ( "${_scv_tc_kind:-}" == write && "${_scv_tc_p1:-}" == */PLAN.md ) || ( "${_scv_tc_kind:-}" == shell && "${_scv_tc_cmd:-}" == *PLAN.md* ) ]]; then
  _scv_pm_agent="$(field '.agent_id')"
  if [[ -n "$_scv_pm_agent" && -f "$_scv_mp_dir/lead.sh" && -d "$PROJECT_ROOT" \
        && -s "$PROJECT_ROOT/${SCV_JOURNAL_DIR:-scv/journal}/.lead-ledger" ]]; then
    if [[ "$_scv_tc_kind" == write ]]; then
      (cd "$PROJECT_ROOT" && bash "$_scv_mp_dir/lead.sh" plan-made --session "$SESSION" --agent "$_scv_pm_agent" "$_scv_tc_p1" >/dev/null 2>&1) || true
    else
      (cd "$PROJECT_ROOT" && bash "$_scv_mp_dir/lead.sh" plan-made --session "$SESSION" --agent "$_scv_pm_agent" --command "$_scv_tc_cmd" >/dev/null 2>&1) || true
    fi
  fi
fi

# ---------- Rule B: writing outside the workflow tree needs a receipt -------
[[ "${SCV_GUARD_RULE_B:-on}" == "off" ]] && allow
has_receipt && allow
store_usable || STORE_DENY_SUFFIX="broken-store"

while IFS= read -r raw; do
  [[ -n "$raw" ]] || continue
  abs="$(abspath "$raw")"
  [[ "$abs" == "$SCV_ROOT"/* ]] && continue
  [[ "$abs" == "$PROJECT_ROOT"/* ]] || continue      # outside the tree: not ours
  rel="${abs#$PROJECT_ROOT/}"
  is_exempt "$rel" && continue
  [[ -n "$STORE_DENY_SUFFIX" ]] && deny "$(store_deny_reason)"
  deny "SCV guard: no SCV action has run in this session, so this edit to ${rel} is not accounted for. Make a plan (the promote action) and run the work action on it, and this write proceeds — every change leaves a record: a plan, or one line when it is small. Any SCV action clears the block for the session."
done < <(targets)

allow
