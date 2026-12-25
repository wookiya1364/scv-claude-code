#!/usr/bin/env bash
# on-user-prompt.sh — host hook template (SCV Core, v0.22.0+).
#
# Purpose: capture EVERY user prompt (free conversation included — turns that
# never invoke an action:*) into the committed team journal.
#
# Contract (see docs/wrapper-integration.md §6 "Hook seam" in scv-core):
#   - The host agent's user-prompt-submit hook event (e.g. the event named
#     `UserPromptSubmit`) pipes ONE JSON object to stdin containing a `prompt`
#     string field. This template extracts `.prompt` and appends it via
#     journal-append.sh, whose redaction filter runs BEFORE anything is
#     written (password/token/secret/api-key/Bearer/AKIA → [REDACTED]).
#   - Registration/installation is WRAPPER-OWNED — Core ships only this
#     template and the contract (same ownership boundary as update/set-models).
#   - The wrapper should export SCV_CORE_ROOT (the materialized core/ dir);
#     without it, the template falls back to its in-payload location.
#
# NON-BLOCKING GUARANTEE: this hook never fails the session. Invalid JSON,
# empty prompt, missing jq/python3, or an un-hydrated project → exit 0, no
# write. Wrappers copying this template must preserve that guarantee.
set -u

# Un-hydrated / non-SCV project → nothing to journal.
# >>> scv-project-root — keep these lines the same in every hook (tests/test-hooks-subfolder.sh checks it)
# The session's working directory may sit in a subfolder of the project (a `cd` that stayed there). Testing
# `-d scv` against it alone silently switched this hook off: no turn record, no per-turn rules. Walk up to the
# nearest folder that holds scv/ and run from it; stop at a repository's top (.git) or at /. None → exit 0.
_scv_root="$PWD"
while [[ ! -d "$_scv_root/scv" ]]; do
  [[ -n "$_scv_root" && "$_scv_root" != "/" && ! -e "$_scv_root/.git" ]] || exit 0
  _scv_root="${_scv_root%/*}"
done
cd "${_scv_root:-/}" 2>/dev/null || exit 0
# <<< scv-project-root
# >>> scv-power — keep these lines the same in every hook (tests/test-power.sh checks it; only the last word of the call differs)
# A person can switch SCV off for this one project (scripts/power.sh). The switch is read once per message and kept for that turn:
# quiet → this hook does nothing; loose (switched off in the middle of the turn) → it works as before but never holds the turn.
SCV_POWER=run
# shellcheck disable=SC1090
source "${SCV_CORE_ROOT:-${BASH_SOURCE[0]%/*}/../..}/scripts/lib/power.sh" 2>/dev/null && scv_power_gate prompt
[[ "$SCV_POWER" != quiet ]] || exit 0
# <<< scv-power

# Plain-language reminder (v0.31.0+). This hook's stdout is the one channel that
# reaches the model on EVERY turn, commands or not — both hosts add it to the
# model's context. Print the answer shape unless the project .env turns it off:
# SCV_PLAIN_LANGUAGE absent / on / anything else = on; only off (any case) = off.
# Read the one line with sed — never source .env (secrets, nounset). The text
# goes to stdout only; it is never written into the journal.
# 값은 settings 라이브러리로 읽는다 — 설정을 읽는 입구는 하나다. 라이브러리를
# 못 찾으면 예전 방식으로 떨어진다: 이 훅은 어떤 경우에도 세션을 막지 않는다.
_scv_settings_lib="${SCV_CORE_ROOT:-$( cd "$( dirname "${BASH_SOURCE[0]}" )/../.." 2>/dev/null && pwd )}/scripts/lib/settings.sh"
if [[ -f "$_scv_settings_lib" ]]; then
  # shellcheck disable=SC1090
  source "$_scv_settings_lib" 2>/dev/null || true
  # 설정 표를 이 셸에 한 번 펼쳐 둔다 — 아래 $(_scv_read …) 하위 셸들이 물려받아 jq 를 다시 띄우지 않는다.
  declare -F settings_preload >/dev/null 2>&1 && { settings_preload 2>/dev/null || true; }
fi
_scv_read() {  # <KEY> — 라이브러리가 없으면 기본값으로 간다.
  # .env 로 되돌아가지 않는다: 설정은 scv/ 아래 두 파일에만 있다. 옛 파일을 몰래
  # 읽으면 "이 값이 어디서 왔지" 가 그대로 남는다.
  declare -F settings_get >/dev/null 2>&1 || return 0
  settings_get "$1" 2>/dev/null || true
}

# 표준입력은 여기서 한 번만 읽는다(0.96.0+ 맨 앞으로 옮김 — 아래 규칙 글 판단이 세션 id 를 쓴다). 저널 기록은 이 값을 그대로 쓴다.
INPUT="$(cat 2>/dev/null || true)"
# 0.103.0+ — 기어 턴(계획 gear-direct-light-turn): 요청이 저장해 둔 기어를 돌리라는 것이면(기어 액션 꼴 · 창이 붙인 "[SCV 기어]" 줄) 이 턴은
# 가벼운 길로 간다 — 규칙 글 · 다시 쓰기 지시 · 진단 대신 세 줄 안내만 싣고, 턴 끝 검사는 인용 · 끝 보고를 요구하지 않는다. 판정은 순수 함수
# (lib/gear.sh scv_gear_turn), 기어 이름은 이 프로젝트의 기어 사전에 있어야 한다. 기어 사전이 없거나 글에 gear 가 없으면 아무것도 읽지 않는다.
# 자동 알림 턴 · 항상-켬을 끈 프로젝트(SCV_ALWAYS_ON=off)는 기어 턴이 아니다. 끄기: 설정 SCV_GEAR_TURN=off — 이 구간을 지운 훅과 출력이 같다.
_scv_gear=""
_scv_core0="${SCV_CORE_ROOT:-$( cd "$( dirname "${BASH_SOURCE[0]}" )/../.." 2>/dev/null && pwd )}"
if [[ "$INPUT" == *gear* && -f scv/gears/INDEX.tsv && ! -L scv/gears/INDEX.tsv && -f "$_scv_core0/scripts/lib/gear.sh" ]] && command -v jq >/dev/null 2>&1 \
   && [[ "$(_scv_read SCV_GEAR_TURN | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]')" != off ]] \
   && [[ "$(_scv_read SCV_ALWAYS_ON | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]')" != off ]]; then
  _scv_gp="$(printf '%s' "$INPUT" | jq -r 'try (if (.prompt | type) == "string" then .prompt else "" end) catch ""' 2>/dev/null | head -c 8192 || true)"
  if [[ "$_scv_gp" == *gear* ]]; then
    _scv_gear="$( source "$_scv_core0/scripts/lib/gear.sh" 2>/dev/null || exit 0
      scv_gear_turn "$_scv_gp" "$(awk -F'\t' '$2 == "gear" { print $1 }' scv/gears/INDEX.tsv 2>/dev/null | head -n 500)" 2>/dev/null )"
    if [[ -n "$_scv_gear" && -f "$_scv_core0/scripts/model-prompting.sh" ]] \
       && [[ "$(printf '%s' "$_scv_gp" | bash "$_scv_core0/scripts/model-prompting.sh" kind 2>/dev/null || true)" == "auto" ]]; then _scv_gear=""; fi
  fi
