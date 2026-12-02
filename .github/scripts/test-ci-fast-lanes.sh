#!/usr/bin/env bash
# Lock the fast/slow CI lane boundary without adding a YAML dependency.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"

python3 - "$REPO_ROOT" <<'PY'
import re
import sys
from pathlib import Path

root = Path(sys.argv[1])
workflow_dir = root / ".github/workflows"
workflows = {
    path.name: path.read_text()
    for path in sorted(workflow_dir.glob("*.yml"))
}
contract = workflows["core-contract.yml"]
core_sync = workflows["core-sync.yml"]
model = workflows["test-model-policy.yml"]
branch_flow = workflows["branch-flow.yml"]
release = workflows.get("release.yml", "")


def triggers(text: str) -> list:
    """Top-level event names under `on:` — the two-space-indented keys of that block."""
    block = re.search(r"(?ms)^on:\n(.*?)(?=^\S)", text)
    return re.findall(r"(?m)^  ([a-z_]+):", block.group(1)) if block else []


def step(text: str, name: str) -> str:
    """The text of one workflow step, from its `- name:` line to the next step."""
    found = re.search(
        r"(?ms)^      - name: " + re.escape(name) + r"\n(.*?)(?=^      - |\Z)", text
    )
    return found.group(0) if found else ""


def in_order(text: str, *names: str) -> bool:
    """True when every `name:` line exists and they appear in this order."""
    places = [text.find(f"name: {name}\n") for name in names]
    return -1 not in places and places == sorted(places)


RESULTS = {"PASS": 0, "FAIL": 0}


def require(condition: bool, message: str) -> None:
    # Every rule is reported, then the count decides the exit: one stale rule must not
    # hide the state of the others.
    verdict = "PASS" if condition else "FAIL"
    RESULTS[verdict] += 1
    print(f"{verdict}: {message}")


require(
    re.search(r"(?m)^  push:\n    branches: \[main\]", contract) is not None
    and re.search(r"(?m)^  pull_request:\n    branches: \[main\]", contract) is not None
    and "workflow_dispatch:" not in contract,
    "Core contract runs on pull requests into main and on pushes to main (main run record)",
)
# T8 — main is the only permanent branch. The old branch names must not survive anywhere
# in the workflows, comments included: a leftover `develop` in a trigger or a condition
# silently switches a check off.
leftover = [
    f"{name}:{number}"
    for name, text in workflows.items()
    for number, line in enumerate(text.splitlines(), 1)
    if re.search(r"\b(develop|stage)\b", line)
]
require(not leftover, f"no workflow names the develop or stage branch ({', '.join(leftover) or 'none'})")
require(
    "promote.yml" not in workflows and "channel-sync.yml" not in workflows,
    "the promotion chain and the channel build are gone",
)
require(
    "group: core-contract-${{ github.event.pull_request.number || github.ref }}"
    in contract
    and "cancel-in-progress: true" in contract,
    "stale Core contract runs are cancelled",
)
require(
    "name: Contract (${{ matrix.os }})" in contract
    and "os: [ubuntu-latest, macos-latest]" in contract
    and "timeout-minutes: ${{ matrix.os == 'macos-latest' && 10 || 6 }}" in contract,
    "PR smoke retains Ubuntu and macOS portability checks (macOS ten minutes, Ubuntu six)",
)
require(
    "- '.github/scripts/**'" in contract
    and "- '.github/workflows/**'" in contract,
    "CI implementation and policy changes trigger the contract workflow",
)
require(
    "name: Cross-platform smoke" in contract
    and "bash tests/test-core-contract.sh" in contract
    and "bash tests/run-dry.sh" in contract,
    "PR smoke covers cross-host state and shared regression",
)
require(
    "name: Detect updater changes" in contract
    and ".github/scripts/test-sync-core-smoke.sh)" in contract
    and contract.count("github.base_ref == 'main'") == 2,
    "fast updater smoke is path-gated on pull requests into main",
)
require(
    contract.count(
        "run: bash .github/scripts/test-sync-core-smoke.sh"
    )
    == 1,
    "automatic CI uses one representative atomic updater smoke",
)
# The cap exists so automatic CI gives fast feedback AND so no job can hang
# forever. core-sync.yml is not CI: it waits for the Core release files and then
# for its own pull request's checks, so a short cap would guarantee failure. It
# stays out of this rule and is capped separately below.
#
# Six minutes, not two. The cap was two until 2026-08-24, when it started
# failing the macOS lane on jobs whose suite had already reported PASS 981 /
# FAIL 0 — the job was killed after the work finished. Measured at the time:
#
#   ubuntu-latest   42s   49s   53s      (35-44% of a two-minute budget)
#   macos-latest    82s   98s  106s      (68-88%)  — and 121s, 135s when killed
#
# macOS runners are consistently ~2x Ubuntu here, so a two-minute cap left the
# slower lane with no headroom at all: any growth in the vendored core's suite
# tipped it over, and the failure looked like a real regression instead of a
# clock. Six is ~3x the observed macOS median, which absorbs normal growth while
# still bounding a genuinely hung job. Raise it again if the median moves, but
# keep every automatic job bounded — that is the part that matters.
AUTOMATIC_CI = {
    name: text for name, text in workflows.items() if name != "core-sync.yml"
}
require(
    all(
        text.count("\n    runs-on:")
        == len(re.findall(r"\n    timeout-minutes: 6\n", text))
        + text.count("\n    timeout-minutes: ${{ matrix.os == 'macos-latest' && 10 || 6 }}")
        for text in AUTOMATIC_CI.values()
    ),
    "every job outside the Core sync has a hard six-minute execution limit (the macOS contract lane: ten)",
)
require(
    core_sync.count("\n    runs-on:") == 1
    and core_sync.count("\n    timeout-minutes: 120\n") == 1,
    "the Core sync is still bounded (120 minutes: the release files, then one PR wait of up to 30)",
)

