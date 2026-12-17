#!/usr/bin/env bash
# scv-test: serial
# test-resume-after-clear.sh — 비운 뒤에도 방금 대화를 기억한다.
#
# 세션 시작 훅이 (1) 방금까지 적던 기록을 고르는가 — 계획에 이어진 옛 기록이 있어도, (2) 실리는 글 전체가 앱이 자르는
# 길이보다 짧고 마지막 턴이 맨 위에 있는가를 본다. 앱은 훅 글이 10,000자를 넘으면 앞 2KB 만 모델에게 보인다
# (2026-12-01 실제 실행: 10,000자는 그대로, 10,001자는 잘림 — 글자 수 기준). 훅의 한도는 9,000자다.
#
# Covers TESTS.md T1–T12 of 20261201-wookiya1364-after-clear-continue-remember (T13–T17 은 SCV 창 mod · 실제 앱).
# 시간을 재는 항목(T12)이 있어 다른 시험과 겹쳐 돌지 않는다(첫 줄의 표시).
#
# Run: bash core/tests/test-resume-after-clear.sh
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CORE=""
for up in "$HERE/.." "$HERE/../.."; do
  for sub in core vendor/scv-core/core plugins/scv/vendor/scv-core/core; do
    if [[ -f "$up/$sub/scripts/lib/settings.sh" ]]; then CORE="$(cd "$up/$sub" && pwd)"; break 2; fi
  done
done
[[ -n "$CORE" ]] || { echo "test-resume-after-clear: payload not found from $HERE" >&2; exit 1; }

HOOK="$CORE/template/hooks/on-session-start.sh"
LIB="$CORE/scripts/lib/resume-recap.sh"
LIMIT=9000          # 훅이 싣는 글 전체의 한도(글자)
APP_LIMIT=10000     # 앱이 자르는 길이(글자) — 2026-12-01 측정
LAST_MAX=1200       # 맨 위에 두는 마지막 턴 덩어리의 한도(글자)
PLACE="[SCV resume] full record: "
LASTLINE="[SCV resume] last turn of that conversation"

PASS=0; FAIL=0
ok()   { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✖ FAIL: $1"; FAIL=$((FAIL + 1)); }

WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

# shellcheck disable=SC1090
source "$LIB"
for fn in scv_resume_live_pick scv_resume_budget scv_resume_last_turn; do
  declare -F "$fn" >/dev/null 2>&1 || eval "$fn() { return 127; }"   # 함수가 아직 없으면 아래 시험이 실패로 보인다
done

nchars() { printf '%s' "$1" | LC_ALL=C tr -d '\200-\277' | wc -c | tr -d '[:space:]'; }
count() { printf '%s\n' "$1" | grep -cF -- "$2" || true; }
# 글의 앞 N 글자 — 언어 설정과 상관없이 글자로 센다.
head_chars() {  # <글> <글자 수>
  printf '%s' "$1" | LC_ALL=C awk -v n="$2" 'BEGIN { RS = "\001" } { s = $0; p = 0; k = 0; len = length(s)
    while (p != len && k != n) { p++; if (substr(s, p, 1) !~ /[\200-\277]/) k++ }
    while (p != len && substr(s, p + 1, 1) ~ /[\200-\277]/) p++
    printf "%s", substr(s, 1, p) }'
}