fi
# v0.124.0+ — 지휘 방식(protocols/work.md "Lead session"): 본 세션은 말을 받아 보내고 바로 풀려난다. 맡기는 규칙과 도는 에이전트를 매 턴,
# 세션의 첫 말부터 싣는다(계획 20261217-wookiya1364-host-hands-over-at-once — 그 전에는 지휘 장부가 생긴 뒤에만 실렸다). 실을지는 lead.sh 가
# 정한다: 꺼진 프로젝트 · 에이전트 도구가 없는 호스트 · 사람 없는 실행에는 아무것도 내지 않는다. 기어 턴에는 부르지 않는다.
# 맨 앞에 싣는다 — 첫 턴의 글은 1만 글자에 가까워, 호스트가 긴 글을 앞부분만 보일 때 뒤에 둔 규칙은 모델에게 닿지 않는다.
_scv_ltxt=""
if [[ -z "$_scv_gear" && -n "$INPUT" && -f "$_scv_core0/scripts/lead.sh" ]] && command -v jq >/dev/null 2>&1; then
  IFS=$'\037' read -r _scv_lsid _scv_ltr <<< "$(printf '%s' "$INPUT" | jq -r 'try ([.session_id // "", .transcript_path // ""] | join("\u001f")) catch ""' 2>/dev/null || true)"
  # 끝 훅이 끊겨 끝 줄이 빠진 에이전트를 뒤에서 채운다 — 이 훅은 기다리지 않는다(보이는 것은 창은 곧, 매 턴 글은 다음 턴부터)
  [[ -n "$_scv_lsid" && -n "$_scv_ltr" && -s "${SCV_JOURNAL_DIR:-scv/journal}/.lead-ledger" ]] \
    && { bash "$_scv_core0/scripts/lead.sh" fill-ends --session "$_scv_lsid" --transcript "$_scv_ltr" </dev/null >/dev/null 2>&1 & }
  [[ -n "$_scv_lsid" ]] && _scv_ltxt="$(bash "$_scv_core0/scripts/lead.sh" turn --session "$_scv_lsid" 2>/dev/null || true)"
  [[ -n "$_scv_ltxt" ]] && printf '%s\n\n' "$_scv_ltxt"
fi
# 0.96.0+ — 매 턴 규칙 글(언어 · 확인 범위 · 답 모양 · 선택 · 실물 보여 주기)은 규약 지문마다 한 번만 전문으로 싣고, 그 밖의 턴은
# 한 줄로 줄인다(계획 rules-once-no-caps). 같은 글이 매 턴 쌓이면 조심 규칙이 불어난다(Fable 5.2 가이드). 지문은 첫 턴 · 대화 요약
# 뒤 · 비움 · 재개 때 다시 전문이다(0.97.1+ 맥락 표시 — 지문 아님), 직전 답에 규칙 어김 경고가 남은 턴도 전문이다. 판단은 model-prompting.sh rules
# (원칙 글의 한 번만 싣기와 같은 길). 판단할 수 없으면 full — 이 기능 전과 같다. 끄기: SCV_RULES_ONCE=off.
_scv_rules="full"
_scv_mp0="${SCV_CORE_ROOT:-$( cd "$( dirname "${BASH_SOURCE[0]}" )/../.." 2>/dev/null && pwd )}/scripts/model-prompting.sh"
if [[ -z "$_scv_gear" && -f "$_scv_mp0" && -n "$INPUT" ]] && command -v jq >/dev/null 2>&1; then   # 기어 턴은 규칙 글을 싣지 않으니 '실었다'고 적지도 않는다
  _scv_rsid="$(printf '%s' "$INPUT" | jq -r 'try (.session_id // empty)' 2>/dev/null || true)"
  if [[ -n "$_scv_rsid" ]]; then
    _scv_rules="$(bash "$_scv_mp0" rules --session "$_scv_rsid" 2>/dev/null || true)"
    [[ "$_scv_rules" == "short" ]] || _scv_rules="full"
  fi
fi

# 0.79.0+ — 설정 언어 규칙 한 줄을 맨 앞에(계획 lang-enforce-079): 긴 작업 중 중간 보고가 다른 언어로 흐르던 일(2026-11-03 다른 프로젝트
# 세션, 영어 최대 35줄). 언어가 없거나 english 면 아무것도 싣지 않는다 — 이 구간을 지운 훅과 출력이 같다.
_scv_langlib="${SCV_CORE_ROOT:-$( cd "$( dirname "${BASH_SOURCE[0]}" )/../.." 2>/dev/null && pwd )}/scripts/lib/lang-enforce.sh"
# 0.99.0+ — 규칙이 한 줄인 턴에도 싣는다: 한 줄만 실린 턴에 긴 답이 통째로 영어로 나왔다(2026-11-22 다른 프로젝트 세션, 계획 lang-follow-setting).
if [[ -f "$_scv_langlib" ]]; then
  # shellcheck disable=SC1090
  source "$_scv_langlib" 2>/dev/null && scv_lang_rule_line "$(_scv_read SCV_LANG | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]')" 2>/dev/null || true
fi
# 0.82.0+ — 끝 보고 확인 범위 안내 한 줄(계획 finish-report-evidence, 본문 contracts/finish-report.md). 종료 훅이 빠진 줄을 한 턴에
# 한 번 막는다 — 미리 알려 막힘을 줄인다. 설정 SCV_FINISH_REPORT=off 면 싣지 않는다(이 구간을 지운 훅과 출력이 같다).
_scv_frlib="$(dirname "$_scv_langlib")/finish-report.sh"
if [[ -z "$_scv_gear" && "$_scv_rules" == "full" && -f "$_scv_frlib" && "$(_scv_read SCV_FINISH_REPORT | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]')" != off ]]; then
  # shellcheck disable=SC1090
  source "$_scv_frlib" 2>/dev/null && scv_finish_rule_line "$(_scv_read SCV_LANG | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]')" 2>/dev/null || true
fi

_scv_plain="$(_scv_read SCV_PLAIN_LANGUAGE | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]' || true)"
if [[ -n "$_scv_gear" ]]; then
  :   # 기어 턴 — 규칙 글을 싣지 않는다(아래 세 줄 안내가 이 턴의 전부다)
elif [[ "${_scv_plain:-on}" != "off" && "$_scv_rules" == "short" ]]; then
  echo "[SCV 규칙] 이 세션에 실은 규칙(언어 · 확인 범위 · 답 모양 · 선택 · 실물 보여 주기 · 원칙)이 그대로 유효하다 — 경고가 있거나 대화가 요약 · 재개된 턴에 전문을 다시 싣는다."