# T10 — the Core sync reads main and proposes into main.
require(
    re.search(r"(?m)^          ref: main$", core_sync) is not None
    and "--base main" in core_sync
    and len(re.findall(r"--base (\S+)", core_sync))
    == core_sync.count("--base main"),
    "Core sync checks out main and every pull request it opens or looks up is based on main",
)
require(
    triggers(core_sync) == ["schedule", "repository_dispatch", "workflow_dispatch"]
    and "types: [scv-core-released]" in core_sync,
    "Core sync starts on the daily schedule, on Core's release notice, or by hand — never on push",
)

# T11 — the same pull request carries the wrapper version and the release notes.
prepare = step(core_sync, "Set the wrapper version and release notes")
commit = step(core_sync, "Commit and push update branch")
require(
    "bash .github/scripts/prepare-wrapper-release.sh" in prepare
    and "gh release view" in prepare
    and "--repo wookiya1364/scv-core" in prepare
    and in_order(
        core_sync,
        "Sync immutable release",
        "Set the wrapper version and release notes",
        "Validate before proposing",
        "Commit and push update branch",
    ),
    "Core sync sets the wrapper version and writes the notes after the sync and before validation",
)
require(
    all(
        path in commit
        for path in (
            "VERSION",
            ".claude-plugin/plugin.json",
            ".claude-plugin/marketplace.json",
            "docs/releases/",
        )
    ),
    "the sync commit carries VERSION, both plugin manifests and the release notes",
)

# T12 — a wrapper release has exactly two doors: the Core sync run's own pull request,
# and the manual release button. Nothing releases on a push to main.
PUBLISH = "bash .github/scripts/publish-wrapper-release.sh"
publishers = sorted(name for name, text in workflows.items() if PUBLISH in text)
require(
    publishers == ["core-sync.yml", "release.yml"],
    f"only the Core sync and the release button publish a release ({', '.join(publishers) or 'none'})",
)
raw = sorted(
    name
    for name, text in workflows.items()
    if re.search(r"gh release create|git tag -a|git push origin \"?\$\{?[Tt][Aa][Gg]", text)
)
require(not raw, f"no workflow tags or publishes on its own, outside the one script ({', '.join(raw) or 'none'})")
require(
    all("push" not in triggers(workflows[name]) for name in publishers),
    "no workflow that can publish a release starts on push",
)
require(
    triggers(release) == ["workflow_dispatch"]
    and sum(1 for name in publishers if triggers(workflows[name]) == ["workflow_dispatch"]) == 1,
    "exactly one release workflow is manual only — the release button",
)
require(
    "refs/heads/main" in release and release.count(PUBLISH) == 1,
    "the release button releases from main only",
)
land = step(core_sync, "Wait for the checks and merge")
publish = step(core_sync, "Tag and publish the wrapper release")
require(
    "id: land" in land
    and "pr-await-merge.sh" in land
    and "vendor/scv-core/core/scripts/pr-await-merge.sh" in land
    and "steps.pin.outputs.changed == 'yes'" in land
    and "steps.branch.outputs.land == 'yes'" in land,
    "the sync run waits for its own pull request's checks and merges it",
)
require(
    core_sync.count(PUBLISH) == 1
    and PUBLISH in publish
    and "steps.land.outputs.merged == 'yes'" in publish
    and in_order(
        core_sync,
        "Commit and push update branch",
        "Wait for the checks and merge",
        "Tag and publish the wrapper release",
    ),
    "the sync run publishes only after its own pull request was merged by that same run",
)
require(
    "continue-on-error" not in core_sync
    and "|| true" not in land
    and "|| true" not in publish
    and "always()" not in core_sync
    and "failure()" not in core_sync,
    "a failed check ends the sync run failed — no step swallows it",
)
require(
    "test-sync-core-atomicity.sh"
    not in "\n".join(workflows.values()),
    "the complete adversarial atomicity suite never runs in GitHub Actions",
)
require(
    "bash tests/test-core-contract.sh" in core_sync
    and "bash tests/run-dry.sh" in core_sync
    and "bash tests/test-state-adapter.sh" not in core_sync,
    "Core update proposal reuses the contract without duplicate state tests",
)
require(
    re.search(r"(?m)^  push:\n    branches: \[main\]", model) is not None
    and "group: model-policy-${{ github.event.pull_request.number || github.ref }}"
    in model,
    "model-policy runs on PRs and pushes to main without duplicate concurrent runs",
)
require(
    re.search(r"(?m)^  pull_request:\n    branches: \[main\]", branch_flow) is not None,
    "branch-flow guards pull requests into main",
)
require(
    "group: branch-flow-${{ github.event.pull_request.number || github.ref }}"
    in branch_flow
    and "cancel-in-progress: true" in branch_flow,
    "stale branch-flow checks are cancelled",
)
print(f"PASS={RESULTS['PASS']} FAIL={RESULTS['FAIL']}")
raise SystemExit(1 if RESULTS["FAIL"] else 0)
PY
