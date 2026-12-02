#!/usr/bin/env bash
# prepare-wrapper-release.sh — put the wrapper's own release into the Core sync's pull request:
# the wrapper version (three files) and the release notes.
#
#   prepare-wrapper-release.sh <core version> --core-notes-file FILE [--tags-file FILE]
#
#   --core-notes-file  Core's release notes for that version (an empty file is a valid, empty note)
#   --tags-file        the wrapper's existing tags, one per line (default: git ls-remote --tags origin)
#
# Output: WRAPPER_VERSION: <x.y.z>
#         RELEASE_NOTES: docs/releases/<x.y.z>.md written|kept
# Exit:   0 · 1 refused (unreadable Core version, or the wrapper version is already released)
#         · 2 usage error, or a fact could not be read. A refusal writes nothing.
#
# Both decisions are Core's pure steps, read from the pinned copy:
#   wrapper-release.sh version   Core version → wrapper version (this wrapper: the same number)
#   wrapper-release.sh notes     Core's notes → wrapper notes (empty in → the one sentence, nothing invented)
#   release-tag-plan.sh          version + existing tags → the tag, or a refusal
# This script only reads the facts first and writes the files last.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
CORE_SCRIPTS="$ROOT/vendor/scv-core/core/scripts"

usage() { sed -n '5,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

CORE_VERSION=""; CORE_NOTES=""; TAGS_FILE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --core-notes-file|--tags-file)
      [[ $# -ge 2 ]] || { echo "prepare-wrapper-release.sh: $1 needs a file" >&2; exit 2; }
      if [[ "$1" == --core-notes-file ]]; then CORE_NOTES="$2"; else TAGS_FILE="$2"; fi
      shift 2 ;;
    -h|--help) usage ;;
    -*) echo "prepare-wrapper-release.sh: unknown flag: $1" >&2; usage ;;
    *) [[ -z "$CORE_VERSION" ]] || usage; CORE_VERSION="$1"; shift ;;
  esac
done
[[ -n "$CORE_VERSION" ]] || usage
# Notes are never guessed: the caller says where Core's notes are, even when they are empty.
[[ -n "$CORE_NOTES" ]] || { echo "prepare-wrapper-release.sh: --core-notes-file is required (an empty file means Core's notes are empty)" >&2; exit 2; }
[[ -f "$CORE_NOTES" ]] || { echo "prepare-wrapper-release.sh: cannot read Core's notes: $CORE_NOTES" >&2; exit 2; }
for needed in wrapper-release.sh release-tag-plan.sh; do
  [[ -f "$CORE_SCRIPTS/$needed" ]] || { echo "prepare-wrapper-release.sh: the pinned Core has no $needed — sync a Core that ships it first" >&2; exit 2; }
done

WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-prepare-release.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT

# ── facts in → decisions ──
if ! VERSION_VALUE="$(bash "$CORE_SCRIPTS/wrapper-release.sh" version "$CORE_VERSION")" || [[ -z "$VERSION_VALUE" ]]; then
  echo "::error::Core version '$CORE_VERSION' is not one X.Y.Z number — no wrapper version can be made from it." >&2
  exit 1
fi
printf '%s\n' "$VERSION_VALUE" > "$WORK/VERSION"
plan_args=(--version-file "$WORK/VERSION")
[[ -z "$TAGS_FILE" ]] || plan_args+=(--tags-file "$TAGS_FILE")
code=0
PLAN="$(cd "$ROOT" && bash "$CORE_SCRIPTS/release-tag-plan.sh" "${plan_args[@]}")" || code=$?
case "${code}:${PLAN}" in
  "0:tag v${VERSION_VALUE}") ;;
  "1:refuse already-released "*)
    echo "::error::${PLAN#refuse already-released } is already released — Core ${CORE_VERSION} cannot become wrapper ${VERSION_VALUE}. Choose the wrapper version by hand (scripts/set-wrapper-version.sh) and release with the release button." >&2
    exit 1 ;;
  1:*)
    echo "::error::Could not decide the wrapper tag for ${VERSION_VALUE} (${PLAN:-no answer})." >&2
    exit 1 ;;
  *)
    echo "prepare-wrapper-release.sh: could not read the existing tags (${PLAN:-no answer}, exit ${code})" >&2
    exit 2 ;;
esac
NOTES_REL="docs/releases/${VERSION_VALUE}.md"
# Whitespace only, never words: CRLF line ends (notes typed into GitHub's web page), blanks at
# the end of a line and blank lines at the end of the text would each fail the sync commit's
# whitespace check and stop the release.
tr -d '\r' < "$CORE_NOTES" | sed 's/[[:space:]]*$//' |
  awk '{ line[NR] = $0 } END { n = NR; while (n > 0 && line[n] == "") n--; for (i = 1; i <= n; i++) print line[i] }' > "$WORK/core-notes.md"
if ! bash "$CORE_SCRIPTS/wrapper-release.sh" notes "$CORE_VERSION" "$VERSION_VALUE" --notes-file "$WORK/core-notes.md" > "$WORK/notes.md"; then
  echo "prepare-wrapper-release.sh: could not build the release notes" >&2
  exit 2
fi

# ── effects ──
bash "$ROOT/scripts/set-wrapper-version.sh" "$VERSION_VALUE" >/dev/null || {
  echo "::error::scripts/set-wrapper-version.sh failed for ${VERSION_VALUE}." >&2
  exit 2
}
echo "WRAPPER_VERSION: $VERSION_VALUE"
if [[ -f "$ROOT/$NOTES_REL" ]]; then
  # A person wrote this version's notes ahead of time. Theirs stay.
  echo "RELEASE_NOTES: $NOTES_REL kept"
else
  mkdir -p "$ROOT/docs/releases"
  cp "$WORK/notes.md" "$ROOT/$NOTES_REL"
  echo "RELEASE_NOTES: $NOTES_REL written"
fi
