#!/usr/bin/env bash
# Read the wrapper-supplied host profile as data. Never source or eval it.

_SCV_HOST_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_SCV_HOST_CORE_ROOT="$(cd "$_SCV_HOST_LIB_DIR/../.." && pwd)"
SCV_HOST_PROFILE="${SCV_HOST_PROFILE:-$_SCV_HOST_CORE_ROOT/host-profile.env}"

SCV_HOST_PROFILE_API="1"
SCV_HOST_ID="neutral"
SCV_HOST_LABEL="Claude Code"
SCV_ACTION_TEMPLATE="action:{action}"
SCV_ARGUMENT_STYLE="argv-array"
SCV_STATE_INDEX="SCV.md"
SCV_LEGACY_STATE_INDEXES=""
SCV_ROOT_ENV="CLAUDE_PLUGIN_ROOT"
SCV_GRAPH_SKILL_PATHS=""
SCV_UPDATE_OWNER="adapter"
SCV_MODEL_POLICY_OWNER="adapter"
# 0.59.0+ 선택 키: 래퍼가 싣는 모델별 프롬프팅 가이드 폴더(코어 루트 기준 상대 경로 또는 절대 경로). 비면 기능이 조용하다.
SCV_PROMPTING_GUIDES=""
# 0.63.0+ 선택 키: 사람이 아니라 호스트가 보낸 입력(배경 작업 완료 알림 등)을 감싸는 태그 이름들, 공백으로 나눔.
# 입력이 이 태그 블록과 공백만으로 이뤄지면 자동 입력 — 새 턴을 열지 않는다(lib/model-prompting.sh scv_mp_prompt_kind).
# 비면 모든 입력이 사람 입력.
SCV_AUTO_PROMPT_TAGS=""
# 0.64.0+ 선택 키: 사용자에게 고르게 하는 호스트의 선택지 도구 이름(contracts/choices.md). 비면 결정은 지금처럼 번호 표로 묻는다.
SCV_CHOICE_TOOL=""
# 0.64.0+ 선택 키: 선택지 도구가 없는 실행(사람이 답할 수 없는 헤드리스 등)을 알리는 환경 조건 "이름=값". 그 환경 변수가
# 그 값이면 이 실행에서는 도구가 없는 것과 같다(choice-gate.sh). 비면 조건 없음.
SCV_CHOICE_OFF_WHEN=""
# 0.65.0+ 선택 키: 모델이 실행하는 셸 명령에 이 세션 id 를 담아 주는 환경 변수 이름(훅 입력의 session_id 와 같은 값). 모델이 직접
# 부르는 명령(등록 · help)이 --session 없이도 자기 세션 자리를 찾는다. 비면 가장 최근 사람 턴의 세션으로 간다.
SCV_SESSION_ENV=""
# 0.65.0+ 선택 키: 호스트가 자동 입력의 태그 블록 앞 · 뒤에 붙이는 글 — 머리(맨 앞 한 줄의 시작)와 끝 안내문(마지막 닫는 태그 뒤의
# 시작). 예: 다른 세션이 보낸 메시지. 그 둘을 걷어 낸 나머지가 SCV_AUTO_PROMPT_TAGS 블록뿐이면 자동 입력이다. 비면 걷어 내지 않는다.
SCV_AUTO_PROMPT_PREFIX=""
SCV_AUTO_PROMPT_SUFFIX=""
# 0.68.0+ 선택 키: 실사용 보고(show-real-report.sh)의 판정자 명령 — 코어 루트 기준 상대 경로 또는 절대 경로의 bash 스크립트. 표준입력으로
# 질문 글을 받아 모델의 답 글을 표준출력에 내고, 못 하면 0 이 아닌 종료 코드. 어떤 모델을 도구 없이 · SCV 를 끈 채 부를지는 래퍼 몫이다.
# 비면 판정자가 없어, 규칙만으로 못 가린 턴은 보고에 '판정 못 한 턴'으로 센다.
SCV_JUDGE_COMMAND=""
# 0.68.0+ 선택 키: 선택지 도구 호출을 호스트가 사람에게 보이기 전에 거절했을 때 그 결과 글의 시작(예: 보기 수가 모자란 호출). 실사용
# 보고는 결과가 오류이고 이 글로 시작하는 확인 창을 묻기로 세지 않는다 — 사람이 보고 닫은 창(거절 표시 없음)은 물은 것으로 센다.
# 비면 가르지 않는다(모든 확인 창을 물은 것으로 센다).
SCV_CHOICE_REJECTED_PREFIX=""
# 0.72.2+ 선택 키: deck 엔진(DeckUI) 폴더 — 코어 루트 기준 상대 경로('..' · 절대 경로는 거절). 코어 루트 바로 아래 DeckUI 가
# 없을 때만 쓴다(lib/deck-source.sh). 클로드 래퍼는 스킬이 플러그인 최상위에서 돌아 코어 사본 안 엔진을 가리킨다. 비면 코어 루트 아래.
SCV_DECKUI_DIR=""
# 0.75.0+ 선택 키: 계획 단계가 바뀔 때(시작 · 끝 · 막힘) 알리는 호스트 도구 이름. 있으면 구현 중인 계획이 있는 턴에
# 매 턴 훅이 한 줄로 알린다(scripts/step-report.sh). 비면 아무 일 없다.
SCV_STEP_TOOL=""
# 0.87.0+ 선택 키: 단계 보고 도구를 주는 모드(대시보드)가 켜졌는지 알 수 있는 호스트 설정 파일(~ 허용)과 그 안의 켜짐 표시 글.
# 둘 다 있고 파일에 표시가 있으면, 구현 중인 계획에서 파일을 바꾼 턴은 SCV_STEP_TOOL 호출이 있어야 끝난다(scripts/turn-check.sh).
# 비면 강제하지 않는다 — 진행은 계획 파일의 진행 줄로만 남고, 대시보드는 그 줄로 단계를 센다.
SCV_STEP_TOOL_ON_FILE=""
SCV_STEP_TOOL_ON_MARK=""
# 0.101.0+ 선택 키: 그림(흐름도 · 구성 그림 · 차트)을 그리는 호스트 도구 이름. 있으면 매 턴 글의 "글 대신 그림" 구절이 그 도구를
# 이름으로 말하고(contracts/writing.md 10), 턴 끝 검사가 그 턴의 호출 수를 센다. 비면 화살표 한 줄 · 표로 대신하라고 싣는다.
SCV_DRAW_TOOL=""
# 0.89.0+ 선택 키: 호스트의 세션 기록(매 턴 훅이 넘기는 대화 기록 파일)에서 그 턴의 effort 값을 담는 JSON 키 이름. 있으면
# 권장 effort 요청(scripts/model-prompting.sh prompt)이 기록의 마지막 "<키>":"<값>" 을 지금 값으로 읽는다. 비면 도움말이
# 받은 값(--effort)만 쓰고, 그것도 없으면 묻지 않는다.
SCV_EFFORT_LOG_KEY=""
# 0.124.0+ 선택 키: 뒤에서 도는 하위 에이전트를 띄우는 호스트 도구 이름. 있으면 지휘 방식(설정 SCV_LEAD, 기본 켜짐)이 돈다 —
# 계획의 단계를 이 도구로 띄운 에이전트가 하고, 이 세션은 말을 받아 보낸다(scripts/lead.sh). 비면 지휘 방식의 글과 검사가 하나도 없다.
SCV_LEAD_AGENT_TOOL=""
# 0.124.0+ 선택 키 둘(지휘 방식의 전용 세션 기준): 뒤에서 도는 에이전트에게 막을 화면 조작 도구의 이름들(쉼표로 나눔, 끝의 * 는
# "그 앞 글로 시작") — 에이전트의 그 호출은 첫 번째에서 거절되고 그 범위는 전용 세션에 맡기라는 글이 실린다. 그리고 세션을 여는
# 호스트 도구 이름 — 있으면 그 글이 이 도구로 전용 세션을 열라고 하고, 비면 이 세션이 직접 하라고 한다. 둘 다 비면 그 검사와 글이 없다.
SCV_LEAD_SCREEN_TOOLS=""
SCV_LEAD_SESSION_TOOL=""

