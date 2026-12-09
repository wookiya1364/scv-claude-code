#!/usr/bin/env bash
# test-live.sh — 고정 폴더의 엔진 scripts/live.sh 검사.
#
# 고정 폴더: 모드를 늘 같은 자리의 폴더에서 읽히게 해, 업데이트가 그 폴더의 파일을 바꾸면 열린 세션이 다시 불러오기
# 입력 없이 스스로 다시 읽게 한다. 순수 단계(자리 · 설정 두 줄 · 옮길 파일 고르기)는 값만 넣어 보고, 부수효과(켜기 ·
# 맞추기 · 끄기)는 가짜 claude 와 임시 설정 폴더로 본다. 실제 설정 파일 · 설치본은 건드리지 않는다.
# Run: bash tests/test-live.sh
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
L="$ROOT/scripts/live.sh"; M="$ROOT/scripts/mods.sh"
PASS=0; FAIL=0
ok()   { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✖ FAIL: $1"; FAIL=$((FAIL + 1)); }
[[ -f "$L" ]] || { echo "✖ 없음: $L"; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "jq 없음 — 이 검사는 jq 가 필요하다" >&2; exit 1; }
W="$(mktemp -d "${TMPDIR:-/tmp}/scv-live-test.XXXXXX")"; trap 'rm -rf "$W"' EXIT
# shellcheck source=../scripts/live.sh
source "$L"
DK=CLAUDE_CODE_PLUGIN_DIRS; WK=CLAUDE_CODE_PLUGIN_DIR_WATCH
D=/home/u/.claude/scv-live/scv-dashboard

echo "── [T1] 자리와 구분자 ──"
[[ "$(live_dir_of /home/u/.claude scv-dashboard)" == "$D" ]] && ok "고정 폴더의 자리" || fail "자리: $(live_dir_of /home/u/.claude scv-dashboard)"
[[ "$(live_dir_of /home/u/.claude/ scv-dashboard)" == "$D" ]] && ok "끝의 빗금은 하나로" || fail "끝 빗금"
[[ "$(live_sep_of Darwin)$(live_sep_of Linux)$(live_sep_of MINGW64_NT-10.0)" == "::;" ]] && ok "구분자: 맥 · 리눅스 ':' 윈도우 ';'" || fail "구분자"

# same_rest <앞 글> <뒤 글> — 두 줄을 뺀 나머지 값이 같은가
same_rest() {
  local f='del(.env[$d], .env[$w]) | if ((.env // {}) | length) == 0 then del(.env) else . end'
  [[ "$(printf '%s' "$1" | jq -S --arg d "$DK" --arg w "$WK" "$f")" == "$(printf '%s' "$2" | jq -S --arg d "$DK" --arg w "$WK" "$f")" ]]
}
has_two() { [[ "$(printf '%s' "$1" | jq -r --arg d "$DK" --arg w "$WK" '"\(.env[$d])|\(.env[$w])"')" == "$2|1" ]]; }

echo "── [T2] 설정 글에 두 줄 더하기 ──"
S1=$'{\n  "model": "x",\n  "enabledPlugins": {\n    "a@b": true\n  }\n}'
N1="$(live_env_add "$S1" "$D" :)" && has_two "$N1" "$D" && same_rest "$S1" "$N1" && ok "환경 칸이 없는 글: 두 줄이 생기고 나머지는 그대로" || fail "환경 칸 없음: $N1"
[[ "$(printf '%s\n' "$N1" | grep -c .)" -eq $(( $(printf '%s\n' "$S1" | grep -c .) + 4 )) ]] && ok "줄은 4개만 늘어남(칸의 여닫는 줄 + 두 줄)" || fail "늘어난 줄 수"
[[ "$(diff <(printf '%s\n' "$S1") <(printf '%s\n' "$N1") | grep -c '^<')" -eq 0 ]] && ok "있던 줄은 글자 하나 바뀌지 않음" || fail "있던 줄이 바뀜"
S2=$'{\n  "env": {\n    "OTHER": "1"\n  },\n  "model": "x"\n}'
N2="$(live_env_add "$S2" "$D" :)" && has_two "$N2" "$D" && same_rest "$S2" "$N2" && ok "환경 칸에 다른 값만 있는 글: 두 줄이 더해짐" || fail "다른 값만: $N2"
[[ "$(diff <(printf '%s\n' "$S2") <(printf '%s\n' "$N2") | grep -c '^<')" -eq 0 ]] && ok "있던 줄은 그대로" || fail "있던 줄이 바뀜(2)"
N3="$(live_env_add "$N2" "$D" :)" && [[ "$N3" == "$N2" ]] && ok "두 줄이 이미 있으면 글자까지 같다" || fail "이미 있음: 글이 바뀜"
S4=$'{\n  "env": {\n    "CLAUDE_CODE_PLUGIN_DIRS": "/other/dir",\n    "OTHER": "1"\n  }\n}'
N4="$(live_env_add "$S4" "$D" :)" && has_two "$N4" "/other/dir:$D" && same_rest "$S4" "$N4" && ok "다른 폴더가 적혀 있으면 뒤에 붙인다" || fail "다른 폴더: $N4"
N5="$(live_env_add '{}' "$D" :)" && has_two "$N5" "$D" && ok "빈 설정 글" || fail "빈 글: $N5"
S6=$'{\n  "env": {},\n  "model": "x"\n}'
N6="$(live_env_add "$S6" "$D" :)" && has_two "$N6" "$D" && same_rest "$S6" "$N6" && ok "빈 환경 칸" || fail "빈 환경 칸: $N6"
N7="$(live_env_add '{"env": {"A": "1"}}' "$D" :)" && fail "읽지 못하는 꼴인데 글을 냄: $N7" || ok "읽지 못하는 꼴(한 줄에 든 환경 칸)은 실패로 답한다 — 손대지 않는다"
N8="$(live_env_add "$S1" 'C:/Users/u/.claude/scv-live/scv-dashboard' ';')" && has_two "$N8" 'C:/Users/u/.claude/scv-live/scv-dashboard' && ok "윈도우 꼴의 경로" || fail "윈도우 경로: $N8"

echo "── [T3] 두 줄 빼기 ──"
R1="$(live_env_remove "$N1" "$D" :)" && [[ "$R1" == "$S1" ]] && ok "더한 뒤 빼면 처음 글과 같다(환경 칸 없음)" || fail "되돌리기 1: $R1"
R2="$(live_env_remove "$N2" "$D" :)" && [[ "$R2" == "$S2" ]] && ok "더한 뒤 빼면 처음 글과 같다(다른 값만)" || fail "되돌리기 2: $R2"
R4="$(live_env_remove "$N4" "$D" :)" && [[ "$(printf '%s' "$R4" | jq -r --arg d "$DK" '.env[$d]')" == /other/dir ]] && ok "다른 폴더는 남긴다" || fail "되돌리기 4: $R4"
[[ "$(printf '%s' "$R4" | jq -r --arg w "$WK" '.env[$w]')" == 1 ]] && ok "다른 폴더가 남으면 지켜보기 줄도 남긴다" || fail "지켜보기 줄이 빠짐"
R0="$(live_env_remove "$S2" "$D" :)" && [[ "$R0" == "$S2" ]] && ok "두 줄이 없으면 글자까지 같다" || fail "없는데 바뀜"

echo "── [T4] 옮길 파일 고르기 ──"
SRC=$'1-1 a.txt\n2-2 b.txt\n3-3 hooks/c.ts\n9-9 hooks/d.ts\n8-8 hooks/e.ts\n7-7 new.txt'
DST=$'1-1 a.txt\n2-2 b.txt\n3-3 hooks/c.ts\n4-4 hooks/d.ts\n5-5 hooks/e.ts\n6-6 gone.txt\n0-0 .claude-plugin/types/x.d.ts'
PREV=$'a.txt\nb.txt\nhooks/c.ts\nhooks/d.ts\nhooks/e.ts\ngone.txt'
PLAN="$(live_copy_plan "$SRC" "$DST" "$PREV")"
[[ "$(printf '%s\n' "$PLAN" | grep '^W ' | sort | tr '\n' ' ')" == "W hooks/d.ts W hooks/e.ts W new.txt " ]] && ok "쓸 것: 바뀐 2개 + 새 1개" || fail "쓸 목록: $PLAN"
[[ "$(printf '%s\n' "$PLAN" | grep '^D ' | tr '\n' ' ')" == "D gone.txt " ]] && ok "지울 것: 앞서 썼고 새 버전에 없는 1개" || fail "지울 목록: $PLAN"
grep -q 'types/x.d.ts' <<<"$PLAN" && fail "엔진이 만든 파일을 건드림" || ok "앞서 쓰지 않은 파일(엔진이 만든 것)은 지우지 않는다"
[[ -z "$(live_copy_plan "$SRC" "$SRC" "")" ]] && ok "같으면 할 일이 없다" || fail "같은데 할 일이 나옴"

# ── 부수효과: 가짜 claude 와 임시 설정 폴더 ──
mkdir -p "$W/bin" "$W/cfg" "$W/v1/.claude-plugin" "$W/v1/hooks" "$W/v2/.claude-plugin" "$W/v2/hooks"
echo '{"name":"scv-dashboard","version":"1.0.0"}' > "$W/v1/.claude-plugin/plugin.json"
echo 'one' > "$W/v1/hooks/register.tsx"; echo 'old' > "$W/v1/hooks/gone.ts"; echo 'x' > "$W/v1/.in_use"
echo '{"name":"scv-dashboard","version":"2.0.0"}' > "$W/v2/.claude-plugin/plugin.json"
echo 'two' > "$W/v2/hooks/register.tsx"; echo 'new' > "$W/v2/hooks/added.ts"
cat > "$W/bin/claude" <<'FC'
#!/usr/bin/env bash
[[ "$1" == plugin ]] || exit 9; shift
echo "$*" >> "$FC_DIR/calls"
case "$*" in
  "marketplace list --json") echo '[{"name":"scv-mods","source":"github"}]' ;;
  "list --json") printf '[{"id":"scv-dashboard@scv-mods","version":"%s","scope":"user","enabled":true,"installPath":"%s"}]\n' "$(cat "$FC_DIR/ver")" "$(cat "$FC_DIR/path")" ;;
  "marketplace update "*) : ;;
  "update "*) echo 2.0.0 > "$FC_DIR/ver"; cat "$FC_DIR/next" > "$FC_DIR/path" ;;
  *) exit 8 ;;
