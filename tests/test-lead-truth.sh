#!/usr/bin/env bash
# test-lead-truth.sh — 지휘 장부는 실제로 일어난 일을 적고, 계획 없이 맡긴 에이전트도 허가를 받는다.
# 계획 20261217-wookiya1364-lead-pane-shows-what-happened 의 T3–T6 · T9–T11 · T14. 창에 그리는 T1 · T2 · T7 · T8 · T12 는 대시보드의 시험이 본다.
# 지우기 명령은 글로만 넘긴다 — 이 시험은 그 명령을 하나도 실행하지 않는다.
set -uo pipefail
CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LEAD="$CORE/scripts/lead.sh"
MP="$CORE/scripts/model-prompting.sh"
GUARD="$CORE/template/hooks/guard.sh"
FIX="$CORE/tests/fixtures/model-prompting"
# 임시 폴더의 판정을 보는 시험이라 시스템 임시 폴더 안이어야 한다 — TMPDIR 이 다른 곳이면 /tmp 를 쓴다
case "${TMPDIR:-/tmp}/" in /tmp/*|/private/tmp/*|/var/folders/*|/private/var/folders/*) ;; *) TMPDIR=/tmp ;; esac
WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-truth.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT
WORK="$(cd "$WORK" && pwd -P)"
pass=0; failc=0
ok()  { echo "ok $1"; pass=$((pass + 1)); }
bad() { echo "✖ $1" >&2; failc=$((failc + 1)); }
eq()  { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 — 기대 [$2] 실제 [$3]"; fi; }
has() { if grep -qF -- "$2" <<<"$3"; then ok "$1"; else bad "$1 — [$2] 가 없다"; fi; }
hasnt() { if grep -qF -- "$2" <<<"$3"; then bad "$1 — [$2] 가 있다"; else ok "$1"; fi; }

T=$'\t'; NL=$'\n'; P=20261215-demo-lead
unset CLAUDE_CODE_SESSION_ID SCV_LEAD SCV_LEAD_BUNDLE SCV_ASK_MODE 2>/dev/null || true
export CLAUDE_PLUGIN_ROOT="$CORE" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_AUTHOR_NAME="Hook User" SCV_TODAY=2026-12-15
cp -R "$FIX/guides" "$WORK/guides"
{ cat "$FIX/profile.env"; printf 'SCV_PROMPTING_GUIDES=%s\nSCV_AUTO_PROMPT_TAGS=machine-event\nSCV_CHOICE_TOOL=PickTool\nSCV_LEAD_AGENT_TOOL=Agent\n' "$WORK/guides"; } > "$WORK/on.env"
{ cat "$FIX/profile.env"; printf 'SCV_PROMPTING_GUIDES=%s\nSCV_CHOICE_TOOL=PickTool\n' "$WORK/guides"; } > "$WORK/nokey.env"
export SCV_HOST_PROFILE="$WORK/on.env"
# shellcheck disable=SC1091
source "$CORE/scripts/lib/lead.sh"

new_repo() {  # <이름> → 저널과 계획 하나가 있는 저장소
  local d="$WORK/$1"; mkdir -p "$d/scv/journal" "$d/scv/promote/$P" "$d/src"
  (cd "$d" && git init -q . 2>/dev/null)
  printf 'a\n' > "$d/src/a.txt"; printf '# 데모\n' > "$d/scv/promote/$P/PLAN.md"
  printf '%s' "$d"
}
lead() { local d="$1"; shift; (cd "$d" && bash "$LEAD" "$@" 2>/dev/null); }
ledger() { cat "$1/scv/journal/.lead-ledger" 2>/dev/null || true; }
kinds() { ledger "$1" | grep -c "^$2${T}" || true; }
launch_hook() {  # <저장소> <세션> <에이전트> <맡긴 글> [맡긴 일의 이름]
  (cd "$1" && jq -cn --arg s "$2" --arg a "$3" --arg p "$4" --arg d "${5:-맡긴 일}" \
    '{session_id:$s,tool_name:"Agent",tool_input:{description:$d,prompt:$p},tool_response:{status:"async_launched",agentId:$a}}' \
    | bash "$CORE/template/hooks/on-agent-launch.sh" 2>/dev/null)
}
end_hook() {  # <저장소> <세션> <에이전트> [마지막 말]
  (cd "$1" && jq -cn --arg s "$2" --arg a "$3" --arg m "${4:-}" '{session_id:$s,agent_id:$a,last_assistant_message:$m}' \
    | bash "$CORE/template/hooks/on-agent-end.sh" 2>/dev/null)
}
msg_hook() {  # <저장소> <훅 입력 JSON> → 종료 코드
  (cd "$1" && printf '%s' "$2" | bash "$CORE/template/hooks/on-agent-message.sh" >/dev/null 2>&1); printf '%s' "$?"
}
resumed() {  # <세션> <에이전트> <제목> <글> → 끝난 에이전트를 깨운 말의 훅 입력
  jq -cn --arg s "$1" --arg a "$2" --arg m "$3" --arg t "$4" \
    '{session_id:$s,tool_name:"SendMessage",tool_input:{to:$a,summary:$m,message:$t},tool_response:{success:true,message:("Resuming agent " + $a),resumedAgentId:$a,pin:{id:$a}}}'
}
queued() {  # <세션> <받는 이름> <에이전트> <제목> <글> → 도는 에이전트에게 보낸 말의 훅 입력
  jq -cn --arg s "$1" --arg n "$2" --arg a "$3" --arg m "$4" --arg t "$5" \
    '{session_id:$s,tool_name:"SendMessage",tool_input:{to:$n,summary:$m,message:$t},tool_response:{success:true,queuedForAgent:true,pin:{id:$a}}}'
}
gate_bash() {  # <저장소> <세션> <명령> [에이전트] → 셸 판정 훅의 출력
  (cd "$1" && jq -cn --arg c "$1" --arg s "$2" --arg m "$3" --arg a "${4:-}" \
     '{cwd:$c,session_id:$s,tool_name:"Bash",tool_input:{command:$m}} + (if $a == "" then {} else {agent_id:$a} end)' \
     | SCV_GUARD_STATE="$WORK/gstate" SCV_GUARD_RULE_B=off SCV_GUARD_SCRIPTS="$CORE/scripts" SCV_GUARD_MODE=gate-bash bash "$GUARD" 2>/dev/null)
}
denied() { grep -q '"permissionDecision":"deny"' <<<"$1"; }

echo "test-lead-truth: $CORE"

# ---------- T6. 스쳐 나온 계획과 단계는 맡은 것이 아니다 ----------
G=20261217-demo-guide; H=20261217-demo-host; SL="$G$NL$H"
eq "T6 괄호 안의 계획 이름 · 다른 곳의 N단계 → 없음" "" "$(scv_lead_launch_guess "장부에 made($G) 줄이 있다. 화면에는 \"맡은 범위: 7단계\" 라고 나온다. 원인을 찾아라." "$SL")"
eq "T6 계획 이름 뒤 다른 줄의 N단계는 단계가 아니다" "$G${T}-" "$(scv_lead_launch_guess "계획: $G.${NL}끝나면 7단계를 끝으로 알린다." "$SL")"
eq "T6 계획 <이름> 의 4~6단계" "$G${T}4-6" "$(scv_lead_launch_guess "계획 $G 의 4~6단계를 맡는다." "$SL")"
eq "T6 <이름> 의 7단계" "$G${T}7" "$(scv_lead_launch_guess "$G 의 7단계" "$SL")"
eq "T6 계획 <이름> 의 4 · 6단계" "$G${T}4,6" "$(scv_lead_launch_guess "계획 $G 의 4 · 6단계" "$SL")"
eq "T6 계획 이름이 없는 글 → 없음" "" "$(scv_lead_launch_guess "4~6단계의 그림을 찾아라" "$SL")"
eq "T6 폴더로 적은 계획" "$H${T}2,3,5" "$(scv_lead_launch_guess "scv/promote/$H/ 의 2, 3, 5단계" "$SL")"
eq "T6 폴더 안의 파일을 읽으라는 글도 그 계획의 일이다" "$H${T}-" "$(scv_lead_launch_guess "먼저 scv/promote/$H/PLAN.md 를 읽는다." "$SL")"
eq "T6 따옴표로 감싼 이름" "$G${T}3" "$(scv_lead_launch_guess "계획 \`$G\` 3단계" "$SL")"
eq "T6 맡긴 꼴이 앞에 온 계획이 이긴다(스쳐 나온 것은 건너뛴다)" "$H${T}1" "$(scv_lead_launch_guess "앞 일($G)과 달리 이번은 계획 $H 의 1단계다. 계획 $G 는 읽지 않는다." "$SL")"
eq "T6 이름이 더 긴 다른 계획은 아니다" "" "$(scv_lead_launch_guess "계획 $G-two 의 1단계" "$SL")"
# 기록 명령 꼴(이름 --step N)로 적힌 계획 — 계획 20261222-wookiya1364-plan-code-match 의 T20
eq "맞추기 T20 이름 --step N 은 맡은 계획과 단계다" "$G${T}10" "$(scv_lead_launch_guess "릴리스를 준비한다. 기록: progress $G --step 10 (고친 파일 이름도)" "$SL")"
eq "맞추기 T20 사이에 다른 값이 있어도 읽는다" "$G${T}3" "$(scv_lead_launch_guess "progress $G --state doing --step 3 --note x" "$SL")"
eq "맞추기 T20 따옴표 · = 꼴" "$G${T}3" "$(scv_lead_launch_guess "progress \"$G\" --step=3" "$SL")"
eq "맞추기 T20 같은 계획의 두 단계" "$G${T}3,4" "$(scv_lead_launch_guess "progress $G --step 3 다음 progress $G --step 4, 다시 $G --step 3" "$SL")"
eq "맞추기 T20 서로 다른 계획이 둘이면 정하지 않는다" "" "$(scv_lead_launch_guess "progress $G --step 3 또는 progress $H --step 1" "$SL")"
eq "맞추기 T20 단계 없이 맡긴 계획은 --step 의 단계를 쓴다" "$G${T}5" "$(scv_lead_launch_guess "계획: $G.${NL}기록: progress $G --step 5" "$SL")"
eq "맞추기 T20 적힌 단계(11단계)가 --step 보다 먼저다" "$G${T}11" "$(scv_lead_launch_guess "계획: $G 11단계. 문제: progress $G --step 10 이 있었다" "$SL")"
eq "맞추기 T20 단계 없이 가리킨 계획과 --step 의 계획이 다르면 정하지 않는다" "" "$(scv_lead_launch_guess "먼저 scv/promote/$H/PLAN.md 를 읽는다. 기록: progress $G --step 5" "$SL")"
eq "맞추기 T20 번호가 없으면 맡은 것이 아니다" "" "$(scv_lead_launch_guess "progress $G --step <번호>" "$SL")"
eq "맞추기 T20 이름이 더 긴 다른 계획의 --step 은 아니다" "" "$(scv_lead_launch_guess "progress $G-two --step 2" "$SL")"
eq "맞추기 T20 참고로 언급한 이름은 --step 의 계획이 아니다" "$H${T}2" "$(scv_lead_launch_guess "장부에 made($G) 줄이 있다. progress $H --step 2" "$SL")"
R="$(new_repo t6)"
launch_hook "$R" s1 A "대시보드가 made($P) 를 보여 주고 \"7단계\" 라고 한다. 원인을 찾아라."
eq "T6 띄움 훅 — 스쳐 나온 계획이면 임시 일로 적는다" 1 "$(ledger "$R" | grep -c "^launch${T}[0-9]*${T}s1${T}A${T}temp-20261215-1${T}-${T}맡긴 일${T}")"

# ---------- T3. 이어 시킨 말이 장부에 남는다 ----------
eq "T3 끝난 에이전트를 깨운 말" "A${T}resumed${T}시험까지 고치기" "$(scv_lead_message_fact true A A yes "시험도 고쳐라" "시험까지 고치기")"
eq "T3 도는 에이전트에게 보낸 말" "A${T}queued${T}시험까지 고치기" "$(scv_lead_message_fact true A builder "" "시험도 고쳐라" "시험까지 고치기")"
eq "T3 제목이 없으면 글의 첫 줄" "A${T}queued${T}시험도 고쳐라" "$(scv_lead_message_fact true "" A "" $'\n- 시험도 고쳐라\n둘째 줄' "")"
eq "T3 실패한 보내기 → 없음" "" "$(scv_lead_message_fact false A A yes "시험도 고쳐라" "제목")"
eq "T3 종류 — 다시 맡김" resume "$(scv_lead_kind "다시 맡김")"
R="$(new_repo t3)"
launch_hook "$R" s1 A "그림을 찾아라" "그림 찾기"; launch_hook "$R" s1 B "계획 $P 의 1~2단계" "첫 묶음"
end_hook "$R" s1 A "찾았음"
BEFORE="$(ledger "$R")"
C="$(msg_hook "$R" "$(resumed s1 A "표까지 만들기" "표도 만들어라")")$(msg_hook "$R" "$(queued s1 builder B "색은 파랑" "색을 파랑으로")")"
eq "T3 새 줄 2개" 2 "$(kinds "$R" resume)"
eq "T3 깨운 말 — 처음 맡긴 계획 · 묶음과 말의 제목" 1 "$(ledger "$R" | grep -c "^resume${T}[0-9]*${T}s1${T}A${T}temp-20261215-1${T}-${T}resumed${T}-${T}표까지 만들기$")"
eq "T3 도는 에이전트에게 보낸 말" 1 "$(ledger "$R" | grep -c "^resume${T}[0-9]*${T}s1${T}B${T}$P${T}1-2${T}queued${T}-${T}색은 파랑$")"
AFTER="$(ledger "$R")"
C="$C$(msg_hook "$R" '{"session_id":"s1","tool_name":"SendMessage","tool_input":{"to":"A","summary":"x","message":"y"},"tool_response":{"success":false,"message":"no agent"}}')"
C="$C$(msg_hook "$R" "$(resumed s1 Z "모르는 상대" "말")")"
C="$C$(msg_hook "$R" "$(resumed s1 A "에이전트가 보낸 말" "말" | jq -c '. + {agent_id:"B"}')")"
C="$C$(msg_hook "$R" 'not json')$(msg_hook "$R" '')"
eq "T3 실패 · 장부에 없는 상대 · 에이전트가 보낸 말 · 읽을 수 없는 입력은 장부를 바꾸지 않는다" "$AFTER" "$(ledger "$R")"
eq "T3 훅의 종료 코드는 모두 0" 0000000 "$C"
eq "T3 앞의 줄은 그대로다(덧붙이기만 한다)" "$BEFORE" "$(ledger "$R" | head -n "$(grep -c . <<<"$BEFORE")")"
eq "T3 장부의 줄은 모두 9칸" 0 "$(ledger "$R" | awk -F'\t' 'NF != 9' | grep -c .)"
R2="$(new_repo t3off)"; printf '{"SCV_LEAD":"off"}\n' > "$R2/scv/scv_settings.json"; ledger "$R" > "$R2/scv/journal/.lead-ledger"
msg_hook "$R2" "$(resumed s1 A "꺼짐" "말")" >/dev/null
eq "T3 지휘를 끈 프로젝트는 적지 않는다" "$(ledger "$R")" "$(ledger "$R2")"
R2="$(new_repo t3none)"; msg_hook "$R2" "$(resumed s1 A "장부 없음" "말")" >/dev/null
[[ ! -e "$R2/scv/journal/.lead-ledger" ]] && ok "T3 장부가 없으면 만들지 않는다" || bad "T3 장부가 없는데 만들었다"

# ---------- T4. 다시 돈 뒤의 끝도 적힌다 ----------
R="$(new_repo t4)"
launch_hook "$R" s1 A "그림을 찾아라" "그림 찾기"
end_hook "$R" s1 A "첫째 끝"
eq "T4 끝난 뒤에는 도는 에이전트가 아니다" 0 "$(lead "$R" turn --session s1 | grep -c "도는 에이전트: A")"
msg_hook "$R" "$(resumed s1 A "표까지 만들기" "표도 만들어라")" >/dev/null
eq "T4 다시 맡긴 동안 매 턴 글에 도는 에이전트로 나온다(맡은 일 그대로)" 1 "$(lead "$R" turn --session s1 | grep -c "도는 에이전트: A · 맡은 일: 그림 찾기")"
end_hook "$R" s1 A "둘째 끝"
end_hook "$R" s1 A "셋째 끝"
end_hook "$R" s1 A "셋째 끝"
eq "T4 끝 줄 3개 — 스스로 깨어난 뒤의 끝도, 같은 말의 끝은 한 번만" "첫째 끝 둘째 끝 셋째 끝" "$(ledger "$R" | awk -F'\t' '$1 == "end" { printf "%s%s", s, $9; s = " " }')"
eq "T4 훅이 적은 끝에는 표시가 있다" 3 "$(ledger "$R" | grep -c "^end${T}.*${T}auto${T}-${T}")"
msg_hook "$R" "$(resumed s1 A "한 번 더" "한 번 더")" >/dev/null; end_hook "$R" s1 A "셋째 끝"
eq "T4 다시 맡긴 뒤의 끝은 말이 같아도 적는다" 4 "$(kinds "$R" end)"
end_hook "$R" s1 Q "모르는 에이전트"; end_hook "$R" s2 A "다른 세션"
eq "T4 장부에 없는 에이전트 · 다른 세션의 끝은 적지 않는다" 4 "$(kinds "$R" end)"
ROWS="launch${T}1${T}s1${T}A${T}$P${T}4${T}일${T}-${T}auto"
eq "T4 닫힌 에이전트의 끝은 적지 않는다" "" "$(scv_lead_end_fact "$ROWS${NL}close${T}2${T}s1${T}A${T}$P${T}4${T}-${T}-${T}-" A "끝")"
eq "T4 다시 맡긴 뒤에도 맡은 계획과 단계는 처음의 것" "worker${T}A${T}$P${T}4${T}일${T}1${T}running" "$(scv_lead_ledger_state "$ROWS${NL}end${T}2${T}s1${T}A${T}$P${T}4${T}auto${T}-${T}끝${NL}resume${T}3${T}s1${T}A${T}$P${T}4${T}resumed${T}-${T}말")"

# ---------- T5. 넘기는 명령으로 보낸 말은 두 번 세지 않는다 ----------
eq "T5 넘기는 명령의 글은 routed" "A${T}routed${T}제목" "$(scv_lead_message_fact true A A yes "[SCV 지휘 · 추가] 하던 단계를 마친 뒤 이어서 한다: 색" "제목")"
eq "T5 허가를 전하는 글도 routed" "A${T}routed${T}제목" "$(scv_lead_message_fact true A A yes "허가됨(push) — 사람의 답: 해도 됨 — 이 허가는 이 일 한 번에만 쓰인다." "제목")"
R="$(new_repo t5)"; launch_hook "$R" s1 A "계획 $P 의 1~2단계"
SAY="$(lead "$R" route "scv/promote/$P" --session s1 --kind add --note "색을 파랑으로" | sed -n 's/^SAY: //p')"
msg_hook "$R" "$(queued s1 A A "색" "$SAY")" >/dev/null
eq "T5 전달 1개 · 다시 돈다는 줄 1개(routed)" "1 1" "$(kinds "$R" forward) $(ledger "$R" | grep -c "^resume${T}.*${T}routed${T}")"

# ---------- T9. 계획 없이 맡긴 에이전트의 푸시 · 삭제는 허가를 받는다 ----------
R="$(new_repo t9)"; launch_hook "$R" s1 A "그림을 찾아라"; RP="$(new_repo t9plan)"; launch_hook "$RP" s1 A "계획 $P 의 1단계"
gc() { lead "$1" gate-cmd --session s1 --agent A --cwd "$1" --command "$2"; }
n=0; same=0
for c in "git push origin main" "gh pr create --fill" "gh release create v1" "rm src/a.txt"; do
  O="$(gc "$R" "$c")"; [[ "$O" == *"멈추고 보고하라"* ]] && n=$((n + 1)) || echo "      막히지 않음: $c"
  [[ "$O" == "$(gc "$RP" "$c")" ]] && same=$((same + 1))
done
eq "T9 막힘 4번" 4 "$n"
eq "T9 계획이 있는 에이전트에게 나오는 글과 같다" 4 "$same"
eq "T9 되돌릴 수 있는 명령은 지나간다" "" "$(gc "$R" "bash tests/run.sh")$(gc "$R" "git commit -m 'git push 는 나중에'")"
O="$(gate_bash "$R" s1 "git push origin main" A)"; denied "$O" && ok "T9 셸 판정 훅에서도 막힌다" || bad "T9 셸 판정 훅이 지나감 [$O]"
printf '%s\n' '{"type":"derived-from","sessions":[{"id":"s1"}]}' > "$R/tr.jsonl"
has "T9 비운 뒤의 새 세션에서 온 호출도 막힌다" "멈추고 보고하라" "$(lead "$R" gate-cmd --session s7 --agent A --transcript "$R/tr.jsonl" --command "git push origin main")"

# ---------- T10. 허락이 적히면 한 번 지나간다 ----------
lead "$R" row stop --session s1 --agent A --act push
O="$(lead "$R" row permit --session s1 --agent A --act push --answer "올려도 됨")"
has "T10 답이 없으면 허가가 적히지 않는다" "허가를 적지 않음" "$O"
W="$(lead "$R" turn --session s1 | grep '^허가를 기다리는 일')"
eq "T10 기다리는 일은 매 턴 글에 — 계획이 없으면 빈 계획을 적지 않는다" "허가를 기다리는 일: A · push" "$W"
TD="$(cd "$R" && bash "$MP" session --session s1 2>/dev/null | sed -n 's/^TURN_DIR: //p')"; [[ -n "$TD" ]] || TD="scv/journal/.help-turns/s1"
[[ "$TD" == /* ]] || TD="$R/$TD"; mkdir -p "$TD"; printf 'x' > "$TD/.help-answered"
O="$(lead "$R" row permit --session s1 --agent A --act push --answer "올려도 됨")"
has "T10 답이 오면 허가가 적힌다" "허가됨(push) — 사람의 답: 올려도 됨" "$O"
eq "T10 허가 1개" 1 "$(kinds "$R" permit)"
has "T10 다른 일은 그 허가로 지나가지 않는다" "멈추고 보고하라" "$(gc "$R" "gh pr create --fill")"
eq "T10 첫 푸시는 지나간다" "" "$(gc "$R" "git push origin main")"
has "T10 둘째 푸시는 막힌다" "멈추고 보고하라" "$(gc "$R" "git push origin main")"

# ---------- T14. 자기 임시 폴더의 삭제는 허가 없이 지나간다 ----------
MY=aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee; OT=11111111-2222-3333-4444-555555555555
R="$(new_repo t14)"; TMPA="$WORK/area"; S="$TMPA/$MY/scratch"
mkdir -p "$S/mine/sub" "$S/with space" "$S/other-wt/src" "$TMPA/$OT/scratch/x"
ln -s "$R" "$S/link"; ln -s "$R/src" "$S/mine/into"; printf 'x\n' > "$S/mine/a.log"
launch_hook "$R" "$MY" A "그림을 찾아라"; launch_hook "$R" "$MY" B "다른 일"
printf 'B\t%s\n' "$S/other-wt/src/x.sh" > "$R/scv/journal/.lead-files"
BEFORE="$(ledger "$R")"
go() {  # <이름> <명령> [있는 폴더] — 허가 없이 지나가야 한다
  local o; o="$(lead "$R" gate-cmd --session "$MY" --agent A --cwd "${3:-$R}" --command "$2")"
  [[ -z "$o" ]] && ok "T14 지나감 — $1" || bad "T14 지나감 — $1: 막힘"
}
no() {  # <이름> <명령> [있는 폴더] — 허가를 받아야 한다
  local o; o="$(lead "$R" gate-cmd --session "$MY" --agent A --cwd "${3:-$R}" --command "$2")"
  [[ "$o" == *"멈추고 보고하라"* ]] && ok "T14 막힘 — $1" || bad "T14 막힘 — $1: 지나감"
}
go "글자 그대로의 폴더" "rm -rf $S/mine"
go "따옴표로 감싼 파일 둘" "rm -f \"$S/mine/a.log\" '$S/mine/b.log'"
go "버리는 자리가 붙은 명령" "rm -rf $S/mine 2>/dev/null || true"
go "같은 명령에서 정한 변수" "S=$S; rm -rf \"\$S/mine\" \"\${S}/mine2\""
go "변수로 정한 폴더를 또 변수로" "S=$S${NL}D=\"\$S/mine\"${NL}rm -rf \"\$D\""
go "마지막 이름의 별표" "rm -rf $S/mine/*"
go "이름이 앞에 있는 별표" "rm -f $S/run-*.log"
go "임시 폴더로 옮긴 뒤의 지우기" "cd $S/mine && rm -rf sub a.log"
go "있는 폴더가 임시 폴더일 때" "rm -rf ./sub" "$S/mine"
go "링크 자체를 지우기(가리키는 곳은 그대로다)" "rm $S/link"
go "아직 없는 폴더" "mkdir -p $S/new/deep && rm -rf $S/new/deep"
go "지우기 뒤의 다른 명령" "rm -rf $S/mine; ls $S"
no "윗 폴더로 밖" "rm -rf $S/mine/../../../../x"
no "윗 폴더가 섞이면 안이어도" "rm -rf $S/mine/../mine"
no "링크를 지나 밖" "rm -rf $S/link/src"
no "링크 끝의 빗금(가리키는 곳의 안)" "rm -rf $S/link/"
no "링크 안의 별표" "rm -rf $S/mine/into/*"
no "빗금이 뒤따르는 별표" "rm -rf $S/mine/*/"
no "가운데 별표" "rm -rf $S/*/src"
no "점으로 시작하는 별표" "rm -rf $S/mine/.*"
no "프로젝트를 가리키는 변수" "S=$R; rm -rf \"\$S/src\""
no "두 번 정한 변수" "S=$S; S=$R; rm -rf \"\$S/src\""
no "반복문이 바꾸는 변수" "S=$S; for S in $R; do ls; done; rm -rf \"\$S/src\""
no "정하지 않은 변수" "rm -rf \"\$NOPE/mine\""
no "명령 치환으로 정한 변수" "S=\$(cat where); rm -rf \"\$S/mine\""
no "명령 치환" "rm -rf \$(cat list)"
no "가운데의 변수" "rm -rf $S/\$X"
no "같은 명령에서 만든 링크" "ln -s $R $S/fresh && rm -rf $S/fresh/src"
no "중괄호" "rm -rf $S/{mine,link/src}"
no "프로젝트 안의 파일" "rm src/a.txt"
no "프로젝트 안의 파일이 섞임" "rm -rf $S/mine src/a.txt"
no "프로젝트 전체 · 그 윗폴더" "rm -rf $R"
no "시스템 폴더" "rm -rf /usr/local/share/x"
no "임시 폴더 자체" "rm -rf /tmp"
no "임시 폴더의 모두" "rm -rf /tmp/*"
no "옮기기가 실패하면 프로젝트에서 지운다" "cd $S/mine; rm -rf src"
no "괄호 안에서만 옮긴 폴더" "(cd $S/mine && ls) && rm -rf src"
no "세션 폴더 자체" "rm -rf $TMPA/$MY"
no "세션의 임시 폴더 전체" "rm -rf $S"
no "세션의 임시 폴더 전체를 별표로" "rm -rf $S/*"
no "여러 세션의 윗폴더" "rm -rf $TMPA"
no "다른 세션의 폴더" "rm -rf $TMPA/$OT/scratch/x"
no "도는 다른 에이전트가 고친 폴더" "rm -rf $S/other-wt"
no "푸시가 섞임" "rm -rf $S/mine && git push origin main"
no "다른 지우기가 섞임" "rm -rf $S/mine && git clean -fd"
eq "T14 장부는 바뀌지 않는다(허가를 쓴 줄도 없다)" "$BEFORE" "$(ledger "$R")"
O="$(gate_bash "$R" "$MY" "rm -rf $S/mine" A)"; denied "$O" && bad "T14 셸 판정 훅 — 자기 임시 폴더가 막힘 [$O]" || ok "T14 셸 판정 훅 — 자기 임시 폴더는 지나간다"
end_hook "$R" "$MY" B "끝"
go "끝난 에이전트가 남긴 폴더" "rm -rf $S/other-wt"
eq "T14 지울 허가가 있어도 윗 폴더로 나가는 임시 경로는 덮지 않는다" "" "$(scv_lead_delete_covered "rm notes/c.txt /tmp/../usr/x" "grant${T}A${T}notes/c.txt" A /r /r)"

