#!/usr/bin/env bash
# test-help-rewrite-only.sh — 도움말은 모델별 재작성만(계획 20261130-wookiya1364-help-rewrite-only · TESTS.md T15 ~ T19 · T21 · T22).
#
# 사람의 턴에 모델이 하는 준비는 재작성 등록 하나다. 이 시험이 잠그는 것:
#   T15 수화되지 않은 프로젝트의 진단에는 첫 설치를 가리키는 줄이 정확히 한 줄이고, 매 턴 진단이 길어지지 않는다
#   T16 도움말 본문은 2,000바이트 이하이고 갈래 글 파일이 없다(재작성 규칙 글은 남는다). 도움말 스크립트는 대화 머리를 내지 않는다
#   T17 도움말을 부르지 않아도 읽기 · 셸 · 등록 뒤 파일 쓰기가 통과한다. 등록하지 않은 턴의 파일 쓰기는 그대로 거절된다
#   T18 등록 없는 종료는 그대로 막힌다(막는 글이 순수 함수의 글 그대로이고 '도움말 먼저' 줄이 없다)
#   T19 없어진 설정이 남은 프로젝트는 오류 없이 돌고, 알림 한 줄이 한 번만 나오고, 설정 파일은 바뀌지 않는다
#   T21 가벼운 턴의 안내 글은 그대로다
#   T22 파일을 바꾼 턴의 계획 기록 검사는 그대로 막는다
#   남긴 것: 턴 수 · 진단 해시(변동 없음 한 줄) · 맥락 지문과 가이드 읽음 기록(도움말 없이도 한 번만 읽게)
set -uo pipefail
export SCV_STOP_MODE=block   # 막는 글을 본다(기본 notice 는 test-stop-notice.sh)
CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GUARD="$CORE/template/hooks/guard.sh"; PROMPT_HOOK="$CORE/template/hooks/on-user-prompt.sh"
STOP_HOOK="$CORE/template/hooks/on-stop.sh"; START_HOOK="$CORE/template/hooks/on-session-start.sh"
MP="$CORE/scripts/model-prompting.sh"; HS="$CORE/scripts/help-state.sh"; HELP_SH="$CORE/scripts/help.sh"
FIX="$CORE/tests/fixtures/model-prompting"
pass=0; fail=0
ok() { echo "ok $1"; pass=$((pass + 1)); }
bad() { echo "✖ $1" >&2; fail=$((fail + 1)); }
command -v jq >/dev/null 2>&1 || { echo "test-help-rewrite-only: jq 없음 — 건너뜀"; exit 0; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-hro.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT
cp -R "$FIX/guides" "$WORK/guides"
{ cat "$FIX/profile.env"; printf 'SCV_PROMPTING_GUIDES=%s\nSCV_AUTO_PROMPT_TAGS=machine-event\n' "$WORK/guides"; } > "$WORK/profile.env"
export SCV_HOST_PROFILE="$WORK/profile.env" SCV_GUARD_STATE="$WORK/guard-state"
unset SCV_LIGHT_TURN SCV_ASK_MODE 2>/dev/null || true

DEFAULT_SETTINGS='{"SCV_LANG":"korean","SCV_GEAR_DETECT":"off"}'
new_repo() {  # <이름> [설정 json] → 저장소(수화하지 않은 프로젝트: scv/ 만 있다)
  local d="$WORK/$1"; mkdir -p "$d/scv/journal" "$d/scv/archive"
  printf '%s\n' "${2:-$DEFAULT_SETTINGS}" > "$d/scv/scv_settings.json"; printf '%s' "$d"
}
turn() {  # <저장소> <프롬프트> [세션] → 매 턴 훅 출력
  (cd "$1" && jq -cn --arg p "$2" --arg s "${3:-s1}" '{prompt:$p,session_id:$s}' \
     | CLAUDE_PLUGIN_ROOT="$CORE" bash "$PROMPT_HOOK" 2>"$WORK/hook.err")
}
gate() {  # <저장소> <모드> <훅 입력 json 조각> → 가드 stdout
  (cd "$1" && jq -cn --arg c "$1" --argjson x "$3" '{session_id:"s1",cwd:$c} + $x' \
     | SCV_GUARD_MODE="$2" SCV_GUARD_SCRIPTS="$CORE/scripts" SCV_HELP_FIRST_ALLOW="${ALLOW:-}" bash "$GUARD" 2>/dev/null)
}
mp() { local d="$1"; shift; (cd "$d" && bash "$MP" "$@" 2>/dev/null); }
register() {  # <저장소> [모델] → 등록 출력
  printf 'scope | - | src/app.js 의 로그인 검사\nrewrite | - | 로그인 버그를 로그인 시험이 통과할 때까지 고친다.\nnot_asked | - | 없음\nverify | - | 로그인 시험 한 번 · 30초\n' \
    | mp "$1" register --model "${2:-vendor-model-a}" --session s1
}
stop() {  # <저장소> <끝 답> → 종료 훅 stdout (종료 훅은 대화 기록 파일이 있어야 돈다 — 이 턴의 답 한 줄을 적어 넘긴다)
  local tr="$WORK/tr-${1##*/}.jsonl"
  jq -cn --arg m "$2" '{type:"assistant",message:{content:[{type:"text",text:$m}]}}' > "$tr"
  (cd "$1" && jq -cn --arg m "$2" --arg t "$tr" '{session_id:"s1",transcript_path:$t,last_assistant_message:$m,stop_hook_active:false}' \
     | CLAUDE_PLUGIN_ROOT="$CORE" bash "$STOP_HOOK" 2>/dev/null)
}
denied() { [[ "$1" == *'"permissionDecision":"deny"'* ]]; }
diag_of() { awk '/^\[SCV preflight\]/{f=1} f' <<<"$1"; }   # 매 턴 글에서 표시줄부터 끝까지(진단)
READ='{"tool_name":"Read","tool_input":{"file_path":"a.txt"}}'
BASH_LS='{"tool_name":"Bash","tool_input":{"command":"ls"}}'
INSTALL_RE=':install([^-]|$)'   # 명령 이름 머리는 호스트마다 다르다 — 머리 뒤의 글만 본다

# ---------- T15 — 수화되지 않은 프로젝트의 안내는 한 줄 ----------
R="$(new_repo t15)"; O="$(turn "$R" "로그인 버그를 고쳐 줘")"; D="$(diag_of "$O")"
n_inst="$(grep -cE "$INSTALL_RE" <<<"$D")"
# 권장 행동 제목 아래의 내용 줄 수 — 바꾸기 전에도 한 줄이었다(진단 다듬기가 첫 내용 줄만 남긴다).
n_reco="$(awk '/Recommended next action/{f=1; next} f && !/^[[:space:]]*[─-]+[[:space:]]*$/ && NF' <<<"$D" | grep -c .)"
if [[ "$n_inst" == 1 && "$n_reco" == 1 ]] && grep -q 'hydrate not done' <<<"$D" && ! grep -q 'hydrate.sh' <<<"$D"; then
  ok "T15 매 턴 진단: 첫 설치를 가리키는 줄 1줄 · 권장 행동 내용 1줄(전과 같은 줄 수) · 수화 명령 줄 없음"
else bad "T15 설치 줄=$n_inst 권장 내용 줄=$n_reco: $(tail -4 <<<"$D")"; fi
H="$(cd "$R" && bash "$HELP_SH" 2>/dev/null)"
reco="$(awk '/Recommended next action/{f=1; next} f && /Learn more/{exit} f && !/^[[:space:]]*[─-]+[[:space:]]*$/ && NF' <<<"$H")"
if [[ "$(grep -c . <<<"$reco")" == 1 && "$(grep -cE "$INSTALL_RE" <<<"$reco")" == 1 ]] && ! grep -q 'hydrate.sh" init' <<<"$H"; then
  ok "T15 직접 부른 도움말 스크립트도 권장 행동이 한 줄(전: 안내 6줄 + 빈 줄 3줄)"
else bad "T15 직접: $reco"; fi
# shellcheck source=/dev/null
source "$CORE/scripts/lib/install.sh"
[[ "$(scv_first_run_line 0)" == *":install once"* && -z "$(scv_first_run_line 1)" && "$(scv_first_run_line 0 | grep -c .)" == 1 ]] \
  && ok "T15 순수 함수: 수화 안 됨 → 한 줄 · 수화됨 → 빈 값" || bad "T15 scv_first_run_line"

# ---------- T16 — 도움말 본문은 재작성만 ----------
HELP_MD="$CORE/protocols/help.md"; n="$(wc -c < "$HELP_MD" | tr -d ' ')"
# 원본은 2,000바이트. 호스트에 맞게 펼친 사본(인자 자리표시가 호스트의 글로 바뀐 것)은 그 글만큼 길어 2,600 으로 본다.
PH='{{SCV_HOST_'; PH+='ARGUMENT_CONTEXT}}'   # 자리표시 글을 둘로 나눠 적는다 — 펼친 사본에서 이 줄까지 바뀌지 않게
cap=2000; grep -qF "$PH" "$HELP_MD" || cap=2600
(( n <= cap )) && ok "T16 도움말 본문 ${n}B ≤ ${cap}B" || bad "T16 도움말 본문 ${n}B > ${cap}B"
left=""; for f in full hydrate archive-search promote-handoff legacy-migration language-setup; do [[ -e "$CORE/protocols/help/$f.md" ]] && left+=" $f"; done
others="$(find "$CORE/protocols/help" -type f ! -name 'prompt-refine.md' 2>/dev/null | wc -l | tr -d ' ')"
[[ -z "$left" && "$others" == 0 && -f "$CORE/protocols/help/prompt-refine.md" ]] \
  && ok "T16 갈래 글 파일 0개 · 재작성 규칙 글은 남음" || bad "T16 남은 갈래 글:$left (그 밖 $others 개)"
grep -qF 'protocols/help/prompt-refine.md' "$HELP_MD" && grep -qF -- '--with-context --model' "$HELP_MD" && grep -qF 'contracts/recording.md' "$HELP_MD" \
  && ok "T16 본문이 재작성 규칙 글 · 스크립트 · 기록 계약을 가리킨다" || bad "T16 본문에 가리키는 줄이 없다"
gone=""; for w in 'Mode A' 'Mode B' 'PROTOCOL:' 'ARG_CONTEXT' 'UNFINISHED_CONVERSATIONS' 'help-state.sh' 'full.md' 'hydrate.sh' 'language-setup' 'archive-search' 'promote-handoff' 'legacy-migration' 'settings-set.sh'; do
  grep -qF -- "$w" "$HELP_MD" && gone+=" [$w]"
done
[[ -z "$gone" ]] && ok "T16 본문에 갈래 · 한 번만 읽기 · 찾기 · 수화 · 언어 고르기 글이 없다" || bad "T16 본문에 남은 말:$gone"
# 없어진 글을 가리키는 곳이 남지 않았다 — 규약 · 계약 · 스크립트 · 훅(시험 폴더 밖).
stale="$(grep -rlE 'protocols/help/(full|hydrate|archive-search|promote-handoff|legacy-migration|language-setup)\.md|help/full\.md' \
  "$CORE/protocols" "$CORE/contracts" "$CORE/scripts" "$CORE/template" 2>/dev/null | tr '\n' ' ')"
[[ -z "$stale" ]] && ok "T16 없어진 갈래 글을 가리키는 파일 없음" || bad "T16 아직 가리킨다: $stale"
R="$(new_repo t16)"; H="$(cd "$R" && bash "$HELP_SH" 2>/dev/null)"
C="$(cd "$R" && bash "$HELP_SH" --with-context --model vendor-model-a 2>/dev/null)"
A="$(cd "$R" && bash "$HELP_SH" '$(touch SHOULD_NOT_EXIST); 환불 버튼' 2>/dev/null)"
hdr=""; for w in 'ARG_CONTEXT' 'ARG_CONVERSATION' 'UNFINISHED_CONVERSATIONS' 'LEGACY_CONVERSATIONS' 'PROTOCOL:' 'ARCHIVE_INDEX'; do
  grep -qF "$w" <<<"$H$C$A" && hdr+=" $w"
done
[[ -z "$hdr" && ! -e "$R/SHOULD_NOT_EXIST" ]] && ok "T16 도움말 스크립트가 대화 머리 · 보관 목록을 내지 않는다(인자 글은 읽지도 돌리지도 않는다)" || bad "T16 남은 머리:$hdr"
grep -q '^GUIDE: load' <<<"$C" && grep -q '^GUIDE_FILE: ' <<<"$C" && ! grep -q 'Current project diagnosis' <<<"$C" && [[ "$A" == "GUIDE: none" ]] \
  && ok "T16 요청이 실린 호출은 가이드 줄만 낸다(모델 id 없으면 none)" || bad "T16 --with-context: $(head -3 <<<"$C") / [$A]"
grep -q '^SCV — Standard' <<<"$H" && grep -qE '^  [^ ]*:install +First-time setup' <<<"$H" && grep -qE '지금 일의 상태 : [^ ]*:status' <<<"$H" \
  && grep -q 'Current project diagnosis' <<<"$H" && [[ "$(grep -cE '^  [^ ]+:[a-z-]+ ' <<<"$H")" -ge 20 ]] \
  && ok "T16 요청 없는 호출: 짧은 안내(소개 · 액션 목록 · 첫 설치 줄 · 갈 곳) + 진단" || bad "T16 안내: $(head -8 <<<"$H")"
# shellcheck source=/dev/null
source "$CORE/scripts/lib/help.sh"
ov="$(scv_help_overview english '  action:x  X')"
[[ "$(sed -n 1p <<<"$ov")" == "SCV — Standard · Cowork · Verify" && "$(grep -c . <<<"$(sed -n '2,3p' <<<"$ov")")" == 2 && "$ov" == *$'\nActions\n  action:x  X\n'* \
   && "$ov" == *"First-time setup  : /scv:install"* && "$ov" == *"State of the work : /scv:status" ]] \
  && ok "T16 순수 함수 scv_help_overview: 소개 두 줄 · 받은 목록 · 갈 곳 두 줄" || bad "T16 scv_help_overview: $ov"

# ---------- T17 — 도움말을 부르지 않아도 일할 수 있다 ----------
R="$(new_repo t17)"; mkdir -p "$R/src"; O="$(turn "$R" "로그인 버그를 고쳐 줘")"
ALLOW=""; o1="$(gate "$R" gate-any "$READ")"; o2="$(gate "$R" gate-any "$BASH_LS")"
ALLOW="OnlyThisTool"; o3="$(gate "$R" gate-any "$READ")"; ALLOW=""
[[ -z "$o1$o2$o3" ]] && ok "T17 도움말 전 읽기 · 셸 통과('도움말 먼저' 거절 0번 — 옛 통과 목록 값은 무시)" || bad "T17 gate-any [$o1] [$o2] [$o3]"
W="$(jq -cn --arg f "$R/src/app.js" '{tool_name:"Write",tool_input:{file_path:$f,content:"x"}}')"
w0="$(gate "$R" gate-write "$W")"
# shellcheck source=/dev/null
source "$CORE/scripts/lib/model-prompting.sh"
tok="$(head -n 1 "$R/scv/journal/.help-turns/s1/.help-turn" 2>/dev/null)"
want="$(scv_mp_gate_reason unregistered "$tok" "$MP" "" s1 "")"
denied "$w0" && [[ "$(jq -r '.hookSpecificOutput.permissionDecisionReason // .reason // empty' <<<"$w0" 2>/dev/null)" == "$want" || "$w0" == *"아직 다시 써 등록하지 않아 파일 쓰기를 거절한다"* ]] \
  && ok "T17 등록하지 않은 턴의 파일 쓰기는 그대로 거절(등록 명령이 든 같은 글)" || bad "T17 등록 전 쓰기: [$w0]"
REGCMD="$(jq -cn --arg c "bash \"$MP\" register --model vendor-model-a --session s1" '{tool_name:"Bash",tool_input:{command:$c}}')"
b1="$(gate "$R" gate-any "$REGCMD")"; b2="$(gate "$R" gate-bash "$REGCMD")"; reg="$(register "$R")"
w1="$(gate "$R" gate-write "$W")"
[[ -z "$b1$b2$w1" ]] && grep -q '^REGISTERED: ' <<<"$reg" \
  && ok "T17 등록 명령 하나 뒤 파일 쓰기 통과(등록이 쓰기 영수증도 남긴다 — 도움말 호출 0번)" || bad "T17 등록 뒤: any=[$b1] bash=[$b2] write=[$w1] reg=[$(head -1 <<<"$reg")]"
