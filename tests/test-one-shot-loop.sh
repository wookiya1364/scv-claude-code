#!/usr/bin/env bash
# test-one-shot-loop.sh — 요구사항과 검증만 사람이 (계획 20261129-wookiya1364-one-shot-loop · TESTS.md T1 ~ T12).
#
# 묻기 방식의 기본과 자리별 판정, 훅이 시키는 질문, 일하는 중의 질문은 막지 않음, 작은 일의 한 줄 기록과 한도, 가벼운 턴,
# 등록 글의 두 줄, 안 쓰게 된 코드 찾기, 보관 앞의 문, 규약 글을 본다. 픽스처는 중립 도구 이름(PickTool)만 쓴다.
set -uo pipefail

CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROMPT_HOOK="$CORE/template/hooks/on-user-prompt.sh"; GUARD="$CORE/template/hooks/guard.sh"
MP="$CORE/scripts/model-prompting.sh"; TC="$CORE/scripts/turn-check.sh"; PL="$CORE/scripts/plan-link.sh"
DC="$CORE/scripts/dead-code.sh"; WK="$CORE/scripts/work.sh"; CG="$CORE/scripts/choice-gate.sh"
FIX="$CORE/tests/fixtures/model-prompting"
command -v jq >/dev/null 2>&1 || { echo "jq 없음 — 이 검사는 jq 가 필요하다" >&2; exit 1; }
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
unset SCV_LEAN_LOOP SCV_ASK_MODE SCV_RULES_ONCE SCV_JOURNAL_DIR PROMOTE_DIR ARCHIVE_DIR SCV_TURN_PLAN_CHECK SCV_WORKSPACE_REPOS \
      SCV_SMALL_FILES SCV_SMALL_LINES SCV_LIGHT_TURN SCV_FINISH_GATE SCV_CATALOG_GATE SCV_VERIFY_QUICK_SECONDS 2>/dev/null || true
export SCV_TODAY=2026-11-29
fail=0
ok() { echo "ok $1"; }
bad() { echo "✖ $1" >&2; fail=1; }

cp -R "$FIX/guides" "$WORK/guides"
{ cat "$FIX/profile.env"; printf 'SCV_PROMPTING_GUIDES=%s\nSCV_CHOICE_TOOL=PickTool\n' "$WORK/guides"; } > "$WORK/profile.env"
PROF="$WORK/profile.env"
MODEL="$(awk -F'\t' '!/^#/ && !/^@/ && NF > 1 { print $1; exit }' "$WORK/guides/INDEX.tsv")"; [[ -n "$MODEL" ]] || MODEL="model-a"

mkproj() {  # <이름> [설정 JSON] → git 저장소인 프로젝트 경로
  local p="$WORK/$1"; mkdir -p "$p/scv/journal" "$p/scv/promote" "$p/scv/archive" "$p/src"
  printf '%s\n' "${2:-{\"SCV_LANG\":\"korean\"\}}" | sed 's/\\}/}/' > "$p/scv/scv_settings.json"
  ( cd "$p" && git init -q -b main . && git config user.email t@t && git config user.name t \
      && printf 'a\n' > src/a.txt && git add -A && git commit -qm init ) >/dev/null 2>&1
  echo "$p"
}
hook() {  # <프로젝트> <프롬프트> → 매 턴 훅 출력
  ( cd "$1" && jq -cn --arg p "$2" '{prompt:$p,session_id:"s1"}' \
      | CLAUDE_PLUGIN_ROOT="$CORE" SCV_HOST_PROFILE="$PROF" SCV_GUARD_STATE="$WORK/gs" bash "$PROMPT_HOOK" 2>/dev/null )
}
mp() { local d="$1"; shift; ( cd "$d" && SCV_HOST_PROFILE="$PROF" bash "$MP" "$@" 2>/dev/null ); }
tc() { local d="$1"; shift; ( cd "$d" && SCV_HOST_PROFILE="$PROF" bash "$TC" "$@" ); }
src() { ( source "$CORE/scripts/lib/$1" && shift && "$@" ); }

