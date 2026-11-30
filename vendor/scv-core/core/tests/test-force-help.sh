#!/usr/bin/env bash
# test-force-help.sh — 매 턴 SCV 를 준비시키는 preflight(프로젝트 상태를 미리 싣기).
#
# 0.109.0 까지는 매 턴 맨 앞에 "help 를 먼저 부르라" 지시 블록이 있었고 이 검사의 앞 절반(T1~T4 · T17)이 그 문구를 잠갔다.
# 대화 기록을 턴 끝 훅이 쓰게 되면서 그 블록과 스위치 SCV_FORCE_HELP 가 없어졌다(계획 20261130-wookiya1364-help-rewrite-only) —
# 그 검사들은 "블록이 없다"는 검사로 바뀌었고, 진단 · 스위치 · 침묵 · 순수성 검사는 그대로다.
#
# 0.39.0 은 응답 종료 시점에 모델을 되돌려 세워 help 호출을 강제했다. 그 되돌림은
# 모델이 답을 다 쓴 뒤에 걸리므로, 되돌릴 때마다 답이 통째로 다시 생성됐다.
# 0.40.0 은 지점을 턴의 시작으로 옮긴다 — 진단을 미리 실어 보내면 확인하려고 액션을
# 한 번 더 부를 이유가 없어지고, 강제할 것도 남지 않는다.
#
# 0.41.0 은 그 지시가 무시되던 네 원인을 고친다: 자기모순·묻힌 위치·조건문 형태·
# 중복 블록. 그래서 이 검사는 텍스트의 **순서와 내용**을 직접 읽는다.
#
# 검사의 일부(T7~T9)는 대체된 계획에서 **이어받은** 것이다. 그 계획을 supersedes 로
# 선언하면 옛 검사가 회귀에서 빠지므로, 여기서 다시 세우지 않으면 조용히 사라진다.
#
# Covers TESTS.md T1–T15 of 20260901-wookiya1364-preflight-directive-strength.
#
# Run: bash core/tests/test-force-help.sh
set -uo pipefail

HERE="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
CORE="$HERE/.."
PROMPT_HOOK="$CORE/template/hooks/on-user-prompt.sh"
STOP_HOOK="$CORE/template/hooks/on-stop.sh"
GUARD_HOOK="$CORE/template/hooks/guard.sh"
FORCE_LIB="$CORE/scripts/lib/force-help.sh"
SETTINGS_LIB="$CORE/scripts/lib/settings.sh"
EXAMPLE="$CORE/template/scv/scv_settings.example.json"
PROBE="$CORE/scripts/help.sh"