elif [[ "${_scv_plain:-on}" != "off" ]]; then
  # 0.96.0+ — 문장 수 · 길이 상한 없음(숫자로 박은 길이 규칙은 글을 뚝뚝 끊는다 — 계획 rules-once-no-caps).
  # 0.101.0+ — 글 대신 그림(contracts/writing.md 10): 그림 도구 이름은 호스트 프로필(SCV_DRAW_TOOL)이 준다. 없으면 화살표 한 줄 · 표.
  _scv_draw="$( source "${SCV_CORE_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)/../..}/scripts/lib/host-profile.sh" 2>/dev/null; printf '%s' "${SCV_DRAW_TOOL:-}" )"
  # 0.103.0+ — 그림 도구가 있는 세션에서는 표 · 화살표 줄이 그 도구를 대신하지 못한다고 못 박는다: 규칙이 실린 실제 세션 22턴에서 그림 도구는
  # 2턴뿐이고 표 11턴 · 화살표 줄 5턴으로 갈음했다(2026-11-24 잼 — "차트를 아예 안 쓴다", 계획 gear-direct-light-turn 의 변경 이력).
  if [[ -n "$_scv_draw" ]]; then _scv_draw="if ${_scv_draw} is among your tools (loaded or deferred), draw with it — an arrow line or a table does not replace it; only without that tool, one arrow line (A → B → C) or a short table"
  else _scv_draw="as one arrow line (A → B → C) or a short table"; fi
  cat <<PLAIN
[SCV plain language] Answer shape: (1) a **bold topic** line, the result first in a
short lead, no bullet — then bullets: connected reasoning (A, so B, so C) in one
short-paragraph bullet (the user reads on a phone — one screen), separate items one
short bullet each, a list-only topic needs no result lines; keep prose outside
bullets short (no sentence count); (2) result lines and bullets end in noun form
(Korean ~함 · ~임), a question stays a question; (3) everyday words, the user's own — explain a new term on the line it
first appears; (4) no code values (paths, variable names, versions, settings) before
the user asks. Identifiers the user needs to act on stay exact; (5) a flow, a structure or a
comparison of numbers: show a picture first — ${_scv_draw}; one idea per
picture, do not repeat it in prose, short answers stay text. Body:
contracts/writing.md. A step rule of the action being executed comes before this
always-on text (resolution order: scv/SCV.md Top-level rules). Switch: scv/scv_settings.json SCV_PLAIN_LANGUAGE=off (silence).
PLAIN
fi

# 라우팅 스위치. 켜져 있으면 아래 preflight 가 지시 블록과 진단을 싣는다 —
# 0.41.0 부터 안내 문구는 preflight 블록에 흡수됐다. 무시되는 지시가 둘이면
# 서로를 약화시키므로, 같은 요구는 한 곳에서만 한다.
_scv_always="$(_scv_read SCV_ALWAYS_ON | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]' || true)"

# 계획 안내 세 줄(계획 20261130-wookiya1364-help-rewrite-only 4단계): 고치기 전에 계획 쓰기로 넘기기 · 진행 중인 계획 밖의 요청을 계획에
# 남기기 · 지난 작업을 보관된 계획과 진행 중인 계획에서 찾기. 옛 도움말 본문과 그 갈래 글에 있던 안내를 규칙 전문과 같은 길에 싣는다 —
# 세션의 첫 턴과 요약 · 비움 · 재개 뒤에 한 번(위 _scv_rules 판단), 그 밖의 턴에는 싣지 않는다. 글은 순수 함수(lib/rules-plan.sh),
# 계획 쓰기 액션의 이름은 호스트 프로필이 준다. 기어 턴 · 항상-켬을 끈 프로젝트(SCV_ALWAYS_ON=off)에는 싣지 않는다.
_scv_rplib="${SCV_CORE_ROOT:-$( cd "$( dirname "${BASH_SOURCE[0]}" )/../.." 2>/dev/null && pwd )}/scripts/lib/rules-plan.sh"
if [[ -z "$_scv_gear" && "$_scv_rules" == "full" && "${_scv_always:-on}" != "off" && -f "$_scv_rplib" ]]; then
  ( source "$_scv_rplib" 2>/dev/null || exit 0
    source "$(dirname "$_scv_rplib")/choices.sh" 2>/dev/null || true
    source "$(dirname "$_scv_rplib")/host-profile.sh" 2>/dev/null || true
    _scv_ra="ends"; declare -F scv_ask_mode >/dev/null 2>&1 && _scv_ra="$(scv_ask_mode "${SCV_ASK_MODE:-$(_scv_read SCV_ASK_MODE)}")"
    _scv_rp=""; declare -F scv_action_ref >/dev/null 2>&1 && _scv_rp="$(scv_action_ref promote 2>/dev/null)"
    scv_rules_plan_lines "$(_scv_read SCV_LANG | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]')" "$_scv_ra" "$_scv_rp"
    printf '\n' ) 2>/dev/null || true
fi

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" 2>/dev/null && pwd )" || exit 0
CORE_HOME="${SCV_CORE_ROOT:-$SCRIPT_DIR/../..}"
JOURNAL_APPEND="$CORE_HOME/scripts/journal-append.sh"
# (표준입력은 맨 앞에서 이미 읽었다 — INPUT.)

# v0.64.0+ — 고르게 할 때 규칙(contracts/choices.md): 호스트 설정에 선택지 도구가 있으면 매 턴(자동 알림 턴 포함) 한 줄로
# 알린다 — 사용자에게 고르게 하는 것은 그 도구로 묻는다. 도구가 없으면(기본 · 코덱스) 아무것도 싣지 않는다.
# 선택 창 상태(도구 · 사람 없는 실행)와 안내 줄을 한 번에 받는다 — 실체 보여 주기가 같은 값을 쓴다(같은 판단을 세 번 하지 않게).
# 첫 줄 모양이 다르면(받지 못하면) 예전처럼 안내 줄만 따로 부르고, 실체 보여 주기는 스스로 구한다.
_scv_cgs="$CORE_HOME/scripts/choice-gate.sh"
_scv_cg_ok=""; _scv_cg_tool=""; _scv_cg_un=""
if [[ -f "$_scv_cgs" ]]; then
  _scv_cg_out="$(bash "$_scv_cgs" state 2>/dev/null; printf x)"; _scv_cg_out="${_scv_cg_out%x}"
  _scv_cg_head="${_scv_cg_out%%$'\n'*}"
  if [[ "$_scv_cg_head" == "CG_STATE"$'\t'*$'\t'* && "$_scv_cg_out" == *$'\n'* ]]; then
    _scv_cg_ok=1; _scv_cg_head="${_scv_cg_head#CG_STATE$'\t'}"
    _scv_cg_tool="${_scv_cg_head%%$'\t'*}"; _scv_cg_un="${_scv_cg_head#*$'\t'}"
    [[ "$_scv_rules" == "full" && -z "$_scv_gear" ]] && printf '%s' "${_scv_cg_out#*$'\n'}"
  else
    [[ "$_scv_rules" == "full" && -z "$_scv_gear" ]] && { bash "$_scv_cgs" line 2>/dev/null || true; }
  fi
fi

# v0.75.0+ — 단계 보고(protocols/work.md "Step progress"): 호스트 설정에 단계 보고 도구가 있고 구현 중인 계획이 있으면 한 줄.
# 도구가 없거나(기본 · 코덱스) 구현 중인 계획이 없으면 아무것도 싣지 않는다 — 이 구간을 지운 훅과 출력이 같다.
_scv_srp="$CORE_HOME/scripts/step-report.sh"
[[ -z "$_scv_gear" && -f "$_scv_srp" ]] && { bash "$_scv_srp" line 2>/dev/null || true; }