# ---------- T1 — 묻기 방식의 기본은 '처음 · 끝만' ----------
got="$(for v in "" ends all every " Every " maybe; do printf '%s,' "$(src choices.sh scv_ask_mode "$v")"; done)"
P="$(mkproj t1)"; l0="$(cd "$P" && SCV_HOST_PROFILE="$PROF" bash "$CG" line)"
printf '{"SCV_LANG":"korean","SCV_ASK_MODE":"every"}\n' > "$P/scv/scv_settings.json"; l1="$(cd "$P" && SCV_HOST_PROFILE="$PROF" bash "$CG" line)"
printf '{"SCV_LANG":"korean","SCV_ASK_MODE":"all"}\n' > "$P/scv/scv_settings.json"; l2="$(cd "$P" && SCV_HOST_PROFILE="$PROF" bash "$CG" line)"
if [[ "$got" == "ends,ends,ends,all,all,ends," && "$l0" == "[SCV choices · ends]"* && "$l1" == "[SCV choices] Ask decisions"* && "$l2" == "[SCV choices · ends]"* \
      && "$(src choices.sh scv_ask_mode_value all)" == every && "$(src choices.sh scv_ask_mode_value ends)" == ends ]]; then
  ok "T1 값 없음 · ends · 예전 기본값 all → 처음과 끝만, every 만 결정마다 묻기 · 안내 줄도 같음"
else bad "T1 mode=[$got] 기본=[${l0:0:30}] every=[${l1:0:30}] all=[${l2:0:30}]"; fi
# 바꾸는 명령: 결정마다 묻기는 설정 파일에 every 로 적힌다
printf '{"SCV_LANG":"korean"}\n' > "$P/scv/scv_settings.json"
o1="$(cd "$P" && bash "$CORE/scripts/ask-mode.sh" all)"; v1="$(jq -r '.SCV_ASK_MODE' "$P/scv/scv_settings.json")"
o2="$(cd "$P" && bash "$CORE/scripts/ask-mode.sh")"; v2="$(jq -r '.SCV_ASK_MODE' "$P/scv/scv_settings.json")"
if [[ "$o1" == *"ASK_MODE: ends -> all"* && "$v1" == every && "$o2" == *"ASK_MODE: all -> ends"* && "$v2" == ends ]]; then ok "T1 바꾸는 명령 — all 은 every 로 적히고 뒤집으면 ends"
else bad "T1 명령 [$o1] [$v1] [$o2] [$v2]"; fi

# ---------- T2 — 질문 자리마다의 판정 ----------
got="$(for m in all ends; do for pl in outline verify irreversible mid; do printf '%s,' "$(src choices.sh scv_ask_policy "$m" "$pl")"; done; done)"
if [[ "$got" == "ask,ask,ask,ask,ask,ask,ask,recommend," ]]; then ok "T2 all 은 모두 묻고, ends 는 처음 · 끝 · 되돌릴 수 없음만 묻는다"; else bad "T2 [$got]"; fi

# ---------- T3 · T6 · T12 — 규약 글 ----------
miss=""
need() { grep -qF -- "$2" "$CORE/$1" || miss="$miss [$1: $2]"; }
need protocols/work.md 'Ask at the ends, run in between (0.107.0+)'
need protocols/promote.md 'One round of questions, then no stop (0.107.0+)'
need protocols/codegen.md 'Questions follow the ask mode (0.107.0+)'
need contracts/choices.md 'Ask only at the ends (the default since 0.107.0'
need contracts/choices.md '**one call**, when the work is ready to be checked'
need contracts/choices.md 'A question is never refused'
need contracts/choices.md 'A question from the person gets an answer, not a question'
need contracts/choices.md 'The smallest way is always among the options'
need contracts/guard.md '## The choice tool is never refused'
[[ -z "$miss" ]] && ok "T3 규약 셋의 머리와 계약에 처음 · 끝만 묻는 규칙이 있다" || bad "T3 없음:$miss"
miss=""
need protocols/work.md 'No stop between the plan and the end question'
need protocols/promote.md 'go straight on to `/scv:work`'
need scripts/lib/rules-plan.sh '에 넘긴다(되묻지 않는다)'
need protocols/promote.md 'The outline is always shown before a file is written'
need contracts/choices.md 'The plan is shown before it is built.'
need protocols/work.md 'Smallest check first'
[[ -z "$miss" ]] && ok "T6 계획을 먼저 보여 주고 확인 뒤 멈추지 않고 이어 간다는 글과 싼 검증부터라는 글이 있다" || bad "T6 없음:$miss"
miss=""
need protocols/work.md 'Code this plan made unused is deleted in that step, without asking'
need protocols/work.md 'plan-link.sh exempt --kind small --why "<what was changed>"`. One line goes to this'
need scripts/lib/rules-plan.sh '작은 변경은 한 줄'
need protocols/work.md 'When code changes, its tests change in the same step'
need protocols/work.md 'The dictionary is brought up to date at the end of every step'
need contracts/boundaries.md '묻지 않고 그 단계에서 지운다'
need contracts/boundaries.md '범위 밖 파일'
need template/scv/PROMOTE.md 'A small change is one line'
need template/scv/SCV.md "Ask at the start, don't guess"
[[ -z "$miss" ]] && ok "T12 지우기 · 시험 맞추기 · 사전 맞추기 규칙과 작은 길이 글에 있고, 범위 밖 규칙은 남아 있다" || bad "T12 없음:$miss"