! grep -qE '이 턴의 첫 행동|help 액션을 지금 호출|help 를 부른 뒤' <<<"$O" && grep -qF '[SCV 프롬프트] 이 턴 메시지(짧아도)를 이 모델의 프롬프팅 가이드대로 다시 써 등록한 뒤 일하라' <<<"$O" \
  && grep -qF 'register --model' <<<"$O" && grep -qF '다시 쓴 요청**: …' <<<"$O" \
  && ok "T17 매 턴 글: '도움말 먼저' 블록이 없고 다시 쓰기 지시가 혼자 선다(등록 명령 · 맨 위 인용)" || bad "T17 매 턴 글: $(grep -n 'SCV 프롬프트\|첫 행동' <<<"$O" | head -3)"
[[ ! -e "$R/scv/journal/.help-turns/s1/.help-called" ]] && [[ -z "$(mp "$R" help-gate --session s1)" && -z "$(mp "$R" helped --session s1)" ]] \
  && ok "T17 '도움말 부름' 표시와 그 명령이 없다" || bad "T17 옛 표시 · 명령이 남아 있다"

# ---------- T18 — 등록 없는 종료는 그대로 막힌다 ----------
R="$(new_repo t18)"; turn "$R" "로그인 버그를 고쳐 줘" >/dev/null
S="$(stop "$R" $'**결과**\n\n- 고쳤음')"
tok="$(head -n 1 "$R/scv/journal/.help-turns/s1/.help-turn" 2>/dev/null)"
want="[SCV 프롬프트] $(scv_mp_stop_reason 0 "" "" "$tok" "$MP" "" s1)"
got="$(jq -r '.reason // empty' <<<"$S" 2>/dev/null)"
if [[ "$S" == *'"decision":"block"'* && "$(head -n 1 <<<"$got")" == "$want" ]] && ! grep -qE 'help 먼저|help 를 부르지' <<<"$got"; then
  ok "T18 등록 없는 종료: 막는 글의 첫 줄이 등록 안내 그대로 · '도움말 먼저' 줄 없음"
