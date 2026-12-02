# Releasing the Claude wrapper

Do not tag by hand. A release goes out through one of two doors, and both end
in the same script (`.github/scripts/publish-wrapper-release.sh`):

1. **The Core sync** — a Core release becomes a wrapper release with no person
   in between.
2. **The release button** — `gh workflow run release.yml`, for a release the
   sync could not finish and for a wrapper-only release.

Merging into `main` releases nothing. No workflow releases on push.

## 1. The Core sync releases by itself

When scv-core publishes `vX.Y.Z` it notifies this repository
(`scv-core-released`). `core-sync.yml` — which also runs once a day, and can be
started by hand — then does all of this in one run:

1. syncs the published Core release (`scripts/sync-core.sh --version X.Y.Z`);
2. sets the wrapper version and writes `docs/releases/<version>.md`
   (`.github/scripts/prepare-wrapper-release.sh`);
3. validates, and opens one pull request `chore/core-vX.Y.Z → main` that
   carries the Core pin, the version files and the notes;
4. waits for that pull request's checks and merges it (Core's
   `pr-await-merge.sh`, up to 30 minutes while checks run);
5. tags the merge commit and publishes the GitHub release.

The wrapper version is Core's own number, and the notes are Core's release
notes under the line "Core X.Y.Z 을 싣습니다." — an empty Core note gives that
line only. Both are decided by pure steps of the Core that was just synced
(`wrapper-release.sh version` · `wrapper-release.sh notes`). Notes can be
edited on the release page afterwards. To ship your own notes instead, put
`docs/releases/<version>.md` on `main` before Core is released; the sync keeps
a file that is already there.

Only this run's own pull request is released without a person. Any other pull
request merged into `main` releases nothing.

**Do not vendor Core by hand.** The sync resolves the published release
artifact and records both the canonical and the materialized hashes in
`core.lock`; a hand copy records whatever the working tree held at the time.
`check-vendor-provenance.sh` enforces this at merge time (`branch-flow.yml`
runs it as the "Vendor gate" step): it denies any pull request that rewrites
`vendor/scv-core/` unless the branch is the bot's `chore/core-*` or the title
carries `[manual-vendor: <reason>]`.

### When the sync run fails

The run ends failed — it never ends green without a release — and its pull
request stays open. Read which step failed.

**"Sync immutable release" or "Validate before proposing"** — the new Core
needs a change on the wrapper's side (a new action, a changed adapter
contract). No pull request was opened. Push the fix to the bot's branch name,
`chore/core-vX.Y.Z` (the fix first, then `scripts/sync-core.sh --version X.Y.Z`
and `bash .github/scripts/prepare-wrapper-release.sh X.Y.Z --core-notes-file
<Core's notes>`), open the pull request into `main` with the bot's title, merge
it, and press the release button. Checking the wrapper against a Core change
before Core is released avoids this.

**"Wait for the checks and merge"** — a check went red, the branch conflicts,
or the pull request did not become mergeable in time. Two ways on:

- the failure was not real (a runner that never started, a timing test):
  re-run the failed check, then re-run the sync run — it finds its pull request
  again, waits, merges and releases;
- the failure was real: push the fix to the pull request's branch, merge it,
  and press the release button. (Once a person has committed on that branch,
  the sync leaves it alone.)

**"Tag and publish the wrapper release"** — the pull request is merged, so
`main` holds the new version. Press the release button. When the tag was
pushed but the page was not created, the button creates the page only.

## 2. The release button

```bash
gh workflow run release.yml                       # or the Actions tab
gh workflow run release.yml \
  -f notes_file=docs/releases/<version>.md        # hand-written notes
```

It reads `VERSION` on `main` and releases it only when that version has no tag
yet (Core's pure step `release-tag-plan.sh`). A version that is already
released ends the run with a notice — nothing is tagged or published. It takes
no version argument, so there is nothing to keep in sync by hand, and it
refuses to run from any ref other than `main`.

Without `notes_file` the notes are `docs/releases/<VERSION>.md` when that file
exists, and are generated from the commits when it does not. A `notes_file`
that does not exist stops the run before anything is tagged.

`workflow_dispatch` is its only trigger: starting it is the human gate.

### A wrapper-only release

`<version>` below is whatever you are releasing — `0.28.1`, `1.0.0`,
`1.0.0-rc.1`. Nothing here is fixed to a particular number.

```bash
VERSION=<version>       # e.g. VERSION=0.28.1

# Bump the wrapper version. This touches every place that records it at once:
# VERSION, .claude-plugin/plugin.json, .claude-plugin/marketplace.json.
# The READMEs show the release through a badge, so nothing there needs editing.
bash scripts/set-wrapper-version.sh "$VERSION"
```

Write `docs/releases/$VERSION.md`, open a pull request into `main`, merge it,
then press the release button. Two things about that pull request:

- **The branch has to be a work branch.** `check-branch-flow.sh` accepts only
  `feat/`, `fix/`, `docs/`, `chore/`, `refactor/` and `test/` into `main`.
  Releases use `chore/release-<version>`.
- **The title has to carry `[no-plan: <reason>]`.** See below.

## A pull request that changes code needs `[no-plan: <reason>]`

The provenance gate — `check-provenance.sh`, run by `branch-flow.yml` — demands
that a pull request changing code add an archived plan under
`scv/archive/<slug>/PLAN.md`. A version bump is code by that definition: only
`scv/**`, `*.md`, `.gitignore`, `.gitattributes` and `LICENSE` are exempt, so
`docs/releases/$VERSION.md` passes but `VERSION` and the two
`.claude-plugin/*.json` files do not. And this repository has no `scv/`
workspace to hold a plan — the plan a wrapper release ships lives in scv-core.

So declare it in the title — one line, wrapped here to fit:

```text
chore: release 0.28.1 — <what it ships>
  [no-plan: wrapper release chore; the plan is archived in scv-core]
```

The bracket has to hold text. An empty `[no-plan]` is refused on purpose — the
reason is the entire point of the marker.

The sync's own pull request needs no marker: the bot's `chore/core-*` branch is
exempt. No target branch is exempt — a pull request into `main` is checked like
any other.

## Why not by hand

Versions used to live in a handful of files and get edited one at a time. A
release that updated only some of them shipped a plugin whose manifest disagreed
with its own `VERSION`. `set-wrapper-version.sh` removes that class of mistake —
and it fails loudly rather than skipping a file it cannot find.

A tag made by hand skips the one decision the scripts make every time: a
version that already has a tag is never released twice.

## A change to the release workflows themselves

`workflow_dispatch`, `schedule` and `repository_dispatch` always execute the
copy of the workflow file on the default branch. A pull request that edits
`core-sync.yml` or `release.yml` therefore takes effect only after it is merged
into `main` — the run that merges it still uses the old file.

## How the sync run waits

It waits on GitHub's own `mergeStateStatus`, not on a count of checks.
Counting was wrong: `Contract (${{ matrix.os }})` is a matrix job, and when a
path filter skips it, it is reported under that unexpanded name before the real
jobs exist. The count reached one immediately, the wait ended, and the merge was
rejected because the required checks had not started — two hand-merges in the
0.26.0 release. Three facts now have to hold at once: nothing failed, nothing is
still running, and GitHub no longer calls the pull request `BLOCKED`. Requiring
`CLEAN` alone would deadlock on that same placeholder, which holds the rollup at
`UNSTABLE` forever. The wait lives in Core (`pr-await-merge.sh`) and is replayed
there against recorded pull-request states.