# ---------- T4 — 훅이 시키는 질문이 방식을 따른다 ----------
ca="$(src correction-check.sh scv_correction_notice 1 1 3 korean all)"; ce="$(src correction-check.sh scv_correction_notice 1 1 3 korean ends)"
ga="$(src gear.sh scv_gear_notice_line "" $'2\t릴리스 노트 써줘' /c/gear.sh all)"; ge="$(src gear.sh scv_gear_notice_line "" $'2\t릴리스 노트 써줘' /c/gear.sh ends)"
if [[ "$ca" == *"선택 창으로 물어라"* && "$ce" != *"물어라"* && "$ce" == *"묻지 말고 남기고"* && "$ga" == *"를 물어라"* && "$ge" != *"를 물어라"* && "$ge" == *"끝 보고에"* ]] \
   && grep -qF 'scv_ask_mode "${SCV_ASK_MODE:-$(_scv_read SCV_ASK_MODE)}"' "$PROMPT_HOOK" && grep -qF -- '--ask "${SCV_ASK_MODE:-$(_scv_read SCV_ASK_MODE)}"' "$PROMPT_HOOK"; then
  ok "T4 정정 · 기어 안내 — 결정마다 묻기에서는 묻게 하고, 처음과 끝만에서는 묻지 않고 끝 보고에 적게 한다"
else bad "T4 정정all=[${ca:0:40}] 정정ends=[${ce:0:60}] 기어ends=[${ge:0:60}]"; fi

# ---------- T5 — 일하는 중의 질문도 막지 않는다 ----------
# 0.107.0 ~ 0.138.0 은 처음과 끝만 묻는 방식(기본)에서 파일을 바꾼 뒤의 첫 질문을 거절하고 같은 질문을 다시 보내면 통과시켰다 — 사람은
# 막힌 질문과 같은 질문을 두 번 봤다. 이제 그 방식은 매 턴 안내로만 지킨다.
P3="$(mkproj t5c '{"SCV_LANG":"korean","SCV_MODEL_PROMPTING":"off"}')"
printf '값 바꿔 줘' | tc "$P3" start --session s1; tc "$P3" touch --session s1 --kind write src/a.txt; printf 'b\n' >> "$P3/src/a.txt"
gq() { (cd "$P3" && jq -cn --arg c "$P3" '{session_id:"s1",cwd:$c,tool_name:"PickTool",tool_input:{questions:[{question:"어느 쪽?"}]}}' \
        | SCV_GUARD_MODE=gate-any SCV_GUARD_SCRIPTS="$CORE/scripts" SCV_HOST_PROFILE="$PROF" bash "$GUARD" 2>/dev/null); }
g1="$(gq)"; m="$(cat "$P3/scv/journal/.turn-plan/mine" "$P3/scv/journal/.help-turns/s1/.turn-plan/mine" 2>/dev/null)"
if [[ "$g1" != *deny* && "$m" == *src/a.txt* ]]; then ok "T5 처음과 끝만 묻는 방식 · 파일을 바꾼 뒤의 첫 질문 → 막지 않는다"
else bad "T5 가드=[${g1:0:80}] 내 파일=[${m:0:60}]"; fi