else bad "T18 종료: [$(head -n 2 <<<"$got")] ≠ [$want]"; fi
R="$(new_repo t18b)"; turn "$R" "로그인 버그를 고쳐 줘" >/dev/null; register "$R" >/dev/null
S="$(stop "$R" $'> **다시 쓴 요청**: 로그인 버그를 로그인 시험이 통과할 때까지 고친다.\n\n**결과**\n\n- 고쳤음\n\n확인 범위: 없음 — 파일을 바꾸지 않았음')"
[[ "$S" != *"SCV 프롬프트"* && "$S" != *"help"* ]] && ok "T18 등록하고 맨 위에 인용한 턴은 등록 · 도움말 이유로 막히지 않는다" || bad "T18 등록한 턴: [$S]"

# ---------- T19 — 옛 설정을 가진 프로젝트 ----------
OLD='{
  "_doc": {
    "SCV_FORCE_HELP": "옛 설명",
    "SCV_PLAIN_LANGUAGE": "설명"
  },
  "SCV_LANG": "korean",
  "SCV_GEAR_DETECT": "off",
  "SCV_FORCE_HELP": "off",
  "SCV_HELP_LOAD_ONCE": "off",
  "SCV_HELP_RELOAD_EVERY": "3",
  "SCV_HELP_ECHO": "on"
}'
R="$(new_repo t19 "$OLD")"; before="$(cksum < "$R/scv/scv_settings.json")"
O1="$(turn "$R" "로그인 버그를 고쳐 줘")"; rc1=$?; e1="$(cat "$WORK/hook.err" 2>/dev/null)"
O2="$(turn "$R" "이어서 시험도 고쳐 줘")"; rc2=$?; e2="$(cat "$WORK/hook.err" 2>/dev/null)"
n1="$(grep -c '^\[SCV 설정\] 쓰이지 않는 설정' <<<"$O1")"; n2="$(grep -c '쓰이지 않는 설정' <<<"$O2")"
line="$(grep '^\[SCV 설정\]' <<<"$O1")"
if [[ $rc1 == 0 && $rc2 == 0 && -z "$e1$e2" && "$n1" == 1 && "$n2" == 0 && "$before" == "$(cksum < "$R/scv/scv_settings.json")" ]] \
   && [[ "$line" == *"SCV_FORCE_HELP · SCV_HELP_LOAD_ONCE · SCV_HELP_RELOAD_EVERY · SCV_HELP_ECHO"* ]]; then
  ok "T19 옛 설정 넷: 오류 없음 · 알림 한 줄이 첫 턴에만 · 이름 넷 · 설정 파일 그대로"
