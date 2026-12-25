#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

[[ -f core.lock ]] || fail "root core.lock is absent"
[[ -d vendor/scv-core/core ]] || fail "vendored core payload is absent"
[[ -f adapter/claude-code.env ]] || fail "Claude host profile is absent"
[[ -x adapter/scripts/state-index.sh ]] || fail "state-index adapter is absent"
grep -qxF \
  'CORE_STATE_INDEX="$WRAPPER_ROOT/vendor/scv-core/core/scripts/state-index.sh"' \
  adapter/scripts/state-index.sh ||
  fail "state-index adapter does not select the vendored Core resolver"
grep -qxF 'exec "$CORE_STATE_INDEX" "$@"' adapter/scripts/state-index.sh ||
  fail "state-index adapter does not preserve argv during delegation"
if grep -qF '<!-- SCV:HOST-POINTER target=SCV.md -->' \
  adapter/scripts/state-index.sh; then
  fail "state-index adapter duplicates the Core pointer resolver"
fi

./scripts/verify-core.sh

grep -qx 'SCV_ACTION_TEMPLATE=/scv:{action}' adapter/claude-code.env ||
  fail "Claude action template is not /scv:{action}"
grep -qx 'SCV_ARGUMENT_STYLE=template-string' adapter/claude-code.env ||
  fail "Claude argument materialization is not template-string"
grep -qx 'SCV_STATE_INDEX=SCV.md' adapter/claude-code.env ||
  fail "shared state index is not SCV.md"
grep -qx 'SCV_LEGACY_STATE_INDEXES=CLAUDE.md|CODEX.md' adapter/claude-code.env ||
  fail "cross-host legacy state fallback is missing"
grep -qx 'SCV_ROOT_ENV=CLAUDE_PLUGIN_ROOT' adapter/claude-code.env ||
  fail "Claude plugin root contract is missing"
# Core 0.65.0+: the session id the model's shell commands carry, peer messages as automatic input, and the
# choice-answer signal (PostToolUse on the choice tool runs the core template on-choice-answer.sh).
grep -qx 'SCV_SESSION_ENV=CLAUDE_CODE_SESSION_ID' adapter/claude-code.env ||
  fail "Claude session id variable (SCV_SESSION_ENV) is missing"
grep -qx 'SCV_AUTO_PROMPT_TAGS=task-notification teammate-message side-sessions-event ci-monitor-event scv-dashboard' adapter/claude-code.env ||
  fail "automatic input tags must include teammate-message, side-sessions-event and ci-monitor-event"
grep -qx 'SCV_AUTO_PROMPT_TAGS=task-notification teammate-message side-sessions-event ci-monitor-event scv-dashboard' host-profile.env ||
  fail "materialized host-profile.env must carry the same automatic input tags"
# The desktop app opens a turn with a bare <side-sessions-event> or <ci-monitor-event> block. Read as a human turn, the
# stop hook blocked it (help first · register · finish report) and the model wrote its answer a second time (2026-11-06).
auto_tags="$(sed -n 's/^SCV_AUTO_PROMPT_TAGS=//p' adapter/claude-code.env)"
auto_kind() { bash -c 'source vendor/scv-core/core/scripts/lib/model-prompting.sh && scv_mp_prompt_kind "$1" "$2"' _ "$1" "$auto_tags"; }
[[ "$(auto_kind '<side-sessions-event>None of the sessions you started is working now.</side-sessions-event>')" == auto ]] ||
  fail "a bare side-sessions-event turn must be automatic"
[[ "$(auto_kind '<ci-monitor-event>PR checks failed</ci-monitor-event>')" == auto ]] ||
  fail "a bare ci-monitor-event turn must be automatic"
[[ "$(auto_kind 'fix it <side-sessions-event>x</side-sessions-event>')" == human ]] ||
  fail "a human line next to an app event must stay a human turn"
# The SCV dashboard mod sends one tagged line right after its clear, so the model shows the task list again. Read as a
# human turn it would ask for help first and a registered request, and the list would come up seconds later (2026-11-27).
[[ "$(auto_kind $'<scv-dashboard>\n비우기 전 할 일 목록을 다시 띄우세요\n</scv-dashboard>')" == auto ]] ||
  fail "a bare scv-dashboard turn must be automatic"
[[ "$(auto_kind $'고쳐 줘 <scv-dashboard>x</scv-dashboard>')" == human ]] ||
  fail "a human line next to a dashboard block must stay a human turn"
