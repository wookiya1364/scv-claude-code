#!/usr/bin/env bash
# force-help.sh — 매 턴 프로젝트 상태를 미리 실어 보내는 preflight 의 문자열부.
#
# 이름의 유래는 "도움말 강제" 지만, 강제하는 것은 없다. 0.39.0 은 응답 종료 시점에 모델을 되돌려 세워 help 호출을
# 강제했고(답이 통째로 다시 생성돼 비쌌다), 0.41.0 ~ 0.109.0 은 매 턴 맨 앞에 "help 액션을 지금 호출하라" 지시 블록을
# 실었다 — 모델이 도움말을 건너뛰면 대화 기록이 끊겼기 때문이다. 대화 기록을 턴 끝 훅이 쓰게 되면서 그 블록과
# 스위치(SCV_FORCE_HELP)를 뺐다(계획 20261130-wookiya1364-help-rewrite-only). 남은 목적은 처음부터의 목적 하나다:
# "이 턴에 SCV 의 현재 상태가 들어와 있는 것" — 프롬프트 훅이 진단을 직접 싣는다.
#
# 여기 있는 것: 진단 잘라내기, 자동 갱신 보고 고르기, 표시줄, 위임 스위치와 위임 블록.
# 여기 없는 것: 파일 읽기·쓰기·표준출력·명령 실행. 전부 훅이 한다.

# @pure
# 역할: 표준입력 점검 출력에서 진단부터 끝까지만 남긴다(표지를 못 찾으면 전체 그대로)
# 종류: 다듬기
# 예: <<< $'no marker here' → "no marker here"
# 예: <<< $'intro\nCurrent project diagnosis\nstate ok\nLearn more\nlong text' → $'Current project diagnosis\nstate ok'
# 상태 점검 출력에서 진단부터 끝까지만 남긴다.
#
# 앞부분은 SCV 개요와 명령 목록이고 매 턴 글자 하나 다르지 않다 (실측 2,823바이트).
# 그것을 매 턴 실어 보내는 것은 같은 문장을 반복해서 사는 것과 같다. 뒤쪽 진단
# (실측 3,148바이트)만 이 턴에 대해 새로운 정보다.
#
# 표지를 못 찾으면 자르지 않고 전체를 돌려준다 — 점검 출력 형식이 바뀌었을 때
# 반쪽을 싣느니 많이 싣는 편이 낫다. 입력은 표준입력으로 받는다.
scv_force_trim_diagnosis() {
  # 전부 초기화한다 — 훅은 set -u 아래에서 돌고, 빈 채로 참조하면 그 자리에서 죽는다.
  # v0.51.0+: 훅에 싣는 진단은 본문 + "Recommended next action" 제목·밑줄·첫 내용 줄까지.
  # 그 뒤의 방법 설명과 "Learn more" 블록은 매 턴 같은 안내문이라 싣지 않는다 — 사용자가
  # 직접 부른 help.sh 출력은 이 함수를 지나지 않으므로 그대로다. 진단 제목이 없으면 입력 그대로.
  local all="" line="" out="" seen=0 reco=0
  while IFS= read -r line; do
    all="${all}${line}"$'\n'
    if [[ "$seen" == "0" && "$line" == *"Current project diagnosis"* ]]; then
      seen=1
    fi
    [[ "$seen" == "1" ]] || continue
    [[ "$line" == *"Learn more"* ]] && break
    if (( reco == 0 )); then
      out="${out}${line}"$'\n'
      [[ "$line" == *"Recommended next action"* ]] && reco=1
    elif (( reco == 1 )); then
      [[ -z "${line//[[:space:]]/}" ]] && continue
      out="${out}${line}"$'\n'
      [[ "$line" =~ ^[[:space:]]*[─-]+[[:space:]]*$ ]] || reco=2
    fi
  done
  if [[ "$seen" == "1" ]]; then printf '%s' "$out"; else printf '%s' "$all"; fi
}