esac
exit 0
FC
chmod +x "$W/bin/claude"
mkdir -p "$W/fc"; echo 1.0.0 > "$W/fc/ver"; echo "$W/v1" > "$W/fc/path"; echo "$W/v2" > "$W/fc/next"; : > "$W/fc/calls"
live() { FC_DIR="$W/fc" SCV_CLAUDE_BIN="$W/bin/claude" SCV_LIVE_CONFIG_DIR="$W/cfg" bash "$L" "$@" 2>&1; }
LD="$W/cfg/scv-live/scv-dashboard"

echo "── [T5] 켜기 ──"
printf '%s\n' "$S2" > "$W/cfg/settings.json"
O="$(live status scv-dashboard)"; grep -q '^LIVE: scv-dashboard off$' <<<"$O" && ok "처음에는 꺼져 있다" || fail "처음 상태: $O"
O="$(live on scv-dashboard)"; RC=$?
[[ $RC -eq 0 ]] && grep -q "^LIVE: scv-dashboard on $LD\$" <<<"$O" && ok "켜짐을 알린다" || fail "켜기($RC): $O"
[[ "$(cat "$LD/hooks/register.tsx" 2>/dev/null)" == one && -f "$LD/.claude-plugin/plugin.json" ]] && ok "설치본의 파일이 고정 폴더에 있다" || fail "고정 폴더의 파일"
[[ ! -e "$LD/.in_use" ]] && ok "엔진의 표시 파일은 옮기지 않는다" || fail "표시 파일을 옮김"
has_two "$(cat "$W/cfg/settings.json")" "$LD" && same_rest "$S2" "$(cat "$W/cfg/settings.json")" && ok "설정 파일에 두 줄, 나머지는 그대로" || fail "설정 파일: $(cat "$W/cfg/settings.json")"
[[ "$(cat "$W/cfg/settings.json.scv-live-backup" 2>/dev/null)" == "$S2" ]] && ok "고치기 전 파일을 옆에 남긴다" || fail "고치기 전 파일이 없음"
grep -q '^NEXT: ' <<<"$O" && ok "세션을 새로 열라고 알린다" || fail "다음 할 일 줄이 없음"
O="$(live status scv-dashboard)"; grep -q "^LIVE: scv-dashboard on $LD\$" <<<"$O" && ok "상태: 켜짐" || fail "켠 뒤 상태: $O"
O="$(live on scv-dashboard)"; [[ "$(cat "$W/cfg/settings.json" | grep -c "$DK")" -eq 1 ]] && ok "두 번 켜도 줄은 하나" || fail "두 번 켜기"

