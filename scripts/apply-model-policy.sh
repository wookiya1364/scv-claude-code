#!/usr/bin/env bash
# apply-model-policy.sh — apply a model policy to every skills/<action>/SKILL.md frontmatter.
#
# Usage:
#   apply-model-policy.sh --policy <name>
#   apply-model-policy.sh --from-env [--project-dir <dir>]
#
# Policies:
#   session-default   — no model: line at all — every command runs on the Claude Code
#                       session model. THIS IS THE SHIPPED DEFAULT: the committed
#                       skills/*/SKILL.md carry no model: line, and a fresh install changes
#                       nothing about the user's model. (Before this, `recommended` was
#                       baked into the files; with help running every turn, a Fable or
#                       Opus session was silently switched per command.)
#   recommended       — opt-in per-command mapping (light actions on haiku, heavy on opus)
#   all-opus          — every command uses opus
#   all-sonnet        — every command uses sonnet
#   all-haiku         — every command uses haiku
#
# --from-env reads the project's choice: scv/scv_settings.json SCV_MODEL_POLICY first
# (where /scv:set-models persists it), then the legacy .env key for projects that set
# it before settings moved. No value anywhere means session-default — nothing to do.
#
# Idempotent: running twice with the same policy produces no diff.
# Never uses placeholder substitution — only real shell values.

set -euo pipefail

PLUGIN_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMMANDS_DIR="$PLUGIN_ROOT/skills"

COMMANDS=(status report update install-deps set-models sync help promote codegen regression work workspace handoff deck routine mods mods-install mods-remove channel ask-mode catalog-source gear words install)

# recommended policy mapping (single source of truth)
recommended_for() {
  case "$1" in
    status|report|update|install-deps|set-models|workspace|mods|mods-install|mods-remove|channel|ask-mode|catalog-source|words|install) echo "haiku" ;;
    sync|help|promote|codegen|regression|work|handoff|deck|routine|gear) echo "opus" ;;
    *) echo "" ;;
  esac
}

valid_policy() {
  case "$1" in
    recommended|all-opus|all-sonnet|all-haiku|session-default) return 0 ;;
    *) return 1 ;;
  esac
}

resolve_model() {
  local policy="$1" cmd="$2"
  case "$policy" in
    recommended) recommended_for "$cmd" ;;
    all-opus) echo "opus" ;;
    all-sonnet) echo "sonnet" ;;
    all-haiku) echo "haiku" ;;
    session-default) echo "" ;;
  esac
}

update_file() {
  local cmd="$1" target="$2"
  local file="$COMMANDS_DIR/$cmd/SKILL.md"

  if [[ ! -f "$file" ]]; then
    echo "  $cmd: SKIP (file not found: $file)" >&2
    return 0
  fi

  local has_line current
  if grep -qE '^model: ' "$file"; then
    has_line=1
    # Strip trailing CR so CRLF-quirked checkouts (Windows git core.autocrlf=true)
    # don't make current="haiku\r" mismatch target="haiku".
    current="$(grep -E '^model: ' "$file" | head -n1 | sed 's/^model: *//' | tr -d '\r')"
  else
    has_line=0
    current=""
  fi

  if [[ -z "$target" ]]; then
    # session-default: ensure no model: line.
    # Use stdin/stdout + mv (NOT `sed -i`) — BSD sed (macOS) parses -i differently
    # than GNU sed; the stdin/stdout form is portable.
    if [[ "$has_line" == "1" ]]; then
      sed '/^model: /d' "$file" > "$file.tmp" && mv "$file.tmp" "$file"
      echo "  $cmd: removed (was: $current)"
    else
      echo "  $cmd: ok (no model line)"
    fi
    return 0
  fi

  if [[ "$has_line" == "1" ]]; then
    if [[ "$current" == "$target" ]]; then
      echo "  $cmd: ok ($current)"
      return 0
    fi
    sed "s/^model: .*/model: $target/" "$file" > "$file.tmp" && mv "$file.tmp" "$file"
    echo "  $cmd: $current -> $target"
  else
    # Insert "model: $target" before the closing --- of frontmatter (the 2nd --- line).
    # Compare against a CR-stripped copy so CRLF checkouts still match "---".
    awk -v target="$target" '
      BEGIN { fm = 0; inserted = 0 }
      {
        line = $0
        sub(/\r$/, "", line)
        if (line == "---") {
          fm++
          if (fm == 2 && !inserted) {
            print "model: " target
            inserted = 1
          }
        }
        print
      }
    ' "$file" > "$file.tmp"
    mv "$file.tmp" "$file"
    echo "  $cmd: added model: $target"
  fi
}