# ---------- 맞추기 T23. 커밋 글(여기 문서)은 명령이 아니다 — 계획 20261222-wookiya1364-plan-code-match ----------
R="$(new_repo m23)"; launch_hook "$R" s1 A "커밋 글을 넘긴다"
H="git commit -q -F - <<'EOF'"
free() { eq "맞추기 T23 지나감 — $1" "" "$(gc "$R" "$2")"; }
held() { local o; o="$(gc "$R" "$2")"; [[ "$o" == *"되돌릴 수 없는 일(${3:-delete})"* ]] && ok "맞추기 T23 막음 — $1" || bad "맞추기 T23 막음 — $1: [$o]"; }
# 2026-12-22 에 거절당한 바로 그 명령(폴더 이름을 줄이고 함께 쓴 이의 이름만 바꿨다)
REAL="cd /w/wt; git diff | grep '^+' | grep -c '/Users/'; git branch --show-current; git config user.email >/dev/null && git add core/scripts/lib/lead.sh core/scripts/record.sh scv/core/catalog/pure && git commit -q -F - <<'EOF'
fix: 임시로 맡긴 일을 남의 계획 · 끝난 계획에 붙이지 않고, 맡긴 글의 \"이름 --step 번호\"를 계획으로 읽는다

- 고친 파일의 이름이 맞는 계획에만 붙인다. 낱말만 겹치면 자동 계획을 만든다.
- 같은 낱말은 한 번만 세고, 셋 이상의 계획에 나오는 낱말과 흔한 파일 이름은 세지 않는다.