# ---------- auto turns — 판별 (v0.63.0+, 한 번만 v0.72.3+) -------------------
# 이번 입력이 사람 메시지인지 자동 알림인지 — 이 턴에 한 번만 가른다. 실체 보여 주기(_scv_sr_kind)와 아래 자동 턴 처리가 이 값을 쓴다.
# 호스트가 스스로 보낸 입력(배경 작업 완료 알림 등 — 래퍼 호스트 프로필 SCV_AUTO_PROMPT_TAGS)은 사람 턴이 아니다.
_scv_kind="human"
_scv_mp_sh="$CORE_HOME/scripts/model-prompting.sh"
if [[ -f "$_scv_mp_sh" && -n "$INPUT" ]] && command -v jq >/dev/null 2>&1; then
  _scv_kind="$(printf '%s' "$INPUT" | jq -r 'try (.prompt // "") catch ""' 2>/dev/null | bash "$_scv_mp_sh" kind 2>/dev/null || true)"
  [[ "$_scv_kind" == "auto" ]] || _scv_kind="human"
fi
_scv_sr_kind="$_scv_kind"
# ---------- /auto turns ------------------------------------------------------

# 켜 둔 대시보드가 이 세션에서 빠졌으면 되살리는 법 한 줄(계획 20261223-wookiya1364-dashboard-dropped-notice) — 한 번 빠질 때 한 번.
# 단계 보고 도구가 없는 호스트 · 대시보드를 끈 사람 · 빠지지 않은 세션에는 아무것도 싣지 않는다 — 이 구간을 지운 훅과 출력이 같다.
if [[ -f "$_scv_srp" && "$INPUT" == *'"transcript_path"'* ]] && command -v jq >/dev/null 2>&1; then
  IFS=$'\t' read -r _scv_dgs _scv_dgt <<< "$(printf '%s' "$INPUT" | jq -r 'try ([.session_id // "", .transcript_path // ""] | @tsv) catch ""' 2>/dev/null || true)"
  [[ -n "$_scv_dgs" && -n "$_scv_dgt" ]] \
    && { bash "$_scv_srp" gone --session "$_scv_dgs" --transcript "$_scv_dgt" --kind "${_scv_sr_kind:-human}" 2>/dev/null || true; }
fi

# ---------- show-real (v0.66.0+) ---------------------------------------------
# 실체 보여 주기 안내 세 줄 — 규칙 본문은 contracts/show-real.md 한 곳. 매 턴, 고르게 할 때 줄 바로 뒤에 싣는다(확인을 묻는
# 통로가 그 규칙의 판단과 같다). 자동 알림 턴 · 사람 없는 실행에는 묻지 않는 문구다 — 위에서 구한 판별 · 선택 창 상태를 넘긴다.
# 막는 검사는 없다. 설정 SCV_SHOW_REAL=off 면 아무것도 싣지 않는다 — 이 구간을 지운 훅과 바이트 단위로 같다(test-show-real 이 견준다).
_scv_srs="$CORE_HOME/scripts/show-real.sh"
if [[ -z "$_scv_gear" && "$_scv_rules" == "full" && -f "$_scv_srs" ]]; then
  if [[ -n "$_scv_cg_ok" ]]; then
    bash "$_scv_srs" line --kind "${_scv_sr_kind:-human}" --tool "$_scv_cg_tool" --unattended "$_scv_cg_un" < /dev/null 2>/dev/null || true
  else
    bash "$_scv_srs" line --kind "${_scv_sr_kind:-human}" < /dev/null 2>/dev/null || true
  fi
fi
# ---------- /show-real -------------------------------------------------------

# ---------- preflight (v0.40.0+) --------------------------------------------
# 이 훅이 하는 일은 강제가 아니라 **준비**다. 이번 턴의 프로젝트 상태를 미리 실어
# 보내면, 그것을 확인하려고 액션을 한 번 더 부를 이유가 사라진다.
#
# 실려 나가는 것은 셋이다: 다시 쓰기 · 등록 지시(model-prompting.sh prompt), 표시줄 한 줄, 진단(점검 출력에서
# 개요·명령 목록을 뺀 뒷부분 — 직전 턴과 같으면 한 줄). 0.109.0 까지는 맨 앞에 "이 턴의 첫 행동 — help 액션을 지금
# 호출하라" 블록이 있었다: 모델이 도움말을 건너뛰면 대화 기록이 끊겼기 때문이다. 기록을 턴 끝 훅이 쓰게 되어 그 블록과
# 스위치(SCV_FORCE_HELP)를 뺐다(계획 20261130-wookiya1364-help-rewrite-only). 문자열부를 못 찾으면
# 아무 것도 하지 않는다 — 기존 NON-BLOCKING 보장이 여기서도 상한이다.
_scv_force_lib="$CORE_HOME/scripts/lib/force-help.sh"
if [[ -f "$_scv_force_lib" ]]; then
  # shellcheck disable=SC1090
  source "$_scv_force_lib" 2>/dev/null || true
fi
# ---------- delegate (v0.46.0+) ----------------------------------------------
# 넷째 블록. 기본은 꺼짐이고 on 만 켠다 — 기존 셋과 반대라 정규화 함수가 따로다.
# 켜진 프로젝트에서만 "깊은 질문은 배경 조사로" 지시를 싣는다. 세션의 노력 단계는
# 건드리지 않는다. 다른 스위치와 독립이다: 항상-켬이 꺼져 있어도 자기 스위치만 본다.
# 자리는 라우팅 지시 **뒤, 진단 앞** — 이것도 지시라서, 진단 뒤에 두면 0.40.0 이
# 겪은 대로 40줄 뒤에 묻혀 무시된다. 함수를 못 찾으면 아무 것도 하지 않는다.
_scv_delegate="off"
if declare -F scv_delegate_switch >/dev/null 2>&1 && declare -F scv_delegate_block >/dev/null 2>&1; then
  _scv_delegate="$(scv_delegate_switch "$(_scv_read SCV_DELEGATE_EFFORT)")"
fi
_scv_emit_delegate() {
  [[ "$_scv_delegate" == "on" ]] || return 0
  scv_delegate_block
  printf '\n\n'
}
# ---------- /delegate --------------------------------------------------------

# ---------- session (v0.65.0+) -----------------------------------------------
# 세션 id · 대화 기록 경로(호스트가 주면). 이번 턴 상태(표 · 등록 · 경고 …)는 세션마다 따로 둔다 — 자리는 모델별 프롬프팅
# 명령이 정하고 알려 준다(아래 사람 입력 처리). 그 전까지 · 그 명령이 없으면 예전 자리(저널 폴더).
_scv_sid0=""; _scv_tr0=""
if [[ -n "$INPUT" ]] && command -v jq >/dev/null 2>&1; then
  _scv_sid0="$(printf '%s' "$INPUT" | jq -r 'try (.session_id // empty)' 2>/dev/null || true)"
  _scv_tr0="$(printf '%s' "$INPUT" | jq -r 'try (.transcript_path // empty)' 2>/dev/null || true)"
