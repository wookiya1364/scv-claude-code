# Branch flow

The only permanent branch is **`main`**. It is protected (PR required, no
direct push / no deletion / no force-push) via a GitHub ruleset
(`protect-permanent-branches`) plus the `branch-flow` workflow.

## Allowed merges (enforced by `scripts/check-branch-flow.sh`)

| Target | Allowed sources |
|---|---|
| `main` | `feat/*` · `fix/*` · `docs/*` · `chore/*` · `refactor/*` · `test/*` |

`branch-flow` also runs two vendored gates on a PR into `main`. A PR that
changes code must add the plan it came from at `scv/archive/<slug>/PLAN.md`
(`check-provenance.sh`) — this repo has no `scv/` workspace, so in practice the
title declares `[no-plan: <reason>]` and names where the plan lives. A PR that
rewrites `vendor/scv-core/` must declare `[manual-vendor: <reason>]`
(`check-vendor-provenance.sh`). An empty marker with no reason is refused by
both. Both exempt the sync bot's `chore/core-*`; prose-only diffs are exempt
from provenance. No target branch is exempt.

## Flow

1. Branch off `main` (e.g. `feat/<slug>`), open a PR **→ `main`**.
2. Merge it. Merging releases nothing.

## Release

A wrapper release goes out through one of two doors — see
[Releasing](../docs/RELEASING.md):

- **The Core sync.** The release-dispatched, scheduled, or manual `core-sync`
  workflow opens `chore/core-v<version>` **→ `main`** after verifying the
  release checksum and running the wrapper regression suite. That pull request
  also carries the wrapper version and the release notes. When its checks pass,
  the same run merges it, tags `main` and publishes the release. It never
  pushes a Core update directly to `main`.
- **The release button.** `gh workflow run release.yml` reads `VERSION` on
  `main` and releases it only when that version has no tag yet.

No other merge into `main` releases anything, and no release starts on push.

Merged head branches are auto-deleted (repo setting `delete_branch_on_merge`).
`/gclean` cleans up the corresponding **local** branches whose remote was deleted.

> This file is the branch-strategy reference. `scripts/check-branch-flow.sh`
> and `gclean` point here.