Co-Authored-By: Helper Bot <bot@example.com>
EOF
git log --oneline -1; git status --short"
free "거절당한 커밋 명령 그대로" "$REAL"
O="$(gate_bash "$R" s1 "$REAL" A)"; denied "$O" && bad "맞추기 T23 셸 판정 훅 — 거절당한 커밋이 막힘 [$O]" || ok "맞추기 T23 셸 판정 훅 — 거절당한 커밋이 지나간다"
free "글머리표로 시작하는 메모" "cat > /tmp/note.md <<'EOF'${NL}- 하나${NL}- 둘${NL}EOF"
free "커밋 글의 줄이 지우는 명령을 말함" "git add -A && $H${NL}rm -rf src 를 막는다${NL}git reset --hard 도${NL}EOF"
free "커밋 글이 푸시를 말함 · 큰따옴표 · --file" "git -C /w commit --file=- <<\"MSG\"${NL}git push 를 막는다${NL}MSG${NL}git status --short"
free "커밋 둘" "$H${NL}rm a${NL}EOF${NL}git add \"b c\"${NL}$H${NL}git clean -fd${NL}EOF"
held "여기 문서 앞의 진짜 지우기" "rm -rf src; $H${NL}- 글${NL}EOF"
held "같은 줄 앞의 진짜 지우기" "git add -A && rm src/a.txt && $H${NL}- 글${NL}EOF"
held "여기 문서 뒤의 진짜 지우기" "$H${NL}- 글${NL}EOF${NL}rm -rf src"
held "뒤의 진짜 푸시" "$H${NL}- 글${NL}EOF${NL}git push origin main" push
held "글 속의 다른 낱말 줄은 끝이 아니다" "$H${NL} EOF${NL}EOF${NL}git clean -fd${NL}EOF"
held "bash 로 들어가는 글" "bash <<'EOF'${NL}rm -rf src${NL}EOF"
held "sh -s 로 들어가는 글" "sh -s <<EOF${NL}git reset --hard${NL}EOF"
held "스크립트 파일을 만들어 돌림" "cat > x.sh <<'EOF'${NL}rm -rf src${NL}EOF${NL}bash x.sh"
held "커밋과 셸이 섞임" "$H${NL}- 글${NL}EOF${NL}bash <<'EOF'${NL}rm -rf src${NL}EOF"
held "따옴표 없는 끝 낱말(글 안에서 명령 치환이 돈다)" "git commit -F - <<EOF${NL}rm -rf src${NL}EOF"
held "주석으로 막은 커밋 줄 — 다음 줄은 진짜 명령" "# $H${NL}rm -rf src${NL}EOF"
held "여러 줄 따옴표 안의 커밋 줄" "echo \"${NL}$H${NL}\"; rm -rf src${NL}EOF"
held "다른 여기 문서 안의 커밋 줄" "cat <<'A'${NL}$H${NL}A${NL}rm -rf src${NL}EOF"
held "git 이라는 함수" "git() { bash; }${NL}$H${NL}rm -rf src${NL}EOF"
held "git 이라는 별명" "alias git=bash${NL}$H${NL}rm -rf src${NL}EOF"
held "커밋 글을 다시 셸로 보냄" "$H${NL}rm -rf src${NL}EOF${NL}git log -1 --format=%B | sh"
held "커밋 글을 명령으로 꺼냄" "$H${NL}rm -rf src${NL}EOF${NL}eval \"\$(git log -1 --format=%B)\""
held "커밋 글을 파일로 꺼내 돌림" "$H${NL}rm -rf src${NL}EOF${NL}git log -1 --format=%B > x.sh; sh x.sh"
held "커밋 글이 남는 파일을 셸로 돌림" "$H${NL}rm -rf src${NL}EOF${NL}bash .git/COMMIT_EDITMSG"
held "커밋이 아닌 git 명령" "git hash-object -w --stdin <<'EOF'${NL}rm -rf src${NL}EOF"
held "끝나지 않은 글" "$H${NL}rm -rf src"
held "이어 쓴 줄(역빗금)" "bash \\${NL}$H${NL}rm -rf src${NL}EOF"

