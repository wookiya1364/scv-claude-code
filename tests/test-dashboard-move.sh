#!/usr/bin/env bash
# test-dashboard-move.sh — scv 를 깔면 대시보드도 함께 깔리고, 업데이트 때 옛 판(scv-mods 목록)은 지워져 하나만 남는다.
#
# 가짜 claude 로 본다 — 설치 상태("<id> <버전> <범위>" 줄)를 파일로 들고, 받은 plugin 명령을 기록하고 상태를 바꾼다.
# 실제 마켓 · 네트워크 · 설치본은 건드리지 않는다.
# Run: bash tests/test-dashboard-move.sh
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
D="$ROOT/scripts/dashboard-move.sh"; M="$ROOT/scripts/mods.sh"; RL="$ROOT/scripts/relay.sh"
PASS=0; FAIL=0
ok()   { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✖ FAIL: $1"; FAIL=$((FAIL + 1)); }
for f in "$D" "$M" "$RL"; do [[ -f "$f" ]] || { echo "✖ 없음: $f"; exit 1; }; done
command -v jq >/dev/null 2>&1 || { echo "jq 없음 — 이 검사는 jq 가 필요하다" >&2; exit 1; }
W="$(mktemp -d "${TMPDIR:-/tmp}/scv-dash-test.XXXXXX")"; trap 'rm -rf "$W"' EXIT
mkdir -p "$W/bin"

# 가짜 claude — $FC_DIR/inst ("<id> <버전> <범위>" 줄), $FC_DIR/listed (있으면 scv 목록에 대시보드 항목이 있음),
# $FC_DIR/failon (이 글로 시작하는 명령은 실패).
cat > "$W/bin/claude" <<'FC'
#!/usr/bin/env bash
[[ "$1" == plugin ]] || exit 9; shift
echo "$*" >> "$FC_DIR/calls"
if [[ -f "$FC_DIR/failon" ]] && [[ "$*" == "$(cat "$FC_DIR/failon")"* ]]; then echo "Error: boom" >&2; exit 1; fi
inst() { [[ -f "$FC_DIR/inst" ]] && cat "$FC_DIR/inst"; }
json() { inst | awk 'NF { printf "{\"id\":\"%s\",\"version\":\"%s\",\"scope\":\"%s\",\"enabled\":true,\"installPath\":\"/x/%s\"}\n", $1, $2, $3, $1 }' | jq -cs .; }
case "$*" in
  "marketplace list --json")
    mkdir -p "$FC_DIR/scvlist/.claude-plugin" "$FC_DIR/mods/.claude-plugin"
    if [[ -f "$FC_DIR/listed" ]]; then echo '{"name":"scv-claude-code","plugins":[{"name":"scv"},{"name":"scv-dashboard"}]}'
    else echo '{"name":"scv-claude-code","plugins":[{"name":"scv"}]}'; fi > "$FC_DIR/scvlist/.claude-plugin/marketplace.json"
    echo '{"name":"scv-mods","plugins":[{"name":"scv-dashboard"}]}' > "$FC_DIR/mods/.claude-plugin/marketplace.json"
    echo '[{"name":"scv-claude-code","installLocation":"'"$FC_DIR/scvlist"'"},{"name":"scv-mods","installLocation":"'"$FC_DIR/mods"'"}]' ;;
  "list --json") json ;;
  "list --json --available") jq -cn --argjson i "$(json)" '{installed: $i, available: [{name:"scv-dashboard",marketplaceName:"scv-mods"},{name:"other-mod",marketplaceName:"scv-mods"}]}' ;;
  "marketplace update "*) : ;;
  "install "*) s="${4:-user}"; echo "$2 0.34.0 $s" >> "$FC_DIR/inst" ;;
  "update "*) : ;;
  "uninstall "*) s="${4:-}"; inst | awk -v id="$2" -v s="$s" '!($1 == id && (s == "" || $3 == s))' > "$FC_DIR/inst.n"; mv "$FC_DIR/inst.n" "$FC_DIR/inst" ;;
  *) exit 8 ;;
esac
exit 0
FC
chmod +x "$W/bin/claude"

case_dir() { rm -rf "$W/fc"; mkdir -p "$W/fc"; : > "$W/fc/calls"; : > "$W/fc/inst"; touch "$W/fc/listed"; }
run()   { FC_DIR="$W/fc" SCV_CLAUDE_BIN="$W/bin/claude" SCV_LIVE_CONFIG_DIR="$W/cfg" bash "$D" "$@" 2>&1; }
runm()  { FC_DIR="$W/fc" SCV_CLAUDE_BIN="$W/bin/claude" SCV_LIVE_CONFIG_DIR="$W/cfg" bash "$M" "$@" 2>&1; }
calls() { grep -vE '^(marketplace list|list) --json|^marketplace update ' "$W/fc/calls"; }
ids()   { awk 'NF && $1 ~ /^scv-dashboard@/ { print $1 }' "$W/fc/inst" | sort | tr '\n' ' '; }

