#!/usr/bin/env bash
# test-help-echo.sh — "답 모양 린트" 검사 (v0.50.0+).
#
# 왜 있나: 규칙이 흐려졌는지를 모델에게 묻지 않고 행동으로 판정한다는 약속은, 훅이 stdin 과 파일만으로 같은 판정을 내릴 때만
# 믿을 수 있다. 여기서 순수부(린트 · 경고 결정), 종료 훅 → 매 턴 훅의 자기 회복 루프(답 모양을 벗어나면 다음 턴에 경고 한 줄과
# 규칙 전문), 맥락 지문의 생성과 노출 범위, 스위치와 실패 시 이전 동작, 10턴 시뮬레이션을 본다.
# 없어진 것 둘을 "없다"로 굳힌다: (1) 지문 메아리(0.109.0 까지 — 모델이 대화 기록에 지문 줄을 적고 종료 훅이 견줬다),
# (2) 도움말 규약 전문 다시 읽기(PROTOCOL: load · help-state.sh mark — 그 전문이 없어졌다, 계획 20261130-wookiya1364-help-rewrite-only).
# 지문(nonce) 자체는 모델별 가이드의 읽음 기록이 쓰므로 남고, 읽음 표시 때 만들어진다(help-state.sh ctx).
#
# Covers TESTS.md T1·T2·T4·T5·T6 of 20260916-wookiya1364-help-protocol-echo (T3 메아리는 없어진 동작 — 반대로 굳힌다).
# Run: bash core/tests/test-help-echo.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CORE=""
for up in "$HERE/.." "$HERE/../.."; do
  for sub in core vendor/scv-core/core plugins/scv/vendor/scv-core/core; do
    if [[ -f "$up/$sub/scripts/lib/settings.sh" ]]; then CORE="$(cd "$up/$sub" && pwd)"; break 2; fi
  done
