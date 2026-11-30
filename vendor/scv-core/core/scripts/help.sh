#!/usr/bin/env bash
# help.sh — the help action's script. Two forms:
#
#   help.sh                                         a short overview (what SCV is, the actions, where to
#                                                   go) + this project's diagnosis + the next step
#   help.sh --with-context [--model <id>] [--effort <v>]
#                                                   a request came with the call: print only the GUIDE
#                                                   lines of that model's prompting guide, nothing else
#
# The per-turn hook runs the first form and keeps the diagnosis part (lib/force-help.sh
# scv_force_trim_diagnosis). Until 0.109.0 the second form printed a conversation header
# (ARG_CONTEXT · ARG_CONVERSATION · UNFINISHED_CONVERSATIONS · LEGACY_CONVERSATIONS · PROTOCOL) and, for a
# search, an archive index: help chose a conversation mode from them. Help now only rewrites the
# request for the answering model (protocols/help.md), so that header is gone. A free-form argument
# (the old direct form) is never read — it only means "a request came with the call".
# The helper is strictly read-only on the project.
set -uo pipefail

VERBOSE=0
HAS_CONTEXT=0
# v0.59.0+: --model <id> (또는 --model=<id>) — 답하는 모델이 자기 모델 id 를 넘긴다. GUIDE 줄들(이 모델의 프롬프팅 가이드
# 원문을 읽어야 하나)이 나온다.
# 0.89.0+: --effort <값> (또는 --effort=<값>) — 답하는 모델이 자기 세션의 effort 를 알면 함께 넘긴다(권장 effort 요청의
# 지금 값 — 호스트가 값을 주면 그것이 먼저다).
MODEL_ID=""; HAS_MODEL=0; _want_model=0; EFFORT_VAL=""; _want_effort=0
for a in "$@"; do
  if [[ $_want_model -eq 1 ]]; then MODEL_ID="$a"; HAS_MODEL=1; _want_model=0; continue; fi
  if [[ $_want_effort -eq 1 ]]; then EFFORT_VAL="$a"; _want_effort=0; continue; fi
  case "$a" in
    --model) _want_model=1; HAS_MODEL=1; continue ;;
    --model=*) MODEL_ID="${a#--model=}"; HAS_MODEL=1; continue ;;
    --effort) _want_effort=1; continue ;;
    --effort=*) EFFORT_VAL="${a#--effort=}"; continue ;;
  esac
  case "$a" in
    --verbose|-v) VERBOSE=1 ;;
    --with-context|--archive-index) HAS_CONTEXT=1 ;;   # --archive-index: the old search form — same as --with-context now
    *) HAS_CONTEXT=1 ;;                                # a free-form argument: not read, not echoed
  esac
done

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
# Resolve the installed plugin from this script. Claude Code does not guarantee a
# plugin-root environment variable for skill execution.
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Multi-repo workspace awareness (no-op / silent for single repos).
# shellcheck source=lib/workspace.sh
source "$SCRIPT_DIR/lib/workspace.sh"
# shellcheck source=lib/scvroot.sh
source "$SCRIPT_DIR/lib/scvroot.sh"
# shellcheck source=lib/settings.sh
source "$SCRIPT_DIR/lib/settings.sh"
# 설정 표를 이 셸에 한 번 펼쳐 둔다(lib/settings.sh settings_preload) — $(settings_get …) 하위 셸이 물려받는다.
declare -F settings_preload >/dev/null 2>&1 && { settings_preload 2>/dev/null || true; }
# The per-turn hook runs this script on every turn, so it is the first honest chance to close a
# template-version gap (see scv_autosync's header). It does not use scv_init_paths, hence the
# explicit call.
scv_autosync "$(scv_root_dir)"
# shellcheck source=lib/host-profile.sh
source "$SCRIPT_DIR/lib/host-profile.sh"
# shellcheck source=lib/help.sh
source "$SCRIPT_DIR/lib/help.sh"
# shellcheck source=lib/install.sh
source "$SCRIPT_DIR/lib/install.sh"