FILL="가나다라마바사아자차카타파하"; FILL="$FILL$FILL$FILL$FILL$FILL$FILL"   # 84자
# 턴 끝 훅이 적는 모양의 기록 — 턴마다 사용자 글 · 다시 쓴 요청 · 답. 마지막 턴에 표식이 있다.
record() {  # <턴 수> [<마지막 답의 줄 수>]
  local n="$1" big="${2:-5}" i j out="" lines
  for (( i = 1; i <= n; i++ )); do
    out+="## Turn $i — 2026-12-01T08:00:00+09:00"$'\n\n'
    if (( i == 1 )); then out+="**User**: FIRST-TURN-MARK 첫 턴"$'\n\n'
    elif (( i == n )); then out+="**User**: MARK-USER 릴리스 해야지 안하고있어?"$'\n\n'
    else out+="**User**: 턴 $i 의 말"$'\n\n'; fi
    out+="**다시 쓴 요청**: 턴 $i 의 요청을 다시 쓴 글"$'\n\n'
    out+="**Assistant**: 턴 $i 의 답"$'\n'
    lines=5; (( i == n )) && lines="$big"
    for (( j = 1; j <= lines; j++ )); do out+="- 턴 $i 의 줄 $j — $FILL"$'\n'; done
    (( i == n )) && out+="- **다음 행동 1개**: MARK-NEXT 검사가 끝나면 합치고 릴리스함"$'\n'
    out+=$'\n'
  done
  printf '%s' "${out%$'\n'$'\n'}"
}

mkproj() {  # <이름> — 하이드레이트된 임시 프로젝트
  local p="$WORK/$1"
  mkdir -p "$p"
  ( cd "$p" && git init -q . && git config user.name tester && git config user.email t@example.com \
    && bash "$CORE/scripts/hydrate.sh" init . >/dev/null 2>&1 )
  printf '%s' "$p"
}
conv() {  # <프로젝트> <파일명> <표시> <본문>
  mkdir -p "$1/scv/conversations"
  printf -- '---\nslug: %s\nstatus: %s\n---\n%s\n' "${2%.md}" "$3" "$4" > "$1/scv/conversations/$2"
}
plan() {  # <프로젝트> <계획 이름> <원자료 대화 파일명> — 구현 중인 계획
  mkdir -p "$1/scv/promote/$2"
  printf -- '---\ntitle: t\nslug: %s\nstatus: in_progress\nraw_sources:\n  - scv/conversations/%s\n---\n# t\n' "$2" "$3" > "$1/scv/promote/$2/PLAN.md"
}
pair() {  # <프로젝트> <세션> <파일 이름> — 턴 끝 훅의 세션-파일 표 한 줄
  mkdir -p "$1/scv/journal"
  printf '%s\t%s\t%s\n' "$2" "$3" "$(date +%s)" >> "$1/scv/journal/.help-rec-sessions"
}
run_hook() {  # <프로젝트> <stdin> [<코어 자리>] — stdout 은 OUT 에, 종료 코드는 RC 에
  local core="${3:-$CORE}"
  OUT="$( cd "$1" && CLAUDE_PLUGIN_ROOT="$core" bash "$core/template/hooks/on-session-start.sh" 2>"$WORK/err" <<<"$2" )"; RC=$?
  return 0
}

echo "test-resume-after-clear: $CORE"

# ---------- T1 방금까지 적던 기록을 고른다 — 계획에 이어진 옛 기록이 있어도 ----------
L=$'scv/conversations/a.md\tactive\t100\nscv/conversations/b.md\tpromoted\t990'
[[ "$(scv_resume_live_pick "$L" scv/conversations/b.md "" scv/conversations/a.md)" == "scv/conversations/b.md" ]] \
  && ok "T1 이 세션이 잇는 기록이 계획에 이어진 기록보다 먼저다" || fail "T1 고른 것: [$(scv_resume_live_pick "$L" scv/conversations/b.md "" scv/conversations/a.md)]"