fi
_scv_tdir="${SCV_JOURNAL_DIR:-scv/journal}"
# ---------- /session ---------------------------------------------------------
# ---------- auto turns (v0.63.0+) --------------------------------------------
# 호스트가 스스로 보낸 입력(배경 작업 완료 알림 등 — 래퍼 호스트 프로필 SCV_AUTO_PROMPT_TAGS)은 사람 턴이 아니다.
# 새 턴 표를 쓰지 않고(직전 사람 턴의 등록이 그대로 유효) "이번 턴은 자동" 표시만 남긴 뒤, 지시 · 진단 · 가이드
# 안내 · 위임 블록 · 턴 수 세기 · 예약 경고 소비를 모두 건너뛴다(경고는 다음 사람 턴에 실린다).
# 판별은 모델별 프롬프팅 명령이 한다 — 호스트 프로필을 읽는 곳. 태그가 없으면(기본) 늘 사람 턴이라 이전과 같다.
# 전체 스위치가 꺼져 있으면 사람 턴도 표를 새로 쓰지 않으므로, 자동 표시도 남기지 않는다(표시가 옛 표에 눌어붙지 않게).
# 판별 값(_scv_kind)은 위에서 이 턴에 한 번 구했다.
# 사람 입력이면 지난 자동 표시를 지운다 — 표를 새로 쓰지 않는 입력(빈 프롬프트 등)에서도 이 턴의 검사가 꺼지지 않게.
# v0.65.0+ — 지우기와 "이 세션이 사람 메시지를 받았다" 표시는 모델별 프롬프팅 명령이 한다(세션 자리를 아는 곳). 그 명령이 없으면 예전처럼.
if [[ "$_scv_kind" != "auto" ]]; then
  if [[ -f "$_scv_mp_sh" ]]; then
    _scv_ho="$(bash "$_scv_mp_sh" human --session "$_scv_sid0" --transcript "$_scv_tr0" 2>/dev/null || true)"
    _scv_hd="$(printf '%s\n' "$_scv_ho" | sed -n 's/^TURN_DIR: //p' | head -n 1)"
    [[ -n "$_scv_hd" ]] && _scv_tdir="$_scv_hd"
  else
    _scv_af="${SCV_JOURNAL_DIR:-scv/journal}/.help-turn-auto"
    if [[ -f "$_scv_af" && ! -L "$_scv_af" ]]; then rm -f "$_scv_af" 2>/dev/null || true; fi
  fi
  # 기어 턴 표시 — 턴 끝 훅이 이 표시를 보고 인용 · 끝 보고 · 계획 기록 검사를 요구하지 않는다. 보통 사람 턴은 지난 표시를 지운다.
  _scv_gtf="$_scv_tdir/.gear-turn"
  if [[ -n "$_scv_gear" ]]; then
    if [[ ! -L "$_scv_gtf" && ! -L "$_scv_tdir" ]] && mkdir -p "$_scv_tdir" 2>/dev/null; then printf '%s\n' "$_scv_gear" > "$_scv_gtf" 2>/dev/null || true; fi
  elif [[ -e "$_scv_gtf" || -L "$_scv_gtf" ]]; then rm -f "$_scv_gtf" 2>/dev/null || true
  fi
  # 지난 턴의 대화 기록을 쓰지 못했으면(턴 끝 훅이 남긴 알림 .help-rec-miss) 한 줄로 한 번 알리고 지운다 — 세션 자리와 공용 자리 둘 다 본다
  # (계획 20261130-wookiya1364-help-rewrite-only). 알림이 없으면 아무것도 싣지 않는다 — 이 구간을 지운 훅과 출력이 같다.
  for _scv_mf in "$_scv_tdir/.help-rec-miss" "${SCV_JOURNAL_DIR:-scv/journal}/.help-rec-miss"; do
    if [[ -f "$_scv_mf" && ! -L "$_scv_mf" ]]; then
      head -c 512 "$_scv_mf" 2>/dev/null | head -n 1
      rm -f "$_scv_mf" 2>/dev/null || true
    fi
  done
  # 0.107.0+ — 가벼운 턴(계획 20261129-wookiya1364-one-shot-loop): 질문 · 진행 확인으로 보이는 사람 메시지는 다시 쓰기 지시 대신 한 줄만 받는다.
  # 판정은 순수 함수(lib/light-turn.sh). 표시(.light-turn)는 턴 끝 훅이 읽어 등록 · 인용을 요구하지 않는다.
  # 기어 턴 · 자동 알림 턴은 가벼운 턴이 아니다. 끄기: 설정이나 환경 변수 SCV_LIGHT_TURN=off — 이 구간을 지운 훅과 출력이 같다.
  _scv_light=""; _scv_ltf="$_scv_tdir/.light-turn"
  if [[ -z "$_scv_gear" && "$_scv_kind" != "auto" && -n "$INPUT" && -f "$CORE_HOME/scripts/lib/light-turn.sh" ]] && command -v jq >/dev/null 2>&1 \
     && [[ "$(printf '%s' "${SCV_LIGHT_TURN:-$(_scv_read SCV_LIGHT_TURN)}" | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]')" != off ]]; then
    _scv_light="$( source "$CORE_HOME/scripts/lib/light-turn.sh" 2>/dev/null || exit 0
      scv_light_turn "$(printf '%s' "$INPUT" | jq -r 'try (if (.prompt | type) == "string" then .prompt else "" end) catch ""' 2>/dev/null | head -c 1024)" 2>/dev/null )"
    [[ "$_scv_light" == 1 ]] || _scv_light=""
  fi
  if [[ -n "$_scv_light" ]]; then
    if [[ ! -L "$_scv_ltf" && ! -L "$_scv_tdir" ]] && mkdir -p "$_scv_tdir" 2>/dev/null; then : > "$_scv_ltf" 2>/dev/null || true; fi
  elif [[ -e "$_scv_ltf" || -L "$_scv_ltf" ]]; then rm -f "$_scv_ltf" 2>/dev/null || true
  fi
fi
# ---------- words ------------------------------------------------------------
# 낱말 사전(계획 20261125-wookiya1364-words): 프로젝트에 사전(scv/words/WORDS.tsv)이 있으면 "이 말과 그 계열의 말 대신 이 말" 안내 묶음을
# 이 맥락에 한 번 싣는다 — 규칙 글의 한 번만 싣기와 같은 길이다(세션 자리의 표시 .words-seen, 요약 · 비움 · 재개 때 초기화가 지운다).
# 사전 파일이 바뀌면 다시 싣는다. 기어 턴에도 싣는다(그 답도 사용자가 읽는다). 자동 알림 턴에는 싣지 않는다 — 다음 사람 턴이 싣는다.
# 사전이 없으면 아무것도 띄우지 않고 한 글자도 싣지 않는다 — 이 구간을 지운 훅과 출력이 같다. 세션 id 가 없으면 표시를 남길 자리가 없어
# 매 턴 싣는다(규칙 글과 같다). 끄기: 설정 SCV_WORDS=off. 판단은 순수 함수(lib/words.sh), 읽기 · 쓰기는 words.sh turn.
if [[ "$_scv_kind" != "auto" && -s scv/words/WORDS.tsv && ! -L scv/words/WORDS.tsv && -f "$_scv_core0/scripts/words.sh" ]]; then
  if [[ -n "$_scv_sid0" ]]; then bash "$_scv_core0/scripts/words.sh" turn --dir "$_scv_tdir" 2>/dev/null || true
  else bash "$_scv_core0/scripts/words.sh" text 2>/dev/null || true; fi
