#!/usr/bin/env bash
# bash 4+ required (associative arrays). macOS ships 3.2 — auto-escalate to brew bash.
if (( BASH_VERSINFO[0] < 4 )); then
  for _b in /opt/homebrew/bin/bash /usr/local/bin/bash; do
    [[ -x "$_b" ]] && exec "$_b" "$0" "$@"
  done
  echo "Error: SCV requires bash 4+. Install via 'brew install bash'." >&2
  exit 1
fi

# pr-helper.sh — Assemble a PR body for an archived plan and (optionally)
# create the PR via `gh pr create`.
#
# v0.3.0 scope: screenshots (PNG/JPG, committed to PR branch in
# .scv-pr-artifacts/) + videos (.webm/.mp4, pushed to scv-attachments orphan
# branch via lib/attachments.sh, kept out of PR branch git history).
#
# Behavior:
#   1. Resolve scv/archive/<slug>/ via work.sh-style fuzzy match
#   2. Read PLAN.md / TESTS.md / ARCHIVED_AT.md → assemble markdown body
#   3. Move test-results/ PNGs into .scv-pr-artifacts/<slug>/ (committed)
#   4. Collect test-results/ videos (.webm/.mp4) — handled by attachments lib
#   5. Stage + commit screenshots
#   6. Push current branch, ensure epic base branch exists
#   7. attachments_cleanup_stale (self-amortizing cleanup of merged old PRs)
#   8. gh pr create with placeholder body
#   9. attachments_upload <slug> <pr_number> <videos...>
#  10. gh pr edit — replace placeholder with actual video URLs
#  11. Print PR URL on stdout
#
# Internal API: this script is called by /scv:work Step 9d (references/protocols/work.md).
# Users do NOT invoke it directly.

set -uo pipefail

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
# shellcheck source=lib/yaml.sh
source "$SCRIPT_DIR/lib/yaml.sh"
# shellcheck source=lib/env.sh
source "$SCRIPT_DIR/lib/env.sh"
# shellcheck source=lib/attachments.sh
source "$SCRIPT_DIR/lib/attachments.sh"
# shellcheck source=lib/pr-platform.sh
source "$SCRIPT_DIR/lib/pr-platform.sh"
# shellcheck source=lib/pr-flow.sh
source "$SCRIPT_DIR/lib/pr-flow.sh"   # v0.63.0+: 대상 브랜치 · 커밋 범위의 순수 판단

# shellcheck source=lib/scvroot.sh
source "$SCRIPT_DIR/lib/scvroot.sh"
# shellcheck source=lib/attachment-scope.sh
source "$SCRIPT_DIR/lib/attachment-scope.sh"
# Load project .env so SCV_ATTACHMENTS_* vars are visible
env_load 2>/dev/null || true

# ARCHIVE_DIR is resolved after arg parsing (scv_init_paths) so an optional
# leading module target (monorepo) points at the right scv/.
ARTIFACTS_DIR="${ARTIFACTS_DIR:-.scv-pr-artifacts}"
TEST_RESULTS_DIR="${TEST_RESULTS_DIR:-test-results}"
VIDEO_PLACEHOLDER="<!-- SCV_VIDEO_PLACEHOLDER -->"
ATTACHMENTS_BRANCH="${SCV_ATTACHMENTS_BRANCH:-scv-attachments}"

usage() {
  cat <<'EOF'
Usage: pr-helper.sh <slug> [--dry-run] [--no-push] [--no-create]

Internal helper used by /scv:work Step 9d. Builds a PR body from an archived
plan and (by default) creates the PR via gh.

Arguments:
  <slug>           Archive slug (or substring — fuzzy match like work.sh).

Options:
  --dry-run        Print the assembled PR body to stdout. No file changes,
                   no git/gh operations. Useful for previewing.
  --no-push        Skip `git push` (commit only). Body printed.
  --no-create      Skip `gh pr create` (commit + push, no PR). Body printed.
  --no-rerun       Do not re-run the plan's `## How to run` when no artifact of
                   this slug is found under test-results/ (scope=slug only).
EOF
}

DRY_RUN=0
NO_PUSH=0
NO_CREATE=0
NO_RERUN=0
SLUG=""
SCV_TARGET=""            # optional leading module dir (monorepo), e.g. FE

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)   DRY_RUN=1; shift ;;
    --no-push)   NO_PUSH=1; shift ;;
    --no-create) NO_CREATE=1; shift ;;
    --no-rerun)  NO_RERUN=1; shift ;;
    -h|--help)   usage; exit 0 ;;
    -*)          echo "Unknown flag: $1" >&2; exit 1 ;;
    *)
      if [[ -z "$SCV_TARGET" && -z "$SLUG" ]] && scv_target_path "$1" >/dev/null 2>&1; then
        SCV_TARGET="$1"          # leading module dir (monorepo): pr-helper.sh FE <slug>
      elif [[ -z "$SLUG" ]]; then SLUG="$1"
      else echo "Multiple slug arguments not supported: $1" >&2; exit 1
      fi
      shift ;;
  esac
done

# Resolve scv/ (monorepo-nested aware) → ARCHIVE_DIR points at the right scv/.
scv_init_paths "$SCV_TARGET"

if [[ -z "$SLUG" ]]; then
  echo "ERROR: <slug> is required" >&2
  usage >&2
  exit 1
fi