# ---------- T11. 다른 길은 그대로다 ----------
R="$(new_repo t11)"
eq "T11 지휘 기록이 없는 프로젝트 — 막지 않는다" "" "$(gc "$R" "git push origin main")"
launch_hook "$R" s1 A "그림을 찾아라"
O="$(gate_bash "$R" s1 "git push origin main")"; denied "$O" && bad "T11 본 세션의 푸시가 막힘 [$O]" || ok "T11 본 세션 자신의 푸시는 이 허가로 막지 않는다"
eq "T11 에이전트 도구가 없는 호스트 — 막지 않는다" "" "$(SCV_HOST_PROFILE="$WORK/nokey.env" gc "$R" "git push origin main")"
three() { { lead "$1" state --session s1; echo --; lead "$1" scope --session s1 --agent "$2"; echo --; lead "$1" recap --session s1; } | sed "s|$1||g"; }
msg_hook "$R" "$(queued s1 A A "이어서" "말")" >/dev/null; end_hook "$R" s1 A "끝"; msg_hook "$R" "$(resumed s1 A "또" "말")" >/dev/null
eq "T11 임시 일만 있는 장부 — 상태 · 범위 · 비운 뒤의 글은 장부가 없을 때와 같다" "$(three "$(new_repo t11none)" A)" "$(three "$R" A)"
launch_hook "$R" s1 B "또 다른 일"; end_hook "$R" s1 A "끝 하나"; end_hook "$R" s1 B "끝 둘"
hasnt "T11 끝난 임시 일 둘을 전용 세션에 맡기라고 하지 않는다" "전용 세션]" "$(lead "$R" turn --session s1)"
printf '{"SCV_LEAD":"off"}\n' > "$R/scv/scv_settings.json"
eq "T11 지휘를 끈 프로젝트 — 막지 않는다" "" "$(gc "$R" "git push origin main")"