_scv_profile_assign() {
  local key="$1" value="$2"
  case "$key" in
    SCV_HOST_PROFILE_API) SCV_HOST_PROFILE_API="$value" ;;
    SCV_HOST_ID) SCV_HOST_ID="$value" ;;
    SCV_HOST_LABEL) SCV_HOST_LABEL="$value" ;;
    SCV_ACTION_TEMPLATE) SCV_ACTION_TEMPLATE="$value" ;;
    SCV_ARGUMENT_STYLE) SCV_ARGUMENT_STYLE="$value" ;;
    SCV_STATE_INDEX) SCV_STATE_INDEX="$value" ;;
    SCV_LEGACY_STATE_INDEXES) SCV_LEGACY_STATE_INDEXES="$value" ;;
    SCV_ROOT_ENV) SCV_ROOT_ENV="$value" ;;
    SCV_GRAPH_SKILL_PATHS) SCV_GRAPH_SKILL_PATHS="$value" ;;
    SCV_UPDATE_OWNER) SCV_UPDATE_OWNER="$value" ;;
    SCV_MODEL_POLICY_OWNER) SCV_MODEL_POLICY_OWNER="$value" ;;
    SCV_PROMPTING_GUIDES) SCV_PROMPTING_GUIDES="$value" ;;
    SCV_AUTO_PROMPT_TAGS) SCV_AUTO_PROMPT_TAGS="$value" ;;
    SCV_CHOICE_TOOL) SCV_CHOICE_TOOL="$value" ;;
    SCV_CHOICE_OFF_WHEN) SCV_CHOICE_OFF_WHEN="$value" ;;
    SCV_SESSION_ENV) SCV_SESSION_ENV="$value" ;;
    SCV_AUTO_PROMPT_PREFIX) SCV_AUTO_PROMPT_PREFIX="$value" ;;
    SCV_AUTO_PROMPT_SUFFIX) SCV_AUTO_PROMPT_SUFFIX="$value" ;;
    SCV_JUDGE_COMMAND) SCV_JUDGE_COMMAND="$value" ;;
    SCV_CHOICE_REJECTED_PREFIX) SCV_CHOICE_REJECTED_PREFIX="$value" ;;
    SCV_DECKUI_DIR) SCV_DECKUI_DIR="$value" ;;
    SCV_STEP_TOOL) SCV_STEP_TOOL="$value" ;;
    SCV_STEP_TOOL_ON_FILE) SCV_STEP_TOOL_ON_FILE="$value" ;;
    SCV_STEP_TOOL_ON_MARK) SCV_STEP_TOOL_ON_MARK="$value" ;;
    SCV_DRAW_TOOL) SCV_DRAW_TOOL="$value" ;;
    SCV_EFFORT_LOG_KEY) SCV_EFFORT_LOG_KEY="$value" ;;
    SCV_LEAD_AGENT_TOOL) SCV_LEAD_AGENT_TOOL="$value" ;;
    SCV_LEAD_SCREEN_TOOLS) SCV_LEAD_SCREEN_TOOLS="$value" ;;
    SCV_LEAD_SESSION_TOOL) SCV_LEAD_SESSION_TOOL="$value" ;;
  esac
}