POLICY=""
PROJECT_DIR="${SCV_PROJECT_DIR:-$PWD}"
FROM_ENV=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --policy)
      if [[ $# -lt 2 ]]; then
        echo "error: --policy requires a value" >&2
        exit 2
      fi
      POLICY="$2"
      shift 2
      ;;
    --from-env)
      FROM_ENV=1
      shift
      ;;
    --project-dir)
      if [[ $# -lt 2 ]]; then
        echo "error: --project-dir requires a value" >&2
        exit 2
      fi
      PROJECT_DIR="$2"
      shift 2
      ;;
    -h|--help)
      sed -n '2,18p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "error: unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [[ "$FROM_ENV" == "1" ]]; then
  # 1) The shared settings file — where /scv:set-models persists the choice.
  SETTINGS_FILE="$PROJECT_DIR/scv/scv_settings.json"
  if [[ -f "$SETTINGS_FILE" ]] && command -v python3 >/dev/null 2>&1; then
    POLICY="$(python3 - "$SETTINGS_FILE" <<'PYEOF' 2>/dev/null || true
import json, sys
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
    v = d.get("SCV_MODEL_POLICY", "")
    print(v.strip() if isinstance(v, str) else "")
except Exception:
    print("")
PYEOF
)"
  fi
  if [[ -n "${POLICY:-}" ]]; then
    echo "model policy from $SETTINGS_FILE: $POLICY"
  else
  # 2) Legacy: projects that set the key in .env before settings moved (pre-0.23.0).
  ENV_FILE="$PROJECT_DIR/.env"
  if [[ ! -f "$ENV_FILE" ]]; then
    echo "no .env at $ENV_FILE — skipping model policy apply."
    exit 0
  fi
  # `grep` exits 1 when SCV_MODEL_POLICY= isn't in .env (a valid, expected case —
  # handled below by the -z check). Under `set -o pipefail` that non-zero would
  # otherwise abort the whole script before reaching that check; `|| true` neutralizes it.
  POLICY="$(grep -E '^SCV_MODEL_POLICY=' "$ENV_FILE" | tail -n1 | sed 's/^SCV_MODEL_POLICY=//' | tr -d '"' | tr -d "'" | tr -d '[:space:]' || true)"
  if [[ -z "$POLICY" ]]; then
    echo "SCV_MODEL_POLICY not set in $ENV_FILE — skipping."
    exit 0
  fi
  fi
fi

if [[ -z "$POLICY" ]]; then
  echo "usage: $0 --policy <recommended|all-opus|all-sonnet|all-haiku|session-default> | --from-env" >&2
  exit 2
fi

if ! valid_policy "$POLICY"; then
  echo "error: invalid policy '$POLICY'" >&2
  echo "valid: recommended | all-opus | all-sonnet | all-haiku | session-default" >&2
  exit 2
fi

echo "Applying model policy: $POLICY"
echo "Target dir: $COMMANDS_DIR"
for cmd in "${COMMANDS[@]}"; do
  target="$(resolve_model "$POLICY" "$cmd")"
  update_file "$cmd" "$target"
done
echo "Done."