# @pure
# 역할: 표준입력 점검 stderr 에서 템플릿 자동 갱신에 관한 줄(과 뒤따르는 DIRTY/WARN 줄)만 남긴다
# 종류: 고르기
# 예: <<< $'scv: template updated to 0.2.0\n  WARN a.md\nscv: settings created' → $'scv: template updated to 0.2.0\n  WARN a.md'
# 예: <<< $'unrelated line' → ""
# 자동 갱신 보고 고르기 — 점검 스크립트의 stderr 에서 템플릿 갱신에 관한 줄만 남긴다.
#
# 왜 필요한가: 갱신은 이미 자동으로 돈다. `scv_autosync` 가 도장을 비교해 다르면
# sync 를 직접 실행하고, 결과를 stderr 로 알린다. 그런데 훅이 점검 스크립트를
# 2>/dev/null 로 불러 그 보고를 통째로 버렸다. 갱신은 됐는데 화면에 아무 증거가
# 남지 않으니, 사용자는 "정말 됐나" 싶어 sync 를 손으로 한 번 더 친다. 이 함수가
# 그 증거를 돌려준다.
#
# 왜 전부 싣지 않는가: 같은 stderr 로 설정 파일 생성·비밀 파일·심볼릭 링크 같은
# 다른 보고도 나온다. 한 줄 문제를 고치려다 매 턴 그 전부를 쏟으면 preflight 블록의
# 신뢰가 무너진다. 그래서 고른 줄만 싣는다.
#
# 고르는 규칙은 두 줄이다 —
#   1. `scv: ` 로 시작하고 template 또는 workflow docs 를 말하는 줄만 남긴다.
#      템플릿 보고는 전부 둘 중 하나를 말하고, 설정 계열 보고는 둘 다 말하지 않는다.
#   2. 그 줄 바로 뒤에 붙는 들여쓴 DIRTY/WARN/UNKNOWN 줄은 부분 갱신의 본문이므로
#      함께 남긴다. 어느 파일이 거부됐는지가 그 줄에만 있다.
# 그 외의 줄에서는 남기기를 끈다 — 관계없는 보고가 뒤따라 새지 않게 한다.
#
# 입력은 표준입력, 출력은 0줄 또는 그 이상. 갱신할 것이 없으면 아무 것도 내지
# 않는다 — 침묵이 기본값이다.
scv_force_refresh_note() {
  local line="" out="" keep=0
  while IFS= read -r line; do
    case "$line" in
      "scv: "*)
        case "$line" in
          *template*|*TEMPLATE*|*"workflow docs"*) keep=1 ;;
          *)                                       keep=0 ;;
        esac
        ;;
      "  DIRTY"*|"  WARN"*|"  UNKNOWN"*) : ;;
      *) keep=0 ;;
    esac
    [[ "$keep" == "1" ]] && out="${out}${line}"$'\n'
  done
  printf '%s' "$out"
}

# @pure
# 역할: 준비가 켜져 있으면(on) 화면 표시줄 한 줄을 내고, 아니면 빈 값
# 종류: 조립
# 예: off → ""
# 예: on → "[SCV preflight] 이번 턴의 프로젝트 상태를 함께 실었다."
# 화면 표시줄 — 강제가 아니라 준비가 켜져 있다는 사실을 한 줄로.
# 인자: on|off. 사용자가 "되는지 안 되는지 구분이 안 간다" 고 한 것이 이 줄이 있는 이유이고,
# 되돌림을 걷어낸 뒤에도 그 요구는 그대로 남아 있으므로 이 줄도 남는다.
scv_force_banner() {
  [[ "${1:-off}" == "on" ]] || return 0
  printf '[SCV preflight] 이번 턴의 프로젝트 상태를 함께 실었다.'
}

# @pure
# 역할: 위임 스위치 값을 해석한다 — on 만 켜고 나머지는 모두 off
# 종류: 판정
# 예: on → "on"
# 예: '' → "off"
# 예: maybe → "off"
# 예: ' "ON" ' → "on"
# 위임 스위치 해석 — on 만 켠다 (v0.46.0+).
#
# 기존 스위치 셋은 "off 만 끈다" 다 — 기본이 켜짐이라 빈값은 on 이다. 이 스위치는
# 반대다: 켜면 매 턴 지시 블록이 하나 늘고 깊은 질문마다 배경 조사 비용이 붙으므로,
# 기본은 꺼짐이고 켜는 값은 on 뿐이다. 빈값·off·maybe·그 밖의 값은 전부 off.
# 그래서 "off 만 끈다" 스위치(lib/switch.sh)를 그대로 쓸 수 없고 — 그 함수는 빈값을 on 으로 본다 —
# 정규화 규칙(공백·따옴표 제거, 대소문자는 case)만 같게 가져온다.
scv_delegate_switch() {
  local v="${1:-}"
  v="${v//[[:space:]]/}"
  v="${v//\"/}"
  v="${v//\'/}"
  case "$v" in
    [Oo][Nn]) printf 'on'  ;;
    *)        printf 'off' ;;
  esac
}