OLD="20261127-000001-old-plan-talk.md"; LIVE="20261130-000002-live.md"; SID="sess-live-0001"
P="$(mkproj pick)"
conv "$P" "$OLD" active "$(record 3)"$'\n'"OLD-TALK-MARK"
conv "$P" "$LIVE" promoted "$(record 4)"
plan "$P" 20261128-t-plan "$OLD"
touch -t "$(date -v-2d +%Y%m%d%H%M 2>/dev/null || date -d '2 days ago' +%Y%m%d%H%M)" "$P/scv/conversations/$OLD"
pair "$P" "$SID" "$LIVE"
run_hook "$P" "{\"source\":\"clear\",\"session_id\":\"$SID\"}"; O="$OUT"
[[ "$RC" == "0" && "$O" == *"active conversation — scv/conversations/$LIVE "* && "$O" == *"MARK-USER"* && "$O" != *"OLD-TALK-MARK"* ]] \
  && ok "T1 훅 — 비운 뒤 이 세션의 기록이 실리고 계획에 이어진 옛 기록은 실리지 않는다" || fail "T1 훅: rc=$RC 방금 기록 $(count "$O" "conversation — scv/conversations/$LIVE")번 · 옛 기록 표식 $(count "$O" OLD-TALK-MARK)번"
[[ "$O" == *"  · scv/conversations/$OLD"* ]] && ok "T1 옛 기록은 경로만 알린다" || fail "T1 옛 기록의 경로 줄이 없다"

# ---------- T2 세션의 짝을 모르면 가장 최근에 손댄 기록을 고른다 ----------
[[ "$(scv_resume_live_pick "$L" "" scv/conversations/b.md scv/conversations/a.md)" == "scv/conversations/b.md" ]] \
  && ok "T2 짝이 비면 가장 최근에 손댄 기록" || fail "T2 고른 것: [$(scv_resume_live_pick "$L" "" scv/conversations/b.md scv/conversations/a.md)]"
P2="$(mkproj recent)"
conv "$P2" "$OLD" active "$(record 3)"$'\n'"OLD-TALK-MARK"
conv "$P2" "$LIVE" promoted "$(record 4)"
plan "$P2" 20261128-t-plan "$OLD"
touch -t "$(date -v-2d +%Y%m%d%H%M 2>/dev/null || date -d '2 days ago' +%Y%m%d%H%M)" "$P2/scv/conversations/$OLD"
run_hook "$P2" '{"source":"clear","session_id":"sess-unknown"}'; O="$OUT"
[[ "$RC" == "0" && "$O" == *"active conversation — scv/conversations/$LIVE "* && "$O" != *"OLD-TALK-MARK"* ]] \
  && ok "T2 훅 — 짝 표가 없어도 비운 뒤에는 가장 최근 기록이 실린다" || fail "T2 훅: rc=$RC 방금 기록 $(count "$O" "conversation — scv/conversations/$LIVE")번"
mkdir -p "$P2/scv/journal"; printf '%s\t%s\t%s\n' "sess-unknown" "@clear" "$(date +%s)" > "$P2/scv/journal/.help-rec-sessions"
run_hook "$P2" '{"source":"clear","session_id":"sess-unknown"}'; O="$OUT"
[[ "$RC" == "0" && "$O" == *"active conversation — scv/conversations/$LIVE "* ]] \
  && ok "T2 훅 — 짝을 아직 모른다는 표시(@)는 건너뛰고 가장 최근 기록으로 간다" || fail "T2 훅(@ 표시): rc=$RC"

# ---------- T3 최근에 손댄 기록이 없으면 지금 순서 그대로다 ----------
[[ "$(scv_resume_live_pick "$L" "" "" scv/conversations/a.md)" == "scv/conversations/a.md" && -z "$(scv_resume_live_pick "$L" "" "" "")" ]] \
  && ok "T3 앞 후보가 비면 지금 순서로 고른 것 — 후보가 모두 비면 빈 글" || fail "T3 고르기 함수"
P3="$(mkproj oldonly)"
conv "$P3" "$OLD" active "$(record 3)"$'\n'"OLD-TALK-MARK"
conv "$P3" "$LIVE" promoted "$(record 4)"
plan "$P3" 20261128-t-plan "$OLD"
touch -t 202001010000 "$P3/scv/conversations/$OLD" "$P3/scv/conversations/$LIVE"
run_hook "$P3" '{"source":"clear","session_id":"sess-unknown"}'; O="$OUT"
[[ "$RC" == "0" && "$O" == *"active conversation — scv/conversations/$OLD "* && "$O" == *"OLD-TALK-MARK"* ]] \
  && ok "T3 훅 — 모든 기록이 오래됐으면 계획에 이어진 기록이 전과 같이 실린다" || fail "T3 훅: rc=$RC 옛 기록 $(count "$O" "conversation — scv/conversations/$OLD")번"