# ---------- T15. "끝 보고 없이 두 번 끝났다"는 정말 그럴 때만 ----------
# 끝남 줄의 까닭에 결과를 말한 글이 있으면 끝 보고를 한 것이다. 말없이 끊겼거나 멈췄다고 말한 것만 센다.
two_ends() {  # <이름> <첫 에이전트의 마지막 말> <둘째 에이전트의 마지막 말> → 매 턴 글
  local d; d="$(new_repo "$1")"
  lead "$d" row launch --session s1 --agent A --plan "$P" --steps 4 --scope "가"; end_hook "$d" s1 A "$2"
  lead "$d" row launch --session s1 --agent B --plan "$P" --steps 4 --scope "나"; end_hook "$d" s1 B "$3"
  lead "$d" turn --session s1
}
RETRY="에이전트가 끝 보고 없이 두 번 끝났다"
hasnt "T15 둘 다 결과를 말하고 끝났으면 안내가 없다" "$RETRY" "$(two_ends t15a "원인을 찾았습니다." "고쳤습니다.")"
hasnt "T15 하나만 말없이 끝났으면 안내가 없다" "$RETRY" "$(two_ends t15b "원인을 찾았습니다." "")"
hasnt "T15 고친 것을 말한 글 속의 실패 · 막힘은 못 끝냄이 아니다" "$RETRY" "$(two_ends t15c "실패하던 시험 둘을 고쳤습니다." "막힌 곳을 풀고 끝냈습니다.")"
has "T15 둘 다 말없이 끊겼으면 전처럼 안내한다" "$RETRY" "$(two_ends t15d "" "")"
has "T15 둘 다 멈췄다고 말했으면 전처럼 안내한다" "$RETRY" "$(two_ends t15e "화면 조작이 필요해 멈춤" "멈춤. 도구가 끊겼습니다.")"
# 기다리느라 말없이 멈췄다가 다시 돌아 결과를 말했다 — 마지막 끝으로 본다
R="$(new_repo t15f)"
for w in A B; do lead "$R" row launch --session s1 --agent "$w" --plan "$P" --steps 4 --scope "가"; end_hook "$R" s1 "$w" ""; done
has "T15 둘이 말없이 끝난 때에는 안내한다" "$RETRY" "$(lead "$R" turn --session s1)"
end_hook "$R" s1 A "다 했습니다."
hasnt "T15 하나가 다시 돌아 결과를 말하면 안내가 사라진다" "$RETRY" "$(lead "$R" turn --session s1)"
R="$(new_repo t15g)"
for w in A B; do lead "$R" row launch --session s1 --agent "$w" --plan "$P" --steps 4 --scope "가"; end_hook "$R" s1 "$w" ""; done
msg_hook "$R" "$(resumed s1 A "이어서" "말")" >/dev/null
hasnt "T15 하나를 다시 깨웠으면 도는 동안 안내가 없다" "$RETRY" "$(lead "$R" turn --session s1)"
end_hook "$R" s1 A ""
has "T15 깨운 것이 또 말없이 끝나면 다시 안내한다" "$RETRY" "$(lead "$R" turn --session s1)"