echo "── [T1] 목록 · manifest ──"
MJ="$ROOT/.claude-plugin/marketplace.json"; PJ="$ROOT/.claude-plugin/plugin.json"
e="$(jq -c '.plugins[] | select(.name == "scv-dashboard") | .source' "$MJ")"
[[ "$(jq -r '.source' <<<"$e")" == git-subdir && "$(jq -r '.path' <<<"$e")" == marketplace/mods/scv-dashboard ]] \
  && ok "scv 목록에 대시보드 항목(git-subdir → scv-mods)" || fail "대시보드 항목: $e"
v="$(jq -r '.plugins[] | select(.name == "scv-dashboard") | .version' "$MJ")"
[[ "$(jq -r '.ref' <<<"$e")" == "scv-dashboard--v$v" ]] && ok "고정 태그가 항목 버전과 같다 (scv-dashboard--v$v)" || fail "태그: $(jq -r '.ref' <<<"$e") / $v"
[[ "$(jq -c '.dependencies' "$PJ")" == '["scv-dashboard"]' ]] && ok "scv 가 대시보드를 의존으로 함께 깐다" || fail "dependencies: $(jq -c '.dependencies' "$PJ")"
[[ "$(jq '[.plugins[] | select(.name == "scv")] | length' "$MJ")" == 1 ]] && ok "scv 항목은 그대로 하나" || fail "scv 항목 수"

echo "── [T2] 옛 판만 있음 → 새 판을 깔고 옛 판을 지운다 ──"
case_dir; echo "scv-dashboard@scv-mods 0.34.0 user" > "$W/fc/inst"
sha12() { if command -v shasum >/dev/null 2>&1; then printf '%s' "$1" | shasum -a 256 | cut -c1-12; else printf '%s' "$1" | sha256sum | cut -c1-12; fi; }
mkdir -p "$W/cfg/plugins/store"; OLDS="$W/cfg/plugins/store/scv-dashboard_scv-mods-$(sha12 scv-dashboard@scv-mods).json"
NEWS="$W/cfg/plugins/store/scv-dashboard_scv-claude-code-$(sha12 scv-dashboard@scv-claude-code).json"
rm -f "$NEWS"; echo '{"gallery":[1,2]}' > "$OLDS"
O="$(run apply)"
[[ "$OLDS" == *-6a56056f78d1.json ]] && ok "옛 판의 값 파일 이름이 엔진의 이름과 같다(실측 6a56056f78d1)" || fail "옛 이름: $OLDS"
[[ "$(cat "$NEWS" 2>/dev/null)" == '{"gallery":[1,2]}' ]] && ok "옛 판이 모아 둔 값이 새 판의 자리로 복사된다" || fail "새 값 파일: $(ls "$W/cfg/plugins/store")"
[[ "$(calls | tr '\n' '|')" == "install scv-dashboard@scv-claude-code -s user|uninstall scv-dashboard@scv-mods -s user|" ]] \
  && ok "새 판 설치가 먼저, 옛 판 삭제가 뒤" || fail "순서: $(calls | tr '\n' '|')"
[[ "$(ids)" == "scv-dashboard@scv-claude-code " ]] && ok "남은 판은 scv 목록의 것 하나" || fail "남은 판: $(ids)"
grep -q '^DASHBOARD: moved$' <<<"$O" && ok "결과 줄: moved" || fail "결과: $O"

echo "── [T2b] 새 판만 있음 → 옮길 일 없음 ──"
case_dir; echo "scv-dashboard@scv-claude-code 0.34.0 user" > "$W/fc/inst"
O="$(run move)"
[[ -z "$(calls)" ]] && ok "move: 설치 · 삭제 명령 0개" || fail "move 명령: $(calls | tr '\n' '|')"
grep -q '^DASHBOARD: unchanged$' <<<"$O" && ok "결과 줄: unchanged" || fail "결과: $O"
O="$(run apply)"
[[ "$(calls | tr '\n' '|')" == "update scv-dashboard@scv-claude-code -s user|" ]] && ok "apply: 새 판만 올린다(삭제 없음)" || fail "apply 명령: $(calls | tr '\n' '|')"