# @pure
# 역할: 위임 스위치가 켜진 프로젝트에 싣는 고정 지시 블록(깊은 질문은 배경 조사로)을 낸다 — 인자 없음
# 종류: 조립
# 예: → $'[SCV delegate] 깊은 질문은 배경 조사로 (SCV_DELEGATE_EFFORT=on).\n- 답은 지금, 세션 그대로 한다. 세션의 노력 단계는 SCV 가 건드리지 않는다.\n- 질문이 깊으면 — 여러 파일을 읽거나 검증이 필요하면 — 호스트에 배경 조사\n  에이전트 scv-investigator 가 있을 때 그것에 넘기고, 답에 "깊은 결과가\n  뒤따른다" 고 한 줄 적는다. 에이전트가 없으면 그냥 답한다.\n- 조사 결과의 전문은 scv/raw/YYYYMMDD-research-주제.md 로 남기게 하고,\n  알림에는 요약만 받는다 — 알림 본문은 잘린다.\n- 위임 도구가 호출별 노력 단계를 지원하면 깊이에 맞춰 고른다. 지원하지\n  않으면 세션 그대로 배경 실행한다.\n- 결과가 도착하면 raw 파일 경로와 요약 한 줄을 답에 적는다(대화 기록은 턴 끝 훅이 남긴다).\n- 얕은 질문은 위임하지 않는다. 끄는 법: scv/scv_settings.json SCV_DELEGATE_EFFORT=off.'
# 위임 블록 — 스위치가 켜진 프로젝트에서만 매 턴 실리는 지시 (v0.46.0+).
#
# 세션의 노력 단계(effort)는 사용자 것이라 SCV 가 낮추지도 높이지도 않는다 —
# 모델(0.45.0)과 같은 원칙이다. 대신 깊은 질문만 배경 조사에 넘긴다: 답은 지금
# 세션 그대로 나가고, 깊은 결과는 파일로 남아 뒤따른다. 결과를 파일로 남기게 하는
# 이유는 배경 작업의 완료 알림 본문이 잘리기 때문이다(실측 약 4.5천 자).
#
# 호스트 중립: 여기에는 호스트 이름도, 단계 이름도 없다. 단계 이름과 "깊이별로
# 어느 단계를 고르는지" 는 래퍼가 싣는 조사 에이전트 정의에만 적는다. 12줄 이내 —
# 훅 출력 상한 80줄에 기존 블록 셋이 57줄이다.
scv_delegate_block() {
  printf '%s\n' "[SCV delegate] 깊은 질문은 배경 조사로 (SCV_DELEGATE_EFFORT=on)."
  printf '%s\n' "- 답은 지금, 세션 그대로 한다. 세션의 노력 단계는 SCV 가 건드리지 않는다."
  printf '%s\n' "- 질문이 깊으면 — 여러 파일을 읽거나 검증이 필요하면 — 호스트에 배경 조사"
  printf '%s\n' "  에이전트 scv-investigator 가 있을 때 그것에 넘기고, 답에 \"깊은 결과가"
  printf '%s\n' "  뒤따른다\" 고 한 줄 적는다. 에이전트가 없으면 그냥 답한다."
  printf '%s\n' "- 조사 결과의 전문은 scv/raw/YYYYMMDD-research-주제.md 로 남기게 하고,"
  printf '%s\n' "  알림에는 요약만 받는다 — 알림 본문은 잘린다."
  printf '%s\n' "- 위임 도구가 호출별 노력 단계를 지원하면 깊이에 맞춰 고른다. 지원하지"
  printf '%s\n' "  않으면 세션 그대로 배경 실행한다."
  printf '%s\n' "- 결과가 도착하면 raw 파일 경로와 요약 한 줄을 답에 적는다(대화 기록은 턴 끝 훅이 남긴다)."
  printf '%s'   "- 얕은 질문은 위임하지 않는다. 끄는 법: scv/scv_settings.json SCV_DELEGATE_EFFORT=off."
}