else bad "T19 rc=$rc1/$rc2 err=[$e1$e2] 첫=$n1 둘째=$n2 줄=[$line]"; fi
grep -q 'Current project diagnosis' <<<"$O1" && grep -q '진단 변동 없음' <<<"$O2" \
  && ok "T19 옛 값(강제 끔 · 한 번만 읽기 끔 · 주기 3)이 있어도 진단은 실리고 둘째 턴은 한 줄" || bad "T19 진단: $(diag_of "$O2" | head -2)"
R2="$(new_repo t19b)"; O="$(turn "$R2" "로그인 버그를 고쳐 줘")"
! grep -q '쓰이지 않는 설정' <<<"$O" && [[ ! -e "$R2/scv/journal/.settings-retired" ]] && ok "T19 옛 설정이 없는 프로젝트는 알림도 표시도 없다" || bad "T19 깨끗한 프로젝트에 알림"
# shellcheck source=/dev/null
source "$CORE/scripts/lib/settings.sh"
[[ "$(scv_settings_retired "$OLD")" == "SCV_FORCE_HELP SCV_HELP_LOAD_ONCE SCV_HELP_RELOAD_EVERY SCV_HELP_ECHO" \
   && -z "$(scv_settings_retired '{"SCV_LANG":"korean"}')" \
   && -z "$(scv_settings_retired $'{\n  "_doc": {\n    "SCV_HELP_ECHO": "설명"\n  },\n  "SCV_LANG": "korean"\n}')" \
   && "$(scv_settings_retired '{"SCV_HELP_ECHO": "on"}')" == "SCV_HELP_ECHO" && -z "$(scv_settings_retired_line "")" ]] \
  && ok "T19 순수 함수 scv_settings_retired: 최상위 키만 · 설명 묶음 안의 이름은 세지 않음" || bad "T19 scv_settings_retired: [$(scv_settings_retired "$OLD")]"
