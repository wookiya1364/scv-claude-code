#!/usr/bin/env bash
# test-dash-dropped.sh — 켜 둔 대시보드가 세션에서 빠졌을 때만, 한 번 빠질 때 한 번 되살리는 법을 알리는지 본다.
# 계획 20261223-wookiya1364-dashboard-dropped-notice 의 T1 ~ T8. 실제 시간을 재지 않는다.
set -euo pipefail
unset SCV_JOURNAL_DIR SCV_STEP_TOOL SCV_STEP_TOOL_ON_FILE SCV_STEP_TOOL_ON_MARK SCV_DASH_READ_MAX 2>/dev/null || true

CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SR="$CORE/scripts/step-report.sh"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
export HOME="$WORK/home"
mkdir -p "$HOME/.host"
fail=0
ok() { echo "ok $1"; }
bad() { echo "✖ $1" >&2; fail=1; }

printf 'SCV_HOST_PROFILE_API=1\n' > "$WORK/none.env"
{ printf 'SCV_HOST_PROFILE_API=1\nSCV_STEP_TOOL=demo_step\nSCV_AUTO_PROMPT_TAGS=note\n'
  printf 'SCV_STEP_TOOL_ON_FILE=~/.host/settings.json\nSCV_STEP_TOOL_ON_MARK="dash@m": true\n'; } > "$WORK/on.env"
settings() { printf '{"plugins": {"dash@m": %s}}\n' "$1" > "$HOME/.host/settings.json"; }
settings true

ADD='{"type":"attachment","isSidechain":false,"attachment":{"type":"deferred_tools_delta","addedNames":["other","demo_step"],"removedNames":[]}}'
DROP='{"type":"attachment","isSidechain":false,"attachment":{"type":"deferred_tools_delta","addedNames":[],"removedNames":["demo_step"]}}'
LIST='{"type":"attachment","isSidechain":false,"attachment":{"type":"deferred_tools_delta","addedNames":["other"],"removedNames":[]}}'
TALK='{"type":"user","message":{"content":"hello"}}'

proj() { P="$WORK/$1"; T="$P/t.jsonl"; mkdir -p "$P/scv/journal/.help-turns/s1"; : > "$T"; }  # <이름> → P · T
say() { printf '%s\n' "$@" >> "$T"; }
gone() {  # [human|auto] → 낸 글
  (cd "$P" && SCV_HOST_PROFILE="${PROF:-$WORK/on.env}" bash "$SR" gone --session s1 --transcript "$T" --kind "${1:-human}" 2>&1)
}
lines() { printf '%s' "$1" | grep -c . || true; }
seq_of() { local k out=""; for k in "$@"; do out="$out$(lines "$(gone "$k")")"; done; printf '%s' "$out"; }  # 턴 종류들 → 줄 수의 차례

proj p1; say "$TALK" "$ADD" "$TALK" "$DROP"
o="$(gone)"; o2="$(gone)"; say "$TALK" "$LIST"; o3="$(gone)"
if [[ "$(lines "$o")" == 1 && "$o" == '[SCV 대시보드]'*'/reload-plugins'* && -z "$o2$o3" ]]; then ok "T1 dropped → one line, once"
else bad "T1 first='$o' second='$o2' third='$o3'"; fi

proj p2; say "$TALK" "$ADD"; a="$(gone)"
proj p2b; say "$TALK"; b="$(gone)"
proj p2c; rm -f "$T"; c="$(gone)"
[[ -z "$a$b$c" ]] && ok "T2 present or not known yet → nothing" || bad "T2 a='$a' b='$b' c='$c'"