fi
# ---------- /words -----------------------------------------------------------
# ---------- turn plan check (0.87.0+) ---------------------------------------
# 사람 턴의 시작에 작업 공간 사진을 찍는다 — 턴 끝 훅이 이 사진과 견줘 '고쳤는데 계획 기록이 없는 턴'을 막는다.
# 규칙 · 설정은 scripts/turn-check.sh 머리말(SCV_TURN_PLAN_CHECK=off 면 아무것도 하지 않음). 어떤 실패도 막지 않는다.
_scv_tc_sh="$CORE_HOME/scripts/turn-check.sh"
if [[ "$_scv_kind" != "auto" && -f "$_scv_tc_sh" ]] && command -v jq >/dev/null 2>&1; then
  _scv_tcp="$(printf '%s' "$INPUT" | jq -r 'try (if (.prompt | type) == "string" then .prompt else "" end) catch ""' 2>/dev/null | head -c 4000 || true)"
  if [[ "$_scv_tcp" == *[![:space:]]* ]]; then
    # 0.95.0+ — 고쳐 달라는 턴이면 검사로 남길지 묻게 하는 한 줄(lib/correction-check.sh). 새 턴 사진을 찍기 전에 앞 턴의
    # 끝 표시와 바꾼 파일 수를 읽는다. 설정 SCV_CORRECTION_CHECK=off 면 싣지 않는다.
    _scv_cclib="$CORE_HOME/scripts/lib/correction-check.sh"
    if [[ -f "$_scv_cclib" && "$(_scv_read SCV_CORRECTION_CHECK | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]')" != off ]] \
       && source "$_scv_cclib" 2>/dev/null && source "$CORE_HOME/scripts/lib/choices.sh" 2>/dev/null \
       && declare -F scv_show_real_is_correction >/dev/null 2>&1; then
      _scv_ccs="$_scv_tdir/.turn-plan"; _scv_cce=0; [[ -e "$_scv_ccs/ended" ]] && _scv_cce=1
      _scv_ccn="$(grep -c . "$_scv_ccs/changed" 2>/dev/null || true)"
      _scv_ccl="$(scv_correction_notice "$(scv_show_real_is_correction "$_scv_tcp")" "$_scv_cce" "${_scv_ccn:-0}" \
        "$(_scv_read SCV_LANG | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]')" \
        "$(scv_ask_mode "${SCV_ASK_MODE:-$(_scv_read SCV_ASK_MODE)}")" 2>/dev/null || true)"
      [[ -n "$_scv_ccl" && -z "$_scv_gear" ]] && printf '%s\n' "$_scv_ccl"
    fi
    printf '%s' "$_scv_tcp" | bash "$_scv_tc_sh" start --dir "$_scv_tdir" >/dev/null 2>&1 || true
  fi
fi
# ---------- /turn plan check -------------------------------------------------
if [[ "$_scv_kind" == "auto" ]]; then
  if [[ "${_scv_always:-on}" != "off" ]]; then bash "$_scv_mp_sh" prompt --auto --session "$_scv_sid0" >/dev/null 2>&1 || true; fi