run_hook "$P2" '{"source":"compact","session_id":"sess-none"}'; O="$OUT"
[[ "$RC" == "0" && "$O" == *"active conversation — scv/conversations/$OLD "* ]] \
  && ok "T3 훅 — 비운 것이 아니고 짝도 없으면 지금 순서 그대로다" || fail "T3 훅(요약): rc=$RC"

# ---------- T4 세션의 짝이 가리키는 파일이 없으면 다음 순서로 넘어간다 ----------
[[ "$(scv_resume_live_pick "$L" scv/conversations/gone.md scv/conversations/b.md scv/conversations/a.md)" == "scv/conversations/b.md" ]] \
  && ok "T4 줄 목록에 없는 후보는 건너뛴다" || fail "T4 고르기 함수"
P4="$(mkproj gone)"
conv "$P4" "$OLD" active "$(record 3)"$'\n'"OLD-TALK-MARK"
conv "$P4" "$LIVE" promoted "$(record 4)"
plan "$P4" 20261128-t-plan "$OLD"
touch -t "$(date -v-2d +%Y%m%d%H%M 2>/dev/null || date -d '2 days ago' +%Y%m%d%H%M)" "$P4/scv/conversations/$OLD"
pair "$P4" "$SID" "20261130-999999-gone.md"
pair "$P4" "sess-path" "../../etc/passwd"
run_hook "$P4" "{\"source\":\"clear\",\"session_id\":\"$SID\"}"; O="$OUT"
[[ "$RC" == "0" && "$O" == *"active conversation — scv/conversations/$LIVE "* && ! -s "$WORK/err" ]] \
  && ok "T4 훅 — 없는 파일을 가리키는 짝은 건너뛰고 최근 기록이 실린다 (종료 코드 0 · 오류 글 없음)" || fail "T4 훅: rc=$RC 오류 글 [$(head -c 120 "$WORK/err")]"
run_hook "$P4" '{"source":"clear","session_id":"sess-path"}'; O="$OUT"
[[ "$RC" == "0" && "$O" != *"passwd"* && "$O" == *"active conversation — scv/conversations/$LIVE "* ]] \
  && ok "T4 훅 — 폴더를 벗어나는 짝은 쓰지 않는다" || fail "T4 훅(경로): rc=$RC"

# ---------- T5 실리는 글 전체가 한도 이하다 — 긴 기록 ----------
BIG="20261130-000003-big.md"; SIDB="sess-big-0001"
PB="$(mkproj big)"
REC="$(record 180)"$'\n'"끝 줄 token=abc123secret 끝"
conv "$PB" "$BIG" promoted "$REC"; pair "$PB" "$SIDB" "$BIG"
FULLN="$(nchars "$REC")"
(( FULLN >= 100000 )) && ok "T5 준비: 기록 ${FULLN}자" || fail "T5 준비: 기록이 ${FULLN}자뿐 (100,000자 이상이어야 한다)"
run_hook "$PB" "{\"source\":\"clear\",\"session_id\":\"$SIDB\"}"; OB="$OUT"; n="$(nchars "$OB")"
(( RC == 0 && n > LIMIT / 2 && n <= LIMIT )) && ok "T5 실린 글 전체 ${n}자 — 한도 ${LIMIT}자 이하(앱이 자르는 ${APP_LIMIT}자보다 짧다)" || fail "T5 실린 글 ${n}자 / rc=$RC"
[[ "$(count "$OB" "${PLACE}scv/conversations/$BIG")" == "1" && "$OB" == *"its last part follows"* ]] && ok "T5 전체 기록의 자리 줄이 한 번 있다" || fail "T5 자리 줄 $(count "$OB" "$PLACE")번"
[[ "$(scv_resume_budget 100 "가나다")" == "96" && "$(scv_resume_budget 100 abc de)" == "93" && "$(scv_resume_budget 5 "가나다라마바")" == "0" && "$(scv_resume_budget 100)" == "100" && "$(scv_resume_budget x abc)" == "0" ]] \
  && ok "T5 남은 글자 세기 — 글마다 줄바꿈 하나를 더해 빼고, 모자라면 0" || fail "T5 세기 함수: [$(scv_resume_budget 100 "가나다")] [$(scv_resume_budget 100 abc de)] [$(scv_resume_budget 5 "가나다라마바")]"