PASS=0; FAIL=0
ok()   { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✖ FAIL: $1"; FAIL=$((FAIL + 1)); }

for f in "$PROMPT_HOOK" "$STOP_HOOK" "$FORCE_LIB"; do
  [[ -f "$f" ]] || { echo "✖ 없다: $f"; exit 1; }
done

WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
SESSION="sess-test"

P=""; STATE=""
new_proj() {  # <이름> [설정 JSON]
  local name="$1" settings="${2:-}"
  P="$WORK/$name"
  STATE="$WORK/state-$name"
  mkdir -p "$P/scv/raw" "$STATE"
  [[ -n "$settings" ]] && printf '%s\n' "$settings" > "$P/scv/scv_settings.json"
  return 0
}

run_prompt() {  # <프로젝트> → 프롬프트 훅 stdout
  ( cd "$1" &&
    CLAUDE_PLUGIN_ROOT="$CORE" SCV_GUARD_STATE="$STATE" bash "$PROMPT_HOOK" <<<"$(printf '{"prompt":"안녕","session_id":"%s"}' "$SESSION")" 2>/dev/null )
}

run_stop() {  # <프로젝트> [이벤트] → 종료 훅 stdout
  ( cd "$1" &&
    CLAUDE_PLUGIN_ROOT="$CORE" SCV_GUARD_STATE="$STATE" bash "$STOP_HOOK" <<<"$(printf '{"hook_event_name":"%s","session_id":"%s"}' "${2:-Stop}" "$SESSION")" 2>/dev/null )
}

is_block() { grep -q '"decision"[[:space:]]*:[[:space:]]*"block"' <<<"${1:-}"; }

MARK='\[SCV preflight\] 이번 턴의 프로젝트 상태를 함께 실었다'   # 준비가 켜져 있다는 표시줄 — 진단 바로 앞에 실린다

echo "── [T1] 표시줄 다음에 진단이 나오고, '도움말 먼저' 지시 블록은 없다 ──"
new_proj t1
OUT="$(run_prompt "$P")"
DIR_LINE="$(grep -n "$MARK" <<<"$OUT" | head -1 | cut -d: -f1)"
DIAG_LINE="$(grep -n "Current project diagnosis" <<<"$OUT" | head -1 | cut -d: -f1)"
if [[ -n "$DIR_LINE" && -n "$DIAG_LINE" && "$DIR_LINE" -lt "$DIAG_LINE" ]]; then
  ok "표시줄(${DIR_LINE}행)이 진단(${DIAG_LINE}행)보다 앞이다"
else
  fail "순서가 뒤집혔다 — 표시줄=${DIR_LINE:-없음} 진단=${DIAG_LINE:-없음}"
fi
for w in "SCV: 이 턴의 첫 행동" "help 액션을 지금 호출하라" "호출을 건너뛸 이유가 되지 않는다" "help 를 부른 뒤"; do
  grep -q "$w" <<<"$OUT" && fail "'도움말 먼저' 문구가 남아 있다: $w" || ok "없음: $w"
done

echo "── [T2] 갈래가 없다 — 판단보다 행동이 앞선다 ──"
# 0.41.0 까지는 세 갈래를 제시하고 고르게 했다. 고르는 일이 행동보다 앞에 있으면
# 그 판단이 곧 빠져나갈 구멍이 된다 — 애매한 턴 앞에서 침묵이 언제나 더 싸다.
grep -qE "^  A\.|^  B\.|^  C\." <<<"$OUT" && fail "갈래 표지가 남아 있다" || ok "A/B/C 갈래 표지 없음"
grep -q "셋 중 하나를 고르" <<<"$OUT" && fail "여전히 고르라고 한다" || ok "고르라는 문장 없음"
grep -q "바로 답하라" <<<"$OUT" && fail "부르지 말라는 출구가 남아 있다" || ok "부르지 말라는 출구 없음"

echo "── [T5] 같은 요구를 하는 블록이 하나뿐이다 ──"
grep -q "\[SCV always-on\]" <<<"$OUT" && fail "옛 라우팅 표지가 따로 나온다" || ok "옛 표지 없음 — 한 블록으로 합쳐졌다"

echo "── [T6] 진단은 여전히 실린다 ──"
grep -q "Current project diagnosis" <<<"$OUT" && ok "진단이 지시 뒤에 있다" || fail "진단이 사라졌다"

echo "── [T7] 전체 스위치를 끄면 아무 것도 주입하지 않는다 (이어받음) ──"
new_proj t7 '{"SCV_ALWAYS_ON": "off"}'
OUT="$(run_prompt "$P")"
grep -q "$MARK" <<<"$OUT" && fail "off 인데 표시줄이 있다" || ok "표시줄 없음"
grep -q "Current project diagnosis" <<<"$OUT" && fail "off 인데 진단이 있다" || ok "진단 없음"

echo "── [T8] off 만 끈다 (이어받음) ──"
for v in off OFF; do
  new_proj "t8$v" "{\"SCV_ALWAYS_ON\": \"$v\"}"
  grep -q "$MARK" <<<"$(run_prompt "$P")" \
    && fail "$v 인데 켜져 있다" || ok "$v → 꺼짐"
done
for v in on maybe; do
  new_proj "t8$v" "{\"SCV_ALWAYS_ON\": \"$v\"}"
  grep -q "$MARK" <<<"$(run_prompt "$P")" \
    && ok "$v → 켜짐" || fail "$v 인데 꺼졌다"
done

echo "── [T9] 쉬운말 스위치와 독립이다 (이어받음) ──"
new_proj t9 '{"SCV_PLAIN_LANGUAGE": "off"}'
OUT="$(run_prompt "$P")"
grep -q "\[SCV plain language\]" <<<"$OUT" && fail "쉬운말 off 인데 그 블록이 있다" || ok "쉬운말 블록 없음"
grep -q "$MARK" <<<"$OUT" && ok "표시줄 · 진단은 그대로 있다" || fail "쉬운말 off 가 진단까지 껐다"

echo "── [T10] 없어진 스위치(SCV_FORCE_HELP=off)가 남아 있어도 진단은 실린다 ──"
new_proj t10 '{"SCV_FORCE_HELP": "off"}'
OUT="$(run_prompt "$P")"
grep -q "$MARK" <<<"$OUT" && ok "표시줄이 있다" || fail "표시줄이 사라졌다"
grep -q "Current project diagnosis" <<<"$OUT" && ok "진단이 실린다(옛 값은 읽지 않는다)" || fail "옛 설정이 진단을 껐다"
[[ "$(grep -c '^\[SCV 설정\] 쓰이지 않는 설정.*SCV_FORCE_HELP' <<<"$OUT")" == 1 ]] && ok "쓰이지 않는 설정이라고 한 줄로 알린다" || fail "옛 설정 알림이 없다"

echo "── [T11] 되돌림은 여전히 없다 ──"
new_proj t11; run_prompt "$P" >/dev/null
blocked=0
for _ in 1 2 3 4 5; do is_block "$(run_stop "$P")" && blocked=$((blocked+1)); done
[[ $blocked -eq 0 ]] && ok "5회 모두 차단 없음" || fail "${blocked}회 되돌렸다"

echo "── [T12] scv 폴더가 없으면 아무 출력도 없다 ──"
mkdir -p "$WORK/t12"; STATE="$WORK/state-t12"
OUT="$( cd "$WORK/t12" &&
  CLAUDE_PLUGIN_ROOT="$CORE" bash "$PROMPT_HOOK" <<<"$(printf '{"prompt":"x","session_id":"%s"}' "$SESSION")" 2>/dev/null )"; rc=$?
