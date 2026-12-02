#!/usr/bin/env bash
# publish-wrapper-release.sh — tag the checked-out commit with its VERSION and publish the
# release page. The one place in this repository that creates a tag or a release.
#
#   publish-wrapper-release.sh [--notes-file FILE]
#
#   --notes-file  release notes (empty or absent: docs/releases/<VERSION>.md when it exists,
#                 else notes generated from the commits)
#
# Run it from the repository root, on the commit to release. Needs git, gh, GH_TOKEN and
# GITHUB_REPOSITORY (owner/repo — the release title uses the repository name).
#
# Exit: 0 published, or already published (nothing done) · 1 refused or failed.
#
# Two callers, and no other: the Core sync run after it merged its own pull request
# (core-sync.yml), and the release button (release.yml). Nothing calls it on push.
#
# The decision is Core's pure step, read from the pinned copy —
# release-tag-plan.sh: (VERSION text, existing tags) → the tag to create, or a refusal.
# This script reads the facts, asks, and acts:
#
#   tag vX                       → create the tag here, push it, create the page
#   refuse already-released vX   → the page exists: nothing to do.
#                                  the page is missing and the tag is on this commit: an earlier
#                                  run died between the two — create the page only.
#   anything else                → fail, and leave nothing behind
set -uo pipefail

CORE_SCRIPTS="vendor/scv-core/core/scripts"

NOTES_ARG=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --notes-file)
      [[ $# -ge 2 ]] || { echo "publish-wrapper-release.sh: --notes-file needs a path" >&2; exit 1; }
      NOTES_ARG="$2"; shift 2 ;;
    -h|--help) sed -n '5,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "publish-wrapper-release.sh: unknown argument: $1" >&2; exit 1 ;;
  esac
done

[[ -e .git ]] || { echo "::error::Run this from the repository root (.git must be here)."; exit 1; }
[[ -f "$CORE_SCRIPTS/release-tag-plan.sh" ]] || { echo "::error::The pinned Core has no release-tag-plan.sh — sync a Core that ships it first."; exit 1; }
[[ -n "${GITHUB_REPOSITORY:-}" ]] || { echo "::error::GITHUB_REPOSITORY is not set (owner/repo)."; exit 1; }
REPO_NAME="${GITHUB_REPOSITORY#*/}"

# A notes path that does not exist would silently fall back to other notes. Say so now,
# before anything is tagged.
if [[ -n "$NOTES_ARG" && ! -f "$NOTES_ARG" ]]; then
  echo "::error::notes_file does not exist on this commit: ${NOTES_ARG}"
  exit 1
fi

# ── facts in → decision ──
code=0
PLAN="$(bash "$CORE_SCRIPTS/release-tag-plan.sh")" || code=$?

# create_page <tag> — the release page for a tag that is already on origin.
create_page() {
  local tag="$1" version="${1#v}" notes="$NOTES_ARG"
  [[ -n "$notes" ]] || { [[ -f "docs/releases/${version}.md" ]] && notes="docs/releases/${version}.md"; }
  if [[ -n "$notes" ]]; then
    gh release create "$tag" --verify-tag --title "${REPO_NAME} ${tag}" --notes-file "$notes"
  else
    gh release create "$tag" --verify-tag --title "${REPO_NAME} ${tag}" --generate-notes
  fi
}

case "${code}:${PLAN}" in
  "0:tag v"*)
    TAG="${PLAN#tag }"
    # An annotated tag is a git object with an author, and a fresh runner has no identity
    # configured. Set it locally rather than globally so nothing outside this checkout is
    # affected.
    git config user.name "github-actions[bot]"
    git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
    git tag -a "$TAG" -m "${REPO_NAME} ${TAG}" || { echo "::error::Could not create the tag ${TAG}."; exit 1; }
    git push origin "$TAG" || { echo "::error::Could not push the tag ${TAG}."; exit 1; }
    create_page "$TAG" || {
      echo "::error::${TAG} is tagged but its release page could not be created. Start the release again — it will create the page only."
      exit 1
    }
    echo "Published ${TAG}."
    ;;
  "1:refuse already-released v"*)
    TAG="${PLAN#refuse already-released }"
    if gh release view "$TAG" >/dev/null 2>&1; then
      echo "::notice::${TAG} is already released — nothing to tag or publish. Change VERSION on main to release again."
      exit 0
    fi
    # The tag exists but no page was found. Only finish a release that was started on this very commit.
    at="$(git ls-remote origin "refs/tags/${TAG}^{}" 2>/dev/null | cut -f1)"
    [[ -n "$at" ]] || at="$(git ls-remote origin "refs/tags/${TAG}" 2>/dev/null | cut -f1)"
    if [[ -z "$at" || "$at" != "$(git rev-parse HEAD)" ]]; then
      echo "::error::${TAG} already exists on another commit (${at:-unknown}) and has no release page. Change VERSION on main, or publish that tag's page by hand."
      exit 1
    fi
    create_page "$TAG" || { echo "::error::Could not create the release page for ${TAG}."; exit 1; }
    echo "::notice::${TAG} was already tagged on this commit — its release page was missing and is now published."
    echo "Published ${TAG}."
    ;;
  *)
    echo "::error::Could not decide the tag (${PLAN:-no answer}, exit ${code}). VERSION must hold one SemVer number, and the tags of origin must be readable."
    exit 1
    ;;
esac