echo "── [T2c] 새 판 설치가 실패하면 옛 판을 지우지 않는다 ──"
case_dir; echo "scv-dashboard@scv-mods 0.34.0 user" > "$W/fc/inst"; echo "install " > "$W/fc/failon"
O="$(run apply)"; rc=$?
[[ $rc -ne 0 ]] && ok "실패로 끝난다 (exit $rc)" || fail "exit 0"
grep -q '^uninstall ' <<<"$(calls)" && fail "옛 판을 지움" || ok "삭제 명령이 돌지 않았다"
[[ "$(ids)" == "scv-dashboard@scv-mods " ]] && ok "옛 판이 남아 대시보드 0개가 되지 않는다" || fail "남은 판: $(ids)"
grep -q '^DASHBOARD: failed install$' <<<"$O" && ok "결과 줄: failed install" || fail "결과: $O"

echo "── [T2d] 두 판이 모두 있음 → 옛 판만 지운다 ──"
case_dir; printf '%s\n' "scv-dashboard@scv-mods 0.34.0 user" "scv-dashboard@scv-claude-code 0.34.0 user" > "$W/fc/inst"
run apply >/dev/null
[[ "$(calls | tr '\n' '|')" == "uninstall scv-dashboard@scv-mods -s user|" ]] && ok "설치 없이 옛 판 삭제만" || fail "명령: $(calls | tr '\n' '|')"

echo "── [T2e] scv 목록에 대시보드가 없는 버전 · 대시보드가 없는 사람 ──"
case_dir; rm -f "$W/fc/listed"; echo "scv-dashboard@scv-mods 0.34.0 user" > "$W/fc/inst"
O="$(run apply)"
[[ -z "$(calls)" ]] && grep -q '^DASHBOARD: skipped not-listed$' <<<"$O" && ok "목록에 없으면 아무것도 하지 않는다" || fail "명령: $(calls | tr '\n' '|') / $O"
case_dir
O="$(run move)"
[[ -z "$(calls)" ]] && grep -q '^DASHBOARD: none$' <<<"$O" && ok "대시보드가 없으면 깔지 않는다(업데이트는 설치가 아님)" || fail "명령: $(calls | tr '\n' '|') / $O"

echo "── [T3] 순수 단계 ──"
( source "$D"
  [[ "$(dash_copies $'scv-dashboard@scv-mods 0.34.0 user\nscv@scv-claude-code 0.124.0 user\nx@y 1 user')" == "scv-mods user" ]] && echo P1 || echo F1
  [[ "$(dash_move_plan scv-claude-code scv-mods "scv-mods project")" == $'install scv-dashboard@scv-claude-code -s project\nuninstall scv-dashboard@scv-mods -s project' ]] && echo P2 || echo F2
  [[ "$(dash_move_plan scv-claude-code scv-mods $'scv-claude-code user\nscv-mods user')" == "uninstall scv-dashboard@scv-mods -s user" ]] && echo P3 || echo F3
  [[ "$(dash_move_plan scv-claude-code scv-mods "scv-claude-code user")" == "update scv-dashboard@scv-claude-code -s user" ]] && echo P4 || echo F4
  [[ -z "$(dash_move_plan scv-claude-code scv-mods "")" ]] && echo P5 || echo F5
  [[ "$(dash_install_plan scv-claude-code scv-mods "")" == "install scv-dashboard@scv-claude-code" ]] && echo P6 || echo F6
  [[ -z "$(dash_install_plan scv-claude-code scv-mods "scv-claude-code user")" ]] && echo P7 || echo F7
  [[ "$(dash_result $'install a\nuninstall b' '')" == "DASHBOARD: moved" && "$(dash_result '' '')" == "DASHBOARD: unchanged" ]] && echo P8 || echo F8
) > "$W/pure"
n="$(grep -c '^P' "$W/pure")"; [[ "$n" == 8 ]] && ok "순수 단계 8개 사례" || fail "순수 단계: $(tr '\n' ' ' < "$W/pure")"

echo "── [T5] 대시보드 릴리스 뒤 목록의 고정 태그 올리기 ──"
cp "$MJ" "$W/m.json"
FC_DIR="$W/fc" bash "$D" bump-ref "$W/m.json" 9.9.9
jq -e . "$W/m.json" >/dev/null 2>&1 && ok "결과가 올바른 JSON" || fail "JSON 깨짐"
[[ "$(jq -r '.plugins[] | select(.name == "scv-dashboard") | "\(.version) \(.source.ref)"' "$W/m.json")" == "9.9.9 scv-dashboard--v9.9.9" ]] \
  && ok "버전 · 태그 두 곳이 바뀐다" || fail "바뀐 값: $(jq -c '.plugins[1]' "$W/m.json")"
