#!/usr/bin/env bash
# bash 4+ required (associative arrays). macOS ships 3.2 — auto-escalate to brew bash.
if (( BASH_VERSINFO[0] < 4 )); then
  for _b in /opt/homebrew/bin/bash /usr/local/bin/bash; do
    [[ -x "$_b" ]] && exec "$_b" "$0" "$@"
  done
  echo "Error: SCV requires bash 4+. Install via 'brew install bash'." >&2
  exit 1
fi

# work.sh — context emitter for /scv:work + archive move helper.
#
# Usage:
#   work.sh                       List active promote plans (no slug → prompt user)
#   work.sh <slug>                Resolve folder, emit PLAN / TESTS / Related docs
#   work.sh <module> <slug>       (monorepo) target <module>/scv, e.g. work.sh FE add-x
#   work.sh <slug> --archive      Move promote/<slug>/ → archive/<slug>/
#                                 Auto-writes ARCHIVED_AT.md.
#   work.sh <slug> --archive --reason="..."
#   work.sh --fast "<intent>"     Removed — every change goes through a plan;
#                                 prints where to go instead and exits 2.
#
# Output header (same style as promote-helper.sh) — Claude Code parses these keys:
#   MODE / TODAY / AUTHOR / GRAPH_STATUS / GRAPH_DIR
#   TARGET_SLUG / TARGET_DIR / PLAN_FILE / TESTS_FILE
#
# Content blocks:
#   === active promote plans ===
#   === related documents (from PLAN.md) ===

set -uo pipefail

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
READPATH="$SCRIPT_DIR/readpath.sh"
# shellcheck source=lib/yaml.sh
source "$SCRIPT_DIR/lib/yaml.sh"
# shellcheck source=lib/env.sh
source "$SCRIPT_DIR/lib/env.sh"
# shellcheck source=lib/scvroot.sh
source "$SCRIPT_DIR/lib/scvroot.sh"
# shellcheck source=lib/host-profile.sh
source "$SCRIPT_DIR/lib/host-profile.sh"
env_load 2>/dev/null || true

MODE="prepare"
TARGET_SLUG=""
REASON=""
SCV_TARGET=""
FAST_INTENT=""

for a in "$@"; do
  case "$a" in
    --archive)    MODE="archive" ;;
    --fast)       MODE="fast" ;;
    --fast=*)     MODE="fast"; FAST_INTENT="${a#--fast=}" ;;
    --reason=*)   REASON="${a#--reason=}" ;;
    -h|--help)
      sed -n '2,16p' "$0"; exit 0 ;;
    -*)  echo "Unknown flag: $a" >&2; exit 1 ;;
    *)
      # The removed --fast flag took a free-form intent — keep reading it as the
      # payload, not a slug, so the caller gets the removal notice and not a slug error.
      if [[ "$MODE" == "fast" && -z "$FAST_INTENT" ]]; then
        FAST_INTENT="$a"
      elif [[ -z "$SCV_TARGET" && -z "$TARGET_SLUG" ]] && scv_target_path "$a" >/dev/null 2>&1; then
        SCV_TARGET="$a"          # leading module dir (monorepo), e.g. `work FE <slug>`
      elif [[ -z "$TARGET_SLUG" ]]; then
        TARGET_SLUG="$a"
      else
        echo "Multiple slugs not supported: $a" >&2; exit 1
      fi ;;
  esac
done

# Resolve scv/ (monorepo-nested aware; optional leading module target).
scv_init_paths "$SCV_TARGET"

# ---------- header ----------
echo "MODE: $MODE"
# Emit the resolved scv dir so downstream steps (regression / archive / PR) can
# thread the same module target. "scv" = standalone/root; else a nested module.
echo "SCV_DIR: $SCV_DIR"
echo "TODAY: $(date +%Y-%m-%d)"