echo "── [T6] 맞추기 ──"
mkdir -p "$LD/.claude-plugin/types"; echo 'engine' > "$LD/.claude-plugin/types/x.d.ts"
O="$(live sync)"; grep -q '^LIVE: scv-dashboard unchanged$' <<<"$O" && ok "같은 버전이면 바꾸지 않는다" || fail "같은 버전: $O"
cat "$W/fc/next" > "$W/fc/path"; echo 2.0.0 > "$W/fc/ver"
O="$(live sync)"; grep -q '^LIVE: scv-dashboard synced 2.0.0$' <<<"$O" && ok "새 버전으로 맞췄다고 알린다" || fail "맞추기: $O"
[[ "$(cat "$LD/hooks/register.tsx")" == two && "$(cat "$LD/hooks/added.ts")" == new ]] && ok "바뀐 파일과 새 파일을 썼다" || fail "쓴 파일"
[[ ! -e "$LD/hooks/gone.ts" ]] && ok "새 버전에 없는 파일은 지웠다" || fail "없어진 파일이 남음"
[[ "$(cat "$LD/.claude-plugin/types/x.d.ts")" == engine ]] && ok "엔진이 만든 파일은 그대로다" || fail "엔진의 파일을 건드림"
grep -q '"version":"2.0.0"' "$LD/.claude-plugin/plugin.json" && ok "버전 글도 새 버전이다" || fail "버전 글"