[[ "$(diff "$MJ" "$W/m.json" | grep -c '^>')" == 2 ]] && ok "바뀐 줄은 2줄뿐" || fail "바뀐 줄: $(diff "$MJ" "$W/m.json")"
[[ "$(jq -r '.plugins[] | select(.name == "scv") | .version' "$W/m.json")" == "$(jq -r '.plugins[] | select(.name == "scv") | .version' "$MJ")" ]] \
  && ok "scv 항목의 버전은 그대로" || fail "scv 버전이 바뀜"

echo "── [T6] 모드 명령(/scv:mods · -install · -remove)이 scv 목록의 대시보드를 본다 ──"
case_dir; echo "scv-dashboard@scv-claude-code 0.34.0 user" > "$W/fc/inst"
O="$(runm list)"
grep -q '^MOD: scv-dashboard installed 0.34.0$' <<<"$O" && ok "목록: scv 목록의 대시보드가 깐 것으로 보인다" || fail "목록: $O"
grep -q '^MOD: scv-dashboard available$' <<<"$O" && fail "깐 대시보드를 설치 가능으로 보임" || ok "설치 가능 목록에 대시보드가 다시 나오지 않는다"
grep -q '^MOD: other-mod available$' <<<"$O" && ok "다른 모드는 그대로 설치 가능" || fail "다른 모드: $O"
case_dir
O="$(runm install scv-dashboard)"
[[ "$(calls | grep -E '^(install|uninstall) ' | tr '\n' '|')" == "install scv-dashboard@scv-claude-code|" ]] && ok "설치: scv 목록에서 깐다" || fail "설치 명령: $(calls | tr '\n' '|')"
grep -q '^RESULT: scv-dashboard installed 0.34.0' <<<"$O" && ok "설치 결과 줄" || fail "설치 결과: $O"
case_dir; echo "scv-dashboard@scv-mods 0.34.0 user" > "$W/fc/inst"
runm >/dev/null
[[ "$(ids)" == "scv-dashboard@scv-claude-code " ]] && ok "/scv:mods: 옛 판을 옮겨 하나만 남긴다" || fail "/scv:mods 뒤: $(ids) / $(calls | tr '\n' '|')"
case_dir; echo "scv-dashboard@scv-claude-code 0.34.0 user" > "$W/fc/inst"
O="$(runm remove scv-dashboard)"
[[ -z "$(ids)" ]] && grep -q '^RESULT: scv-dashboard removed$' <<<"$O" && ok "지우기: scv 목록의 판을 지운다" || fail "지우기: $(ids) / $O"

echo "── [T7] 옛 버전의 업데이트가 새 버전의 넘김(verdict)을 부르면 옮긴다 ──"
case_dir; echo "scv-dashboard@scv-mods 0.34.0 user" > "$W/fc/inst"
mkdir -p "$W/v1/scripts" "$W/v2/scripts" "$W/v2/.claude-plugin"
cp "$RL" "$D" "$ROOT/scripts/live.sh" "$W/v2/scripts/"; cp "$MJ" "$W/v2/.claude-plugin/"
# 옛 업데이트(옛 폴더의 update.sh)가 아직 도는 동안: 판정은 곧바로 돌아오고, 옮기기는 그것이 끝난 뒤에 돈다.
# 실제와 같이 옛 update.sh 가 판정을 부른다 — 옮기기 쪽에서 보면 옛 업데이트는 조상 프로세스다(macOS pgrep 은 이것을 못 찾았다).
cat > "$W/v1/scripts/update.sh" <<'UPD'
T0=$SECONDS
sh "$2/scripts/relay.sh" verdict "$1" "$2" > "$3/verdict.out" 2>&1
echo $((SECONDS - T0)) > "$3/verdict.sec"
sleep 3
UPD
FC_DIR="$W/fc" SCV_CLAUDE_BIN="$W/bin/claude" SCV_LIVE_CONFIG_DIR="$W/cfg" bash "$W/v1/scripts/update.sh" "$W/v1" "$W/v2" "$W" & UPD=$!
sleep 1; O="$(cat "$W/verdict.out")"
[[ "$(cat "$W/verdict.sec")" -le 1 ]] && ok "판정은 기다리지 않고 돌아온다" || fail "판정이 $(cat "$W/verdict.sec") 초 걸림"
[[ "$O" == "RELAY: none" ]] && ok "판정 줄만 나온다 ($O)" || fail "출력: $O"
sleep 1; [[ -z "$(calls)" ]] && ok "옛 업데이트가 도는 동안은 아무 명령도 돌지 않는다" || fail "명령: $(calls | tr '\n' '|')"
wait "$UPD"; for _ in 1 2 3 4 5 6 7 8 9 10; do [[ "$(ids)" == "scv-dashboard@scv-claude-code " ]] && break; sleep 1; done
[[ "$(ids)" == "scv-dashboard@scv-claude-code " ]] && ok "옛 업데이트가 끝난 뒤 옛 판이 지워지고 새 판 하나" || fail "남은 판: $(ids)"
case_dir; echo "scv-dashboard@scv-claude-code 0.34.0 user" > "$W/fc/inst"
FC_DIR="$W/fc" SCV_CLAUDE_BIN="$W/bin/claude" sh "$W/v2/scripts/relay.sh" verdict "$W/v1" "$W/v2" >/dev/null 2>&1; sleep 2
[[ -z "$(calls)" ]] && ok "새 판만 있으면 넘김은 아무 명령도 돌지 않는다" || fail "명령: $(calls | tr '\n' '|')"