ex="$CORE/template/scv/scv_settings.example.json"
[[ -z "$(scv_settings_retired "$(cat "$ex")")" ]] && ! grep -qE 'SCV_FORCE_HELP|SCV_HELP_LOAD_ONCE|SCV_HELP_RELOAD_EVERY|SCV_HELP_ECHO' "$ex" \
  && ok "T19 새 프로젝트의 기본 설정에는 없어진 설정이 없다(새 프로젝트에 알림이 뜨지 않게)" || bad "T19 예시 설정에 없어진 설정이 남아 있다"

# ---------- T21 — 가벼운 턴은 그대로 ----------
R="$(new_repo t21)"; O="$(turn "$R" "지금 어디까지 했어?")"
# shellcheck source=/dev/null
source "$CORE/scripts/lib/light-turn.sh"
want="$(scv_light_turn_line korean)"
if [[ -n "$want" ]] && grep -qxF -- "$want" <<<"$O" && ! grep -qE 'SCV 프롬프트|Current project diagnosis|SCV preflight' <<<"$O" \
   && [[ -e "$R/scv/journal/.help-turns/s1/.light-turn" && -s "$R/scv/journal/.help-turns/s1/.help-turn" ]]; then
  ok "T21 가벼운 턴: 안내 글이 순수 함수의 글 그대로 · 다시 쓰기 지시와 진단은 싣지 않음 · 턴 표는 쓴다"