# A request came with the call: the only thing the rewrite needs from here is which prompting guide
# to read. v0.59.0+ — GUIDE: load|loaded|none (+ GUIDE_FILE / GUIDE_STALE / GUIDE_MISSING); the
# decision lives in lib/model-prompting.sh. Without a model id there is no guide to pick.
if [[ $HAS_CONTEXT -eq 1 ]]; then
  if [[ $HAS_MODEL -eq 1 && -n "$EFFORT_VAL" ]]; then
    bash "$SCRIPT_DIR/model-prompting.sh" guide --model "$MODEL_ID" --effort "$EFFORT_VAL" 2>/dev/null || echo "GUIDE: none"
  elif [[ $HAS_MODEL -eq 1 ]]; then
    bash "$SCRIPT_DIR/model-prompting.sh" guide --model "$MODEL_ID" 2>/dev/null || echo "GUIDE: none"
  else
    echo "GUIDE: none"
  fi
  exit 0
fi

# --- Short overview (no request) ----------------------------------------------
# What SCV is in two lines, the actions, and where to go. The frame is a pure function
# (lib/help.sh scv_help_overview); the action list below is its data.
SCV_HELP_ACTIONS="$(cat <<'EOF'
  /scv:help       Rewrite a request for the answering model (with a request) · this overview (without)
  /scv:install    First-time setup in one run — workflow files, settings, language, tool check
  /scv:status     scv/raw/ change detection + active promote plans + graph status
  /scv:promote    scv/raw/ → scv/promote/<YYYYMMDD>-<author>-<slug>/ + graph refresh
  /scv:work       Implement promote plan → test → optionally archive
  /scv:codegen    TDD-first variant of /scv:work — TESTS drives code (Red→Green per case)
  /scv:regression Run accumulated archived regression + auto-skip supersedes/obsolete + failure triage
  /scv:report     Phase report to Slack/Discord (with artifacts)
  /scv:sync       Safe merge on template version bump
  /scv:workspace  Multi-repo setup: join an umbrella / create a root / detach (interactive, no flags)
  /scv:handoff    Multi-repo: declare another repo needs corresponding dev (→ root scv repo)
  action:routine    Run a named maintenance routine from scv/routines/ (--list to enumerate)
  /scv:update     Claude Code marketplace update guide
  action:mods       Update the installed SCV mods and list them (mods-install / mods-remove pick one)
  action:channel    Switch the installed SCV between dev / stage / prod (try new work before a release)
  action:ask-mode   Ask only at the start and the end (ends) or everywhere (all) — no argument flips
  action:catalog-source  No comments in code — the pure-function catalog is the source (on moves them now; off lifts the ban)
  action:gear       Run, list, check or make gears — the project's own reusable work units in scv/gears/ (small scripts + one judgment step)
  action:words      Show or change the project's word dictionary — say B instead of A, its inflections included (scv/words/)
  /scv:set-models Explain Claude Code session-level model selection compatibility
EOF
)"
scv_help_overview "$(settings_get SCV_LANG 2>/dev/null | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]' || true)" "$SCV_HELP_ACTIONS"
printf '\n\n'

# --- Raw change banner (quick read of scv/readpath.json) ---------------------
# Only show when there are changes and readpath.sh is present.
READPATH_SH="$PLUGIN_ROOT/scripts/readpath.sh"
if [[ -x "$READPATH_SH" ]] && [[ -d "scv/raw" ]]; then
  COUNTS=$(bash "$READPATH_SH" status-counts 2>/dev/null || true)
  # parses "added=N modified=N removed=N total=N"
  TOTAL=$(printf '%s' "$COUNTS" | sed -n 's/.*total=\([0-9]*\).*/\1/p')
  TOTAL=${TOTAL:-0}
  if [[ "$TOTAL" -gt 0 ]]; then
    ADDED=$(printf '%s' "$COUNTS" | sed -n 's/.*added=\([0-9]*\).*/\1/p')
    MODIFIED=$(printf '%s' "$COUNTS" | sed -n 's/.*modified=\([0-9]*\).*/\1/p')
    REMOVED=$(printf '%s' "$COUNTS" | sed -n 's/.*removed=\([0-9]*\).*/\1/p')
    echo ""
    echo "[scv/raw] ${ADDED:-0} added · ${MODIFIED:-0} modified · ${REMOVED:-0} removed → /scv:status or /scv:promote"
  fi
  # Lifecycle summary: docs still outside scv/raw/stale/ were never consumed
  # by any promote — surface them even when the change-window diff is quiet.
  LC_COUNTS=$(bash "$READPATH_SH" lifecycle-counts 2>/dev/null || true)
  UNUSED=$(printf '%s' "$LC_COUNTS" | sed -n 's/.*unused=\([0-9]*\).*/\1/p')
  UNUSED=${UNUSED:-0}
  if [[ "$UNUSED" -gt 0 ]]; then
    echo "[scv/raw] ${UNUSED} doc(s) never promoted (outside scv/raw/stale/) → /scv:status for the list"
  fi