# ---------- T7 — 작은 일의 한 줄 기록과 한도 ----------
got="$(for a in "3 40 3 40" "4 10 3 40" "1 41 3 40" "1 x 3 40"; do printf '%s,' "$(src turn-check.sh scv_small_fits $a)"; done)"
small_run() {  # <프로젝트> <바꾸는 일(셸)> → 턴 끝 판정 출력
  local p="$1"; ( cd "$p" && git reset -q --hard HEAD && git clean -qfd -e scv )
  printf '값 바꿔 줘' | tc "$p" start --session s1
  tc "$p" touch --session s1 --kind shell; ( cd "$p" && eval "$2" )
  ( cd "$p" && printf '%s' "bash $PL exempt --kind small --why '값 하나 바꿈'" | SCV_HOST_PROFILE="$PROF" bash "$TC" receipt --session s1; bash "$PL" exempt --kind small --why '값 하나 바꿈' >/dev/null 2>&1 )
  tc "$p" end --session s1
}
P="$(mkproj t7)"
s1="$(small_run "$P" "printf 'b\nc\nd\n' >> src/a.txt")"; log1="$(cat "$P/scv/SMALL_CHANGES.md" 2>/dev/null)"
s2="$(small_run "$P" 'for i in 1 2 3 4 5; do printf "x\n" > src/n$i.txt; done')"
s3="$(small_run "$P" 'for i in $(seq 1 200); do printf "l%s\n" $i; done >> src/a.txt')"
printf '{"SCV_LANG":"korean","SCV_SMALL_LINES":"300"}\n' > "$P/scv/scv_settings.json"; ( cd "$P" && git add scv/scv_settings.json && git commit -qm s ) >/dev/null 2>&1
s4="$(small_run "$P" 'for i in $(seq 1 200); do printf "l%s\n" $i; done >> src/a.txt')"
# 작은 일로 적은 뒤 한도를 넘어 계획에 다시 적은 턴: 안내가 시킨 기록을 하면 풀린다. 예외 줄이 계획 이력에 적힌 것만으로는 풀리지 않는다
small_then() {  # <프로젝트 이름> <계획 기록 명령(셸) | 빈 값> → 턴 끝 판정
  local p; p="$(mkproj "$1")"; mkdir -p "$p/scv/promote/20261129-a-b"
  printf '%s\n' '---' 'title: a' 'status: in_progress' '---' '# a' '' '## Steps' '' '1. [ ] 첫 단계' '2. [ ] 둘째 단계' > "$p/scv/promote/20261129-a-b/PLAN.md"
  ( cd "$p" && git add -A && git commit -qm plan ) >/dev/null 2>&1
  printf '값 바꿔' | tc "$p" start --session s1
  tc "$p" touch --session s1 --kind shell
  ( cd "$p" && for i in 1 2 3 4 5; do printf 'x\n' > src/n$i.txt; done
    printf 'bash %s exempt --kind small --why x' "$PL" | SCV_HOST_PROFILE="$PROF" bash "$TC" receipt --session s1; bash "$PL" exempt --kind small --why x
    [[ -z "$2" ]] || { printf 'bash %s %s' "$PL" "$2" | SCV_HOST_PROFILE="$PROF" bash "$TC" receipt --session s1; eval "bash \"$PL\" $2"; } ) >/dev/null 2>&1
  tc "$p" end --session s1
}
n1="$(small_then sm1 "")"; n2="$(small_then sm2 "progress 20261129-a-b --step 2 --state doing --note '다시 적음'")"
n3="$(small_then sm3 "append 20261129-a-b --after 2 --step '새 단계' --why '한도 넘음'")"
if [[ "$n1" == *"TURN_PLAN: block"*"[SCV 작은 일]"* && "$n2" == "TURN_PLAN: pass" && "$n3" == "TURN_PLAN: pass" ]]; then ok "작은 일로 적은 뒤 계획에 다시 적으면 풀리고, 예외 줄뿐이면 그대로 막힌다"
else bad "작은 일 뒤 계획 기록 [$n1] [$n2] [$n3]"; fi

bad_kind="$(cd "$P" && bash "$PL" exempt --kind misc --why x 2>&1; echo "rc=$?")"
if [[ "$got" == "fits,too-big,too-big,too-big," && "$s1" == *"TURN_PLAN: pass"* && "$log1" == *"예외** — small: 값 하나 바꿈"* \
      && "$s2" == *"TURN_PLAN: block"*"SCV 작은 일"*"파일 5개"* && "$s3" == *"TURN_PLAN: block"*"SCV 작은 일"*"200줄"* && "$s4" == *"TURN_PLAN: pass"* \
      && "$bad_kind" == *"release · sync · small"*"rc=2" ]]; then
  ok "T7 작은 변경은 한 줄 기록으로 통과 · 파일 5개나 200줄은 막고 계획을 만들게 함 · 한도는 설정으로 바뀜 · 모르는 종류는 거절"
