#!/usr/bin/env bash
# test-release-flow.sh — the wrapper's own release steps, run against throwaway repositories.
#
# A wrapper release has two doors (the Core sync run's own pull request, and the release
# button), and both go through the same two scripts:
#
#   .github/scripts/prepare-wrapper-release.sh   Core version in → wrapper version set, notes written
#   .github/scripts/publish-wrapper-release.sh   VERSION on the checked-out commit → tag + release page
#
# The decisions inside them are Core's pure steps (vendor/scv-core/core/scripts/wrapper-release.sh,
# release-tag-plan.sh); this test proves the wiring: what gets written, what gets tagged, and that a
# refusal leaves nothing behind. `gh` is a recording fake and `origin` is a local bare repository —
# no network, no real release.
#
# Run: bash .github/scripts/test-release-flow.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
PREPARE="$ROOT/.github/scripts/prepare-wrapper-release.sh"
PUBLISH="$ROOT/.github/scripts/publish-wrapper-release.sh"
CORE_SCRIPTS="$ROOT/vendor/scv-core/core/scripts"
PASS=0; FAIL=0
ok()   { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✖ FAIL: $1"; FAIL=$((FAIL + 1)); }

W="$(mktemp -d "${TMPDIR:-/tmp}/scv-release-flow.XXXXXX")"; trap 'rm -rf "$W"' EXIT
mkdir -p "$W/bin"

# Fake gh — records every call in $GH_DIR/calls. A release page "exists" when $GH_DIR/page.<tag> does;
# `release create` makes it, unless $GH_DIR/fail-create is there.
cat > "$W/bin/gh" <<'GH'
#!/usr/bin/env bash
echo "$*" >> "$GH_DIR/calls"
case "$1 $2" in
  "release view") [[ -f "$GH_DIR/page.$3" ]] ;;
  "release create")
    [[ -f "$GH_DIR/fail-create" ]] && { echo "HTTP 502" >&2; exit 1; }
    : > "$GH_DIR/page.$3" ;;
  *) exit 9 ;;
esac
GH
chmod +x "$W/bin/gh"

echo "── [R1] Core's two decisions, read through the pinned copy ──"
if [[ -f "$CORE_SCRIPTS/wrapper-release.sh" && -f "$CORE_SCRIPTS/release-tag-plan.sh" && -f "$CORE_SCRIPTS/pr-await-merge.sh" ]]; then
  ok "the pinned Core ships wrapper-release.sh, release-tag-plan.sh and pr-await-merge.sh"
else
  fail "the pinned Core lacks a release script (wrapper-release.sh · release-tag-plan.sh · pr-await-merge.sh)"
fi
V="$(bash "$CORE_SCRIPTS/wrapper-release.sh" version 1.2.3 2>/dev/null)"
[[ "$V" == "1.2.3" ]] && ok "this wrapper's version is Core's own number (1.2.3 → 1.2.3)" || fail "version: '$V'"
N="$(printf '## What changed\n- one\n' | bash "$CORE_SCRIPTS/wrapper-release.sh" notes 1.2.3 1.2.3 2>/dev/null)"
[[ "$(sed -n 1p <<<"$N")" == "# 1.2.3" && "$(sed -n 3p <<<"$N")" == "Core 1.2.3 을 싣습니다." ]] && ok "notes open with the title and the one sentence" || fail "notes head: $(head -3 <<<"$N" | tr '\n' '|')"
grep -qxF -- '- one' <<<"$N" && ok "notes carry Core's own text" || fail "notes body: $N"
N="$(printf '' | bash "$CORE_SCRIPTS/wrapper-release.sh" notes 1.2.3 1.2.3 2>/dev/null)"
[[ "$N" == $'# 1.2.3\n\nCore 1.2.3 을 싣습니다.' ]] && ok "empty Core notes give the title and the one sentence only" || fail "empty notes: $(tr '\n' '|' <<<"$N")"