grep -qx 'SCV_AUTO_PROMPT_PREFIX=Another Claude session sent a message:' adapter/claude-code.env ||
  fail "peer message prefix (SCV_AUTO_PROMPT_PREFIX) is missing"
grep -qx 'SCV_AUTO_PROMPT_SUFFIX=This came from another Claude session' adapter/claude-code.env ||
  fail "peer message note start (SCV_AUTO_PROMPT_SUFFIX) is missing"
python3 - <<'PY' || fail "hooks.json: PostToolUse on the choice tool must run on-choice-answer.sh"
import json
h = json.load(open("hooks/hooks.json"))["hooks"]
tool = next(l.split("=", 1)[1].strip() for l in open("adapter/claude-code.env") if l.startswith("SCV_CHOICE_TOOL="))
cmds = [x.get("command", "") for e in h.get("PostToolUse", []) if e.get("matcher") == tool for x in e.get("hooks", [])]
assert any("on-choice-answer.sh" in c and "SCV_CORE_ROOT=" in c and "CLAUDE_PLUGIN_ROOT" in c for c in cmds), cmds
PY
# The guard's three checks before a tool (gate-bash, gate-write, gate-any) refuse what must not happen — an agent's
# push, merge or delete; plan and code files written around the actions. A hook the app cuts off at its time limit
# refuses nothing — the tool runs — and on a busy machine these checks take longer than 5 seconds.
python3 - <<'PY' || fail "hooks.json: the guard's three checks before a tool (gate-bash, gate-write, gate-any) must each have a 30-second limit"
import json, re
h = json.load(open("hooks/hooks.json"))["hooks"]
cmds = [(re.search(r"SCV_GUARD_MODE=(gate-\w+)", x.get("command", "")), x.get("timeout")) for e in h.get("PreToolUse", []) for x in e.get("hooks", [])]
limits = sorted((m.group(1), t) for m, t in cmds if m)
assert limits == [("gate-any", 30), ("gate-bash", 30), ("gate-write", 30)], limits
PY
# Core 0.80.0+: help first — a PreToolUse entry with no matcher runs the guard in gate-any mode.
python3 - <<'PY' || fail "hooks.json: PreToolUse with no matcher must run guard.sh gate-any with SCV_HELP_FIRST_ALLOW"
import json
h = json.load(open("hooks/hooks.json"))["hooks"]
cmds = [x.get("command", "") for e in h.get("PreToolUse", []) if "matcher" not in e for x in e.get("hooks", [])]
assert any("SCV_GUARD_MODE=gate-any" in c and "SCV_HELP_FIRST_ALLOW=" in c and "guard.sh" in c for c in cmds), cmds
PY
# Core 0.102.0+: Rule S — the gate-any entry names the app's wrap-up tool and its question field.
python3 - <<'PY' || fail "hooks.json: the gate-any entry must set SCV_SUMMARY_ASK to the wrap-up tool and its question field"
import json
h = json.load(open("hooks/hooks.json"))["hooks"]
cmds = [x.get("command", "") for e in h.get("PreToolUse", []) if "matcher" not in e for x in e.get("hooks", [])]
assert any("SCV_GUARD_MODE=gate-any" in c and 'SCV_SUMMARY_ASK="mcp__ccd_turn__wrap_up=ask"' in c for c in cmds), cmds
PY
# Core 0.104.0+: Rule W — a foreground wait of 60 s or more is refused before it runs. The gate-any entry has
# no matcher, so the app's terminal-read tool and Bash both reach the guard, and it names no wait or
# background field: the guard's defaults are Claude Code's own (wait_for_output_ms, run_in_background).
python3 - <<'PY' || fail "hooks.json: the gate-any entry must let Rule W see wait_for_output_ms and run_in_background (guard defaults, not renamed, not switched off)"
import json, re
h = json.load(open("hooks/hooks.json"))["hooks"]
cmds = [x.get("command", "") for e in h.get("PreToolUse", []) if "matcher" not in e for x in e.get("hooks", [])]
cmds = [c for c in cmds if "SCV_GUARD_MODE=gate-any" in c]
assert cmds, "no gate-any entry without a matcher"
for c in cmds:
    # The relay (scripts/relay.sh hook) turns a value that starts with @/ into a path under the version it picked.
    assert c.startswith('sh "${CLAUDE_PLUGIN_ROOT}/scripts/relay.sh" hook '), c
    assert 'SCV_GUARD_SCRIPTS="@/vendor/scv-core/core/scripts"' in c, c
    assert "SCV_BACKGROUND_FIRST=" not in c, c
    for key, want in (("SCV_WAIT_FIELD", "wait_for_output_ms"), ("SCV_BACKGROUND_FIELD", "run_in_background")):
        m = re.search(key + r'="?([^" ]*)', c)
        assert m is None or m.group(1) == want, (key, c)