else bad "T7 판정=[$got] 작음=[$s1] 기록=[${log1:0:60}] 파일5=[${s2:0:120}] 200줄=[${s3:0:120}] 한도300=[$s4] 종류=[$bad_kind]"; fi

# ---------- T8 — 질문 · 진행 확인 턴은 기록 명령 없이 끝난다 ----------
got="$(for m in "지금 뭐 하고 있어" "이 값이 몇이야?" "어디까지 됐어" "what are you doing" "이 값을 반으로 고쳐 줘" "로그인 버튼 추가해 줘" "이거 왜 안 돼?" "확인해봐" "테스트 돌려줄래?" ""; do printf '%s' "$(src light-turn.sh scv_light_turn "$m")"; done)"
P="$(mkproj t8)"
O="$(hook "$P" "지금 뭐 하고 있어")"; mk=0; [[ -f "$P/scv/journal/.help-turns/s1/.light-turn" || -f "$P/scv/journal/.light-turn" ]] && mk=1
gw="$(mp "$P" gate --session s1)"                                         # 편집은 여전히 등록 없이는 거절
O2="$(hook "$P" "로그인 버튼 추가해 줘")"; mk2=0; [[ -f "$P/scv/journal/.help-turns/s1/.light-turn" || -f "$P/scv/journal/.light-turn" ]] && mk2=1
printf '{"SCV_LANG":"korean","SCV_LIGHT_TURN":"off"}\n' > "$P/scv/scv_settings.json"; O3="$(hook "$P" "지금 뭐 하고 있어")"
if [[ "$got" == "1111000000" ]] && grep -qF '[SCV 가벼운 턴]' <<<"$O" && ! grep -qF '이 턴의 첫 행동' <<<"$O" && ! grep -qF '[SCV 프롬프트]' <<<"$O" \
      && [[ "$mk" == 1 && -n "$gw" && "$mk2" == 0 ]] && ! grep -qF '[SCV 가벼운 턴]' <<<"$O2" && grep -qF '[SCV 프롬프트] 이 턴 메시지' <<<"$O2" \
      && ! grep -qF '[SCV 가벼운 턴]' <<<"$O3" && grep -qF '_scv_gt$_scv_lt' "$CORE/template/hooks/on-stop.sh"; then
  ok "T8 진행 확인에는 한 줄 안내만 · 편집은 등록 없이는 거절 · 일을 시키는 글은 전과 같음 · 설정으로 끌 수 있음"
else bad "T8 판정=[$got] 가벼운줄=$(grep -c '가벼운 턴' <<<"$O") 첫행동=$(grep -c '이 턴의 첫 행동' <<<"$O") 표시=$mk 편집=[${gw:0:40}] 일=[$(grep -c '가벼운 턴' <<<"$O2")/$mk2] 끔=$(grep -c '가벼운 턴' <<<"$O3")"; fi