# A throwaway wrapper root: the three version files, the version helper, the pinned Core scripts.
fixture() {
  local dir="$1" version="$2"
  rm -rf "$dir"; mkdir -p "$dir/.claude-plugin" "$dir/scripts" "$dir/.github/scripts" "$dir/vendor/scv-core/core/scripts" "$dir/docs/releases"
  printf '%s\n' "$version" > "$dir/VERSION"
  printf '{\n  "name": "scv",\n  "version": "%s"\n}\n' "$version" > "$dir/.claude-plugin/plugin.json"
  printf '{\n  "name": "scv-claude-code",\n  "plugins": [\n    {\n      "name": "scv",\n      "version": "%s"\n    }\n  ]\n}\n' "$version" > "$dir/.claude-plugin/marketplace.json"
  cp "$ROOT/scripts/set-wrapper-version.sh" "$dir/scripts/"
  cp "$CORE_SCRIPTS/wrapper-release.sh" "$CORE_SCRIPTS/release-tag-plan.sh" "$dir/vendor/scv-core/core/scripts/" 2>/dev/null
  cp "$PREPARE" "$PUBLISH" "$dir/.github/scripts/" 2>/dev/null
  return 0
}
versions() { printf '%s|%s|%s' "$(tr -d '[:space:]' < "$1/VERSION")" \
  "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["version"])' "$1/.claude-plugin/plugin.json")" \
  "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["plugins"][0]["version"])' "$1/.claude-plugin/marketplace.json")"; }

echo "── [R2] prepare: the sync's pull request carries the wrapper version and the notes ──"
F="$W/prep"; fixture "$F" 9.9.8
printf 'v9.9.7\nv9.9.8\n' > "$W/tags"; printf '## What changed\n- one\n' > "$W/core-notes.md"
O="$(bash "$F/.github/scripts/prepare-wrapper-release.sh" 9.9.9 --core-notes-file "$W/core-notes.md" --tags-file "$W/tags" 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && ok "exit 0" || fail "exit $rc: $O"
[[ "$(versions "$F")" == "9.9.9|9.9.9|9.9.9" ]] && ok "VERSION and both manifests say 9.9.9" || fail "versions: $(versions "$F")"
grep -qx 'WRAPPER_VERSION: 9.9.9' <<<"$O" && ok "prints the wrapper version" || fail "output: $O"
NOTES="$F/docs/releases/9.9.9.md"
[[ -f "$NOTES" && "$(sed -n 1p "$NOTES")" == "# 9.9.9" && "$(sed -n 3p "$NOTES")" == "Core 9.9.9 을 싣습니다." ]] && grep -qxF -- '- one' "$NOTES" \
  && ok "docs/releases/9.9.9.md: title, the one sentence, Core's text" || fail "notes: $(tr '\n' '|' < "$NOTES" 2>/dev/null)"

fixture "$F" 9.9.8; : > "$W/empty.md"
bash "$F/.github/scripts/prepare-wrapper-release.sh" 9.9.9 --core-notes-file "$W/empty.md" --tags-file "$W/tags" >/dev/null 2>&1
[[ "$(cat "$F/docs/releases/9.9.9.md" 2>/dev/null)" == $'# 9.9.9\n\nCore 9.9.9 을 싣습니다.' ]] && ok "empty Core notes → the one sentence only, nothing invented" || fail "notes: $(tr '\n' '|' < "$F/docs/releases/9.9.9.md" 2>/dev/null)"

# Notes typed into GitHub's web page arrive with CRLF line ends, and a body often ends in blank
# lines. The sync commit is checked for whitespace errors, so either would stop the release.
fixture "$F" 9.9.8; printf '## What changed\r\n- one  \r\n\r\n\r\n' > "$W/crlf.md"
bash "$F/.github/scripts/prepare-wrapper-release.sh" 9.9.9 --core-notes-file "$W/crlf.md" --tags-file "$W/tags" >/dev/null 2>&1
N="$F/docs/releases/9.9.9.md"
if [[ -f "$N" ]] && ! grep -q $'\r' "$N" && ! grep -qE '[[:space:]]+$' "$N" && [[ "$(tail -1 "$N")" == "- one" ]]; then
  ok "CRLF, trailing blanks and blank lines at the end are cleaned — the text itself is unchanged"
else
  fail "notes whitespace: $(od -c "$N" 2>/dev/null | tail -4 | tr '\n' '|')"
fi