A="$(LC_ALL=C scv_resume_budget 1000 "$FILL")"; B="$(LC_ALL=en_US.UTF-8 scv_resume_budget 1000 "$FILL")"
[[ "$A" == "915" && "$B" == "915" ]] && ok "T5 한글 84자는 언어 설정과 상관없이 84자로 센다" || fail "T5 언어 설정에 따라 다르다 (C $A · UTF-8 $B)"

# ---------- T6 마지막 턴 덩어리가 글의 맨 위에 있다 ----------
TOP="$(head_chars "$OB" 2000)"
[[ "$TOP" == *"MARK-USER"* && "$TOP" == *"MARK-NEXT"* ]] && ok "T6 사용자 글과 다음 할 일이 앞 2,000자 안에 있다" || fail "T6 앞 2,000자: 사용자 글 $(count "$TOP" MARK-USER)번 · 다음 할 일 $(count "$TOP" MARK-NEXT)번"
[[ "$(count "$OB" "$LASTLINE")" == "1" && "$TOP" == *"$LASTLINE"* ]] && ok "T6 마지막 턴의 머리 줄이 한 번, 맨 위쪽에 있다" || fail "T6 마지막 턴 머리 줄 $(count "$OB" "$LASTLINE")번"
SHORTP="$(mkproj shortrec)"; conv "$SHORTP" "$LIVE" promoted "$(record 4)"; pair "$SHORTP" "$SID" "$LIVE"
run_hook "$SHORTP" "{\"source\":\"clear\",\"session_id\":\"$SID\"}"; O="$OUT"
[[ "$RC" == "0" && "$O" == *"FIRST-TURN-MARK"* && "$O" == *"MARK-NEXT"* && "$(count "$O" "$LASTLINE")" == "0" && "$(count "$O" "$PLACE")" == "0" && "$O" == *"its full text follows"* ]] \
  && ok "T6 다 들어가는 기록은 전체를 싣는다 — 덩어리 · 자리 줄 없음" || fail "T6 짧은 기록: rc=$RC 덩어리 $(count "$O" "$LASTLINE")번 · 자리 줄 $(count "$O" "$PLACE")번"

# ---------- T7 마지막 답이 아주 길어도 한도 이하이고 사용자 글과 답의 끝이 남는다 ----------
LONG="$(record 3 330)"; N="$(nchars "$LONG")"
(( N >= 30000 )) && ok "T7 준비: 마지막 답이 긴 기록 ${N}자" || fail "T7 준비: ${N}자"
LT="$(scv_resume_last_turn "$LONG" "$LAST_MAX")"; n="$(nchars "$LT")"
(( n > 0 && n <= LAST_MAX )) && ok "T7 마지막 턴 덩어리 ${n}자 — 한도 ${LAST_MAX}자 이하" || fail "T7 덩어리 ${n}자"
[[ "${LT%%$'\n'*}" == "## Turn 3 "* && "$LT" == *"MARK-USER"* && "$LT" == *"MARK-NEXT"* && "$(count "$LT" "left out here")" == "1" ]] \
  && ok "T7 턴 머리에서 시작하고 사용자 글 · 답의 끝 · 줄임 표시 한 줄이 있다" || fail "T7 덩어리: 첫 줄 [${LT%%$'\n'*}] 사용자 $(count "$LT" MARK-USER) · 끝 $(count "$LT" MARK-NEXT) · 줄임 $(count "$LT" "left out here")"
