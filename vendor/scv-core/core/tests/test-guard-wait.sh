#!/usr/bin/env bash
# test-guard-wait.sh — 앞에서 오래 기다리는 호출 거절(계획 20261125-wookiya1364-visible-evidence-background · TESTS.md T7 ~ T9).
#
# 오래 도는 일은 뒤에서 돌린다. 긴 대기 값을 실은 도구 호출, 뒤로 보내지 않고 잠자기로 기다리는 셸 명령은 가드가 부르기 전에
# 거절하고, 짧은 대기 · 뒤로 보낸 명령 · 보통 명령은 이 규칙으로 건드리지 않는다. 끄는 설정에서는 거절하지 않는다.
# 이 규칙의 거절인지는 이유 글의 머리("[SCV 뒤에서]")로 가른다 — 다른 규칙의 거절과 섞이지 않게.
#
# Run: bash core/tests/test-guard-wait.sh
set -uo pipefail
unset SCV_BACKGROUND_FIRST SCV_WAIT_FIELD SCV_BACKGROUND_FIELD 2>/dev/null || true
CORE="$( cd "$( dirname "${BASH_SOURCE[0]}" )/.." && pwd )"; GUARD="$CORE/template/hooks/guard.sh"
command -v jq >/dev/null 2>&1 || { echo "jq 없음 — 이 검사는 jq 가 필요하다" >&2; exit 1; }
fail=0
ok() { echo "ok $1"; }
bad() { echo "✖ $1" >&2; fail=1; }
WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-gw.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT
KOREAN='{"SCV_LANG":"korean"}'
mkproj() { local p="$WORK/$1"; mkdir -p "$p/scv/journal" "$p/scv/promote"; printf '%s\n' "${2:-$KOREAN}" > "$p/scv/scv_settings.json"; printf '%s' "$p"; }
gate() {  # <프로젝트> <도구 입력 JSON> → 가드가 낸 글
  ( cd "$1" && jq -cn --arg c "$1" --argjson x "$2" '{session_id:"s1",cwd:$c,tool_name:"AnyTool",tool_input:$x}' \
    | SCV_GUARD_MODE=gate-any SCV_GUARD_SCRIPTS="$CORE/scripts" SCV_GUARD_STATE="$WORK/gs" bash "$GUARD" 2>/dev/null )
}
mine() { grep -c 'SCV 뒤에서' <<<"$1" || true; }

# ---------- T7 — 앞에서 오래 기다리는 호출을 거절한다 ----------
P="$(mkproj t7)"
a="$(gate "$P" '{"wait_for_output_ms":200000}')"
b="$(gate "$P" '{"command":"sleep 120 && tail -3 run.log"}')"
c="$(gate "$P" '{"command":"until grep -q DONE run.log; do sleep 15; done"}')"
if [[ "$(mine "$a")" == 1 && "$(mine "$b")" == 1 && "$(mine "$c")" == 1 ]] && grep -q '"permissionDecision":"deny"' <<<"$a" && grep -qF '뒤에서 돌리고' <<<"$b"; then
  ok "T7 긴 대기 값 · 잠자기 120초 · 기다림 루프를 거절하고 뒤에서 돌리라고 안내"
else bad "T7 대기=$(mine "$a") 잠자기=$(mine "$b") 루프=$(mine "$c")"; fi

# ---------- T8 — 보통 호출은 건드리지 않는다 ----------
n=0
for x in '{"wait_for_output_ms":5000}' '{"command":"sleep 600 && make all","run_in_background":true}' '{"command":"ls -la && echo sleepy"}' '{"command":"sleep 2; echo ok"}'; do
  n=$(( n + $(mine "$(gate "$P" "$x")") ))
done
[[ "$n" == 0 ]] && ok "T8 짧은 대기 · 뒤로 보낸 명령 · 보통 명령 · 잠자기 2초: 이 규칙의 거절 0건" || bad "T8 거절 $n건"