guard = open("vendor/scv-core/core/template/hooks/guard.sh", encoding="utf-8").read()
assert "${SCV_WAIT_FIELD:-wait_for_output_ms}" in guard and "${SCV_BACKGROUND_FIELD:-run_in_background}" in guard, "guard defaults changed"
PY
[[ -f vendor/scv-core/core/scripts/lib/wait-gate.sh ]] || fail "Rule W: vendored lib/wait-gate.sh is absent"
wait_kind() { bash -c 'source vendor/scv-core/core/scripts/lib/wait-gate.sh && scv_wait_kind "$1" "$2" "$3"' _ "$1" "$2" "$3"; }
[[ "$(wait_kind 200000 '' '')" == wait ]] || fail "Rule W: a 200-second wait value must count as a foreground wait"
[[ "$(wait_kind 5000 '' '')" == none ]] || fail "Rule W: a 5-second wait value must pass"
[[ "$(wait_kind '' '' 'sleep 120 && tail log')" == sleep ]] || fail "Rule W: a foreground sleep must count as a foreground wait"
[[ "$(wait_kind '' true 'sleep 120 && tail log')" == none ]] || fail "Rule W: a command sent to the background must pass"
# Core 0.79.0+: language correction after every tool (PostToolUse with no matcher runs on-lang-check.sh).
python3 - <<'PY' || fail "hooks.json: PostToolUse with no matcher must run on-lang-check.sh"
import json
h = json.load(open("hooks/hooks.json"))["hooks"]
cmds = [x.get("command", "") for e in h.get("PostToolUse", []) if "matcher" not in e for x in e.get("hooks", [])]
assert any("on-lang-check.sh" in c and "SCV_CORE_ROOT=" in c and "CLAUDE_PLUGIN_ROOT" in c for c in cmds), cmds
PY
# Core 0.130.0+: a word the lead session sends on to its agent is written into the lead ledger (SendMessage, after it ran).
python3 - <<'PY' || fail "hooks.json: PostToolUse on SendMessage must run on-agent-message.sh, and Core must carry that hook"
import json, os
h = json.load(open("hooks/hooks.json"))["hooks"]
hook = "vendor/scv-core/core/template/hooks/on-agent-message.sh"
cmds = [x.get("command", "") for e in h.get("PostToolUse", []) if e.get("matcher") == "SendMessage" for x in e.get("hooks", [])]
assert len(cmds) == 1 and "SCV_CORE_ROOT=" in cmds[0] and cmds[0].endswith("-- " + hook), cmds
assert os.path.isfile(hook), hook
PY
wrapper_version=$(tr -d '[:space:]' < VERSION)
[[ "$(python3 -c 'import json; print(json.load(open(".claude-plugin/plugin.json"))["version"])')" == "$wrapper_version" ]] ||
  fail "Claude plugin manifest version does not match wrapper VERSION"
[[ "$(python3 -c 'import json; print(next(item["version"] for item in json.load(open(".claude-plugin/marketplace.json"))["plugins"] if item["name"] == "scv"))')" == "$wrapper_version" ]] ||
  fail "Claude marketplace version does not match wrapper VERSION"
[[ "$(python3 -c 'import json; print(json.load(open("core.lock"))["source_manifest_sha256"])')" =~ ^[0-9a-f]{64}$ ]] ||
  fail "source manifest digest is absent from core.lock"
[[ ! -e template/scv/CLAUDE.md && ! -e template/scv/CODEX.md ]] ||
  fail "new hydrate template contains a host-specific state pointer"
[[ ! -e template/loop-runner.md ]] ||
  fail "adapter integration template leaked into project hydrate payload"
if grep -RInE '/scv:|\$scv:|Claude Code|Codex' template; then
  fail "host-specific syntax leaked into the shared hydrate template"
fi