fixture "$F" 9.9.8; printf 'hand-written\n' > "$F/docs/releases/9.9.9.md"
O="$(bash "$F/.github/scripts/prepare-wrapper-release.sh" 9.9.9 --core-notes-file "$W/core-notes.md" --tags-file "$W/tags" 2>&1)"; rc=$?
[[ $rc -eq 0 && "$(cat "$F/docs/releases/9.9.9.md")" == "hand-written" ]] && ok "notes a person already wrote are kept" || fail "rc=$rc notes: $(cat "$F/docs/releases/9.9.9.md")"

fixture "$F" 9.9.8; printf 'v9.9.8\nv9.9.9\n' > "$W/tags-taken"
O="$(bash "$F/.github/scripts/prepare-wrapper-release.sh" 9.9.9 --core-notes-file "$W/core-notes.md" --tags-file "$W/tags-taken" 2>&1)"; rc=$?
[[ $rc -eq 1 ]] && ok "a version that is already tagged is refused (exit 1)" || fail "exit $rc: $O"
[[ "$(versions "$F")" == "9.9.8|9.9.8|9.9.8" && ! -e "$F/docs/releases/9.9.9.md" ]] && ok "the refusal changes nothing" || fail "after refusal: $(versions "$F") $(ls "$F/docs/releases")"
grep -q 'v9.9.9' <<<"$O" && ok "the refusal names the tag" || fail "output: $O"

fixture "$F" 9.9.8
O="$(bash "$F/.github/scripts/prepare-wrapper-release.sh" 9.9 --core-notes-file "$W/core-notes.md" --tags-file "$W/tags" 2>&1)"; rc=$?
[[ $rc -eq 1 && "$(versions "$F")" == "9.9.8|9.9.8|9.9.8" ]] && ok "an unreadable Core version is refused and changes nothing" || fail "rc=$rc $(versions "$F"): $O"
O="$(bash "$F/.github/scripts/prepare-wrapper-release.sh" 9.9.9 --tags-file "$W/tags" 2>&1)"; rc=$?
[[ $rc -eq 2 && "$(versions "$F")" == "9.9.8|9.9.8|9.9.8" ]] && ok "no Core notes given is a usage error — notes are never guessed" || fail "rc=$rc: $O"
O="$(bash "$F/.github/scripts/prepare-wrapper-release.sh" 9.9.9 --core-notes-file "$W/no-such-file" --tags-file "$W/tags" 2>&1)"; rc=$?
[[ $rc -eq 2 && "$(versions "$F")" == "9.9.8|9.9.8|9.9.8" ]] && ok "a Core notes file that cannot be read stops before anything is written" || fail "rc=$rc: $O"

# A throwaway checkout with a local bare origin, at the commit a release would start from.
checkout() {
  local version="$1" with_notes="${2:-notes}"
  rm -rf "$W/origin.git" "$W/work" "$W/gh"; mkdir -p "$W/gh"; : > "$W/gh/calls"
  git init -q --bare "$W/origin.git"
  fixture "$W/work" "$version"
  [[ "$with_notes" == notes ]] && printf '# %s\n\nCore %s 을 싣습니다.\n' "$version" "$version" > "$W/work/docs/releases/$version.md"
  ( cd "$W/work" && git init -q -b main && git config user.name t && git config user.email t@example.invalid \
    && git add -A && git commit -q -m "release $version" && git remote add origin "$W/origin.git" && git push -q origin main )
}
publish() { ( cd "$W/work" && PATH="$W/bin:$PATH" GH_DIR="$W/gh" GH_TOKEN=x GITHUB_REPOSITORY=someone/scv-claude-code \
  bash .github/scripts/publish-wrapper-release.sh "$@" 2>&1 ); }
remote_tag() { git -C "$W/origin.git" rev-parse --quiet --verify "refs/tags/$1^{commit}" 2>/dev/null; }
creates() { grep -c '^release create ' "$W/gh/calls" || true; }