[[ "$(scv_resume_last_turn $'## Turn 1\nabc\n## Turn 2\ndef' 100)" == $'## Turn 2\ndef' && "$(scv_resume_last_turn $'## Turn 1\nabc\n## Turn 2\ndef' 0)" == $'## Turn 2\ndef' && -z "$(scv_resume_last_turn $'abc\ndef' 100)" && -z "$(scv_resume_last_turn "" 100)" ]] \
  && ok "T7 짧은 턴은 그대로 · 한도 0 은 줄이지 않음 · 턴 머리가 없으면 빈 글" || fail "T7 작은 글"
ONE=$'## Turn 3\n\n**User**: MARK-USER '"$(printf '가%.0s' $(seq 1 5000))"$'\n\n**Assistant**: 끝 MARK-NEXT'
LT1="$(scv_resume_last_turn "$ONE" "$LAST_MAX")"; n="$(nchars "$LT1")"
(( n <= LAST_MAX )) && [[ "$LT1" == *"MARK-USER"* && "$LT1" == *"MARK-NEXT"* ]] && ok "T7 한 줄이 아주 길면 그 줄의 앞부분만 남긴다 (${n}자)" || fail "T7 긴 한 줄: ${n}자"
A="$(LC_ALL=C scv_resume_last_turn "$LONG" "$LAST_MAX")"; B="$(LC_ALL=en_US.UTF-8 scv_resume_last_turn "$LONG" "$LAST_MAX")"
[[ -n "$A" && "$A" == "$LT" && "$B" == "$LT" ]] && ok "T7 언어 설정이 달라도 같은 글이 나온다 (C · UTF-8)" || fail "T7 언어 설정에 따라 결과가 다르다"
PL="$(mkproj longlast)"; conv "$PL" "$LIVE" promoted "$LONG"; pair "$PL" "$SID" "$LIVE"
run_hook "$PL" "{\"source\":\"clear\",\"session_id\":\"$SID\"}"; O="$OUT"; n="$(nchars "$O")"
TOP="$(head_chars "$O" 2000)"
(( RC == 0 && n <= LIMIT )) && [[ "$TOP" == *"MARK-USER"* && "$TOP" == *"MARK-NEXT"* ]] && ok "T7 훅 — 30,000자짜리 답에서도 전체 ${n}자, 앞 2,000자에 사용자 글과 답의 끝" || fail "T7 훅: ${n}자 · 앞부분 사용자 $(count "$TOP" MARK-USER) · 끝 $(count "$TOP" MARK-NEXT)"

# ---------- T8 요약 · 다시 열기로 시작해도 한도를 넘지 않는다 ----------
for s in compact resume ""; do
  if [[ -n "$s" ]]; then IN="{\"source\":\"$s\",\"session_id\":\"$SIDB\"}"; else IN="{\"session_id\":\"$SIDB\"}"; fi
  run_hook "$PB" "$IN"; O="$OUT"; n="$(nchars "$O")"
  (( RC == 0 && n > 0 && n <= LIMIT )) && [[ "$(count "$O" "${PLACE}scv/conversations/$BIG")" == "1" && "$O" == *"MARK-NEXT"* ]] \
    && ok "T8 source=${s:-없음} → 전체 ${n}자, 한도 이하 · 기록의 자리 줄 한 번 · 마지막 턴 있음" || fail "T8 source=${s:-없음}: ${n}자 · 자리 줄 $(count "$O" "$PLACE")번 / rc=$RC"
done