# ---------- T16. 끝 훅이 끊겨 빠진 끝 줄은 뒤에 채운다 — 도는 에이전트는 건드리지 않는다 ----------
# 시각은 모두 지어낸 옛 시각이다(장부의 100초, 기록 파일의 1970년) — 실제 시간을 재지 않는다.
said() { printf '{"type":"assistant","timestamp":"1970-01-01T00:%s.250Z","message":{"stop_reason":"%s","content":[{"type":"%s","text":"%s"}]}}\n' "$1" "$2" "$3" "$4"; }
told() { printf '{"type":"user","isMeta":true,"timestamp":"1970-01-01T00:%s.250Z","message":{"content":"%s"}}\n' "$1" "$2"; }
note() { printf '{"type":"attachment","timestamp":"1970-01-01T00:%s.250Z","attachment":{"type":"%s"}}\n' "$1" "$2"; }
OVER="$(said 05:00 end_turn text "소품을 고쳤습니다.")"
left() { scv_lead_left_end "$1" 1000 100; }
eq "T16 스스로 마친 글이 마지막이면 끝난 것이다" "300${NL}소품을 고쳤습니다." "$(left "$OVER")"
eq "T16 끊긴 훅의 자취가 뒤에 있어도 끝난 것이다" "300${NL}소품을 고쳤습니다." "$(left "$OVER$NL$(note 05:10 hook_cancelled)$NL$(note 05:11 prompt_snapshot)")"
eq "T16 끝부분의 첫 줄이 잘려 있어도 읽는다" "300${NL}소품을 고쳤습니다." "$(left "tamp\":1}$NL$OVER")"
eq "T16 도구를 부른 채면 도는 중이다" "" "$(left "$(said 05:00 tool_use text "고칩니다")")"
eq "T16 끝 대조가 되돌려 보냈으면 도는 중이다" "" "$(left "$OVER$NL$(told 05:07 "Stop hook feedback: 기록을 적어라")")"
eq "T16 새 말을 받았으면 도는 중이다" "" "$(left "$OVER$NL$(told 08:00 "이어서 표도")")"
eq "T16 줄에 선 말이 있으면 끝났다고 하지 않는다" "" "$(left "$OVER$NL$(note 05:10 queued_command)")"
eq "T16 막은 훅의 자취가 있으면 끝났다고 하지 않는다" "" "$(left "$OVER$NL$(note 05:10 hook_blocking_error)")"
eq "T16 모르는 줄이 뒤에 있으면 끝났다고 하지 않는다" "" "$(left "$OVER$NL{\"type\":\"api-request\"}")"
eq "T16 끝난 지 60초가 안 됐으면 기다린다(끝 훅이 대조하는 중일 수 있다)" "" "$(scv_lead_left_end "$OVER" 360 100)"
eq "T16 마지막으로 일을 받기 전의 끝은 이번 일의 끝이 아니다" "" "$(scv_lead_left_end "$OVER" 1000 300)"
row() { printf '%s\t%s\ts1\t%s\t%s\t-\t%s\t-\t%s\n' "$@"; }
R="$(new_repo t16)"; TR="$WORK/t16-log/s2.jsonl"; mkdir -p "$WORK/t16-log/s1/subagents" "$WORK/t16-log/s2/subagents"; : > "$TR"
L="$R/scv/journal/.lead-ledger"; TP=temp-20261215-1
{ for a in A B C D E; do row launch 100 "$a" "$TP" "맡긴 일 $a" auto; done
  row end 150 A "$TP" auto "첫 끝"; row resume 200 A "$TP" resumed "소품 고치기"
  row launch 100 늪 "$P" "늪 고치기" -; row launch 101 F "$P" "늪 고치기" auto
  printf 'adopt\t210\ts2\t-\t-\t-\t-\t-\ts1\n'; } > "$L"
awk -F'\t' -v OFS='\t' -v p="$P" '$1 == "launch" && $5 == p { $6 = "4" } { print }' "$L" > "$L.x" && mv "$L.x" "$L"
logs() { cat > "$WORK/t16-log/$1/subagents/agent-$2.jsonl"; }
{ told 03:20 "소품을 고쳐라"; printf '%s\n' "$OVER"; note 05:10 hook_cancelled; } | logs s1 A
{ said 05:00 tool_use text "고칩니다"; } | logs s1 B
{ printf '%s\n' "$OVER"; told 05:07 "Stop hook feedback: 기록을 적어라"; } | logs s1 C
printf '%s\n' "$OVER" | logs s1 D; told 06:00 "비운 뒤에 받은 말" | logs s2 D; touch -t 202001010000 "$WORK/t16-log/s1/subagents/agent-D.jsonl"
said 05:30 end_turn text "늪을 고쳤습니다." | logs s1 F
BEFORE="$(ledger "$R")"
lead "$R" fill-ends --session s2 --transcript "$TR"
NEW="$(ledger "$R" | tail -n +"$(( $(grep -c . <<<"$BEFORE") + 1 ))")"
eq "T16 빠진 끝 줄만 실제로 끝난 시각으로 채운다(기록 파일이 없는 E 도 그대로 둔다)" \
  "end${T}300${T}s2${T}A${T}$TP${T}-${T}auto${T}-${T}소품을 고쳤습니다.${NL}end${T}330${T}s2${T}늪${T}$P${T}4${T}auto${T}-${T}늪을 고쳤습니다." "$NEW"