echo "── [T7] 모드 업데이트가 고정 폴더를 맞춘다 ──"
echo 1.0.0 > "$W/fc/ver"; echo "$W/v1" > "$W/fc/path"; live sync >/dev/null
O="$(FC_DIR="$W/fc" SCV_CLAUDE_BIN="$W/bin/claude" SCV_LIVE_CONFIG_DIR="$W/cfg" bash "$M" update 2>&1)"
grep -q '^RESULT: scv-dashboard updated 1.0.0 -> 2.0.0' <<<"$O" && ok "모드가 올라갔다" || fail "모드 업데이트: $O"
grep -q '^LIVE: scv-dashboard synced 2.0.0$' <<<"$O" && [[ "$(cat "$LD/hooks/register.tsx")" == two ]] && ok "이어서 고정 폴더가 새 버전이 됐다" || fail "업데이트 뒤 맞추기: $O"
grep -q '^NEXT: .*reload-plugins' <<<"$O" && fail "고정 폴더의 모드인데 다시 불러오라고 함: $O" || ok "고정 폴더의 모드는 다시 불러오라고 하지 않는다"

echo "── [T8] 끄기 ──"
O="$(live off scv-dashboard)"; RC=$?
[[ $RC -eq 0 && ! -d "$LD" ]] && ok "고정 폴더를 지운다" || fail "끄기($RC): $O"
[[ "$(cat "$W/cfg/settings.json")" == "$S2" ]] && ok "설정 파일이 켜기 전과 글자까지 같다" || fail "끈 뒤 설정: $(cat "$W/cfg/settings.json")"
O="$(FC_DIR="$W/fc" SCV_CLAUDE_BIN="$W/bin/claude" SCV_LIVE_CONFIG_DIR="$W/cfg" bash "$M" update 2>&1)"
grep -q '^LIVE: ' <<<"$O" && fail "고정 폴더가 없는데 맞추기 줄이 나옴: $O" || ok "고정 폴더가 없으면 업데이트는 지금과 같다(맞추기 줄 없음)"

echo "── [T9] 읽지 못하는 설정 파일은 건드리지 않는다 ──"
echo '{"env": {"A": "1"}}' > "$W/cfg/settings.json"
O="$(live on scv-dashboard)"; RC=$?
[[ $RC -ne 0 && "$(cat "$W/cfg/settings.json")" == '{"env": {"A": "1"}}' ]] && ok "실패로 끝나고 설정 파일은 그대로다" || fail "읽지 못하는 꼴($RC): $O"
grep -q "$DK" <<<"$O" && ok "손으로 더할 두 줄을 알려 준다" || fail "손으로 더할 줄을 알리지 않음: $O"

echo
echo "═══ $PASS 통과 · $FAIL 실패 ═══"
[[ $FAIL -eq 0 ]]