# ---------- T9 가림 필터를 거친 글만 실린다 ----------
[[ "$OB" != *"abc123secret"* && "$OB" == *"[REDACTED]"* ]] && ok "T9 끝부분의 비밀값은 가려져 나간다" || fail "T9 비밀값이 그대로 나간다"
SEC="$(record 2)"$'\n'"**User**: 마지막 말 password=hunter2secretvalue 끝"
PS="$(mkproj secret)"; conv "$PS" "$LIVE" promoted "$SEC"; pair "$PS" "$SID" "$LIVE"
run_hook "$PS" "{\"source\":\"clear\",\"session_id\":\"$SID\"}"; O="$OUT"
[[ "$RC" == "0" && "$O" != *"hunter2secretvalue"* ]] && ok "T9 마지막 턴의 비밀값도 나가지 않는다" || fail "T9 마지막 턴의 비밀값이 나간다"

# ---------- T10 함수가 없거나 기록이 없어도 세션은 시작된다 ----------
BROKEN="$WORK/core-broken"; mkdir -p "$BROKEN/scripts/lib" "$BROKEN/template/hooks"
cp "$HOOK" "$BROKEN/template/hooks/on-session-start.sh"
for f in "$CORE"/scripts/*; do [[ "${f##*/}" == lib ]] || ln -s "$f" "$BROKEN/scripts/${f##*/}"; done
for f in "$CORE"/scripts/lib/*; do [[ "${f##*/}" == resume-recap.sh ]] || ln -s "$f" "$BROKEN/scripts/lib/${f##*/}"; done
{ cat "$LIB"; printf '\nunset -f scv_resume_live_pick scv_resume_budget scv_resume_last_turn\n'; } > "$BROKEN/scripts/lib/resume-recap.sh"
run_hook "$PB" "{\"source\":\"clear\",\"session_id\":\"$SIDB\"}" "$BROKEN"; O="$OUT"
[[ "$RC" == "0" && "$O" == *"MARK-NEXT"* && "$O" != *"abc123secret"* ]] && ok "T10 새 함수가 없으면 전과 같이 전체를 찍는다 (종료 코드 0 · 가림 그대로)" || fail "T10 함수 없음: rc=$RC"
PE="$(mkproj empty)"
run_hook "$PE" '{"source":"clear","session_id":"s1"}'
[[ "$RC" == "0" && "$OUT" == *"[SCV resume]"* && "$OUT" != *"active conversation — "* ]] && ok "T10 기록 폴더가 없으면 머리말만 나온다 (종료 코드 0)" || fail "T10 기록 없음: rc=$RC"
mkdir -p "$PB/scv/journal"; printf 'garbage line without tabs\n\t\t\n%s\n' "$SIDB" >> "$PB/scv/journal/.help-rec-sessions"
run_hook "$PB" "{\"source\":\"clear\",\"session_id\":\"$SIDB\"}"
[[ "$RC" == "0" && "$OUT" == *"active conversation — scv/conversations/$BIG "* ]] && ok "T10 짝 표에 깨진 줄이 있어도 고른다 (종료 코드 0)" || fail "T10 깨진 표: rc=$RC"

# ---------- T11 지난 비우기 3번의 상태를 다시 만들면 방금 대화가 실린다 ----------
# 2026-11-30 22:57 · 12-01 07:25 · 08:51 의 모양: 구현 중인 계획 셋이 저마다 옛 대화를 원자료로 적고, 턴 끝 훅은 다른 파일에
# 방금 턴을 적고 있었다. 고치기 전의 고르기(scv_resume_pick 만)는 계획에 이어진 옛 대화를, 고친 훅은 방금 기록을 싣는다.
hit_old=0; hit_new=0
for k in 1 2 3; do
  PK="$(mkproj "replay$k")"
  for c in a b c; do
    conv "$PK" "20261127-00000$k-plan-$c.md" promoted "$(record 2)"$'\n'"OLD-TALK-MARK"
    plan "$PK" "20261127-t-plan-$c" "20261127-00000$k-plan-$c.md"
    touch -t "$(date -v-1d +%Y%m%d%H%M 2>/dev/null || date -d '1 day ago' +%Y%m%d%H%M)" "$PK/scv/conversations/20261127-00000$k-plan-$c.md"
  done
  conv "$PK" "$LIVE" promoted "$(record $(( 30 + k * 10 )))"; pair "$PK" "sess-$k" "$LIVE"
  LNS="$(cd "$PK" && for f in scv/conversations/*.md; do printf '%s\tpromoted\t%s\n' "$f" "$(stat -c %Y "$f" 2>/dev/null || stat -f %m "$f")"; done)"
  LNK="$(cd "$PK" && for c in a b c; do printf 'scv/conversations/20261127-00000%s-plan-%s.md\n' "$k" "$c"; done)"
  [[ "$(scv_resume_pick "$LNS" "$LNK" "$(date +%s)" 259200)" == "scv/conversations/$LIVE" ]] && hit_old=$(( hit_old + 1 ))
  run_hook "$PK" "{\"source\":\"clear\",\"session_id\":\"sess-$k\"}"
  [[ "$RC" == "0" && "$OUT" == *"active conversation — scv/conversations/$LIVE "* && "$OUT" == *"MARK-NEXT"* && "$OUT" != *"OLD-TALK-MARK"* ]] && hit_new=$(( hit_new + 1 ))
done
[[ "$hit_old" == "0" && "$hit_new" == "3" ]] && ok "T11 방금 대화가 실림 — 고치기 전의 고르기 ${hit_old}/3 · 고친 훅 ${hit_new}/3" || fail "T11 전 ${hit_old}/3 · 후 ${hit_new}/3"

# ---------- T12 세션 시작 훅이 느려지지 않는다 ----------
# 1 MB 기록에서 훅 한 번이 3초 안에 끝난다(두 번 돌려 작은 값). 고치기 전의 훅은 같은 기록에서 끝부분 자르기를 한 번 했고,
# 고친 훅은 세기 두 번 · 마지막 턴 뽑기 한 번 · 자르기 두 번을 한다 — 모두 글을 한 번씩 훑는 일이다.
MB="20261130-000004-mb.md"; SIDM="sess-mb"
PM="$(mkproj mb)"; conv "$PM" "$MB" promoted "$(record 1700)"; pair "$PM" "$SIDM" "$MB"
SZ="$(wc -c < "$PM/scv/conversations/$MB" | tr -d '[:space:]')"
(( SZ >= 1000000 )) && ok "T12 준비: 기록 ${SZ}바이트" || fail "T12 준비: 기록이 ${SZ}바이트뿐 (1,000,000 이상이어야 한다)"
best=999999
for r in 1 2 3; do   # 셋째는 앞의 두 번이 모두 넘었을 때만(2026-12 맥 러너 17번: 1,770 ~ 2,403ms). 한도는 그대로 3초다
  [[ $r -lt 3 || $best -ge 3000 ]] || break
  t0="$(perl -MTime::HiRes=time -e 'printf "%d", time * 1000' 2>/dev/null || echo 0)"
  run_hook "$PM" "{\"source\":\"clear\",\"session_id\":\"$SIDM\"}"
  t1="$(perl -MTime::HiRes=time -e 'printf "%d", time * 1000' 2>/dev/null || echo 0)"
  d=$(( t1 - t0 )); (( d < best )) && best=$d
done
n="$(nchars "$OUT")"
(( RC == 0 && n <= LIMIT && best < 3000 )) && ok "T12 1 MB 기록에서 훅 한 번 ${best}ms — 3,000ms 안, 실린 글 ${n}자" || fail "T12 ${best}ms · ${n}자 / rc=$RC"

echo
echo "test-resume-after-clear: PASS=$PASS FAIL=$FAIL"
[[ "$FAIL" -eq 0 ]]