_scv_profile_unquote() {
  local value="$1"
  if [[ ${#value} -ge 2 ]]; then
    if [[ "${value:0:1}" == "'" && "${value: -1}" == "'" ]] \
      || [[ "${value:0:1}" == '"' && "${value: -1}" == '"' ]]; then
      value="${value:1:${#value}-2}"
    fi
  fi
  printf '%s\n' "$value"
}

scv_host_profile_load() {
  [[ -f "$SCV_HOST_PROFILE" ]] || return 0
  local line key value
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -z "$line" || "$line" == \#* ]] && continue
    key="${line%%=*}"
    value="$(_scv_profile_unquote "${line#*=}")"
    _scv_profile_assign "$key" "$value"
  done < "$SCV_HOST_PROFILE"
}

scv_action_ref() {
  local action="$1"
  printf '%s\n' "${SCV_ACTION_TEMPLATE//\{action\}/$action}"
}

scv_state_index_path() {
  local scv_dir="${1:-scv}" legacy candidate
  candidate="$scv_dir/$SCV_STATE_INDEX"
  if [[ -f "$candidate" ]]; then
    printf '%s\n' "$candidate"
    return 0
  fi
  while IFS= read -r legacy; do
    [[ -n "$legacy" ]] || continue
    candidate="$scv_dir/$legacy"
    if [[ -f "$candidate" ]]; then
      scv_state_index_is_pointer "$candidate" && continue
      printf '%s\n' "$candidate"
      return 0
    fi
  done < <(printf '%s\n' "$SCV_LEGACY_STATE_INDEXES" | tr '|' '\n')
  printf '%s\n' "$scv_dir/$SCV_STATE_INDEX"
}

scv_state_index_is_pointer() {
  local file="$1"
  grep -qxF '<!-- SCV:HOST-POINTER target=SCV.md -->' "$file" 2>/dev/null
}

scv_state_index_broken_pointers() {
  local scv_dir="${1:-scv}"
  local canonical="$scv_dir/$SCV_STATE_INDEX"
  local candidate legacy
  [[ -f "$canonical" ]] && return 0
  while IFS= read -r legacy; do
    [[ -n "$legacy" ]] || continue
    candidate="$scv_dir/$legacy"
    if [[ -f "$candidate" ]] && scv_state_index_is_pointer "$candidate"; then
      printf '%s -> %s (missing)\n' "$candidate" "$canonical"
    fi
  done < <(printf '%s\n' "$SCV_LEGACY_STATE_INDEXES" | tr '|' '\n')
}

scv_state_index_conflicts() {
  local scv_dir="${1:-scv}"
  local canonical="$scv_dir/$SCV_STATE_INDEX"
  local baseline="" candidate legacy
  if [[ -f "$canonical" ]] && ! scv_state_index_is_pointer "$canonical"; then
    baseline="$canonical"
  fi
  while IFS= read -r legacy; do
    [[ -n "$legacy" ]] || continue
    candidate="$scv_dir/$legacy"
    [[ -f "$candidate" ]] || continue
    scv_state_index_is_pointer "$candidate" && continue
    if [[ -z "$baseline" ]]; then
      baseline="$candidate"
    elif ! cmp -s "$baseline" "$candidate"; then
      printf '%s <> %s\n' "$baseline" "$candidate"
    fi
  done < <(printf '%s\n' "$SCV_LEGACY_STATE_INDEXES" | tr '|' '\n')
}

# SCV_GRAPH_SKILL_PATHS (deprecated 0.51.0): still accepted from wrappers, ignored — the docs graph is built by scripts/graph.sh.

scv_host_profile_load