[[ ! -e commands ]] || fail "legacy commands/ still present — skills/<action>/SKILL.md is the only layout (core 0.47.0+)"
for action in \
  ask-mode catalog-source codegen deck gear handoff help install install-deps mods mods-install mods-remove promote \
  regression report routine set-models status sync update words work workspace; do
  [[ -f "skills/$action/SKILL.md" ]] || fail "missing skills/$action/SKILL.md"
  grep -q "^name: $action\$" "skills/$action/SKILL.md" || fail "skills/$action/SKILL.md lacks name: $action (without it the skill is named after the install directory)"
  # The shipped default is the session model: a committed command file must NOT
  # carry a model: line. One would switch the user's session model every time the
  # command runs — and help runs every turn. A mapping is opt-in via /scv:set-models,
  # which edits the installed copy, never the repository.
  if grep -q "^model: " "skills/$action/SKILL.md"; then
    fail "skills/$action/SKILL.md carries a model: line — the shipped default is the session model"
  fi
done

# The dev · stage channels are gone (the release goes straight from main). No skill, engine or
# channel build may come back by accident — an adapter list that still names one would keep it
# alive through the next Core sync.
[[ "$(find skills -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d '[:space:]')" == 23 ]] ||
  fail "skills/ must hold exactly the 23 actions of the pinned Core catalog"
for gone in skills/channel scripts/channel.sh scripts/lib/channel.sh tests/test-channel-engine.sh \
  .github/workflows/channel-sync.yml .github/workflows/promote.yml; do
  [[ ! -e "$gone" ]] || fail "$gone is still present — the channel feature and the promotion chain were removed"
done
if grep -nE '^(channel|channel\.sh|test-channel-engine\.sh)$' scripts/project-core.sh; then
  fail "scripts/project-core.sh still lists a channel file as adapter-owned"
fi
if grep -nE '\bchannel\b' scripts/apply-model-policy.sh; then
  fail "scripts/apply-model-policy.sh still lists the channel command"
fi

# The background investigator (core 0.46.0+, SCV_DELEGATE_EFFORT). It is the
# only agent this plugin ships. It must run in the background, inherit the
# session model, and carry NO effort: line — the session's effort dial belongs
# to the user (same principle as the model: line above). Edit tools are denied
# outright; the rule that its only write is the report under scv/raw/ lives in
# the definition body (Bash and Write stay, the report needs them).
[[ -f agents/scv-investigator.md ]] || fail "agents/scv-investigator.md is absent"
_inv_fm="$(awk 'NR==1 && $0=="---"{f=1; next} f && $0=="---"{exit} f' agents/scv-investigator.md)"
grep -qE '^name:[[:space:]]*scv-investigator[[:space:]]*$' <<<"$_inv_fm" || fail "investigator agent is not named scv-investigator"
grep -qE '^background:[[:space:]]*true' <<<"$_inv_fm" || fail "investigator agent is not background: true"
grep -qE '^model:[[:space:]]*inherit' <<<"$_inv_fm" || fail "investigator agent does not inherit the session model"
if grep -qE '^effort:' <<<"$_inv_fm"; then
  fail "agents/scv-investigator.md carries an effort: line — the session effort belongs to the user"
fi
if grep -qE '^tools:.*\bEdit\b' <<<"$_inv_fm"; then
  fail "investigator agent has the Edit tool — it must not modify the repository"
fi
grep -qE '^disallowedTools:.*\bEdit\b' <<<"$_inv_fm" || fail "investigator agent does not deny the Edit tool"
grep -q 'scv/raw/' agents/scv-investigator.md || fail "investigator agent does not write its report under scv/raw/"

# The frontmatter must actually parse, and every command must say *when* to
# reach for it. A description that only states what the command does gives the
# model no reason to run it when the user asks in plain language — it writes the
# output itself instead, which is the failure this contract exists to prevent.
# Parsing is checked here because a stray quote inside the description silently
# breaks discovery: the file still looks right to grep.
python3 - <<'PYCHECK' || fail 'command frontmatter is unparseable or lacks an invocation trigger'
import sys
from pathlib import Path

try:
    import yaml
except ImportError:
    print("SKIP: PyYAML unavailable; frontmatter parse check skipped")
    sys.exit(0)