eq "T16 앞의 줄은 그대로다" "$BEFORE" "$(ledger "$R" | head -n "$(grep -c . <<<"$BEFORE")")"
AFTER="$(ledger "$R")"; lead "$R" fill-ends --session s2 --transcript "$TR"
eq "T16 다시 불러도 두 번 적지 않는다" "$AFTER" "$(ledger "$R")"
lead "$R" fill-ends --session other --transcript "$TR"; lead "$R" fill-ends --session s2
eq "T16 다른 세션 · 기록 자리를 모르면 아무것도 적지 않는다" "$AFTER" "$(ledger "$R")"
R2="$(new_repo t16off)"; printf '{"SCV_LEAD":"off"}\n' > "$R2/scv/scv_settings.json"; printf '%s\n' "$BEFORE" > "$R2/scv/journal/.lead-ledger"
lead "$R2" fill-ends --session s2 --transcript "$TR"
eq "T16 지휘를 끈 프로젝트는 적지 않는다" "$BEFORE" "$(ledger "$R2")"
# 훅 셋이 뒤에서 부른다 — 훅은 기다리지 않으므로, 여기서만 줄이 생길 때까지 잠깐씩 다시 본다
hook_fills() {  # <이름> <훅> <훅 입력에 더할 칸(JSON)>
  local d i; d="$(new_repo "$1")"; printf '%s\n' "$BEFORE" > "$d/scv/journal/.lead-ledger"
  (cd "$d" && jq -cn --arg t "$TR" --argjson more "$3" '{session_id:"s2",transcript_path:$t} + $more' | bash "$CORE/template/hooks/$2" >/dev/null 2>&1)
  for ((i = 0; i < 300; i++)); do [[ "$(kinds "$d" end)" -ge 3 ]] && break; sleep 0.1; done
  eq "T16 $2 이 빠진 끝 줄을 채우게 한다" 3 "$(kinds "$d" end)"
}
hook_fills t16p on-user-prompt.sh '{"prompt":"어디까지 됐어?"}'
hook_fills t16s on-session-start.sh '{"source":"resume"}'
hook_fills t16e on-stop.sh '{"last_assistant_message":"끝"}'

# ---------- T17. 일을 마쳤는데 계획의 단계만 "시작"으로 남은 에이전트는 증거가 있을 때만 닫힌다 ----------
# 에이전트마다 단계 하나씩: A 뒤의 이가 시작만 적음 · B 스스로 끝을 적은 뒤 남이 다시 엶 · C 증거 없음 · D 못 끝냈다고 말함 · E 막힘 · F 이미 끝 · G 뒤의 이가 끝을 적음 · H 확인 기다림만 적음
R="$(new_repo t17)"; TR="$WORK/t17-log/s1.jsonl"; mkdir -p "$WORK/t17-log/s1/subagents" "$R/scv/promote/p17"; : > "$TR"
L="$R/scv/journal/.lead-ledger"
{ printf -- '---\ntitle: t\nstatus: testing\n---\n# t\n\n## Suggested path\n\n'
  for n in 1 2 3 4 5 6 7 8; do printf '%s. 일 %s\n' "$n" "$n"; done; printf '\n## 변경 이력\n\n'
  for n in 1 2 3 4 7 8; do printf -- '- **2026-12-22 진행** — %s단계 시작: x\n' "$n"; done
  printf -- '- **2026-12-22 진행** — 5단계 막힘: x\n- **2026-12-22 진행** — 6단계 끝: x\n'; } > "$R/scv/promote/p17/PLAN.md"
srow() { printf '%s\t%s\ts1\t%s\tp17\t%s\t%s\t-\t%s\n' "$@"; }
wrote() { printf '{"type":"user","timestamp":"1970-01-01T00:%s.250Z","message":{"content":[{"type":"tool_result","content":"%s"}]}}\n' "$1" "$2" >> "$WORK/t17-log/s1/subagents/agent-$3.jsonl"; }
{ n=0; for a in A B C D E F G H; do n=$((n + 1)); srow launch 100 "$a" "$n" "일 $a" auto; done
  srow end 200 A 1 auto "그림을 넣었습니다."; srow end 200 B 2 auto "고쳤습니다."; srow end 200 C 3 auto "고쳤습니다."
  srow end 200 D 4 auto "도구가 없어 끝내지 못했습니다."; srow end 200 E 5 auto "고쳤습니다."; srow end 200 F 6 auto "고쳤습니다."; srow end 200 G 7 auto "고쳤습니다."; srow end 200 H 8 auto "고쳤습니다."
  srow launch 300 N - "이어서" auto; srow end 400 N - auto "마저 넣었습니다. 나머지는 아직입니다."
  srow launch 300 M - "이어서" auto; srow end 400 M - auto "마저 했습니다."; } > "$L"
for a in A C D E G; do wrote 02:30 "PROGRESS: p17 (1단계 doing: x)" "$a"; done
wrote 02:30 "PROGRESS: scv/promote/p17 (2단계 done: x)" B
wrote 02:30 "PROGRESS: p17 (8단계 review: x)" H
wrote 02:30 "PROGRESS: p17 (5단계 done: x)" E
wrote 02:30 "PROGRESS: other (3단계 done: x)" C
wrote 01:00 "PROGRESS: p17 (3단계 done: 이번 일을 받기 전의 것)" C
wrote 06:00 "PROGRESS: p17 (1단계 doing: x)" N; wrote 06:10 "PROGRESS: p17 (4단계 doing: x)" N; wrote 06:20 "PROGRESS: p17 (7단계 done: x)" M
BEFORE="$(ledger "$R")"; PLAN_WAS="$(cat "$R/scv/promote/p17/PLAN.md")"
lead "$R" fill-ends --session s1 --transcript "$TR"
eq "T17 그 단계에 끝 기록이 있던 것만 닫는다(시작 · 확인 기다림 기록으로는 닫지 않는다)" \
  "close${T}200${T}s1${T}B${T}p17${T}-${T}auto${T}-${T}2단계의 끝을 스스로 적음${NL}close${T}200${T}s1${T}G${T}p17${T}-${T}auto${T}-${T}7단계의 끝은 M 가 적음" \
  "$(ledger "$R" | tail -n +"$(( $(grep -c . <<<"$BEFORE") + 1 ))")"
eq "T17 계획의 단계는 고치지 않는다" "$PLAN_WAS" "$(cat "$R/scv/promote/p17/PLAN.md")"
hasnt_closed="$(scv_lead_ledger_state "$(ledger "$R")" | grep -c '^closed' || true)"
eq "T17 닫힘 줄은 단계가 끝났다는 말이 아니다" 0 "$hasnt_closed"
AFTER="$(ledger "$R")"; lead "$R" fill-ends --session s1 --transcript "$TR"
eq "T17 다시 불러도 두 번 적지 않는다" "$AFTER" "$(ledger "$R")"
# 끝 기록이 있어도 마지막 말이 다 마친 말이 아니면 닫지 않는다 — 갈래가 적힌 줄도, 첫 줄뿐인 옛 줄도
not_over() {  # <증거 칸> <끝 글> → 닫힘 줄의 수
  { srow launch 100 B 2 "일 B" auto; printf 'end\t200\ts1\tB\tp17\t2\tauto\t%s\t%s\n' "$1" "$2"; } > "$L"
  lead "$R" fill-ends --session s1 --transcript "$TR"; kinds "$R" close
}
eq "T17 다 마친 말이면 닫는다" 1 "$(not_over - "고쳤습니다.")"
eq "T17 끝에서 물은 일(said:ask)은 닫지 않는다" 0 "$(not_over said:ask "안 셋을 그렸습니다.")"
for w in "앞의 둘을 넣었습니다. 나머지는 아직입니다." "녹화가 뒤에서 돌고 있습니다." "안 셋을 그렸습니다. 어느 안으로 할지 정해 주세요."; do eq "T17 옛 줄: $w" 0 "$(not_over - "$w")"; done