done
[[ -n "$CORE" ]] || { echo "test-help-echo: payload not found from $HERE" >&2; exit 1; }
PASS=0; FAIL=0; SKIP=0
ok()   { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✖ FAIL: $1"; FAIL=$((FAIL + 1)); }
skip() { echo "  – SKIP: $1"; SKIP=$((SKIP + 1)); }
US=$'\x1f'
LIB="$CORE/scripts/lib/help-state.sh"; STATE_SH="$CORE/scripts/help-state.sh"
PROMPT_HOOK="$CORE/template/hooks/on-user-prompt.sh"; START_HOOK="$CORE/template/hooks/on-session-start.sh"
STOP_HOOK="$CORE/template/hooks/on-stop.sh"; HELP_SH="$CORE/scripts/help.sh"
ROUTER="$CORE/protocols/help.md"
[[ -f "$LIB" ]] || { echo "lib missing: $LIB" >&2; exit 1; }
source "$LIB"
f() { local IFS="$US" a; read -r -a a <<<"$1"; printf '%s' "${a[$(( $2 - 1 ))]:-}"; }

echo "── [T1] 순수부 — 답 모양 린트 · 경고 결정 ──"
v="$(scv_answer_lint $'하나다. 둘이다. 셋이다.\n\n- 항목\n' 2)"; grep -q '^prose-long=3>2$' <<<"$v" && ok "3문장 결론 → 위반" || fail "3문장: $v"
v="$(scv_answer_lint $'하나다. 둘이다. 셋이다.\n' 3)"; [[ -z "$v" ]] && ok "상한 3 이면 3문장 통과" || fail "상한 3: $v"
v="$(scv_answer_lint $'결론이다.\n\n| # | 질문 | 추천 |\n|---|---|---|\n| 1 | 무엇 | 이것 |\n| 2 | 어디 | |\n| 3 | 언제 |\n' 2)"
grep -q '^decision-no-reco=2$' <<<"$v" && grep -q '^decision-no-reco=3$' <<<"$v" && ! grep -q 'reco=1' <<<"$v" && ok "추천 열 빈 결정표 행 2·3 → 위반, 1 은 통과" || fail "결정표: $v"
v="$(scv_answer_lint $'설정은 `core/x.sh` 와 `SCV_LANG` 에 있고 `0.49.1` 부터다. 명령은 `mark` 다.\n' 2)"
grep -q 'lead-code=core/x.sh' <<<"$v" && grep -q 'lead-code=SCV_LANG' <<<"$v" && grep -q 'lead-code=0.49.1' <<<"$v" && ! grep -q 'lead-code=mark' <<<"$v" && ok "첫 문단 백틱 경로·설정 키·버전 → 위반, 짧은 명령 이름은 통과" || fail "코드값: $v"
v="$(scv_answer_lint $'| a | b |\n|---|---|\n| 1 | 2 |\n' 2)"; [[ -z "$v" ]] && ok "표로 시작해도 위반 아님 (0.76.0+ 굵은 주제 · 불릿 · 표로 시작 가능)" || fail "표 시작: $v"
v="$(scv_answer_lint $'네, 잘 됩니다. 지난 턴에 못 본 것을 이번에 봤습니다.\n\n- 항목 하나.\n- 항목 둘.\n\n| # | 질문 | 추천 |\n|---|---|---|\n| 1 | 무엇 | 이것 |\n' 2)"
[[ -z "$v" ]] && ok "정상 답 → 위반 0" || fail "정상 답: $v"
v="$(scv_answer_lint $'0.49.1 에서 고쳤다... 정말이다.\n' 2)"; [[ -z "$v" ]] && ok "버전 점·말줄임표는 문장으로 안 센다" || fail "점 세기: $v"
v="$(scv_answer_lint $'결론.\n\n```\n| # | a |\n| 1 | |\n하나. 둘. 셋. 넷.\n```\n' 2)"; [[ -z "$v" ]] && ok "코드 블록 안은 보지 않는다" || fail "코드 블록: $v"
d="$(scv_drift_decide $'prose-long=4>2' on)"; [[ "${d%%$US*}" == "1" && "${d#*$US}" == *"[SCV 답 모양]"*"prose-long=4>2"* ]] && ok "위반 1 → reload + 모양 경고(위반 포함)" || fail "decide lint: $d"
d="$(scv_drift_decide '' on)"; [[ "${d%%$US*}" == "0" && -z "${d#*$US}" ]] && ok "위반 0 → 변화 없음" || fail "decide ok: $d"
d="$(scv_drift_decide 'x' off)"; [[ "${d%%$US*}" == "0" && -z "${d#*$US}" ]] && ok "린트 스위치 off → 아무 것도 안 한다" || fail "decide off: $d"
d="$(scv_drift_decide 'x' on)"; [[ "${d#*$US}" != *"규약 지문"* && "${d#*$US}" == *"답 모양"* ]] && ok "경고는 답 모양 한 가지뿐(지문 경고 없음)" || fail "decide: $d"
l="$(scv_drift_line 2026-09-16T10:00:00 7 $'a\nb' 1)"; [[ "$l" == "2026-09-16T10:00:00 turn=7 lint=2 reload=1" ]] && ok "드리프트 로그 한 줄(메아리 칸 없음)" || fail "로그 줄: $l"
st="$(scv_hstate_parse '{"session":"A","protocol":1,"turn":4,"diag":"abc","diag_at":"10:00","nonce":"deadbeef"}')"
[[ "$(scv_hstate_nonce "$st")" == "deadbeef" && "$(f "$st" 1)" == "A" ]] && ok "표식 파싱: nonce 필드" || fail "nonce 파싱: $st"
[[ "$(scv_hstate_nonce "$(scv_hstate_parse '{"session":"A","protocol":1,"turn":4}')")" == "" ]] && ok "0.49.0 표식(필드 없음) → nonce 빈값" || fail "옛 표식"
[[ "$(scv_hstate_nonce "$(scv_hstate_with_nonce "$(scv_hstate_advance "$st" A reset)" 01234567)")" == "01234567" && "$(scv_hstate_nonce "$(scv_hstate_with_nonce "$st" 01234567)")" == "deadbeef" ]] && ok "지문 끼우기: 없을 때만 새 지문 · 있으면 유지" || fail "지문 끼우기"
[[ -z "$(scv_hstate_nonce "$(scv_hstate_advance "$st" A reset)")" && -z "$(scv_hstate_nonce "$(scv_hstate_advance "$st" B prompt)")" && "$(scv_hstate_nonce "$(scv_hstate_advance "$st" A prompt)")" == "deadbeef" ]] \
  && ok "reset·세션 전환은 지문을 비우고, 같은 세션은 유지" || fail "전이 뒤 지문"
j="$(scv_hstate_render "$st")"; [[ "$(scv_hstate_parse "$j")" == "$st" && "$j" == *'"nonce":"deadbeef"'* ]] && ok "render→parse 항등 (nonce 포함)" || fail "왕복: $j"
if [[ -f "$CORE/scripts/check-purity.sh" ]]; then
  OUT="$(bash "$CORE/scripts/check-purity.sh" "$LIB" 2>&1)"; grep -q '^OK  purity' <<<"$OUT" && ok "순수성 계약 통과" || fail "순수성: $(head -2 <<<"$OUT")"
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-echo.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT
mkproj() { local p="$WORK/$1"; mkdir -p "$p/scv/raw" "$p/scv/conversations"; [[ -n "${2:-}" ]] && printf '%s\n' "$2" > "$p/scv/scv_settings.json"; echo "$p"; }
hook() { ( cd "$1" && printf '{"prompt":"안녕","session_id":"%s"}' "$2" | CLAUDE_PLUGIN_ROOT="$CORE" SCV_GUARD_STATE="$WORK/gs" bash "$PROMPT_HOOK" 2>/dev/null ); }
start() { ( cd "$1" && printf '{"source":"%s"}' "$2" | CLAUDE_PLUGIN_ROOT="$CORE" bash "$START_HOOK" >/dev/null 2>&1 ); }
ctx() { ( cd "$1" && bash "$STATE_SH" ctx ); }   # 가이드 읽음 표시가 부르는 명령 — 맥락 지문이 없으면 만든다
rules_full() { grep -q '^\[SCV plain language\]' <<<"$1"; }   # 이 턴의 매 턴 글에 규칙 전문이 실렸나(아니면 한 줄)
nonce_of() { ( cd "$1" && bash "$STATE_SH" read | grep -o '"nonce":"[0-9a-f]*"' | cut -d'"' -f4 ); }
# 종료 훅: 답 본문을 transcript(JSONL) 에 담아 넘긴다. jq 없으면 훅은 조용히 건너뛴다.
stop() {  # <proj> <답 본문>
  local tr="$WORK/tr-$RANDOM.jsonl"
  # v0.51.0+: 린트는 마지막 사람 프롬프트 이후의 답만 보므로 실제 원본처럼 프롬프트 항목을 앞에 둔다.
  jq -cn --arg t "$2" '{type:"user",message:{content:"안녕"}},{type:"assistant",message:{content:[{type:"text",text:$t}]}}' > "$tr"
  ( cd "$1" && printf '{"transcript_path":"%s"}' "$tr" | CLAUDE_PLUGIN_ROOT="$CORE" GIT_AUTHOR_NAME=t bash "$STOP_HOOK" >/dev/null 2>&1 ); echo $?
}
# 옛 판의 모델이 쓰던 것처럼 대화 파일에 Turn 블록을 이어붙인다 — 지문 줄은 셋째 인자(빈 문자열이면 줄 자체를 뺀다).
# 새 판은 이 줄을 읽지 않는다: 있든 없든 틀리든 결과가 같아야 한다.
append() {  # <proj> <n> <지문|''>
  local fl="$1/scv/conversations/20260916-000000-echo.md"
  [[ -f "$fl" ]] || printf -- '---\nslug: echo\nstatus: active\n---\n' > "$fl"
  { printf '\n## Turn %s — 2026-09-16T10:00:00+09:00\n' "$2"; [[ -n "$3" ]] && printf 'protocol: %s\n' "$3"; printf '\n**User**: 안녕\n\n**Claude Code**: 답.\n'; } >> "$fl"
  # 기록이 표식(턴 시작에 씀)보다 나중이어야 "이번 턴에 기록됨" 으로 본다 — mtime 초 단위라 1초 대기 대신
  # 표식을 과거로 돌린다 (회귀 러너의 코어 검사 게이트는 5분 제한: 대기 30번이면 그 선을 넘긴다).
  [[ -f "$1/scv/journal/.help-state" ]] && touch -t 202001010000 "$1/scv/journal/.help-state"
}
GOOD=$'네, 됩니다. 이렇게요.\n\n- 항목 하나.\n'
BAD4=$'하나다. 둘이다. 셋이다. 넷이다.\n\n- 항목.\n'
BADP=$'**주제**\n\n결론입니다.\n\n- 항목\n'   # 0.96.0+ 위반 예시('~습니다' 결론 줄) — 문장 수는 세지 않는다
BADTBL=$'결론이다.\n\n| # | 질문 | 추천 |\n|---|---|---|\n| 1 | 무엇 | |\n'
have_jq=1; command -v jq >/dev/null 2>&1 || have_jq=0

echo "── [T2] 맥락 지문 — 읽음 표시 때 만들어지고, 어디에도 드러나지 않는다 ──"
P=$(mkproj t2); hook "$P" A >/dev/null
[[ -z "$(nonce_of "$P")" ]] && ok "매 턴 훅만으로는 지문이 생기지 않는다" || fail "훅이 지문을 만들었다"
N1="$(ctx "$P")"
[[ "$N1" =~ ^[0-9a-f]{8}$ && "$(nonce_of "$P")" == "$N1" ]] && ok "ctx → 표식 nonce 8자리 16진 ($N1)" || fail "nonce 형식: $N1"
[[ "$(ctx "$P")" == "$N1" ]] && ok "두 번째 ctx → 같은 지문(같은 맥락)" || fail "지문이 바뀌었다"
[[ ! -e "$P/scv/journal/.help-nonce" ]] && ok "옛 지문 파일(.help-nonce)은 만들지 않는다" || fail "지문 파일이 생겼다"
O="$(hook "$P" A)"; ! grep -q "$N1" <<<"$O" && ok "매 턴 훅 출력에 지문 없음" || fail "훅 출력에 지문 노출"
! grep -q "$N1" <<<"$( cd "$P" && bash "$HELP_SH" --with-context 2>/dev/null )" && ok "--with-context 출력에 지문 없음" || fail "도움말 출력에 지문 노출"
! grep -qiE 'nonce|fingerprint|지문|PROTOCOL:|help-state' "$ROUTER" && ok "도움말 규약에 지문 · 한 번만 읽기 지시가 없다" || fail "도움말 규약에 지문 지시가 남아 있다"
( cd "$P" && bash "$STATE_SH" mark >/dev/null 2>&1 ); [[ "$(nonce_of "$P")" == "$N1" ]] && ok "없어진 명령 mark 는 아무것도 바꾸지 않는다" || fail "mark 가 표식을 바꿨다"
start "$P" clear; [[ -z "$(nonce_of "$P")" ]] && ok "reset → 표식 지문 비움" || fail "reset 뒤 지문 남음"

if (( have_jq )); then
echo "── [T3] 지문 메아리는 없다 — 기록에 지문 줄이 있든 없든 틀리든 경고가 없다 ──"
P=$(mkproj t3); hook "$P" A >/dev/null; N="$(ctx "$P")"
append "$P" 1 "$N"; rc="$(stop "$P" "$GOOD")"; [[ "$rc" == "0" ]] && ok "종료 훅 exit 0" || fail "종료 훅 rc=$rc"
O="$(hook "$P" A)"; ! grep -q '\[SCV 규약 지문\]' <<<"$O" && ! rules_full "$O" && ok "(a) 지문 줄 있음 → 경고 없음 · 규칙은 한 줄" || fail "(a): $(grep 'SCV 규약' <<<"$O")"
append "$P" 2 ""; stop "$P" "$GOOD" >/dev/null
O="$(hook "$P" A)"; ! grep -q '\[SCV 규약 지문\]' <<<"$O" && ! rules_full "$O" && ok "(b) 지문 줄 없음 → 경고 없음 · 규칙은 한 줄" || fail "(b): $(grep -c 'SCV 규약' <<<"$O")"
append "$P" 3 "ffff0000"; stop "$P" "$GOOD" >/dev/null
O="$(hook "$P" A)"; ! grep -q '\[SCV 규약 지문\]' <<<"$O" && ! rules_full "$O" && [[ "$(nonce_of "$P")" == "$N" ]] && ok "(c) 틀린 지문 줄 → 경고 없음 · 표식 지문 그대로" || fail "(c)"
! grep -q 'echo=' "$P/scv/journal/.help-drift" 2>/dev/null && ok "드리프트 로그에 메아리 칸이 없다" || fail "드리프트 로그: $(tail -n 1 "$P/scv/journal/.help-drift")"
! grep -rq '^protocol:' "$P/scv/conversations"/2*-*-*-*.md 2>/dev/null && ok "훅이 쓴 대화 기록에 protocol: 줄이 없다" || fail "훅이 쓴 기록에 protocol 줄"

echo "── [T4] 답 모양 린트 — 위반이면 다음 턴 경고 + 규칙 전문 ──"
P=$(mkproj t4); hook "$P" A >/dev/null; N="$(ctx "$P")"
stop "$P" "$BAD4" >/dev/null
O="$(hook "$P" A)"; ! grep -q '\[SCV 답 모양\]' <<<"$O" && ! rules_full "$O" && ok "(a) 결론 4문장 → 0.96.0+ 문장 수는 세지 않아 경고 없음" || fail "(a)"
stop "$P" "$BADTBL" >/dev/null
O="$(hook "$P" A)"; grep -q '\[SCV 답 모양\]' <<<"$O" && grep -q 'decision-no-reco=1' <<<"$O" && rules_full "$O" && ok "(b) 추천 열 없는 결정표 → 경고 + 그 턴에 규칙 전문" || fail "(b)"
[[ "$(nonce_of "$P")" == "$N" ]] && ok "(b) 답 모양 위반은 맥락 지문을 건드리지 않는다(가이드를 다시 읽게 하지 않는다)" || fail "(b) 지문이 바뀌었다"
stop "$P" "$GOOD" >/dev/null
O="$(hook "$P" A)"; ! grep -q '\[SCV 답 모양\]' <<<"$O" && ! grep -q '\[SCV 규약 지문\]' <<<"$O" && ! rules_full "$O" && ok "(c) 정상 답 → 아무 것도 없음(규칙은 다시 한 줄)" || fail "(c)"
P=$(mkproj t4c '{"SCV_PLAIN_MAX_SENTENCES":"4"}'); hook "$P" A >/dev/null; stop "$P" "$BAD4" >/dev/null
O="$(hook "$P" A)"; ! grep -q '\[SCV 답 모양\]' <<<"$O" && ok "옛 문장 상한 설정이 있어도 경고 없음" || fail "상한 설정에 경고"

echo "── [T5] 실패·스위치 — 이전 동작 ──"
P=$(mkproj t5); hook "$P" A >/dev/null; N="$(ctx "$P")"
before="$( cd "$P" && find scv -type f | LC_ALL=C sort | xargs cksum )"
( cd "$P" && printf '' | CLAUDE_PLUGIN_ROOT="$CORE" bash "$STOP_HOOK" ); rc=$?; [[ $rc -eq 0 ]] && ok "stdin 비움: exit 0" || fail "stdin 비움 rc=$rc"
( cd "$P" && printf '{{not json' | CLAUDE_PLUGIN_ROOT="$CORE" bash "$STOP_HOOK" ); rc=$?; [[ $rc -eq 0 ]] && ok "JSON 아님: exit 0" || fail "JSON 아님 rc=$rc"
after="$( cd "$P" && find scv -type f | LC_ALL=C sort | xargs cksum )"; [[ "$before" == "$after" ]] && ok "무효 입력엔 아무 것도 안 쓴다" || fail "무효 입력이 파일을 썼다"
[[ "$(nonce_of "$P")" == "$N" ]] && ok "무효 입력: 표식 불변" || fail "무효 입력이 표식을 바꿈"
P=$(mkproj t5b '{"SCV_HELP_ECHO":"on"}'); hook "$P" A >/dev/null; append "$P" 1 ""; stop "$P" "$GOOD" >/dev/null
O="$(hook "$P" A)"; ! grep -q '\[SCV 규약 지문\]' <<<"$O" && ! grep -q '\[SCV 답 모양\]' <<<"$O" && ok "옛 설정 SCV_HELP_ECHO=on 이 남아 있어도 오류 없이 무시(경고 없음)" || fail "옛 설정 값이 동작을 바꿨다"
P=$(mkproj t5c '{"SCV_ANSWER_LINT":"off"}'); hook "$P" A >/dev/null; stop "$P" "$BADTBL" >/dev/null
O="$(hook "$P" A)"; ! grep -q '\[SCV 답 모양\]' <<<"$O" && ! rules_full "$O" && ok "SCV_ANSWER_LINT=off: 모양 위반에 경고 · 규칙 전문 없음" || fail "lint off 무시"
# 린트를 끄면(그림 알림도 함께 꺼진다) 종료 훅은 표식 · 경고 · 드리프트 로그를 건드리지 않는다. 저널과 대화 기록은 쓴다(훅의 일).
P=$(mkproj t5d '{"SCV_ANSWER_LINT":"off"}'); hook "$P" A >/dev/null; ctx "$P" >/dev/null
before="$( cd "$P" && cksum scv/journal/.help-state 2>/dev/null; ls scv/journal/.help-drift scv/journal/.help-warn 2>/dev/null )"; stop "$P" "$BADTBL" >/dev/null
after="$( cd "$P" && cksum scv/journal/.help-state 2>/dev/null; ls scv/journal/.help-drift scv/journal/.help-warn 2>/dev/null )"; [[ "$before" == "$after" ]] && ok "린트 off: 종료 훅은 표식 · 경고 · 드리프트 로그를 건드리지 않는다" || fail "린트 off 인데 바뀌었다"
[[ "$(ls "$P/scv/conversations"/2*-*-*-*.md 2>/dev/null | wc -l | tr -d ' ')" -ge 1 ]] && ok "린트 off 여도 대화 기록은 훅이 쓴다" || fail "대화 기록이 없다"
# test-journal 은 TESTS.md 의 실행 블록과 코어 검사 게이트가 따로 돌린다 — 여기서 겹쳐 돌리지 않는다(시간).

echo "── [T6] 10턴 시뮬레이션 — 4·8턴 지문 줄 누락(무시된다), 6턴 모양 위반 → 규칙 전문은 1·7턴 ──"
P=$(mkproj t6 '{"SCV_HELP_RELOAD_EVERY":"0"}'); fulls=""; warns=0; N=""
for i in $(seq 1 10); do
  O="$(hook "$P" S)"
  rules_full "$O" && fulls="$fulls$i "
  grep -q '\[SCV 답 모양\]' <<<"$O" && warns=$((warns + 1))
  [[ -n "$N" ]] || N="$(ctx "$P")"
  case "$i" in 4|8) append "$P" "$i" "" ;; *) append "$P" "$i" "$N" ;; esac
  case "$i" in 6) stop "$P" "$BADP" >/dev/null ;; *) stop "$P" "$GOOD" >/dev/null ;; esac