echo "── [R3] publish: a new version is tagged on the checked-out commit and gets its page ──"
checkout 9.9.9
O="$(publish)"; rc=$?
[[ $rc -eq 0 ]] && ok "exit 0" || fail "exit $rc: $O"
[[ "$(remote_tag v9.9.9)" == "$(git -C "$W/work" rev-parse HEAD)" ]] && ok "v9.9.9 is on origin, at the checked-out commit" || fail "remote tag: '$(remote_tag v9.9.9)'"
[[ "$(git -C "$W/origin.git" cat-file -t v9.9.9 2>/dev/null)" == tag ]] && ok "the tag is annotated" || fail "tag type: $(git -C "$W/origin.git" cat-file -t v9.9.9 2>&1)"
grep -qxF 'release create v9.9.9 --verify-tag --title scv-claude-code v9.9.9 --notes-file docs/releases/9.9.9.md' "$W/gh/calls" \
  && ok "the page is created from docs/releases/9.9.9.md" || fail "gh calls: $(tr '\n' '|' < "$W/gh/calls")"
grep -q 'Published v9.9.9' <<<"$O" && ok "says what it published" || fail "output: $O"

echo "── [R4] publish: an already released version is never released twice ──"
O="$(publish)"; rc=$?
[[ $rc -eq 0 && "$(creates)" -eq 1 ]] && ok "second run: exit 0, no second page" || fail "rc=$rc creates=$(creates): $O"
grep -q 'already' <<<"$O" && ok "says the version is already released" || fail "output: $O"

echo "── [R5] publish: a tag without a page (a run that died in between) gets its page ──"
checkout 9.9.9
( cd "$W/work" && git tag -a v9.9.9 -m x && git push -q origin v9.9.9 )
O="$(publish)"; rc=$?
[[ $rc -eq 0 && "$(creates)" -eq 1 ]] && ok "the missing page is created, exit 0" || fail "rc=$rc creates=$(creates): $O"
checkout 9.9.9
( cd "$W/work" && git tag -a v9.9.9 -m x && git push -q origin v9.9.9 && git tag -d v9.9.9 >/dev/null \
  && echo more > more.txt && git add more.txt && git commit -q -m more )
O="$(publish)"; rc=$?
[[ $rc -eq 1 && "$(creates)" -eq 0 ]] && ok "a tag that sits on another commit is refused — no page" || fail "rc=$rc creates=$(creates): $O"

echo "── [R6] publish: a refusal or a failure leaves no tag behind ──"
checkout 9.9.9; printf 'not a version\n' > "$W/work/VERSION"
O="$(publish)"; rc=$?
[[ $rc -eq 1 && -z "$(git -C "$W/origin.git" tag -l)" && "$(creates)" -eq 0 ]] && ok "unreadable VERSION: exit 1, no tag, no page" || fail "rc=$rc tags=$(git -C "$W/origin.git" tag -l): $O"
checkout 9.9.9
O="$(publish --notes-file docs/releases/no-such-file.md)"; rc=$?
[[ $rc -eq 1 && -z "$(git -C "$W/origin.git" tag -l)" && "$(creates)" -eq 0 ]] && ok "a notes file that does not exist stops before the tag" || fail "rc=$rc tags=$(git -C "$W/origin.git" tag -l): $O"
checkout 9.9.9; : > "$W/gh/fail-create"
O="$(publish)"; rc=$?
[[ $rc -eq 1 ]] && ok "a page that cannot be created ends the run failed" || fail "rc=$rc: $O"
rm -f "$W/gh/fail-create"; : > "$W/gh/calls"
O="$(publish)"; rc=$?
[[ $rc -eq 0 && "$(creates)" -eq 1 ]] && ok "running again finishes that release (the page)" || fail "rc=$rc creates=$(creates): $O"

echo "── [R7] publish: notes — the given file, else the version's own file, else generated ──"
checkout 9.9.9; printf 'custom\n' > "$W/work/custom.md"
publish --notes-file custom.md >/dev/null
grep -qxF 'release create v9.9.9 --verify-tag --title scv-claude-code v9.9.9 --notes-file custom.md' "$W/gh/calls" && ok "a given notes file is used" || fail "gh calls: $(tr '\n' '|' < "$W/gh/calls")"
checkout 9.9.9 no-notes
publish >/dev/null
grep -qxF 'release create v9.9.9 --verify-tag --title scv-claude-code v9.9.9 --generate-notes' "$W/gh/calls" && ok "no notes file → notes generated from the commits" || fail "gh calls: $(tr '\n' '|' < "$W/gh/calls")"

echo ""
echo "PASS=$PASS FAIL=$FAIL"
[[ $FAIL -eq 0 ]]