[[ $rc -eq 0 && -z "$OUT" ]] && ok "프롬프트 훅 무출력·exit 0" || fail "침묵 위반 (rc=$rc)"
OUT="$( cd "$WORK/t12" &&
  CLAUDE_PLUGIN_ROOT="$CORE" bash "$STOP_HOOK" <<<"$(printf '{"hook_event_name":"Stop","session_id":"%s"}' "$SESSION")" 2>/dev/null )"; rc=$?
[[ $rc -eq 0 && -z "$OUT" ]] && ok "종료 훅 무출력·exit 0" || fail "침묵 위반 (rc=$rc)"

echo "── [T13] 점검을 못 돌려도 표시줄은 나간다 ──"
new_proj t13
FAKE="$WORK/fakecore"; mkdir -p "$FAKE/scripts/lib"
cp "$FORCE_LIB" "$FAKE/scripts/lib/force-help.sh"
cp "$SETTINGS_LIB" "$FAKE/scripts/lib/settings.sh" 2>/dev/null || true
OUT="$( cd "$P" &&
  CLAUDE_PLUGIN_ROOT="$FAKE" bash "$PROMPT_HOOK" <<<"$(printf '{"prompt":"x","session_id":"%s"}' "$SESSION")" 2>/dev/null )"; rc=$?
[[ $rc -eq 0 ]] && ok "종료 코드 0" || fail "rc=$rc"
grep -q "$MARK" <<<"$OUT" && ok "표시줄은 나온다" || fail "점검 실패가 표시줄까지 막았다"

echo "── [T14] 문구 생성부가 순수성 계약을 지킨다 ──"
OUT="$(bash "$CORE/scripts/check-purity.sh" "$FORCE_LIB" 2>&1)"
grep -q '^OK  purity' <<<"$OUT" && ok "순수성 계약 통과" || fail "순수성 위반: $OUT"

echo "── [T15] 저널 기록이 그대로다 ──"
# 저널 검사(test-journal.sh)는 집중 시험 묶음에서 따로 돈다 — 여기서 통째로 다시 돌리던 것은
# 같은 검사를 두 번 하는 것이라 뺐다(2026-10-28, CI 단축). 그 파일이 있는지만 본다.
[[ -f "$CORE/tests/test-journal.sh" ]] && ok "저널 검사는 묶음에서 따로 돈다 (core/tests/test-journal.sh)" \
  || fail "저널 검사 파일이 없다 — core/tests/test-journal.sh"