fi

# --- Dynamic diagnosis of current project ------------------------------------
PROJECT_PWD="$(pwd)"
echo "──────────────────────────────────────────────────────────────────────"
echo " Current project diagnosis ($PROJECT_PWD)"
echo "──────────────────────────────────────────────────────────────────────"

# --- Pre-flight banner: surface missing core deps immediately (v0.11.5+) -----
# Without this, dependency issues only showed up below the hydration/.env block,
# so first-time users on Ubuntu/Alpine without curl/jq could miss them.
_scv_pre_probe_missing=()
for _cmd in git gh curl jq; do
  command -v "$_cmd" >/dev/null 2>&1 || _scv_pre_probe_missing+=("$_cmd")
done
if [[ ${#_scv_pre_probe_missing[@]} -gt 0 ]]; then
  echo
  echo "  ⚠  Missing dependencies: ${_scv_pre_probe_missing[*]}"
  echo "     Run '/scv:install-deps' for OS-specific install commands."
  echo "     (Detailed check appears below.)"
  echo
fi
unset _scv_pre_probe_missing _cmd

HYDRATED=0
STATE_CONFLICT=0
STATE_POINTER_BROKEN=0
ENV_SET=0
RAW_COUNT=0

# Hydration check. A wrapper-declared legacy index is accepted for reads until
# its adapter migrates the project to the shared SCV.md index.
SCV_INDEX_PATH="$(scv_state_index_path scv)"
SCV_INDEX_CONFLICTS="$(scv_state_index_conflicts scv)"
SCV_BROKEN_POINTERS="$(scv_state_index_broken_pointers scv)"
if [[ -n "$SCV_BROKEN_POINTERS" ]]; then
  STATE_POINTER_BROKEN=1
  STATE_CONFLICT=1
  echo "STATE_INDEX_BROKEN_POINTER:"
  printf '  %s\n' "$SCV_BROKEN_POINTERS"
fi
if [[ -n "$SCV_INDEX_CONFLICTS" ]]; then
  STATE_CONFLICT=1
  echo "STATE_INDEX_CONFLICT:"
  printf '  %s\n' "$SCV_INDEX_CONFLICTS"
fi
if [[ -f "$SCV_INDEX_PATH" && -f "scv/PROMOTE.md" ]]; then
  HYDRATED=1
  echo "  [✓] hydrate complete ($SCV_INDEX_PATH + scv/PROMOTE.md exist)"
else
  echo "  [✗] hydrate not done ($SCV_INDEX_PATH / scv/PROMOTE.md missing)"
fi

# 설정 확인. 값은 settings_get 으로만 읽는다 — 직접 파일을 뒤지지 않는다.
SETTINGS_FILE="${SCV_SETTINGS_FILE:-scv/scv_settings.json}"
SECRET_FILE="${SCV_SETTINGS_SECRET_FILE:-scv/scv_settings.secret.json}"
# Free-form messages are prepared by the per-turn hook (rewrite + registration) unless
# SCV_ALWAYS_ON=off (same reading as the hook: absent or anything but off = on). Decides whether
# the next-action text says "just say it" or names the help command.
ALWAYS_ON="$(settings_get SCV_ALWAYS_ON 2>/dev/null | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]' || true)"
[[ "$ALWAYS_ON" == "off" ]] || ALWAYS_ON="on"

if [[ -f "$SETTINGS_FILE" || -f "$SECRET_FILE" ]]; then
  prov="$(settings_get NOTIFIER_PROVIDER 2>/dev/null)"
  if [[ -n "$prov" ]]; then
    token_ok=0
    case "$prov" in
      slack)
        [[ "$(settings_get SLACK_BOT_TOKEN 2>/dev/null)" == xoxb-* ]] && token_ok=1 ;;
      discord)
        dtok="$(settings_get DISCORD_BOT_TOKEN 2>/dev/null)"
        [[ -n "$dtok" && "$dtok" != REPLACE* ]] && token_ok=1 ;;
    esac
    if [[ $token_ok -eq 1 ]]; then
      ENV_SET=1
      echo "  [✓] settings configured (NOTIFIER_PROVIDER=$prov, token present)"
    else
      echo "  [△] settings present but token unset (NOTIFIER_PROVIDER=$prov) — put it in $SECRET_FILE"
    fi
  else
    echo "  [i] settings present — notifications not set (optional, /scv:report only)"
  fi
else
  # 0.34.0: 액션 시작 때 자동으로 생기므로 여기 오면 hydrate 가 안 됐거나 쓰기가 막힌 것이다.
  echo "  [✗] $SETTINGS_FILE missing — it is created automatically when an action starts;"
  echo "        if it keeps missing, run once: bash \"\$CLAUDE_PLUGIN_ROOT/scripts/settings-ensure.sh\""
fi

# --- Dependency check (v0.5.1+) ----------------------------------------------
# Detects external CLI tools SCV uses. `required` = breaks core flows when
# missing. `recommended` = breaks one platform/feature. `optional` = graceful
# degrade (SCV still works, just without that feature).
DEP_MISSING_HARD=()
DEP_MISSING_SOFT=()
echo "  Dependency check:"

_scv_check_dep() {
  local cmd="$1" tier="$2" desc="$3"
  if command -v "$cmd" >/dev/null 2>&1; then
    printf '    [✓] %-8s — %s\n' "$cmd" "$desc"
    return
  fi
  case "$tier" in
    required|recommended)
      printf '    [✗] %-8s — %s\n' "$cmd" "$desc"
      DEP_MISSING_HARD+=("$cmd")
      ;;
    optional)
      printf '    [△] %-8s — %s (optional, graceful degrade)\n' "$cmd" "$desc"
      DEP_MISSING_SOFT+=("$cmd")
      ;;
  esac
}