else bad "T21 가벼운 턴: $(tail -3 <<<"$O")"; fi
# (안내 글자 자체는 lib/light-turn.sh 의 순수 함수가 정한다 — 이 계획은 그 파일을 바꾸지 않았고, 글자는 test-one-shot-loop.sh 가 잠근다.)
S="$(stop "$R" "셋째 단계까지 했음.")"
[[ "$S" != *'"decision":"block"'* ]] && ok "T21 가벼운 턴은 등록 · 도움말 없이 끝난다" || bad "T21 가벼운 턴이 막혔다: $S"

# ---------- T22 — 파일을 바꾼 턴의 계획 기록 검사는 그대로 ----------
if command -v git >/dev/null 2>&1; then
  R="$WORK/t22"; mkdir -p "$R/scv/journal" "$R/scv/archive" "$R/src"
  ( cd "$R" && git init -q . && git config user.email t@t && git config user.name t \
    && printf '%s\n' "$DEFAULT_SETTINGS" > scv/scv_settings.json && printf 'scv/journal/\n' > .gitignore \
    && printf 'a\n' > src/a.ts && git add -A && git commit -qm init ) >/dev/null 2>&1
  turn "$R" "src/a.ts 의 값을 고쳐 줘" >/dev/null; register "$R" >/dev/null
  W="$(jq -cn --arg f "$R/src/a.ts" '{tool_name:"Edit",tool_input:{file_path:$f,old_string:"a",new_string:"b"}}')"
  gate "$R" gate-bash "$(jq -cn --arg c "bash \"$MP\" register --model vendor-model-a" '{tool_name:"Bash",tool_input:{command:$c}}')" >/dev/null
  g="$(gate "$R" gate-write "$W")"; printf 'b\n' > "$R/src/a.ts"
  S="$(stop "$R" $'> **다시 쓴 요청**: 로그인 버그를 로그인 시험이 통과할 때까지 고친다.\n\n**결과**\n\n- 고쳤음')"
  # shellcheck source=/dev/null
  source "$CORE/scripts/lib/turn-check.sh"
  want="$(scv_tc_block_msg no-plan "" 1 "$CORE/scripts/plan-link.sh" | head -n 1)"
  got="$(jq -r '.reason // empty' <<<"$S" 2>/dev/null | head -n 1)"
  if [[ -z "$g" && "$S" == *'"decision":"block"'* && "$got" == "$want" && "$got" == "[SCV 계획 기록] 이번 턴에 파일 1개가 바뀌었는데 진행 중 계획이 없다"* ]]; then
    ok "T22 진행 중 계획이 없는 프로젝트에서 코드 파일을 바꾼 턴: '계획 기록' 차단 글이 그대로"
  else bad "T22 쓰기=[$g] 종료=[$(head -c 200 <<<"$got")] 기대=[$(head -c 80 <<<"$want")]"; fi
else
  echo "skip T22 (git 없음)"
fi