echo "── [T16] 전체 스위치는 등록부와 예시 파일에 있고, 없어진 스위치는 둘 다에 없다 (이어받음) ──"
# 옛 라우팅 검사가 SCV_ALWAYS_ON 의 등록을 지켰다. 그 계획을 대체하므로 여기서
# 이어받는다 — 등록되지 않은 키는 사용자가 존재를 알 수 없는 숨은 스위치가 된다.
# shellcheck source=/dev/null
source "$SETTINGS_LIB"
k=SCV_ALWAYS_ON
grep -q "$k" <<<"$SCV_PLAIN_KEYS" && ok "$k 이 공개 키 목록에 있다" || fail "$k 이 등록부에 없다"
grep -q "$k" <<<"$SCV_SECRET_KEYS" && fail "$k 이 비밀 키 목록에 들어갔다" || ok "$k 은 비밀 키가 아니다"
grep -q "\"$k\": \"on\"" "$EXAMPLE" && ok "$k 예시 기본값 on" || fail "$k 예시 기본값 없음"
python3 - "$EXAMPLE" <<'PY2' && ok "전체 스위치의 설명이 _doc 에 있고 help 라우팅을 말하지 않는다" || fail "_doc 설명 누락 · 옛 설명"
import json, sys
d = json.load(open(sys.argv[1]))
doc = d.get("_doc", {})
assert doc.get("SCV_ALWAYS_ON", "").strip() and "help 라우팅" not in doc["SCV_ALWAYS_ON"]
PY2
! grep -q "SCV_FORCE_HELP" <<<"$SCV_PLAIN_KEYS" && ! grep -q "SCV_FORCE_HELP" "$EXAMPLE" \
  && ok "없어진 스위치 SCV_FORCE_HELP 는 등록부 · 예시 파일에 없다" || fail "없어진 스위치가 남아 있다"

echo "── [T18] 도움말 규약이 기록을 모델에게 맡기지 않는다 ──"
# 0.109.0 까지는 help 가 "돌려보내지 않고 항상 기록한다"로 출구를 막았다. 지금은 기록을 턴 끝 훅이 쓰고 도움말은 재작성만 한다
# (계획 20261130-wookiya1364-help-rewrite-only) — 그 사실이 적혀 있고, 모델에게 기록을 맡기는 옛 문장이 없는지를 본다.
HELP_PROTO="$CORE/protocols/help.md"
if [[ -f "$HELP_PROTO" ]]; then
  grep -q "the turn-end hook writes the" "$HELP_PROTO" && grep -q "contracts/recording.md" "$HELP_PROTO" \
    && ok "기록은 턴 끝 훅이 쓴다고 적혀 있다" || fail "기록 주체 문장이 없다"
  ! grep -qi "nothing worth keeping" "$HELP_PROTO" && ! grep -q "conversation file this session is already writing" "$HELP_PROTO" \
    && ! grep -q "it is one journal line" "$HELP_PROTO" && ! grep -qE 'journal-append\.sh|^## Turn ' "$HELP_PROTO" \
    && ok "모델이 대화 파일 · 저널에 쓰라는 옛 문장이 없다" || fail "기록을 모델에게 맡기는 문장이 남아 있다"
  ! grep -q "resume or new\|resume-or-new" "$HELP_PROTO" \
    && ok "이어받을지 되묻게 하지 않는다" || fail "되묻기 문장이 남아 있다"
else
  fail "help 프로토콜을 찾을 수 없다: $HELP_PROTO"
fi

echo "── [T20] 위임 스위치 — 기본 꺼짐, on 만 켠다 (v0.46.0+) ──"
new_proj t20; OUT="$(run_prompt "$P")"
grep -q "\[SCV delegate\]" <<<"$OUT" && fail "스위치 없음인데 위임 블록이 있다" || ok "기본: 위임 블록 없음"
new_proj t20on '{"SCV_DELEGATE_EFFORT": "on"}'; OUT="$(run_prompt "$P")"
grep -q "\[SCV delegate\]" <<<"$OUT" && ok "on → 위임 블록 있음" || fail "on 인데 위임 블록이 없다"
grep -q "$MARK" <<<"$OUT" && ok "표시줄 · 진단은 그대로" || fail "위임 스위치가 진단을 껐다"
new_proj t20both '{"SCV_DELEGATE_EFFORT": "on", "SCV_ALWAYS_ON": "off"}'; OUT="$(run_prompt "$P")"
grep -q "\[SCV delegate\]" <<<"$OUT" && ok "항상-켬 off 여도 위임 블록은 자기 스위치만 본다" || fail "항상-켬 off 가 위임 블록까지 껐다"

echo "─────────────────────────────"
echo "  통과 $PASS · 실패 $FAIL"
[[ $FAIL -eq 0 ]] && { echo "  ALL GATES OK"; exit 0; } || exit 1