# ---------- /auto turns ------------------------------------------------------
# 전체 스위치가 꺼져 있으면 여기서 끝난다 — 지시도 진단도 없다. 대체된 계획의
# 검사에 있던 성질이고, 새 검사가 이어받는다. (위임 블록만은 자기 스위치로 따로 실린다.)
elif [[ "${_scv_always:-on}" != "off" ]] && declare -F scv_force_trim_diagnosis >/dev/null 2>&1; then
 if [[ -n "$_scv_gear" ]]; then
  # 기어 턴 — 세 줄 안내만. 이번 턴 표는 그대로 쓴다(쓰기 전 등록 검사가 그 표를 본다 — 가벼운 길이 쓰기 검사를 풀지 않는다).
  if [[ -f "$_scv_mp_sh" ]]; then
    bash "$_scv_mp_sh" prompt --session "$_scv_sid0" --transcript "$_scv_tr0" --no-principle >/dev/null 2>&1 || true
  fi
  # 값 안내는 훅이 미리 읽어 싣는다 — 모델이 값 안내 명령을 따로 부르는 한 번을 아낀다(재 본 값: 호출 4번 중 1번이 이 읽기였다).
  _scv_gask="$(bash "$_scv_core0/scripts/gear.sh" ask "$_scv_gear" 2>/dev/null | sed 1d | head -n 40 || true)"
  ( source "$_scv_core0/scripts/lib/gear.sh" 2>/dev/null && scv_gear_turn_text "$_scv_gear" "$_scv_core0/scripts/gear.sh" "${_scv_cg_tool:-}" "$_scv_gask" "${_scv_cg_un:-}" ) 2>/dev/null || true
  printf '\n'
 elif [[ -n "${_scv_light:-}" ]]; then
  # 가벼운 턴 — 한 줄 안내만. 이번 턴 표는 그대로 쓴다(편집 전 등록 검사가 그 표를 본다).
  if [[ -f "$_scv_mp_sh" ]]; then
    bash "$_scv_mp_sh" prompt --session "$_scv_sid0" --transcript "$_scv_tr0" --no-principle >/dev/null 2>&1 || true
  fi
  ( source "$CORE_HOME/scripts/lib/light-turn.sh" 2>/dev/null && scv_light_turn_line "$(_scv_read SCV_LANG | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]')" ) 2>/dev/null || true
  printf '\n'
 else   # 보통 턴(기어 턴 갈래를 이 가지 안에 둬, 가지의 if · elif 모양은 바뀌지 않는다)
  # 0.128.0+ — 진단(help.sh)은 이 훅에서 가장 오래 걸리는 일 가운데 하나이고 앞의 일들을 기다리지 않는다. 여기서 뒤로 띄우고 아래에서
  # 결과를 받는다 — 싣는 글과 차례는 그대로다. 임시 파일을 만들지 못하면 띄우지 않고 아래에서 전처럼 부른다.
  _scv_pj=""; _scv_pjo=""; _scv_pje=""
  if [[ -f "$CORE_HOME/scripts/help.sh" ]] && declare -F scv_force_banner >/dev/null 2>&1; then
    _scv_pjo="$(mktemp 2>/dev/null || printf '')"; _scv_pje="$(mktemp 2>/dev/null || printf '')"
    if [[ -n "$_scv_pjo" && -n "$_scv_pje" ]]; then
      bash "$CORE_HOME/scripts/help.sh" < /dev/null > "$_scv_pjo" 2> "$_scv_pje" &
      _scv_pj=$!
    else rm -f ${_scv_pjo:+"$_scv_pjo"} ${_scv_pje:+"$_scv_pje"} 2>/dev/null || true; fi
  fi
  # 0.97.0+ 가벼운 루프(SCV_LEAN_LOOP=on, 계획 lean-loop) — 모델이 등록 명령을 부르지 않는다: 종료 훅이 답 맨 위 인용으로 등록한다.
  _scv_lean="$(_scv_read SCV_LEAN_LOOP | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]')"
  [[ "$_scv_lean" == "on" ]] || _scv_lean="off"
  # v0.50.0+ — 종료 훅이 예약한 경고(답 모양 위반 등)를 한 번 싣고 지운다. 경고가 남은 턴에는 위의 규칙 글이 전문으로 실렸다.
  _scv_warn="$_scv_tdir/.help-warn"   # v0.65.0+ — 이 세션의 경고(다른 세션의 경고를 싣지 않는다)
  # v0.61.0+ — 이 컨텍스트에서 아직 가이드 원문을 안 읽었으면, 마지막으로 본 모델의 원문 경로 · 표시 명령을 싣는다.
  # 경고 파일을 지우기 전에 판단한다(가이드 경고가 이미 있으면 같은 내용이라 싣지 않는다). 어떤 실패도 아무것도 안 싣는다.
  _scv_guide_first=""
  # v0.62.0+: 이번 턴 표를 쓰므로 사람이 쓴 프롬프트가 있는 입력에서만 부른다 — 깨진 입력은 아무것도 쓰지 않는다.
  if [[ -f "$CORE_HOME/scripts/model-prompting.sh" && -n "$INPUT" ]] && command -v jq >/dev/null 2>&1 \
     && [[ "$(printf '%s' "$INPUT" | jq -r 'try (.prompt | type == "string" and length > 0) catch false' 2>/dev/null)" == "true" ]]; then
    _scv_psid="$(printf '%s' "$INPUT" | jq -r 'try (.session_id // empty)' 2>/dev/null || true)"
    # 상한 8KB(0.85.2+, 이전 4KB · 2KB): 등록 블록(약 1.6KB) · 첫 턴 가이드 안내 뒤에 낱말 목록 전문(약 2.7KB, 지문마다 한 번)이 잘리지 않게.
    _scv_guide_first="$(bash "$CORE_HOME/scripts/model-prompting.sh" prompt --session "$_scv_psid" --transcript "$_scv_tr0" 2>/dev/null | head -c 8192 || true)"
    # 가벼운 루프: 등록 명령을 부르지 않으니 쓰기 전 안전장치의 '이 세션에서 SCV 액션이 돌았다' 표시도 훅이 남긴다 — 액션을 부른 것과 같은 표시.
    # 없으면 계획 없는 첫 쓰기가 막힌다(헤드리스 비교 2026-11-20 에서 잡힘).
    if [[ "${_scv_lean:-off}" == "on" && -n "$_scv_psid" && -f "$SCRIPT_DIR/guard.sh" ]]; then
      jq -cn --arg s "$_scv_psid" --arg c "$PWD" '{session_id:$s,cwd:$c,tool_input:{skill:"scv:help"}}' 2>/dev/null \
        | SCV_GUARD_MODE=mint SCV_GUARD_SCRIPTS="$CORE_HOME/scripts" bash "$SCRIPT_DIR/guard.sh" >/dev/null 2>&1 || true
    fi
  fi
  # v0.65.0+ — 세션 자리를 쓰는 턴이면 공용 자리에 남은 경고(세션 id 를 모르던 종료가 남긴 것 · 업그레이드 전의 것)도 함께 싣는다 —
  # 주인이 없는 경고라 이 기능 전처럼 다음 사람 턴이 받는다.
  _scv_jd0="${SCV_JOURNAL_DIR:-scv/journal}"
  for _scv_wf in "$_scv_warn" "$_scv_jd0/.help-warn"; do
    [[ "$_scv_wf" == "$_scv_warn" || "$_scv_tdir" != "$_scv_jd0" ]] || continue
    # 세션 자리의 경고는 그 폴더와 .help-turns 가 링크가 아닐 때만 읽고 지운다.
    [[ "$_scv_wf" == "$_scv_jd0/.help-warn" ]] || { [[ ! -L "$_scv_jd0/.help-turns" && ! -L "$_scv_tdir" ]] || continue; }
    if [[ -f "$_scv_wf" && ! -L "$_scv_wf" ]]; then
      head -c 2048 "$_scv_wf" 2>/dev/null; printf '\n'
      rm -f "$_scv_wf" 2>/dev/null || true
    fi
  done
  # 0.104.0+ — 반복 알아채기(계획 gears-detect): 요청을 기록 폴더에 한 줄씩 쌓고, 지난 요청 · 기어 사전과 맞춰 본다. 겹칠 때만 알림
  # 한 줄이 실린다 — 맞는 기어가 있으면 그 기어를, 없고 비슷한 요청이 전에도 있었으면 기어로 만들지 묻게 한다. 겹치지 않는 턴에는 한 글자도
  # 더 싣지 않는다. 판정은 순수 함수(lib/gear.sh), 읽기 · 쓰기는 gear.sh detect. 끄기: 설정 SCV_GEAR_DETECT=off — 이 구간을 지운 훅과 출력이 같다.
  if [[ -f "$_scv_core0/scripts/gear.sh" && -n "$INPUT" ]] && command -v jq >/dev/null 2>&1 \
     && [[ "$(_scv_read SCV_GEAR_DETECT | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]')" != off ]]; then
    printf '%s' "$INPUT" | jq -r 'try (if (.prompt | type) == "string" then .prompt else "" end) catch ""' 2>/dev/null \
      | bash "$_scv_core0/scripts/gear.sh" detect --kind human --ask "${SCV_ASK_MODE:-$(_scv_read SCV_ASK_MODE)}" 2>/dev/null || true
  fi
  [[ -n "${_scv_guide_first//[[:space:]]/}" ]] && printf '%s\n\n' "$_scv_guide_first"
  [[ -n "$_scv_ltxt" && -n "${_scv_guide_first//[[:space:]]/}" ]] && printf '%s\n\n' "[SCV 지휘] 위 등록 · 가이드 읽기는 이 세션이 스스로 파일을 고칠 때만 한다. 에이전트에게 맡기는 턴이면 하지 않는다 — 맨 앞 [SCV 지휘] 규칙대로 바로 맡기고 한 줄로 끝낸다."
  _scv_emit_delegate
  # 쓰이지 않는 설정 알림(계획 20261130-wookiya1364-help-rewrite-only 7단계): 설정 파일에 없어진 설정 이름이 남아 있으면 한 줄로 한 번
  # 알린다 — 값은 오류 없이 무시되고 설정 파일은 바꾸지 않는다. 알린 이름들은 저널 폴더의 표시(.settings-retired)에 적어, 같은 이름으로는
  # 다시 알리지 않는다(표시를 못 남기면 알리지도 않는다 — 매 턴 되풀이하지 않게). 남은 이름이 없으면 한 글자도 싣지 않는다.
  if declare -F scv_settings_retired >/dev/null 2>&1; then
    _scv_rsf="${SCV_SETTINGS_FILE:-scv/scv_settings.json}"; _scv_rmk="${SCV_JOURNAL_DIR:-scv/journal}/.settings-retired"
    if [[ -f "$_scv_rsf" ]]; then
      _scv_rks="$(scv_settings_retired "$(head -c 65536 "$_scv_rsf" 2>/dev/null)" 2>/dev/null || true)"
      if [[ -n "$_scv_rks" && ! -L "$_scv_rmk" && "$(head -c 1024 "$_scv_rmk" 2>/dev/null | head -n 1)" != "$_scv_rks" ]] \
         && mkdir -p "${_scv_rmk%/*}" 2>/dev/null && printf '%s\n' "$_scv_rks" > "$_scv_rmk" 2>/dev/null; then
        scv_settings_retired_line "$_scv_rks"; printf '\n'
      fi
    fi
  fi
  if declare -F scv_force_banner >/dev/null 2>&1; then
    printf '%s\n' "$(scv_force_banner on)"
    # 점검이 실패하거나 없으면 진단 없이 지시만 간다. 막지 않는다.
    #
    # stderr 를 버리지 않는 것이 0.42.0 의 변경이다. 점검은 시작 줄에서 자동 갱신을
    # 부르고, 갱신이 일어나면 그 사실을 stderr 로 알린다. 예전에는 2>/dev/null 로
    # 통째로 버려서, 문서가 갱신됐는데도 화면에 아무 증거가 남지 않았다 — 그래서
    # 사용자가 sync 를 손으로 한 번 더 쳤다. 이제 받아서, 템플릿 갱신에 관한 줄만
    # 골라 지시 뒤·진단 앞에 싣는다. 고르는 일은 순수 함수가 한다.
    _scv_probe="$CORE_HOME/scripts/help.sh"
    _scv_note=""
    if [[ -f "$_scv_probe" ]]; then
      _scv_err=""; [[ -n "$_scv_pj" ]] || _scv_err="$(mktemp 2>/dev/null || printf '')"
      if [[ -n "$_scv_pj" ]]; then
        wait "$_scv_pj" 2>/dev/null || true
        _scv_diag="$(scv_force_trim_diagnosis < "$_scv_pjo" || true)"
        if declare -F scv_force_refresh_note >/dev/null 2>&1; then
          _scv_note="$(scv_force_refresh_note < "$_scv_pje" || true)"
        fi
        rm -f "$_scv_pjo" "$_scv_pje" 2>/dev/null || true
      elif [[ -n "$_scv_err" ]]; then
        _scv_diag="$(bash "$_scv_probe" 2>"$_scv_err" | scv_force_trim_diagnosis || true)"
        if declare -F scv_force_refresh_note >/dev/null 2>&1; then
          _scv_note="$(scv_force_refresh_note < "$_scv_err" || true)"
        fi
        rm -f "$_scv_err" 2>/dev/null || true
      else
        # mktemp 이 없는 환경 — 예전 동작 그대로. 보고는 못 싣지만 막지도 않는다.
        _scv_diag="$(bash "$_scv_probe" 2>/dev/null | scv_force_trim_diagnosis || true)"
      fi
      [[ -n "${_scv_note//[[:space:]]/}" ]] && printf '%s\n' "$_scv_note"
      # v0.49.0+ — 진단은 변동 시에만 전체, 아니면 한 줄. 표식은 scv/journal/.help-state(턴 수 · 진단 해시 · 맥락 지문).
      # 어떤 실패도 이전 동작(전체 진단)으로 떨어진다.
      _scv_hs_sh="$CORE_HOME/scripts/help-state.sh"; _scv_hs_lib="$CORE_HOME/scripts/lib/help-state.sh"
      _scv_diag_mode="full"
      if [[ -f "$_scv_hs_sh" && -f "$_scv_hs_lib" ]] && source "$_scv_hs_lib" 2>/dev/null; then
        _scv_sid=""
        if command -v jq >/dev/null 2>&1; then
          _scv_sid="$(printf '%s' "$INPUT" | jq -r 'try (.session_id // empty)' 2>/dev/null || true)"
        elif command -v python3 >/dev/null 2>&1; then
          _scv_sid="$(printf '%s' "$INPUT" | python3 -c 'import json,sys