done
[[ "$fulls" == "1 7 " && "$warns" == 1 ]] && ok "규칙 전문 턴 = 1 7 · 경고 1번(지문 줄 누락 · 옛 주기 설정은 아무것도 다시 싣게 하지 않는다)" || fail "전문 턴: $fulls 경고 $warns"
[[ "$(nonce_of "$P")" == "$N" && "$(sed -n 's/.*"turn":\([0-9]*\).*/\1/p' "$P/scv/journal/.help-state")" == 10 ]] && ok "열 턴 내내 맥락 지문이 그대로이고 턴 수는 10" || fail "지문 · 턴 수: $(head -1 "$P/scv/journal/.help-state")"
DL="$P/scv/journal/.help-drift"
[[ "$(grep -c . "$DL" 2>/dev/null)" == "10" ]] && ok "드리프트 로그 10줄" || fail "드리프트 로그 $(grep -c . "$DL" 2>/dev/null) 줄"
[[ "$(grep -c 'echo=' "$DL" || true)" == "0" && "$(grep -c 'lint=[1-9]' "$DL")" == "1" && "$(grep -c 'turn=10 ' "$DL")" == 1 ]] && ok "로그: 메아리 칸 0 · 위반 1 · 턴 칸이 센 값" || fail "로그 집계: $(cat "$DL")"
else
  skip "jq 없음 — 종료 훅 시나리오(T3~T6) 생략"
fi
echo "─────────────────────────────"; echo "  통과 $PASS · 실패 $FAIL · 생략 $SKIP"; [[ $FAIL -eq 0 ]] && { echo "  ALL GATES OK"; exit 0; } || exit 1