_scv_check_dep git     required    "git operations (core)"
_scv_check_dep gh      recommended "GitHub PR auto-create (SCV_PR_PLATFORM=github)"
_scv_check_dep glab    recommended "GitLab MR auth (preferred over a stored GITLAB_TOKEN)"
_scv_check_dep curl    recommended "GitLab MR + Slack/Discord HTTP"
_scv_check_dep jq      recommended "JSON parsing for GitLab MR + Notifier"
_scv_check_dep ffmpeg  optional    "PR video → GIF inline preview"
_scv_check_dep python3 optional    "attachments_status cache parsing"
unset -f _scv_check_dep


if [[ ${#DEP_MISSING_HARD[@]} -gt 0 || ${#DEP_MISSING_SOFT[@]} -gt 0 ]]; then
  # 빈 목록은 ${a[@]+...} 로 읽는다(v0.63.0) — bash 3.2 + set -u 는 빈 "${a[@]}" 를 unbound 로 보고 여기서 멈춰,
  # 매 턴 훅의 진단 아래쪽(자료 · 계획 · 보관 개수)이 잘렸다. bash 4.4+ 출력은 그대로다.
  ALL_MISSING=(${DEP_MISSING_HARD[@]+"${DEP_MISSING_HARD[@]}"} ${DEP_MISSING_SOFT[@]+"${DEP_MISSING_SOFT[@]}"})
  echo "    Install hint: run '/scv:install-deps' for OS-specific commands, or:"
  echo "      macOS:          brew install ${ALL_MISSING[*]}"
  echo "      Debian/Ubuntu:  sudo apt install ${ALL_MISSING[*]}"
  if printf '%s\n' "${ALL_MISSING[@]}" | grep -qx gh; then
    echo "    (gh on Debian/Ubuntu needs the GitHub apt repo — see https://github.com/cli/cli/blob/trunk/docs/install_linux.md)"
  fi
  if printf '%s\n' "${ALL_MISSING[@]}" | grep -qx glab; then
    echo "    (glab — install via https://gitlab.com/gitlab-org/cli/-/blob/main/docs/installation.md, then run 'glab auth login')"
  fi
fi

# Raw inventory
if [[ -d "scv/raw" ]]; then
  RAW_COUNT=$(find scv/raw -type f ! -name 'README.md' 2>/dev/null | wc -l | tr -d ' ')
  if [[ "$RAW_COUNT" -gt 0 ]]; then
    echo "  [i] scv/raw has $RAW_COUNT item(s) — consider /scv:promote to refine"
  fi
fi

# Raw changes since last index (reuses readpath.sh earlier banner logic)
RAW_CHANGES_TOTAL=0
if [[ -x "$READPATH_SH" && -d "scv/raw" ]]; then
  # 위 배너가 이미 센 값을 다시 쓴다 — 같은 status-counts 를 두 번 부르던 자리(매 턴 훅 진단).
  COUNTS2="${COUNTS-}"
  [[ -n "$COUNTS2" ]] || COUNTS2=$(bash "$READPATH_SH" status-counts 2>/dev/null || true)
  RAW_CHANGES_TOTAL=$(printf '%s' "$COUNTS2" | sed -n 's/.*total=\([0-9]*\).*/\1/p')
  RAW_CHANGES_TOTAL=${RAW_CHANGES_TOTAL:-0}
fi

# Active promote plans (dir-based with PLAN.md)
ACTIVE_PLANS=()
if [[ -d "scv/promote" ]]; then
  for d in scv/promote/*/; do
    [[ -d "$d" && -f "${d}PLAN.md" ]] || continue
    ACTIVE_PLANS+=("$(basename "$d")")
  done
fi
if [[ ${#ACTIVE_PLANS[@]} -gt 0 ]]; then
  echo "  [i] scv/promote has ${#ACTIVE_PLANS[@]} active plan(s): ${ACTIVE_PLANS[0]}${ACTIVE_PLANS[1]+ …}"
fi

# Archive count (info-only)
ARCHIVED_COUNT=0
if [[ -d "scv/archive" ]]; then
  for d in scv/archive/*/; do
    [[ -d "$d" ]] && ARCHIVED_COUNT=$((ARCHIVED_COUNT+1))
  done
  if [[ "$ARCHIVED_COUNT" -gt 0 ]]; then
    echo "  [i] scv/archive has $ARCHIVED_COUNT completed plan(s) stored"
  fi
fi

# Workspace (multi-repo nesting). Silent for single repos → single-repo output
# stays byte-identical. WS_MODE / WS_INCOMING are reused by Recommended next action.
WS_MODE="$(scv_resolve_mode 2>/dev/null || echo SINGLE)"
WS_INCOMING=0
if [[ "$WS_MODE" == "CHILD" ]]; then
  WS_ID="$(scv_repo_id)"
  echo "  [i] Workspace: CHILD · repo_id: ${WS_ID:-?} · role: $(scv_role) · root: $(scv_root)"
  if scv_root_reachable; then
    WS_INCOMING=$("$SCRIPT_DIR/handoff.sh" list --to "$WS_ID" 2>/dev/null | grep -c '^' || true)
    echo "      incoming handoffs addressed to this repo: $WS_INCOMING"
  else
    echo "      (workspace root not synced locally — 'git pull' the root to see handoffs)"
  fi
elif [[ "$WS_MODE" == "ROOT" ]]; then
  WS_MEMBERS=$(grep -cE '^[[:space:]]*-[[:space:]]*id:' "$WS_MANIFEST" 2>/dev/null || echo 0)
  WS_OPEN=$(find scv/handoffs/raw -name 'HANDOFF-*.md' 2>/dev/null | wc -l | tr -d ' ')
  echo "  [i] Workspace: ROOT (umbrella) · members: $WS_MEMBERS · handoffs: ${WS_OPEN:-0}"
fi

echo ""
echo "──────────────────────────────────────────────────────────────────────"
echo " Recommended next action"
echo "──────────────────────────────────────────────────────────────────────"

# --- Recommend next step based on state --------------------------------------
if [[ $STATE_POINTER_BROKEN -eq 1 ]]; then
  cat <<'EOF'
  State-index pointer is broken. Read-only diagnosis is available, but SCV
  will not hydrate, sync, migrate, or recreate state automatically.
  Restore scv/SCV.md or restore the legacy state file from its backup.
EOF
elif [[ $STATE_CONFLICT -eq 1 ]]; then
  cat <<'EOF'
  State-index conflict detected. Read-only diagnosis is available, but SCV
  will not hydrate, sync, migrate, or choose one file automatically.
  Reconcile the listed files explicitly before any mutating action.
EOF
elif [[ $HYDRATED -eq 0 ]]; then
  # One line that points at the first-time setup action (lib/install.sh) — a project that is not
  # hydrated on purpose must not get a longer diagnosis every turn.
  scv_first_run_line 0; printf '\n'
elif [[ "$RAW_CHANGES_TOTAL" -gt 0 ]]; then
  cat <<EOF
  Detected changes in scv/raw/ ($RAW_CHANGES_TOTAL item(s) total).

  Use this command to refine into a promote plan:

      /scv:promote

  Or to inspect the diff first:

      /scv:status

  (To only mark current state as baseline and defer planning: /scv:status --ack)
EOF
elif [[ ${#ACTIVE_PLANS[@]} -gt 0 ]]; then
  FIRST_SLUG="${ACTIVE_PLANS[0]}"
  if [[ ${#ACTIVE_PLANS[@]} -eq 1 ]]; then
    PLAN_HINT="Use this command to start implementation + tests:

      /scv:work $FIRST_SLUG"
  else
    PLAN_HINT="Use this command to start with the oldest plan, or /scv:status for the full list:

      /scv:work $FIRST_SLUG       # oldest plan first
      /scv:status                 # all plans + graph status"
  fi
  cat <<EOF
  ${#ACTIVE_PLANS[@]} active promote plan(s) found.

  $PLAN_HINT

  After tests pass, /scv:work asks whether to move to archive interactively.
EOF
else
  cat <<'EOF'
  Ready — no immediate action required.

  Start a new loop with one of:

EOF
  if [[ "$ALWAYS_ON" == "off" ]]; then
    cat <<'EOF'
  - Ask for something        : /scv:help "<what you want>" — rewritten for this model, then answered
  - Drop new material        : add files to scv/raw/, then /scv:status
EOF
  else
    cat <<'EOF'
  - Just say what you want   : describe it in plain words in this chat — every
                               message reaches SCV on its own (no command needed)
  - Drop new material        : add files to scv/raw/, then say so
EOF
  fi
  cat <<'EOF'
  - Ralph Loop autoloop      : external integration using loop-runner.md
  - Manual phase report      : /scv:report "Phase 1 — ..." passed --summary "..."
EOF
fi

# Notifications are optional — only /scv:report and PR notices use them, so a
# missing notifier never takes the recommended-next-action slot (0.69.1). An
# existing settings file is never overwritten by a suggested command.
if [[ $HYDRATED -eq 1 && $ENV_SET -eq 0 && $STATE_CONFLICT -eq 0 && $STATE_POINTER_BROKEN -eq 0 ]]; then
  echo ""
  if [[ -f "$SETTINGS_FILE" ]]; then
    cat <<EOF
  (Optional) Team notifications for /scv:report: set NOTIFIER_PROVIDER
  (slack or discord) in $SETTINGS_FILE — keep your other settings — and put the
  bot token in $SECRET_FILE (git-ignored).
EOF
  else
    cat <<EOF
  (Optional) Team notifications for /scv:report: copy
  scv/scv_settings.example.json to $SETTINGS_FILE (none exists yet), set
  NOTIFIER_PROVIDER, and put the bot token in $SECRET_FILE (git-ignored).
EOF
  fi
fi

# Additive workspace recommendation — surfaces incoming cross-repo work regardless
# of the main next-action above. Only fires for a CHILD with pending handoffs.
if [[ "$WS_MODE" == "CHILD" && "${WS_INCOMING:-0}" -gt 0 ]]; then
  echo ""
  echo "  ⮕ Workspace: $WS_INCOMING incoming handoff(s) — another repo asked this repo for corresponding dev:"
  echo "       /scv:promote          # scaffold PLAN+TESTS from a handoff"
  echo "       /scv:codegen <slug>   # implement (TDD)"
  echo "       /scv:status           # see all incoming handoffs"
fi
if [[ "$WS_MODE" == "ROOT" && "${WS_OPEN:-0}" -gt 0 ]]; then
  echo ""
  echo "  ⮕ Workspace (umbrella): ${WS_OPEN} handoff(s) coordinating across repos."
  echo "       /scv:status           # full list with status (open/claimed/done) per target"
  echo "       Each child repo pulls this umbrella, then /scv:promote → /scv:codegen."
fi

echo ""
echo "──────────────────────────────────────────────────────────────────────"
echo " Learn more"
echo "──────────────────────────────────────────────────────────────────────"
cat <<EOF
  Each skill supports --help or -h:
    /scv:report -h
    /scv:promote --help

  Plugin root:
    $PLUGIN_ROOT

  Key documents (created under scv/ after hydrate — project-root instructions are untouched):
    $SCV_INDEX_PATH     — resolved SCV workflow index + rules
    scv/PROMOTE.md    — raw → promote → archive promotion convention

EOF