# ---------- T8b · T8c — 앞에서 잠드는 시간으로 가린다 (계획 20270102-auto-a345e4) ----------
if command -v python3 >/dev/null 2>&1; then
  nl=$'\n'
  PASS=(
    "sleep 45; tail -4 run.log"
    "sleep 59"
    "cat > wait.sh <<'E'${nl}while pgrep -f job >/dev/null; do sleep 3; done${nl}E${nl}echo ok"
    "(until [ -s a.txt ]; do sleep 5; done; bash next.sh) > a.log 2>&1 &${nl}cat b.txt"
    "(node job.mjs > a.log 2>&1; echo end >> a.log) & sleep 50; cat a.log"
    "n=0; until grep -q DONE a.log || [ \$n -ge 11 ]; do n=\$((n+1)); sleep 5; done; cat a.log"
    "until grep -q DONE a.log; do [[ \$((SECONDS)) -gt 50 ]] && break; sleep 2; done"
    "timeout 50 sh -c 'until grep -q DONE a.log; do sleep 2; done'"
  )
  KEEP=(
    "sleep 60; cat a.log"
    "sleep 1m; true; sleep 30"
    "sleep 30; cat a.log; sleep 30"
    "sleep 45 & sleep 30; wait"
    "n=0; until grep -q DONE a.log || [ \$n -ge 110 ]; do n=\$((n+1)); sleep 5; done"
    "n=0; until grep -q DONE a.log && [ \$n -ge 5 ]; do n=\$((n+1)); sleep 5; done"
    "until grep -q DONE a.log || [ \$n -ge 5 ]; do n=\$((n+1)); sleep 5; done"
    "n=0; until grep -q DONE a.log || [ \$n -ge 5 ]; do sleep 5; done"
    "timeout 165 sh -c ' until grep -q DONE a.log; do sleep 2; done'"
    "for i in 1 2 3; do sleep 30; done"
    "f() { sleep 40; }; f; f"
    "cat > wait.sh <<'E'${nl}while pgrep -f job >/dev/null; do sleep 3; done${nl}E${nl}bash wait.sh"
    "bash <<'E'${nl}sleep 90${nl}E"
    "cat <<'E' | bash${nl}sleep 90${nl}E"
    "bash <(echo sleep 90)"
    "xargs -n1 sleep <<< 90; sleep 30"
    "sleep 90 & tail --pid=\$! -f /dev/null; sleep 30"
    "x=\$(sleep 90); echo \$x"
    "ssh box 'true; sleep 90'"
  )
  n=0; for c in "${PASS[@]}"; do r="$(gate "$P" "$(jq -cn --arg c "$c" '{command:$c}')")"; [[ "$(mine "$r")" == 0 ]] || { n=$((n+1)); echo "  막힘: $c" >&2; }; done
  [[ "$n" == 0 ]] && ok "T8b 앞에서 60초 안에 끝나는 잠자기 ${#PASS[@]}가지: 거절 0건" || bad "T8b 거절 ${n}건"
  n=0; for c in "${KEEP[@]}"; do r="$(gate "$P" "$(jq -cn --arg c "$c" '{command:$c}')")"; [[ "$(mine "$r")" == 1 ]] || { n=$((n+1)); echo "  풀림: $c" >&2; }; done
  [[ "$n" == 0 ]] && ok "T8c 60초 이상이거나 끝을 모르는 잠자기 ${#KEEP[@]}가지: 모두 거절" || bad "T8c 풀림 ${n}건"
fi
LOOP='until grep -q DONE a.log; do sleep 2; done'
m1="$( cd "$P" && jq -cn --arg c "$P" --arg s "$LOOP" '{session_id:"s1",cwd:$c,tool_name:"Monitor",tool_input:{command:$s,timeout_ms:900000}}' \
  | SCV_GUARD_MODE=gate-any SCV_GUARD_SCRIPTS="$CORE/scripts" SCV_GUARD_STATE="$WORK/gs" bash "$GUARD" 2>/dev/null )"
m2="$(gate "$P" "$(jq -cn --arg c "$LOOP" '{command:$c,timeout:58000}')")"; m3="$(gate "$P" "$(jq -cn --arg c "$LOOP" '{command:$c,timeout:300000}')")"
[[ "$(mine "$m1")" == 0 && "$(mine "$m2")" == 0 && "$(mine "$m3")" == 1 ]] && ok "T8d 본래 뒤에서 도는 도구 · 60초 안에 끊기는 호출은 지나가고, 한도가 긴 호출은 거절" || bad "T8d $(mine "$m1") $(mine "$m2") $(mine "$m3")"

# ---------- T9 — 끄는 설정 ----------
Q="$(mkproj t9 '{"SCV_LANG":"korean","SCV_BACKGROUND_FIRST":"off"}')"
d="$(gate "$Q" '{"wait_for_output_ms":200000}')"; e="$(gate "$Q" '{"command":"sleep 120 && tail -3 run.log"}')"
f="$( cd "$P" && jq -cn --arg c "$P" '{session_id:"s1",cwd:$c,tool_name:"AnyTool",tool_input:{wait_for_output_ms:200000}}' \
  | SCV_BACKGROUND_FIRST=off SCV_GUARD_MODE=gate-any SCV_GUARD_SCRIPTS="$CORE/scripts" SCV_GUARD_STATE="$WORK/gs" bash "$GUARD" 2>/dev/null )"
[[ "$(mine "$d")" == 0 && "$(mine "$e")" == 0 && "$(mine "$f")" == 0 ]] && ok "T9 설정 · 환경 변수로 끄면 이 규칙의 거절 0건" || bad "T9 설정=$(mine "$d"),$(mine "$e") 환경=$(mine "$f")"

exit "$fail"