# ---------- 매 턴 글 크기 — 이어지는 턴은 4,000바이트 이하 · 선택지 안내 줄은 400바이트 이하 ----------
# 0.109.0 까지는 "훅의 글 + 도움말 본문 + 도움말 스크립트 출력 ≤ 12,000B" 로 쟀다(본문 5.5 KB · 스크립트 0.2 KB 를 빼면 훅의 몫은 약 6 KB).
# 도움말이 매 턴 읽히지 않으니 훅의 글만 잰다. 절대 경로는 빼고 잰다(CI 러너의 긴 경로에 흔들리지 않게).
strip_paths() { sed -E 's#/[^[:space:])"]+##g'; }
R="$(new_repo size)"; turn "$R" "로그인 버그를 고쳐 줘" >/dev/null
n2="$(turn "$R" "이어서 시험도 고쳐 줘" | strip_paths | wc -c | tr -d ' ')"
(( n2 <= 4000 )) && ok "매 턴 글: 이어지는 턴 ${n2}B ≤ 4000B (경로 제외)" || bad "매 턴 글: 이어지는 턴 ${n2}B > 4000B"
# 선택지 안내 줄(호스트에 선택 창 도구가 있을 때 규칙 전문과 함께 실린다) — 기본 묻기 방식(처음과 끝만)의 줄을 순수 함수로 잰다.
# (옛 검사는 이어지는 턴의 훅 출력 차이로 쟀는데, 그 줄은 규칙이 한 줄인 턴에는 실리지 않아 늘 0 이었다.)
cl="$( source "$CORE/scripts/lib/choices.sh" 2>/dev/null && scv_choice_line PickFromOptions ends | wc -c | tr -d ' ' )"
[[ "$cl" =~ ^[0-9]+$ ]] && (( cl > 0 && cl <= 400 )) && ok "매 턴 글: 선택지 안내 줄 ${cl}B ≤ 400B" || bad "매 턴 글: 선택지 안내 줄 ${cl}B (0 초과 400 이하여야 한다)"

# ---------- 남긴 것 — 턴 수 · 진단 해시 · 맥락 지문과 가이드 읽음 기록 ----------
# shellcheck source=/dev/null
source "$CORE/scripts/lib/help-state.sh"
US=$'\x1f'
st="$(scv_hstate_parse '{"session":"A","protocol":1,"turn":4,"diag":"ab12","diag_at":"09:30","nonce":"deadbeef"}')"
[[ "$st" == "A${US}4${US}ab12${US}09:30${US}deadbeef" && "$(scv_hstate_render "$st")" == '{"session":"A","turn":4,"diag":"ab12","diag_at":"09:30","nonce":"deadbeef"}' ]] \
  && ok "표식: 옛 표식(protocol 칸 있음)을 오류 없이 읽고, 새 표식에는 그 칸이 없다" || bad "표식 파싱 · 렌더: [$st]"
a="$(scv_hstate_advance "$st" A prompt)"; b="$(scv_hstate_advance "$st" B prompt)"; c="$(scv_hstate_advance "$st" A reset)"
[[ "$a" == "A${US}5${US}ab12${US}09:30${US}deadbeef" && "$b" == "B${US}1${US}${US}${US}" && "$c" == "A${US}4${US}ab12${US}09:30${US}" ]] \
  && ok "표식: 같은 세션은 턴 + 1 · 다른 세션은 턴 1 과 빈 진단 · 지문 · 초기화는 지문만 비움" || bad "표식 전이: [$a] [$b] [$c]"
[[ "$(scv_hstate_nonce "$(scv_hstate_with_nonce "$c" cafe0000)")" == cafe0000 && "$(scv_hstate_nonce "$(scv_hstate_with_nonce "$st" cafe0000)")" == deadbeef ]] \
  && ok "표식: 지문은 없을 때만 새로 끼운다" || bad "표식 지문 끼우기"
R="$(new_repo keep)"; O1="$(turn "$R" "로그인 버그를 고쳐 줘")"; O2="$(turn "$R" "이어서 시험도 고쳐 줘")"
t2="$(sed -n 's/.*"turn":\([0-9]*\).*/\1/p' "$R/scv/journal/.help-state")"
grep -q 'Current project diagnosis' <<<"$O1" && grep -q '진단 변동 없음' <<<"$O2" && ! grep -q 'Current project diagnosis' <<<"$O2" && [[ "$t2" == 2 ]] \
  && ! grep -q '"protocol"' "$R/scv/journal/.help-state" \
  && ok "남긴 것: 첫 턴 전체 진단 · 둘째 턴 '진단 변동 없음' 한 줄 · 턴 수 2 · 표식에 protocol 칸 없음" || bad "진단 · 턴 수: turn=$t2 $(diag_of "$O2" | head -1)"
