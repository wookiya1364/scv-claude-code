#!/usr/bin/env bash
# test-lead-handover.sh — 본 세션은 도구 쓰는 일을 모두 에이전트에게 맡기고 바로 풀려난다.
# 계획 20261217-wookiya1364-host-hands-over-at-once 의 T1–T9. 실제 세션으로 보는 T10–T11 은 여기서 돌리지 않는다.
set -uo pipefail
CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LEAD="$CORE/scripts/lead.sh"
GUARD="$CORE/template/hooks/guard.sh"
PROMPT_HOOK="$CORE/template/hooks/on-user-prompt.sh"
START_HOOK="$CORE/template/hooks/on-session-start.sh"
STOP_HOOK="$CORE/template/hooks/on-stop.sh"
FIX="$CORE/tests/fixtures/model-prompting"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-handover.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT
pass=0; failc=0
ok()  { echo "ok $1"; pass=$((pass + 1)); }
bad() { echo "✖ $1" >&2; failc=$((failc + 1)); }
eq()  { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 — 기대 [$2] 실제 [$3]"; fi; }
has() { if grep -qF -- "$2" <<<"$3"; then ok "$1"; else bad "$1 — [$2] 가 없다"; fi; }
hasnt() { if grep -qF -- "$2" <<<"$3"; then bad "$1 — [$2] 가 있다"; else ok "$1"; fi; }

T=$'\t'
unset CLAUDE_CODE_SESSION_ID SCV_LEAD SCV_LEAD_BUNDLE SCV_LEAD_STOP_AT SCV_ASK_MODE 2>/dev/null || true
export CLAUDE_PLUGIN_ROOT="$CORE" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_AUTHOR_NAME="Hook User"
export SCV_STOP_MODE=block   # 막힘을 본다 — 기본(notice)은 어긋난 점을 다음 말의 안내로 넘긴다
cp -R "$FIX/guides" "$WORK/guides"
{ cat "$FIX/profile.env"; printf 'SCV_PROMPTING_GUIDES=%s\nSCV_AUTO_PROMPT_TAGS=machine-event\nSCV_CHOICE_TOOL=PickTool\n' "$WORK/guides"; } > "$WORK/nokey.env"
{ cat "$WORK/nokey.env"; printf 'SCV_LEAD_AGENT_TOOL=Agent\nSCV_CHOICE_OFF_WHEN=DEMO_NOBODY=1\n'; } > "$WORK/on.env"
export SCV_HOST_PROFILE="$WORK/on.env"

new_repo() {  # <이름> [설정 글] → 커밋이 하나 있는 저장소
  local d="$WORK/$1"; mkdir -p "$d/scv/journal" "$d/scv/promote" "$d/src"
  printf 'a\n' > "$d/src/a.css"; printf '%s\n' "${2:-{\}}" > "$d/scv/scv_settings.json"
  (cd "$d" && git init -q . && git add -A && git -c user.name=t -c user.email=t@example.com commit -qm init) >/dev/null 2>&1
  printf '%s' "$d"
}
hook() { (cd "$1" && jq -cn --arg s "$2" --arg p "$3" '{prompt:$p,session_id:$s}' | bash "$PROMPT_HOOK" 2>/dev/null); }
start() { (cd "$1" && jq -cn --arg s "$2" --arg o "$3" '{source:$o,session_id:$s}' | bash "$START_HOOK" 2>/dev/null); }
stop() {  # <저장소> <세션> <마지막 답> → 턴 끝 훅의 출력
  jq -cn --arg a "$3" '{type:"user",message:{role:"user",content:"고쳐줘"}}, {type:"assistant",message:{content:[{type:"text",text:$a}]}}' > "$WORK/tr.jsonl"
  (cd "$1" && jq -cn --arg s "$2" --arg a "$3" --arg t "$WORK/tr.jsonl" \
       '{session_id:$s,transcript_path:$t,last_assistant_message:$a,stop_hook_active:false}' | bash "$STOP_HOOK" 2>/dev/null)
}
any() {  # <저장소> <세션> <도구> <입력 JSON> [에이전트] → 도구 앞 판정의 출력
  (cd "$1" && jq -cn --arg c "$1" --arg s "$2" --arg t "$3" --argjson i "$4" --arg a "${5:-}" \
       '{cwd:$c,session_id:$s,tool_name:$t,tool_input:$i} + (if $a == "" then {} else {agent_id:$a} end)' \
     | SCV_GUARD_STATE="$WORK/gstate" SCV_GUARD_RULE_B=off SCV_GUARD_SCRIPTS="$CORE/scripts" SCV_GUARD_MODE="${GMODE:-gate-any}" bash "$GUARD" 2>/dev/null)
}
denied() { grep -q '"permissionDecision":"deny"' <<<"$1"; }
count() {  # <저장소> <세션> <도구> <입력> <번> → 거절된 번호들
  local i=1 out=""
  while [[ "$i" -le "$5" ]]; do denied "$(any "$1" "$2" "$3" "$4")" && out="$out$i "; i=$((i + 1)); done
  printf '%s' "${out% }"
}
READ='{"file_path":"src/a.css"}'

echo "test-lead-handover: $CORE"

# ---------- T1. 장부가 없는 새 세션의 첫 말부터 글이 실린다 ----------
R="$(new_repo t1)"; O="$(hook "$R" s1 "로그인 버그를 고쳐줘")"
eq "T1 첫 말에 지휘 글의 머리가 한 번" 1 "$(grep -c '^\[SCV 지휘\] 이 세션은' <<<"$O")"
eq "T1 글의 맨 앞에 있다 — 긴 글이 잘려도 닿는다" 1 "$(head -n 1 <<<"$O" | grep -c '^\[SCV 지휘\]')"
has "T1 도구 쓰는 일은 모두 맡긴다" "도구를 쓰는 일은 모두 에이전트가" "$O"
has "T1 확인 한 번으로 답할 질문은 직접" "확인 한 번으로 답할 질문" "$O"
has "T1 사람에게 묻는 일은 이 세션이 한다" "사람에게 묻는 일이나 사람이 직접 하라고 한 일이면: 이 세션이 한다" "$O"
has "T1 화면 조작은 맡기는 일에 든다" "빌드 · 화면 조작 — 작은 일도" "$O"

# ---------- T2. 실리지 않아야 할 곳 ----------
quiet() {  # <이름> <저장소> → 지휘 글 0줄, 세 번째 도구도 지나간다
  eq "T2 $1 — 글 0줄" 0 "$(hook "$2" s1 "로그인 버그를 고쳐줘" | grep -c '지휘')"
  eq "T2 $1 — 멈추지 않는다" "" "$(count "$2" s1 Read "$READ" 4)"
}
quiet "끈 프로젝트" "$(new_repo t2off '{"SCV_LEAD":"off"}')"
SCV_HOST_PROFILE="$WORK/nokey.env"; quiet "에이전트 도구가 없는 호스트" "$(new_repo t2nokey)"; SCV_HOST_PROFILE="$WORK/on.env"
export DEMO_NOBODY=1; quiet "사람 없는 실행" "$(new_repo t2nobody)"; unset DEMO_NOBODY
R="$(new_repo t2sub)"; hook "$R" s1 "고쳐줘" >/dev/null; c=0
for _ in 1 2 3 4; do denied "$(any "$R" s1 Read "$READ" agent-a)" && c=$((c + 1)); done
eq "T2 에이전트의 도구 — 멈추지 않는다" 0 "$c"

# ---------- T3 · T4. 맡긴 턴의 끝 ----------
R="$(new_repo t3)"; hook "$R" s1 "로그인 버그를 고쳐줘" >/dev/null
any "$R" s1 Agent '{"description":"버그","prompt":"고쳐줘"}' >/dev/null
O="$(stop "$R" s1 "버그 고치기를 맡겼습니다.")"
hasnt "T3 맡긴 턴은 등록 · 인용 없이 끝난다" '"decision":"block"' "$O"
eq "T3 턴의 끝 표시가 남는다 — 다음 말이 새 턴으로 열린다" 1 "$(find "$R/scv/journal" -name ended -path '*turn-plan*' | grep -c .)"
eq "T3 다음 말에 넘길 경고가 없다" 0 "$(find "$R/scv/journal" -name .help-warn | grep -c .)"
has "T3 대화 기록에 그 답이 남는다" "버그 고치기를 맡겼습니다." "$(cat "$R"/scv/conversations/*.md 2>/dev/null)"
R="$(new_repo t3shell)"; hook "$R" s1 "로그인 버그를 고쳐줘" >/dev/null
any "$R" s1 Bash '{"command":"git status"}' >/dev/null; any "$R" s1 Agent '{"description":"버그","prompt":"고쳐줘"}' >/dev/null
hasnt "T3 명령 한 번 뒤에 맡겨도 바뀐 파일이 없으면 그대로 끝난다" '"decision":"block"' "$(stop "$R" s1 "맡겼습니다.")"
R="$(new_repo t3none)"; hook "$R" s1 "로그인 버그를 고쳐줘" >/dev/null
has "T4 맡기지 않은 턴은 지금처럼 등록을 요구한다" '"decision":"block"' "$(stop "$R" s1 "고쳤습니다.")"
R="$(new_repo t4)"; hook "$R" s1 "로그인 버그를 고쳐줘" >/dev/null
any "$R" s1 Write "{\"file_path\":\"$R/src/a.css\",\"content\":\"b\"}" >/dev/null; printf 'b\n' > "$R/src/a.css"
any "$R" s1 Agent '{"description":"버그","prompt":"고쳐줘"}' >/dev/null
has "T4 본 세션이 파일을 바꿨으면 검사가 그대로 돈다" '"decision":"block"' "$(stop "$R" s1 "맡겼습니다.")"
R="$(new_repo t4mid)"; hook "$R" s1 "로그인 버그를 고쳐줘" >/dev/null
any "$R" s1 Write "{\"file_path\":\"$R/src/a.css\",\"content\":\"b\"}" >/dev/null; printf 'b\n' > "$R/src/a.css"
hook "$R" s1 "아 그리고 색도 바꿔줘" >/dev/null; any "$R" s1 Agent '{"description":"색","prompt":"바꿔줘"}' >/dev/null
has "T4 파일을 고친 뒤 일하는 중에 온 말을 맡겨도 검사가 그대로 돈다" '"decision":"block"' "$(stop "$R" s1 "맡겼습니다.")"

# ---------- T5. 세 번째 일하는 도구에서 한 번 멈춘다 ----------
R="$(new_repo t5)"; hook "$R" s1 "로그인 버그를 고쳐줘" >/dev/null
eq "T5 세 번째에서 한 번만" 3 "$(count "$R" s1 Read "$READ" 6)"
hook "$R" s1 "다른 일도 해줘" >/dev/null
eq "T5 새 말이 오면 처음부터 다시 센다" 3 "$(count "$R" s1 Read "$READ" 4)"
hook "$R" s1 "또 다른 일" >/dev/null; any "$R" s1 Read "$READ" >/dev/null; any "$R" s1 Read "$READ" >/dev/null
O="$(any "$R" s1 Read "$READ")"
has "T5 거절 글이 갈 길을 말한다" "에이전트를 뒤에서 띄워" "$O"
hook "$R" s1 "앞에서 기다리는 부름" >/dev/null; any "$R" s1 Agent '{"prompt":"x","run_in_background":false}' >/dev/null
eq "T5 끝까지 기다리는 부름은 맡김이 아니다" 3 "$(count "$R" s1 Read "$READ" 4)"

# ---------- T6. 세지 않는 것 ----------
R="$(new_repo t6)"; hook "$R" s1 "로그인 버그를 고쳐줘" >/dev/null; any "$R" s1 Agent '{"prompt":"x"}' >/dev/null
eq "T6 맡긴 뒤에는 멈추지 않는다" "" "$(count "$R" s1 Read "$READ" 5)"
hook "$R" s1 "이어 말해줘" >/dev/null; any "$R" s1 SendMessage '{"to":"agent-a","message":"파랑으로"}' >/dev/null
eq "T6 도는 에이전트에게 이어 말해도 맡긴 것이다" "" "$(count "$R" s1 Read "$READ" 5)"
hook "$R" s1 "묻고 답하기" >/dev/null
eq "T6 사람에게 묻는 도구는 세지 않는다" "" "$(count "$R" s1 PickTool '{"questions":[]}' 5)"
mkdir -p "$R/scv/gears"; printf 'upper\tgear\n' > "$R/scv/gears/INDEX.tsv"
O="$(hook "$R" s1 "[SCV 기어] 이 요청에 맞는 저장해 둔 방법이 있음: upper — 이 기어로 해 주세요(action:gear run upper).")"
eq "T6 기어 턴에는 글이 없다" 0 "$(grep -c '지휘' <<<"$O")"
eq "T6 기어 턴이 실제로 열렸다" upper "$(cat "$R/scv/journal/.help-turns/s1/.gear-turn" "$R/scv/journal/.gear-turn" 2>/dev/null | head -n 1)"
eq "T6 기어 턴은 멈추지 않는다" "" "$(count "$R" s1 Read "$READ" 5)"
hook "$R" s1 "이제 다른 일을 고쳐줘" >/dev/null
eq "T6 기어 턴 다음 말에서는 다시 센다" 3 "$(count "$R" s1 Read "$READ" 4)"
MK="$R/scv/journal/.help-turns/s1/.lead-marks"; [[ -f "$MK" ]] || MK="$R/scv/journal/.lead-marks"
N="$(grep -c . "$MK")"; any "$R" s1 Read "$READ" >/dev/null
eq "T6 멈춘 뒤의 읽기는 더 세지 않는다" "$N" "$(grep -c . "$MK")"
any "$R" s1 Agent '{"prompt":"x"}' >/dev/null; any "$R" s1 Edit '{"file_path":"src/a.css","old_string":"a","new_string":"b"}' >/dev/null
eq "T6 멈춘 뒤에 맡긴 것과 쓴 것은 적는다 — 턴 끝이 본다" "handed wrote" "$(grep -xE 'handed|wrote' "$MK" | tr '\n' ' ' | sed 's/ $//')"

# ---------- T6b. 한 번에 보낸 부름들은 그중 하나만 멈춘다(계획 20270102-auto-a345e4) ----------
# 표시를 적은 뒤 모두가 읽을 때까지 기다리게 해, 동시에 도는 훅을 언제나 같은 차례로 만든다 — grep 앞에서 둘 다의 번호가 적히길 기다린다.
R="$(new_repo t6b)"; mkdir -p "$WORK/gate-bin"
cat > "$WORK/gate-bin/grep" <<'E'
#!/usr/bin/env bash
if [[ "$*" == "-m 1 ^claim "* ]]; then
  for _ in $(seq 100); do [[ "$("$REAL_GREP" -c '^claim ' "${!#}")" -ge "$WAIT_CLAIMS" ]] && break; sleep 0.1; done
fi
exec "$REAL_GREP" "$@"
E
chmod +x "$WORK/gate-bin/grep"; REAL_GREP="$(command -v grep)"; export REAL_GREP
for round in 1 2; do
  hook "$R" s1 "고쳐줘 $round" >/dev/null; any "$R" s1 Read "$READ" >/dev/null; any "$R" s1 Read "$READ" >/dev/null
  # 기준(3)에 닿은 부름 셋을 함께 보낸다 — 표시가 모두 적힌 뒤라 셋 다 멈출 차례라고 본다
  for i in 1 2 3; do (cd "$R" && PATH="$WORK/gate-bin:$PATH" WAIT_CLAIMS=3 bash "$LEAD" mark --session s1 --tool Read --keys file_path --command "" > "$WORK/both.$i" 2>/dev/null) & done; wait
  eq "T6b $round 번째 말: 동시에 온 셋 가운데 하나만 멈춘다" 1 "$(cat "$WORK"/both.? | grep -c '번째 쓰려 한다')"
done

# ---------- T7. 멈춤 기준을 설정으로 ----------
R="$(new_repo t7a '{"SCV_LEAD_STOP_AT":"5"}')"; hook "$R" s1 "고쳐줘" >/dev/null
eq "T7 5 로 두면 다섯 번째에서" 5 "$(count "$R" s1 Read "$READ" 7)"
R="$(new_repo t7b '{"SCV_LEAD_STOP_AT":"0"}')"; hook "$R" s1 "고쳐줘" >/dev/null
eq "T7 0 이면 멈추지 않는다" "" "$(count "$R" s1 Read "$READ" 7)"

# ---------- T8. 같은 파일을 맡은 에이전트가 보인다 ----------
R="$(new_repo t8)"
(cd "$R" && bash "$LEAD" row launch --session s1 --agent agent-a --plan - --steps - --scope "배경 그림" >/dev/null 2>&1)
GMODE=gate-write any "$R" s1 Write "{\"file_path\":\"$R/src/a.css\",\"content\":\"b\"}" agent-a >/dev/null
GMODE=gate-write any "$R" s1 Write "{\"file_path\":\"$R/src/a.css\",\"content\":\"c\"}" agent-a >/dev/null
eq "T8 에이전트가 고친 파일이 한 줄로 적힌다" "agent-a${T}src/a.css" "$(cat "$R/scv/journal/.lead-files" 2>/dev/null)"
O="$(hook "$R" s1 "a.css 의 색을 파랑으로")"
has "T8 다음 말의 글에 그 파일이 보인다" "고치는 파일: src/a.css" "$O"
has "T8 겹치는 말이면 그 에이전트에게 이어 말한다" "새로 띄우지 않고 그 에이전트 하나에게 이어 말하고" "$O"

# ---------- T9. 요약 뒤에도 같은 글 ----------
R="$(new_repo t9)"; hook "$R" s1 "고쳐줘" >/dev/null
for src in compact clear resume; do has "T9 $src 뒤 — 맡기는 글이 실린다" "도구를 쓰는 일은 모두 에이전트가" "$(start "$R" s1 "$src")"; done
hasnt "T9 처음 여는 세션에는 싣지 않는다 — 첫 말에 실린다" "[SCV 지휘]" "$(start "$R" s1 startup)"
R="$(new_repo t9off '{"SCV_LEAD":"off"}')"
hasnt "T9 끄면 요약 뒤에도 없다" "[SCV 지휘]" "$(start "$R" s1 compact)"

echo "test-lead-handover: $pass 통과 · $failc 실패"
[[ "$failc" == 0 ]]