# ---------- T18. 마지막 말이 다 마친 말이 아니면 끝 줄에 그 갈래를 적는다 — 긴 글의 끝에서 물은 것도 ----------
kind_of() { scv_lead_said_kind "$1"; }
for w in "앞의 두 장을 넣었습니다. 나머지는 아직입니다." "아직 끝난 것이 아닙니다." "절반만 했습니다."; do eq "T18 남았다: $w" "said:left" "$(kind_of "$w")"; done
for w in "녹화가 뒤에서 돌고 있습니다." "빌드가 끝나기를 기다리는 중입니다."; do eq "T18 기다린다: $w" "said:wait" "$(kind_of "$w")"; done
for w in "안 셋을 그렸습니다. 어느 안으로 할지 정해 주세요." "사용자가 골라야 합니다." "올려도 되는지 알려 주시면 올리겠습니다."; do eq "T18 묻는다: $w" "said:ask" "$(kind_of "$w")"; done
for w in "그림 셋을 넣고 화면으로 확인했습니다. 배포는 아직 하지 않았습니다." "막혔던 곳을 풀고 끝냈습니다." "남아 있던 옛 이름을 모두 바꿨습니다."; do eq "T18 마쳤다: $w" "" "$(kind_of "$w")"; done
for w in "표를 고쳤습니다. 남은 일은 없습니다." "다 했습니다. 남은 것 없음." "더 할 일은 없습니다." "기다리는 것은 없습니다. 끝났습니다." "아직 남은 일이 없고 표도 맞습니다." "다 넣었습니다. 결정이 필요한 것은 없습니다." "다 했습니다.${NL}뒤에서 도는 명령은 없습니다." "All done. Nothing remains."; do eq "T18 없다는 말은 마친 말이다: $w" "" "$(kind_of "$w")"; done
eq "T18 조건이 붙은 없다: 기다린다" "said:wait" "$(kind_of "녹화가 끝날 때까지 할 일은 없습니다.")"
for w in "소리 말고는 남은 일이 없습니다." "막힌 것은 없습니다. 나머지는 아직입니다." "빌드가 끝나면 남은 일은 없습니다."; do eq "T18 조건이 붙거나 다른 것이 남은 없다: $w" "said:left" "$(kind_of "$w")"; done
for w in "화면 쪽은 남은 일이 없습니다. 서버 쪽은 남았습니다." "고쳤습니다. 시험이 남았습니다." "고쳤습니다. 확인이 남아 있습니다." "다 했습니다. 남은 일은 배포뿐입니다." "넣었습니다. 서버 쪽은 못 했습니다." "고쳤습니다. 배포는 아직 남아있습니다." "고쳤습니다. 남은 건 배포입니다." "고쳤습니다. 시험 기록 정리가 남았습니다." "시험을 돌리지 못했습니다." "고쳤습니다. 배포에 실패했습니다." "작업을 중단했습니다." "고쳤습니다. 남은 단계는 시험입니다." "중단: 배포 권한 없음" "고쳤습니다. 배포가 막힘 (권한 없음)" "Fixed it. Only the deploy is left."; do eq "T18 확인 · 시험 · 서버 · 배포도 남았으면 남은 것이다: $w" "said:left" "$(kind_of "$w")"; done
for w in "고쳤습니다. 어느 쪽인지 답해 주세요." "고쳤습니다. 결정 필요."; do eq "T18 묻는다: $w" "said:ask" "$(kind_of "$w")"; done
for w in "고쳤습니다. 서버에는 아직 올리지 않았습니다." "고쳤습니다. 시험 결과가 폴더에 남아 있습니다.""옛 이름이 남았던 표를 고치고 확인했습니다."; do eq "T18 덧붙인 말은 마친 말이다: $w" "" "$(kind_of "$w")"; done
eq "T18 가운데의 덧붙임은 끝남을 막지 않는다" "" "$(kind_of "다 넣었습니다.${NL}- 소리는 아직 없습니다${NL}- 사진: a.png")"
R="$(new_repo t18)"; launch_hook "$R" s1 A "안 그리기"; launch_hook "$R" s1 B "표 고치기"
long="안 셋을 그렸습니다.${NL}$(printf -- '- 자세한 설명 줄입니다\n%.0s' $(seq 1 300))${NL}다음 행동: 어느 안으로 할지 정해 주세요."
end_hook "$R" s1 A "$long"; end_hook "$R" s1 B "표를 고쳤습니다."
eq "T18 끝 줄의 증거 칸에 갈래가, 까닭 칸에 첫 줄이 있다" "A${T}said:ask${T}안 셋을 그렸습니다.${NL}B${T}-${T}표를 고쳤습니다." "$(ledger "$R" | awk -F'\t' -v OFS='\t' '$1 == "end" { print $4, $8, $9 }')"

# ---------- T19. 저절로 생겨 단계가 없는 계획은 에이전트의 끝에 맞춰 닫히고, 일이 다시 가면 열린다 ----------
state_of() { sed -n 's/^status: //p' "$1/PLAN.md" 2>/dev/null | head -n 1; }
R="$(new_repo t19)"; launch_hook "$R" s1 A "소리 파일을 고쳐라"
(cd "$R" && bash "$CORE/scripts/record.sh" edit-first --session s1 --agent A src/x.txt >/dev/null 2>&1)
AP="$R/scv/promote/20261215-auto-A"
eq "T19 계획 없이 맡은 에이전트가 코드를 고치면 단계 없는 계획이 생긴다" "draft 0" "$(state_of "$AP") $(grep -cE '^[0-9]+\. ' "$AP/PLAN.md")"
end_hook "$R" s1 A "소리를 고쳤습니다."
eq "T19 그 에이전트가 끝나면 계획도 완료가 된다" "done" "$(state_of "$AP")"
msg_hook "$R" "$(resumed s1 A "표도" "표도 고쳐라")" >/dev/null
eq "T19 일이 다시 가면 다시 열린다" "draft" "$(state_of "$AP")"
end_hook "$R" s1 A "표를 고쳤습니다. 그림 둘이 남았습니다."
eq "T19 할 일을 남기고 끝나면 열린 채 남는다" "draft" "$(state_of "$AP")"
launch_hook "$R" s1 B "$P 의 4단계를 맡는다"; PLAN_WAS="$(cat "$R/scv/promote/$P/PLAN.md")"; end_hook "$R" s1 B "고쳤습니다."
eq "T19 사람이 쓴 계획은 끝 훅이 고치지 않는다" "$PLAN_WAS" "$(cat "$R/scv/promote/$P/PLAN.md")"
# 끝 훅이 끊겨 끝 줄이 빠졌으면, 그 줄을 채울 때 닫는다
R="$(new_repo t19f)"; TR="$WORK/t19-log/s1.jsonl"; AP="$R/scv/promote/20261215-auto-A"; mkdir -p "$WORK/t19-log/s1/subagents" "$AP"; : > "$TR"
printf -- '---\ntitle: t\nstatus: draft\norigin: auto\n---\n\n# t\n\n## 변경 이력\n\n- **2026-12-15 접수** — 맡긴 일\n  - 에이전트: A\n' > "$AP/PLAN.md"
{ row launch 100 A "$TP" "맡긴 일" auto; row made 110 A 20261215-auto-A - -; } > "$R/scv/journal/.lead-ledger"
printf '%s\n' "$OVER" > "$WORK/t19-log/s1/subagents/agent-A.jsonl"
lead "$R" fill-ends --session s1 --transcript "$TR"
eq "T19 빠진 끝 줄을 채울 때도 닫는다" "1 done" "$(kinds "$R" end) $(state_of "$AP")"

echo
echo "PASS $pass · FAIL $failc"
[[ "$failc" -eq 0 ]]