try:
    d=json.load(sys.stdin); s=d.get("session_id",""); sys.stdout.write(s if isinstance(s,str) else "")
except Exception:
    pass' 2>/dev/null || true)"
        fi
        # 세션 번호가 없으면(호스트가 안 줌 · 입력이 JSON 이 아님) 표식을 건드리지 않는다 —
        # 아무 것도 쓰지 않고 이전 동작(전체 진단)으로 간다.
        if [[ -n "$_scv_sid" ]]; then
          bash "$_scv_hs_sh" prompt "$_scv_sid" >/dev/null 2>&1 || true
          _scv_dm="$(printf '%s' "$_scv_diag" | bash "$_scv_hs_sh" diag "$(date +%H:%M 2>/dev/null || printf '?')" 2>/dev/null || printf 'full')"
          [[ "$_scv_dm" == brief* ]] && _scv_diag_mode="brief" && _scv_diag_at="${_scv_dm#brief }"
        fi
      fi
      # 0.98.0+ — 코드 주석 없이 사전이 원본(SCV_CATALOG_SOURCE, 기본 on — 키가 없으면 on, 적힌 off 는 그대로)인데 아직 옮기지
      # 않았으면, 코드 주석을 사전으로 옮기고 지운 뒤 보고 한 줄을 싣는다(한 번만 — 사전 폴더의 SOURCE 표시). off 이거나 이미
      # 옮긴 프로젝트는 도구를 띄우지 않는다.
      if [[ ! -f scv/core/catalog/pure/SOURCE && "$(_scv_read SCV_CATALOG_SOURCE | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]')" != off && -f "$CORE_HOME/scripts/comments-migrate.sh" ]]; then
        bash "$CORE_HOME/scripts/comments-migrate.sh" auto --root "$PWD" 2>/dev/null | head -c 1024 || true
      fi
      if [[ "$_scv_diag_mode" == "brief" ]]; then
        printf '%s\n' "$(scv_hstate_brief_line "$_scv_diag_at")"
      else
        [[ -n "${_scv_diag//[[:space:]]/}" ]] && printf '%s\n' "$_scv_diag"
      fi
    fi
    printf '\n'
  fi
 fi   # /기어 턴이 아닌 보통 턴
else
  # 항상-켬이 꺼진 프로젝트 — 지시도 진단도 없지만 위임 블록은 자기 스위치대로.
  _scv_emit_delegate
fi
# ---------- /preflight -------------------------------------------------------

[[ -f "$JOURNAL_APPEND" ]] || exit 0
[[ -n "$INPUT" ]] || exit 0

PROMPT=""
if command -v jq >/dev/null 2>&1; then
  PROMPT="$(printf '%s' "$INPUT" | jq -r 'try (.prompt // empty)' 2>/dev/null || true)"
elif command -v python3 >/dev/null 2>&1; then
  PROMPT="$(printf '%s' "$INPUT" | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
    p = d.get("prompt", "")
    sys.stdout.write(p if isinstance(p, str) else "")
except Exception:
    pass' 2>/dev/null || true)"
fi
[[ -n "$PROMPT" ]] || exit 0   # invalid JSON or no prompt → quietly skip

printf '%s\n' "$PROMPT" | bash "$JOURNAL_APPEND" --speaker user >/dev/null 2>&1 || true
exit 0