AUTHOR=""
if command -v git >/dev/null 2>&1; then
  raw_name=$(git config user.name 2>/dev/null || true)
  if [[ -n "$raw_name" ]]; then
    AUTHOR=$(printf '%s' "$raw_name" | tr '[:upper:]' '[:lower:]' | tr ' ' '-' | tr -cd '[:alnum:]-_')
  fi
fi
[[ -z "$AUTHOR" ]] && AUTHOR="unknown"
echo "AUTHOR: $AUTHOR"

# ---------- the removed fast-path declaration ----------
# Until 0.92.x a change of a few lines could skip the plan by declaring itself here
# (PROMOTE.md §1.6). The turn-end check (0.87.0+) already refused a turn that changed
# files without a plan record, so the document allowed what the check blocked. The
# path is closed: every change leaves a record — a plan, or one line when it is small
# (0.107.0+, plan-link.sh exempt --kind small). A release and a Core sync stay exempt. The flag is kept so an old habit
# gets told where to go instead of an "unknown flag".
if [[ "$MODE" == "fast" ]]; then
  cat >&2 <<'REMOVED'
FAST_REMOVED: the fast-path is gone — every change leaves a record.
  A small change (a value, a line or two): plan-link.sh exempt --kind small --why "<what was changed>".
  Anything larger: make a plan first (the promote action), then run the work action on it.
  Only a release and a Core sync need no plan: plan-link.sh exempt --kind release|sync --why "<one line>".
REMOVED
  exit 2
fi

# SCV 자체 그래프 (v0.51.0+). 낡았으면 여기서 자동으로 다시 만든다(bash+jq, 목표 2초 안).
# jq 가 없으면 unavailable, SCV_GRAPH=off 면 off — 어느 쪽도 이 스크립트를 막지 않는다.
GRAPH_DIR="scv/.graph"
GRAPH_STATUS="$(bash "$SCRIPT_DIR/graph.sh" ensure 2>/dev/null | sed -n 's/^GRAPH_STATUS: //p' | head -1)"
[[ -n "$GRAPH_STATUS" ]] || GRAPH_STATUS="unavailable"
echo "GRAPH_STATUS: $GRAPH_STATUS"
[[ "$GRAPH_STATUS" == "built" ]] && echo "GRAPH_DIR: $GRAPH_DIR"
# Graft 어댑터 (v0.51.0+, 선택) — 있으면 ready, 없으면 absent 한 줄. 아래 IMPACT 절 뒤에 후보 블록.
GRAFT_OUT="$(bash "$SCRIPT_DIR/graft.sh" status 2>/dev/null)"
GRAFT_STATUS="$(printf '%s\n' "$GRAFT_OUT" | sed -n 's/^GRAFT_STATUS: //p' | head -1)"
echo "GRAFT_STATUS: ${GRAFT_STATUS:-absent}"
# 안내 한 줄 (0.55.0) — graft.sh 가 낸 그대로. 문구는 lib/graft.sh 한 곳.
printf '%s\n' "$GRAFT_OUT" | grep '^GRAFT_NOTICE: ' | head -1

# ---------- helpers ----------