O3="$(turn "$R" "새 세션의 요청" s2)"; grep -q 'Current project diagnosis' <<<"$O3" && ok "남긴 것: 세션이 바뀌면 진단이 다시 전체" || bad "새 세션 진단"
[[ "$(cd "$R" && bash "$HS" mark 2>&1 >/dev/null | grep -c 'usage')" == 1 ]] && ok "없앤 것: 규약 읽음 표시 명령(mark)은 없다" || bad "help-state.sh mark 가 아직 있다"
# 가이드 읽음 — 도움말 없이: 등록이 읽어야 할 원문을 알리고, 읽음 표시가 맥락 지문을 만들고, 그 뒤로는 다시 알리지 않는다.
R="$(new_repo guide)"; O1="$(turn "$R" "로그인 버그를 고쳐 줘")"; r1="$(register "$R")"
last="$(head -n 1 "$R/scv/journal/.help-guide-last" 2>/dev/null)"
if grep -q '^REGISTERED: ' <<<"$r1" && grep -q '^GUIDE: load' <<<"$r1" && grep -q "^GUIDE_FILE: $WORK/guides/model-a.md" <<<"$r1" && grep -q '^GUIDE_MARK_CMD: ' <<<"$r1" && [[ "$last" == vendor-model-a ]]; then
  ok "가이드: 첫 등록이 읽을 원문과 읽음 표시 명령을 알리고, 본 모델을 적어 둔다(도움말 호출 없음)"
else bad "가이드 첫 등록: $(grep -c . <<<"$r1")줄 last=[$last] $(grep '^GUIDE' <<<"$r1" | head -2)"; fi
m="$(mp "$R" mark --model vendor-model-a)"; n1="$(scv_hstate_nonce "$(scv_hstate_parse "$(head -n 1 "$R/scv/journal/.help-state")")")"
r2="$(register "$R")"; O2="$(turn "$R" "이어서 시험도 고쳐 줘")"; r3="$(register "$R")"
if [[ "$m" == "GUIDE_MARK: model-a" && "$n1" =~ ^[0-9a-f]{8}$ && "$(head -n 1 "$R/scv/journal/.help-guide")" == "$n1${US}vendor-model-a" ]] \
   && ! grep -q '^GUIDE' <<<"$r2$r3" && ! grep -q '아직 이 모델의 프롬프팅 가이드 원문을 읽지 않았다' <<<"$O2"; then
  ok "가이드: 읽음 표시가 맥락 지문을 만들고, 같은 맥락의 다음 등록 · 다음 턴은 다시 읽으라고 하지 않는다"
else bad "가이드 읽음 뒤: mark=[$m] 지문=[$n1] 등록=[$(grep '^GUIDE' <<<"$r2$r3" | head -1)]"; fi
( cd "$R" && jq -cn '{source:"compact",session_id:"s1"}' | CLAUDE_PLUGIN_ROOT="$CORE" bash "$START_HOOK" >/dev/null 2>&1 )
n2="$(scv_hstate_nonce "$(scv_hstate_parse "$(head -n 1 "$R/scv/journal/.help-state")")")"
O3="$(turn "$R" "요약 뒤의 요청")"
if [[ -z "$n2" && ! -e "$R/scv/journal/.help-guide" ]] && grep -q '아직 이 모델의 프롬프팅 가이드 원문을 읽지 않았다' <<<"$O3" && grep -q "GUIDE_FILE: $WORK/guides/model-a.md" <<<"$O3"; then
  ok "가이드: 요약 · 비움 · 재개 뒤에는 지문과 읽음 기록이 지워지고, 다음 턴의 매 턴 글이 원문 경로를 다시 싣는다"
else bad "가이드 초기화 뒤: 지문=[$n2] $(grep -c 'GUIDE_FILE' <<<"$O3")"; fi
r4="$(printf 'scope | - | 변경 없음 — 설명만\nrewrite | - | 무엇이 바뀌었는지 설명한다.\n' | mp "$R" register --model vendor-model-b --session s1)"
[[ "$(head -n 1 "$R/scv/journal/.help-guide-last")" == vendor-model-b ]] && grep -q "^GUIDE_FILE: $WORK/guides/model-b.md" <<<"$r4" \
  && ok "가이드: 모델이 바뀌면 등록이 그 모델의 원문을 알리고 본 모델을 고쳐 적는다" || bad "가이드 모델 바뀜: $(grep '^GUIDE' <<<"$r4" | head -2)"

echo "── test-help-rewrite-only: $pass passed, $fail failed ──"
[[ $fail -eq 0 ]]
