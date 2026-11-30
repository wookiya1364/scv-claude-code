#!/usr/bin/env bash
# test-turn-record.sh — 대화 기록은 턴 끝 훅이 쓴다(계획 20261130-wookiya1364-help-rewrite-only 2 · 3단계, TESTS.md T2~T10 · T20).
#
# 왜: 대화 기록(scv/conversations/ 의 Turn 블록)을 모델이 턴마다 손으로 쓰던 것을 턴 끝 훅이 이미 있는 재료(턴 시작 때 저장된
# 사용자 글 · 등록된 다시 쓴 요청 · 선택 답 · 훅이 받는 마지막 답)로 쓴다. 여기서 보는 것:
#   순수부(종류 · 낱말 · 파일 고르기 · 번호 · 자르기 · 블록) · T2 사람의 턴 하나 · T3 새 세션은 새 파일 · T4 비운 뒤에도 같은 파일 ·
#   T5 비밀 값 가리기 · T6 긴 답 자르기 · T7 자동 알림 · 가벼운 턴 · 멈춘 턴 · T8 못 써도 막지 않고 다음 턴에 한 번 알림 ·
#   T9 선택 답 · T10 모델에게 기록을 쓰라는 지시가 없음 · T20 옛 판이 쓴 파일을 그대로 읽음 ·
#   그 밖: 막힌 멈춤은 답만 맡겨 두고 턴 끝에 블록 하나 · 하위 세션은 기록하지 않음 · 일반 대화를 끈 프로젝트 · 턴 검사를 끈 프로젝트.
# Run: bash core/tests/test-turn-record.sh   (맥 기본 셸로도: /bin/bash core/tests/test-turn-record.sh)
set -uo pipefail
unset SCV_STOP_MODE SCV_ASK_MODE SCV_LIGHT_TURN

CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIB="$CORE/scripts/lib/turn-record.sh"; REC="$CORE/scripts/turn-record.sh"; MP="$CORE/scripts/model-prompting.sh"
PROMPT_HOOK="$CORE/template/hooks/on-user-prompt.sh"; STOP_HOOK="$CORE/template/hooks/on-stop.sh"
START_HOOK="$CORE/template/hooks/on-session-start.sh"; CHOICE_HOOK="$CORE/template/hooks/on-choice-answer.sh"
FIX="$CORE/tests/fixtures/model-prompting"
command -v jq >/dev/null 2>&1 || { echo "jq 없음 — 이 검사는 jq 가 필요하다" >&2; exit 1; }
[[ -f "$LIB" && -f "$REC" ]] || { echo "turn-record 없음: $LIB" >&2; exit 1; }
# shellcheck source=../scripts/lib/turn-record.sh
source "$LIB"
PASS=0; FAIL=0; SKIP=0
ok()   { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✖ FAIL: $1"; FAIL=$((FAIL + 1)); }
skip() { echo "  – SKIP: $1"; SKIP=$((SKIP + 1)); }
eq()   { if [[ "$2" == "$3" ]]; then ok "$1"; else fail "$1 — 기대 [$3] 실제 [$2]"; fi; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-turnrec.XXXXXX")"
trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT
cp -R "$FIX/guides" "$WORK/guides"
{ cat "$FIX/profile.env"; printf 'SCV_PROMPTING_GUIDES=%s\nSCV_AUTO_PROMPT_TAGS=task-notification\n' "$WORK/guides"; } > "$WORK/profile.env"
export SCV_HOST_PROFILE="$WORK/profile.env" GIT_AUTHOR_NAME="Hook User"

NO_EXTRA='{}'   # 기본값을 변수로 둔다 — 옛 셸(3.2)은 ${2:-{…\}} 안의 닫는 괄호 앞 역슬래시를 글자로 남긴다
new_repo() {  # <이름> [더할 설정(JSON)] → 저장소 경로. 기록과 상관없는 검사 · 진단(답 모양 · 끝 보고 · 실물 보여 주기 · 매 턴 진단 · 반복 알아채기)은 끈다.
  local r="$WORK/$1"; mkdir -p "$r/scv/journal"
  (cd "$r" && git init -q 2>/dev/null) || true
  jq -n --argjson x "${2:-$NO_EXTRA}" '{SCV_LANG:"korean", SCV_ANSWER_LINT:"off", SCV_FINISH_REPORT:"off", SCV_SHOW_REAL:"off", SCV_GEAR_DETECT:"off"} + $x' > "$r/scv/scv_settings.json"
  printf '%s' "$r"
}
tr_turn() {  # <파일> <사용자 글> [답 글] — 대화 기록 파일에 턴 하나를 덧붙인다
  jq -cn --arg t "$2" '{type:"user",message:{content:$t}}' >> "$1"
  [[ -z "${3:-}" ]] || jq -cn --arg t "$3" '{type:"assistant",message:{content:[{type:"text",text:$t}]}}' >> "$1"
}
prompt() {  # <저장소> <세션> <사용자 글> → 매 턴 훅 출력
  (cd "$1" && jq -cn --arg p "$3" --arg s "$2" '{prompt:$p,session_id:$s}' | CLAUDE_PLUGIN_ROOT="$CORE" bash "$PROMPT_HOOK" 2>/dev/null || true)
}
register() {  # <저장소> <세션> <다시 쓴 요청>
  (cd "$1" && printf 'scope | - | 변경 없음 — 시험\nrewrite | - | %s\n' "$3" | bash "$MP" register --model vendor-model-a --session "$2" >/dev/null 2>&1 || true)
}
stop() {  # <저장소> <세션> <대화 기록 파일> <마지막 답> [계속 중 true|false] → 종료 훅 출력. 종료 코드는 STOP_RC.
  local o
  o="$(cd "$1" && jq -cn --arg p "$3" --arg a "$4" --arg s "$2" --argjson act "${5:-false}" \
        '{transcript_path:$p,last_assistant_message:$a,session_id:$s,stop_hook_active:$act}' | CLAUDE_PLUGIN_ROOT="$CORE" bash "$STOP_HOOK" 2>/dev/null)"
  STOP_RC=$?
  printf '%s' "$o"
}
turn() {  # <저장소> <세션> <대화 기록 파일> <사용자 글> <다시 쓴 요청 — 빈 글이면 등록하지 않음> <답> — 사람의 턴 하나
  prompt "$1" "$2" "$4" >/dev/null
  [[ -z "$5" ]] || register "$1" "$2" "$5"
  tr_turn "$3" "$4" "$6"
  stop "$1" "$2" "$3" "$6" >/dev/null
}
convs() { ls "$1/scv/conversations" 2>/dev/null | grep -c '\.md$' || true; }
conv1() { ls "$1/scv/conversations"/*.md 2>/dev/null | head -n 1; }
blocks() { grep -c '^## Turn [0-9]' "$1" 2>/dev/null || true; }
lastblock() { awk '/^## Turn [0-9]/{b=""} {b=b $0 "\n"} END{printf "%s", b}' "$1"; }

echo "── [순수부] 종류 · 낱말 · 파일 고르기 · 번호 · 자르기 · 블록 ──"
eq "사용자 글과 다시 쓴 요청이 있으면 person" "$(scv_rec_turn_kind "버튼 추가" 0 "버튼을 추가한다")" person
eq "다시 쓴 요청이 없으면 light" "$(scv_rec_turn_kind "지금 뭐 해" 0 "")" light
eq "사용자 글이 없으면 auto" "$(scv_rec_turn_kind "" 0 "")" auto
eq "자동 입력 표시면 auto" "$(scv_rec_turn_kind "앞 턴 글" 1 "앞 턴 등록")" auto
S="$(scv_rec_slug "환불 버튼을 주문 화면에 추가해 달라" "feat/refund-button")"
eq "한글 요청은 둘째 글(가지 이름)의 낱말로" "$S" "feat-refund-button"
for t in "Add a refund button to the order screen" "환불 버튼을 주문 화면에 추가해 달라" "SCV 창의 PR 609 를 고친다" "x" ""; do
  S="$(scv_rec_slug "$t" "")"
  [[ "$S" =~ ^[a-z][a-z0-9]*(-[a-z][a-z0-9]*){2,4}$ ]] && ok "낱말 3~5개 · 소문자 · 붙임표: [$t] → $S" || fail "낱말 모양: [$t] → [$S]"
done
TB=$'s0\ta.md\t100\ns1\tb.md\t200'
eq "짝이 있으면 그 파일" "$(scv_rec_file_pick s1 "$TB" "" 300 20261130-170000 x-y-z)" $'b.md\t0'
eq "짝이 없으면 새 이름" "$(scv_rec_file_pick s2 "$TB" "" 300 20261130-170000 x-y-z)" $'20261130-170000-x-y-z.md\t1'
eq "이어받은 앞 세션의 파일" "$(scv_rec_file_pick s2 "$TB" "s1" 300 20261130-170000 x-y-z)" $'b.md\t0'
eq "앞 세션을 모르는 비움 → 가장 최근 파일" "$(scv_rec_file_pick s2 "$TB"$'\ns2\t@clear\t250' "" 300 20261130-170000 x-y-z)" $'b.md\t0'
eq "가장 최근 파일이 6시간보다 오래됐으면 새 파일" "$(scv_rec_file_pick s2 "$TB"$'\ns2\t@clear\t250' "" 90000 20261130-170000 x-y-z)" $'20261130-170000-x-y-z.md\t1'
eq "앞 세션을 아는데 그 세션의 기록이 없으면 새 파일" "$(scv_rec_file_pick s2 "$TB"$'\ns2\t@clear\t250' "s9" 300 20261130-170000 x-y-z)" $'20261130-170000-x-y-z.md\t1'
eq "빗금이 든 파일 이름은 버린다" "$(scv_rec_file_pick s1 $'s1\t../x.md\t200' "" 300 20261130-170000 x-y-z)" $'20261130-170000-x-y-z.md\t1'
eq "턴 제목이 없으면 1" "$(scv_rec_turn_number $'---\nslug: x\n---\n')" 1
eq "마지막 제목 + 1" "$(scv_rec_turn_number $'## Turn 1 — a\n글\n## Turn 12 — b\nprotocol: ab12cd34\n글')" 13
eq "한도 안의 글은 그대로" "$(scv_rec_trim "짧은 답" 65536 "(잘림)")" "짧은 답"
T="$(scv_rec_trim "가나다라마바사아자차" 20 "(cut)")"; eq "글자 가운데에서 자르지 않는다" "$T" $'가나다\n(cut)'
T="$(scv_rec_trim $'```\nabcdefghijklmnopqrstuvwxyz' 24 "(cut)")"; eq "열린 코드 블록을 닫는다" "$T" $'```\nabcdefghij\n```\n(cut)'
B="$(scv_rec_turn_block 4 2026-11-30T17:00:00+09:00 person "버튼 추가" "버튼을 추가한다" "" "추가함" "Host" korean)"
eq "블록 모양(사람의 턴)" "$B" $'## Turn 4 — 2026-11-30T17:00:00+09:00\n\n**User**: 버튼 추가\n\n**다시 쓴 요청**: 버튼을 추가한다\n\n**Host**: 추가함'
B="$(scv_rec_turn_block 9 t light "a" "" "" $'x\n## Turn 99 — y' "Host" korean)"
eq "답 안의 턴 제목 꼴 줄은 다음 번호를 흐리지 않는다" "$(scv_rec_turn_number "$B")" 10
eq "때 글의 시간대에 쌍점" "$(scv_rec_when "2026-11-30T17:00:00+0900")" "2026-11-30T17:00:00+09:00"
if [[ -f "$CORE/scripts/check-purity.sh" ]]; then
  OUT="$(bash "$CORE/scripts/check-purity.sh" "$LIB" 2>&1)"; grep -q '^OK  purity' <<<"$OUT" && ok "순수성 계약 통과" || fail "순수성: $(head -n 3 <<<"$OUT")"
fi

echo "── [T2] 사람의 턴 하나가 기록된다 ──"
R="$(new_repo t2)"; TR="$WORK/t2.jsonl"; mkdir -p "$R/scv/conversations"
F="$R/scv/conversations/20261101-100000-old-talk-file.md"
{ printf -- '---\nslug: old-talk-file\nstarted_at: 2026-11-01T10:00:00+09:00\nstatus: active\npromoted_to: null\n---\n'
  for n in 1 2 3; do printf '\n## Turn %s — 2026-11-01T10:0%s:00+09:00\nprotocol: ab12cd34\n\n**User**: 옛 글 %s\n\n**Fixture Host**: 옛 답 %s\n' "$n" "$n" "$n" "$n"; done
} > "$F"
cp "$F" "$WORK/t2.before"
printf 's1\t%s\t%s\n' "$(basename "$F")" "$(date +%s)" > "$R/scv/journal/.help-rec-sessions"
turn "$R" s1 "$TR" "환불 버튼을 추가해 줘" "환불 버튼을 주문 화면에 추가한다" "환불 버튼을 추가했음"
LB="$(lastblock "$F")"
eq "블록이 정확히 1개 늘었다" "$(blocks "$F")" 4
[[ "$LB" =~ ^"## Turn 4 — "[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}[+-][0-9]{2}:[0-9]{2} ]] && ok "제목은 ## Turn 4 — <때>" || fail "제목: $(head -n 1 <<<"$LB")"
grep -qx '\*\*User\*\*: 환불 버튼을 추가해 줘' <<<"$LB" && ok "**User** 줄에 사용자 글" || fail "User 줄: $LB"
grep -qx '\*\*다시 쓴 요청\*\*: 환불 버튼을 주문 화면에 추가한다' <<<"$LB" && ok "**다시 쓴 요청** 줄에 등록한 글" || fail "다시 쓴 요청 줄: $LB"
grep -qx '\*\*Fixture Host\*\*: 환불 버튼을 추가했음' <<<"$LB" && ok "호스트 이름 줄에 마지막 답" || fail "호스트 줄: $LB"
! grep -q '^protocol:' <<<"$LB" && ok "새 블록에 protocol: 줄이 없다" || fail "protocol 줄이 있다"
cmp -s "$WORK/t2.before" <(head -c "$(wc -c < "$WORK/t2.before" | tr -d ' ')" "$F") && ok "앞의 턴 1~3 은 바이트 그대로" || fail "앞부분이 바뀌었다"
eq "기록 파일은 하나 그대로" "$(convs "$R")" 1

echo "── [T3] 새 세션은 새 파일을 연다 ──"
R="$(new_repo t3)"; TR="$WORK/t3.jsonl"
turn "$R" sA "$TR" "환불 버튼 추가해 줘" "환불 버튼을 주문 화면에 추가해 달라" "추가했음"
F="$(conv1 "$R")"; N="$(basename "${F:-none}")"
eq "기록 파일이 하나 생겼다" "$(convs "$R")" 1
[[ "$N" =~ ^[0-9]{8}-[0-9]{6}-[a-z][a-z0-9]*(-[a-z][a-z0-9]*){2,4}\.md$ ]] && ok "파일 이름: 날짜-시각-낱말 3~5개(소문자 · 붙임표) — $N" || fail "파일 이름: $N"
H="$(head -n 6 "$F" 2>/dev/null)"
[[ "$(sed -n 1p <<<"$H")" == "---" && "$(sed -n 2p <<<"$H")" == "slug: ${N:16:${#N}-19}" && "$(sed -n 3p <<<"$H")" == started_at:\ 20* \
   && "$(sed -n 4p <<<"$H")" == "status: active" && "$(sed -n 5p <<<"$H")" == "promoted_to: null" && "$(sed -n 6p <<<"$H")" == "---" ]] \
  && ok "머리말: slug · started_at · status: active · promoted_to: null" || fail "머리말: $H"
eq "Turn 1 이 들어 있다" "$(blocks "$F")" 1
grep -q "^sA	$N	[0-9]*$" "$R/scv/journal/.help-rec-sessions" 2>/dev/null && ok "세션-파일 표에 짝이 적혔다" || fail "표: $(cat "$R/scv/journal/.help-rec-sessions" 2>/dev/null)"
turn "$R" sA "$TR" "색도 바꿔 줘" "환불 버튼의 색을 바꾼다" "바꿨음"
[[ "$(convs "$R")" == 1 && "$(blocks "$F")" == 2 ]] && grep -q '^## Turn 2 — ' "$F" && ok "같은 세션의 다음 턴은 같은 파일의 Turn 2" || fail "파일 $(convs "$R")개 · 블록 $(blocks "$F")개"
turn "$R" sB "$TR" "다른 세션의 요청" "다른 일을 한다" "했음"
eq "다른 세션은 다른 파일을 연다" "$(convs "$R")" 2

echo "── [T4] 비운 뒤에도 같은 파일에 이어 쓴다 ──"
start() {  # <저장소> <세션> <종류> [대화 기록 파일] → 세션 시작 훅 출력
  (cd "$1" && jq -cn --arg s "$2" --arg k "$3" --arg p "${4:-}" '{session_id:$s,source:$k} + (if $p == "" then {} else {transcript_path:$p} end)' \
     | CLAUDE_PLUGIN_ROOT="$CORE" bash "$START_HOOK" 2>/dev/null || true)
}
# (가) 호스트가 새 세션의 대화 기록 머리에 앞 세션 번호를 적는다(derived-from) — 세션 번호는 비우면 바뀐다
R="$(new_repo t4a)"; TR="$WORK/t4a.jsonl"
turn "$R" c1 "$TR" "첫 요청" "첫 일을 한다" "첫 답"; turn "$R" c1 "$TR" "둘째 요청" "둘째 일을 한다" "둘째 답"
F="$(conv1 "$R")"; TR2="$WORK/t4a-2.jsonl"
jq -cn '{type:"derived-from",sessionId:"c2",sessions:[{type:"session",id:"c1",via:"clear"}],v:1}' > "$TR2"
start "$R" c2 clear "$TR2" >/dev/null
turn "$R" c2 "$TR2" "비운 뒤 요청" "셋째 일을 한다" "셋째 답"
[[ "$(convs "$R")" == 1 && "$(blocks "$F")" == 3 ]] && grep -q '^## Turn 3 — ' "$F" && ok "(가) 새 세션 번호 + 앞 세션 표시: 같은 파일에 Turn 3 · 파일 수 그대로" || fail "(가) 파일 $(convs "$R")개 · 블록 $(blocks "$F")개"
# (나) 앞 세션을 알려 주지 않는 호스트 — 세션 시작 훅(종류 clear)이 남긴 표시로 가장 최근 파일을 잇는다
seed() {  # <저장소> <세션> — 두 턴이 기록된 파일과 그 세션의 짝을 놓는다((가)가 훅으로 만든 것과 같은 모양)
  mkdir -p "$1/scv/conversations"
  { scv_rec_frontmatter seeded-talk-file 2026-11-30T10:00:00+09:00; printf '\n'
    for n in 1 2; do printf '\n%s\n' "$(scv_rec_turn_block "$n" "2026-11-30T10:0$n:00+09:00" person "요청 $n" "일 $n 을 한다" "" "답 $n" "Fixture Host" korean)"; done
  } > "$1/scv/conversations/20261130-100000-seeded-talk-file.md"
  mkdir -p "$1/scv/journal"; printf '%s\t20261130-100000-seeded-talk-file.md\t%s\n' "$2" "$(date +%s)" >> "$1/scv/journal/.help-rec-sessions"
}
R="$(new_repo t4b)"; TR="$WORK/t4b.jsonl"; seed "$R" d1
F="$(conv1 "$R")"; TR2="$WORK/t4b-2.jsonl"; : > "$TR2"
start "$R" d2 clear "$TR2" >/dev/null
turn "$R" d2 "$TR2" "비운 뒤 요청" "셋째 일을 한다" "셋째 답"
[[ "$(convs "$R")" == 1 && "$(blocks "$F")" == 3 ]] && ok "(나) 앞 세션 표시가 없는 호스트: 같은 파일에 Turn 3 · 파일 수 그대로" || fail "(나) 파일 $(convs "$R")개 · 블록 $(blocks "$F")개"
# (다) 요약 · 다시 열기 — 세션 번호가 그대로다
R="$(new_repo t4c)"; TR="$WORK/t4c.jsonl"; seed "$R" e1
F="$(conv1 "$R")"
start "$R" e1 compact "$TR" >/dev/null; turn "$R" e1 "$TR" "요약 뒤 요청" "셋째 일을 한다" "셋째 답"
start "$R" e1 resume "$TR" >/dev/null; turn "$R" e1 "$TR" "다시 연 뒤 요청" "넷째 일을 한다" "넷째 답"
[[ "$(convs "$R")" == 1 && "$(blocks "$F")" == 4 ]] && ok "(다) 요약 · 다시 열기: 같은 파일에 Turn 3 · 4" || fail "(다) 파일 $(convs "$R")개 · 블록 $(blocks "$F")개"
# (라) 비우지 않은 새 세션(세션 시작 훅 없음)은 새 파일
turn "$R" e9 "$TR" "새 세션의 요청" "다른 일을 한다" "답"
eq "(라) 비우지 않은 새 세션은 새 파일" "$(convs "$R")" 2

echo "── [T5] 비밀 값은 기록에 닿지 않는다 ──"
R="$(new_repo t5)"; TR="$WORK/t5.jsonl"
turn "$R" s5 "$TR" "설정 보여 줘" "설정 값을 보인다" $'헤더는 Authorization 없이 Bearer abc.DEF-123456 이고\n키는 AKIAABCDEFGHIJKLMNOP 임'
F="$(conv1 "$R")"
[[ "$(grep -c 'abc.DEF-123456' "$F")" == 0 && "$(grep -c 'AKIAABCDEFGHIJKLMNOP' "$F")" == 0 ]] && ok "두 값을 찾으면 0건" || fail "비밀 값이 남았다"
[[ "$(grep -o '\[REDACTED\]' "$F" | wc -l | tr -d ' ')" -ge 2 ]] && ok "두 값 대신 [REDACTED]" || fail "[REDACTED] 가 모자라다: $(lastblock "$F")"

echo "── [T6] 긴 답은 한도에서 잘린다 ──"
R="$(new_repo t6)"; TR="$WORK/t6.jsonl"
LONG="$(head -c 66560 /dev/zero | tr '\0' 'k')"   # 한도(65,536)보다 1 KB 길다
turn "$R" s6 "$TR" "길게 답해 줘" "길게 답한다" "$LONG"
F="$(conv1 "$R")"; LB="$(lastblock "$F")"; ANS="${LB#*\*\*Fixture Host\*\*: }"
AB="$(printf '%s' "$ANS" | wc -c | tr -d ' ')"
(( AB <= 65537 )) && ok "블록의 답 부분이 한도 이하 (${AB}B)" || fail "답 부분 ${AB}B"
eq "잘림 표시가 정확히 1번" "$(grep -c '^(답이 길어 여기서 잘림)$' "$F")" 1
turn "$R" s6 "$TR" "짧게 답해 줘" "짧게 답한다" "짧은 답"
eq "한도보다 짧은 답에는 표시가 없다" "$(lastblock "$F" | grep -c '잘림' || true)" 0

echo "── [T7] 자동 알림 턴 · 가벼운 턴 · 멈춘 턴 ──"
R="$(new_repo t7)"; TR="$WORK/t7.jsonl"
turn "$R" s7 "$TR" "일을 시작해 줘" "일을 시작한다" "시작했음"
F="$(conv1 "$R")"
# (가) 사용자 입력 없이 시작한 턴 — 호스트가 보낸 알림
NOTE='<task-notification>배경 작업이 끝났다</task-notification>'
prompt "$R" s7 "$NOTE" >/dev/null; tr_turn "$TR" "$NOTE" "알림을 받아 결과를 정리했음"; stop "$R" s7 "$TR" "알림을 받아 결과를 정리했음" >/dev/null
LB="$(lastblock "$F")"
[[ "$(blocks "$F")" == 2 ]] && grep -qx '\*\*User\*\*: (자동 알림 — 사용자 입력 아님)' <<<"$LB" && ! grep -q '다시 쓴 요청' <<<"$LB" && grep -q '알림을 받아 결과를 정리했음' <<<"$LB" \
  && ok "(가) 자동 알림 턴: **User** 줄이 (자동 알림 — 사용자 입력 아님)" || fail "(가) $LB"
# (나) 가벼운 턴 — 도구도 등록도 없다
turn "$R" s7 "$TR" "지금 어디까지 했어?" "" "절반쯤 했음"
LB="$(lastblock "$F")"
[[ "$(blocks "$F")" == 3 ]] && grep -qx '\*\*User\*\*: 지금 어디까지 했어?' <<<"$LB" && ! grep -q '다시 쓴 요청' <<<"$LB" && grep -qx '\*\*Fixture Host\*\*: 절반쯤 했음' <<<"$LB" \
  && ok "(나) 가벼운 턴: 다시 쓴 요청 줄 없이 사용자 글과 답" || fail "(나) $LB"
# (다) 마지막 답이 없는 턴
prompt "$R" s7 "멈추고 기다려" >/dev/null; : > "$WORK/t7-empty.jsonl"; tr_turn "$WORK/t7-empty.jsonl" "멈추고 기다려"
stop "$R" s7 "$WORK/t7-empty.jsonl" "" >/dev/null
LB="$(lastblock "$F")"
[[ "$(blocks "$F")" == 4 ]] && grep -qx '\*\*User\*\*: 멈추고 기다려' <<<"$LB" && grep -qx '\*\*Fixture Host\*\*: (멈춤)' <<<"$LB" \
  && ok "(다) 답이 없는 턴: 사용자 글과 (멈춤) 한 줄" || fail "(다) $LB"
eq "턴 번호가 이어진다(1 2 3 4)" "$(grep -o '^## Turn [0-9]*' "$F" | tr -d '#Turn ' | tr '\n' ' ')" "1 2 3 4 "

echo "── [T8] 기록을 못 써도 세션은 막히지 않는다 ──"
if [[ "$(id -u)" == 0 ]]; then
  skip "관리자 계정 — 읽기 전용 폴더가 쓰기를 막지 않는다"
else
  R="$(new_repo t8)"; TR="$WORK/t8.jsonl"; mkdir -p "$R/scv/conversations"; chmod 555 "$R/scv/conversations"
  prompt "$R" s8 "기록 못 쓰는 턴" >/dev/null; register "$R" s8 "기록 폴더가 읽기 전용이다"; tr_turn "$TR" "기록 못 쓰는 턴" "답"
  O="$(stop "$R" s8 "$TR" "답")"
  [[ "$STOP_RC" == 0 && "$O" != *'"decision"'* ]] && ok "턴 끝 훅의 종료 코드 0 · 막지 않음" || fail "종료 코드 $STOP_RC [$O]"
  eq "기록 파일은 생기지 않았다" "$(convs "$R")" 0
  P1="$(prompt "$R" s8 "다음 턴")"; P2="$(prompt "$R" s8 "그다음 턴")"
  eq "다음 턴 글에 '지난 턴을 기록하지 못함' 한 줄" "$(grep -c '지난 턴을 기록하지 못함' <<<"$P1")" 1
  eq "그다음 턴에는 다시 나오지 않는다" "$(grep -c '지난 턴을 기록하지 못함' <<<"$P2" || true)" 0
  grep -rq '대화 기록을 쓰지 못함' "$R/scv/journal" 2>/dev/null && ok "저널에 한 줄이 남았다" || fail "저널 줄 없음"
  chmod 755 "$R/scv/conversations"
fi
# 가리기 필터가 실패하면 기록하지 않는다 — 필터를 실패하는 것으로 바꾼 스크립트 사본에서 직접 부른다
R="$(new_repo t8f)"; mkdir -p "$WORK/broken"; cp -R "$CORE/scripts" "$WORK/broken/scripts"
printf '#!/usr/bin/env bash\nexit 1\n' > "$WORK/broken/scripts/journal-append.sh"
mkdir -p "$R/scv/journal/.help-turns/s8f/.turn-plan"; printf 'ab12cd34' > "$R/scv/journal/.help-turns/s8f/.turn-plan/id"
printf '비밀이 든 요청' > "$R/scv/journal/.help-turns/s8f/.turn-plan/req"
(cd "$R" && printf '답' | bash "$WORK/broken/scripts/turn-record.sh" write --dir scv/journal/.help-turns/s8f --session s8f); RC=$?
[[ "$RC" == 0 && "$(convs "$R")" == 0 ]] && ok "필터 실패: 종료 코드 0 · 기록 파일에 아무것도 쓰지 않는다" || fail "필터 실패: rc=$RC 파일 $(convs "$R")개"
grep -q '지난 턴을 기록하지 못함(비밀 값 가리기 실패)' "$R/scv/journal/.help-turns/s8f/.help-rec-miss" 2>/dev/null && ok "필터 실패: 다음 턴 알림이 남았다" || fail "필터 실패 알림 없음"
grep -q '비밀 값 가리기 실패' "$R/scv/journal/.turn-record.log" 2>/dev/null && ok "필터 실패: 저널 폴더에 한 줄이 남았다" || fail "필터 실패 기록 줄 없음"

echo "── [T9] 선택 답이 턴 블록에 실린다 ──"
R="$(new_repo t9)"; TR="$WORK/t9.jsonl"
prompt "$R" s9 "어떻게 할지 물어봐 줘" >/dev/null; register "$R" s9 "두 가지를 묻고 진행한다"
(cd "$R" && jq -cn '{session_id:"s9",tool_response:{answers:{"어느 것으로 할까요?":"첫째 것","언제 할까요?":"지금 바로"}}}' \
   | CLAUDE_PLUGIN_ROOT="$CORE" bash "$CHOICE_HOOK" >/dev/null 2>&1 || true)
tr_turn "$TR" "어떻게 할지 물어봐 줘" "두 답대로 했음"; stop "$R" s9 "$TR" "두 답대로 했음" >/dev/null
F="$(conv1 "$R")"; LB="$(lastblock "$F")"
eq "**User** 줄 바로 뒤에 선택 답 2개가 기록된 차례대로" "$(grep -A2 '^\*\*User\*\*: ' <<<"$LB" | sed -n '2,3p')" $'→ (어느 것으로 할까요?) 첫째 것\n→ (언제 할까요?) 지금 바로'
turn "$R" s9 "$TR" "다음 요청" "다음 일을 한다" "했음"
eq "다음 턴에는 앞 턴의 선택 답이 실리지 않는다" "$(lastblock "$F" | grep -c '^→ ' || true)" 0

echo "── [T10] 모델에게 기록을 쓰라는 지시가 없다 ──"
R="$(new_repo t10)"; TR="$WORK/t10.jsonl"
P1="$(prompt "$R" s10 "로그인 버그 고쳐 줘")"; register "$R" s10 "로그인 버그를 고친다"; tr_turn "$TR" "로그인 버그 고쳐 줘" "고쳤음"; stop "$R" s10 "$TR" "고쳤음" >/dev/null
P2="$(prompt "$R" s10 "하나 더 고쳐 줘")"
F="$(conv1 "$R")"
eq "한 턴을 끝까지 돌린 뒤 블록은 1개만 늘어 있다" "$(blocks "$F")" 1
TEXTS="$WORK/t10-texts"; : > "$TEXTS"
for f in "$CORE/protocols"/*.md "$CORE/protocols/help"/*.md; do
  [[ "$f" == */legacy-migration.md ]] && continue   # 옛 폴더의 파일을 한 번 옮기는 글 — 턴 기록이 아니다
  cat "$f" >> "$TEXTS"; printf '\n' >> "$TEXTS"
done
printf '%s\n%s\n' "$P1" "$P2" >> "$TEXTS"
n=0
for pat in 'journal-append.sh" --redact-only' 'journal-append.sh --redact-only' '## Turn <N>' 'protocol: <fingerprint>' 'Append, never overwrite' \
           'append to the conversation file' 'Record the turn' 'to the turn block' '대화 파일에 이어 붙인다' 'help-nonce'; do
  c="$(grep -cF -- "$pat" "$TEXTS" || true)"
  [[ "$c" == 0 ]] || { n=$((n + c)); echo "      남은 지시: [$pat] ${c}곳"; }
done
eq "도움말 본문 · 갈래 글 · 다른 명령의 글 · 매 턴 글에 기록 지시 0건" "$n" 0
# 기록 규칙 글은 블록의 형식을 적는다(그래서 제목 꼴은 있다) — 모델이 돌릴 명령과 지문 줄은 없어야 한다.
grep -q '턴 끝 훅' "$CORE/contracts/recording.md" && grep -q '모델은 .*쓰지 않는다' "$CORE/contracts/recording.md" \
  && ! grep -qF -- '--redact-only' "$CORE/contracts/recording.md" && ! grep -qF 'protocol: <fingerprint>' "$CORE/contracts/recording.md" \
  && ok "기록 규칙: 턴 끝 훅이 쓰고 모델은 쓰지 않는다(모델이 돌릴 명령 없음)" || fail "기록 규칙 글이 옛 내용이다"
m=0; for f in "$CORE/protocols"/*.md; do grep -q '^## Recording' "$f" && ! grep -q 'contracts/recording.md' "$f" && m=$((m + 1)); done
eq "다른 명령의 Recording 절은 기록 규칙을 가리키기만 한다" "$m" 0

echo "── [T20] 옛 판이 쓴 기록 파일을 그대로 읽는다 ──"
R="$(new_repo t20)"; TR="$WORK/t20.jsonl"; mkdir -p "$R/scv/conversations"
F="$R/scv/conversations/20261101-090000-mixed-old-file.md"
{ printf -- '---\nslug: mixed-old-file\nstarted_at: 2026-11-01T09:00:00+09:00\nstatus: active\npromoted_to: null\n---\n'
  for n in 1 2 3; do printf '\n## Turn %s — 2026-11-01T09:0%s:00+09:00\nprotocol: ab12cd34\n\n**User**: 옛 글 %s\n\n**Fixture Host**: 옛 답 %s\n' "$n" "$n" "$n" "$n"; done
  for n in 4 5; do printf '\n## Turn %s — 2026-11-01T09:0%s:00+09:00\n\n**User**: 새 글 %s\n\n**Fixture Host**: 새 답 %s 끝말\n' "$n" "$n" "$n" "$n"; done
} > "$F"
printf 'm1\t%s\t%s\n' "$(basename "$F")" "$(date +%s)" > "$R/scv/journal/.help-rec-sessions"
O="$(start "$R" m1 clear "$TR")"
grep -q '새 답 5 끝말' <<<"$O" && ok "비운 뒤 이어받기에 마지막 턴의 글이 실린다" || fail "이어받기: $(tail -n 5 <<<"$O")"
turn "$R" m1 "$TR" "이어서 해 줘" "이어서 한다" "이어서 했음"
grep -q '^## Turn 6 — ' "$F" && [[ "$(blocks "$F")" == 6 ]] && ok "새 턴 번호는 6" || fail "턴 번호: $(grep '^## Turn' "$F" | tail -n 2)"
O="$(start "$R" m1 clear "$TR")"
grep -q '이어서 했음' <<<"$O" && ok "훅이 쓴 턴도 이어받기가 읽는다" || fail "훅이 쓴 턴이 이어받기에 없다"

echo "── [그 밖] 막힌 멈춤 · 하위 세션 · 일반 대화를 끈 프로젝트 · 턴 검사를 끈 프로젝트 ──"
# 막는 방식(SCV_STOP_MODE=block)에서 등록 없는 답은 막힌다 — 그 멈춤은 답만 맡겨 두고, 턴이 끝나는 멈춤에서 블록 하나에 함께 적는다
R="$(new_repo x1 '{"SCV_STOP_MODE":"block"}')"; TR="$WORK/x1.jsonl"
prompt "$R" sx "로그인 버그 고쳐 줘" >/dev/null; tr_turn "$TR" "로그인 버그 고쳐 줘" "첫 답: 고쳤음"
O="$(stop "$R" sx "$TR" "첫 답: 고쳤음")"
[[ "$O" == *'"decision":"block"'* && "$(convs "$R")" == 0 ]] && ok "막힌 멈춤: 아직 기록하지 않는다" || fail "막힌 멈춤: [$O] 파일 $(convs "$R")개"
register "$R" sx "로그인 버그를 고친다"
jq -cn '{type:"assistant",message:{content:[{type:"text",text:"> **다시 쓴 요청**: 로그인 버그를 고친다\n\n둘째 답: 등록했음"}]}}' >> "$TR"
stop "$R" sx "$TR" $'> **다시 쓴 요청**: 로그인 버그를 고친다\n\n둘째 답: 등록했음' true >/dev/null
F="$(conv1 "$R")"
[[ "$(blocks "$F")" == 1 ]] && grep -q '첫 답: 고쳤음' "$F" && grep -q '둘째 답: 등록했음' "$F" && ok "턴이 끝난 멈춤: 블록 하나에 두 답이 함께" || fail "막힌 뒤: 블록 $(blocks "${F:-/dev/null}")개"
# 사람 메시지를 받지 않은 세션(하위 세션)은 기록하지 않는다
R="$(new_repo x2)"; TR="$WORK/x2.jsonl"
turn "$R" lead "$TR" "일을 나눠 줘" "일을 나눈다" "나눴음"
tr_turn "$TR" "맡은 일" "하위 세션의 답"; stop "$R" sub1 "$TR" "하위 세션의 답" >/dev/null
F="$(conv1 "$R")"
[[ "$(convs "$R")" == 1 && "$(blocks "$F")" == 1 ]] && ! grep -q '하위 세션의 답' "$F" && ok "하위 세션의 답은 기록하지 않는다" || fail "하위 세션: 파일 $(convs "$R")개 · 블록 $(blocks "$F")개"
# 일반 대화를 SCV 로 다루지 않는 프로젝트(SCV_ALWAYS_ON=off): SCV 액션을 친 턴만 적는다
R="$(new_repo x3 '{"SCV_ALWAYS_ON":"off"}')"; TR="$WORK/x3.jsonl"
turn "$R" so "$TR" "그냥 하는 말" "" "그냥 하는 답"
eq "끈 프로젝트: 일반 대화는 적지 않는다" "$(convs "$R")" 0
# 명령 이름 머리는 호스트 설명 파일에서 읽는다 — 호스트에 맞게 펼친 사본에서는 그 머리가 다르다.
ACT_PRE="$(sed -n 's/^SCV_ACTION_TEMPLATE=//p' "$SCV_HOST_PROFILE" | tail -n 1)"; ACT_PRE="${ACT_PRE%%\{action\}*}"
turn "$R" so "$TR" "${ACT_PRE}help \"환불 버튼\"" "" "도움말 답"
eq "끈 프로젝트: SCV 액션을 친 턴은 적는다" "$(blocks "$(conv1 "$R")")" 1
# 턴 검사를 끈 프로젝트(SCV_TURN_PLAN_CHECK=off): 사용자 글을 대화 기록 파일에서 읽는다
R="$(new_repo x4 '{"SCV_TURN_PLAN_CHECK":"off"}')"; TR="$WORK/x4.jsonl"
turn "$R" sp "$TR" "턴 검사 없이 하는 요청" "요청대로 한다" "했음"
grep -qx '\*\*User\*\*: 턴 검사 없이 하는 요청' "$(conv1 "$R")" 2>/dev/null && ok "턴 검사를 끈 프로젝트: 사용자 글이 실린다" || fail "턴 검사 끔: $(lastblock "$(conv1 "$R")")"

echo "─────────────────────────────"; echo "  통과 $PASS · 실패 $FAIL · 생략 $SKIP"
[[ $FAIL -eq 0 ]] && { echo "  ALL GATES OK"; exit 0; } || exit 1