# ---- resolve target archive folder (fuzzy) ----
resolve_archive() {
  local slug="$1"
  if [[ -d "$ARCHIVE_DIR/$slug" ]]; then
    echo "$ARCHIVE_DIR/$slug"
    return 0
  fi
  local hits=()
  while IFS= read -r d; do
    [[ -d "$d" ]] || continue
    local name; name=$(basename "$d")
    [[ "$name" == *"$slug"* ]] && hits+=("$d")
  done < <(find "$ARCHIVE_DIR" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | LC_ALL=C sort)
  if [[ ${#hits[@]} -eq 1 ]]; then echo "${hits[0]}"; return 0; fi
  if [[ ${#hits[@]} -gt 1 ]]; then printf '%s\n' "${hits[@]}"; return 2; fi
  return 1
}

if resolved=$(resolve_archive "$SLUG"); then
  TARGET_DIR="$resolved"
else
  rc=$?
  if [[ $rc -eq 2 ]]; then
    echo "ERROR: ambiguous slug '$SLUG'; multiple matches:" >&2
    echo "$resolved" >&2
  else
    echo "ERROR: no archive folder matches '$SLUG' under $ARCHIVE_DIR" >&2
  fi
  exit 1
fi

SLUG_NAME=$(basename "$TARGET_DIR")
PLAN_FILE="$TARGET_DIR/PLAN.md"
TESTS_FILE="$TARGET_DIR/TESTS.md"
ARCHIVED_AT_FILE="$TARGET_DIR/ARCHIVED_AT.md"
FEATURE_ARCH_FILE="$TARGET_DIR/FEATURE_ARCHITECTURE.md"

if [[ ! -f "$PLAN_FILE" ]]; then
  echo "ERROR: $PLAN_FILE not found" >&2
  exit 1
fi

# ---- extract metadata ----
TITLE=$(yaml_get "$PLAN_FILE" title)
[[ -z "$TITLE" ]] && TITLE="$SLUG_NAME"
EPIC=$(yaml_get "$PLAN_FILE" epic)
KIND=$(yaml_get "$PLAN_FILE" kind)
[[ -z "$KIND" ]] && KIND="feature"

# v0.7.3+ — read PLAN.md frontmatter `lang:` for PR body localization.
# Set by /scv:promote Step 0. Empty / unknown values fall back to English.
LANG_PREF=$(yaml_get "$PLAN_FILE" lang)
case "$LANG_PREF" in
  korean|ko)
    L_SUMMARY="요약"; L_GOALS="목표 / 비목표"; L_STEPS="단계"
    L_TESTS="테스트"; L_HOW_TO_RUN="실행 방법"; L_PASS_CRITERIA="통과 기준"
    L_ARCH_DIAGRAMS="아키텍처 도식"; L_TEST_EVIDENCE="테스트 증거"
    L_VIDEOS="비디오"; L_SCREENSHOTS="스크린샷"; L_EXTERNAL_REFS="외부 참조"
    L_ARCHIVED="보관됨"; L_BY="작성자"; L_PLAN="플랜"; L_EPIC="에픽"; L_KIND="종류"
    HOW_TO_RUN_REGEX="^## (How to run|실행 방법)"
    PASS_CRITERIA_REGEX="^## (Pass criteria|통과 기준|통과 판정)"
    ;;
  japanese|ja)
    L_SUMMARY="概要"; L_GOALS="目標 / 非目標"; L_STEPS="ステップ"
    L_TESTS="テスト"; L_HOW_TO_RUN="実行方法"; L_PASS_CRITERIA="合格基準"
    L_ARCH_DIAGRAMS="アーキテクチャ図"; L_TEST_EVIDENCE="テスト証跡"
    L_VIDEOS="ビデオ"; L_SCREENSHOTS="スクリーンショット"; L_EXTERNAL_REFS="外部参照"
    L_ARCHIVED="アーカイブ済み"; L_BY="作成者"; L_PLAN="プラン"; L_EPIC="エピック"; L_KIND="種類"
    HOW_TO_RUN_REGEX="^## (How to run|実行方法)"
    PASS_CRITERIA_REGEX="^## (Pass criteria|合格基準)"
    ;;
  *)
    # english | empty | other free-form → English fallback
    L_SUMMARY="Summary"; L_GOALS="Goals / Non-Goals"; L_STEPS="Steps"
    L_TESTS="Tests"; L_HOW_TO_RUN="How to run"; L_PASS_CRITERIA="Pass criteria"
    L_ARCH_DIAGRAMS="Architecture diagrams"; L_TEST_EVIDENCE="Test evidence"
    L_VIDEOS="Videos"; L_SCREENSHOTS="Screenshots"; L_EXTERNAL_REFS="External refs"
    L_ARCHIVED="Archived"; L_BY="by"; L_PLAN="plan"; L_EPIC="Epic"; L_KIND="kind"
    HOW_TO_RUN_REGEX="^## (How to run|실행 방법)"
    PASS_CRITERIA_REGEX="^## (Pass criteria|통과 판정)"
    ;;
esac

# ---- (v0.63.0+) 대상 브랜치 · 커밋 범위 — 첨부 수집 · 검사 재실행 · GIF 보다 먼저 ----
# 대상 브랜치: 에픽 > 설정 SCV_PR_BASE > origin 기본 브랜치 > main (lib/pr-flow.sh).
# 커밋 범위: 이 도구는 보관 폴더와 SCV 기록(작업 기록 · 대화 · 결정 · 색인)만 올린다. 그 밖에 커밋 안 된 변경(구현 코드 등)이
# 남아 있으면 코드 없는 PR 이 열리므로, 아무것도 하기 전에 멈추고 목록을 보인다 — 판정이 검사 재실행 뒤에 오면 재실행이 만든
# 파일까지 "밖"으로 잡히고 최대 10분을 허비했다. --dry-run 은 경고만 한다.
# 상태는 -z 로 읽는다: 경로가 그대로 온다(한글 폴더의 8진수 이스케이프 · 이름 안의 " -> " 문제 없음). 추적 안 된 파일만 있는
# 하위 모듈은 커밋으로 풀 수 없으니 보지 않는다.
_pr_dir() {  # <폴더 경로> → 저장소 최상위 기준 상대 경로 + "/" (없는 폴더면 지금 폴더 기준)
  local p="${1%/}" top abs
  top="$(git rev-parse --show-toplevel 2>/dev/null)" || return 0
  if [[ -d "$p" ]]; then abs="$(cd "$p" 2>/dev/null && pwd -P)"
  elif [[ "$p" == /* ]]; then abs="$p"
  else abs="$(pwd -P)/${p#./}"; fi
  printf '%s/' "${abs#"$top"/}"
}
STRAY=""
if command -v git >/dev/null 2>&1 && git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  _pr_allowed="$(printf '%s\n%s\n%s\n' "$(_pr_dir "$SCV_DIR")" "$(_pr_dir "$TEST_RESULTS_DIR")" "$(_pr_dir "$ARTIFACTS_DIR")")"
  STRAY="$(scv_pr_stray_changes "$(git -c core.quotepath=off status --porcelain -z --ignore-submodules=untracked 2>/dev/null | tr '\0' '\n')" "$_pr_allowed")"
fi
_pr_origin_head="$(git symbolic-ref refs/remotes/origin/HEAD 2>/dev/null | sed 's|refs/remotes/origin/||')"
BASE_BRANCH="$(scv_pr_base_branch "$EPIC" "${SCV_PR_BASE:-}" "$_pr_origin_head")"
# 묶음 계획(에픽)의 가지가 원격에 없을 때 그 가지를 만들 출발점 — PR 대상과 같은 순서다: 설정 SCV_PR_BASE > origin 기본 브랜치 > main
# (0.93.3). 전에는 늘 origin/main 이었다 — 설정과 기본 브랜치를 보지 않았고, main 이 없는 저장소에서는 커밋한 뒤에 실패했다.
EPIC_START=""
[[ -z "$EPIC" ]] || EPIC_START="$(scv_pr_base_branch "" "${SCV_PR_BASE:-}" "$_pr_origin_head")"
if [[ -n "$STRAY" && $DRY_RUN -eq 0 ]]; then
  echo "ERROR: uncommitted changes outside the SCV records — the PR would open without them. Commit them first:" >&2
  printf '%s\n' "$STRAY" | sed 's/^/  · /' >&2
  echo "  then re-run this step. Nothing was moved, committed, pushed or created." >&2
  exit 1
fi

# ---- PR 전 검사 — 설정 SCV_PR_PRECHECK 에 명령을 적은 저장소만 (pr-precheck.sh) ----
# 아무것도 옮기거나 커밋하기 전에 돈다. 실패하면 실패한 시험 이름과 실패 줄을 보이고 여기서 멈춘다 — 올린 뒤에야
# 원격 검사에서 실패를 보는 일을 막는다. 명령이 없는 저장소에서는 아무 글도 내지 않고 지나간다. 미리 보기(--dry-run)는
# 돌리지 않는다. 설정 파일에서 올린 키는 넘기지 않는다 — 검사 스크립트가 설정을 스스로 읽고, 검사 명령에는 넘기지 않는다.
if [[ $DRY_RUN -eq 0 ]]; then
  _unset=(); while IFS= read -r _a; do _unset+=("$_a"); done < <(env_settings_unset_args)
  if ! env ${_unset[@]+"${_unset[@]}"} bash "$SCRIPT_DIR/pr-precheck.sh"; then
    echo "ERROR: the PR precheck failed (SCV_PR_PRECHECK in the project settings) — fix what it names, then re-run this step." >&2
    echo "  Nothing was moved, committed, pushed or created." >&2
    exit 1
  fi
fi

# ---- collect screenshots + videos from test-results/ (SCV's standard folder) ----
# SCV's standard E2E framework is Playwright (Step 5b). Playwright's default
# output folder is test-results/. Other frameworks (Cypress, etc.) work too
# as long as their videos land here — Cypress users redirect via the
# `videosFolder` option in cypress.config. See work.md Step 5b for full stance.
#
# Scope (v0.32.0+, lib/attachment-scope.sh): by default only files whose path
# contains THIS slug are attached — Playwright keeps only the last run in
# test-results/, and after an accumulated regression that run is someone
# else's feature. SCV_ATTACHMENTS_SCOPE=all restores the old everything-here
# behaviour. When scope=slug finds nothing, the plan's own `## How to run` is
# re-run once to produce this slug's evidence (skip with --no-rerun; never in
# --dry-run); still nothing → one notice, no attachments.
ATTACHMENTS_SCOPE="$(attachment_scope_mode)"
SCREENSHOTS=()
VIDEOS=()
collect_attachments() {
  SCREENSHOTS=(); VIDEOS=()
  [[ -d "$TEST_RESULTS_DIR" ]] || return 0
  # 실행 기록(run manifest, lib/run-manifest.sh)이 1순위 — 결과 폴더명이 잘려
  # 슬러그가 경로에 없어도 붙는다. 이름 매칭은 기록이 없을 때의 폴백이다.
  # shellcheck source=lib/run-manifest.sh
  source "$SCRIPT_DIR/lib/run-manifest.sh"
  local f manifest=""
  if [[ "$ATTACHMENTS_SCOPE" == "slug" ]]; then
    manifest="$(run_manifest_read "$SLUG_NAME" "$TEST_RESULTS_DIR")"
  fi
  if [[ -n "$manifest" ]]; then
    local ext
    while IFS= read -r f; do
      [[ -n "$f" && -f "$f" ]] || continue
      ext="$(printf '%s' "${f##*.}" | tr '[:upper:]' '[:lower:]')"
      case "$ext" in
        png|jpg|jpeg) SCREENSHOTS+=("$f") ;;
        webm|mp4)     VIDEOS+=("$f") ;;
      esac
    done <<< "$manifest"
    return 0
  fi
  while IFS= read -r f; do
    [[ -f "$f" ]] && SCREENSHOTS+=("$f")
  done < <(find "$TEST_RESULTS_DIR" -type f \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' \) 2>/dev/null \
           | LC_ALL=C sort | { if [[ "$ATTACHMENTS_SCOPE" == "slug" ]]; then attachment_scope_filter "$SLUG_NAME"; else cat; fi; })
  while IFS= read -r f; do
    [[ -f "$f" ]] && VIDEOS+=("$f")
  done < <(find "$TEST_RESULTS_DIR" -type f \( -iname '*.webm' -o -iname '*.mp4' \) 2>/dev/null \
           | LC_ALL=C sort | { if [[ "$ATTACHMENTS_SCOPE" == "slug" ]]; then attachment_scope_filter "$SLUG_NAME"; else cat; fi; })
}
collect_attachments
if [[ "$ATTACHMENTS_SCOPE" == "slug" && ${#SCREENSHOTS[@]} -eq 0 && ${#VIDEOS[@]} -eq 0 ]]; then
  if [[ $DRY_RUN -eq 0 && $NO_RERUN -eq 0 && -f "$TESTS_FILE" ]]; then
    RERUN_CMD="$(attachment_scope_read_test_command "$TESTS_FILE" || true)"
    if [[ -n "${RERUN_CMD//[[:space:]]/}" ]]; then
      echo "attachments: no test-results file for '$SLUG_NAME' — re-running the plan's '## How to run' once to produce this slug's evidence" >&2
      RERUN_TIMEOUT="${SCV_ATTACHMENTS_RERUN_TIMEOUT:-600}"
      # run-plan-tests.sh 를 거치면 재실행이 실행 기록(run manifest)을 남긴다 —
      # 결과 폴더명이 잘려도 재실행 후에는 반드시 이 슬러그 소속으로 잡힌다.
      # 설정 파일에서 올린 키(SCV_LANG …)는 자식에 넘기지 않는다 — 회귀 실행기와 같은 함수 (0.55.0).
      _unset=(); while IFS= read -r _a; do _unset+=("$_a"); done < <(env_settings_unset_args)
      _rc=0
      TEST_RESULTS_DIR="$TEST_RESULTS_DIR" env "${_unset[@]}" bash "$SCRIPT_DIR/run-plan-tests.sh" \
        --slug "$SLUG_NAME" --tests "$TESTS_FILE" --timeout "$RERUN_TIMEOUT" >/dev/null 2>&1 || _rc=$?
      # 124 is what `timeout` returns — say so, and name the knob (0.57.0). Either way the PR still gets created.
      if (( _rc == 124 )); then
        echo "attachments: re-run timed out after ${RERUN_TIMEOUT}s (SCV_ATTACHMENTS_RERUN_TIMEOUT) — continuing without it" >&2
      elif (( _rc != 0 )); then
        echo "attachments: re-run exited $_rc — continuing without it" >&2
      fi
      collect_attachments
    fi
  fi
  if [[ ${#SCREENSHOTS[@]} -eq 0 && ${#VIDEOS[@]} -eq 0 ]]; then
    echo "attachments: nothing under $TEST_RESULTS_DIR belongs to '$SLUG_NAME' (SCV_ATTACHMENTS_SCOPE=slug) — the PR gets no evidence attached; set SCV_ATTACHMENTS_SCOPE=all to attach everything" >&2
  fi
fi
# 증적 영상이 사람 인지 속도보다 짧으면 경고 (v0.36.0, warn-only — 진행은 그대로)
# shellcheck source=lib/evidence.sh
source "$SCRIPT_DIR/lib/evidence.sh"
for _v in ${VIDEOS[@]+"${VIDEOS[@]}"}; do evidence_warn_short "$_v"; done

if [[ $DRY_RUN -eq 1 ]]; then
  echo "ATTACHMENTS_SCOPE: $ATTACHMENTS_SCOPE"
  echo "ATTACHMENTS_FILES: $(( ${#SCREENSHOTS[@]} + ${#VIDEOS[@]} ))"
  for f in "${SCREENSHOTS[@]}" "${VIDEOS[@]}"; do echo "  $f"; done
fi

# ---- generate GIFs from videos (if ffmpeg available) ----
# GitHub renders ![](.gif) inline in PR body but does NOT render <video> or
# bare .webm/.mp4 URLs as inline player (only drag-drop user-attachments do).
# So we make a silent GIF preview alongside each video — body has both:
#   - inline GIF (auto-render in PR body)
#   - link to .webm (click → browser native player, with audio)
GIFS=()
GIF_BY_VIDEO=()  # parallel to VIDEOS — empty string if no GIF for that index
GIF_WIDTH="${SCV_GIF_WIDTH:-480}"
GIF_FPS="${SCV_GIF_FPS:-10}"
GIF_MAX_SECONDS="${SCV_GIF_MAX_SECONDS:-60}"

if [[ ${#VIDEOS[@]} -gt 0 ]] && command -v ffmpeg >/dev/null 2>&1; then
  for v in "${VIDEOS[@]}"; do
    gif_path="${v%.*}.gif"
    # Cap duration: very long recordings make huge GIFs. Trim to first N seconds.
    # Use 2-pass palette generation for reasonable quality:
    #   pass 1: generate optimized 256-color palette
    #   pass 2: encode using palette
    palette_path="${v%.*}.palette.png"
    if ffmpeg -nostdin -y -loglevel error \
         -t "$GIF_MAX_SECONDS" -i "$v" \
         -vf "fps=${GIF_FPS},scale=${GIF_WIDTH}:-1:flags=lanczos,palettegen=stats_mode=diff" \
         "$palette_path" 2>/dev/null \
       && ffmpeg -nostdin -y -loglevel error \
         -t "$GIF_MAX_SECONDS" -i "$v" -i "$palette_path" \
         -lavfi "fps=${GIF_FPS},scale=${GIF_WIDTH}:-1:flags=lanczos [x]; [x][1:v] paletteuse=dither=bayer:bayer_scale=5" \
         -loop 0 "$gif_path" 2>/dev/null \
       && [[ -f "$gif_path" ]]; then
      GIFS+=("$gif_path")
      GIF_BY_VIDEO+=("$gif_path")
      rm -f "$palette_path"
    else
      GIF_BY_VIDEO+=("")
      rm -f "$palette_path"
    fi
  done
elif [[ ${#VIDEOS[@]} -gt 0 ]]; then
  # ffmpeg missing — graceful degrade
  echo "Note: ffmpeg not found — skipping GIF preview generation. Videos will be link-only." >&2
  for v in "${VIDEOS[@]}"; do
    GIF_BY_VIDEO+=("")
  done
fi

# ---- helpers for body assembly ----

extract_section() {
  # extract_section <md-file> <heading-pattern>
  # Prints the body of the first matching ## heading until next ## .
  local file="$1" hp="$2"
  awk -v hp="$hp" '
    /^## / { if (in_section) exit; if ($0 ~ hp) { in_section=1; next } }
    in_section { print }
  ' "$file"
}

trim_blank_lines() {
  awk 'NF { p=1 } p { print }' | awk 'BEGIN{n=0} {l[n++]=$0} END{while(n>0 && l[n-1]==""){n--} for(i=0;i<n;i++) print l[i]}'
}

# ---- assemble PR body ----
TMP_BODY=$(mktemp)
{
  # Title is part of `gh pr create --title`, not body
  echo "## $L_SUMMARY"
  echo
  extract_section "$PLAN_FILE" "^## (Summary|요약|概要)" | trim_blank_lines
  echo
  echo "## $L_GOALS"
  echo
  extract_section "$PLAN_FILE" "^## (Goals / Non-Goals|목표 / 비목표|目標 / 非目標)" | trim_blank_lines
  echo
  echo "## $L_STEPS"
  echo
  extract_section "$PLAN_FILE" "^## (Suggested path|Steps|단계|ステップ)" | trim_blank_lines
  echo

  # FEATURE_ARCHITECTURE.md (v0.7.1+) — extract ```mermaid``` fenced blocks and
  # inline them so GitHub / GitLab auto-render the diagrams in the PR / MR body.
  # The frontmatter, headings, and "Source:" line of FEATURE_ARCHITECTURE.md are
  # not included — only the Mermaid blocks themselves, prefixed with the section
  # heading they appeared under (## 1. ... / ## 2. ...).
  #
  # v0.7.2: END block guards against missing closing fence in the input —
  # if the LLM-generated FEATURE_ARCHITECTURE.md leaves a mermaid block open,
  # auto-close it so the rest of the PR body isn't swallowed into the block.
  # The mermaid renderer will mark the block as syntax-error rather than
  # corrupting the entire PR body.
  if [[ -f "$FEATURE_ARCH_FILE" ]]; then
    arch_blocks=$(awk '
      /^## [0-9]+\./ { current_heading=$0; next }
      /^```mermaid[[:space:]]*$/ { in_mermaid=1; if (current_heading) print "### " substr(current_heading, 4); print; next }
      in_mermaid && /^```[[:space:]]*$/ { print; print ""; in_mermaid=0; current_heading=""; next }
      in_mermaid { print }
      END { if (in_mermaid) { print "```"; print "" } }
    ' "$FEATURE_ARCH_FILE")
    if [[ -n "$arch_blocks" ]]; then
      echo "## $L_ARCH_DIAGRAMS"
      echo
      echo "$arch_blocks" | trim_blank_lines
      echo
    fi
  fi

  if [[ -f "$TESTS_FILE" ]]; then
    echo "## $L_TESTS"
    echo
    echo "**$L_HOW_TO_RUN**:"
    echo
    extract_section "$TESTS_FILE" "$HOW_TO_RUN_REGEX" | trim_blank_lines
    echo
    echo "**$L_PASS_CRITERIA**:"
    echo
    extract_section "$TESTS_FILE" "$PASS_CRITERIA_REGEX" | trim_blank_lines
    echo
  fi

  if [[ ${#SCREENSHOTS[@]} -gt 0 || ${#VIDEOS[@]} -gt 0 ]]; then
    echo "## $L_TEST_EVIDENCE"
    echo
    if [[ ${#VIDEOS[@]} -gt 0 ]]; then
      echo "### $L_VIDEOS"
      echo
      # Video URLs are filled in *after* PR creation (need PR number for manifest).
      # During PR creation, this placeholder line is in the body. After
      # attachments_upload returns URLs, we `gh pr edit` to replace it.
      echo "$VIDEO_PLACEHOLDER"
      echo
    fi
    if [[ ${#SCREENSHOTS[@]} -gt 0 ]]; then
      echo "### $L_SCREENSHOTS"
      echo
      # Screenshots stay in .scv-pr-artifacts/<slug>/ committed to PR branch
      # (small files, OK to live in git history). Use absolute raw URL with
      # commit SHA so:
      #   - GitLab MR rendering resolves the image (relative paths don't
      #     work in GitLab MR descriptions, only in wikis)
      #   - GitHub doesn't trip over branch names with slashes (e.g.,
      #     'feat/foo/bar') that would produce ambiguous URL resolution
      #   - the URL stays valid even after the branch is merged/deleted
      # The actual HEAD SHA isn't known yet (the screenshot commit happens
      # later in the flow); embed a placeholder and substitute post-push.
      for src in "${SCREENSHOTS[@]}"; do
        base=$(basename "$src")
        ss_url=""
        if declare -F pr_raw_url >/dev/null 2>&1; then
          ss_url=$(pr_raw_url "__SCV_HEAD_SHA__" "$ARTIFACTS_DIR/$SLUG_NAME/$base" 2>/dev/null) || ss_url=""
        fi
        [[ -z "$ss_url" ]] && ss_url="$ARTIFACTS_DIR/$SLUG_NAME/$base"
        echo "![${base}](${ss_url})"
        echo
      done
    fi
  fi

  # Refs (jira / linear / pr / etc.)
  refs_block=$(awk '
    /^## / { if (in_refs) exit }
    /^---$/ { fm++ }
    fm==1 && /^refs:[[:space:]]*$/ { in_block=1; next }
    fm==1 && in_block && /^[^ ]/ { in_block=0 }
    fm==1 && in_block { print }
  ' "$PLAN_FILE")
  if [[ -n "$refs_block" ]]; then
    echo "## $L_EXTERNAL_REFS"
    echo
    echo '```yaml'
    echo "$refs_block" | trim_blank_lines
    echo '```'
    echo
  fi

  if [[ -f "$ARCHIVED_AT_FILE" ]]; then
    archived_at=$(yaml_get "$ARCHIVED_AT_FILE" archived_at)
    archived_by=$(yaml_get "$ARCHIVED_AT_FILE" archived_by)
    echo "---"
    echo
    echo "🗂  $L_ARCHIVED ${archived_at:-?} $L_BY ${archived_by:-?} · $L_PLAN: \`$TARGET_DIR/PLAN.md\`"
    if [[ -n "$EPIC" ]]; then
      echo "🎯  $L_EPIC: \`$EPIC\` · $L_KIND: \`$KIND\`"
    fi
  fi
} > "$TMP_BODY"

# ---- dry-run path ----
if [[ $DRY_RUN -eq 1 ]]; then
  echo "=== PR title ==="
  if [[ "$KIND" == "refactor" ]]; then
    echo "refactor: $TITLE"
  elif [[ "$KIND" == "retirement" ]]; then
    echo "chore: $TITLE"
  else
    echo "feat: $TITLE"
  fi
  echo ""
  echo "=== PR base branch ==="
  echo "$BASE_BRANCH"
  echo ""
  if [[ -n "$STRAY" ]]; then
    echo "=== WARNING: uncommitted changes outside the SCV records (a real run stops here) ==="
    printf '%s\n' "$STRAY" | sed 's/^/  · /'
    echo ""
  fi
  echo "=== Screenshots to attach ==="
  if [[ ${#SCREENSHOTS[@]} -gt 0 ]]; then
    printf '  · %s\n' "${SCREENSHOTS[@]}"
  else
    echo "  (none in $TEST_RESULTS_DIR)"
  fi
  echo ""
  echo "=== Videos to attach (via $ATTACHMENTS_BRANCH orphan branch) ==="
  if [[ ${#VIDEOS[@]} -gt 0 ]]; then
    for i in "${!VIDEOS[@]}"; do
      v="${VIDEOS[$i]}"
      gif="${GIF_BY_VIDEO[$i]:-}"
      if [[ -n "$gif" ]]; then
        echo "  · $v + GIF preview ($gif)"
      else
        echo "  · $v (no GIF — ffmpeg unavailable or conversion failed)"
      fi
    done
    echo "  (each → https://github.com/<owner>/<repo>/raw/$ATTACHMENTS_BRANCH/$SLUG_NAME/<file>)"
  else
    echo "  (none in $TEST_RESULTS_DIR)"
  fi
  echo ""
  echo "=== PR body ==="
  cat "$TMP_BODY"
  rm -f "$TMP_BODY"
  exit 0
fi

# ---- move screenshots into committable location ----
DEST_ARTIFACTS_DIR="$ARTIFACTS_DIR/$SLUG_NAME"
if [[ ${#SCREENSHOTS[@]} -gt 0 ]]; then
  mkdir -p "$DEST_ARTIFACTS_DIR"
  for src in "${SCREENSHOTS[@]}"; do
    base=$(basename "$src")
    mv "$src" "$DEST_ARTIFACTS_DIR/$base"
  done
  echo "Moved ${#SCREENSHOTS[@]} screenshot(s) → $DEST_ARTIFACTS_DIR/"
fi

# ---- determine branches ----
if ! command -v git >/dev/null 2>&1; then
  echo "ERROR: git not available" >&2
  rm -f "$TMP_BODY"
  exit 1
fi

CURRENT_BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || true)
if [[ -z "$CURRENT_BRANCH" || "$CURRENT_BRANCH" == "HEAD" ]]; then
  echo "ERROR: not on a named branch (detached HEAD?)" >&2
  rm -f "$TMP_BODY"
  exit 1
fi

# BASE_BRANCH 는 위(대상 브랜치 · 커밋 범위)에서 정했다 — 에픽 > SCV_PR_BASE > origin 기본 > main.

if [[ "$CURRENT_BRANCH" == "$BASE_BRANCH" ]]; then
  echo "ERROR: current branch ($CURRENT_BRANCH) equals base branch ($BASE_BRANCH). Switch to a feature branch first." >&2
  rm -f "$TMP_BODY"
  exit 1
fi

# ---- 묶음 계획의 가지를 만들 수 있는지 — 커밋 앞에서 (0.93.3) ----
# 가지가 원격에 없고 출발점도 원격에 없으면 여기서 멈춘다. 커밋하고 나서 실패하면 되돌릴 것이 남는다.
if [[ -n "$EPIC" && $NO_PUSH -eq 0 && $DRY_RUN -eq 0 ]] \
   && ! git ls-remote --exit-code --heads origin "$BASE_BRANCH" >/dev/null 2>&1 \
   && ! git ls-remote --exit-code --heads origin "$EPIC_START" >/dev/null 2>&1; then
  echo "ERROR: cannot create $BASE_BRANCH — it is not on origin, and neither is the branch it would start from: '$EPIC_START'." >&2
  echo "  Set SCV_PR_BASE (scv/scv_settings.json) to a branch that exists on origin, or push $BASE_BRANCH first." >&2
  echo "  Nothing was committed, pushed or created." >&2
  rm -f "$TMP_BODY"
  exit 1
fi

# ---- stage + commit ----
git add "$TARGET_DIR" 2>/dev/null || true
# v0.63.0+: SCV 기록도 같은 커밋에 — 무시 목록은 git 이 거른다. 세션 표식 파일(journal/.help-*)은 저널을 공유하는
# 프로젝트(무시 목록에서 scv/journal/ 을 지운 곳)에서도 올리지 않는다 — 세션마다 바뀌는 잡음이라 PR 마다 충돌한다.
# 비밀 설정 파일도 무시 목록과 상관없이 올리지 않는다(손으로 만들었거나 무시 줄을 지운 경우의 마지막 방어선).
# 무시된 경로가 섞이면 git 은 나머지를 다 올리고도 1 로 끝난다 — 그래서 || true 를 지운다면 안 된다.
# 기록 폴더가 다른 저장소로 연결(심볼릭 링크)되어 무시되는 프로젝트도 있다 — 링크 안을 가리키는 제외 패턴은 git 이
# 통째로 거절하므로(전부 안 담김), journal 이 진짜 폴더일 때만 그 제외를 붙인다.
scv_add_excludes=(":(exclude)${SCV_DIR%/}/scv_settings.secret.json")
[[ -d "${SCV_DIR%/}/journal" && ! -L "${SCV_DIR%/}/journal" ]] && scv_add_excludes+=(":(exclude)${SCV_DIR%/}/journal/.help-*")
git add -- "$SCV_DIR" "${scv_add_excludes[@]}" 2>/dev/null || true
[[ -d "$DEST_ARTIFACTS_DIR" ]] && git add "$DEST_ARTIFACTS_DIR" 2>/dev/null
if git diff --cached --quiet; then
  echo "(no staged changes — assuming already committed)"
else
  COMMIT_PREFIX="feat"
  [[ "$KIND" == "refactor" ]] && COMMIT_PREFIX="refactor"
  [[ "$KIND" == "retirement" ]] && COMMIT_PREFIX="chore"
  git commit -q -m "$COMMIT_PREFIX: $TITLE

Archived $SLUG_NAME (${KIND}${EPIC:+, epic=$EPIC})."
  echo "Committed: $COMMIT_PREFIX: $TITLE"
fi

# ---- push current + ensure base branch exists on remote ----
if [[ $NO_PUSH -eq 0 ]]; then
  # Ensure base branch exists on origin (create from the epic's starting branch if missing — see EPIC_START above)
  if [[ -n "$EPIC" ]]; then
    if ! git ls-remote --exit-code --heads origin "$BASE_BRANCH" >/dev/null 2>&1; then
      echo "Creating remote $BASE_BRANCH from origin/$EPIC_START ..."
      git fetch origin "$EPIC_START" >/dev/null 2>&1 || true
      git push origin "origin/$EPIC_START:refs/heads/$BASE_BRANCH" 2>&1 || {
        echo "ERROR: failed to create $BASE_BRANCH on origin" >&2
        rm -f "$TMP_BODY"
        exit 1
      }
    fi
  fi
  echo "Pushing $CURRENT_BRANCH to origin ..."
  git push -u origin "$CURRENT_BRANCH" 2>&1 || {
    echo "ERROR: git push failed" >&2
    rm -f "$TMP_BODY"
    exit 1
  }
fi

# ---- substitute screenshot SHA placeholder ----
# At body assembly the actual HEAD SHA wasn't known (screenshots committed
# in this run). Now post-push, swap __SCV_HEAD_SHA__ for the real SHA so
# the screenshot raw URLs resolve on both GitHub and GitLab.
if [[ ${#SCREENSHOTS[@]} -gt 0 ]]; then
  _ACTUAL_HEAD_SHA=$(git rev-parse HEAD 2>/dev/null || echo "")
  if [[ -n "$_ACTUAL_HEAD_SHA" ]]; then
    # BSD/GNU sed portable in-place edit
    sed "s|__SCV_HEAD_SHA__|$_ACTUAL_HEAD_SHA|g" "$TMP_BODY" > "$TMP_BODY.tmp" && mv "$TMP_BODY.tmp" "$TMP_BODY"
  fi
fi

# ---- notify (v0.36.0): PR 증적은 Slack/Discord 에도 간다 — 성공이어도 ----
# CI 는 실패만 증적, PR 본문 첨부는 채널에 닿지 않는다 — 알림 채널이 설정된
# 프로젝트에서는 같은 증적 목록을 게시한다. 최선 노력: 어떤 실패도 PR 을
# 막지 않는다 (경고 한 줄, 계속).
_pr_notify_evidence() {
  local sw provider adapter channel title body thread f n=0
  sw="$(printf '%s' "${SCV_PR_NOTIFY:-on}" | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]')"
  [[ "${sw:-on}" == "off" ]] && return 0
  provider="${NOTIFIER_PROVIDER:-}"
  [[ -n "$provider" ]] || return 0
  adapter="$SCRIPT_DIR/notifiers/${provider}.sh"
  [[ -f "$adapter" ]] || { echo "pr-notify: unknown provider '$provider' — continuing" >&2; return 0; }
  # shellcheck source=notifiers/common.sh
  source "$SCRIPT_DIR/notifiers/common.sh"
  # shellcheck source=/dev/null
  source "$adapter"
  if ! notifier_validate_env >/dev/null 2>&1; then
    echo "pr-notify: notifier env incomplete — continuing without the channel post" >&2
    return 0
  fi
  channel="$(notifier_resolve_channel phase-complete 2>/dev/null)" \
    || { echo "pr-notify: no channel for phase-complete — continuing" >&2; return 0; }
  echo "pr-notify: posting PR evidence to $provider (channel $channel)" >&2
  title="📎 PR evidence — $SLUG_NAME"
  body="$PR_URL"$'\n'"$TITLE"
  thread="$(notifier_post_message "$channel" "$title" "$body")" \
    || { echo "pr-notify: post failed — continuing" >&2; return 0; }
  for f in ${SCREENSHOTS[@]+"${SCREENSHOTS[@]}"} ${VIDEOS[@]+"${VIDEOS[@]}"}; do
    # 스크린샷은 PR 본문용으로 저장소 안(DEST_ARTIFACTS_DIR)으로 mv 된 뒤다 —
    # 원래 경로가 비어 있으면 이동된 사본을 올린다.
    if [[ ! -f "$f" && -n "${DEST_ARTIFACTS_DIR:-}" && -f "$DEST_ARTIFACTS_DIR/$(basename "$f")" ]]; then
      f="$DEST_ARTIFACTS_DIR/$(basename "$f")"
    fi
    [[ -f "$f" ]] || continue
    echo "pr-notify: upload $(basename "$f")" >&2
    if notifier_upload_file "$channel" "$f" "$thread" >/dev/null 2>&1; then
      n=$((n+1))
    else
      echo "pr-notify: upload failed: $(basename "$f") — continuing" >&2
    fi
  done
  echo "pr-notify: done ($n file(s))" >&2
  return 0
}

# ---- create PR ----
if [[ $NO_CREATE -eq 0 ]]; then
  if ! command -v gh >/dev/null 2>&1; then
    echo "ERROR: gh CLI not available — cannot create PR. Install: https://cli.github.com/" >&2
    echo "PR body saved at: $TMP_BODY"
    exit 1
  fi

  # Self-amortizing cleanup of stale attachments before adding new ones
  if [[ ${#VIDEOS[@]} -gt 0 ]]; then
    echo "Cleaning up stale attachments (retention=${SCV_ATTACHMENTS_RETENTION_DAYS:-3} days)..."
    attachments_cleanup_stale 2>&1 | sed 's/^/  /' || true
  fi

  TITLE_PREFIX="feat"
  [[ "$KIND" == "refactor" ]] && TITLE_PREFIX="refactor"
  [[ "$KIND" == "retirement" ]] && TITLE_PREFIX="chore"
  # 같은 브랜치에 이미 열린 PR/MR 이 있으면 새로 만들지 않고 그 PR 을 갱신한다
  # — 증적 사후 보정 등으로 재호출해도 PR 이 늘지 않는다.
  EXISTING_PR="$(pr_find_open "$CURRENT_BRANCH" 2>/dev/null || true)"
  if [[ -n "$EXISTING_PR" ]]; then
    PR_URL="${EXISTING_PR#* }"
    _EXISTING_NUMBER="${EXISTING_PR%% *}"
    pr_update_body "$_EXISTING_NUMBER" "$TMP_BODY" 2>/dev/null \
      || echo "WARN: existing PR found but body update failed — body left unchanged" >&2
    echo "PR updated: $PR_URL"
  elif PR_URL=$(pr_create "$TITLE_PREFIX: $TITLE" "$TMP_BODY" "$BASE_BRANCH" "$CURRENT_BRANCH" 2>&1); then
    echo "PR created: $PR_URL"
  else
    echo "ERROR: PR creation failed:" >&2
    echo "$PR_URL" >&2
    echo "PR body saved at: $TMP_BODY"
    exit 1
  fi

  _pr_notify_evidence || true

  # ---- Phase 2: upload videos + edit PR body to replace placeholder ----
  if [[ ${#VIDEOS[@]} -gt 0 ]]; then
    # Extract PR number from URL (last path segment)
    PR_NUMBER="${PR_URL##*/}"
    if [[ ! "$PR_NUMBER" =~ ^[0-9]+$ ]]; then
      echo "WARN: could not parse PR number from URL '$PR_URL' — skipping video attach" >&2
    else
      gif_count=${#GIFS[@]}
      total_files=$((${#VIDEOS[@]} + gif_count))
      echo "Uploading $total_files file(s) to $ATTACHMENTS_BRANCH orphan branch (${#VIDEOS[@]} video + $gif_count GIF preview)..."
      # Pass videos + gifs together — orphan upload returns URLs in input order
      VIDEO_URLS=$(attachments_upload "$SLUG_NAME" "$PR_NUMBER" "${VIDEOS[@]}" "${GIFS[@]}" 2>&1)
      upload_rc=$?
      if [[ $upload_rc -eq 0 && -n "$VIDEO_URLS" ]]; then
        # Build markdown — pair each video with its GIF preview by basename.
        # GitHub renders ![](.gif) inline as image (silent preview); .webm/.mp4
        # gets a clickable link (browser native player on click, with audio).
        declare -A url_by_filename=()
        while IFS= read -r u; do
          [[ -z "$u" ]] && continue
          fname="${u##*/}"
          url_by_filename["$fname"]="$u"
        done <<< "$VIDEO_URLS"

        VIDEO_MD=""
        for i in "${!VIDEOS[@]}"; do
          v="${VIDEOS[$i]}"
          v_base=$(basename "$v")
          v_url="${url_by_filename[$v_base]:-}"
          gif_path="${GIF_BY_VIDEO[$i]:-}"
          gif_url=""
          if [[ -n "$gif_path" ]]; then
            gif_base=$(basename "$gif_path")
            gif_url="${url_by_filename[$gif_base]:-}"
          fi

          # Inline GIF preview (auto-renders silently in PR body)
          if [[ -n "$gif_url" ]]; then
            VIDEO_MD+="![${v_base}](${gif_url})"$'\n\n'
          fi
          # Link to full video (audio + full quality)
          if [[ -n "$v_url" ]]; then
            if [[ -n "$gif_url" ]]; then
              VIDEO_MD+="- [▶ ${v_base}](${v_url}) — full video with audio (click to play in browser)"$'\n'
            else
              VIDEO_MD+="- [▶ ${v_base}](${v_url}) — click to play in browser native player (install ffmpeg for inline GIF previews)"$'\n'
            fi
          fi
        done

        # Replace placeholder in body file using Python (simpler escape handling)
        UPDATED_BODY=$(mktemp)
        python3 - "$TMP_BODY" "$UPDATED_BODY" "$VIDEO_PLACEHOLDER" "$VIDEO_MD" <<'PY'
import sys
src, dst, placeholder, replacement = sys.argv[1:]
with open(src) as f: body = f.read()
body = body.replace(placeholder, replacement.rstrip("\n"))
with open(dst, "w") as f: f.write(body)
PY
        # Update PR/MR body via platform abstraction. For GitHub: gh api PATCH
        # (avoids gh pr edit's exit 1 from GraphQL Projects deprecation). For
        # GitLab: curl PUT /merge_requests/<iid>.
        if pr_update_body "$PR_NUMBER" "$UPDATED_BODY" 2>/dev/null; then
          echo "PR body updated with ${#VIDEOS[@]} video link(s)"
        else
          echo "WARN: failed to update PR body with video links" >&2
          echo "  Updated body kept at: $UPDATED_BODY (manually copy if needed)" >&2
        fi
        rm -f "$UPDATED_BODY"
      else
        echo "WARN: video upload failed:" >&2
        echo "$VIDEO_URLS" | sed 's/^/  /' >&2
        echo "PR body still has placeholder — remove manually if desired." >&2
      fi
    fi
  fi
fi

rm -f "$TMP_BODY"
exit 0