# ---------- T9 — 등록 글의 두 줄 ----------
got="$(for v in "같은 판을 전후로 한 번씩 · 30초" "관련 시험 2분" "전체 측정 (약 1시간)" "unit tests, 90s" "e2e 10m" "시험을 돌린다"; do printf '%s,' "$(src model-prompting.sh scv_mp_verify_seconds "$v")"; done)"
na="$(for v in "없음" none " - " "" "전체 다시 측정"; do printf '%s,' "$(src model-prompting.sh scv_mp_not_asked "$v")"; done)"
P="$(mkproj t9)"; hook "$P" "이 값을 반으로 낮춰 줘" >/dev/null
reg() { printf '%s\n' "$1" | mp "$P" register --model "$MODEL" --session s1; }
r1="$(reg $'scope | - | src/a.txt 의 값\nrewrite | - | 값을 반으로 낮춘다')"
r2="$(reg $'scope | - | src/a.txt\nrewrite | - | r\nnot_asked | - | 전체 다시 측정\nverify | - | 시험 30초')"
r3="$(reg $'scope | - | src/a.txt\nrewrite | - | r\nnot_asked | - | 없음\nverify | - | 시험을 돌린다')"
r4="$(reg $'scope | - | src/a.txt\nrewrite | - | r\nnot_asked | - | 없음\nverify | - | 전체 측정 1시간')"
r5="$(reg $'scope | - | src/a.txt\nrewrite | - | r\nnot_asked | - | 없음\nverify | - | 시험 하나 · 20초')"
r6="$(reg $'scope | - | 변경 없음 — 질문에 답함\nrewrite | - | r')"
blk="$(src model-prompting.sh scv_mp_turn_block on t1 m x.sh)"
if [[ "$got" == "30,120,3600,90,600,," && "$na" == "none,none,none,none,added," \
      && "$r1" == *"REGISTERED:"*"NOTE:"*"not_asked"* && "$r2" == "REGISTER: refused"*"전체 다시 측정"* && "$r3" == "REGISTER: incomplete — verify"* \
      && "$r4" == *"REGISTERED:"*"LONG_VERIFY:"*"3600s"* && "$r5" == *"REGISTERED:"* && "$r5" != *"LONG_VERIFY"* && "$r5" != *"NOTE:"* \
      && "$r6" == *"REGISTERED:"* && "$r6" != *"NOTE:"* && "$blk" == *"not_asked | - |"*"verify | - |"* ]]; then
  ok "T9 보탠 일은 거절 · 시간 없는 검증은 다시 · 5분 넘는 검증은 알림 · 두 줄이 없으면 알림과 함께 등록 · 바꾸지 않는 턴은 조용히 · 매 턴 글이 두 줄을 말함"
else bad "T9 초=[$got] 보탬=[$na] r1=[${r1:0:60}] r2=[${r2:0:50}] r3=[${r3:0:50}] r4=[${r4: -80}] r5=[$r5] r6=[$r6]"; fi

# ---------- T10 — 안 쓰게 된 코드와 낡은 시험 찾기 ----------
P="$(mkproj t10)"
( cd "$P" && mkdir -p tests && printf 'a() { echo a; }\nb() { echo b; }\nd() { echo d; }\ne() { echo e; }\nf() { echo f; }\n' > src/lib.sh \
  && printf 'source src/lib.sh\na\nb\n' > src/main.sh && printf 'source src/lib.sh\n[ "$(e)" = e ]\n[ "$(f)" = f ]\n' > tests/test-lib.sh \
  && git add -A && git commit -qm base \
  && printf 'a() { echo a; }\nb() { echo b; }\nc() { echo c; }\nd() { echo d; }\nf() { echo f; }\ng() { echo g; }\n' > src/lib.sh \
  && printf 'source src/lib.sh\na\n# b 는 이제 부르지 않는다\n' > src/main.sh && printf 'source src/lib.sh\n[ "$(e)" = e ]\n[ "$(f)" = f ]\n[ "$(g)" = g ]\n' > tests/test-lib.sh ) >/dev/null 2>&1
d1="$(cd "$P" && bash "$DC" check; echo "rc=$?")"; d1b="$(cd "$P" && /bin/bash "$DC" check; echo "rc=$?")"
mkdir -p "$P/scv/core"; printf '# 남기는 이름\nc\t바깥 스크립트가 부른다\n' > "$P/scv/core/dead-code.keep"
d2="$(cd "$P" && bash "$DC" check; echo "rc=$?")"
( cd "$P" && printf 'a() { echo a; }\nd() { echo d; }\nf() { echo f; }\n' > src/lib.sh && printf 'source src/lib.sh\n[ "$(f)" = f ]\n' > tests/test-lib.sh )
d3="$(cd "$P" && bash "$DC" check; echo "rc=$?")"
want1=$'DEAD: src/lib.sh: b\nDEAD: src/lib.sh: c\nOLD: src/lib.sh: d\nOLD: src/lib.sh: f\nDEAD: src/lib.sh: g\nSTALE-TEST: tests/test-lib.sh: e\nDEAD_CODE: dead=3 stale-tests=1 old=2 kept=0\nrc=1'
if [[ "$(printf '%s\n' "$d1" | LC_ALL=C sort)" == "$(printf '%s\n' "$want1" | LC_ALL=C sort)" && "$d1" == "$d1b" \
      && "$d2" == *"KEPT: src/lib.sh: c — 바깥 스크립트가 부른다"*"dead=2 stale-tests=1 old=2 kept=1"* && "$d3" == *"dead=0 stale-tests=0 old=2 kept=0"*"rc=0" ]]; then
  ok "T10 부르는 곳이 사라진 함수 · 새로 만들고 안 부른 함수 · 시험만 부르는 새 함수는 지울 것, 전부터 안 쓰인 것은 보이기만, 지운 함수를 부르는 시험은 낡은 시험 · 남기는 목록 · 지우면 통과 · 두 셸 같음"