proj p3; say "$ADD" "$DROP"
settings false; a="$(gone)"
printf '{}\n' > "$HOME/.host/settings.json"; b="$(gone)"
rm -f "$HOME/.host/settings.json"; c="$(gone)"
settings true; mkdir -p "$P/.host"
printf '{"plugins":{"dash@m":false}}' > "$P/.host/settings.json"; d="$(gone)"
printf '{}' > "$P/.host/settings.json"; printf '{"plugins":{"dash@m": false}}' > "$P/.host/settings.local.json"; e="$(gone)"
rm -rf "$P/.host"; f="$(PROF="$WORK/none.env" gone)"
made=0; [[ -e "$P/scv/journal/.help-turns/s1/.dash-gone" ]] && made=1
printf '{"plugins": {"dash@moved-place": true}}\n' > "$HOME/.host/settings.json"; moved="$(lines "$(gone)")"; settings true
if [[ -z "$a$b$c$d$e$f" && $made == 0 && "$moved" == 1 ]]; then
  ok "T3 off, unused, off in this project, or no step tool → nothing; on from another marketplace → told"
else bad "T3 a='$a' b='$b' c='$c' d='$d' e='$e' f='$f'"; fi

proj p4; say "$ADD" "$DROP"; r="$(seq_of human)"; say "$ADD"; r="$r$(seq_of human)"; say "$DROP"; r="$r$(seq_of human human)"
say "$ADD" "$DROP"; r="$r$(seq_of human human)"
[[ "$r" == 101010 ]] && ok "T4 back and dropped again → told again" || bad "T4 $r"

proj p5; say "$TALK" "$LIST" "$TALK"; r="$(seq_of human human)"
proj p5b; say "$ADD" "$(printf '%0300d' 0)" "$LIST"; r2="$(SCV_DASH_READ_MAX=250 seq_of human)"
say "$DROP"; r2="$r2$(SCV_DASH_READ_MAX=250 seq_of human human)"
[[ "$r" == 10 && "$r2" == 010 ]] && ok "T5 a fresh record without the tool → told; a record read from the middle → only on a drop" || bad "T5 $r $r2"

proj p6; say "$ADD" "$DROP"; r="$(seq_of auto auto human human auto)"
[[ "$r" == 10100 ]] && ok "T6 told in an automatic turn → once more to the person" || bad "T6 $r"

proj p7; say "$ADD"
QUOTED="$(printf '%s' "$DROP" | jq -Rs .)"
say "{\"type\":\"user\",\"message\":{\"content\":$QUOTED}}" "{\"type\":\"user\",\"toolUseResult\":$DROP}" \
  "${DROP/\"isSidechain\":false/\"isSidechain\":true}" "${DROP%\}}"
o="$(gone)"
[[ -z "$o" ]] && ok "T7 the same words in talk, tool results, a worker's line or a broken line are not a drop" || bad "T7 $o"

hook() {  # <글> → 매 턴 훅 출력
  (cd "$P" && jq -cn --arg p "$1" --arg t "$T" '{prompt:$p,session_id:"s1",transcript_path:$t}' \
    | CLAUDE_PLUGIN_ROOT="$CORE" SCV_HOST_PROFILE="${PROF:-$WORK/on.env}" bash "$CORE/template/hooks/on-user-prompt.sh" 2>/dev/null) || true
}
count() { grep -c '^\[SCV 대시보드\]' <<< "$1" || true; }
proj p8; say "$ADD" "$DROP"
r="$(PROF="$WORK/none.env" count "$(PROF="$WORK/none.env" hook 안녕)")"
r="$r$(count "$(hook '<note>x</note>')")$(count "$(hook 안녕)")$(count "$(hook 안녕)")"
proj p8b; say "$ADD" "$DROP"; ln -s "$WORK/elsewhere" "$P/scv/journal/.help-turns/s1/.dash-gone"
r="$r$(count "$(hook 안녕)")"
[[ "$r" == 01100 && ! -e "$WORK/elsewhere" ]] && ok "T8 the per-turn hook carries it; no step tool or no place to write → nothing" || bad "T8 $r"

(( fail )) && exit 1
echo "dash-dropped: all checks passed"