echo "── [T8] 단계 검사가 지금 깔리는 대시보드를 알아본다 (깔리는 이름과 켜짐 표시가 어긋나면 검사가 조용히 꺼진다) ──"
# 0.123.3 에서 대시보드의 목록이 scv-mods → scv-claude-code 로 옮겨졌는데 표시는 옛 이름이라, 새로 깐 사람에게는 검사가 돌지 않았다.
P8="$W/p8"; H8="$W/h8"; mkdir -p "$P8/scv/promote/p1" "$P8/src" "$H8/.claude"
printf -- '---\ntitle: 시험\nslug: p1\nstatus: in_progress\n---\n\n# 시험\n\n## Suggested path\n\n1. 하나\n' > "$P8/scv/promote/p1/PLAN.md"
printf 'a\n' > "$P8/src/a.ts"; (cd "$P8" && git init -q .); P8="$(cd "$P8" && pwd)"   # TMPDIR 끝의 "/" 로 경로에 "//" 가 남으면 프로젝트 밖으로 읽힌다
gate8() { # gate8 <켜 둔 플러그인 이름 또는 빈 글> → 파일을 고치기 전에 단계를 알리라고 하면 그 줄
  local tc="$ROOT/vendor/scv-core/core/scripts/turn-check.sh"
  rm -rf "$P8/scv/journal"; printf '{"enabledPlugins": {%s}}\n' "${1:+\"$1\": true}" > "$H8/.claude/settings.json"
  (cd "$P8" && export HOME="$H8" && unset SCV_HOST_PROFILE SCV_STEP_TOOL SCV_STEP_TOOL_ON_FILE SCV_STEP_TOOL_ON_MARK SCV_JOURNAL_DIR PROMOTE_DIR \
    && printf '고쳐' | bash "$tc" start --session s1 && bash "$tc" write-gate --session s1 "$P8/src/a.ts") 2>/dev/null
}
LISTED="scv-dashboard@$(jq -r .name "$ROOT/.claude-plugin/marketplace.json")"
grep -q 'mcp__scv-dashboard__scv_step' <<<"$(gate8 "scv-dashboard@scv-mods")" && ok "옛 목록에서 깐 대시보드(scv-mods)를 켜면 검사가 돈다" || fail "scv-dashboard@scv-mods 를 켰는데 검사가 돌지 않음"
# 이름만 견주는 것은 코어 0.135.0 부터다 — 그보다 낡은 코어를 실은 동안(고정 PR)에는 볼 것이 없다.
if grep -q 'scv_dash_on' "$ROOT/vendor/scv-core/core/scripts/turn-check.sh"; then
  grep -q 'mcp__scv-dashboard__scv_step' <<<"$(gate8 "$LISTED")" && ok "scv 목록에서 깐 대시보드($LISTED)를 켜면 검사가 돈다" || fail "$LISTED 를 켰는데 검사가 돌지 않음"
else echo "  - 건너뜀: 실은 코어가 0.135.0 보다 낡음 ($LISTED)"; fi
[[ -z "$(gate8 "")" && -z "$(gate8 "other@scv-claude-code")" ]] && ok "대시보드를 켜지 않은 사람에게는 돌지 않는다" || fail "대시보드가 없는데 단계를 요구함"

echo
echo "PASS: $PASS  FAIL: $FAIL"
[[ $FAIL -eq 0 ]]