else bad "T10 [$d1] / 3.2 같음=$([[ "$d1" == "$d1b" ]] && echo y || echo n) / keep=[$d2] / 지운 뒤=[$d3]"; fi

# ---------- T11 — 보관 앞의 문 ----------
got="$(printf '%s|%s|%s|%s' "$(src dead-code.sh scv_finish_gate 0 0 ok)" "$(src dead-code.sh scv_finish_gate 2 0 ok)" "$(src dead-code.sh scv_finish_gate 0 1 fail)" "$(src dead-code.sh scv_finish_gate 0 0 none)")"
P="$(mkproj t11)"
( cd "$P" && printf 'alpha() { echo a; }\nbeta() { echo b; }\n' > src/lib.sh && printf 'source src/lib.sh\nalpha\nbeta\n' > src/main.sh && git add -A && git commit -qm base ) >/dev/null 2>&1
mkplan() { mkdir -p "$P/scv/promote/$1"; printf -- '---\ntitle: 시험 계획\nslug: %s\nstatus: testing\n---\n\n# 시험 계획\n\n## Summary\n\nx\n' "$1" > "$P/scv/promote/$1/PLAN.md"; printf '# Test Plan\n\n## How to run\n\n```bash\ntrue\n```\n' > "$P/scv/promote/$1/TESTS.md"; }
mkplan p-dead; ( cd "$P" && printf 'source src/lib.sh\nalpha\n' > src/main.sh )
w1="$(cd "$P" && bash "$WK" p-dead --archive --reason=t 2>&1; echo "rc=$?")"; st1="$([[ -d "$P/scv/promote/p-dead" && ! -d "$P/scv/archive/p-dead" ]] && echo stays || echo moved)"
( cd "$P" && printf 'alpha() { echo a; }\n' > src/lib.sh )
w2="$(cd "$P" && bash "$WK" p-dead --archive --reason=t 2>&1; echo "rc=$?")"; st2="$([[ -d "$P/scv/archive/p-dead" ]] && echo moved || echo stays)"
mkplan p-off; ( cd "$P" && git add -A && git commit -qm c2 && printf 'alpha() { echo a; }\nzeta() { echo z; }\n' > src/lib.sh ) >/dev/null 2>&1
printf '{"SCV_LANG":"korean","SCV_FINISH_GATE":"off"}\n' > "$P/scv/scv_settings.json"
w3="$(cd "$P" && bash "$WK" p-off --archive --reason=t 2>&1; echo "rc=$?")"; st3="$([[ -d "$P/scv/archive/p-off" ]] && echo moved || echo stays)"
if [[ "$got" == "pass|이번 일이 안 쓰게 만든 코드 2개가 남았다|없는 함수를 부르는 시험 1개가 남았다 · 순수 함수 사전이 코드와 다르다|pass" \
      && "$w1" == *"DEAD: src/lib.sh: beta"*"not archived"*"rc=1" && "$st1" == stays && "$w2" == *"rc=0" && "$st2" == moved && "$st3" == moved ]] \
   && grep -qF 'pure-catalog.sh" check --project' "$WK" && grep -qF 'pure-catalog.sh build' "$WK"; then
  ok "T11 안 쓰게 된 함수가 남으면 보관되지 않고 아무것도 옮기지 않음 · 지우면 보관됨 · 설정으로 끄면 0.106 과 같음 · 사전 검사가 보관에 이어져 있음"
else bad "T11 판정=[$got] 남음=[${w1: -160}]/$st1 지운 뒤=[${w2: -80}]/$st2 끔=[${w3: -60}]/$st3"; fi

[[ "$fail" == 0 ]] && echo "test-one-shot-loop: all passed" || { echo "test-one-shot-loop: FAILED" >&2; exit 1; }
