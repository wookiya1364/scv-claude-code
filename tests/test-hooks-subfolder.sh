#!/usr/bin/env bash
# test-hooks-subfolder.sh — 훅은 작업 폴더가 프로젝트의 아래 폴더에 있어도 돈다(계획 20261204-wookiya1364-hooks-find-project-root).
#
# 왜: 훅 다섯의 첫 가드가 `[[ -d scv ]] || exit 0` 이었다 — 작업 폴더에 scv 폴더가 있는지만 봤다. 세션의 작업 폴더가
# 프로젝트의 아래 폴더(계획 폴더)에 남아 있던 실제 세션에서, 턴 13개 중 12개가 대화 기록에 적히지 않았고(턴 끝 훅이
# 18 ~ 32 ms 만에 끝남) 사람이 보낸 글 12개 중 10개에 매 턴 규칙이 실리지 않았다. 비운 뒤의 요약은 3시간 반 전의 턴을 가리켰다.
# H1 매 턴 훅이 아래 폴더에서도 규칙을 싣는다 · H2 아래 폴더에서 끝난 턴이 프로젝트의 대화 기록에 적힌다 ·
# H3 깊은 아래 폴더 · H4 SCV 를 쓰지 않는 폴더는 조용하다 · H5 저장소의 경계를 넘지 않는다 ·
# H6 나머지 훅 셋도 프로젝트를 찾는다 · H7 훅 틀에 작업 폴더만 보는 가드가 없고 찾는 줄이 다섯 곳에서 같다.
set -uo pipefail

CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOKS="$CORE/template/hooks"; MP="$CORE/scripts/model-prompting.sh"
PROMPT_HOOK="$HOOKS/on-user-prompt.sh"; STOP_HOOK="$HOOKS/on-stop.sh"; START_HOOK="$HOOKS/on-session-start.sh"
CHOICE_HOOK="$HOOKS/on-choice-answer.sh"; LANG_HOOK="$HOOKS/on-lang-check.sh"
FIVE=("$PROMPT_HOOK" "$STOP_HOOK" "$START_HOOK" "$CHOICE_HOOK" "$LANG_HOOK")
FIX="$CORE/tests/fixtures/model-prompting"
command -v jq >/dev/null 2>&1 || { echo "jq 없음 — 이 검사는 jq 가 필요하다" >&2; exit 1; }
PASS=0; FAIL=0
ok()   { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✖ FAIL: $1"; FAIL=$((FAIL + 1)); }
eq()   { if [[ "$2" == "$3" ]]; then ok "$1"; else fail "$1 — 기대 [$3] 실제 [$2]"; fi; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-hooksub.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
cp -R "$FIX/guides" "$WORK/guides"
{ cat "$FIX/profile.env"; printf 'SCV_PROMPTING_GUIDES=%s\nSCV_AUTO_PROMPT_TAGS=task-notification\n' "$WORK/guides"; } > "$WORK/profile.env"
export SCV_HOST_PROFILE="$WORK/profile.env" GIT_AUTHOR_NAME="Hook User"

new_repo() {  # <이름> → 저장소 경로(맨 위에 .git 과 scv/, 아래 폴더 둘). 기록과 상관없는 검사는 끈다.
  local r="$WORK/$1"; mkdir -p "$r/scv/journal" "$r/scv/promote/x" "$r/src/a/b/c"
  (cd "$r" && git init -q 2>/dev/null) || true
  jq -n '{SCV_LANG:"korean", SCV_ANSWER_LINT:"off", SCV_FINISH_REPORT:"off", SCV_SHOW_REAL:"off", SCV_GEAR_DETECT:"off"}' > "$r/scv/scv_settings.json"
  printf '%s' "$r"
}
prompt_at() {  # <돌릴 폴더> <세션> <사용자 글> → 매 턴 훅 출력
  (cd "$1" && jq -cn --arg p "$3" --arg s "$2" '{prompt:$p,session_id:$s}' | CLAUDE_PLUGIN_ROOT="$CORE" bash "$PROMPT_HOOK" 2>/dev/null || true)
}
stop_at() {  # <돌릴 폴더> <세션> <원본 기록> <마지막 답> → 종료 훅 출력
  (cd "$1" && jq -cn --arg p "$3" --arg a "$4" --arg s "$2" '{transcript_path:$p,last_assistant_message:$a,session_id:$s,stop_hook_active:false}' \
     | CLAUDE_PLUGIN_ROOT="$CORE" bash "$STOP_HOOK" 2>/dev/null || true)
}
register() {  # <저장소> <세션> <다시 쓴 요청> — 모델이 프로젝트 폴더에서 부르는 등록
  (cd "$1" && printf 'scope | - | 변경 없음 — 시험\nrewrite | - | %s\n' "$3" | bash "$MP" register --model vendor-model-a --session "$2" >/dev/null 2>&1 || true)
}
tr_turn() {  # <파일> <사용자 글> <답 글>
  jq -cn --arg t "$2" '{type:"user",message:{content:$t}}' >> "$1"
  jq -cn --arg t "$3" '{type:"assistant",message:{content:[{type:"text",text:$t}]}}' >> "$1"
}
convs() { ls "$1/scv/conversations" 2>/dev/null | grep -c '\.md$' || true; }
run_quiet() {  # <돌릴 폴더> <훅> <입력> → "끝 값:출력 바이트"
  local out rc
  out="$(cd "$1" && printf '%s' "$3" | CLAUDE_PLUGIN_ROOT="$CORE" bash "$2" 2>/dev/null)"; rc=$?
  printf '%s:%s' "$rc" "$(printf '%s' "$out" | LC_ALL=C wc -c | tr -d '[:space:]')"
}

echo "H1 매 턴 훅 — 아래 폴더에서도 규칙이 실린다"
R="$(new_repo h1)"
TOP="$(prompt_at "$R" s1 "고쳐 줘")"; SUB="$(prompt_at "$R/scv/promote/x" s1 "고쳐 줘")"
[[ "$TOP" == *"[SCV 언어]"* ]] && ok "맨 위 폴더: 언어 규칙 줄이 있다" || fail "맨 위 폴더: 언어 규칙 줄이 없다"
[[ "$SUB" == *"[SCV 언어]"* ]] && ok "계획 폴더: 언어 규칙 줄이 있다" || fail "계획 폴더: 언어 규칙 줄이 없다(출력 $(printf '%s' "$SUB" | wc -c | tr -d ' ')바이트)"

echo "H2 턴 끝 훅 — 아래 폴더에서 끝난 턴이 프로젝트의 대화 기록에 적힌다"
R="$(new_repo h2)"; TR="$WORK/h2.jsonl"
prompt_at "$R/scv/promote/x" s2 "환불 버튼을 고쳐 줘" >/dev/null
register "$R" s2 "환불 버튼을 고친다"
tr_turn "$TR" "환불 버튼을 고쳐 줘" "**고쳤음**"$'\n'"- 버튼을 고침"
stop_at "$R/scv/promote/x" s2 "$TR" "**고쳤음**"$'\n'"- 버튼을 고침" >/dev/null
eq "프로젝트의 대화 기록 파일 수" "$(convs "$R")" "1"
eq "턴 블록 수" "$(cat "$R"/scv/conversations/*.md 2>/dev/null | grep -c '^## Turn 1 ' || true)" "1"
[[ ! -e "$R/scv/promote/x/scv" ]] && ok "계획 폴더 안에 scv 폴더가 생기지 않는다" || fail "계획 폴더 안에 scv 폴더가 생겼다"

echo "H3 깊은 아래 폴더"
R="$(new_repo h3)"
DEEP="$(prompt_at "$R/src/a/b/c" s3 "고쳐 줘")"
[[ "$DEEP" == *"[SCV 언어]"* ]] && ok "src/a/b/c: 언어 규칙 줄이 있다" || fail "src/a/b/c: 언어 규칙 줄이 없다"

echo "H4 SCV 를 쓰지 않는 폴더 — 조용하다"
P="$WORK/plain"; mkdir -p "$P/sub"; (cd "$P" && git init -q 2>/dev/null) || true
QUIET=0
for where in "$P" "$P/sub"; do
  for hook in "${FIVE[@]}"; do
    [[ "$(run_quiet "$where" "$hook" '{"prompt":"x","session_id":"s4","source":"clear"}')" == "0:0" ]] && QUIET=$((QUIET + 1))
  done
done
eq "끝 값 0 · 출력 0바이트인 실행 수" "$QUIET" "10"
eq "새로 생긴 파일 수" "$(find "$P" -type f -not -path '*/.git/*' | wc -l | tr -d '[:space:]')" "0"

echo "H5 저장소의 경계를 넘지 않는다"
R="$(new_repo h5)"; IN="$R/vendor/inner"; mkdir -p "$IN/sub"; (cd "$IN" && git init -q 2>/dev/null) || true
TR="$WORK/h5.jsonl"; tr_turn "$TR" "안쪽 일" "**끝**"
OUT="$(prompt_at "$IN" s5 "안쪽 일")$(prompt_at "$IN/sub" s5 "안쪽 일")$(stop_at "$IN/sub" s5 "$TR" "**끝**")"
eq "안쪽 저장소에서의 출력 바이트" "$(printf '%s' "$OUT" | LC_ALL=C wc -c | tr -d '[:space:]')" "0"
eq "바깥 저장소의 대화 기록 파일 수" "$(convs "$R")" "0"

echo "H6 나머지 훅 셋도 아래 폴더에서 프로젝트를 찾는다"
R="$(new_repo h6)"
START_IN='{"session_id":"s6","source":"clear","hook_event_name":"SessionStart"}'
eq "세션 시작 훅(계획 폴더)의 끝 값" "$(run_quiet "$R/scv/promote/x" "$START_HOOK" "$START_IN" | cut -d: -f1)" "0"
eq "프로젝트의 짝 표에 남은 그 세션의 줄 수" "$(grep -c 's6' "$R/scv/journal/.help-rec-sessions" 2>/dev/null || true)" "1"
eq "선택 답 훅(계획 폴더)의 끝 값" "$(run_quiet "$R/scv/promote/x" "$CHOICE_HOOK" '{"session_id":"s6"}' | cut -d: -f1)" "0"
eq "언어 검사 훅(계획 폴더)의 끝 값" "$(run_quiet "$R/scv/promote/x" "$LANG_HOOK" '{"session_id":"s6"}' | cut -d: -f1)" "0"

echo "H7 훅 틀에 작업 폴더만 보는 가드가 없고, 찾는 줄이 다섯 곳에서 같다"
OLD=0; SUMS=""
for hook in "${FIVE[@]}"; do
  OLD=$((OLD + $(grep -c '^\[\[ -d scv \]\] || exit 0' "$hook" || true)))
  SUMS+="$(sed -n '/^# >>> scv-project-root/,/^# <<< scv-project-root/p' "$hook" | cksum | cut -d' ' -f1,2)"$'\n'
done
eq "작업 폴더만 보는 옛 가드의 수" "$OLD" "0"
eq "찾는 줄의 지문 가짓수" "$(printf '%s' "$SUMS" | sort -u | grep -c . || true)" "1"
[[ "$(printf '%s' "$SUMS" | head -n 1)" != "4294967295 0" ]] && ok "찾는 줄이 비어 있지 않다" || fail "찾는 줄이 비어 있다"

echo
echo "통과 $PASS · 실패 $FAIL"
[[ "$FAIL" -eq 0 ]]