failures = []
for path in sorted(Path("skills").glob("*/SKILL.md")):
    text = path.read_text()
    parts = text.split("---")
    if len(parts) < 3:
        failures.append(f"{path}: no frontmatter block")
        continue
    try:
        data = yaml.safe_load(parts[1])
    except yaml.YAMLError as exc:
        first = str(exc).splitlines()[0]
        failures.append(f"{path}: frontmatter does not parse ({first})")
        continue
    description = (data or {}).get("description", "")
    if "Use when" not in description:
        failures.append(f"{path}: description never says when to use the command")

for line in failures:
    print(f"FAIL: {line}")
sys.exit(1 if failures else 0)
PYCHECK
echo "PASS: skill frontmatter parses and states when to invoke"

python3 - <<'PY' || fail '$ARGUMENTS leaked into a pre-model shell block'
from pathlib import Path

failures = []
for path in sorted(list(Path("skills").glob("*/SKILL.md")) + list(Path("protocols").glob("*.md"))):
    in_pre_model_shell = False
    for line_number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        stripped = line.strip()
        if not in_pre_model_shell and stripped.startswith("```!"):
            in_pre_model_shell = True
            continue
        if in_pre_model_shell and stripped == "```":
            in_pre_model_shell = False
            continue
        if in_pre_model_shell and "$ARGUMENTS" in line:
            failures.append(f"{path}:{line_number}")
if failures:
    raise SystemExit(
    "unsafe raw argument substitution in pre-model shell block: "
    + ", ".join(failures)
    )
PY

grep -q 'scripts/update.sh" apply' skills/update/SKILL.md ||
  fail "Claude update action was not kept adapter-owned"
grep -q 'SCV_MODEL_POLICY' scripts/apply-model-policy.sh ||
  fail "Claude model-policy adapter is missing"

if grep -RInE \
  --exclude='test-core-contract.sh' \
  --exclude-dir=vendor \
  '\$scv:|allow_implicit_invocation|\.codex-plugin|CODEX_PLUGIN_ROOT' \
  adapter skills .claude-plugin scripts README.md README.ko.md README.ja.md; then
  fail "Codex-only syntax leaked into the Claude adapter"
fi

# The version helper has to actually run. It once kept a rewrite of a README line
# that no longer exists, so every release ended non-zero after the three version
# files had already been written — a half-applied release that only a human
# reading the terminal would catch. Re-applying the version the repo already
# carries proves the helper exits clean and changes nothing.
version_probe="$(mktemp -d)"
mkdir -p "$version_probe/.claude-plugin" "$version_probe/scripts"
cp VERSION "$version_probe/VERSION"
cp .claude-plugin/plugin.json .claude-plugin/marketplace.json "$version_probe/.claude-plugin/"
cp scripts/set-wrapper-version.sh "$version_probe/scripts/"
bash "$version_probe/scripts/set-wrapper-version.sh" "$wrapper_version" >/dev/null ||
  fail "scripts/set-wrapper-version.sh exits non-zero — a release would end half-applied"
for version_file in VERSION .claude-plugin/plugin.json .claude-plugin/marketplace.json; do
  cmp -s "$version_file" "$version_probe/$version_file" ||
    fail "scripts/set-wrapper-version.sh changed $version_file when re-applying the current version"
done
rm -rf "$version_probe"

# A projected script reads Core files beside scripts/ ("$CORE_DIR/<folder>/..."), so a
# folder it reads there has to be projected as well. The pure-function catalog check
# read contracts/purity.md from the plugin root, found nothing there, and stopped every
# plan archive of a project in catalog-source mode (0.107.0 to 0.123.1). Run the
# archive's own command in a scratch repository: it must get past reading the contract
# (exit 2 is "could not read the kinds table"; 0 and 1 are real check results).
[[ -f contracts/purity.md ]] ||
  fail "contracts/ is not projected — scripts/pure-catalog.sh reads contracts/purity.md beside scripts/"
catalog_probe="$(mktemp -d)"
git -C "$catalog_probe" init -q
mkdir -p "$catalog_probe/scv"
catalog_status=0
catalog_output="$(cd "$catalog_probe" && bash "$REPO_ROOT/scripts/pure-catalog.sh" check --project 2>&1)" ||
  catalog_status=$?
rm -rf "$catalog_probe"
[[ "$catalog_status" -ne 2 && "$catalog_output" != *"No such file or directory"* ]] ||
  fail "scripts/pure-catalog.sh check --project cannot read its contract (exit $catalog_status): $catalog_output"

bash tests/test-state-adapter.sh

echo "PASS: Claude wrapper/core contract"