# resolve_target <slug>
# Emits the resolved path on stdout, or on multiple matches emits one per line
# Returns: 0 single match, 1 no match, 2 ambiguous
resolve_target() {
  local slug="$1"
  if [[ -d "$PROMOTE_DIR/$slug" ]]; then
    echo "$PROMOTE_DIR/$slug"
    return 0
  fi
  local hits=()
  while IFS= read -r d; do
    [[ -d "$d" ]] || continue
    local name
    name=$(basename "$d")
    if [[ "$name" == *"$slug"* ]]; then
      hits+=("$d")
    fi
  done < <(find "$PROMOTE_DIR" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | LC_ALL=C sort)

  if [[ ${#hits[@]} -eq 1 ]]; then
    echo "${hits[0]}"
    return 0
  fi
  if [[ ${#hits[@]} -gt 1 ]]; then
    printf '%s\n' "${hits[@]}"
    return 2
  fi
  return 1
}

list_promote_plans() {
  echo "=== active promote plans ==="
  local count=0
  for d in "$PROMOTE_DIR"/*/; do
    [[ -d "$d" ]] || continue
    local name title
    name=$(basename "$d")
    if [[ -f "${d}PLAN.md" ]]; then
      title=$(awk '/^title:/{sub(/^title: */, ""); gsub(/"/, ""); print; exit}' "${d}PLAN.md" 2>/dev/null)
      count=$((count+1))
      if [[ -n "$title" ]]; then
        echo "- $name  — $title"
      else
        echo "- $name"
      fi
    fi
  done
  [[ $count -eq 0 ]] && echo "(none)"
}

# ---------- archive mode ----------

if [[ "$MODE" == "archive" ]]; then
  if [[ -z "$TARGET_SLUG" ]]; then
    echo "ERROR: --archive requires <slug>" >&2
    exit 1
  fi
  if resolved=$(resolve_target "$TARGET_SLUG"); then
    :
  else
    rc=$?
    if [[ $rc -eq 2 ]]; then
      echo "ERROR: ambiguous slug '$TARGET_SLUG'; multiple matches:" >&2
      echo "$resolved" >&2
    else
      echo "ERROR: no promote folder matches slug '$TARGET_SLUG'" >&2
    fi
    exit 1
  fi
  TARGET_DIR="$resolved"
  NAME=$(basename "$TARGET_DIR")
  DEST="$ARCHIVE_DIR/$NAME"
  if [[ -e "$DEST" ]]; then
    echo "ERROR: archive destination already exists: $DEST" >&2
    exit 1
  fi
  # 마무리 보고(WRAPUP.md)가 다 채워졌는지 옮기기 전에 본다 — 막히면 아무것도 옮기거나 쓰지 않는다.
  # 보고 파일도 없고 계획 문서가 그 파일을 가리키지도 않는 옛 계획은 알림 한 줄만 내고 지나간다.
  if WRAPUP_CHECK="$(bash "$SCRIPT_DIR/wrapup.sh" check "$TARGET_DIR")"; then
    :
  else
    echo "$WRAPUP_CHECK" >&2
    echo "ERROR: not archived — fill every field of $TARGET_DIR/WRAPUP.md, then run the archive again" >&2
    exit 1
  fi
  # 0.120.0+ 검토 자료(계획 20261206-wookiya1364-review-flow-replay-gallery): 지금 설정과 계획의 표시가 모두 replay 면 만든 뒤의
  # 재생 화면이 있어야 보관된다 — 없거나 기록보다 낡았으면 아무것도 옮기지 않는다. 설정 flow · off, 표시 없는 계획, jq 없음은 지나간다.
  if [[ -f "$SCRIPT_DIR/flow.sh" && -f "$SCRIPT_DIR/lib/flow.sh" ]] && command -v jq >/dev/null 2>&1; then
    declare -F scv_flow_end_gate >/dev/null 2>&1 || source "$SCRIPT_DIR/lib/flow.sh" 2>/dev/null || true
    declare -F settings_get >/dev/null 2>&1 || source "$SCRIPT_DIR/lib/settings.sh" 2>/dev/null || true
    RV_SET=""; declare -F settings_get >/dev/null 2>&1 && RV_SET="$(settings_get SCV_REVIEW_VISUAL 2>/dev/null | tr -d '"[:space:]')"
    RV_STATE="$(bash "$SCRIPT_DIR/flow.sh" state "$TARGET_DIR" 2>/dev/null)"
    RV_MARK="$(printf '%s\n' "$RV_STATE" | sed -n 's/^MARK: //p')"
    RV_REPLAY="$(printf '%s\n' "$RV_STATE" | sed -n 's/^REPLAY: //p')"
    if declare -F scv_flow_end_gate >/dev/null 2>&1 && [[ -n "$RV_REPLAY" ]] \
       && [[ "$(scv_flow_end_gate "$(scv_review_mode "$RV_SET")" "$RV_MARK" "$RV_REPLAY")" == deny ]]; then
      echo "ERROR: not archived — 재생 화면이 $([[ "$RV_REPLAY" == stale ]] && printf '기록보다 낡았다' || printf '없다'): 시험과 실행을 flow.sh run 으로 돌려 기록하고 flow.sh replay $NAME 로 만든 뒤 다시 보관한다" >&2
      exit 1
    fi
  fi
  # 0.107.0+ 끝내는 문(계획 20261129-wookiya1364-one-shot-loop): 이번 일이 안 쓰게 만든 코드 · 없는 함수를 부르는 시험이 남았거나
  # 순수 함수 사전이 코드와 다르면 옮기지 않는다. 사전이 주석에서 만들어지는 프로젝트는 검사 앞에서 사전을 다시 만든다(사전이 원본인
  # 프로젝트는 만들지 않는다 — 원본을 고쳐 쓰지 않는다). 검사 스크립트나 사전이 없으면 그 검사는 건너뛴다.
  # 끄기: 설정 SCV_FINISH_GATE=off — 0.106 과 같다. 사전 검사만 끄기: SCV_CATALOG_GATE=off (계획 끝 검사와 같은 스위치).
  declare -F settings_get >/dev/null 2>&1 || source "$SCRIPT_DIR/lib/settings.sh" 2>/dev/null || true
  FG_SW=""; declare -F settings_get >/dev/null 2>&1 && FG_SW="$(settings_get SCV_FINISH_GATE 2>/dev/null | tr -d '"[:space:]' | tr '[:upper:]' '[:lower:]' || true)"
  if [[ "$FG_SW" != off && -f "$SCRIPT_DIR/dead-code.sh" && -f "$SCRIPT_DIR/lib/dead-code.sh" ]] && source "$SCRIPT_DIR/lib/dead-code.sh" 2>/dev/null; then
    FG_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || true)"
    FG_DEAD_OUT="$(bash "$SCRIPT_DIR/dead-code.sh" check 2>&1 || true)"
    FG_DEAD="$(printf '%s\n' "$FG_DEAD_OUT" | grep -c '^DEAD: ' || true)"; FG_STALE="$(printf '%s\n' "$FG_DEAD_OUT" | grep -c '^STALE-TEST: ' || true)"
    FG_CAT=none; FG_CAT_OUT=""
    FG_CSW=""; declare -F settings_get >/dev/null 2>&1 && FG_CSW="$(settings_get SCV_CATALOG_GATE 2>/dev/null | tr -d '"[:space:]' | tr '[:upper:]' '[:lower:]' || true)"
    if [[ "$FG_CSW" != off && -n "$FG_ROOT" && -f "$SCRIPT_DIR/pure-catalog.sh" ]]; then
      if [[ -f "$FG_ROOT/core/scripts/pure-catalog.sh" && -f "$FG_ROOT/core/contracts/purity.md" ]]; then
        (cd "$FG_ROOT" && bash core/scripts/pure-catalog.sh build >/dev/null 2>&1) || true
        if FG_CAT_OUT="$(cd "$FG_ROOT" && bash core/scripts/pure-catalog.sh check 2>&1)"; then FG_CAT=ok; else FG_CAT=fail; fi
      elif [[ -d "$FG_ROOT/scv/core/catalog/pure" ]]; then
        [[ -f "$FG_ROOT/scv/core/catalog/pure/SOURCE" ]] || (cd "$FG_ROOT" && bash "$SCRIPT_DIR/pure-catalog.sh" build --project >/dev/null 2>&1) || true
        if FG_CAT_OUT="$(cd "$FG_ROOT" && bash "$SCRIPT_DIR/pure-catalog.sh" check --project 2>&1)"; then FG_CAT=ok; else FG_CAT=fail; fi
      fi
    fi
    FG_WHY="$(scv_finish_gate "${FG_DEAD:-0}" "${FG_STALE:-0}" "$FG_CAT")"
    if [[ "$FG_WHY" != pass ]]; then
      printf '%s\n' "$FG_DEAD_OUT" | grep -E '^(DEAD|STALE-TEST|KEPT): ' >&2 || true
      [[ "$FG_CAT" == fail ]] && printf '%s\n' "$FG_CAT_OUT" | tail -n 20 >&2
      echo "ERROR: not archived — $FG_WHY. Delete the code and tests named above (or keep a name with its reason in scv/core/dead-code.keep), bring the dictionary up to date, then run the archive again" >&2
      exit 1
    fi
    printf '%s\n' "$FG_DEAD_OUT" | tail -n 1
  fi
  mkdir -p "$ARCHIVE_DIR"
  mv "$TARGET_DIR" "$DEST"

  ARCHIVED_DATE=$(date +%Y-%m-%d)
  REASON_LINE="${REASON:-tests passed}"
  BODY_REASON=$(printf '%s' "${REASON:-All TESTS scenarios passed}")

  # Extract supersedes from the newly-archived PLAN.md (if any) so the
  # archive record preserves the audit trail of what this plan replaced.
  # regression.sh reads from PLAN.md directly; ARCHIVED_AT.md is for humans.
  SUPERSEDES_BLOCK=""
  PLAN_IN_ARCHIVE="$DEST/PLAN.md"
  if [[ -f "$PLAN_IN_ARCHIVE" ]]; then
    SUPERSEDES_ITEMS=$(yaml_get_list "$PLAN_IN_ARCHIVE" supersedes)
    if [[ -n "$SUPERSEDES_ITEMS" ]]; then
      SUPERSEDES_BLOCK="supersedes:
"
      while IFS= read -r item; do
        [[ -z "$item" ]] && continue
        SUPERSEDES_BLOCK="${SUPERSEDES_BLOCK}  - ${item}
"
      done <<< "$SUPERSEDES_ITEMS"
    fi
  fi

  cat > "$DEST/ARCHIVED_AT.md" <<EOF
---
archived_at: $ARCHIVED_DATE
archived_by: $AUTHOR
reason: $REASON_LINE
${SUPERSEDES_BLOCK}---

# Archive record

This plan was archived on $ARCHIVED_DATE.

## Reason

- $BODY_REASON
EOF

  echo "ARCHIVED: $TARGET_DIR -> $DEST"
  echo "WROTE: $DEST/ARCHIVED_AT.md"

  # v0.11.0+ — Regenerate scv/archive/INDEX.yaml (auto-managed). The generator lives in
  # scripts/archive-index.sh so the triage's obsolete marking can refresh the same index
  # (0.54.0) — one generator, two callers.
  ARCHIVE_DIR="$ARCHIVE_DIR" bash "$SCRIPT_DIR/archive-index.sh"

  # 끝 답에 실을 마무리 보고 — 옛 계획이면 알림 한 줄, 아니면 묶음 제목과 칸.
  case "$WRAPUP_CHECK" in
    "WRAPUP: legacy"*) echo "$WRAPUP_CHECK" ;;
    *) echo "=== wrap-up report ($DEST/WRAPUP.md) ==="
       bash "$SCRIPT_DIR/wrapup.sh" show "$DEST" ;;
  esac

  exit 0
fi

# ---------- prepare mode (default) ----------

echo ""
list_promote_plans

if [[ -z "$TARGET_SLUG" ]]; then
  echo ""
  echo "TARGET_SLUG: (none — pass a slug arg or pick from the list above)"
  exit 0
fi

if resolved=$(resolve_target "$TARGET_SLUG"); then
  :
else
  rc=$?
  if [[ $rc -eq 2 ]]; then
    echo ""
    echo "ERROR: slug '$TARGET_SLUG' matches multiple folders:" >&2
    echo "$resolved" >&2
    exit 2
  fi
  echo ""
  echo "ERROR: no promote folder matches slug '$TARGET_SLUG'" >&2
  exit 1
fi

TARGET_DIR="$resolved"
SLUG_NAME=$(basename "$TARGET_DIR")
PLAN="$TARGET_DIR/PLAN.md"
TESTS="$TARGET_DIR/TESTS.md"

echo ""
echo "TARGET_SLUG: $SLUG_NAME"
echo "TARGET_DIR: $TARGET_DIR"

if [[ -f "$PLAN" ]]; then
  echo "PLAN_FILE: $PLAN"
else
  echo "PLAN_FILE: (MISSING — $PLAN not found; user must create before /scv:work can proceed)"
fi

if [[ -f "$TESTS" ]]; then
  echo "TESTS_FILE: $TESTS"
else
  echo "TESTS_FILE: (MISSING — $TESTS not found)"
fi

# 여러 시안 — 이 계획의 시안 수는 계획 머리의 variants → 설정(SCV_VARIANTS=on 이면 SCV_VARIANT_COUNT) → 한 시안 순서로 정한다.
# 둘 이상이면 시안마다 이름 · 가지 · 시안 폴더 이름 · 접근 한 줄과 든 값 한 줄(VARIANT_COST)을 싣는다. 한 시안이면 한 줄도 더하지 않는다.
# 나란히 만드는 일은 호스트가 한다(protocols/work.md Step 5d-2).
if [[ -f "$PLAN" ]]; then
  # shellcheck source=lib/fan-out.sh
  source "$SCRIPT_DIR/lib/fan-out.sh"
  declare -F settings_get >/dev/null 2>&1 || source "$SCRIPT_DIR/lib/settings.sh" 2>/dev/null || true
  VARIANT_COUNT=1
  if declare -F settings_get >/dev/null 2>&1; then
    VARIANT_COUNT="$(scv_variants_effective "$(yaml_get "$PLAN" variants)" "$(scv_variants_setting "$(settings_get SCV_VARIANTS 2>/dev/null)" "$(settings_get SCV_VARIANT_COUNT 2>/dev/null)")")"
  else
    VARIANT_COUNT="$(scv_variants_effective "$(yaml_get "$PLAN" variants)" off)"
  fi
  if (( VARIANT_COUNT >= 2 )); then
    echo "VARIANTS: $VARIANT_COUNT"
    while IFS=$'\x1f' read -r v_name v_branch v_hint; do
      echo "VARIANT: $v_name | branch: $v_branch | folder: $v_name | hint: $v_hint"
    done <<< "$(scv_fanout_names "$SLUG_NAME" "$VARIANT_COUNT" "$(yaml_get_list "$PLAN" variant_hints)")"
    V_LANG="$(yaml_get "$PLAN" lang)"
    if [[ -z "$V_LANG" ]] && declare -F settings_get >/dev/null 2>&1; then V_LANG="$(settings_get SCV_LANG 2>/dev/null | tr -d '"[:space:]')"; fi
    echo "VARIANT_COST: $(scv_variants_cost_line "$VARIANT_COUNT" "$V_LANG")"
  fi
fi

# 지휘 방식(0.124.0+, protocols/work.md "Lead session"): 켜져 있고 호스트에 뒤에서 도는 에이전트 도구가 있으며 남은 단계가
# 2개 이상이면 LEAD: 한 줄 — 에이전트에게 맡길 단계 묶음 · 드는 토큰 · 끄는 명령. 그 밖에는 아무 줄도 없다(이 기능 전과 같다).
[[ -f "$PLAN" ]] && { bash "$SCRIPT_DIR/lead.sh" header "$TARGET_DIR" 2>/dev/null || true; }

# Each Suggested path line says what it does (0.70.4): " — `단계`" names pipeline-table rows, a
# plain " — <한 줄>" says it in words. A line with neither, or a name the table lacks, shows
# nothing under 하는 일 in a step view — warn per line; never block.
if [[ -f "$PLAN" ]]; then
  awk '
    function trim(s) { gsub(/^[ \t`]+|[ \t`]+$/, "", s); return s }
    /^## / {
      h = tolower($0)
      sec = (h ~ /순수함수|파이프라인|pure function|pipeline/) ? "pipe" : (h ~ /^## (suggested path|steps)[ \t]*$/) ? "path" : ""
      col = 0; next
    }
    sec == "pipe" && /^[ \t]*\|/ {
      n = split($0, c, "|")
      if (!col) { for (i = 2; i < n; i++) if (trim(c[i]) == "단계" || tolower(trim(c[i])) == "step") col = i; next }
      if (trim(c[2]) ~ /^[0-9]+$/ && col) names[trim(c[col])] = 1
      next
    }
    sec == "path" && /^[ \t]*[0-9]+\.[ \t]/ {
      line = $0; sub(/^[ \t]*/, "", line); num = line; sub(/\..*/, "", num)
      sub(/^[0-9]+\.[ \t]+/, "", line); sub(/^(\[[ x~!]\]|✅|🔄|⛔)[ \t]*/, "", line)
      p = index(line, " — ")
      if (!p) { out[++k] = "PLAN_LINK: step " num " has no \" — `단계`\" or \" — <하는 일 한 줄>\" tail"; next }
      tail = substr(line, p + length(" — ")); sub(/^[ \t]+/, "", tail)
      if (substr(tail, 1, 1) != "`") next
      while (match(tail, /`[^`]+`/)) { refs[++r] = num SUBSEP substr(tail, RSTART + 1, RLENGTH - 2); tail = substr(tail, RSTART + RLENGTH) }
    }
    END {
      for (i = 1; i <= k; i++) print out[i]
      for (i = 1; i <= r; i++) { split(refs[i], x, SUBSEP); if (!(x[2] in names)) print "PLAN_LINK: step " x[1] " names `" x[2] "`, which is not in the pipeline table 단계 column" }
    }
  ' "$PLAN"
fi

# 통과 기준에 값이 있어야 읽는 사람이 직접 맞춰 본다(contracts/writing.md ①) — 값 · 문구가 하나도 없는
# 기준은 줄마다 경고만 한다. 막지 않는다.
if [[ -f "$TESTS" ]]; then
  # shellcheck source=lib/writing.sh
  source "$SCRIPT_DIR/lib/writing.sh"
  while IFS= read -r vague; do
    [[ -n "$vague" ]] && echo "TESTS_VAGUE: pass criterion has no value or exact text: $vague"
  done <<< "$(scv_writing_vague_criteria "$(scv_writing_pass_criteria "$(cat "$TESTS")")")"
fi

# Related Documents
echo ""
echo "=== related documents (from PLAN.md) ==="
if [[ -f "$PLAN" ]]; then
  related=$(awk '
    /^## Related Documents/ { inblock=1; next }
    /^## / && inblock { exit }
    inblock { print }
  ' "$PLAN" | grep -oE '\[[^]]+\]\(\./[^)]+\)' | sed 's|^.*(\./||; s|)$||')
  if [[ -z "$related" ]]; then
    echo "(none — PLAN.md Related Documents section is empty)"
  else
    while IFS= read -r rel; do
      [[ -z "$rel" ]] && continue
      if [[ -f "$TARGET_DIR/$rel" ]]; then
        echo "- $TARGET_DIR/$rel"
      else
        echo "- $TARGET_DIR/$rel  (MISSING)"
      fi
    done <<< "$related"
  fi
else
  echo "(PLAN.md missing — cannot enumerate)"
fi

# External refs (refs: frontmatter array — vendor-agnostic: jira/linear/confluence/pr/...)
echo ""
echo "=== external refs (from PLAN.md frontmatter refs:) ==="
if [[ -f "$PLAN" ]]; then
  # Separator is '|' (non-whitespace so bash `read` doesn't collapse empty fields
  # the way it does with tabs when IFS contains only whitespace characters).
  refs_data=$(awk '
    BEGIN { fm=0; in_refs=0; type=""; id=""; url="" }
    function emit() {
      if (type != "" || id != "" || url != "") {
        printf "%s|%s|%s\n", type, id, url
      }
      type=""; id=""; url=""
    }
    /^---[[:space:]]*$/ {
      fm++
      if (fm == 2) { emit(); exit }
      next
    }
    fm != 1 { next }
    /^refs:[[:space:]]*$/ { in_refs=1; next }
    in_refs && /^[^ #]/ { emit(); in_refs=0 }
    in_refs && /^  - type:/ {
      emit()
      t = $0; sub(/^  - type:[[:space:]]*/, "", t); sub(/[[:space:]]+$/, "", t)
      type = t; next
    }
    in_refs && /^    id:/ {
      v = $0; sub(/^    id:[[:space:]]*/, "", v); sub(/[[:space:]]+$/, "", v)
      id = v; next
    }
    in_refs && /^    url:/ {
      v = $0; sub(/^    url:[[:space:]]*/, "", v); sub(/[[:space:]]+$/, "", v)
      url = v; next
    }
    END { emit() }
  ' "$PLAN")

  if [[ -z "$refs_data" ]]; then
    echo "(none — PLAN.md has no refs: entries)"
  else
    # Group by type (first field). Preserve first-seen type order.
    types_order=()
    declare -A seen
    while IFS='|' read -r t id url; do
      [[ -z "$t" ]] && continue
      if [[ -z "${seen[$t]+x}" ]]; then
        types_order+=("$t")
        seen[$t]=1
      fi
    done <<< "$refs_data"

    for t in "${types_order[@]}"; do
      n=$(printf '%s\n' "$refs_data" | awk -F '|' -v tp="$t" '$1==tp {c++} END {print c+0}')
      echo "[$t] $n"
      while IFS='|' read -r rt rid rurl; do
        [[ "$rt" == "$t" ]] || continue
        if [[ -n "$rurl" ]]; then
          if [[ -n "$rid" ]]; then
            printf '  · %s → %s\n' "$rid" "$rurl"
          else
            printf '  · %s\n' "$rurl"
          fi
        elif [[ -n "$rid" ]]; then
          printf '  · id=%s\n' "$rid"
        fi
      done <<< "$refs_data"
    done
  fi
fi

# ---------- impact (scv graph, v0.51.0+) ----------
# 이 계획의 scope: 파일들에 대해 — 함께 바뀌는 파일(가중치·근거 계획) · 건드린 계획 · 얽힌 결정 · 링크한 문서.
# 정보만 싣는다; 그래프가 없으면(off/unavailable) 조용히 생략.
if [[ -n "${PLAN:-}" && -f "$PLAN" && "${GRAPH_STATUS:-}" == "built" && -f "$SCRIPT_DIR/lib/graph.sh" ]]; then
  # shellcheck disable=SC1091
  source "$SCRIPT_DIR/lib/graph.sh"
  _impact_rec="$(scv_graph_plan_touches "$TARGET_SLUG" "$(cat "$PLAN")")"
  _impact_files="${_impact_rec##*$'\x1f'}"
  echo ""
  echo "=== impact (scv graph) ==="
  if [[ -n "${_impact_files//[[:space:]]/}" ]]; then
    # shellcheck disable=SC2046
    bash "$SCRIPT_DIR/graph.sh" impact $(printf '%s' "$_impact_files" | tr ' ' '\n' | head -12) 2>/dev/null || echo "(graph unavailable)"
  else
    echo "(PLAN.md has no scope: paths)"
  fi
fi

# ---------- code candidates (graft ask, v0.51.0+) ----------
# Graft 가 준비돼 있으면 계획 제목으로 관련 코드 후보(file:line)를 싣는다. 없으면 아무것도 더하지 않는다.
if [[ "${GRAFT_STATUS:-}" == "ready" && -n "${PLAN:-}" && -f "$PLAN" ]]; then
  _plan_title="$(awk '/^title:/{sub(/^title: */, ""); gsub(/"/, ""); print; exit}' "$PLAN" 2>/dev/null)"
  if [[ -n "$_plan_title" ]]; then
    echo ""
    echo "=== code candidates (graft ask) ==="
    bash "$SCRIPT_DIR/graft.sh" ask "$_plan_title" 2>/dev/null || echo "  (graft unavailable)"
  fi
fi
