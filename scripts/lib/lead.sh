#!/usr/bin/env bash
# lib/lead.sh — 지휘 세션의 순수함수. 이 세션은 말을 받아 보내고, 계획의 단계는 뒤에서 도는 하위 에이전트가 한다.
#
# 여기는 판단과 글만 있다. 파일 · 시각 · 설정을 읽고 장부에 쓰는 일은 scripts/lead.sh(입구)가 한다.
#
# 지휘 장부 한 줄(탭 9칸, 빈 칸은 "-"):
#   종류  시각(초)  세션  에이전트  계획  단계 묶음  범위 또는 일  증거  메모
# 종류: launch(띄움) · forward(전달) · report(끝 보고) · stop(멈춤 보고) · shown(보여 줌) · permit(허가) ·
#       refuse(거절) · close(닫음) · use(허가를 씀) · adopt(비운 뒤의 새 세션이 앞 세션의 장부를 이어받음 — 메모 칸에 앞 세션) ·
#       grant(지울 허가 — 사람의 삭제 요청이 곧 허가다. 파일 하나에 한 줄, 일 칸에 프로젝트 안의 파일 경로, 메모 칸에 받은 말) ·
#       made(에이전트가 일하다 새 계획을 만듦 — 계획 칸에 그 계획 폴더 이름. 에이전트 하나 · 계획 하나에 한 줄. 상태는 바꾸지 않는다) ·
#       resume(다시 맡김 — 본 세션이 이미 띄운 에이전트에게 말을 보냄. 끝난 에이전트도 다시 도는 에이전트가 된다. 메모 칸에 말의 제목)
# resume 줄의 일 칸: resumed(끝난 에이전트를 깨움) · queued(도는 에이전트에게 감) · routed(넘기는 명령 · 허가의 글 — 이미 적힌 말이라 세지 않는다).
# end 줄의 일 칸: auto(끝 훅이 적음 — 한 에이전트가 다시 돌면 끝날 때마다 한 줄. 훅이 끊겨 빠진 줄은 fill-ends 가 뒤에 적는다 — 시각은 실제로 끝난 때다).
# forward 줄의 일 칸: add(추가) · change(변경) · delete(삭제) — 일하는 중에 온 말의 갈래. 메모 칸에 받은 말.
# 지울 허가를 쓴 줄: use, 일 칸에 "grant", 메모 칸에 그 파일(다른 허가의 일 이름과 섞이지 않는다).
#
# 장부에서 읽어 낸 상태 줄:
#   worker  에이전트  계획  묶음  범위  띄운 시각  running|shown      도는 에이전트
#   wait    에이전트  일  계획  묶음                                  사람의 답을 기다리는 일(look = 결과 확인)
#   permit  에이전트  일                                              받았고 아직 쓰지 않은 허가
#   closed  계획  번호                                            마지막으로 닫힌 단계
#   grant   에이전트  파일                                            받았고 아직 쓰지 않은 지울 허가(파일 하나에 한 번)
#
# 훅은 맥 기본 bash 3.2 로도 돈다 — 연관 배열 · mapfile · ${v,,} 을 쓰지 않는다.

# 명령을 조각으로 나누는 함수(scv_tc_shell_segments)는 scv_lead_irreversible_kind 만 쓴다. 매 턴 도는 길(입구의 turn 등)은
# SCV_LEAD_LIGHT 를 두어 그 파일을 읽지 않는다 — 읽는 데만 CPU 약 5 ms 가 든다.
# shellcheck source=turn-check.sh
[[ -n "${SCV_LEAD_LIGHT:-}" ]] || declare -F scv_tc_shell_segments >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/turn-check.sh"

# @pure
# 역할: 계획의 단계를 에이전트에게 맡길지 정한다 — 스위치가 켜져 있고 호스트에 뒤에서 도는 에이전트 도구가 있고 남은 단계가 2개 이상일 때만 맡긴다
# 종류: 판정/lead
# 예: on Agent 3 → "delegate"
# 예: off Agent 3 → "direct"
# 예: on "" 3 → "direct"
# 예: on Agent 1 → "direct"
scv_lead_should_delegate() {
  local sw="${1:-}" tool="${2:-}" count="${3:-}"
  [[ "$sw" != "off" && -n "$tool" && "$count" =~ ^[0-9]+$ ]] || { printf 'direct'; return 0; }
  if [[ "$count" -ge 2 ]]; then printf 'delegate'; else printf 'direct'; fi
}

# @pure
# 역할: 쉼표로 이은 단계 번호들을 묶음 이름으로 줄인다 — 하나씩 이어진 번호면 "처음-끝", 아니면 받은 그대로
# 종류: 변환/lead
# 예: "4,5,6" → "4-6"
# 예: "4,5,7" → "4,5,7"
# 예: "8" → "8"
# 예: "" → ""
scv_lead_bundle_name() {
  local list="${1:-}" rest n prev="" first="" run=1 count=0
  rest="$list"
  while [[ -n "$rest" ]]; do
    n="${rest%%,*}"
    if [[ "$rest" == *,* ]]; then rest="${rest#*,}"; else rest=""; fi
    [[ "$n" =~ ^[0-9]+$ ]] || { printf '%s' "$list"; return 0; }
    if [[ "$count" -eq 0 ]]; then first="$n"; elif [[ "$((10#$n))" -ne "$((10#$prev + 1))" ]]; then run=0; fi
    prev="$n"; count=$((count + 1))
  done
  if [[ "$count" -ge 2 && "$run" -eq 1 ]]; then printf '%s-%s' "$first" "$prev"; else printf '%s' "$list"; fi
}

# @pure
# 역할: 묶음 이름("4-6" · "4,5,7")을 단계 번호들로 편다 — 빈칸으로 이어 낸다
# 종류: 변환/lead
# 예: "4-6" → "4 5 6"
# 예: "4,5,7" → "4 5 7"
# 예: "10" → "10"
# 예: "1-2,5" → "1 2 5"
# 예: "" → ""
scv_lead_bundle_numbers() {
  local rest="${1:-}" out="" part a z
  while [[ -n "$rest" ]]; do
    part="${rest%%,*}"
    if [[ "$rest" == *,* ]]; then rest="${rest#*,}"; else rest=""; fi
    if [[ "$part" =~ ^([0-9]+)-([0-9]+)$ ]]; then
      a=$((10#${BASH_REMATCH[1]})); z=$((10#${BASH_REMATCH[2]}))
      [[ "$((z - a))" -le 500 ]] || z=$((a + 500))
      while [[ "$a" -le "$z" ]]; do out="$out $a"; a=$((a + 1)); done
    elif [[ "$part" =~ ^[0-9]+$ ]]; then
      out="$out $((10#$part))"
    fi
  done
  printf '%s' "${out# }"
}

# @pure
# 역할: 남은 단계 번호들을 에이전트 한 명에게 줄 묶음으로 나눈다 — 한 줄에 한 묶음, 크기가 숫자가 아니면 3
# 종류: 고르기/lead
# 예: "4 5 6 7 8 9 10" 3 → $'4-6\n7-9\n10'
# 예: "4 5 7 8" 3 → $'4,5,7\n8'
# 예: "1 2 3 4" many → $'1-3\n4'
# 예: "" 3 → ""
scv_lead_bundles() {
  local nums="${1:-}" size="${2:-}" n cur="" count=0 out=""
  local -a arr
  [[ "$size" =~ ^[1-9][0-9]*$ ]] || size=3
  nums="${nums//$'\n'/ }"
  read -ra arr <<< "$nums"
  for n in ${arr[@]+"${arr[@]}"}; do
    [[ "$n" =~ ^[0-9]+$ ]] || continue
    if [[ "$count" -eq 0 ]]; then cur="$n"; else cur="$cur,$n"; fi
    count=$((count + 1))
    if [[ "$count" -eq "$size" ]]; then
      [[ -n "$out" ]] && out="$out"$'\n'
      out="$out$(scv_lead_bundle_name "$cur")"; cur=""; count=0
    fi
  done
  if [[ -n "$cur" ]]; then
    [[ -n "$out" ]] && out="$out"$'\n'
    out="$out$(scv_lead_bundle_name "$cur")"
  fi
  printf '%s' "$out"
}

# @pure
# 역할: 단계 줄("번호<탭>표시<탭>글")에서 아직 끝나지 않은 단계의 번호를 빈칸으로 이어 낸다
# 종류: 고르기/lead
# 예: $'1\tdone\tA\n2\t\tB\n3\tdoing\tC' → "2 3"
# 예: $'1\tdone\tA' → ""
# 예: "" → ""
scv_lead_remaining() {
  local rows="${1:-}" line num mark out=""
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    num="${line%%$'\t'*}"; mark="${line#*$'\t'}"; mark="${mark%%$'\t'*}"
    [[ "$num" =~ ^[0-9]+$ && "$mark" != "done" ]] || continue
    out="$out $num"
  done <<< "$rows"
  printf '%s' "${out# }"
}

# @pure
# 역할: 계획 글에서 "## 이름" 절의 본문만 꺼낸다 — 다음 "## " 줄 앞까지, 앞뒤의 빈 줄은 뺀다
# 종류: 꺼내기/lead
# 예: $'## A\n\n- x\n\n- y\n\n## B\n- z' "A" → $'- x\n\n- y'
# 예: $'## A\n- x' "C" → ""
# 예: "" "A" → ""
scv_lead_plan_section() {
  local text="${1:-}" name="${2:-}" line in_sec=0 out="" pend=""
  [[ -n "$name" ]] || return 0
  while IFS= read -r line; do
    if [[ "$line" == "## "* ]]; then
      in_sec=0
      if [[ "$line" == "## $name" || "$line" == "## $name "* ]]; then in_sec=1; fi
      continue
    fi
    [[ "$in_sec" -eq 1 ]] || continue
    if [[ -z "${line//[[:space:]]/}" ]]; then
      [[ -n "$out" ]] && pend="$pend"$'\n'
      continue
    fi
    [[ -n "$out" ]] && out="$out"$'\n'
    out="$out$pend$line"; pend=""
  done <<< "$text"
  printf '%s' "$out"
}

# @pure
# 역할: 에이전트에게 줄 글을 만든다 — 계획의 지킬 것 · 끝 조건 · 맡은 묶음의 단계 줄에, 단계 신호는 review 까지 · 단계마다 증거 · 사람에게 묻지 않기 · 되돌릴 수 없는 일 앞에서 멈추기 · 물음이 생겼을 때 할 일(묻기 모드대로)을 붙인다
# 종류: 조립/lead
# 예: "- g" "- x" $'1\t\ta\n2\t\tb' "2" ends "p" "" → $'계획 p 의 2단계를 맡는다. 아래가 계약이다.\n\n[지킬 것]\n- g\n\n[끝 조건]\n- x\n\n[맡은 단계]\n2. b\n\n[일하는 규칙]\n- 맡은 단계만 한다. 다른 단계와 범위 밖 파일은 건드리지 않는다.\n- 단계마다 사람이 볼 수 있는 증거(그림 · 영상 · 페이지)를 계획 폴더의 evidence/ 에 남긴다. 소스 파일은 증거가 아니다.\n- 단계 신호는 review 까지만 보낸다. done 은 지휘 세션이 증거를 연 뒤에 보낸다.\n- 사람에게 묻지 않는다. 선택 창도 띄우지 않는다.\n- 되돌릴 수 없는 일(PR · 푸시 · 릴리스 · 지우기) 앞에서는 하지 말고 멈추고 보고한다 — 허가는 지휘 세션이 사람에게 받는다.\n- [SCV 지휘 · 추가] 로 시작하는 말을 받으면: 하던 단계를 마친 뒤 이어서 한다.\n- [SCV 지휘 · 변경] · [SCV 지휘 · 삭제] 로 시작하는 말을 받으면: 하던 일을 내려놓고 그것부터 한 뒤 하던 일로 돌아간다. 삭제의 말에 적힌 파일은 지울 허가를 받은 것이다 — 그 파일만 rm 으로 하나씩 지운다(다른 파일 · 다른 지우기는 멈추고 보고한다).\n- [SCV 지휘 · …] 로 받은 일을 마치면 받은 글의 끝에 적힌 끝 명령을 그대로 한 번 실행한다 — 그 일이 끝났음을 지휘 기록에 적는 명령이다.\n- 결정할 물음이 생기면 추천 보기로 계속하고 끝 보고에 적는다(무엇을 왜 골랐는지).\n- 끝 보고에는 한 일 · 단계별 증거 파일 · 확인 못 한 것을 적는다.'
# 예: "" "" "" "" all "p" "" → ""
scv_lead_brief() {
  local guard="${1:-}" exitc="${2:-}" rows="${3:-}" bundle="${4:-}" mode="${5:-}" slug="${6:-}" tool="${7:-}"
  local nums line num rest steps="" ask signal
  nums=" $(scv_lead_bundle_numbers "$bundle") "
  [[ "$nums" != "  " ]] || return 0
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    num="${line%%$'\t'*}"; rest="${line#*$'\t'}"; rest="${rest#*$'\t'}"
    [[ "$nums" == *" $num "* ]] || continue
    [[ -n "$steps" ]] && steps="$steps"$'\n'
    steps="$steps$num. $rest"
  done <<< "$rows"
  if [[ "$mode" == "all" ]]; then
    ask="- 결정할 물음이 생기면 멈추고 물음과 보기를 보고한다 — 지휘 세션이 사람에게 묻고 답을 그대로 전달한다."
  else
    ask="- 결정할 물음이 생기면 추천 보기로 계속하고 끝 보고에 적는다(무엇을 왜 골랐는지)."
  fi
  signal="- 단계 신호는 review 까지만 보낸다. done 은 지휘 세션이 증거를 연 뒤에 보낸다."
  [[ -n "$tool" ]] && signal="- 단계 신호는 $tool 도구로 doing 과 review 까지만 보낸다. done 은 지휘 세션이 증거를 연 뒤에 보낸다."
  printf '%s\n\n' "계획 $slug 의 ${bundle}단계를 맡는다. 아래가 계약이다."
  printf '[지킬 것]\n%s\n\n' "$guard"
  printf '[끝 조건]\n%s\n\n' "$exitc"
  printf '[맡은 단계]\n%s\n\n' "$steps"
  printf '[일하는 규칙]\n'
  printf '%s\n' "- 맡은 단계만 한다. 다른 단계와 범위 밖 파일은 건드리지 않는다."
  printf '%s\n' "- 단계마다 사람이 볼 수 있는 증거(그림 · 영상 · 페이지)를 계획 폴더의 evidence/ 에 남긴다. 소스 파일은 증거가 아니다."
  printf '%s\n' "$signal"
  printf '%s\n' "- 사람에게 묻지 않는다. 선택 창도 띄우지 않는다."
  printf '%s\n' "- 되돌릴 수 없는 일(PR · 푸시 · 릴리스 · 지우기) 앞에서는 하지 말고 멈추고 보고한다 — 허가는 지휘 세션이 사람에게 받는다."
  printf '%s\n' "- [SCV 지휘 · 추가] 로 시작하는 말을 받으면: 하던 단계를 마친 뒤 이어서 한다."
  printf '%s\n' "- [SCV 지휘 · 변경] · [SCV 지휘 · 삭제] 로 시작하는 말을 받으면: 하던 일을 내려놓고 그것부터 한 뒤 하던 일로 돌아간다. 삭제의 말에 적힌 파일은 지울 허가를 받은 것이다 — 그 파일만 rm 으로 하나씩 지운다(다른 파일 · 다른 지우기는 멈추고 보고한다)."
  printf '%s\n' "- [SCV 지휘 · …] 로 받은 일을 마치면 받은 글의 끝에 적힌 끝 명령을 그대로 한 번 실행한다 — 그 일이 끝났음을 지휘 기록에 적는 명령이다."
  printf '%s\n' "$ask"
  printf '%s' "- 끝 보고에는 한 일 · 단계별 증거 파일 · 확인 못 한 것을 적는다."
}

# @pure
# 역할: 에이전트를 띄운 글에서 맡긴 계획 이름과 단계 묶음을 찾아 낸다 — 계획 목록의 이름이 맡긴 꼴로 적힌 첫 자리만 본다: "계획 이름" · "계획: 이름" · "scv/promote/이름" 이거나, 이름 바로 뒤에 "의 4~6단계"가 온다. 단계는 그 이름 바로 뒤의 것만("4~6단계" · "4 · 6단계" · "7단계", 없으면 -). 스쳐 나온 이름과 다른 자리의 "N단계"는 맡은 것이 아니다. 맡긴 꼴이 없거나 단계가 없으면 기록 명령 꼴("이름 --step 10")을 본다 — 그런 계획이 하나뿐이면 그 계획과 단계, 둘 이상이거나 맡긴 꼴의 계획과 다르면 정하지 않는다(아무것도 내지 않는다)
# 종류: 꺼내기/lead
# 예: "준비한다. 기록: progress 20261215-a-b --step 10" "20261215-a-b" → $'20261215-a-b\t10'
# 예: "20261215-a-b --step 1 또는 20261215-c-d --step 2" $'20261215-a-b\n20261215-c-d' → ""
# 예: "계획 scv/promote/20261215-a-b 의 4~6단계를 끝까지" "20261215-a-b" → $'20261215-a-b\t4-6'
# 예: "20261215-a-b 의 7단계" $'20261215-a\n20261215-a-b' → $'20261215-a-b\t7'
# 예: "계획 20261215-c-d 의 4 · 6단계. 참고: 20261130-a-long-name/PROMPTS.md" $'20261130-a-long-name\n20261215-c-d' → $'20261215-c-d\t4,6'
# 예: "계획: 20261215-a-b. 끝나면 7단계를 알린다" "20261215-a-b" → $'20261215-a-b\t-'
# 예: "장부에 made(20261215-a-b) 줄이 있고 화면에는 7단계라고 나온다" "20261215-a-b" → ""
# 예: "그림 경로를 찾아라" "20261215-a-b" → ""
scv_lead_launch_guess() {
  local text="${1:-}" slugs="${2:-}" s best="" at=-1 pos rest seg before after steps found="" named
  local given='(계획[[:space:]]*(:|：)?[[:space:]]*(`|"|“)?|scv/promote/)$'
  local told='^(/|`|"|”)*[[:space:]]*(의[[:space:]]*)?([0-9]+([[:space:]]*(·|,|~|-)[[:space:]]*[0-9]+)*)[[:space:]]*단계'
  [[ -n "$text" && -n "$slugs" ]] || return 0
  while IFS= read -r s; do
    [[ -n "$s" && "$text" == *"$s"* ]] || continue
    rest="$text"; before=""; pos=0
    while [[ "$rest" == *"$s"* ]]; do
      seg="${rest%%"$s"*}"; pos=$((pos + ${#seg}))
      (( at < 0 || pos < at )) || break
      rest="${rest#*"$s"}"; after="${rest:0:60}"; before="$before$seg"
      (( ${#before} <= 40 )) || before="${before:${#before}-40}"
      steps=""
      if [[ "$after" != [A-Za-z0-9_-]* ]]; then
        if [[ "$after" =~ $told ]]; then steps="${BASH_REMATCH[3]//[[:space:]]/}"; steps="${steps//·/,}"; steps="${steps//\~/-}"
        elif [[ "$before" =~ $given ]]; then steps="-"; fi
      fi
      if [[ -n "$steps" ]]; then best="$s"; at=$pos; found="$steps"; break; fi
      before="$before$s"; pos=$((pos + ${#s}))
    done
  done <<< "$slugs"
  if [[ -z "$found" || "$found" == "-" ]]; then
    named="$(scv_lead_step_names "$text" "$slugs")"
    if [[ -z "$best" ]]; then
      [[ "$named" == *$'\n'* ]] || printf '%s' "$named"
      return 0
    fi
    if [[ -n "$named" ]]; then
      found=""
      while IFS=$'\t' read -r s steps; do [[ "$s" != "$best" ]] || found="$steps"; done <<< "$named"
      [[ -n "$found" ]] || return 0
    fi
  fi
  printf '%s\t%s' "$best" "$found"
}

# @pure
# 역할: 글에서 기록 명령 꼴("이름 --step 번호", 사이에 "--state doing" 같은 다른 값이 있어도 된다)로 적힌 계획을 모두 모아 "계획<탭>단계" 줄로 낸다 — 한 계획의 단계가 여럿이면 쉼표로 잇는다. 번호가 없는 보기("--step <번호>")와 이름이 더 긴 다른 계획은 세지 않는다
# 종류: 꺼내기/lead
# 예: "기록: progress 20261215-a-b --step 10" "20261215-a-b" → $'20261215-a-b\t10'
# 예: "20261215-a-b --state doing --step 3 · 20261215-c-d --step=1 · 20261215-a-b --step 4" $'20261215-a-b\n20261215-c-d' → $'20261215-a-b\t3,4\n20261215-c-d\t1'
# 예: "progress 20261215-a-b --step <번호>" "20261215-a-b" → ""
# 예: "계획 20261215-a-b 의 4단계" "20261215-a-b" → ""
scv_lead_step_names() {
  local text="${1:-}" slugs="${2:-}" s rest after steps out=""
  local cmd='^(`|"|”|'\'')*([[:space:]]+--[a-z]+([[:space:]]+|=)[^[:space:]-][^[:space:]]*)*[[:space:]]+--step([[:space:]]+|=)([0-9]+)'
  [[ -n "$slugs" && "$text" == *--step* ]] || return 0
  while IFS= read -r s; do
    [[ -n "$s" ]] || continue
    rest="$text"; steps=""
    while [[ "$rest" == *"$s"* ]]; do
      rest="${rest#*"$s"}"; after="${rest:0:120}"
      [[ "$after" =~ $cmd ]] || continue
      case ",$steps," in *",${BASH_REMATCH[5]},"*) ;; *) steps="$steps${steps:+,}${BASH_REMATCH[5]}" ;; esac
    done
    [[ -z "$steps" ]] || out="$out${out:+$'\n'}$s"$'\t'"$steps"
  done <<< "$slugs"
  printf '%s' "$out"
}

# @pure
# 역할: 본 세션이 에이전트에게 보낸 말에서 장부에 적을 것을 꺼낸다 — "에이전트<탭>갈래<탭>제목". 갈래는 넘기는 명령 · 허가를 전하는 글이면 routed(이미 적힌 말이다), 끝난 에이전트를 깨웠으면 resumed, 도는 에이전트에게 갔으면 queued. 제목이 없으면 글의 첫 줄. 보내지 못했거나 받은 에이전트를 모르면 아무것도 내지 않는다
# 종류: 꺼내기/lead
# 예: true A1 builder yes "시험도 고쳐라" "시험까지" → $'A1\tresumed\t시험까지'
# 예: true "" A1 "" $'- 시험도 고쳐라\n둘째 줄' "" → $'A1\tqueued\t시험도 고쳐라'
# 예: true A1 A1 yes "[SCV 지휘 · 추가] 하던 단계를 마친 뒤 이어서 한다: 색" "색" → $'A1\trouted\t색'
# 예: false A1 A1 yes "말" "제목" → ""
# 예: true "" "" "" "말" "제목" → ""
scv_lead_message_fact() {
  local ok="${1:-}" agent="${2:-}" to="${3:-}" woke="${4:-}" text="${5:-}" title="${6:-}" way="queued" note
  [[ -n "$agent" ]] || agent="$to"
  [[ "$ok" == "true" && -n "$agent" ]] || return 0
  [[ -z "$woke" ]] || way="resumed"
  case "$text" in "[SCV 지휘"*|"허가됨("*) way="routed" ;; esac
  note="$(scv_lead_end_note "${title:-$text}")"
  [[ "$note" != "auto" ]] || note="-"
  printf '%s\t%s\t%s' "$agent" "$way" "$note"
}

# @pure
# 역할: 장부의 줄들에서 한 에이전트가 마지막으로 띄워질 때 맡은 계획과 단계 묶음을 "계획<탭>묶음"으로 꺼낸다 — 지금 돌지 않아도 낸다. 띄움 줄이 없으면 빈 글
# 종류: 꺼내기/lead
# 예: $'launch\t1\ts1\tA\tP\t4-6\t일\t-\tauto\nend\t2\ts1\tA\tP\t4-6\tauto\t-\t끝' A → $'P\t4-6'
# 예: $'launch\t1\ts1\tA\tP\t4-6\t일\t-\tauto' B → ""
# 예: "" A → ""
scv_lead_given() {
  local rows="${1:-}" agent="${2:-}" T=$'\t' out="" kind time session who plan steps rest
  [[ -n "$agent" ]] || return 0
  while IFS="$T" read -r kind time session who plan steps rest; do
    [[ "$kind" == "launch" && "$who" == "$agent" ]] && out="$plan$T$steps"
  done <<< "$rows"
  printf '%s' "$out"
}

# @pure
# 역할: 에이전트가 방금 끝났을 때 장부에 적을 끝을 "계획<탭>묶음<탭>까닭"으로 정한다 — 띄움 줄이 있는 에이전트면 끝날 때마다 적는다(다시 맡긴 뒤의 끝도). 바로 앞의 끝 뒤로 아무 일이 없고 까닭도 같으면 같은 끝이 두 번 온 것이고, 이미 닫힌 에이전트의 끝도 적지 않는다
# 종류: 판정/lead
# 예: $'launch\t1\ts1\tA\tP\t4\t일\t-\tauto' A "- 끝냄" → $'P\t4\t끝냄'
# 예: $'launch\t1\ts1\tA\tP\t4\t일\t-\tauto\nend\t2\ts1\tA\tP\t4\tauto\t-\t끝냄' A "끝냄" → ""
# 예: $'launch\t1\ts1\tA\tP\t4\t일\t-\tauto\nend\t2\ts1\tA\tP\t4\tauto\t-\t끝냄' A "또 끝냄" → $'P\t4\t또 끝냄'
# 예: $'launch\t1\ts1\tA\tP\t4\t일\t-\tauto\nend\t2\ts1\tA\tP\t4\tauto\t-\t끝냄\nresume\t3\ts1\tA\tP\t4\tresumed\t-\t말' A "끝냄" → $'P\t4\t끝냄'
# 예: $'launch\t1\ts1\tA\tP\t4\t일\t-\tauto\nclose\t2\ts1\tA\tP\t4\t-\t-\t-' A "끝냄" → ""
# 예: "" A "끝냄" → ""
scv_lead_end_fact() {
  local rows="${1:-}" agent="${2:-}" T=$'\t' given why last="" said="" kind time session who plan steps what evid note
  given="$(scv_lead_given "$rows" "$agent")"
  [[ -n "$given" ]] || return 0
  while IFS="$T" read -r kind time session who plan steps what evid note; do
    [[ "$who" == "$agent" ]] || continue
    case "$kind" in launch|resume|forward|end|close) last="$kind"; said="$note" ;; esac
  done <<< "$rows"
  why="$(scv_lead_end_note "${3:-}")"
  [[ "$last" != "close" && ! ( "$last" == "end" && "$said" == "$why" ) ]] || return 0
  printf '%s\t%s' "$given" "$why"
}

# @pure
# 역할: 장부의 줄들에서 한 에이전트가 마지막으로 일을 받은 시각(띄움 · 다시 맡김 · 전달 줄 가운데 가장 늦은 것)을 꺼낸다. 없으면 빈 글
# 종류: 꺼내기/lead
# 예: $'launch\t10\ts1\tA\tP\t4\t일\t-\tauto\nresume\t30\ts1\tA\tP\t4\tresumed\t-\t말\nend\t40\ts1\tA\tP\t4\tauto\t-\t끝' A → "30"
# 예: $'launch\t10\ts1\tA\tP\t4\t일\t-\tauto' B → ""
# 예: "" A → ""
scv_lead_given_at() {
  local rows="${1:-}" agent="${2:-}" T=$'\t' top="" kind time session who rest
  [[ -n "$agent" ]] || return 0
  while IFS="$T" read -r kind time session who rest; do
    [[ "$who" == "$agent" && "$time" =~ ^[0-9]{1,12}$ ]] || continue
    case "$kind" in launch|resume|forward) [[ -n "$top" && "$time" -le "$top" ]] || top="$time" ;; esac
  done <<< "$rows"
  printf '%s' "$top"
}

# @deterministic
# 역할: 에이전트 기록 파일의 끝부분(JSON 줄들)을 보고, 그 에이전트가 정말 끝나 있으면 "끝난 시각(초)"과 다음 줄부터 마지막 말을 낸다. 끝났다고 보는 때: 마지막 말이 스스로 마친 글(end_turn)이고, 그 뒤에 새 말 · 되돌림 · 새 부름이 없고, 마지막으로 일을 받은 시각보다 뒤이고, 끝난 지 60초가 넘었다(끝 훅이 아직 대조하는 중일 수 있다). 하나라도 아니거나 모르면 아무것도 내지 않는다. 받는 값은 끝부분 · 지금 시각 · 마지막으로 일을 받은 시각
# 종류: 판정/lead
# 예: '{"type":"assistant","timestamp":"1970-01-01T00:00:20.5Z","message":{"stop_reason":"end_turn","content":[{"type":"text","text":"끝냄"}]}}' 100 10 → $'20\n끝냄'
# 예: '{"type":"assistant","timestamp":"1970-01-01T00:00:20.5Z","message":{"stop_reason":"end_turn","content":[{"type":"text","text":"끝냄"}]}}' 70 10 → ""
# 예: '{"type":"assistant","timestamp":"1970-01-01T00:00:20.5Z","message":{"stop_reason":"end_turn","content":[{"type":"text","text":"끝냄"}]}}' 100 30 → ""
# 예: '{"type":"assistant","timestamp":"1970-01-01T00:00:20Z","message":{"stop_reason":"tool_use","content":[{"type":"text","text":"고친다"}]}}' 100 10 → ""
# 예: "" 100 10 → ""
scv_lead_left_end() {
  local tail="${1:-}" now="${2:-}" given="${3:-}"
  [[ "$tail" == *'"end_turn"'* && "$now" =~ ^[0-9]{1,12}$ && "$given" =~ ^[0-9]{1,12}$ ]] || return 0
  # 마지막 말 뒤에 붙어도 되는 것은 훅의 결과(막은 것은 빼고)와 앱의 갈무리뿐이다 — 모르는 것이 있으면 끝났다고 하지 않는다
  printf '%s\n' "$tail" | jq -Rrs --arg now "$now" --arg given "$given" '
    [split("\n")[] | fromjson? | objects] as $all
    | ([range(0; $all | length) | select($all[.].type == "assistant" or $all[.].type == "user")] | last) as $i
    | select($i != null) | $all[$i] as $word
    | select(all($all[$i + 1:][]; .type == "attachment" and ((.attachment.type? // "") | tostring
        | . == "prompt_snapshot" or . == "deferred_tools_record" or (startswith("hook_") and (contains("block") | not)))))
    | select($word.type == "assistant" and $word.message.stop_reason? == "end_turn")
    | ([$word.message.content[]? | objects | select(.type == "text") | .text | strings] | last // "") as $said
    | select($said != "")
    | ($word.timestamp | strings | sub("\\.[0-9]+"; "") | fromdateiso8601) as $at
    | select(([$at, ($given | tonumber) + 1] | max) == $at and ([($now | tonumber), $at + 61] | max) == ($now | tonumber))
    | "\($at)\n\(if $said[2000:] != "" then $said[0:1000] + "\n" + $said[-1000:] else $said end)"' 2>/dev/null || true
}

# @deterministic
# 역할: 지휘 장부의 줄들에서 아직 닫히지 않은 채 끝난 에이전트(단계를 맡고, 마지막 줄이 끝남인 것)를 "left<탭>에이전트<탭>계획<탭>단계<탭>마지막으로 일을 받은 시각<탭>끝난 시각<탭>끝 글"로, 그 끝 뒤에 같은 계획에 새로 띄워져 이미 끝난 에이전트를 "next<탭>앞 에이전트<탭>에이전트<탭>끝난 시각<탭>끝 글"로 바로 밑에 낸다. 임시 계획과, 마지막 말이 다 마친 말이 아닌 끝(증거 칸이 said:…)은 내지 않는다
# 종류: 꺼내기/lead
# 예: $'launch\t1\ts1\tA\tP\t4\t일\t-\tauto\nend\t2\ts1\tA\tP\t4\tauto\tsaid:ask\t안을 그림' → ""
# 예: $'launch\t1\ts1\tA\tP\t4\t일\t-\tauto\nend\t2\ts1\tA\tP\t4\tauto\t-\t다 함\nlaunch\t3\ts1\tB\tP\t-\t일\t-\tauto\nend\t5\ts1\tB\tP\t-\tauto\t-\t이어서 함' → $'left\tA\tP\t4\t1\t2\t다 함\nnext\tA\tB\t5\t이어서 함'
# 예: $'launch\t1\ts1\tA\tP\t4\t일\t-\tauto\nend\t2\ts1\tA\tP\t4\tauto\t-\t다 함\nresume\t3\ts1\tA\tP\t4\tresumed\t-\t더' → ""
# 예: $'launch\t1\ts1\tA\tP\t4\t일\t-\tauto\nend\t2\ts1\tA\tP\t4\tauto\t-\t다 함\nclose\t3\ts1\tA\tP\t4\t-\t-\t-' → ""
# 예: $'launch\t1\ts1\tA\tP\t-\t일\t-\tauto\nend\t2\ts1\tA\tP\t-\tauto\t-\t다 함' → ""
# 예: "" → ""
scv_lead_left_scopes() {
  [[ "${1:-}" == *$'end\t'* ]] || return 0
  printf '%s\n' "$1" | LC_ALL=C awk -F'\t' '
    $4 == "" || $4 == "-" { next }
    $1 == "launch" { if (!($4 in plan)) order[++n] = $4; plan[$4] = $5; steps[$4] = $6; from[$4] = $2 }
    $1 == "launch" || $1 == "resume" || $1 == "forward" { given[$4] = $2 }
    $1 ~ /^(launch|resume|forward|report|stop|block|end|close)$/ { last[$4] = $1 }
    $1 == "end" || $1 == "close" { at[$4] = $2 }
    $1 == "end" { note[$4] = $9; said[$4] = $8 }
    END {
      for (i = 1; i in order; i++) {
        a = order[i]
        if (last[a] != "end" || said[a] ~ /^said:/ || steps[a] !~ /[0-9]/ || plan[a] == "" || plan[a] == "-" || plan[a] ~ /^temp-/) continue
        print "left\t" a "\t" plan[a] "\t" steps[a] "\t" given[a] "\t" at[a] "\t" note[a]
        for (j = 1; j in order; j++) {
          b = order[j]
          if (b == a || plan[b] != plan[a] || (from[b] - at[a]) ~ /^-/ || (last[b] != "end" && last[b] != "close")) continue
          print "next\t" a "\t" b "\t" at[b] "\t" note[b]
        }
      }
    }'
}

# @deterministic
# 역할: 에이전트 기록 파일의 줄들(JSON)에서 그 계획의 단계 기록이 정말 적힌 것(기록 명령이 낸 PROGRESS 줄)을 "시각(초)<탭>단계<탭>상태" 줄로 낸다 — 상태는 doing · done · review · blocked. 명령만 부르고 적히지 않은 것과 다른 계획의 기록은 세지 않는다
# 종류: 꺼내기/lead
# 예: '{"type":"user","timestamp":"1970-01-01T00:00:20.5Z","message":{"content":[{"type":"tool_result","content":"PROGRESS: P (4단계 review: 다 함)"}]}}' P → $'20\t4\treview'
# 예: '{"type":"user","timestamp":"1970-01-01T00:00:20.5Z","message":{"content":[{"type":"tool_result","content":"PROGRESS: Q (4단계 review: 다 함)"}]}}' P → ""
# 예: "" P → ""
scv_lead_step_records() {
  [[ "${1:-}" == *"PROGRESS: "* && -n "${2:-}" ]] || return 0
  printf '%s\n' "$1" | jq -Rr --arg plan "$2" '
    fromjson? | objects | select(.type == "user")
    | (.timestamp | strings | sub("\\.[0-9]+"; "") | fromdateiso8601) as $at
    | .message.content[]? | objects | select(.type == "tool_result") | .content
    | if type == "string" then . else ([.[]? | objects | .text // empty | strings] | join("\n")) end
    | split("\n")[] | select(startswith("PROGRESS: "))
    | capture("^PROGRESS: (?\u003cname\u003e[^ ]+) \\((?\u003cstep\u003e[0-9]+)[a-z]?단계 (?\u003cstate\u003edoing|done|review|blocked):")
    | select((.name | sub("/PLAN\\.md$"; "") | sub("/$"; "") | split("/") | last) == $plan)
    | "\($at)\t\(.step)\t\(.state)"' 2>/dev/null || true
}

# @pure
# 역할: 끝난 에이전트의 맡은 단계가 계획에는 "시작"이나 없음으로 남아 있을 때, 그 일에 "끝" 기록이 있었는지 본다(그 뒤에 남이 다시 연 단계다) — 단계마다 계획에서 끝이거나, 그 에이전트가 마지막에 스스로 끝으로 적었거나, 그 에이전트가 끝난 뒤 다른 에이전트가 마지막에 끝으로 적었어야 한다. 시작 · 확인 기다림 기록은 끝이 아니다. 모두 그러면 까닭 한 줄, 하나라도 아니면 아무것도 내지 않는다. 계획이 이미 다 끝이어도 내지 않는다(닫을 것이 없다). 받는 값은 맡은 단계 번호들(빈칸으로 이음) · 계획의 단계 상태 줄 · 그 에이전트의 기록 줄 · 뒤에 온 에이전트들의 기록 줄("에이전트<탭>시각<탭>단계<탭>상태")
# 종류: 판정/lead
# 예: "4" $'4\t시작' $'20\t4\tdoing' $'B\t30\t4\tdone' → "4단계의 끝은 B 가 적음"
# 예: "4" $'4\t시작' $'20\t4\tdone' "" → "4단계의 끝을 스스로 적음"
# 예: "4" $'4\t시작' $'20\t4\tdoing' $'B\t30\t4\tdoing' → ""
# 예: "4" $'4\t시작' $'20\t4\treview' "" → ""
# 예: "4" $'4\t확인 기다림' $'20\t4\tdone' "" → ""
# 예: "4" $'4\t시작' "" $'B\t30\t4\tdone\nB\t40\t4\tdoing' → ""
# 예: "4 5" $'4\t시작\n5\t없음' $'20\t4\tdone' "" → ""
# 예: "4" $'4\t막힘' $'20\t4\tdone' $'B\t30\t4\tdone' → ""
# 예: "4" $'4\t시작' "" $'B\t30\t4\tdone\nC\t40\t4\tblocked' → ""
# 예: "4" $'4\t끝' "" "" → ""
scv_lead_scope_over() {
  local steps="${1:-}" states="${2:-}" own="${3:-}" next="${4:-}" T=$'\t' n row state mine who a b c d out=""
  for n in $steps; do
    state=""; mine=""; who=""
    while IFS="$T" read -r a b; do [[ "$a" != "$n" ]] || state="$b"; done <<< "$states"
    case "$state" in 끝) continue ;; 시작|없음) ;; *) return 0 ;; esac
    while IFS="$T" read -r a b c; do [[ "$b" != "$n" ]] || mine="$c"; done <<< "$own"
    # 에이전트마다 그 단계의 마지막 기록만 본다: 끝으로 적으면 그 이름을 두고, 같은 이가 다시 열면 지운다
    while IFS="$T" read -r a b c d; do
      [[ "$c" == "$n" ]] || continue
      [[ "$d" != "blocked" ]] || return 0
      if [[ "$d" == "done" ]]; then who="$a"; elif [[ "$who" == "$a" ]]; then who=""; fi
    done <<< "$next"
    if [[ "$mine" == "done" ]]; then row="${n}단계의 끝을 스스로 적음"
    elif [[ -n "$who" ]]; then row="${n}단계의 끝은 $who 가 적음"
    else return 0; fi
    out="$out${out:+ · }$row"
  done
  printf '%s' "$out"
}

# @deterministic
# 역할: 계획 이름 없이 띄운 에이전트를 넣을 임시 계획의 이름(temp-<날짜>-<번호>)을 정한다 — 장부에서 그날의 가장 큰 번호를 보고, 그 번호에 든 에이전트가 한도보다 적으면 그 번호, 한도에 닿았으면 다음 번호, 그날의 것이 없으면 1번. 날짜(2026-12-16 모양)가 그 모양이 아니면 아무것도 내지 않는다
# 종류: 판정/lead
# 예: "" 2026-12-16 10 → "temp-20261216-1"
# 예: $'launch\t1\ts1\tA\ttemp-20261216-1\t-\t일\t-\tauto' 2026-12-16 10 → "temp-20261216-1"
# 예: $'launch\t1\ts1\tA\ttemp-20261216-1\t-\t일\t-\tauto' 2026-12-16 1 → "temp-20261216-2"
# 예: $'launch\t1\ts1\tA\ttemp-20261216-3\t-\t일\t-\tauto' 2026-12-17 1 → "temp-20261217-1"
# 예: "" "" 10 → ""
scv_lead_temp_plan() {
  local rows="${1:-}" day="${2:-}" max="${3:-10}" n=1
  # 숫자 여덟 자리로 받지 않는다 — 사전 검사가 이 예를 다른 함수에도 넣어 보는데, 큰 수를 횟수로 받는 함수가 끝없이 돈다(2026-12-16).
  [[ "$day" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || return 0
  day="${day//-/}"
  [[ "$max" =~ ^[1-9][0-9]*$ ]] || max=10
  if [[ "$rows" == *$'\t'"temp-$day-"* ]]; then
    n="$(printf '%s\n' "$rows" | LC_ALL=C awk -F'\t' -v head="temp-$day-" -v max="$max" '
      $1 == "launch" && index($5, head) == 1 {
        k = substr($5, length(head) + 1)
        if (k !~ /^[0-9]+$/) next
        k += 0
        if (!((k, $4) in seen)) { seen[k, $4] = 1; count[k]++ }
        if ((k > top + 0)) top = k
      }
      END { top += 0; if (top == 0) top = 1; if ((count[top] >= max)) top++; print top }')"
  fi
  printf 'temp-%s-%s' "$day" "${n:-1}"
}

# @deterministic
# 역할: 지휘 장부의 줄에서 임시 계획뿐인 에이전트의 자취를 거른다 — 임시 계획(temp-<날짜>-<번호>)의 줄과, 마지막 띄움이 임시 계획인 에이전트가 만든 새 계획의 줄을 뺀다. 이어받은 줄만 남으면 아무것도 내지 않는다(임시 계획은 창에 보이기 위한 것이라 매 턴 글 · 범위 · 막기를 바꾸지 않는다)
# 종류: 고르기/lead
# 예: $'launch\t1\ts1\tA\tP\t1-3\t-\t-\t-' → $'launch\t1\ts1\tA\tP\t1-3\t-\t-\t-'
# 예: $'launch\t1\ts1\tA\tP\t1-3\t-\t-\t-\nlaunch\t2\ts1\tB\ttemp-20261216-1\t-\t일\t-\tauto\nmade\t3\ts1\tB\tp-new\t-\t-\t-\t-' → $'launch\t1\ts1\tA\tP\t1-3\t-\t-\t-'
# 예: $'launch\t1\ts1\tB\ttemp-20261216-1\t-\t일\t-\tauto\nlaunch\t2\ts1\tB\tP\t2\t-\t-\t-' → $'launch\t2\ts1\tB\tP\t2\t-\t-\t-'
# 예: $'launch\t1\ts1\tB\ttemp-20261216-1\t-\t일\t-\tauto\nadopt\t2\ts2\t-\t-\t-\t-\t-\ts1' → ""
# 예: "" → ""
scv_lead_real_rows() {
  local rows="${1:-}" T=$'\t'
  # 임시 계획의 줄이 없으면 거를 것이 없다 — 매 턴 도는 길이므로 아무것도 띄우지 않고 끝낸다.
  if [[ "$rows" != *"${T}temp-"* ]]; then printf '%s' "$rows"; return 0; fi
  printf '%s\n' "$rows" | LC_ALL=C awk -F'\t' '
    function loose(plan,   p) { return split(plan, p, "-") == 3 && p[1] == "temp" && p[2] ~ /^[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]$/ && p[3] ~ /^[0-9]+$/ }
    $0 == "" { next }
    $1 == "launch" { last[$4] = loose($5) }
    { line[++n] = $0; kind[n] = $1; who[n] = $4; drop[n] = loose($5) }
    END {
      for (i = 1; ((i <= n)); i++) {
        if (drop[i]|| (kind[i] == "made" && last[who[i]])) continue
        kept[++m] = line[i]; if (kind[i] != "adopt") real = 1
      }
      if (real) for (i = 1; ((i <= m)); i++) printf "%s%s", (i == 1 ? "" : "\n"), kept[i]
    }'
}

# @pure
# 역할: 지휘 장부의 줄 종류 이름을 장부에 쓰는 영문 이름으로 맞춘다 — 한글 이름도 받고, 모르는 이름이면 아무것도 내지 않는다
# 종류: 변환/lead
# 예: "띄움" → "launch"
# 예: "끝 보고" → "report"
# 예: forward → "forward"
# 예: "넘긴 일 끝" → "finish"
# 예: "에이전트 끝남" → "end"
# 예: "화면 조작 막음" → "block"
# 예: "새 계획" → "made"
# 예: "다시 맡김" → "resume"
# 예: "맞춰짐" → "matched"
# 예: whatever → ""
scv_lead_kind() {
  case "${1:-}" in
    launch|"띄움") printf 'launch' ;;
    forward|"전달") printf 'forward' ;;
    report|"끝 보고") printf 'report' ;;
    stop|"멈춤 보고") printf 'stop' ;;
    shown|"보여 줌") printf 'shown' ;;
    permit|"허가") printf 'permit' ;;
    refuse|"거절") printf 'refuse' ;;
    close|"닫음") printf 'close' ;;
    grant|"지울 허가") printf 'grant' ;;
    finish|"넘긴 일 끝") printf 'finish' ;;
    end|"에이전트 끝남") printf 'end' ;;
    block|"화면 조작 막음") printf 'block' ;;
    made|"새 계획") printf 'made' ;;
    resume|"다시 맡김") printf 'resume' ;;
    unmatched|"안 맞음") printf 'unmatched' ;;
    matched|"맞춰짐") printf 'matched' ;;
    use|adopt) printf '%s' "$1" ;;
  esac
  return 0
}

# @pure
# 역할: 지휘 장부에 덧붙일 한 줄을 만든다 — 탭으로 나눈 9칸, 빈 칸은 "-", 칸 안의 탭과 줄바꿈은 빈칸으로. 모르는 종류면 아무것도 내지 않는다
# 종류: 조립/lead
# 예: "띄움" 100 s1 A P 4-6 "계획 P 의 4-6단계" "" "" → $'launch\t100\ts1\tA\tP\t4-6\t계획 P 의 4-6단계\t-\t-'
# 예: forward 1 s1 A P 4-6 "" "" $'a\tb\nc' → $'forward\t1\ts1\tA\tP\t4-6\t-\t-\ta b c'
# 예: whatever 1 s1 A P 4-6 "" "" "" → ""
scv_lead_ledger_row() {
  local kind v out
  kind="$(scv_lead_kind "${1:-}")"
  [[ -n "$kind" ]] || return 0
  out="$kind"
  shift
  for v in "${1:-}" "${2:-}" "${3:-}" "${4:-}" "${5:-}" "${6:-}" "${7:-}" "${8:-}"; do
    v="${v//$'\t'/ }"; v="${v//$'\n'/ }"; v="${v//$'\r'/ }"
    [[ -n "$v" ]] || v="-"
    out="$out"$'\t'"$v"
  done
  printf '%s' "$out"
}

# @pure
# 역할: 장부의 줄들에서 이 도구 부름이 허가를 쓴 줄(use)만 뺀다 — 한 부름을 두 번 검사해도 허가는 한 번만 쓴 것이 된다. 부름 번호가 없으면 그대로다
# 종류: 고르기/lead
# 예: $'permit\t1\ts1\tA\tP\t1\tpush\t-\t됨\nuse\t2\ts1\tA\t-\t-\tpush\tc1\t-' c1 → $'permit\t1\ts1\tA\tP\t1\tpush\t-\t됨'
# 예: $'use\t2\ts1\tA\t-\t-\tpush\tc1\t-' c2 → $'use\t2\ts1\tA\t-\t-\tpush\tc1\t-'
# 예: $'use\t2\ts1\tA\t-\t-\tpush\t-\t-' "" → $'use\t2\ts1\tA\t-\t-\tpush\t-\t-'
scv_lead_rows_before_call() {
  local rows="${1:-}" call="${2:-}" T=$'\t' line out=""
  [[ -n "$call" ]] || { printf '%s' "$rows"; return 0; }
  while IFS= read -r line; do
    [[ "$line" == "use$T"*"$T$call$T"* ]] && continue
    out="${out:+$out$'\n'}$line"
  done <<< "$rows"
  printf '%s' "$out"
}

# @pure
# 역할: 지휘 장부의 줄들에서 지금 상태를 읽어 낸다 — 도는 에이전트(worker, 끝난 뒤 다시 맡긴 것도 처음 맡은 계획 · 단계 · 시각으로) · 답을 기다리는 일(wait) · 아직 쓰지 않은 허가(permit) · 계획마다 마지막으로 닫힌 단계(closed) · 아직 쓰지 않은 지울 허가(grant)
# 종류: 꺼내기/lead
# 예: $'launch\t1\ts1\tA\tP\t1-3\t범위\t-\t-\ngrant\t2\ts1\tA\tP\t1-3\tnotes/c.txt\t-\t지워' → $'worker\tA\tP\t1-3\t범위\t1\trunning\ngrant\tA\tnotes/c.txt'
# 예: $'launch\t1\ts1\tA\tP\t1-3\t범위\t-\t-\ngrant\t2\ts1\tA\tP\t1-3\tnotes/c.txt\t-\t지워\nuse\t3\ts1\tA\t-\t-\tgrant\t-\tnotes/c.txt' → $'worker\tA\tP\t1-3\t범위\t1\trunning'
# 예: $'launch\t100\ts1\tA\tP\t4-6\t범위\t-\t-' → $'worker\tA\tP\t4-6\t범위\t100\trunning'
# 예: $'launch\t100\ts1\tA\tP\t4-6\t범위\t-\t-\nend\t130\ts1\tA\tP\t4-6\t-\t-\tauto' → ""
# 예: $'launch\t100\ts1\tA\tP\t4-6\t범위\t-\t-\nend\t130\ts1\tA\tP\t4-6\tauto\t-\t끝\nresume\t140\ts1\tA\tP\t4-6\tresumed\t-\t말' → $'worker\tA\tP\t4-6\t범위\t100\trunning'
# 예: $'launch\t100\ts1\tA\tP\t4-6\t범위\t-\t-\nreport\t120\ts1\tA\tP\t4-6\t-\te.png\t-' → $'worker\tA\tP\t4-6\t범위\t100\trunning\nwait\tA\tlook\tP\t4-6'
# 예: $'launch\t100\ts1\tA\tP\t4-6\t범위\t-\t-\nclose\t140\ts1\tA\tP\t4-6\t-\t-\t-' → $'closed\tP\t6'
# 예: $'launch\t1\ts1\tA\tP\t4-6\t범위\t-\t-\nstop\t2\ts1\tA\tP\t4-6\tpr\t-\t-\npermit\t3\ts1\tA\tP\t4-6\tpr\t-\t됨' → $'worker\tA\tP\t4-6\t범위\t1\trunning\npermit\tA\tpr'
# 예: "" → ""
scv_lead_ledger_state() {
  local rows="${1:-}" T=$'\t' NL=$'\n'
  local kind time session agent plan steps what evidence note
  # 네 목록(에이전트 · 기다림 · 허가 · 닫힌 단계)을 배열로 들고, 지울 때는 그 자리에서 앞으로 당긴다 — 줄마다 다른 프로그램을
  # 띄우지 않아야 장부가 길어도 매 턴의 시간이 늘지 않는다(n? 는 배열의 쓰는 길이, 그 뒤 칸은 버린 값).
  # ln 은 띄울 때 맡긴 것(끝난 뒤에도 남는다) — 다시 맡긴 에이전트를 그 계획 · 단계 · 시각으로 되돌린다.
  local -a wk=() wt=() pm=() cl=() gr=() ln=()
  local nw=0 nt=0 np=0 nc=0 ng=0 nl=0 i k last cur act out=""
  while IFS="$T" read -r kind time session agent plan steps what evidence note; do
    [[ -n "$kind" && -n "$agent" ]] || continue
    case "$kind" in
      launch)
        k=0; for ((i = 0; i < nw; i++)); do [[ "${wk[i]}" == "$agent$T"* ]] || { wk[k]="${wk[i]}"; k=$((k + 1)); }; done; nw=$k
        k=0; for ((i = 0; i < nt; i++)); do [[ "${wt[i]}" == "$agent$T"* ]] || { wt[k]="${wt[i]}"; k=$((k + 1)); }; done; nt=$k
        k=0; for ((i = 0; i < ng; i++)); do [[ "${gr[i]}" == "$agent$T"* ]] || { gr[k]="${gr[i]}"; k=$((k + 1)); }; done; ng=$k
        wk[nw]="$agent$T$plan$T$steps$T$what$T$time${T}running"; ln[nl]="${wk[nw]}"; nl=$((nl + 1)); nw=$((nw + 1)) ;;
      resume)
        # 이미 띄운 에이전트에게 말을 보냈다 — 끝났거나 결과를 보여 준 에이전트도 다시 돈다.
        cur=""
        for ((i = 0; i < nl; i++)); do [[ "${ln[i]}" == "$agent$T"* ]] && cur="${ln[i]}"; done
        [[ -n "$cur" ]] || continue
        k=0; for ((i = 0; i < nw; i++)); do [[ "${wk[i]}" == "$agent$T"* ]] || { wk[k]="${wk[i]}"; k=$((k + 1)); }; done; nw=$k
        wk[nw]="$cur"; nw=$((nw + 1)) ;;
      grant)
        [[ -n "$what" && "$what" != "-" ]] || continue
        k=0; for ((i = 0; i < ng; i++)); do [[ "${gr[i]}" == "$agent$T$what" ]] || { gr[k]="${gr[i]}"; k=$((k + 1)); }; done; ng=$k
        gr[ng]="$agent$T$what"; ng=$((ng + 1)) ;;
      report|stop)
        act="$what"; [[ "$kind" == "report" || "$act" == "-" ]] && act="look"
        k=0; for ((i = 0; i < nt; i++)); do [[ "${wt[i]}" == "$agent$T$act$T"* ]] || { wt[k]="${wt[i]}"; k=$((k + 1)); }; done; nt=$k
        wt[nt]="$agent$T$act$T$plan$T$steps"; nt=$((nt + 1)) ;;
      shown)
        for ((i = 0; i < nw; i++)); do
          [[ "${wk[i]}" == "$agent$T"* ]] || continue
          wk[i]="${wk[i]%"$T"running}"; wk[i]="${wk[i]%"$T"shown}${T}shown"
        done ;;
      permit)
        k=0; for ((i = 0; i < nt; i++)); do [[ "${wt[i]}" == "$agent$T$what$T"* ]] || { wt[k]="${wt[i]}"; k=$((k + 1)); }; done; nt=$k
        k=0; for ((i = 0; i < np; i++)); do [[ "${pm[i]}" == "$agent$T$what"* ]] || { pm[k]="${pm[i]}"; k=$((k + 1)); }; done; np=$k
        pm[np]="$agent$T$what"; np=$((np + 1)) ;;
      refuse)
        k=0; for ((i = 0; i < nt; i++)); do [[ "${wt[i]}" == "$agent$T$what$T"* ]] || { wt[k]="${wt[i]}"; k=$((k + 1)); }; done; nt=$k ;;
      use)
        if [[ "$what" == "grant" ]]; then
          # 지울 허가를 쓴 줄 — 메모 칸의 그 파일 하나만 지운다.
          k=0; for ((i = 0; i < ng; i++)); do [[ "${gr[i]}" == "$agent$T$note" ]] || { gr[k]="${gr[i]}"; k=$((k + 1)); }; done; ng=$k
        else
          k=0; for ((i = 0; i < np; i++)); do [[ "${pm[i]}" == "$agent$T$what"* ]] || { pm[k]="${pm[i]}"; k=$((k + 1)); }; done; np=$k
        fi ;;
      end)
        # 에이전트가 끝났다(끝 보고 없이 끊긴 경우 포함) — 도는 목록에서만 뺀다. 단계는 닫지 않고, 기다리는 일 · 허가는 그대로 둔다.
        k=0; for ((i = 0; i < nw; i++)); do [[ "${wk[i]}" == "$agent$T"* ]] || { wk[k]="${wk[i]}"; k=$((k + 1)); }; done; nw=$k ;;
      close)
        k=0; for ((i = 0; i < nw; i++)); do [[ "${wk[i]}" == "$agent$T"* ]] || { wk[k]="${wk[i]}"; k=$((k + 1)); }; done; nw=$k
        k=0; for ((i = 0; i < nt; i++)); do [[ "${wt[i]}" == "$agent$T"* ]] || { wt[k]="${wt[i]}"; k=$((k + 1)); }; done; nt=$k
        k=0; for ((i = 0; i < np; i++)); do [[ "${pm[i]}" == "$agent$T"* ]] || { pm[k]="${pm[i]}"; k=$((k + 1)); }; done; np=$k
        k=0; for ((i = 0; i < ng; i++)); do [[ "${gr[i]}" == "$agent$T"* ]] || { gr[k]="${gr[i]}"; k=$((k + 1)); }; done; ng=$k
        last="${steps##*[!0-9]}"
        if [[ "$last" =~ ^[0-9]+$ ]]; then
          cur=""
          for ((i = 0; i < nc; i++)); do [[ "${cl[i]}" == "$plan$T"* ]] && cur="${cl[i]#*"$T"}"; done
          if [[ -z "$cur" ]] || (( 10#$last > 10#$cur )); then
            k=0; for ((i = 0; i < nc; i++)); do [[ "${cl[i]}" == "$plan$T"* ]] || { cl[k]="${cl[i]}"; k=$((k + 1)); }; done; nc=$k
            cl[nc]="$plan$T$last"; nc=$((nc + 1))
          fi
        fi ;;
    esac
  done <<< "$rows"
  for ((i = 0; i < nw; i++)); do out+="${NL}worker$T${wk[i]}"; done
  for ((i = 0; i < nt; i++)); do out+="${NL}wait$T${wt[i]}"; done
  for ((i = 0; i < np; i++)); do out+="${NL}permit$T${pm[i]}"; done
  for ((i = 0; i < nc; i++)); do out+="${NL}closed$T${cl[i]}"; done
  for ((i = 0; i < ng; i++)); do out+="${NL}grant$T${gr[i]}"; done
  printf '%s' "${out#"$NL"}"
}

# @pure
# 역할: 이 세션과, 비우기를 거치며 이 세션이 이어받은 앞 세션들의 이름을 빈칸으로 이어 낸다 — 장부의 adopt 줄을 따라간다
# 종류: 꺼내기/lead
# 예: $'launch\t1\ts1\tA\tP\t1-3\t-\t-\t-\nadopt\t300\ts3\t-\t-\t-\t-\t-\ts2\nadopt\t200\ts2\t-\t-\t-\t-\t-\ts1' s3 → "s3 s2 s1"
# 예: $'launch\t1\ts1\tA\tP\t1-3\t-\t-\t-' s1 → "s1"
# 예: "" "" → ""
scv_lead_sessions() {
  local rows="${1:-}" me="${2:-}" T=$'\t' set pass=0 grew=1
  local kind time session agent plan steps what evidence note
  [[ -n "$me" ]] || return 0
  set=" $me "
  while [[ "$grew" -eq 1 && "$pass" -lt 8 ]]; do
    grew=0; pass=$((pass + 1))
    while IFS="$T" read -r kind time session agent plan steps what evidence note; do
      [[ "$kind" == "adopt" && -n "$note" && "$note" != "-" ]] || continue
      [[ "$set" == *" $session "* && "$set" != *" $note "* ]] || continue
      set="$set$note "; grew=1
    done <<< "$rows"
  done
  set="${set# }"
  printf '%s' "${set% }"
}

# @pure
# 역할: 지휘 장부에서 주어진 세션들의 줄만 고른다 — 에이전트 이름을 주면 그 에이전트의 줄만
# 종류: 고르기/lead
# 예: $'launch\t1\ts1\tA\tP\t1-3\t-\t-\t-\nlaunch\t2\ts2\tB\tQ\t1-3\t-\t-\t-' "s1" "" → $'launch\t1\ts1\tA\tP\t1-3\t-\t-\t-'
# 예: $'launch\t1\ts1\tA\tP\t1-3\t-\t-\t-\nlaunch\t2\ts1\tB\tQ\t1-3\t-\t-\t-' "s1 s0" "B" → $'launch\t2\ts1\tB\tQ\t1-3\t-\t-\t-'
# 예: "" "s1" "" → ""
scv_lead_ledger_rows() {
  local rows="${1:-}" sessions=" ${2:-} " want="${3:-}" T=$'\t' line session agent out="" re
  # 셋째 칸(세션)과 넷째 칸(에이전트)을 정규식 한 번으로 꺼낸다 — 칸마다 앞을 잘라 내는 것보다 줄이 길수록 빠르다.
  re="^[^$T]*$T[^$T]*$T([^$T]*)$T([^$T]*)"
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    if [[ "$line" =~ $re ]]; then session="${BASH_REMATCH[1]}"; agent="${BASH_REMATCH[2]}"; else continue; fi
    [[ "$sessions" == *" $session "* ]] || continue
    [[ -z "$want" || "$agent" == "$want" ]] || continue
    out+=$'\n'"$line"
  done <<< "$rows"
  printf '%s' "${out#$'\n'}"
}

# @deterministic
# 역할: 같은 범위(계획 · 단계 · 에이전트인지 전용 세션인지)를 두 이름으로 띄운 줄을 한 에이전트로 묶는다 — 먼저 적힌 이름이 남고, 뒤 이름의 띄움 줄은 빼고 그 이름의 다른 줄은 먼저 적힌 이름으로 바꾼다. 둘째 값으로 이름을 주면 줄 대신 그 이름이 가리키는 이름 하나만 낸다
# 종류: 변환/lead
# 예: $'launch\t1\ts1\tA\tP\t4\t-\t-\tauto\nlaunch\t2\ts1\tN\tP\t4\t-\t-\t엔진' → $'launch\t1\ts1\tA\tP\t4\t-\t-\tauto'
# 예: $'launch\t1\ts1\tA\tP\t4\t-\t-\tauto\nlaunch\t2\ts1\tN\tP\t4\t-\t-\t엔진\nforward\t3\ts1\tN\tP\t4\tadd\t-\t말' → $'launch\t1\ts1\tA\tP\t4\t-\t-\tauto\nforward\t3\ts1\tA\tP\t4\tadd\t-\t말'
# 예: $'launch\t1\ts1\tA\tP\t4\t-\t-\tauto\nlaunch\t2\ts1\tN\tP\t4\t-\t-\t엔진' N → "A"
# 예: $'launch\t1\ts1\tA\tP\t4\t-\t-\tauto\nlaunch\t2\ts1\tN\tP\t5\t-\t-\t엔진' N → "N"
# 예: $'launch\t1\ts1\tA\tP\t4\t-\t-\tauto\nend\t2\ts1\tA\tP\t4\t-\t-\tauto\nlaunch\t3\ts1\tB\tP\t4\t-\t-\tauto' → $'launch\t1\ts1\tA\tP\t4\t-\t-\tauto\nend\t2\ts1\tA\tP\t4\t-\t-\tauto\nlaunch\t3\ts1\tB\tP\t4\t-\t-\tauto'
# 예: $'launch\t1\ts1\tA\tP\t4\t-\t-\tauto\nlaunch\t2\ts1\tS\tP\t4\t-\t-\tsession' → $'launch\t1\ts1\tA\tP\t4\t-\t-\tauto\nlaunch\t2\ts1\tS\tP\t4\t-\t-\tsession'
# 예: "" → ""
scv_lead_one_name() {
  local rows="${1:-}" ask="${2:-}" T=$'\t' NL=$'\n'
  # 띄움 줄이 둘보다 적으면 묶을 것이 없다 — 매 턴 도는 길이므로 아무것도 띄우지 않고 끝낸다.
  if [[ "$NL$rows" != *"${NL}launch$T"*"${NL}launch$T"* ]]; then
    if [[ -n "$ask" ]]; then printf '%s' "$ask"; else printf '%s' "$rows"; fi
    return 0
  fi
  # 줄이 많아도 프로그램은 한 번만 띄운다(줄마다 셸에서 도는 것보다 빠르다). run: 도는 이름 → 범위, alias: 뒤 이름 → 먼저 적힌 이름.
  printf '%s\n' "$rows" | LC_ALL=C awk -F'\t' -v ask="$ask" '
    function nums(s,   n, i, parts, m, a, z, j, out) {
      if (s == "" || s == "-") return ""
      n = split(s, parts, ","); out = ""
      for (i = 1; ((i <= n)); i++) {
        if (parts[i] ~ /^[0-9]+-[0-9]+$/) {
          split(parts[i], m, "-"); a = m[1] + 0; z = m[2] + 0
          if ((z - a > 500)) z = a + 500
          for (j = a; ((j <= z)); j++) out = out " " j
        } else if (parts[i] ~ /^[0-9]+$/) out = out " " (parts[i] + 0)
      }
      return substr(out, 2)
    }
    BEGIN { OFS = "\t"; first = 1 }
    $0 == "" { next }
    {
      agent = $4
      if ($1 == "launch" && agent != "" && agent != "-") {
        delete alias[agent]; delete run[agent]
        n = nums($6); key = ""
        if ($5 != "" && $5 != "-" && n != "") key = $5 "\t" n "\t" ($9 == "session" && NF == 9 ? "session" : "agent")
        hit = ""
        if (key != "") for (a in run) if (run[a] == key) { hit = a; break }
        if (hit != "") { alias[agent] = hit; next }
        run[agent] = key
      } else {
        if (agent in alias) { agent = alias[agent]; $4 = agent }
        if ($1 == "end" || $1 == "close") delete run[agent]
      }
      if (ask == "") { if (first) first = 0; else printf "\n"; printf "%s", $0 }
    }
    END { if (ask != "") printf "%s", ((ask in alias) ? alias[ask] : ask) }
  ' 2>/dev/null
}

# @pure
# 역할: 장부 상태에서 도는 에이전트와 기다리는 일을 사람이 읽는 줄로 만든다 — "도는 에이전트: 이름 · 계획 · 단계 · 맡은 일 · 고치는 파일", "허가를 기다리는 일: 이름 · 일". 임시 계획(temp-…)의 에이전트는 계획 자리를 비우고, 고치는 파일("이름<탭>파일" 줄들)은 주었을 때만 앞의 5개까지 보인다
# 종류: 조립/lead
# 예: $'worker\tA\tP\t4-6\t범위\t100\trunning' → "도는 에이전트: A · 계획 P · 4-6단계 · 맡은 일: 범위"
# 예: $'worker\tA\tP\t4-6\t-\t100\tshown\nwait\tA\tlook\tP\t4-6\nwait\tA\tpr\tP\t4-6' → $'도는 에이전트: A · 계획 P · 4-6단계(결과를 보여 줌)\n허가를 기다리는 일: A · 결과 확인(계획 P 4-6단계)\n허가를 기다리는 일: A · pr(계획 P 4-6단계)'
# 예: $'worker\tA\ttemp-2026-12-17-1\t-\t색 고치기\t100\trunning' $'A\ta.css\nB\tb.css\nA\tc.css' → "도는 에이전트: A · 맡은 일: 색 고치기 · 고치는 파일: a.css, c.css"
# 예: $'wait\tA\tpush\t-\t-' → "허가를 기다리는 일: A · push"
# 예: $'closed\tP\t6' → ""
scv_lead_who() {
  local state="${1:-}" files="${2:-}" T=$'\t' tag a b c d e f sep="" what who path n
  # 줄을 모아 두지 않고 나오는 대로 낸다 — 긴 글에 이어 붙이는 반복은 입력이 4배가 될 때 시간이 4배보다 훨씬 더 는다.
  while IFS="$T" read -r tag a b c d e f; do
    case "$tag" in
      worker)
        printf '%s%s' "$sep" "도는 에이전트: $a"; sep=$'\n'
        [[ "$b" == temp-* ]] || printf '%s' " · 계획 $b · ${c}단계"
        [[ "$f" == "shown" ]] && printf '%s' "(결과를 보여 줌)"
        [[ -n "$d" && "$d" != "-" ]] && printf '%s' " · 맡은 일: $d"
        n=0
        while [[ -n "$files" ]] && IFS="$T" read -r who path; do
          [[ "$who" == "$a" && -n "$path" ]] || continue
          n=$((n + 1)); [[ "$n" -le 5 ]] || break
          if [[ "$n" -eq 1 ]]; then printf '%s' " · 고치는 파일: $path"; else printf '%s' ", $path"; fi
        done <<< "$files" ;;
      wait)
        what="$b"; [[ "$b" == "look" ]] && what="결과 확인"
        printf '%s%s' "$sep" "허가를 기다리는 일: $a · $what"; sep=$'\n'
        # 계획 없이 맡긴 에이전트(계획 자리가 비었거나 임시 계획)는 계획을 적지 않는다.
        case "$c" in ""|-|temp-*) ;; *) printf '%s' "(계획 $c ${d}단계)" ;; esac ;;
    esac
  done <<< "$state"
  return 0
}

# @pure
# 역할: 지휘 방식의 세션에 매 턴 실을 글을 만든다 — 머리 한 줄, 도는 에이전트(맡은 일 · 고치는 파일), 겹치는 말은 새로 띄우지 않고 그 에이전트에게 이어 말하라는 줄(계획의 에이전트면 넘기는 명령), 그리고 받은 규칙 글(scv_lead_rules_text). 도는 에이전트가 없으면 이 턴에 글을 싣기로 했을 때만(used=1) 머리와 규칙을 싣고, 아니면 아무것도 내지 않는다
# 종류: 조립/lead
# 예: $'worker\tA\tP\t4-6\t범위\t100\trunning' "/x/lead.sh" "s1" 1 $'A\ta.sh' "규칙" → $'[SCV 지휘] 이 세션은 말을 받아 보내고 바로 풀려난다 — 사람은 곧바로 다음 말을 하려 한다. 도구를 쓰는 일은 모두 에이전트가 뒤에서 한다.\n도는 에이전트: A · 계획 P · 4-6단계 · 맡은 일: 범위 · 고치는 파일: a.sh\n- 도는 에이전트가 맡은 일이나 고치는 파일과 겹치는 말이면: 새로 띄우지 않고 그 에이전트 하나에게 이어 말하고 바로 끝낸다. 계획의 에이전트면 bash "/x/lead.sh" route 계획폴더 --session "s1" --kind add|change|delete --step 단계번호 --files "지울 파일들(삭제일 때)" --note "받은 말" — 나온 SAY 글을 그대로 전달한다.\n규칙'
# 예: "" "/x/lead.sh" "s1" 1 "" "규칙" → $'[SCV 지휘] 이 세션은 말을 받아 보내고 바로 풀려난다 — 사람은 곧바로 다음 말을 하려 한다. 도구를 쓰는 일은 모두 에이전트가 뒤에서 한다.\n규칙'
# 예: $'closed\tP\t6' "/x/lead.sh" "s1" 0 "" "규칙" → ""
# 예: "" "" "" → ""
scv_lead_turn_text() {
  local state="${1:-}" tool="${2:-}" session="${3:-}" used="${4:-0}" files="${5:-}" rules="${6:-}" who=""
  if [[ $'\n'"$state" == *$'\n'worker$'\t'* ]]; then who="$(scv_lead_who "$state" "$files")"
  elif [[ "$used" != "1" ]]; then return 0; fi
  [[ -n "$session" ]] || session="세션번호"
  printf '%s\n' "[SCV 지휘] 이 세션은 말을 받아 보내고 바로 풀려난다 — 사람은 곧바로 다음 말을 하려 한다. 도구를 쓰는 일은 모두 에이전트가 뒤에서 한다."
  if [[ -n "$who" ]]; then
    printf '%s\n' "$who"
    printf '%s\n' "- 도는 에이전트가 맡은 일이나 고치는 파일과 겹치는 말이면: 새로 띄우지 않고 그 에이전트 하나에게 이어 말하고 바로 끝낸다. 계획의 에이전트면 bash \"$tool\" route 계획폴더 --session \"$session\" --kind add|change|delete --step 단계번호 --files \"지울 파일들(삭제일 때)\" --note \"받은 말\" — 나온 SAY 글을 그대로 전달한다."
  fi
  printf '%s' "$rules"
}

# @pure
# 역할: 지휘 방식의 세션에 실을 "누가 일하는가" 규칙 세 줄을 만든다 — 도구를 쓰는 일(화면 조작 포함)은 크기와 상관없이 이 턴의 첫 행동으로 에이전트에게 맡기고 한 줄로 끝냄 · 확인 한 번으로 답할 질문만 바로 답함 · 사람에게 묻는 일과 사람이 직접 하라고 한 일만 이 세션이 함. 호스트의 에이전트 도구 이름을 받는다
# 종류: 조립/lead
# 예: "Agent" → $'- 일이면(코드 · 조사 · 시험 · 그림 · 녹화 · 빌드 · 화면 조작 — 작은 일도): 이 턴의 첫 행동으로 새 에이전트를 뒤에서 띄운다(Agent). 파일을 먼저 읽거나 요청을 등록하지 않는다 — 그것도 에이전트가 한다. 맡기는 글은 짧게 쓴다 — 받은 말 그대로에, 앞 대화에서만 알 수 있는 것(파일 · 정한 것 · 하지 말 것)만 붙인다. 일하는 방법 · 살펴볼 목록 · 보고 모양은 쓰지 않는다(에이전트가 정한다). 글을 쓰는 동안에도 사람은 기다린다. 띄운 뒤에는 무엇을 맡겼는지 한 줄로 답하고 턴을 끝낸다 — 이 턴에는 다시 쓴 요청 인용 · 확인한 것 목록 · 할 일 목록 · 그림이 필요 없다. 결과는 끝 알림이 오면 전한다 — 에이전트가 파일을 고쳤는데 계획 기록을 남기지 않았으면 기록 한 줄(plan-link.sh)을 먼저 남기고, 결과를 마지막에 쓴다.\n- 확인 한 번으로 답할 질문이면: 에이전트를 세우지 않고 바로 답한다.\n- 사람에게 묻는 일이나 사람이 직접 하라고 한 일이면: 이 세션이 한다.'
scv_lead_rules_text() {
  local tool="${1:-}"
  [[ -n "$tool" ]] && tool="($tool)"
  printf '%s\n' "- 일이면(코드 · 조사 · 시험 · 그림 · 녹화 · 빌드 · 화면 조작 — 작은 일도): 이 턴의 첫 행동으로 새 에이전트를 뒤에서 띄운다$tool. 파일을 먼저 읽거나 요청을 등록하지 않는다 — 그것도 에이전트가 한다. 맡기는 글은 짧게 쓴다 — 받은 말 그대로에, 앞 대화에서만 알 수 있는 것(파일 · 정한 것 · 하지 말 것)만 붙인다. 일하는 방법 · 살펴볼 목록 · 보고 모양은 쓰지 않는다(에이전트가 정한다). 글을 쓰는 동안에도 사람은 기다린다. 띄운 뒤에는 무엇을 맡겼는지 한 줄로 답하고 턴을 끝낸다 — 이 턴에는 다시 쓴 요청 인용 · 확인한 것 목록 · 할 일 목록 · 그림이 필요 없다. 결과는 끝 알림이 오면 전한다 — 에이전트가 파일을 고쳤는데 계획 기록을 남기지 않았으면 기록 한 줄(plan-link.sh)을 먼저 남기고, 결과를 마지막에 쓴다."
  printf '%s\n' "- 확인 한 번으로 답할 질문이면: 에이전트를 세우지 않고 바로 답한다."
  printf '%s' "- 사람에게 묻는 일이나 사람이 직접 하라고 한 일이면: 이 세션이 한다."
}

# @pure
# 역할: 에이전트가 고친 파일의 목록("이름<탭>파일" 줄들)에 한 줄을 더해야 하는지 보고, 더할 줄을 낸다 — 이미 있거나 빈 칸이 있으면 빈 글
# 종류: 조립/lead
# 예: "" A src/a.css → $'A\tsrc/a.css'
# 예: $'A\tsrc/a.css' A src/a.css → ""
# 예: $'A\tsrc/a.css' B src/a.css → $'B\tsrc/a.css'
# 예: "" "" src/a.css → ""
scv_lead_files_row() {
  local lines=$'\n'"${1:-}"$'\n' agent="${2:-}" path="${3:-}" row
  path="${path//$'\t'/ }"; path="${path//$'\n'/ }"
  [[ -n "$agent" && -n "$path" ]] || return 0
  row="$agent"$'\t'"$path"
  [[ "$lines" == *$'\n'"$row"$'\n'* ]] || printf '%s' "$row"
}

# @pure
# 역할: 본 세션의 이 도구 사용이 무엇인지 가른다 — 맡김(handed: 에이전트나 세션을 뒤에서 띄움 · 이어 말함. 끝까지 기다리는 부름 foreground 는 맡김이 아니다), 쓰기(wrote: 파일 내용을 바꿈), 명령(shell), 그 밖의 일(call: 파일 · 찾기 · 주소를 봄). 화면 조작 도구는 칸과 상관없이 그 밖의 일(call)이다. SCV 자신의 스크립트 · 장부 도구(| 로 이은 이름들) · 일하는 칸이 없는 도구면 아무것도 내지 않는다. 종류는 도구 이름이 아니라 입력 칸의 이름들로 본다(이름은 호스트마다 다르다)
# 종류: 판정/lead
# 예: Agent "description,prompt" "" "Agent,start" "" "" → "handed"
# 예: SendMessage "message,to" "" "Agent" "" "" → "handed"
# 예: Agent "description,prompt,foreground" "" "Agent" "" "" → ""
# 예: Edit "file_path,new_string,old_string" "" "Agent" "" "" → "wrote"
# 예: Read "file_path" "" "Agent" "" "" → "call"
# 예: Bash "command" "ls -la" "Agent" "" "" → "shell"
# 예: Bash "command" 'bash "/p/scv/0.127.0/vendor/scv-core/core/scripts/lead.sh" state' "Agent" "" "" → ""
# 예: ToolSearch "query" "" "Agent" "ToolSearch|TodoWrite" "" → ""
# 예: ScreenTap "app,path" "" "Agent" "" "Screen*" → "call"
# 예: PickTool "questions""" "Agent" "" "" → ""
scv_lead_call_kind() {
  local tool="${1:-}" keys=",${2:-}," cmd="${3:-}" hand=",${4:-}," book="|${5:-}|" screen="${6:-}"
  local own='scv[^[:space:]]*/scripts/[a-z-]+[.](sh|py)'
  [[ -n "$tool" ]] || return 0
  if [[ "$hand" == *",$tool,"* || ( "$keys" == *,to,* && "$keys" == *,message,* ) ]]; then
    [[ "$keys" == *,foreground,* ]] || printf 'handed'
    return 0
  fi
  [[ "$book" == *"|$tool|"* ]] && return 0
  if [[ -n "$(scv_lead_screen_tool "$tool" "$screen")" ]]; then printf 'call'; return 0; fi
  case "$keys" in
    *,command,*) [[ "$cmd" =~ $own ]] || printf 'shell' ;;
    *,content,*|*,new_string,*|*,edits,*|*,new_source,*) printf 'wrote' ;;
    *,file_path,*|*,path,*|*,notebook_path,*|*,pattern,*|*,query,*|*,url,*) printf 'call' ;;
  esac
  return 0
}

# @pure
# 역할: 맡기지 않고 도구를 쓰는 본 세션을 지금 멈춰 세울지 정하고 그때 줄 글을 만든다 — 이 턴의 표시 줄들(call · shell · wrote · handed · stopped)에서 일한 횟수가 기준에 닿았고, 아직 맡기지도 멈춘 적도 없을 때만. 기준이 0이거나 숫자가 아니면 멈추지 않는다
# 종류: 판정/lead
# 예: $'call\nshell' 3 → ""
# 예: $'call\nwrote\nshell' 3 → "[SCV 지휘] 이 세션이 맡기지 않고 도구를 3번째 쓰려 한다 — 사람은 이 세션이 풀려나기를 기다린다. 지금 에이전트를 뒤에서 띄워 받은 말과 여기까지 알아낸 것을 넘기고, 한 줄로 답하고 턴을 끝내라. 이번 한 번으로 끝나거나 사람의 답이 있어야 하는 일 · 사람이 직접 하라고 한 일이면 같은 것을 다시 부르면 지나간다(한 턴에 한 번만 멈춘다)."
# 예: $'handed\ncall\ncall\ncall' 3 → ""
# 예: $'call\ncall\ncall\nstopped\ncall' 3 → ""
# 예: $'call\ncall\ncall' 0 → ""
scv_lead_stop_at() {
  local marks="${1:-}" at="${2:-0}" line n=0
  [[ "$at" =~ ^[1-9][0-9]*$ ]] || return 0
  while IFS= read -r line; do
    case "$line" in
      handed|stopped) return 0 ;;
      call|shell|wrote) n=$((n + 1)) ;;
    esac
  done <<< "$marks"
  [[ "$n" -ge "$at" ]] || return 0
  printf '%s' "[SCV 지휘] 이 세션이 맡기지 않고 도구를 ${n}번째 쓰려 한다 — 사람은 이 세션이 풀려나기를 기다린다. 지금 에이전트를 뒤에서 띄워 받은 말과 여기까지 알아낸 것을 넘기고, 한 줄로 답하고 턴을 끝내라. 이번 한 번으로 끝나거나 사람의 답이 있어야 하는 일 · 사람이 직접 하라고 한 일이면 같은 것을 다시 부르면 지나간다(한 턴에 한 번만 멈춘다)."
}

# @pure
# 역할: 이 턴이 맡기고 끝나는 턴인지 본다 — 맡긴 표시가 있고, 본 세션이 파일을 쓰거나 명령을 돌렸다면 바뀐 파일이 0개일 때만 1, 아니면 0(그때는 턴 끝 검사가 그대로 돈다)
# 종류: 판정/lead
# 예: $'call\nhanded' 2 → "1"
# 예: $'shell\nhanded' 0 → "1"
# 예: $'shell\nhanded' 1 → "0"
# 예: $'wrote\nhanded' 1 → "0"
# 예: "call" 0 → "0"
# 예: "" "" → "0"
scv_lead_handed_turn() {
  local marks=$'\n'"${1:-}"$'\n' changed="${2:-0}"
  if [[ "$marks" != *$'\nhanded\n'* ]]; then printf '0'
  elif [[ "$changed" != "0" && ( "$marks" == *$'\nshell\n'* || "$marks" == *$'\nwrote\n'* ) ]]; then printf '0'
  else printf '1'; fi
}

# @pure
# 역할: 에이전트의 끝 보고에 딸린 증거 파일들을 판정한다 — 모두 있고, 사람이 볼 수 있는 종류이고, 묶음을 띄운 뒤에 만든 것이면 ok, 아니면 "back:이유"(사람에게 묻기 전에 에이전트에게 돌려보낸다)
# 종류: 판정/lead
# 예: 100 $'evidence/a.png\t1\tpng\t150' → "ok"
# 예: 100 $'evidence/none.png\t0\tpng\t0' → "back:증거 파일이 없음 — evidence/none.png"
# 예: 100 $'src/a.js\t1\tjs\t150' → "back:증거가 아닌 종류(js) — src/a.js. 사람이 볼 수 있는 그림 · 영상 · 페이지여야 함"
# 예: 100 $'evidence/old.png\t1\tpng\t50' → "back:묶음 전의 파일 — evidence/old.png. 이 묶음에서 만든 증거여야 함"
# 예: 100 "" → "back:증거 파일이 없음 — 끝 보고에 증거가 하나도 없음"
scv_lead_report_check() {
  local start="${1:-0}" files="${2:-}" T=$'\t' path exists ext mtime seen=0
  [[ "$start" =~ ^[0-9]+$ ]] || start=0
  while IFS="$T" read -r path exists ext mtime; do
    [[ -n "$path" ]] || continue
    seen=1
    [[ "$exists" == "1" ]] || { printf '%s' "back:증거 파일이 없음 — $path"; return 0; }
    case "$ext" in
      png|jpg|jpeg|gif|webp|svg|mp4|webm|mov|html|pdf) ;;
      *) printf '%s' "back:증거가 아닌 종류($ext) — $path. 사람이 볼 수 있는 그림 · 영상 · 페이지여야 함"; return 0 ;;
    esac
    [[ "$mtime" =~ ^[0-9]+$ ]] || mtime=0
    [[ "$mtime" -ge "$start" ]] || { printf '%s' "back:묶음 전의 파일 — $path. 이 묶음에서 만든 증거여야 함"; return 0; }
  done <<< "$files"
  if [[ "$seen" -eq 1 ]]; then printf 'ok'; else printf '%s' "back:증거 파일이 없음 — 끝 보고에 증거가 하나도 없음"; fi
}

# @pure
# 역할: 지휘 방식에서 지금 사람에게 물을지 정한다 — 매번 묻기면 늘 ask. 처음과 끝만이면 처음 · 끝은 ask, 묶음 끝은 show(보여 주기만), 에이전트의 물음은 pick(추천 보기로 계속), 되돌릴 수 없는 일은 미룰 수 있으면 defer(끝 물음에 싣는다) 없으면 ask
# 종류: 판정/ask
# 예: all bundle 1 → "ask"
# 예: ends bundle 1 → "show"
# 예: ends question 1 → "pick"
# 예: ends irreversible 1 → "defer"
# 예: ends irreversible 0 → "ask"
# 예: ends first 1 → "ask"
scv_lead_ask_route() {
  local mode="${1:-}" when="${2:-}" can_wait="${3:-1}"
  [[ "$mode" == "all" ]] && { printf 'ask'; return 0; }
  case "$when" in
    bundle) printf 'show' ;;
    question) printf 'pick' ;;
    irreversible) if [[ "$can_wait" == "0" ]]; then printf 'ask'; else printf 'defer'; fi ;;
    *) printf 'ask' ;;
  esac
}

# @pure
# 역할: 셸 명령에서 git commit 에 여기 문서로 넘기는 커밋 글의 몸통만 뺀다 — 커밋 글은 실행되지 않는 글이라 지우기 · 푸시를 말해도 그 일이 아니다. 끝 낱말을 따옴표로 감싼 `git commit … -F - <<'EOF'` 가 줄 끝에 온 것만 빼고, 확실히 가를 수 없으면(다른 여기 문서가 섞임 · 줄을 넘는 따옴표 · 역빗금 · 주석 · 괄호 · 반복 · 별명 · 끝나지 않은 글, 커밋 뒤에 파이프 · 파일로 내보냄 · 글을 돌릴 수 있는 명령) 아무것도 빼지 않고 받은 그대로 낸다
# 종류: 다듬기/gate
# 예: $'git add a && git commit -F - <<\'EOF\'\nrm -rf src 를 막는다\nEOF\ngit status' → $'git add a && git commit -F -\ngit status'
# 예: $'bash <<\'EOF\'\nrm -rf src\nEOF' → $'bash <<\'EOF\'\nrm -rf src\nEOF'
# 예: $'git commit -F - <<EOF\nrm -rf src\nEOF' → $'git commit -F - <<EOF\nrm -rf src\nEOF'
# 예: $'git commit -F - <<\'EOF\'\nrm a\nEOF\ngit log -1 | sh' → $'git commit -F - <<\'EOF\'\nrm a\nEOF\ngit log -1 | sh'
# 예: "git status" → "git status"
scv_lead_drop_commit_text() {
  local cmd="${1:-}" nl=$'\n' lt=$'\x3c' gt=$'\x3e' line head s pre q clean word="" out="" seen=0 open=0
  local doc="^(.*)${lt}${lt}[[:space:]]*('([A-Za-z_][A-Za-z0-9_]*)'|\"([A-Za-z_][A-Za-z0-9_]*)\")[[:space:]]*\$"
  local quoted="^([^\"'\\\\]*)(\"[^\"\\\\]*\"|'[^']*')(.*)\$"
  local commit="^[[:space:]]*git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?[[:space:]]+commit([[:space:]]+[^[:space:]]+)*[[:space:]]+(-[a-zA-Z]*F[[:space:]]*-|--file(=|[[:space:]]+)-)([[:space:]]+[^[:space:]]+)*[[:space:]]*\$"
  local loops='(^|[[:space:];&|])(do|while|until|for|function|coproc|alias)([[:space:]]|$)'
  local known='^[[:space:]]*(rm|echo|printf|cd|ls|cat|head|tail|wc|grep|pwd|date|true|git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?[[:space:]]+(add|commit|status|log|show|diff|branch|rev-parse|push|reset|clean|rm|mv|ls-files|tag|stash))([[:space:]]|$)'
  if [[ "$cmd" != *commit*"$lt$lt"* ]]; then printf '%s' "$cmd"; return 0; fi
  while IFS= read -r line; do
    if (( open )); then [[ "$line" != "$word" ]] || open=0; continue; fi
    head="$line"; word=""
    if [[ "$line" =~ $doc ]]; then head="${BASH_REMATCH[1]}"; word="${BASH_REMATCH[3]}${BASH_REMATCH[4]}"; fi
    # 따옴표 글을 Q 로 바꾼다 — 짝이 안 맞거나 안에서 명령이 돌 수 있으면 가를 수 없다
    s="$head"; clean=""
    while [[ "$s" =~ $quoted ]]; do
      pre="${BASH_REMATCH[1]}"; q="${BASH_REMATCH[2]}"; s="${BASH_REMATCH[3]}"
      [[ "$pre" != *'$' ]] || { printf '%s' "$cmd"; return 0; }
      if [[ "$q" == '"'* && ( "$q" == *'$('* || "$q" == *'`'* ) ]]; then printf '%s' "$cmd"; return 0; fi
      clean="$clean${pre}Q"
    done
    clean="$clean$s"
    case "$clean" in *[\"\'\\\#\(\)\{\}\`]*|*"$lt"*) printf '%s' "$cmd"; return 0 ;; esac
    if [[ "$clean" =~ $loops ]]; then printf '%s' "$cmd"; return 0; fi
    if (( seen )); then
      # 커밋한 글을 꺼내 돌릴 수 있는 길(파이프 · 파일로 내보내기)이 뒤에 있으면 가를 수 없다
      s="${clean//2"$gt&1"/}"; s="${s//"$gt/dev/null"/}"; s="${s//||/}"
      case "$s" in *"|"*|*"$gt"*) printf '%s' "$cmd"; return 0 ;; esac
      # 글을 읽어 돌리는 다른 길(예: 커밋 글이 남는 파일을 셸로 돌림)까지 막으려고, 뒤의 명령은 아는 것만 받는다
      while IFS= read -r pre; do
        [[ -z "${pre//[[:space:]]/}" || "$pre" =~ $known ]] || { printf '%s' "$cmd"; return 0; }
      done <<< "${s//[;&]/$nl}"
    fi
    if [[ -n "$word" ]]; then
      s="${clean##*[;&|]}"
      if [[ "$s" == *"$gt"* || ! "$s" =~ $commit ]]; then printf '%s' "$cmd"; return 0; fi
      head="${head%"${head##*[![:space:]]}"}"; open=1; seen=1
    fi
    out="$out$nl$head"
  done <<< "$cmd"
  if (( open || ! seen )); then printf '%s' "$cmd"; else printf '%s' "${out#"$nl"}"; fi
}

# @pure
# 역할: 셸 명령 글을 셸이 읽는 대로 낱말로 나눈다 — 줄마다 "깊이<탭>갈래<탭>글". 따옴표 안의 글 · 여기 문서의 몸통 · 주석이 뒤의 명령을 삼키지 않고, 괄호와 명령 치환 안은 한 칸 깊은 명령으로 낸다. 빈칸이 든 글은 빈칸을 ? 로 바꾼 한 낱말이다. 갈래: w 낱말 · q 셸이 다시 읽을 글(-c · eval) · i 셸에 먹이는 글 · + 앞 글의 이어지는 줄 · ; 명령의 끝 · & 뒤와 && 로 이어진 끝 · ( 안으로 · ) 밖으로. 둘째 값으로 이름을 주면 그 이름이 어디에 쓰였는지 놓치지 않게 더 낸다 — | 파이프로 이어진 끝 · o 적는 파일 · n 읽어 들이는 파일 · m 셸에 먹이지 않는 여기 문서가 그 이름을 말함 · x 여기 문서 안에서 도는 명령이 그 이름을 말함, 긴 글에 그 이름이 있으면 ?이름? 으로 남기고 <(…) 는 $ 한 낱말로 남긴다
# 종류: 꺼내기/lead
# 예: 'a "b c" 2>&1 && d' → $'0\tw\ta\n0\tw\tb?c\n0\t&\t\n0\tw\td\n0\t;\t\n0\t;\t\n'
# 예: 'sh -c "a b"' → $'0\tw\tsh\n0\tw\t-c\n0\tq\ta b\n0\t;\t\n0\t;\t\n'
# 예: 'x=$(git push) # it'"'"'s' → $'0\t(\t\n1\tw\tgit\n1\tw\tpush\n1\t;\t\n0\t)\t\n0\tw\tx=$\n0\t;\t\n0\t;\t\n'
# 예: $'bash <<E\ngit push\nE' → $'0\tw\tbash\n0\ti\tgit push\n0\t;\t\n0\t;\t\n'
# 예: "" → $'0\t;\t\n0\t;\t\n'
# 예: 'cat x.sh > a | b' x.sh → $'0\tw\tcat\n0\tw\tx.sh\n0\to\ta\n0\t|\t\n0\tw\tb\n0\t;\t\n0\t;\t\n'
# 예: $'cat <<E\nx.sh\nE' x.sh → $'0\tw\tcat\n0\tm\tx.sh\n0\t;\t\n0\t;\t\n'
scv_lead_lex() {
  local LC_ALL=C rest="${1:-}" mark="${2:-}" put=1 get=1 w="" d=0 c m t k line word docs="" skip=0 body=0 nl=$'\n' T=$'\t' bs='\' sq="'" lt=$'\x3c' gt=$'\x3e' bt='`'
  local stop_n stop_d doc
  local -a buf have dq op drop last feed
  [[ -z "$mark" ]] || { put="o"; get="n"; }
  rest="${rest:0:65536}$nl"
  stop_n="[[:space:];&|()$lt$gt\"'$bt\$#$bs$bs]*"; stop_d="[\"$bt\$$bs$bs]*"
  doc="^$lt$lt(-?)[[:space:]]*[\"'$bs$bs]?([A-Za-z_][A-Za-z0-9_.-]*)[\"']?"
  buf[0]=""; have[0]=0; dq[0]=0; op[0]=""; drop[0]=""; last[0]=""; feed[0]=0
  while :; do
    # 앞의 1 ~ 4KB 만 손에 들고 읽는다 — 긴 글 전체를 덩어리마다 다시 만들면 옛 bash 로 몇 초가 걸린다.
    if (( ${#w} < 256 )) && [[ -n "$rest" ]]; then w="$w${rest:0:1024}"; rest="${rest:1024}"
    elif (( ${#w} > 4096 )); then rest="${w:1024}$rest"; w="${w:0:1024}"; fi
    [[ -n "$w" ]] || break
    if (( body )); then
      # 여기 문서의 몸통 — 끝 낱말만 있는 줄까지 건너뛴다. 그런 줄이 없으면 셸처럼 끝까지가 몸통이다.
      [[ "$w" == *"$nl"* ]] || { w="$w$rest"; rest=""; }
      t="${w%%"$nl"*}"; w="${w:$(( ${#t} + 1 ))}"; word="${docs%%"$nl"*}"
      [[ "$word" != -* ]] || t="${t#"${t%%[!$T]*}"}"
      if [[ "$t" == "${word#-}" ]]; then docs="${docs#*"$nl"}"; [[ -n "$docs" ]] || body=0; fi
      continue
    fi
    if (( dq[d] )); then
      m="${w%%$stop_d}"
      if [[ -n "$m" ]]; then buf[d]="${buf[d]}$m"; w="${w:${#m}}"; continue; fi
      case "$w" in
        '"'*) dq[d]=0; w="${w:1}"; continue ;;
        "$bs"*) buf[d]="${buf[d]}${w:1:1}"; w="${w:2}"; continue ;;
        '$('*) c="("; w="${w:2}" ;;
        "$bt"*) c="$bt"; w="${w:1}" ;;
        *) buf[d]="${buf[d]}${w:0:1}"; w="${w:1}"; continue ;;
      esac
      printf '%s\t(\t\n' "$d"; buf[d]="${buf[d]}\$"
      d=$((d + 1)); buf[d]=""; have[d]=0; dq[d]=0; op[d]="$c"; drop[d]=""; last[d]=""; feed[d]=0
      continue
    fi
    m="${w%%$stop_n}"
    if [[ -n "$m" ]]; then buf[d]="${buf[d]}$m"; have[d]=1; w="${w:${#m}}"; continue; fi
    c="${w:0:1}"
    case "$c" in
      [[:space:]]|';'|'&'|'|'|'('|')'|"$lt"|"$gt"|"$bt")
        if (( have[d] )) && [[ "$c" != "$bt" || "${op[d]}" == "$bt" ]]; then
          t="${buf[d]}"; k="w"
          if [[ "${drop[d]}" == "text" ]]; then k="i"
          elif [[ -n "${drop[d]}" ]] || [[ ( "$c" == "$lt" || "$c" == "$gt" ) && -n "$t" && "$t" != *[!0-9]* ]]; then k="${drop[d]#1}"
          elif [[ "$t" == *[[:space:]]* ]]; then
            # 셸이 다시 읽을 글만 온전히 낸다. 빈칸이 든 다른 글은 한 낱말로 — 빈칸은 ?, 긴 글은 통째로 ?.
            case "${last[d]}" in
              -*c|eval) k="q" ;;
              *) m=""; [[ -z "$mark" || "$t" != *"$mark"* ]] || m="$mark?"
                 if (( ${#t} <= 64 )); then t="${t//[[:space:]]/?}"
                 elif [[ "${t:0:64}" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then t="${BASH_REMATCH[0]}?$m"
                 else t="?$m"; fi ;;
            esac
          fi
          case "$k" in
            "") ;;
            w)
              printf '%s\tw\t%s\n' "$d" "$t"; [[ "${last[d]}" == "eval" ]] || last[d]="$t"
              case "${t##*/}" in bash|sh|zsh|dash|ksh|ash) feed[d]=1 ;; esac ;;
            *) while IFS= read -r line; do printf '%s\t%s\t%s\n' "$d" "$k" "$line"; k="+"; done <<< "$t" ;;
          esac
          buf[d]=""; have[d]=0; drop[d]=""
        fi ;;
    esac
    case "$c" in
      "$nl") printf '%s\t;\t\n' "$d"; last[d]=""; feed[d]=0; w="${w:1}"; skip=0; [[ -z "$docs" ]] || body=1 ;;
      [[:space:]]) w="${w:1}" ;;
      ';'|'|')
        k=";"; m=1
        [[ -z "$mark" || "$c" == ";" ]] || case "$w" in '||'*) m=2 ;; '|&'*) k="|"; m=2 ;; *) k="|" ;; esac
        printf '%s\t%s\t\n' "$d" "$k"; last[d]=""; feed[d]=0; w="${w:$m}" ;;
      '&')
        case "$w" in
          '&&'*) printf '%s\t&\t\n' "$d"; last[d]=""; feed[d]=0; w="${w:2}" ;;
          "&$gt"*) drop[d]="$put"; w="${w:2}" ;;
          *) printf '%s\t;\t\n' "$d"; last[d]=""; feed[d]=0; w="${w:1}" ;;
        esac ;;
      ')')
        printf '%s\t;\t\n' "$d"; last[d]=""; feed[d]=0; w="${w:1}"
        if (( d > 0 )) && [[ "${op[d]}" == "(" ]]; then d=$((d - 1)); printf '%s\t)\t\n' "$d"; fi ;;
      "$lt")
        if [[ "$w" == "$lt$lt$lt"* ]]; then drop[d]="text"; w="${w:3}"
        elif [[ "$w" =~ $doc ]]; then
          docs="$docs${BASH_REMATCH[1]}${BASH_REMATCH[2]}$nl"; word="${BASH_REMATCH[2]}"; k="${BASH_REMATCH[1]}"; w="${w:${#BASH_REMATCH[0]}}"
          c="${BASH_REMATCH[0]}"
          if (( feed[d] )) || [[ -n "$mark" ]]; then
            # 셸에 먹이는 몸통은 그 명령에 붙여 낸다 — 몸통은 다음 줄부터이고, 한 줄에 여기 문서가 둘이면 앞의 몸통 뒤부터다.
            t="$w$rest"; m="${t%%"$nl"*}"; t="${t:$(( ${#m} + 1 + skip ))}"; m="i"
            while IFS= read -r line; do
              skip=$(( skip + ${#line} + 1 )); [[ -z "$k" ]] || line="${line#"${line%%[!$T]*}"}"
              [[ "$line" != "$word" ]] || break
              if (( feed[d] )); then printf '%s\t%s\t%s\n' "$d" "$m" "$line"; m="+"
              elif [[ "$line" == *"$mark"* ]]; then
                # 끝 낱말을 따옴표로 감싸지 않은 여기 문서 안의 $(…) 와 역따옴표는 셸이 돌린다.
                if [[ "$c" != *[\"\'$bs$bs]* && ( "$line" == *'$('* || "$line" == *"$bt"* ) ]]; then printf '%s\tx\t%s\n' "$d" "$mark"
                elif [[ "$m" == "i" ]]; then printf '%s\tm\t%s\n' "$d" "$mark"; m="+"; fi
              fi
            done <<< "$t"
          fi
        elif [[ "$w" == "$lt("* ]]; then [[ -z "$mark" ]] || { buf[d]="${buf[d]}\$"; have[d]=1; }; w="${w:1}"
        else drop[d]="$get"; w="${w:1}"; fi ;;
      "$gt") [[ "$w" == "$gt("* ]] || drop[d]="$put"; w="${w:1}"; [[ "${w:0:1}" != ["$gt|&"] ]] || w="${w:1}" ;;
      "$sq")
        [[ "${w:1}" == *"$sq"* ]] || { w="$w$rest"; rest=""; }
        t="${w:1}"; t="${t%%"$sq"*}"; w="${w:$(( ${#t} + 2 ))}"
        [[ "$t" == *[[:space:]]* || "$t" != *\$* ]] || t="${t//\$/?}"
        buf[d]="${buf[d]}$t"; have[d]=1 ;;
      '"') dq[d]=1; have[d]=1; w="${w:1}" ;;
      "$bs")
        [[ "$w" == "$bs$nl"* ]] || { buf[d]="${buf[d]}${w:1:1}"; have[d]=1; }
        w="${w:2}" ;;
      '#')
        if (( have[d] )); then buf[d]="${buf[d]}#"; w="${w:1}"; continue; fi
        [[ "$w" == *"$nl"* ]] || { w="$w$rest"; rest=""; }
        m="${w%%"$nl"*}"; w="${w:${#m}}" ;;
      "$bt")
        w="${w:1}"
        if (( d > 0 )) && [[ "${op[d]}" == "$bt" ]]; then printf '%s\t;\t\n' "$d"; d=$((d - 1)); printf '%s\t)\t\n' "$d"; continue; fi
        printf '%s\t(\t\n' "$d"; buf[d]="${buf[d]}\$"; have[d]=1
        d=$((d + 1)); buf[d]=""; have[d]=0; dq[d]=0; op[d]="$bt"; drop[d]=""; last[d]=""; feed[d]=0 ;;
      *)
        case "$w" in
          '$"'*) w="${w:1}"; continue ;;
          "\$$sq"*)
            # $'…' 안에서는 \' 가 끝이 아니다.
            w="${w:2}"; have[d]=1
            while :; do
              [[ "$w" == *"$sq"* ]] || { w="$w$rest"; rest=""; }
              t="${w%%["$sq$bs$bs"]*}"; buf[d]="${buf[d]}$t"; w="${w:${#t}}"
              [[ "$w" == "$bs"* ]] || break
              buf[d]="${buf[d]}?"; w="${w:2}"
            done
            w="${w:1}"; continue ;;
          '('*) w="${w:1}" ;;
          '$('*) buf[d]="${buf[d]}\$"; have[d]=1; w="${w:2}" ;;
          *) buf[d]="${buf[d]}$c"; have[d]=1; w="${w:1}"; continue ;;
        esac
        printf '%s\t(\t\n' "$d"
        d=$((d + 1)); buf[d]=""; have[d]=0; dq[d]=0; op[d]="("; drop[d]=""; last[d]=""; feed[d]=0 ;;
    esac
  done
  # 닫히지 않은 따옴표와 괄호 — 손에 든 낱말과 바깥에 남은 낱말까지 낸다.
  while :; do
    t="${buf[d]}"; m=""; [[ -z "$mark" || "$t" != *"$mark"* ]] || m="$mark?"
    [[ "$t" != *[[:space:]]* ]] || t="?$m"
    [[ -z "$t" || -n "${drop[d]}" ]] || printf '%s\tw\t%s\n' "$d" "$t"
    printf '%s\t;\t\n' "$d"
    (( d > 0 )) || break
    d=$((d - 1)); printf '%s\t)\t\n' "$d"
  done
}

# @pure
# 역할: 간단한 명령 하나(낱말 줄들)가 실제로 돌리는 명령을 낸다 — 모르는 프로그램은 다른 명령을 감싼 것으로 보고 그 뒤의 git · gh · rm 을 찾고, 셸에 글로 넘긴 명령(-c · eval · 여기 문서)은 그 글을 다시 읽는다. 글을 찍거나 찾기만 하는 프로그램과, rm 이 자기 명령인 프로그램만 목록으로 둔다 — 빠진 이름은 놓치지 않고 묻는 쪽이 된다
# 종류: 다듬기/gate
# 예: $'w\ttimeout\nw\t60\nw\tgit\nw\tpush' → "git push"
# 예: $'w\tdo\nw\tzzwrap\nw\tgit\nw\tpush' → "git push"
# 예: $'w\techo\nw\tgit\nw\tpush' → "echo git push"
# 예: $'w\tdocker\nw\trm\nw\tweb' → "docker rm web"
# 예: $'w\txargs\nw\trm\nw\t-rf' → "rm -rf ?"
# 예: $'w\tbash\nw\t-c\nq\tgit push' → $'(\ngit push\n)\nbash -c ?'
scv_lead_inner() {
  local T=$'\t' nl=$'\n' k t b i=0 j n=0 p from=-1 shell=-1 own=0 out="" line="" more="" special=$'[;&|()\x3c\x3e\'"\\\\`]'
  local quiet=" echo printf grep egrep fgrep rg ag ack " first=" for case select [ [[ test : true false type hash alias which whereis man -v -V "
  local owners=" docker podman npm pnpm yarn bun aws gsutil "
  local -a kind text
  while IFS="$T" read -r k t; do
    case "$k" in "") ;; +) text[n-1]="${text[n-1]}$nl$t" ;; *) kind[n]="$k"; text[n]="$t"; n=$((n + 1)) ;; esac
  done <<< "${1:-}"
  while (( i < n )); do
    case "${text[i]}" in
      sudo|command|env|nohup|time|exec|builtin|'!'|'{'|if|then|elif|else|do|while|until|[A-Za-z_]*=*) i=$((i + 1)) ;;
      *) break ;;
    esac
  done
  p=$i; b="${text[p]:-}"; b="${b##*/}"
  if [[ -n "$b" && "$first$quiet" != *" $b "* ]]; then
    for (( j = p; j < n; j++ )); do
      t="${text[j]}"; b="${t##*/}"
      if [[ "${kind[j]}" != "w" ]]; then
        [[ "${kind[j]}" == "i" && "$shell" -lt 0 ]] || out="$out(${nl}$(scv_lead_unwrap "$t" "$(( ${2:-0} + 1 ))")$nl)$nl"
        continue
      fi
      [[ "$quiet" != *" $b "* ]] || break
      case "$b" in
        git|gh) from=$j; break ;;
        rm) (( own )) || { from=$j; break; } ;;
        cd|pushd|popd|ln) (( j != p )) || { from=$j; break; } ;;
        bash|sh|zsh|dash|ksh|ash|*.sh) (( shell >= 0 )) || shell=$j ;;
      esac
      [[ "$owners" != *" $b "* ]] || own=1
    done
  fi
  (( from >= 0 )) || from=$shell
  for (( i = 0; i < n; i++ )); do
    t="${text[i]}"
    if (( i < from )); then case "${t##*/}" in xargs|gxargs|parallel) more=" ?" ;; esac; continue; fi
    case "${kind[i]}" in i) continue ;; q) t="?" ;; esac
    [[ "$t" != *$special* ]] || t="${t//$special/?}"
    (( ${2:-0} == 0 )) || [[ "$t" != *\$* ]] || t="${t//\$/?}"
    line="$line${line:+ }$t"
  done
  printf '%s%s%s' "$out" "$line" "$more"
}

# @pure
# 역할: 셸 명령 글을 실제로 도는 명령들로 바꿔 쓴다 — 감싼 프로그램(timeout · rtk · 처음 보는 이름) · 셸에 글로 넘긴 명령 · 괄호와 명령 치환 · 여기 문서와 주석 뒤에 가려진 명령을 한 줄에 하나씩(&& 로 이어진 것은 한 줄에) 드러낸다. git · gh · rm 과 넘기는 명령의 이름이 하나도 없으면 받은 글 그대로다. 낱말 안의 빈칸과 셸의 특별한 글자는 ? 로 바꾼다
# 종류: 다듬기/gate
# 예: 'timeout 60 git push origin main' → "git push origin main"
# 예: 'bash -c "cd a && rm -rf src"' → $'(\ncd a && rm -rf src\n)\nbash -c ?'
# 예: 'cd /tmp/w && zzwrap rm -rf a' → "cd /tmp/w && rm -rf a"
# 예: 'echo "git push" && git status' → 'echo git?push && git status'
# 예: 'ls "a b"; echo ok' → 'ls "a b"; echo ok'
# 예: $'cat > a.md <<\'EOF\'\nit\'s\nEOF\ngit push' → $'cat\ngit push'
scv_lead_unwrap() {
  local cmd="${1:-}" level="${2:-0}" T=$'\t' nl=$'\n' d k t out="" line
  local want='(^|[^A-Za-z0-9_.-])(git|gh|rm)([^A-Za-z0-9_-]|$)|(lead|model-prompting)\.sh' special=$'[;&|()\x3c\x3e\'"\\\\`]'
  local -a rows flat sep
  if (( level > 3 )) || [[ ! "$cmd" =~ $want ]]; then (( level > 0 )) || printf '%s' "$cmd"; return 0; fi
  while IFS="$T" read -r d k t; do
    case "$k" in
      w|q|i|+)
        rows[d]="${rows[d]:-}$k$T$t$nl"
        [[ "$k" != [i+] ]] || continue
        [[ "$k" != "q" ]] || t="?"
        [[ "$t" != *$special* ]] || t="${t//$special/?}"
        (( level == 0 )) || [[ "$t" != *\$* ]] || t="${t//\$/?}"
        flat[d]="${flat[d]:-} $t" ;;
      '('|')') out="$out$nl$k"; sep[d]="$nl" ;;
      *)
        if [[ -n "${rows[d]:-}" ]]; then
          line="${flat[d]# }"
          [[ ! "${rows[d]}" =~ $want ]] || line="$(scv_lead_inner "${rows[d]}" "$level")"
          out="$out${sep[d]:-$nl}$line"
        fi
        rows[d]=""; flat[d]=""
        if [[ "$k" == "&" ]]; then sep[d]=" && "; else sep[d]="$nl"; fi ;;
    esac
  done <<< "$(scv_lead_lex "$cmd")"
  printf '%s' "${out#"$nl"}"
}

# @pure
# 역할: 명령을 읽는 판정이 볼 토막을 모두 낸다 — 받은 글의 토막에, 감싼 것을 벗기면 달라지는 글이면 벗긴 글의 토막을 더한다. 받은 글을 늘 함께 보므로 지금 막는 것이 풀리지 않는다
# 종류: 다듬기/gate
# 예: 'git push' → "git push"
# 예: 'rtk git push' → $'rtk git push\ngit push'
scv_lead_segments() {
  local more; more="$(scv_lead_unwrap "${1:-}")"
  scv_tc_shell_segments "${1:-}"
  [[ "$more" == "${1:-}" ]] || { printf '\n'; scv_tc_shell_segments "$more"; }
}

# @pure
# 역할: 간단한 명령 하나(scv_lead_lex 에 이름을 주어 낸 낱말 줄들)가 그 이름의 스크립트를 돌리는지 본다 — 돌리거나 돌리는지 확실하지 않으면 "run". 아니면 그 이름을 말했을 때 "hit", 그 스크립트를 대신하게 된 것이 있으면 한 줄에 하나씩 더 낸다(담은 변수는 "$이름", 옮겨 적은 파일은 "/이름"). 읽기만 하는 프로그램 · 제 스크립트가 따로 있는 셸 · 글로만 받는 SCV 스크립트는 지나가고, 모르는 프로그램에 그 이름을 넘기면 묻는 쪽이 된다. 값: 낱말 줄들 · 이름 · 명령 글(변수의 값을 찾는다) · 이미 대신하는 것들 · 앞의 파이프가 그 이름을 말했으면 1 · 몇 겹 안의 글인지
# 종류: 판정/gate
# 예: $'w\ttimeout\nw\t9\nw\tbash\nw\tx.sh' x.sh → "run"
# 예: $'w\tsed\nw\t1p\nw\tx.sh' x.sh → "hit"
# 예: $'w\tcat\nw\tx.sh\no\t/tmp/y' x.sh → $'hit\n/y'
# 예: $'w\tH=a/x.sh' x.sh → $'hit\n$H'
# 예: $'w\tbash\nw\t/tmp/y' x.sh "" "/y" → "run"
# 예: $'w\tbash\nw\ta.sh' x.sh → ""
# 예: $'w\tnode\nw\ta.mjs\nw\tx.sh' x.sh → "run"
scv_lead_script_use() {
  local name="${2:-}" cmd="${3:-}" piped="${5:-}" deep="$(( ${6:-0} + 1 ))" T=$'\t' nl=$'\n'
  local reads=" grep egrep fgrep zgrep rg ag ack cat bat sed head tail less more nl tac wc ls stat find diff cmp comm tr cut sort uniq fold column paste echo printf jq shasum sha256sum sha1sum md5 md5sum cksum basename dirname realpath readlink strings od xxd hexdump tee cp rm shellcheck "
  local starts=" test [ [[ : true false type hash which whereis man file read for select case done fi esac } pgrep "
  local front=" sudo env nohup time exec builtin command timeout nice ionice stdbuf caffeinate rtk xargs gxargs parallel "
  local takes=" plan-link.sh decisions-append.sh check-purity.sh model-prompting.sh "
  local gits=" add annotate apply blame branch cat-file checkout commit describe diff diff-files diff-index diff-tree grep hash-object log ls-files ls-tree merge-base name-rev notes restore rev-list rev-parse shortlog show stash status switch tag whatchanged "
  local var='^\$\{?([A-Za-z_][A-Za-z0-9_]*)' set_re='^([A-Za-z_][A-Za-z0-9_]*)\+?=' pipe_re='\|[[:space:]]*"' wild='[$*?{[]*' bt='`'
  local spawn='system|exec|spawn|[pP]open|subprocess|child_process|getoutput|runpy|qx|fork'
  local also="$nl${4:-}$nl" k t v b i j n=0 at=1 led=0 opt=0 tok=0 feeds=0 hit=0 dim=0 cls="" own="" next="" from=0 prog=-1 code=0 fed=0 out=""
  local -a kind text val is
  while IFS="$T" read -r k t; do
    case "$k" in "") ;; +) text[n-1]="${text[n-1]}$nl$t" ;; *) kind[n]="$k"; text[n]="$t"; n=$((n + 1)) ;; esac
  done <<< "${1:-}"
  # 1. 낱말마다 — 그 스크립트면 2, 그것일 수도 있는 모르는 값이면 1. 변수는 같은 명령 글의 값으로 바꾼다.
  for (( i = 0; i < n; i++ )); do
    t="${text[i]}"; v="$t"; is[i]=0
    case "${kind[i]}" in
      x) printf 'run'; return 0 ;;
      m) is[i]=2 ;;
      q|i) [[ "$t" != *"$name"* ]] || is[i]=2 ;;
      *)
        if [[ "$t" =~ $var ]]; then
          b="${BASH_REMATCH[1]}"; v="$(scv_tc_shell_resolve "$t" "$cmd")"
          [[ "$also" != *"$nl\$$b$nl"* ]] || is[i]=2
          if [[ "$v" == "\$$b" || "$v" == "\${$b}" ]]; then
            # 반복문의 변수는 목록의 것으로 본다 — 목록에 셸이 있으면 그 셸로.
            while IFS= read -r k; do
              [[ "$v" != '$'* ]] || v="${k:-$v}"
              case "${k##*/}" in bash|sh|zsh|dash|ksh|ash) v="$k" ;; esac
            done <<< "$(scv_tc_shell_for_list "$b" "$cmd")"
          fi
        fi
        b="${v##*/}"
        if [[ "$v" == *"$name"* || ( -n "$b" && "$also" == *"$nl/$b$nl"* ) ]]; then is[i]=2
        elif (( is[i] == 0 )) && [[ "$b" != "[" && "$b" != "[[" && "$b" != "${b%%$wild}" && "$name" == "${b%%$wild}"* ]]; then is[i]=1
        elif [[ "$also" == *"$nl?tmp$nl"* ]]; then
          # 앞의 코드가 임시 폴더에 사본을 썼을 수 있다 — 그곳의 스크립트는 모르는 값이다.
          case "$v" in '$'*|/tmp/*|/private/tmp/*|/var/folders/*|/private/var/folders/*) is[i]=1 ;; esac
        fi ;;
    esac
    val[i]="$v"
    [[ "${kind[i]}" == "o" ]] || { (( is[i] != 2 )) || hit=1; (( is[i] != 1 )) || dim=1; }
  done
  # 2. 앞에서부터 읽어 프로그램을 찾는다 — 그 앞에 그 스크립트가 나오면 돌리는 것이다. at 은 프로그램 자리인지.
  i=0
  while (( i < n )); do
    k="${kind[i]}"; v="${val[i]}"; b="${v##*/}"
    case "$k" in w|q) ;; *) i=$((i + 1)); continue ;; esac
    if (( at )); then
      if [[ "$k" == "w" && "$v" =~ $set_re ]]; then
        (( is[i] != 2 )) || out="$out\$${BASH_REMATCH[1]}$nl"
        i=$((i + 1)); continue
      fi
      case "$b" in if|then|elif|else|do|while|until|'!'|'{'|eval|export|local|declare|typeset|readonly) i=$((i + 1)); continue ;; esac
      if [[ "$front" == *" $b "* ]]; then
        case "$b" in rtk) tok=1 ;; xargs|gxargs|parallel) feeds=1 ;; esac
        led=1; opt=0; from=$i; i=$((i + 1)); continue
      fi
      if (( led )) && [[ "$v" == -* || "$v" == [0-9]* ]]; then
        if [[ "$v" == -[vV] && "${val[from]##*/}" == "command" ]]; then cls="read"; break; fi
        opt=0; [[ "$v" != -* ]] || opt=1
        i=$((i + 1)); continue
      fi
      if (( feeds )) && [[ "$v" == "{}" && "${val[i-1]}" == -[IiJ] ]]; then opt=0; i=$((i + 1)); continue; fi
    fi
    if [[ "$k" == "q" ]]; then
      if (( at )); then [[ -z "$(scv_lead_runs_script "${text[i]}" "$name" "$deep" "${4:-}")" ]] || { printf 'run'; return 0; }
      elif (( is[i] == 2 )); then printf 'run'; return 0; fi
      i=$((i + 1)); continue
    fi
    # 홀로 선 별표 낱말(*.sh)은 case 의 무늬다 — 돌리는 것이 아니다.
    if (( is[i] == 2 )) || { (( at )) && (( is[i] == 1 )) && [[ "$n" -gt 1 || "$v" == *[/\$\{]* ]]; }; then printf 'run'; return 0; fi
    if [[ "$reads$takes" == *" $b "* ]]; then cls="read"; break; fi
    if (( tok )); then [[ "$b" != "read" ]] || { cls="read"; break; }
    elif (( at )) && [[ "$starts" == *" $b "* ]]; then cls="read"; break; fi
    case "$b" in
      awk|gawk|mawk|nawk) [[ "$cmd" == *system* || "$cmd" == *getline* || "$cmd" =~ $pipe_re ]] || { cls="read"; break; } ;;
      git)
        for (( j = i + 1; j < n; j++ )); do
          case "${text[j]}" in
            -C|--git-dir|--work-tree|--namespace) j=$((j + 1)) ;;
            -c) j=$((j + 1)); case "${text[j]:-}" in color.*|user.*|core.quote*|commit.gpg*|advice.*) ;; *) break ;; esac ;;
            -*) ;;
            *) [[ "$gits" != *" ${text[j]} "* ]] || cls="read"; break ;;
          esac
        done
        [[ -z "$cls" ]] || break ;;
      gh) case "${text[i+1]:-}" in alias|extension|ext|codespace|cs) ;; *) cls="read"; break ;; esac ;;
      python*|perl|ruby|node|php)
        # 코드가 이 명령에 보이고(-c · -e · 여기 문서) 그 안에 프로그램을 띄우는 말이 없으면 글을 다루는 것이다.
        code=0; [[ "$nl${1:-}" != *"${nl}m$T"* ]] || code=1
        for (( j = i + 1; j < n; j++ )); do
          case "${kind[j]}" in w|q) ;; *) continue ;; esac
          case "${text[j]}" in -*[ceE]|--eval) code=1; break ;; -) break ;; -*) ;; *) code=0; break ;; esac
        done
        # perl · ruby · php 는 역따옴표와 파이프로 끝나는 이름으로도 프로그램을 띄운다.
        case "$b" in perl|ruby|php) [[ "$cmd" != *"$bt"* && ! "$cmd" =~ $pipe_re ]] || code=0 ;; esac
        if (( code )) && [[ ! "$cmd" =~ $spawn ]]; then out="$out?tmp$nl"; cls="read"; break; fi
        code=0 ;;
      bash|sh|zsh|dash|ksh|ash) cls="shell"; break ;;
      source|.) (( ! at )) || { cls="file"; break; } ;;
    esac
    # 모르는 프로그램이다 — 앞에 붙는 프로그램의 선택지 바로 뒤면 그 값일 수도 있어 프로그램 자리를 그대로 둔다.
    [[ -n "$own" ]] || { own="$b"; next="${val[i+1]:-}"; }
    if (( at && opt )); then opt=0; else at=0; fi
    i=$((i + 1))
  done
  # 3. 셸(과 source)은 무엇을 돌리는지까지 본다 — 넘긴 글(-c) · 먹이는 글 · 제 스크립트.
  if [[ "$cls" == "shell" || "$cls" == "file" ]]; then
    j=$((i + 1))
    while (( j < n )); do
      case "${kind[j]}" in w|q) ;; *) j=$((j + 1)); continue ;; esac
      v="${val[j]}"
      if [[ "$cls" == "shell" ]]; then
        case "$v" in
          --rcfile|--init-file|[-+][oO]) j=$((j + 2)); continue ;;
          --*|-|+*) j=$((j + 1)); continue ;;
          -*)
            [[ "$v" != *n* ]] || { cls="read"; break; }
            [[ "$v" != *c* ]] || code=1
            [[ "$v" != *s* ]] || fed=1
            [[ "$v" != *[oO] ]] || j=$((j + 1))
            j=$((j + 1)); continue ;;
        esac
      fi
      prog=$j; break
    done
    if [[ "$cls" != "read" ]] && (( code )); then
      if (( prog >= 0 )); then
        t="${text[prog]}"
        if [[ "${kind[prog]}" == "q" ]]; then [[ -z "$(scv_lead_runs_script "$t" "$name" "$deep" "${4:-}")" ]] || { printf 'run'; return 0; }
        elif (( is[prog] == 2 )) || [[ "$t" == *[\$\?\*]* ]]; then printf 'run'; return 0; fi
      fi
    elif [[ "$cls" != "read" ]]; then
      if (( fed || prog < 0 )); then v="/dev/stdin"; else v="${val[prog]}"; fi
      case "$v" in
        /dev/*|/proc/*)
          # 먹이는 글을 돌린다 — 무엇을 먹이는지 이 명령에 보이지 않으면 그 스크립트일 수 있다.
          fed=0
          for (( j = 0; j < n; j++ )); do
            case "${kind[j]}" in
              i) fed=1; [[ -z "$(scv_lead_runs_script "${text[j]}" "$name" "$deep" "${4:-}")" ]] || { printf 'run'; return 0; } ;;
              n) fed=1; (( is[j] == 0 )) || { printf 'run'; return 0; } ;;
              w) (( is[j] != 2 )) || { printf 'run'; return 0; } ;;
            esac
          done
          (( fed )) || { printf 'run'; return 0; } ;;
        *) [[ "$takes" == *" ${v##*/} "* ]] || { (( is[prog] == 0 )) && (( ! hit )); } || { printf 'run'; return 0; } ;;
      esac
    fi
  elif [[ -z "$cls" && -n "$own" ]]; then
    # 모르는 프로그램 — 그 이름을 어떻게든 넘겨받으면 돌릴 수 있다고 본다.
    if (( hit || feeds )); then printf 'run'; return 0; fi
    [[ -z "$piped" ]] || case "$own" in
      at|batch|ssh|crontab|tmux|screen|osascript) printf 'run'; return 0 ;;
      python*|perl|ruby|node|php|lua) [[ -n "$next" && "$next" != "-" ]] || { printf 'run'; return 0; } ;;
    esac
  fi
  # 4. 그 스크립트의 글이 갔을 수 있는 파일 — 뒤에서 그 파일을 돌리면 그 스크립트를 돌리는 것이다.
  [[ "$cls" != "shell" ]] || (( ! hit )) || out="$out?tmp$nl"
  b=""; [[ "$cls" != "read" ]] || b="${val[i]##*/}"
  case "$b" in done|fi|esac|"}") dim=1 ;; for|select) (( ! hit )) || out="$out\$${text[i+1]:-}$nl" ;; esac
  if (( hit || dim || feeds )) || [[ -n "$piped" || -z "$cls$own" ]]; then
    v=""
    for (( j = 0; j < n; j++ )); do
      case "${kind[j]}" in
        o) t="${val[j]##*/}"; [[ -z "$t" ]] || out="$out/$t$nl" ;;
        w) (( j > i )) && [[ "${val[j]}" != -* ]] || continue
           v="${val[j]##*/}"; [[ "$b" != "tee" || -z "$v" ]] || out="$out/$v$nl" ;;
      esac
    done
    [[ "$b" != "cp" || -z "$v" ]] || out="$out/$v$nl"
  fi
  if (( hit )) || [[ -n "$piped" ]]; then printf 'hit\n'; fi
  printf '%s' "${out%"$nl"}"
}

# @pure
# 역할: 셸 명령이 이름 붙은 스크립트를 실제로 돌리는지 본다 — 돌리거나 돌리는지 확실하지 않으면 "1", 읽기 · 찾기 · 견주기 · 글로 적기만 하면 빈 글. 감싼 것 · 셸에 넘긴 글(-c · eval · 여기 문서) · 파이프로 먹이기 · 변수와 반복문에 담은 이름 · 같은 명령에서 옮겨 적은 사본까지 따라간다. 셋째 · 넷째 값은 글 안의 글을 다시 볼 때 쓴다(몇 겹째인지 · 이미 그 스크립트를 대신하는 것들)
# 종류: 판정/gate
# 예: 'cd /p && timeout 9 bash a/x.sh go' x.sh → "1"
# 예: 'bash -c "x.sh go"' x.sh → "1"
# 예: 'H=a/x.sh; bash "$H" go' x.sh → "1"
# 예: 'cat a/x.sh | bash -s go' x.sh → "1"
# 예: 'cp a/x.sh /tmp/y; bash /tmp/y go' x.sh → "1"
# 예: 'sed -n 1,9p a/x.sh | head -3' x.sh → ""
# 예: 'git commit -m "x.sh 를 고침"; bash b.sh' x.sh → ""
# 예: 'for f in a/x.sh b.sh; do wc -l "$f"; done' x.sh → ""
scv_lead_runs_script() {
  local LC_ALL=C
  local cmd="${1:-}" name="${2:-}" deep="${3:-0}" also="${4:-}" T=$'\t' nl=$'\n' d k t e got next line was="" now=""
  local -a rows said flow loose
  # 낱말로 나누는 글의 길이에는 끝이 있다 — 그보다 긴 글과 깊은 글은 다 보지 못하므로 묻는 쪽으로 둔다.
  if (( deep > 3 || ${#cmd} > 65000 )); then printf '1'; return 0; fi
  while IFS="$T" read -r d k t; do
    next=""; was="$now"; now="$k"
    case "$k" in
      '(')
        # 배열의 값은 명령이 아니고(list), 곧바로 겹친 괄호는 셈일 수 있다(sum).
        e=$((d + 1)); flow[e]="${flow[d]:-}"; said[e]=0; rows[e]=""; loose[e]=""
        if [[ "${rows[d]:-}" == *"=$nl" ]]; then loose[e]="list"; elif [[ "$was" == "(" ]]; then loose[e]="sum"; fi
        continue ;;
      ')') continue ;;
      w)
        # find 가 돌리는 명령은 찾은 이름을 넘겨받아 도는 다른 명령이다 — 한 줄에 여럿이면 하나씩 본다.
        case "$t" in -exec|-execdir|-ok|-okdir) next="w${T}xargs$nl"; [[ "${rows[d]:-}" != *find"$nl"* && "${rows[d]:-}" != "$next"* ]] || k=";" ;; esac
        [[ "$k" == ";" ]] || next="" ;;
    esac
    case "$k" in w|q|i|+|o|n|m|x) rows[d]="${rows[d]:-}$k$T$t$nl"; continue ;; esac
    if [[ -n "${rows[d]:-}" ]]; then
      line="${rows[d]}"; [[ "${loose[d]:-}" != "list" ]] || line="w${T}echo$nl$line"
      got="$(scv_lead_script_use "$line" "$name" "$cmd" "$also" "${flow[d]:-}" "$deep")"
      if [[ "$got" == "run" && "${loose[d]:-}" == "sum" && "$line" == "w$T\$"* ]]; then
        # 셈의 첫 낱말인 변수는 프로그램이 아니다 — 그 스크립트를 담은 변수면 그대로 돌리는 것으로 본다.
        got="$(scv_lead_script_use "w${T}echo$nl$line" "$name" "$cmd" "$also" "${flow[d]:-}" "$deep")"
        [[ "$got" != hit* ]] || got="run"
      fi
      [[ "$got" != "run" ]] || { printf '1'; return 0; }
      if [[ "$got" == hit* ]]; then
        got="${got#hit}"; got="${got#"$nl"}"
        for (( e = 0; e <= d; e++ )); do said[e]=1; done
        if [[ "${loose[d]:-}" == "list" ]]; then t="${rows[d-1]%"=$nl"}"; t="${t##*"$T"}"; got="$got${got:+$nl}\$${t%+}"; fi
      fi
      [[ -z "$got" ]] || also="$also$nl$got"
    fi
    if [[ "$k" == "|" && "${said[d]:-0}" == 1 ]]; then flow[d]=1; else flow[d]=""; fi
    rows[d]="$next"; said[d]=0
  done <<< "$(scv_lead_lex "$cmd" "$name")"
}

# @pure
# 역할: 셸 명령이 SCV 를 끄는지(power.sh off) 본다 — 끄면 "1", 아니면 빈 글. 명령에 off 라는 말이 없거나, 그 스크립트를 값 보기 · 켜기로만 부르거나, 읽기만 하면 빈 글이다. 이름만 같은 프로젝트의 스크립트를 가르는 것은 부르는 쪽이 한다
# 종류: 판정/gate
# 예: 'timeout 9 bash /p/scv/scripts/power.sh off' → "1"
# 예: 'P=/p/scv/scripts/power.sh; bash "$P" off' → "1"
# 예: 'for v in on off; do bash /p/scv/scripts/power.sh "$v"; done' → "1"
# 예: 'cat /p/scv/scripts/power.sh | bash -s off' → "1"
# 예: 'bash /p/scv/scripts/power.sh --project-dir /w | grep "SCV: off"' → ""
# 예: 'cd /w && bash /p/scv/scripts/power.sh on 2>&1; echo off' → ""
# 예: 'grep -n off /p/scv/scripts/power.sh' → ""
scv_lead_switches_off() {
  local LC_ALL=C
  local cmd="${1:-}" nl=$'\n' q="[\"']?" part re line hit before held="" rest="" left=20
  re='(^|[^A-Za-z0-9_])off([^A-Za-z0-9_]|$)'
  [[ "$cmd" == *power.sh* && "$cmd" =~ $re ]] || return 0
  # 값 보기 · 켜기로만 부른 곳을 지운다 — 앞에 오는 말(if · timeout 9 · A=1 …) · 셸 · 경로 · 넘긴 것(on · --project-dir <폴더> · 출력 돌리기) · 끝
  part="[^[:space:];|()&<>=\"'\`]"
  re="(^|[;&|(\`])[[:blank:]]*((if|while|until|then|do|else|elif|!|time|env|nohup|command|exec|timeout[[:blank:]]+[0-9]+|[A-Za-z_][A-Za-z0-9_]*=$part*)[[:blank:]]+)*"
  re="$re((bash|sh|zsh)[[:blank:]]+)?$q$part*power\\.sh$q"
  re="$re([[:blank:]]+(on|--project-dir[[:blank:]]+$q($part|[$][(]pwd[)])+$q)|[[:blank:]]*[0-9]*[&<>]+[[:blank:]]*$part+)*[[:blank:]]*([;&|)\`]|\$)"
  while IFS= read -r line; do
    if [[ "$line" == *\\ ]]; then held="$held${line%\\} "; continue; fi
    line="$held$line"; held=""
    while [[ "$line" == *power.sh* && "$left" -gt 0 && "$line" =~ $re ]]; do
      hit="${BASH_REMATCH[0]}"; before="${line%%"$hit"*}"; left=$((left - 1))
      line="$before ; ${line:$((${#before} + ${#hit}))}"
    done
    rest="$rest$line$nl"
  done <<< "$cmd"
  rest="$rest$held"
  [[ "$rest" != *power.sh* ]] || scv_lead_runs_script "$rest" power.sh
}

# @pure
# 역할: 셸 명령이 되돌릴 수 없는 일인지 본다 — 릴리스(release) · PR(pr) · 푸시(push) · 지우기(delete) 중 가장 무거운 것 하나, 아니면 빈 글. 따옴표 안의 글과 임시 폴더만 지우는 명령은 세지 않는다. 둘째 값으로 rest 를 주면 rm 은 세지 않는다(rm 이 지울 곳은 scv_lead_rm_targets 로 따로 본다)
# 종류: 판정/lead
# 예: 'rm -rf src/old && git clean -fd' rest → "delete"
# 예: 'rm -rf src/old' rest → ""
# 예: $'cat > /tmp/a.md\n- 글머리표 줄' rest → ""
# 예: 'gh pr create --title "x" --body "y"' → "pr"
# 예: 'cd /x && git -C /x push origin main' → "push"
# 예: 'git push origin main && gh release create v2' → "release"
# 예: 'rm -rf src/old' → "delete"
# 예: 'rm -rf /tmp/scv-x/a "/private/tmp/b"' → ""
# 예: 'git stash push -m wip' → ""
# 예: 'echo "git push 는 나중에"' → ""
# 예: 'git branch -D old-work' → "delete"
# 예: 'timeout 9 bash core/scripts/pr-helper.sh demo' → "pr"
# 예: 'sed -n 1,9p core/scripts/pr-helper.sh' → ""
scv_lead_irreversible_kind() {
  local cmd="${1:-}" seg w first sub i n rank=0 r outside named=0
  local g="git" h="gh" d="rm" s="pr-helper.sh"
  # 세지 않을 때는 낱말이 될 수 없는 빈칸을 둔다 — "-" 를 두었더니 "- " 로 시작하는 글 줄이 모두 지우기로 읽혔다(2026-12-22).
  [[ "${2:-}" != "rest" ]] || d=" "
  local LC_ALL=C IFS=$' \t\n'; local -a words
  # 따옴표는 나눴다 붙여 뗀다 — ${seg//…} 로 떼면 긴 글 뒤의 토막에서 옛 bash 로 23초가 걸렸다(3만 6천 자, 지금 1초 · 2026-12-25 측정).
  while IFS= read -r seg; do
    [[ "$seg" != *[\"\']* ]] || { IFS="\"'"; read -ra words <<< "$seg"; IFS=""; seg="${words[*]}"; IFS=$' \t\n'; }
    [[ "$seg" != *"$s"* ]] || named=1
    words=()
    read -ra words <<< "$seg"
    n="${#words[@]}"; i=0
    while [[ "$i" -lt "$n" ]]; do
      w="${words[$i]}"; w="${w#(}"; w="${w#\{}"
      case "$w" in
        ""|sudo|command|env|nohup|time|exec|*=*) i=$((i + 1)) ;;
        *) break ;;
      esac
    done
    [[ "$i" -lt "$n" ]] || continue
    first="${words[$i]}"; first="${first#(}"; first="${first##*/}"; r=0
    if [[ "$first" == "$h" ]]; then
      case " ${words[*]:$((i + 1))} " in
        *" release create "*) r=4 ;;
        *" pr create "*|*" pr merge "*) r=3 ;;
      esac
    elif [[ "$first" == "$g" ]]; then
      i=$((i + 1)); sub=""
      while [[ "$i" -lt "$n" ]]; do
        w="${words[$i]}"
        case "$w" in
          -C|-c|--git-dir|--work-tree) i=$((i + 2)) ;;
          -*) i=$((i + 1)) ;;
          *) sub="$w"; break ;;
        esac
      done
      case "$sub" in
        push) r=2 ;;
        branch) case " ${words[*]:$i} " in *" -D "*|*" -d "*|*" --delete "*) r=1 ;; esac ;;
        clean) r=1 ;;
        reset) case " ${words[*]:$i} " in *" --hard "*) r=1 ;; esac ;;
      esac
    elif [[ "$first" == "$d" ]]; then
      outside=0; i=$((i + 1))
      while [[ "$i" -lt "$n" ]]; do
        w="${words[$i]}"; i=$((i + 1))
        case "$w" in
          -*) ;;
          /tmp/*|/private/tmp/*|/var/folders/*|/private/var/folders/*) ;;
          *) outside=1 ;;
        esac
      done
      [[ "$outside" -eq 1 ]] && r=1
    fi
    [[ "$r" -gt "$rank" ]] && rank="$r"
  done <<< "$(scv_lead_segments "$cmd")"
  # PR 스크립트는 이름이 나왔다고 PR 이 아니다 — 읽기만 하는 명령은 지나가고, 돌리거나 돌리는지 모르는 명령만 센다.
  if (( named && rank < 3 )) && [[ -n "$(scv_lead_runs_script "$cmd" "$s")" ]]; then rank=3; fi
  case "$rank" in
    4) printf 'release' ;;
    3) printf 'pr' ;;
    2) printf 'push' ;;
    1) printf 'delete' ;;
  esac
  return 0
}

# @pure
# 역할: 경로 앞의 변수를 값으로 바꾼다 — 그 이름이 명령에 한 번만 나오고(곧 그 대입), 대입이 조건 · 반복 · 괄호보다 앞에서 홀로 선 문장이며 값이 글자 그대로일 때만. 다른 값일 수 있으면 "?", 변수로 시작하지 않으면 그대로 낸다(지울 곳을 볼 때 쓴다 — 틀리게 풀면 밖을 지우게 된다)
# 종류: 변환/lead
# 예: '$S/a' 'S=/tmp/w; rm -rf "$S/a"' → "/tmp/w/a"
# 예: '$D' $'S=/tmp/w\nD="$S/a"\nrm -rf "$D"' → "/tmp/w/a"
# 예: '$S/a' 'S=/tmp/w; S=/r; rm -rf "$S/a"' → "?"
# 예: '$S/a' 'S=/tmp/w ls; rm -rf "$S/a"' → "?"
# 예: '$S/a' 'rm -rf "$S/a"' → "?"
# 예: 'src/a' 'rm src/a' → "src/a"
scv_lead_sure_path() {
  local p="${1:-}" cmd="${2:-}" name tail val rest pre nl=$'\n' i c re
  local var='^\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?(.*)$' turn='(^|[[:space:];&|])(then|else|elif|do|case|if|while|until|for)([[:space:]]|$)'
  for i in 1 2 3 4; do
    [[ "$p" == '$'* ]] || { printf '%s' "$p"; return 0; }
    [[ "$p" =~ $var ]] || break
    name="${BASH_REMATCH[1]}"; tail="${BASH_REMATCH[2]}"
    # 이름이 변수로 쓰인 것($이름 · ${이름}) 말고 한 번 더 나오면 값이 바뀔 수 있다(다시 정함 · 반복 · 읽기).
    rest="$cmd"; c=0; re="(^|[^A-Za-z0-9_\${])$name([^A-Za-z0-9_]|\$)"
    while [[ "$rest" =~ $re ]]; do c=$((c + 1)); (( c < 2 )) || break; rest="${rest#*"${BASH_REMATCH[0]}"}"; done
    (( c == 1 )) || break
    re="(^|[;$nl])[[:space:]]*(export |local |declare )?$name=(\"[^\"]*\"|'[^']*'|[^[:space:];&|\"']+)[ ]*(;|&&|$nl|\$)"
    [[ "$cmd" =~ $re ]] || break
    val="${BASH_REMATCH[3]}"; pre="${cmd%%"${BASH_REMATCH[0]}"*}"
    [[ "$pre" != *"("* && ! "$pre" =~ $turn ]] || break
    [[ "$val" != "'"* || "$val" != *'$'* ]] || break
    val="${val#[\"\']}"; val="${val%[\"\']}"
    [[ -n "$val" && "$val" != *[[:space:]\`]* && "$val" != *'$('* ]] || break
    p="$val$tail"
  done
  printf '?'
}

# @pure
# 역할: 셸 명령의 rm 이 지울 경로를 한 줄에 하나씩, 있는 폴더를 붙인 절대 경로로 낸다 — 어디인지 글만으로 확실하지 않으면 그 줄은 "?"(풀 수 없는 변수 · 명령 치환 · 중괄호 · 물결 · 윗 폴더 .. · 마지막 이름이 아닌 자리의 별표 · 같은 명령에서 만든 링크). 폴더를 옮긴 뒤의 지우기는 && 로 이어졌을 때만 옮긴 곳으로 보고, 아니면 옮기기 앞의 곳도 함께 낸다. rm 이 없으면 빈 글
# 종류: 꺼내기/gate
# 예: 'rm -rf /tmp/w/a "b.txt"' /r → $'/tmp/w/a\n/r/b.txt'
# 예: 'S=/tmp/w; rm -rf "$S/a"' /r → "/tmp/w/a"
# 예: 'cd /tmp/w && rm -rf a 2>/dev/null' /r → "/tmp/w/a"
# 예: 'cd /tmp/w; rm -rf a' /r → $'/tmp/w/a\n/r/a'
# 예: 'rm -rf /tmp/w/*' /r → "/tmp/w/*"
# 예: 'rm -rf /tmp/w/../../r "$X/a" /tmp/*/a' /r → $'?\n?\n?'
# 예: 'ln -s /r /tmp/w/l && rm -rf /tmp/w/l/a' /r → "?"
# 예: 'echo "rm -rf /"' /r → ""
scv_lead_rm_targets() {
  local cmd="${1:-}" base="${2:-}" flat="" seg w first i n t b dir last sure=0 tight=1 files linked=0 out="" d="rm" l="ln" NL=$'\n' more=""
  local olds="" lt=$'\x3c' gt=$'\x3e' amp='&'
  local LC_ALL=C IFS=$' \t\n'; local -a words
  [[ "$cmd" == *"$d"* ]] || return 0
  # 감싼 것을 벗기면 다른 글이 되는 명령은 벗긴 글의 지울 곳도 함께 낸다(세 번째 값은 그 안쪽 부름의 표시).
  if [[ "${3:-}" != "bare" ]]; then
    more="$(scv_lead_unwrap "$cmd")"
    if [[ "$more" == "$cmd" ]]; then more=""; else more="$(scv_lead_rm_targets "$more" "$base" bare)"; fi
  fi
  [[ "$cmd" != *"("* ]] || tight=0
  [[ "$base" == /* ]] || base="?"
  base="${base%/}"
  # && 로 이어진 토막에는 앞에 @and 를 붙여 둔다 — 토막만 보면 ; 로 나뉜 것과 구별되지 않는다. 2 를 1 로 잇는 표시는 뺀다.
  # 줄마다 바꾼다 — 긴 글을 한꺼번에 바꾸면 옛 bash(3.2)가 훅의 한도 5초를 넘겨 막을 명령이 지나간다(실제 명령 1만 3천 자에 54초 넘게, 지금 0.3초 · 2026-12-25 측정).
  while IFS= read -r seg; do
    [[ "$seg" != *"$amp"* ]] || { seg="${seg//[0-9]"$gt$amp"[0-9]/ }"; seg="${seg//"$amp$amp"/; @and }"; }
    flat="$flat$seg$NL"
  done <<< "$cmd"
  flat="${flat%"$NL"}"
  while IFS= read -r seg; do
    b=0; [[ "$seg" != *\\* ]] || b=1
    [[ "$seg" != *[\"\']* ]] || { IFS="\"'"; read -ra words <<< "$seg"; IFS=""; seg="${words[*]}"; IFS=$' \t\n'; }
    words=()
    read -ra words <<< "$seg"
    n="${#words[@]}"; i=0
    [[ "$n" -gt 0 ]] || continue
    if [[ "${words[0]}" == "@and" ]]; then i=1; else sure=0; fi
    while [[ "$i" -lt "$n" ]]; do
      w="${words[$i]}"; w="${w#(}"; w="${w#\{}"
      case "$w" in
        ""|sudo|command|env|nohup|time|exec|*=*) i=$((i + 1)) ;;
        *) break ;;
      esac
    done
    [[ "$i" -lt "$n" ]] || continue
    first="${words[$i]}"; first="${first#(}"; first="${first##*/}"; i=$((i + 1))
    case "$first" in
      "$l") linked=1; continue ;;
      cd|pushd|popd)
        t="$(scv_lead_sure_path "${words[$i]:-}" "$cmd")"
        case "$t" in ""|-*|*[\$\`\(\)\{\}\~\*\?\[]*) t="?" ;; esac
        case "/$t/" in */../*) t="?" ;; esac
        [[ "$first" != "popd" && "$b" -eq 0 ]] || t="?"
        olds="$olds$NL$base"
        if [[ "$t" == /* ]]; then base="${t%/}"
        elif [[ "$t" == "?" || "$base" == "?" || ( "$sure" -eq 0 && "$olds" != "$NL$base" ) ]]; then base="?"
        else base="$base/${t#./}"; base="${base%/}"; fi
        sure="$tight"; continue ;;
      "$d") ;;
      *) continue ;;
    esac
    files=0
    while [[ "$i" -lt "$n" ]]; do
      t="${words[$i]}"; i=$((i + 1))
      case "$t" in
        "$gt/dev/null"|[0-9]"$gt/dev/null") continue ;;
        --) files=1; continue ;;
        -*) [[ "$files" -eq 1 ]] || continue ;;
      esac
      t="$(scv_lead_sure_path "$t" "$cmd")"
      [[ "$b" -eq 0 ]] || t="?"
      case "$t" in *[\$\`\(\)\{\}\~\[]*|*"$lt"*|*"$gt"*|""|"?") t="?" ;; esac
      case "/$t/" in */../*) t="?" ;; esac
      if [[ "$t" != "?" && "$t" == *[\*\?]* ]]; then
        # 별표는 마지막 이름에만 — 가운데 별표와 빗금이 뒤따르는 별표는 링크를 지나 밖으로 갈 수 있다.
        last="${t##*/}"; dir="${t%"$last"}"
        [[ -n "$last" && "$last" != .* && "$dir" != *[\*\?]* ]] || t="?"
      fi
      if [[ "$t" == "?" || "$t" == /* ]]; then out="$out$NL$t"; continue; fi
      while [[ "$t" == ./* ]]; do t="${t#./}"; done
      if [[ "$base" == "?" ]]; then out="$out$NL?"; else out="$out$NL$base/$t"; fi
      [[ "$sure" -eq 0 && -n "$olds" ]] || continue
      while IFS= read -r dir; do
        [[ -n "$dir" ]] || continue
        if [[ "$dir" == "?" ]]; then out="$out$NL?"; else out="$out$NL$dir/$t"; fi
      done <<< "$olds"
    done
  done <<< "$(scv_tc_shell_segments "$flat")"
  [[ -z "$out" || "$linked" -eq 0 ]] || out="$NL?"
  # 벗긴 글에서만 나온 곳만 더한다 — 같은 곳을 두 번 내지 않는다.
  while IFS= read -r t; do
    [[ -z "$t" || "$out$NL" == *"$NL$t$NL"* ]] || out="$out$NL$t"
  done <<< "$more"
  printf '%s' "${out#"$NL"}"
}

# @pure
# 역할: 도는 다른 에이전트들이 고친 파일을 한 줄에 하나씩 고른다 — 고친 파일 목록("이름<탭>파일" 줄들)에서 장부 상태에 도는 에이전트(worker)로 나오고 나 자신이 아닌 것
# 종류: 고르기/lead
# 예: $'worker\tA\tP\t1\t일\t1\trunning\nworker\tB\tQ\t1\t일\t1\trunning' $'A\t/t/a\nB\t/t/b\nC\t/t/c' A → "/t/b"
# 예: "" $'B\t/t/b' A → ""
scv_lead_others_files() {
  local files="${2:-}" me="${3:-}" T=$'\t' NL=$'\n' kind who path rest live=$'\n' sep=""
  # 도는 다른 에이전트의 이름만 먼저 추린다 — 파일 줄마다 상태 전체를 다시 훑지 않게.
  while IFS="$T" read -r kind who rest; do
    [[ "$kind" == "worker" && -n "$who" && "$who" != "$me" && "$live" != *"$NL$who$NL"* ]] || continue
    live="$live$who$NL"
  done <<< "${1:-}"
  [[ "$live" != "$NL" ]] || return 0
  while IFS="$T" read -r who path; do
    [[ -n "$path" && "$live" == *"$NL$who$NL"* ]] || continue
    printf '%s%s' "$sep" "$path"; sep="$NL"
  done <<< "$files"
}

# @pure
# 역할: 지울 곳이 모두 자기 임시 폴더 안인지 1|0 으로 정한다 — 링크를 푼 실제 경로가 시스템 임시 폴더 안이고, 프로젝트(root)와 겹치지 않고, 다른 세션의 이름이 붙은 폴더가 아니고, 이 세션의 이름이 붙은 폴더면 그 두 칸 아래이고(바로 아래는 이 세션의 에이전트들이 함께 쓴다), 다른 에이전트가 고친 파일을 담지 않아야 한다. 하나라도 아니거나 "?" 가 있으면 0
# 종류: 판정/gate
# 예: $'/private/tmp/w/a\n/tmp/b' /r s1 "" → "1"
# 예: '/private/tmp/w/a' /private/tmp/w s1 "" → "0"
# 예: '/usr/x' /r s1 "" → "0"
# 예: $'/tmp/w/a\n?' /r s1 "" → "0"
# 예: '/tmp/*' /r s1 "" → "0"
# 예: '/tmp/c/s1/t' /r s1 "" → "0"
# 예: '/tmp/c/s1/t/a' /r "s1 s0" "" → "1"
# 예: '/tmp/c/11111111-2222-3333-4444-555555555555/t/a' /r s1 "" → "0"
# 예: '/tmp/w/a' /r s1 '/tmp/w/a/x.sh' → "0"
# 예: "" /r s1 "" → "0"
scv_lead_temp_own() {
  local paths="${1:-}" root="${2:-}" mine=" ${3:-} " others="${4:-}" p q c deep other
  local h='[0-9a-f]' id; id="^$h{8}-$h{4}-$h{4}-$h{4}-$h{12}\$"
  local -a parts
  root="${root%/}"
  [[ -n "$paths" && -n "$root" ]] || { printf '0'; return 0; }
  while IFS= read -r p; do
    q="${p%/}"
    # 이름이 별표로 시작하면 그 폴더의 모두와 같다 — 폴더 자체를 지우는 것으로 본다.
    case "${q##*/}" in [\*\?]*) q="${q%/*}" ;; esac
    case "$q" in
      /tmp/?*|/private/tmp/?*|/var/folders/*/*/*/?*|/private/var/folders/*/*/*/?*) ;;
      *) printf '0'; return 0 ;;
    esac
    [[ "$q/" != "$root/"* && "$root/" != "$q/"* ]] || { printf '0'; return 0; }
    deep=-1; parts=()
    IFS=/ read -ra parts <<< "$q"
    for c in "${parts[@]}"; do
      [[ "$deep" -lt 0 ]] || deep=$((deep + 1))
      [[ -n "$c" ]] || continue
      if [[ "$mine" == *" $c "* ]]; then [[ "$deep" -ge 0 ]] || deep=0
      elif [[ "$deep" -lt 0 && "$c" =~ $id ]]; then printf '0'; return 0; fi
    done
    [[ "$deep" -lt 0 || "$deep" -ge 2 ]] || { printf '0'; return 0; }
    while IFS= read -r other; do
      [[ -z "$other" || "$other/" != "$q/"* ]] || { printf '0'; return 0; }
    done <<< "$others"
  done <<< "$paths"
  printf '1'
}

# @pure
# 역할: 에이전트의 되돌릴 수 없는 일을 넘길지 정한다 — 그 에이전트의 그 일에 아직 쓰지 않은 허가가 있으면 빈 글(넘김), 없으면 막는 까닭(멈추고 보고하라)
# 종류: 판정/gate
# 예: pr $'worker\tA\tP\t4-6\t범위\t1\trunning\npermit\tA\tpr' A → ""
# 예: pr $'worker\tA\tP\t4-6\t범위\t1\trunning' A → "SCV 지휘: 되돌릴 수 없는 일(pr)은 사람의 허가 뒤에만 한다 — 이 명령은 하지 말고, 멈추고 보고하라: 무엇을 하려 했는지와 그 명령을 끝 보고에 적는다. 허가는 지휘 세션이 사람에게 선택 창으로 받아 장부에 적는다(허가 하나에 일 하나)."
# 예: release $'permit\tA\tpr' A → "SCV 지휘: 되돌릴 수 없는 일(release)은 사람의 허가 뒤에만 한다 — 이 명령은 하지 말고, 멈추고 보고하라: 무엇을 하려 했는지와 그 명령을 끝 보고에 적는다. 허가는 지휘 세션이 사람에게 선택 창으로 받아 장부에 적는다(허가 하나에 일 하나)."
# 예: "" "" A → ""
scv_lead_permit_gate() {
  local act="${1:-}" state="${2:-}" agent="${3:-}" T=$'\t' NL=$'\n'
  [[ -n "$act" && -n "$agent" ]] || return 0
  [[ "$NL$state$NL" == *"${NL}permit$T$agent$T$act$NL"* ]] && return 0
  printf '%s' "SCV 지휘: 되돌릴 수 없는 일($act)은 사람의 허가 뒤에만 한다 — 이 명령은 하지 말고, 멈추고 보고하라: 무엇을 하려 했는지와 그 명령을 끝 보고에 적는다. 허가는 지휘 세션이 사람에게 선택 창으로 받아 장부에 적는다(허가 하나에 일 하나)."
}

# @pure
# 역할: 허가를 장부에 적은 뒤 에이전트에게 전달할 한 줄을 만든다 — 사람의 답을 글자 그대로 싣고, 허가 하나가 일 하나임을 알린다
# 종류: 조립/lead
# 예: "PR 을 만들어도 됨" pr → "허가됨(pr) — 사람의 답: PR 을 만들어도 됨 — 이 허가는 이 일 한 번에만 쓰인다. 다른 되돌릴 수 없는 일은 다시 멈추고 보고한다."
# 예: "" pr → ""
scv_lead_permit_line() {
  local answer="${1:-}" act="${2:-}"
  [[ -n "$answer" ]] || return 0
  printf '%s' "허가됨($act) — 사람의 답: $answer — 이 허가는 이 일 한 번에만 쓰인다. 다른 되돌릴 수 없는 일은 다시 멈추고 보고한다."
}

# @pure
# 역할: 일하는 중에 온 말의 갈래 이름을 장부에 쓰는 영문 이름으로 맞춘다 — 추가(add) · 변경(change) · 삭제(delete). 모르는 이름이면 아무것도 내지 않는다
# 종류: 변환/lead
# 예: "추가" → "add"
# 예: change → "change"
# 예: "삭제" → "delete"
# 예: rename → ""
scv_lead_change_kind() {
  case "${1:-}" in
    add|"추가") printf 'add' ;;
    change|"변경") printf 'change' ;;
    delete|"삭제") printf 'delete' ;;
  esac
  return 0
}

# @pure
# 역할: 그 계획의 그 단계에 연관된 에이전트 하나를 고른다 — 묶음에 그 단계가 든 에이전트면 own, 없으면 같은 계획에서 가장 나중에 띄운 에이전트를 plan 으로 낸다. 그 계획의 에이전트가 없으면 아무것도 내지 않는다(다른 계획의 에이전트는 고르지 않는다)
# 종류: 고르기/lead
# 예: $'worker\tA\tP\t1-3\t범위\t1\trunning\nworker\tB\tQ\t1-3\t범위\t2\trunning' P 2 → $'A\town'
# 예: $'worker\tA\tP\t1-3\t범위\t1\trunning' P 5 → $'A\tplan'
# 예: $'worker\tA\tP\t1-3\t범위\t1\trunning' Q 2 → ""
# 예: "" P 2 → ""
scv_lead_related() {
  local state="${1:-}" plan="${2:-}" step="${3:-}" T=$'\t'
  local tag agent p steps rest own="" same=""
  [[ -n "$plan" ]] || return 0
  while IFS="$T" read -r tag agent p steps rest; do
    [[ "$tag" == "worker" && "$p" == "$plan" ]] || continue
    same="$agent"
    if [[ -z "$own" && "$step" =~ ^[0-9]+$ && " $(scv_lead_bundle_numbers "$steps") " == *" $step "* ]]; then own="$agent"; fi
  done <<< "$state"
  if [[ -n "$own" ]]; then printf '%s\t%s' "$own" own
  elif [[ -n "$same" ]]; then printf '%s\t%s' "$same" plan
  fi
  return 0
}

# @pure
# 역할: 계획의 그 단계가 끝났는지 본다 — 그 계획의 닫힌 단계 번호가 그 단계 이상이거나 단계 줄에 끝 표시가 있으면 done, 단계 줄이 있고 끝나지 않았으면 todo, 단계를 모르면 아무것도 내지 않는다
# 종류: 판정/lead
# 예: $'1\tdone\tA\n2\t\tB' "" P 1 → "done"
# 예: $'1\t\tA\n2\t\tB' $'closed\tP\t3' P 2 → "done"
# 예: $'1\t\tA\n2\tdoing\tB' "" P 2 → "todo"
# 예: $'1\t\tA' "" P 9 → ""
# 예: "" "" P "" → ""
scv_lead_step_state() {
  local rows="${1:-}" state="${2:-}" plan="${3:-}" step="${4:-}" T=$'\t'
  local tag p n rest line num mark
  [[ "$step" =~ ^[0-9]+$ ]] || return 0
  while IFS="$T" read -r tag p n rest; do
    [[ "$tag" == "closed" && "$p" == "$plan" && "$n" =~ ^[0-9]+$ ]] || continue
    if (( 10#$n >= 10#$step )); then printf 'done'; return 0; fi
  done <<< "$state"
  # 단계 줄은 가운데 칸(표시)이 빌 수 있다 — 탭으로 나눠 읽으면 빈 칸이 사라지므로 글자 자르기로 읽는다.
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    num="${line%%"$T"*}"
    [[ "$num" == "$step" ]] || continue
    rest="${line#*"$T"}"; mark="${rest%%"$T"*}"
    if [[ "$mark" == "done" ]]; then printf 'done'; else printf 'todo'; fi
    return 0
  done <<< "$rows"
  return 0
}

# @pure
# 역할: 일하는 중에 온 추가 · 변경 · 삭제를 어디로 보낼지 정한다 — 그 단계를 맡은 에이전트가 있으면 그 에이전트에게(추가는 after: 하던 뒤 이어서, 변경 · 삭제는 first: 내려놓고 먼저). 맡은 에이전트가 없고 아직 시작 전 단계면 plan(계획 글만 고침). 같은 계획의 에이전트만 있으면 그 에이전트에게, 아무도 없으면 launch(새 에이전트를 뒤에서 띄움)
# 종류: 판정/lead
# 예: add own todo → "after"
# 예: delete own done → "first"
# 예: change plan todo → "plan"
# 예: change plan done → "first"
# 예: add "" "" → "launch"
# 예: delete "" todo → "plan"
# 예: rename own todo → ""
scv_lead_route() {
  local kind="${1:-}" mark="${2:-}" step="${3:-}"
  case "$kind" in add|change|delete) ;; *) return 0 ;; esac
  if [[ "$mark" != "own" && "$step" == "todo" ]]; then printf 'plan'; return 0; fi
  case "$mark" in
    own|plan) if [[ "$kind" == "add" ]]; then printf 'after'; else printf 'first'; fi ;;
    *) printf 'launch' ;;
  esac
  return 0
}

# @pure
# 역할: 연관 에이전트에게 전달할 글을 만든다 — 추가는 하던 단계를 마친 뒤 이어서, 변경 · 삭제는 하던 일을 내려놓고 먼저 한 뒤 돌아가게 한다. 삭제는 지울 파일을 적고 이 요청이 곧 허가임을 알린다(파일이 없으면 지우기 앞에서 멈추고 보고). 받은 말은 글자 그대로 싣는다
# 종류: 조립/lead
# 예: add "색을 파랑으로" "" 2 → "[SCV 지휘 · 추가] 하던 단계를 마친 뒤 이어서 한다(계획의 2단계): 색을 파랑으로"
# 예: change "색을 파랑으로" "" "" → "[SCV 지휘 · 변경] 하던 일을 내려놓고 이것부터 한다. 끝나면 하던 일로 돌아간다: 색을 파랑으로"
# 예: delete "메모 기능 삭제" "notes/c.txt" 3 → "[SCV 지휘 · 삭제] 하던 일을 내려놓고 이것부터 지운다(계획의 3단계). 이 요청이 곧 허가다 — 지울 파일: notes/c.txt (이 파일만, rm 으로 하나씩 지운다). 끝나면 하던 일로 돌아간다: 메모 기능 삭제"
# 예: delete "메모 기능 삭제" "" "" → "[SCV 지휘 · 삭제] 하던 일을 내려놓고 이것부터 한다. 지울 파일이 정해지지 않았다 — 지우기 앞에서 멈추고 보고한다. 끝나면 하던 일로 돌아간다: 메모 기능 삭제"
# 예: add "색을 파랑으로" "" "" /p/lead.sh /r/scv/journal s1 A → '[SCV 지휘 · 추가] 하던 단계를 마친 뒤 이어서 한다: 색을 파랑으로 — 이 일을 마치면 이 끝 명령을 한 번 실행한다: SCV_JOURNAL_DIR="/r/scv/journal" bash "/p/lead.sh" forward-done --session s1 --agent A --kind add'
# 예: rename "x" "" "" → ""
scv_lead_forward_text() {
  local kind="${1:-}" words="${2:-}" files="${3:-}" step="${4:-}" at="" out=""
  local script="${5:-}" journal="${6:-}" session="${7:-}" agent="${8:-}"
  [[ "$step" =~ ^[0-9]+$ ]] && at="(계획의 ${step}단계)"
  case "$kind" in
    add) out="[SCV 지휘 · 추가] 하던 단계를 마친 뒤 이어서 한다$at: $words" ;;
    change) out="[SCV 지휘 · 변경] 하던 일을 내려놓고 이것부터 한다$at. 끝나면 하던 일로 돌아간다: $words" ;;
    delete)
      if [[ -n "$files" ]]; then
        out="[SCV 지휘 · 삭제] 하던 일을 내려놓고 이것부터 지운다$at. 이 요청이 곧 허가다 — 지울 파일: $files (이 파일만, rm 으로 하나씩 지운다). 끝나면 하던 일로 돌아간다: $words"
      else
        out="[SCV 지휘 · 삭제] 하던 일을 내려놓고 이것부터 한다$at. 지울 파일이 정해지지 않았다 — 지우기 앞에서 멈추고 보고한다. 끝나면 하던 일로 돌아간다: $words"
      fi ;;
    *) return 0 ;;
  esac
  if [[ -n "$script" && -n "$journal" && -n "$session" && -n "$agent" ]]; then
    out="$out — 이 일을 마치면 이 끝 명령을 한 번 실행한다: SCV_JOURNAL_DIR=\"$journal\" bash \"$script\" forward-done --session $session --agent $agent --kind $kind"
  fi
  printf '%s' "$out"
  return 0
}

# @pure
# 역할: 에이전트가 넘겨받은 일 가운데 아직 끝 줄이 없는 것을 고른다 — 갈래를 주면 그 갈래의 열린 전달이 있을 때만 그 갈래를, 주지 않으면 가장 먼저 넘겨받은 열린 전달의 갈래를 낸다. 없으면 아무것도 내지 않는다(끝 줄을 두 번 적지 않게 한다)
# 종류: 판정/lead
# 예: $'forward\t1\ts1\tA\tP\t1-3\tdelete\t-\t지워' A delete → "delete"
# 예: $'forward\t1\ts1\tA\tP\t1-3\tdelete\t-\t지워\nfinish\t2\ts1\tA\tP\t1-3\tdelete\t-\t-' A delete → ""
# 예: $'forward\t1\ts1\tA\tP\t1-3\tadd\t-\tx\nforward\t2\ts1\tA\tP\t1-3\tchange\t-\ty' A "" → "add"
# 예: $'forward\t1\ts1\tA\tP\t1-3\tadd\t-\tx' A delete → ""
# 예: $'forward\t1\ts1\tA\tP\t1-3\tadd\t-\tx' B add → ""
# 예: "" A add → ""
scv_lead_forward_done() {
  local rows="${1:-}" agent="${2:-}" want="${3:-}" T=$'\t'
  local kind time session who plan steps what rest i k n=0 hit
  local -a open=()
  [[ -n "$agent" ]] || return 0
  while IFS="$T" read -r kind time session who plan steps what rest; do
    [[ "$who" == "$agent" ]] || continue
    case "$kind" in
      forward) open[n]="$what"; n=$((n + 1)) ;;
      finish)
        hit=-1
        for ((i = 0; i < n; i++)); do [[ "${open[i]}" == "$what" ]] && { hit=$i; break; }; done
        [[ "$hit" -ge 0 ]] || continue
        k=0; for ((i = 0; i < n; i++)); do [[ "$i" -eq "$hit" ]] || { open[k]="${open[i]}"; k=$((k + 1)); }; done; n=$k ;;
    esac
  done <<< "$rows"
  for ((i = 0; i < n; i++)); do
    if [[ -z "$want" || "${open[i]}" == "$want" ]]; then printf '%s' "${open[i]}"; return 0; fi
  done
  return 0
}

# @pure
# 역할: 지울 허가로 적어도 되는 경로인지 보고, 프로젝트 안의 경로로 맞춰 낸다 — 별표 같은 무늬 · 변수 · 물결 · 윗 폴더(..)가 들었거나 프로젝트 밖이거나 프로젝트 전체면 아무것도 내지 않는다. 폴더는 끝에 / 를 붙여 적은 것만 폴더로 본다
# 종류: 변환/lead
# 예: notes/c.txt /r → "notes/c.txt"
# 예: ./notes/ /r → "notes/"
# 예: /r/notes/c.txt /r → "notes/c.txt"
# 예: 'notes/*.txt' /r → ""
# 예: ../x /r → ""
# 예: /etc/hosts /r → ""
# 예: ./ /r → ""
scv_lead_grant_path() {
  local p="${1:-}" root="${2:-}" tail=""
  root="${root%/}"
  case "$p" in ""|*[\*\?\[\$\`~]*|*..*) return 0 ;; esac
  case "$p" in
    "$root"/*) [[ -n "$root" ]] || return 0; p="${p#"$root"/}" ;;
    /*) return 0 ;;
  esac
  while [[ "$p" == ./* ]]; do p="${p#./}"; done
  [[ "$p" == */ ]] && tail="/"
  while [[ "$p" == */ ]]; do p="${p%/}"; done
  [[ -n "$p" && "$p" != "." ]] || return 0
  printf '%s' "$p$tail"
}

# @pure
# 역할: 에이전트의 지우기 명령이 받은 지울 허가로 모두 덮이는지 본다 — rm 으로 지우는 프로젝트 안의 파일 하나하나가 그 에이전트가 받은 허가(같은 파일, 또는 / 로 끝나는 허가의 그 폴더와 그 아래)에 들 때만, 쓰인 허가를 한 줄에 하나씩 낸다. 폴더를 옮기는 토막 · 무늬 · 변수 · 프로젝트 밖 경로 · 다른 되돌릴 수 없는 일이 섞였거나 허가에 없는 파일이 하나라도 있으면 아무것도 내지 않는다
# 종류: 판정/gate
# 예: 'rm notes/c.txt' $'grant\tA\tnotes/c.txt' A /r /r → "notes/c.txt"
# 예: 'rm -f ./c.txt' $'grant\tA\tnotes/c.txt' A /r /r/notes → "notes/c.txt"
# 예: 'rm -rf notes/old' $'grant\tA\tnotes/old/' A /r /r → "notes/old/"
# 예: 'rm notes/c.txt notes/a.txt' $'grant\tA\tnotes/c.txt' A /r /r → ""
# 예: 'rm notes/*.txt' $'grant\tA\tnotes/c.txt' A /r /r → ""
# 예: 'cd notes && rm c.txt' $'grant\tA\tnotes/c.txt' A /r /r → ""
# 예: 'rm notes/c.txt && git clean -fd' $'grant\tA\tnotes/c.txt' A /r /r → ""
# 예: 'rm notes/c.txt' $'grant\tA\tnotes/c.txt' B /r /r → ""
scv_lead_delete_covered() {
  local cmd="${1:-}" state="${2:-}" agent="${3:-}" root="${4:-}" cwd="${5:-}"
  local T=$'\t' NL=$'\n' seg w first i n t tag a g hit rel used=""
  local d="rm" lt=$'\x3c' gt=$'\x3e'
  local IFS=$' \t\n'; local -a words
  [[ -n "$cmd" && -n "$agent" && -n "$root" ]] || return 0
  root="${root%/}"; cwd="${cwd%/}"
  case "$cwd" in
    ""|"$root") rel="" ;;
    "$root"/*) rel="${cwd#"$root"/}/" ;;
    *) return 0 ;;
  esac
  while IFS= read -r seg; do
    [[ "$seg" != *[\"\']* ]] || { IFS="\"'"; read -ra words <<< "$seg"; IFS=""; seg="${words[*]}"; IFS=$' \t\n'; }
    words=()
    read -ra words <<< "$seg"
    n="${#words[@]}"; i=0
    while [[ "$i" -lt "$n" ]]; do
      w="${words[$i]}"; w="${w#(}"; w="${w#\{}"
      case "$w" in
        ""|sudo|command|env|nohup|time|exec|*=*) i=$((i + 1)) ;;
        *) break ;;
      esac
    done
    [[ "$i" -lt "$n" ]] || continue
    first="${words[$i]}"; first="${first#(}"; first="${first##*/}"
    case "$first" in cd|pushd|popd) return 0 ;; esac
    if [[ "$first" != "$d" ]]; then
      [[ -z "$(scv_lead_irreversible_kind "$seg" rest)" ]] || return 0
      continue
    fi
    i=$((i + 1))
    while [[ "$i" -lt "$n" ]]; do
      t="${words[$i]}"; i=$((i + 1))
      case "/$t/" in */../*) return 0 ;; esac
      case "$t" in
        -*) continue ;;
        /tmp/*|/private/tmp/*|/var/folders/*|/private/var/folders/*) continue ;;
        *[\*\?\[\$\`~\)\}]*|*"$lt"*|*"$gt"*|*..*) return 0 ;;
        "$root"/*) t="${t#"$root"/}" ;;
        /*) return 0 ;;
        *) while [[ "$t" == ./* ]]; do t="${t#./}"; done; t="$rel$t" ;;
      esac
      while [[ "$t" == */ ]]; do t="${t%/}"; done
      [[ -n "$t" && "$t" != "." ]] || return 0
      hit=""
      while IFS="$T" read -r tag a g; do
        [[ "$tag" == "grant" && "$a" == "$agent" && -n "$g" ]] || continue
        if [[ "$g" == "$t" ]] || [[ "$g" == */ && ( "${g%/}" == "$t" || "$t/" == "$g"* ) ]]; then hit="$g"; break; fi
      done <<< "$state"
      [[ -n "$hit" ]] || return 0
      [[ "$NL$used$NL" == *"$NL$hit$NL"* ]] || used="$used${used:+$NL}$hit"
    done
  done <<< "$(scv_lead_segments "$cmd")"
  printf '%s' "$used"
}

# @pure
# 역할: 셸 명령이 이름 붙은 스크립트를 부르는 곳마다, 그 스크립트에 넘긴 첫 낱말(무엇을 하라는 말)을 한 줄에 하나씩, 같은 말은 한 번만 낸다 — 스크립트 경로가 변수에 담겼으면 같은 명령 글의 대입 값으로 본다. 따옴표 안의 글과 다른 명령의 인자는 부르는 것이 아니다. 셋째 인자로 찾는 말들(공백 구분)을 주면 그중 처음 나온 말 하나만 낸다
# 종류: 꺼내기/lead
# 예: 'cd /x && bash "/p/scripts/lead.sh" route a --kind add' lead.sh → $'route\n'
# 예: 'S=/p/scripts/lead.sh; echo x | bash "$S" brief a; bash "$S" row b' lead.sh → $'brief\nrow\n'
# 예: 'bash /p/scripts/lead.sh brief a; bash /p/scripts/lead.sh row b' lead.sh 'route row' → "row"
# 예: 'grep -n "lead.sh route" docs/a.md' lead.sh → ""
# 예: 'cat /p/scripts/lead.sh' lead.sh → ""
scv_lead_script_calls() {
  local cmd="${1:-}" name="${2:-}" want="${3:-}" seg w first i n seen=" "
  local IFS=$' \t\n'; local -a words
  [[ -n "$name" && "$cmd" == *"$name"* ]] || return 0
  while IFS= read -r seg; do
    [[ "$seg" != *[\"\']* ]] || { IFS="\"'"; read -ra words <<< "$seg"; IFS=""; seg="${words[*]}"; IFS=$' \t\n'; }
    words=()
    read -ra words <<< "$seg"
    n="${#words[@]}"; i=0
    while [[ "$i" -lt "$n" ]]; do
      w="${words[$i]}"; w="${w#(}"; w="${w#\{}"
      case "$w" in
        ""|sudo|command|env|nohup|time|exec|*=*) i=$((i + 1)) ;;
        *) break ;;
      esac
    done
    [[ "$i" -lt "$n" ]] || continue
    first="${words[$i]}"; first="${first#(}"; first="${first##*/}"
    case "$first" in
      bash|sh|zsh)
        i=$((i + 1))
        while [[ "$i" -lt "$n" && "${words[$i]}" == -* ]]; do i=$((i + 1)); done
        [[ "$i" -lt "$n" ]] || continue ;;
    esac
    first="${words[$i]#(}"
    [[ "$first" != '$'* ]] || first="$(scv_tc_shell_resolve "$first" "$cmd")"
    w="${words[$((i + 1))]:-}"
    [[ "${first##*/}" == "$name" && -n "$w" ]] || continue
    if [[ -n "$want" ]]; then
      [[ " $want " != *" $w "* ]] || { printf '%s' "$w"; return 0; }
    elif [[ "$seen" != *" $w "* ]]; then seen="$seen$w "; printf '%s\n' "$w"; fi
  done <<< "$(scv_lead_segments "$cmd")"
  return 0
}

# @pure
# 역할: 셸 명령이 지휘 장부에 지울 허가를 적는 명령(지휘 입구의 route)인지 본다 — 그렇다면 "route", 아니면 빈 글. 에이전트가 스스로 지울 허가를 적지 못하게 막는 데 쓴다. 글 안의 낱말은 명령이 아니다
# 종류: 판정/gate
# 예: 'bash /p/scripts/lead.sh route scv/promote/p --kind delete --files a' → "route"
# 예: 'cd /x && /p/scripts/lead.sh route scv/promote/p --kind add' → "route"
# 예: 'bash /p/scripts/lead.sh brief scv/promote/p --bundle 1-3' → ""
# 예: 'echo "lead.sh route"' → ""
# 예: "" → ""
scv_lead_writes_grant() {
  scv_lead_script_calls "${1:-}" lead.sh route
}

# @pure
# 역할: 에이전트의 셸 명령이 요청 등록이나 가이드 읽음 표시를 부르는지 1|0 으로 정한다
# 종류: 판정/gate
# 예: 'bash "/p/scripts/model-prompting.sh" mark --model m' → "1"
# 예: 'S=/p/scripts/model-prompting.sh; printf x | bash "$S" register --model m' → "1"
# 예: 'bash /p/scripts/model-prompting.sh status --model m' → "0"
# 예: 'grep -n "model-prompting.sh register" a.md' → "0"
scv_lead_agent_registers() {
  if [[ -n "$(scv_lead_script_calls "${1:-}" model-prompting.sh 'mark register')" ]]; then printf '1'; else printf '0'; fi
}

# @pure
# 역할: 에이전트의 표시 · 등록을 멈추면서, 등록 없이 맡은 일을 이어서 하라고 알리는 글을 만든다
# 종류: 조립/lead
# 예: → "SCV 프롬프트(하위 에이전트): 하위 에이전트는 등록하지 않는다 — 요청은 일을 맡긴 세션이 등록하고, 에이전트의 쓰기는 등록이 없다는 이유로 막히지 않는다. 가이드 읽음 표시와 등록을 다시 부르지 말고, 등록 없이 맡은 일을 이어서 하라. 이 명령에 다른 일이 함께 있었으면 그 일만 다시 돌린다."
scv_lead_agent_register_text() {
  printf '%s' "SCV 프롬프트(하위 에이전트): 하위 에이전트는 등록하지 않는다 — 요청은 일을 맡긴 세션이 등록하고, 에이전트의 쓰기는 등록이 없다는 이유로 막히지 않는다. 가이드 읽음 표시와 등록을 다시 부르지 말고, 등록 없이 맡은 일을 이어서 하라. 이 명령에 다른 일이 함께 있었으면 그 일만 다시 돌린다."
}

# @pure
# 역할: 장부 상태에서 한 에이전트의 것 하나를 꺼낸다 — 무엇(scope · start · plan · steps)을 주면 도는 그 에이전트의 범위 · 띄운 시각 · 계획 · 단계 묶음. 도는 에이전트가 아니면 빈 글
# 종류: 꺼내기/lead
# 예: $'worker\tA\tP\t4-6\tsrc 를 고친다\t100\trunning' A scope → "src 를 고친다"
# 예: $'worker\tA\tP\t4-6\tsrc 를 고친다\t100\trunning' A start → "100"
# 예: $'worker\tA\tP\t4-6\tsrc 를 고친다\t100\trunning' B scope → ""
# 예: "" A scope → ""
scv_lead_agent_field() {
  local state="${1:-}" agent="${2:-}" what="${3:-}" T=$'\t' tag a plan steps scope start phase
  [[ -n "$agent" ]] || return 0
  while IFS="$T" read -r tag a plan steps scope start phase; do
    [[ "$tag" == "worker" && "$a" == "$agent" ]] || continue
    case "$what" in
      scope) [[ "$scope" == "-" ]] || printf '%s' "$scope" ;;
      start) printf '%s' "$start" ;;
      plan) printf '%s' "$plan" ;;
      steps) printf '%s' "$steps" ;;
    esac
    return 0
  done <<< "$state"
  return 0
}

# @pure
# 역할: 장부 상태에서 한 에이전트가 기다리는 일 하나의 계획과 단계 묶음을 "계획<탭>묶음"으로 꺼낸다 — 기다리는 일이 아니면 빈 글(허가를 적어도 되는지 볼 때 쓴다)
# 종류: 꺼내기/lead
# 예: $'wait\tA\tpr\tP\t4-6' A pr → $'P\t4-6'
# 예: $'wait\tA\tpr\tP\t4-6' A push → ""
# 예: "" A pr → ""
scv_lead_wait_of() {
  local state="${1:-}" agent="${2:-}" act="${3:-}" T=$'\t' tag a b plan steps
  [[ -n "$agent" && -n "$act" ]] || return 0
  while IFS="$T" read -r tag a b plan steps; do
    [[ "$tag" == "wait" && "$a" == "$agent" && "$b" == "$act" ]] || continue
    printf '%s\t%s' "$plan" "$steps"
    return 0
  done <<< "$state"
  return 0
}

# @pure
# 역할: 지휘 장부의 줄들에서 한 에이전트가 한 일로 마지막에 멈춘 시각(초)을 꺼낸다 — 그런 멈춤 보고가 없으면 빈 글(사람의 답이 멈춘 뒤에 왔는지 볼 때 쓴다)
# 종류: 꺼내기/lead
# 예: $'stop\t120\ts1\tA\tP\t4-6\tpr\t-\t-\nstop\t150\ts1\tA\tP\t4-6\tpr\t-\t-' A pr → "150"
# 예: $'stop\t120\ts1\tA\tP\t4-6\tpr\t-\t-' A push → ""
# 예: "" A pr → ""
scv_lead_stop_time() {
  local rows="${1:-}" agent="${2:-}" act="${3:-}" T=$'\t' out=""
  local kind time session who plan steps what rest
  [[ -n "$agent" && -n "$act" ]] || return 0
  while IFS="$T" read -r kind time session who plan steps what rest; do
    [[ "$kind" == "stop" && "$who" == "$agent" && "$what" == "$act" ]] && out="$time"
  done <<< "$rows"
  printf '%s' "$out"
}

# @pure
# 역할: 컨텍스트가 비워지거나 요약된 뒤 다시 실을 지휘 글을 만든다 — 맡기는 규칙(주어질 때)과, 도는 에이전트 · 허가를 기다리는 일 · 마지막 닫힌 단계 · 다시 띄우지 말라는 말. 규칙도 상태도 비면 아무것도 내지 않는다
# 종류: 조립/lead
# 예: "" "" "- 규칙" → $'[SCV 지휘] 이 세션은 말을 받아 보내고 바로 풀려난다. 도구를 쓰는 일은 모두 에이전트가 뒤에서 한다.\n- 규칙'
# 예: $'worker\tB\tP\t4-6\t범위\t9\trunning\nwait\tB\tpr\tP\t4-6\nclosed\tP\t3' "/x/lead.sh" → $'[SCV 지휘] 비우기 전의 지휘 상태다(지휘 장부에서 읽음). 에이전트는 뒤에서 그대로 돈다 — 같은 단계를 다시 띄우지 않는다.\n도는 에이전트: B · 계획 P · 4-6단계 · 맡은 일: 범위\n허가를 기다리는 일: B · pr(계획 P 4-6단계)\n마지막 닫힌 단계: 계획 P · 3단계\n장부의 지금 상태 보기: bash "/x/lead.sh" state'
# 예: $'worker\tA\tP\t4-6\t범위\t100\trunning' "" → $'[SCV 지휘] 비우기 전의 지휘 상태다(지휘 장부에서 읽음). 에이전트는 뒤에서 그대로 돈다 — 같은 단계를 다시 띄우지 않는다.\n도는 에이전트: A · 계획 P · 4-6단계 · 맡은 일: 범위'
# 예: $'closed\tP\t6' "/x/lead.sh" → ""
# 예: "" "" → ""
scv_lead_recap() {
  local state="${1:-}" tool="${2:-}" rules="${3:-}" T=$'\t' NL=$'\n' tag a b rest
  # 맡기는 규칙은 도는 에이전트가 없어도 다시 싣는다 — 요약된 대화에는 앞에서 실은 규칙이 남아 있지 않다.
  [[ -n "$rules" ]] && printf '%s\n%s\n' "[SCV 지휘] 이 세션은 말을 받아 보내고 바로 풀려난다. 도구를 쓰는 일은 모두 에이전트가 뒤에서 한다." "$rules"
  # 도는 에이전트도 기다리는 일도 없으면 상태는 실을 것이 없다. 있으면 그 줄들을 바로 낸다(받아 두려고 셸을 하나 더 띄우지 않는다).
  [[ "$NL$state" == *"${NL}worker$T"* || "$NL$state" == *"${NL}wait$T"* ]] || return 0
  printf '%s\n' "[SCV 지휘] 비우기 전의 지휘 상태다(지휘 장부에서 읽음). 에이전트는 뒤에서 그대로 돈다 — 같은 단계를 다시 띄우지 않는다."
  scv_lead_who "$state"
  while IFS="$T" read -r tag a b rest; do
    [[ "$tag" == "closed" ]] && printf '\n%s' "마지막 닫힌 단계: 계획 $a · ${b}단계"
  done <<< "$state"
  [[ -n "$tool" ]] && printf '\n%s' "장부의 지금 상태 보기: bash \"$tool\" state"
  return 0
}

# @pure
# 역할: 에이전트 대신 하위 세션으로 맡기기 전에 알릴 한 줄을 만든다 — 일하는 중인 세션에 보낸 말은 그 세션의 턴이 끝난 뒤에 닿는다(측정한 초를 싣는다)
# 종류: 조립/lead
# 예: 132 → "하위 세션에 맡기면, 일하는 중에 보낸 말은 그 세션의 턴이 끝난 뒤에 닿는다(측정: 132초 뒤). 바로 닿게 하려면 하위 에이전트로 둔다."
# 예: "" → "하위 세션에 맡기면, 일하는 중에 보낸 말은 그 세션의 턴이 끝난 뒤에 닿는다. 바로 닿게 하려면 하위 에이전트로 둔다."
scv_lead_session_notice() {
  local sec="${1:-}" measured=""
  [[ "$sec" =~ ^[0-9]+$ ]] && measured="(측정: ${sec}초 뒤)"
  printf '%s' "하위 세션에 맡기면, 일하는 중에 보낸 말은 그 세션의 턴이 끝난 뒤에 닿는다$measured. 바로 닿게 하려면 하위 에이전트로 둔다."
}

# @pure
# 역할: 단계 줄("번호<탭>표시<탭>글")에서 전용 세션 표시("[전용 세션]" · "[dedicated]")가 든, 아직 끝나지 않은 단계의 번호를 빈칸으로 이어 낸다 — 뒤에서 도는 에이전트에게 맡기지 않을 단계
# 종류: 고르기/lead
# 예: $'1\tdone\tA [전용 세션]\n2\t\tB [전용 세션]\n3\t\tC\n4\tdoing\t[dedicated] D' → "2 4"
# 예: $'1\t\tA' → ""
# 예: "" → ""
scv_lead_step_dedicated() {
  local rows="${1:-}" line num mark text out=""
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    num="${line%%$'\t'*}"; text="${line#*$'\t'}"; mark="${text%%$'\t'*}"; text="${text#*$'\t'}"
    [[ "$num" =~ ^[0-9]+$ && "$mark" != "done" ]] || continue
    [[ "$text" == *"[전용 세션]"* || "$text" == *"[dedicated]"* ]] || continue
    out="$out $num"
  done <<< "$rows"
  printf '%s' "${out# }"
}

# @pure
# 역할: 빈칸으로 이은 번호들에서, 둘째 목록에 든 번호를 뺀 나머지를 차례대로 낸다 — 에이전트에게 맡길 단계에서 전용 세션 단계를 뺄 때 쓴다
# 종류: 고르기/lead
# 예: "1 2 3 4 6" "4 6" → "1 2 3"
# 예: "1 2" "" → "1 2"
# 예: "" "1" → ""
scv_lead_minus() {
  local n out=""
  for n in ${1:-}; do
    [[ " ${2:-} " == *" $n "* ]] || out="$out $n"
  done
  printf '%s' "${out# }"
}

# @pure
# 역할: work 도우미의 머리말에 실을 LEAD_DEDICATED 줄을 만든다 — 단계 줄에 전용 표시가 있어 에이전트에게 맡기지 않는 단계 번호와, 맡기는 길(세션을 여는 도구가 있으면 그 이름, 없으면 이 세션이 직접). 번호가 없으면 아무것도 내지 않는다
# 종류: 조립/lead
# 예: "4 6" "StartTool" → "LEAD_DEDICATED: 4 6 | session: StartTool | 이 단계는 뒤에서 도는 에이전트에게 맡기지 않는다 — 전용 세션을 하나 열어 맡긴다(단계 줄의 전용 표시)."
# 예: "4" "" → "LEAD_DEDICATED: 4 | session: - | 이 단계는 뒤에서 도는 에이전트에게 맡기지 않는다 — 이 세션이 직접 한다(단계 줄의 전용 표시, 이 호스트에는 세션을 여는 도구가 없다)."
# 예: "" "StartTool" → ""
scv_lead_dedicated_header() {
  [[ -n "${1:-}" ]] || return 0
  if [[ -n "${2:-}" ]]; then
    printf '%s' "LEAD_DEDICATED: $1 | session: $2 | 이 단계는 뒤에서 도는 에이전트에게 맡기지 않는다 — 전용 세션을 하나 열어 맡긴다(단계 줄의 전용 표시)."
  else
    printf '%s' "LEAD_DEDICATED: $1 | session: - | 이 단계는 뒤에서 도는 에이전트에게 맡기지 않는다 — 이 세션이 직접 한다(단계 줄의 전용 표시, 이 호스트에는 세션을 여는 도구가 없다)."
  fi
}

# @pure
# 역할: 끝남 줄의 까닭이 결과를 말한 글인지 본다 — 글이 있고, 멈췄다 · 막혔다 · 못 끝냈다로 시작하거나 끝나지 않으면 "yes", 아니면 아무것도 내지 않는다. 글 가운데의 그 말은 세지 않는다(고친 것을 말한 글이다)
# 종류: 판정/lead
# 예: "실패하던 시험 둘을 고쳤습니다." → "yes"
# 예: "화면 조작이 필요해 멈춤" → ""
# 예: "멈춤. 도구가 끊겼습니다." → ""
# 예: "auto" → ""
# 예: "" → ""
scv_lead_told_result() {
  local note="${1:-}" w rest
  case "$note" in ""|-|auto) return 0 ;; esac
  for w in 멈춤 중단 막힘 "끝내지 못함" [Ss]topped [Bb]locked [Uu]nfinished "[Nn]ot finished"; do
    # shellcheck disable=SC2295  # 첫 글자의 대소문자를 함께 보려고 무늬로 쓴다
    rest="${note#$w}"
    [[ "$rest" != "$note" ]] || continue
    while [[ "$rest" == " "* ]]; do rest="${rest# }"; done
    case "$rest" in ""|[.:,\(-]*|"·"*|"—"*|"–"*) return 0 ;; esac
  done
  while [[ "$note" == *[\ .\!] || "$note" == *"…" ]]; do note="${note%?}"; done
  case "$note" in
    *멈춤|*멈췄음|*멈췄습니다|*멈췄다|*중단함|*중단됨|*중단했습니다|*"못 끝냄"|*못끝냄|*"끝내지 못함"|*"끝내지 못했습니다"|*실패함|*실패했습니다|*막힘|*"전용 세션 필요") return 0 ;;
  esac
  printf 'yes'
}

# @pure
# 역할: 지휘 장부의 줄들에서 전용 세션에 맡겨야 할 범위를 "계획<탭>단계 묶음<탭>까닭"으로 낸다 — 에이전트의 화면 조작이 막힌 범위(screen), 에이전트 둘이 끝 보고 없이 끝난 범위(retry). 에이전트마다 마지막 끝만 보고, 결과를 말하고 끝났거나 다시 깨워 도는 에이전트는 세지 않는다. 닫힌 범위와 이미 전용 세션에 맡긴 범위(띄움 줄의 메모가 session)는 내지 않는다
# 종류: 꺼내기/lead
# 예: $'launch\t1\ts1\tA\tP\t4-6\t범위\t-\tauto\nblock\t2\ts1\tA\tP\t4-6\tscreen\t-\tClickTool' → $'P\t4-6\tscreen'
# 예: $'launch\t1\ts1\tA\tP\t4\t-\t-\t-\nend\t2\ts1\tA\tP\t4\t-\t-\tauto\nlaunch\t3\ts1\tB\tP\t4\t-\t-\t-\nend\t4\ts1\tB\tP\t4\t-\t-\tauto' → $'P\t4\tretry'
# 예: $'launch\t1\ts1\tA\tP\t4\t-\t-\t-\nend\t2\ts1\tA\tP\t4\t-\t-\tauto' → ""
# 예: $'end\t2\ts1\tA\tP\t4\t-\t-\tauto\nreport\t3\ts1\tA\tP\t4\t-\te.png\t-\nend\t4\ts1\tB\tP\t4\t-\t-\tauto' → ""
# 예: $'end\t2\ts1\tA\tP\t4\tauto\t-\t원인을 찾았습니다.\nend\t4\ts1\tB\tP\t4\tauto\t-\tauto' → ""
# 예: $'end\t2\ts1\tA\tP\t4\tauto\t-\tauto\nend\t4\ts1\tB\tP\t4\tauto\t-\tauto\nresume\t5\ts1\tA\tP\t4\tresumed\t-\t이어서' → ""
# 예: $'block\t2\ts1\tA\tP\t4-6\tscreen\t-\tClickTool\nlaunch\t3\ts1\tS\tP\t4-6\t-\t-\tsession' → ""
# 예: $'block\t2\ts1\tA\tP\t4-6\tscreen\t-\tClickTool\nclose\t3\ts1\tA\tP\t4-6\t-\t-\t-' → ""
# 예: "" → ""
scv_lead_dedicated() {
  local rows="${1:-}" T=$'\t' NL=$'\n' kind time session agent plan steps what evid note
  local blocked="" ended=$'\n' reported="" gone="" order="" key rest a n out=""
  while IFS="$T" read -r kind time session agent plan steps what evid note; do
    [[ -n "$kind" ]] || continue
    key="$plan$T$steps"
    case "$kind" in
      block) [[ "$NL$blocked$NL" == *"$NL$key$NL"* ]] || blocked="$blocked$NL$key" ;;
      end|resume)
        # ended 는 마지막 끝에 결과를 말하지 않은 에이전트들이다 — 앞의 끝을 지우고, 이번 끝이 그러면 다시 넣는다.
        ended="${ended//"$NL$key$T$agent$NL"/$NL}"
        [[ "$kind" != "end" || -n "$(scv_lead_told_result "$note")" ]] || ended="$ended$key$T$agent$NL" ;;
      report) reported="$reported$NL$agent" ;;
      close) reported="$reported$NL$agent"; gone="$gone$NL$key" ;;
      launch) [[ "$note" == "session" ]] && gone="$gone$NL$key" ;;
    esac
    case "$kind" in
      block|end) [[ "$NL$order$NL" == *"$NL$key$NL"* ]] || order="$order$NL$key" ;;
    esac
  done <<< "$rows"
  while IFS= read -r key; do
    [[ -n "$key" ]] || continue
    [[ "$NL$gone$NL" == *"$NL$key$NL"* ]] && continue
    if [[ "$NL$blocked$NL" == *"$NL$key$NL"* ]]; then
      out="$out$NL$key${T}screen"
      continue
    fi
    n=0
    while IFS= read -r rest; do
      [[ "$rest" == "$key$T"* ]] || continue
      a="${rest#"$key$T"}"
      [[ "$NL$reported$NL" == *"$NL$a$NL"* ]] || n=$((n + 1))
    done <<< "$ended"
    [[ "$n" -ge 2 ]] && out="$out$NL$key${T}retry"
  done <<< "$order"
  printf '%s' "${out#"$NL"}"
}

# @pure
# 역할: 전용 세션에 맡겨야 할 범위들("계획<탭>단계 묶음<탭>까닭")을 호스트 세션에 실을 글로 만든다 — 범위마다 한 줄(까닭: screen 화면 조작 · retry 두 번 못 끝냄 · mark 단계 줄의 전용 표시)과 맡기는 길(세션을 여는 도구가 있으면 그 도구로 열고 띄움 줄을 적는다 — 끝 알림이 오면 닫음 줄이나 끝 줄을 적는다, 없으면 이 세션이 직접 한다). 범위가 없으면 아무것도 내지 않는다
# 종류: 조립/lead
# 예: $'P\t4-6\tscreen\nP\t7\tretry' "StartTool" "/x/lead.sh" "s1" → $'[SCV 지휘 · 전용 세션] 아래 단계는 뒤에서 도는 에이전트에게 다시 맡기지 않는다 — 에이전트로는 끝나지 않는 일이다.\n- 계획 P · 4-6단계 — 에이전트의 화면 조작을 막았다(뒤에서 도는 에이전트의 화면 조작은 도중에 끊긴다)\n- 계획 P · 7단계 — 에이전트가 끝 보고 없이 두 번 끝났다\n맡기는 길: StartTool 도구로 전용 세션을 하나 열어 그 단계를 맡긴다(사람이 세션을 열라고 말한 적이 없으면 제안으로 띄운다). 연 뒤 bash "/x/lead.sh" row launch --session "s1" --agent 세션이름 --plan 계획 --steps 단계 --note session 을 실행한다 — SCV 창에 전용 세션 상자가 보인다. 그 세션의 끝 알림이 오면 에이전트의 끝 보고와 같이 다룬다. 결과를 확인한 뒤, 맡은 단계를 다 끝냈으면 bash "/x/lead.sh" row close --session "s1" --agent 세션이름 을, 끝내지 못했으면 bash "/x/lead.sh" row end --session "s1" --agent 세션이름 --note "까닭" 을 실행한다 — 이 줄이 없으면 지휘 장부에 그 세션이 도는 중으로 남는다.'
# 예: $'P\t4\tmark' "" "/x/lead.sh" "s1" → $'[SCV 지휘 · 전용 세션] 아래 단계는 뒤에서 도는 에이전트에게 다시 맡기지 않는다 — 에이전트로는 끝나지 않는 일이다.\n- 계획 P · 4단계 — 단계 줄에 전용 세션 표시가 있다\n맡기는 길: 이 호스트에는 세션을 여는 도구가 없다 — 그 단계는 이 세션이 직접 한다.'
# 예: "" "StartTool" "/x/lead.sh" "s1" → ""
scv_lead_dedicated_text() {
  local needs="${1:-}" stool="${2:-}" tool="${3:-}" session="${4:-}" T=$'\t' plan steps why line any=0
  # 줄을 모아 두지 않고 나오는 대로 낸다(머리말은 첫 줄 앞에 한 번) — 긴 글에 이어 붙이는 반복을 피한다.
  while IFS="$T" read -r plan steps why; do
    [[ -n "$plan" && -n "$steps" ]] || continue
    case "$why" in
      screen) line="에이전트의 화면 조작을 막았다(뒤에서 도는 에이전트의 화면 조작은 도중에 끊긴다)" ;;
      retry) line="에이전트가 끝 보고 없이 두 번 끝났다" ;;
      mark) line="단계 줄에 전용 세션 표시가 있다" ;;
      *) continue ;;
    esac
    if [[ "$any" == 0 ]]; then
      any=1
      printf '%s' "[SCV 지휘 · 전용 세션] 아래 단계는 뒤에서 도는 에이전트에게 다시 맡기지 않는다 — 에이전트로는 끝나지 않는 일이다."
    fi
    printf '\n%s' "- 계획 $plan · ${steps}단계 — $line"
  done <<< "$needs"
  [[ "$any" == 1 ]] || return 0
  [[ -n "$session" ]] || session="세션번호"
  printf '\n'
  if [[ -n "$stool" ]]; then
    printf '%s' "맡기는 길: $stool 도구로 전용 세션을 하나 열어 그 단계를 맡긴다(사람이 세션을 열라고 말한 적이 없으면 제안으로 띄운다). 연 뒤 bash \"$tool\" row launch --session \"$session\" --agent 세션이름 --plan 계획 --steps 단계 --note session 을 실행한다 — SCV 창에 전용 세션 상자가 보인다. 그 세션의 끝 알림이 오면 에이전트의 끝 보고와 같이 다룬다. 결과를 확인한 뒤, 맡은 단계를 다 끝냈으면 bash \"$tool\" row close --session \"$session\" --agent 세션이름 을, 끝내지 못했으면 bash \"$tool\" row end --session \"$session\" --agent 세션이름 --note \"까닭\" 을 실행한다 — 이 줄이 없으면 지휘 장부에 그 세션이 도는 중으로 남는다."
  else
    printf '%s' "맡기는 길: 이 호스트에는 세션을 여는 도구가 없다 — 그 단계는 이 세션이 직접 한다."
  fi
}

# @pure
# 역할: 지휘 장부에 그 에이전트가 그 계획을 만들었다는 줄(made)이 이미 있는지 본다 — 있으면 "yes", 없으면 아무것도 내지 않는다
# 종류: 판정/lead
# 예: $'launch\t1\ts1\tA\tP\t1-3\t-\t-\t-\nmade\t2\ts1\tA\tp-new\t-\t-\t-\t-' A p-new → "yes"
# 예: $'made\t2\ts1\tA\tp-new\t-\t-\t-\t-' B p-new → ""
# 예: $'made\t2\ts1\tA\tp-new\t-\t-\t-\t-' A p-other → ""
# 예: "" A p-new → ""
scv_lead_made_seen() {
  local rows="${1:-}" agent="${2:-}" plan="${3:-}" line rest
  [[ -n "$rows" && -n "$agent" && -n "$plan" ]] || return 0
  while IFS= read -r line; do
    [[ "$line" == made$'\t'* ]] || continue
    rest="${line#*$'\t'}"; rest="${rest#*$'\t'}"; rest="${rest#*$'\t'}"
    [[ "$rest" == "$agent"$'\t'"$plan"$'\t'* ]] && { printf 'yes'; return 0; }
  done <<< "$rows"
  return 0
}

# @pure
# 역할: 도구 이름이 호스트의 화면 조작 도구인지 본다 — 무늬는 쉼표로 나눈 이름들이고, 끝의 * 는 "그 앞 글로 시작"을 뜻한다. 맞으면 "yes", 아니면 빈 글
# 종류: 판정/lead
# 예: "mcp__screen__click" "mcp__screen__*" → "yes"
# 예: "ScreenTool" "mcp__screen__*,ScreenTool" → "yes"
# 예: "Bash" "mcp__screen__*,ScreenTool" → ""
# 예: "ScreenToolX" "ScreenTool" → ""
# 예: "x" "" → ""
scv_lead_screen_tool() {
  local tool="${1:-}" rest="${2:-}," p
  [[ -n "$tool" && "$rest" != "," ]] || return 0
  while [[ -n "$rest" ]]; do
    p="${rest%%,*}"; rest="${rest#*,}"
    p="${p# }"; p="${p% }"
    [[ -n "$p" ]] || continue
    if [[ "$p" == *'*' ]]; then
      [[ "$tool" == "${p%'*'}"* ]] && { printf 'yes'; return 0; }
    else
      [[ "$tool" == "$p" ]] && { printf 'yes'; return 0; }
    fi
  done
  return 0
}

# @pure
# 역할: 에이전트의 화면 조작을 다루는 글을 만든다 — brief: 일을 맡길 때 일하는 규칙에 덧붙일 한 줄(허가 목록을 먼저 읽고, 허가가 없을 때만 허가 요청을 한 번 부르고, 거절되면 멈추고 보고한다. 요소 번호로 누르고 좌표 · 창 번호는 쓰지 않고, 글은 입력 도구로, 파일은 첨부 단추나 폴더로 넣고, 붙여넣기는 사람에게 맡긴다). deny 와 그 밖에는 아무것도 내지 않는다(에이전트의 화면 조작은 막지 않는다)
# 종류: 조립/lead
# 예: brief "" → "- 화면 조작 도구(다른 앱의 화면을 누르고 입력하는 도구)는 써도 된다. 먼저 허가 목록(list_granted_applications)을 읽어 그 앱이 있으면 바로 쓴다. 없을 때만 허가 요청(request_access)을 한 번 부른다 — 거절되거나 답이 없으면 다시 부르지 말고 멈추고 그렇게 보고한다. 누를 때는 화면 사진(app_screenshot)의 요소 번호(element_index)로 누른다 — 좌표 · 창 번호(window_id)로 누르지 않는다. 글은 입력 도구(app_type)로 넣고, 파일은 앱의 첨부 단추나 작업 폴더 경로로 넣는다. 붙여넣기(⌘V · 우클릭 메뉴)는 막히니 사람에게 맡긴다."
# 예: deny "ClickTool" → ""
# 예: other "x" → ""
scv_lead_screen_text() {
  case "${1:-}" in
    brief) printf '%s' "- 화면 조작 도구(다른 앱의 화면을 누르고 입력하는 도구)는 써도 된다. 먼저 허가 목록(list_granted_applications)을 읽어 그 앱이 있으면 바로 쓴다. 없을 때만 허가 요청(request_access)을 한 번 부른다 — 거절되거나 답이 없으면 다시 부르지 말고 멈추고 그렇게 보고한다. 누를 때는 화면 사진(app_screenshot)의 요소 번호(element_index)로 누른다 — 좌표 · 창 번호(window_id)로 누르지 않는다. 글은 입력 도구(app_type)로 넣고, 파일은 앱의 첨부 단추나 작업 폴더 경로로 넣는다. 붙여넣기(⌘V · 우클릭 메뉴)는 막히니 사람에게 맡긴다." ;;
  esac
  return 0
}

# @pure
# 역할: 에이전트의 마지막 말에서 끝남 줄의 까닭으로 적을 한 줄을 꺼낸다 — 글이 있는 첫 줄에서 앞의 제목 · 목록 · 굵게 표시를 뗀 것. 120자를 넘으면 그 안의 마지막 빈칸에서 자르고 "…"을 붙인다. 글이 없으면 "auto"
# 종류: 꺼내기/lead
# 예: $'\n## 화면 조작이 필요해 멈춤\n남은 것: 4단계' → "화면 조작이 필요해 멈춤"
# 예: "- **끝냄**: 4단계" → "끝냄: 4단계"
# 예: "aaaaaaaaa aaaaaaaaa aaaaaaaaa aaaaaaaaa aaaaaaaaa aaaaaaaaa aaaaaaaaa aaaaaaaaa aaaaaaaaa aaaaaaaaa aaaaaaaaa aaaaaaaaa bbbb" → "aaaaaaaaa aaaaaaaaa aaaaaaaaa aaaaaaaaa aaaaaaaaa aaaaaaaaa aaaaaaaaa aaaaaaaaa aaaaaaaaa aaaaaaaaa aaaaaaaaa aaaaaaaaa…"
# 예: $'  \n' → "auto"
# 예: "" → "auto"
scv_lead_end_note() {
  local text="${1:-}" line quote=$'\076'
  while IFS= read -r line; do
    line="${line//$'\t'/ }"; line="${line//$'\r'/}"
    while [[ "$line" == [#\ *-]* || "$line" == "$quote"* ]]; do line="${line#?}"; done
    line="${line//\*\*/}"
    while [[ "$line" == *" " ]]; do line="${line% }"; done
    [[ -n "$line" ]] || continue
    if (( ${#line} > 120 )); then
      line="${line:0:120}"; line="${line% *}"
      while [[ "$line" == *" " ]]; do line="${line% }"; done
      line="${line}…"
    fi
    printf '%s' "$line"
    return 0
  done <<< "$text"
  printf 'auto'
}

# @deterministic
# 역할: 에이전트의 마지막 말이 다 마친 말이 아니면 어떤 말인지 낸다 — 아직 도는 것이나 때를 기다리면 "said:wait", 사람의 답 · 고름 · 허락을 기다리면 "said:ask", 남았거나 못 했거나 멈췄으면 "said:left". 마친 말이거나 글이 없으면 아무것도 내지 않는다. 보는 곳은 첫 줄의 앞 세 문장, "다음" · "정해야 할 것" 줄, 마지막 줄뿐이다(그 사이의 덧붙임은 끝남을 막지 않는다). 확인 · 시험 · 배포 · 커밋을 하지 않았다는 말은 남은 일로 세지 않는다. 창의 leadSaid 와 같은 낱말을 쓴다
# 종류: 판정/lead
# 예: "그림 셋을 넣고 화면으로 확인했습니다. 배포는 아직 하지 않았습니다." → ""
# 예: "앞의 둘을 넣었습니다. 나머지는 아직입니다." → "said:left"
# 예: "절반만 했습니다." → "said:left"
# 예: "녹화가 뒤에서 돌고 있습니다." → "said:wait"
# 예: $'안 셋을 그렸습니다.\n다음 행동: 어느 안으로 할지 정해 주세요.' → "said:ask"
# 예: "" → ""
scv_lead_said_kind() {
  [[ -n "${1//[[:space:]]/}" ]] || return 0
  printf '%s' "$1" | jq -Rrs '
    # "남은 일은 없습니다"는 남았다는 말이 아니다 — 그런 말은 빼고 본다. 조건이 붙은 말("끝날 때까지 할 일은 없습니다")은 빼지 않는다
    def denied: if test("때까지|동안|말고|빼고|외에|밖에|제외|(^|[^화장측전정표도단])면[ ,]|(뒤|후)(에|에는)?,? (더 |이제 )?(남은|할)") then .
      else gsub("((아직|더|더는|이제|따로|현재) )*((남은|남아 있는|남겨 둔|더 할|안 끝난|끝나지 않은|못 ?끝낸|못 ?받은|못 ?한|막힌|멈춘|미룬|기다리는( 중인)?|기다릴|(뒤에서 )?(도는|돌고 있는)|(답|허락|허가|결정|선택)(이|을|를)? ?(필요한|기다리는|받아야 할|받을)|(정|결정|선택)(할|해야 할)|고를|골라야 할|물을) (것|거|건|게|일|곳|문제|작업|단계|부분|시험|명령|에이전트)|막힘|멈춤|기다림)(은|는|이|가|도)?( (하나도|더는?|이제|따로|전혀))* 없(습니다|었습니다|었음|음|다(?!고|면|는)|고|으며|네요|어요|이)|(nothing|no (work|tasks?|steps?|items?|parts?))( else)?( is| are)?( left)? ?(remains?|remaining|left|blocked|unfinished)|no remaining [a-z]+"; ""; "i") end;
    def has($w): denied | test($w; "i");
    def waits: has("기다리(는 중|고 있|겠|며)|기다립니다|기다린 (뒤|후)|[^인] 기다림|(^|[^가-힣])[가-힣]{1,6}는 중(입니다|이고|이라|이며|임|\\W*$)|(돌|돌리|받|만들|찍|뽑|굽|올리|확인하)고 있(습니다|고|음|어)|뒤에서 (시작|돌|도는)|(끝나면|오면|되면|뜨면|풀리면|알리면) .*(겠습니다|겠음)\\W*$|(끝나면|오면) .*(알림|알려|알립|마무리|보고|이어|넘어|시작|검토|만듭|넣습)|\\d+시( ?\\d+분)?(부터|쯤|에) .*(받습니다|시작합니다|겠습니다)\\W*$|분?부터입니다|(오면|끝나면|풀리면|되는 대로|지는 대로) .*(받|이어|잇|올리)[^.]{0,8}(습니다|니다|음)|(풀릴|끝날|올) 때까지 .*(없습니다|기다)|waiting (for|until)|still running|running in the background|I.ll (continue|check|resume|go on)") and (has("고쳤|바꿨|없앴") | not);
    def asks: has("(골라|정해|답해|결정해|허락해|허가해) ?(주세요|주시면|주셔야|야 (합|함|할))|(하나|어느|할지|되는지)[^.?!]*(골라|알려) ?(주세요|주시면)|(허가|허락|결정|답)(이|가|을|를)? ?(하나씩 ?)?(더 ?)?(있어야|필요|기다|받아야|주시면|오면)|(사용자|사람)가 (정할|고를|답할) (차례|때)|(needs?|waiting for) (your|a) (answer|decision|approval|yes)|[?？]\\W*$|까요\\W*$") and (has("훅이? ?(막|거절)") | not);
    def stops: (has("절반만|나머지[^.]*아직|(멈췄|막혔)(습니다|음|다)\\W*$|안 됐(습니다|음|다)|만 남(았|음)|끝난 것이 아|끝나지 않") and (has("기록|지시|plan-link") | not))
      or (has("멈췄|멈춥|멈춤|멈추고|막혔(습|고|음|어|다)|막혀|막힘|막아서|못 ?끝|못 ?했|못했|못함|못 ?받|절반|중간까지|일부만|남기고|남았|남음|남아 있(습|고|음|어)|남은 (것|일)(은|이) |나머지는|아직|unfinished|not finished|stopped|blocked|remain")
        and (has("커밋|배포|확인|시험|서버[^.]*(올리|올려|반영|적용|켜|시작)|실제|눈으로|귀로|보지|들어 ?보|기록|지시|commit|deploy|막힘을|막혔던|못 받던|멈춤 없이|다른 (길|방법)(로|으로)") | not))
      # 남았다고 바로 말하면 무엇이 남았든(확인 · 시험 · 배포도) 마친 말이 아니다
      or (has("남았([^던]|$)|남음|남습니다|남아 ?있(습|고|음|어|다|네|으)|남은 ?(건|게|(것|일|거|단계|작업|부분)(은|는|이|가|:| :))( |$)|아직(입니다|이다|임|이에요|이고|이며|\\W*$)|(is|are) left|still pending|still remain|remains? to|not finished|unfinished")
        and (has("(기록|로그|결과|파일|사진|흔적)(은|는|이|가|도|만)? ([가-힣/]+에 |그대로 |계속 )?(남았|남음|남아 ?있)|막힘을|막혔던|못 받던") | not));
    # 첫 문장이나 첫 줄의 끝이 못 했다 · 멈췄다로 끝나면 끝내지 못한 것이다
    def short: has("(멈춤|멈췄음|멈췄습니다|멈췄다|중단함|중단됨|중단했습니다|못 ?끝냄|끝내지 못함|끝내지 못했습니다|실패함|실패했습니다|막힘|전용 세션 필요)[\\s.!…]*(\\([^)]*\\))?[\\s.!…]*$");
    def halted: has("^\\W*(멈춤|중단|막힘|끝내지 못함|stopped|blocked|unfinished|not finished)\\s*([.:,·—–(-]|$)");
    def failed: has("(지 못했(습니다|음|다)|못 ?[가-힣]{1,5}(음|함|냄|김|됨|습니다))\\W*$");
    [gsub("\\*\\*|\r"; "") | split("\n")[] | gsub("^[ #*\u003e-]+|[ #*\u003e-]+$"; "") | select(. != "")] as $lines
    | select($lines != [])
    | ([$lines[0] | gsub("(?\u003cend\u003e[.?!])[\"”)*]*\\s+"; "\(.end)\n") | split("\n")[] | select(test("\\S"))][0:3]) as $head
    | [$lines[1:][] | select(test("^\\W*[`/(\\[]|^(사진|파일|영상|그림|확인 사진|Sources?)[^가-힣]{0,3}[:(]|^\\|") | not)] as $body
    | [$body[] | select(test("^다음|^(사용자에게 |사용자가 )?(물을|정할|고를|결정할|정해야 할|골라야 할) (것|일)"))] as $after
    | if any(($head + $after)[]; waits) then "said:wait"
      elif any(($head + $after + $body[-1:])[]; asks) then "said:ask"
      elif any($head[]; stops) or any($head[0:1][]; halted or short or failed) or any($head[-1:][]; short) then "said:left"
      elif any($body[-1:][]; test("(뒤|후|면|대로)[ ,에].*겠습니다\\W*$") and (test("시면") | not)) then "said:wait"
      else empty end' 2>/dev/null || true
}

# @pure
# 역할: 에이전트의 마지막 말 어디에든 "아직 안 끝났다"고 바로 적은 줄이 있는지 본다 — 끝 보고가 아님 · 그 단계가 아직임 · 일이 지금 돌고 있음 · 알림이 오면 이어 함 · 다음 행동이 사람의 답
# 종류: 판정/lead
# 예: "끝 보고 아님. 3스는 맞았습니다." → "yes"
# 예: $'묶음은 사본에서 계속 돌고 있습니다.\n5단계는 아직 끝나지 않았습니다.' → "yes"
# 예: $'고쳤습니다.\n- 다음 행동: 오후 10시 알림이 오면 그림을 받아 넣습니다.' → "yes"
# 예: $'고쳤습니다.\n**다음 행동:** 한 줄을 넣어도 될지 알려 주세요.' → "yes"
# 예: $'다 넣고 확인했습니다.\n시험 서버는 계속 돌고 있습니다.' → "no"
# 예: "" → "no"
# scv_lead_said_kind 는 첫머리와 끝만 본다 — 길게 적은 보고의 가운데에 바로 적은 말은 여기서 본다(단계의 끝을 물을지 정할 때만 쓴다).
scv_lead_said_open() {
  local line
  while IFS= read -r line; do
    line="${line//\*\*/}"
    case "$line" in
      *"끝 보고 아님"*|*"끝 보고가 아"*|*"끝난 보고가 아"*|*"단계는 아직 끝나지"*|*"단계는 아직 하는 중"*) printf 'yes'; return 0 ;;
      *"알림이 오면 "*"니다"*) printf 'yes'; return 0 ;;
      *"다음 행동"*"알려 주세요"*|*"다음 행동"*"정해 주세요"*|*"다음 행동"*"답해 주세요"*) printf 'yes'; return 0 ;;
      *서버*"돌고 있"*|*"돌고 있는 "*"없"*) ;;
      *"뒤에서 돌고 있"*|*"계속 돌고 있"*|*"지금 돌고 있"*|*"다시 돌리고 있"*) printf 'yes'; return 0 ;;
    esac
  done <<< "${1:-}"
  printf 'no'
}

# @deterministic
# 역할: 에이전트의 마지막 말이 아직 하는 중이라는 말인지 본다 — 중간 보고 · 지금 측정하거나 돌리는 중 · 그것이 끝나면 무엇을 하겠다는 말이 어느 문장에든 있으면 "yes", 없으면 "no". 서버가 켜져 있다는 말과 없다 · 않다는 문장은 세지 않는다
# 종류: 판정/lead
# 예: "두 안을 나란히 측정 중입니다." → "yes"
# 예: "측정이 끝나는 대로 붙일 카드를 고르겠음." → "yes"
# 예: "현재 상태: 돌고 있는 일이 있어 중간 보고임." → "yes"
# 예: $'둘을 고쳤음.\n**지금 뒤에서 도는 것**\n1. 견주기' → "yes"
# 예: "고쳤습니다. 정해지면 그때 한 번에 다시 뽑고 측정하겠습니다." → "yes"
# 예: "고쳤습니다. other-agent가 다시 측정하는 중입니다." → "no"
# 예: "다 고쳤습니다. 지금 도는 측정은 없습니다." → "no"
# 예: $'견본이 나왔습니다.\n끝난 뒤에는 마지막 값이 남습니다.\n시험 서버는 계속 돌고 있습니다.' → "no"
# 예: "" → "no"
# scv_lead_said_kind(첫머리와 끝) · scv_lead_said_open(바로 적은 말)보다 넓게 본다 — 기록이 없는 일을 물을지 정할 때만 쓴다.
# 넓게 보아 놓친 물음은 정말 끝날 때 다시 묻지만, 좁게 보아 잘못 물으면 도는 일을 기다리는 에이전트를 붙잡는다.
scv_lead_said_mid() {
  printf '%s\n' "${1:-}" | LC_ALL=C awk '
    { gsub(/\*\*/, ""); gsub(/[.!?] /, "&\n"); n = split($0, s, "\n")
      for (i = 1; i != n + 1; i++) {
        if (s[i] ~ /중간 상태|중간 보고|끝 보고가? 아/) hit = 1
        if (s[i] ~ /서버|없|않|아니/) continue
        # 이름(가운뎃줄이 든 영문)을 부른 다른 에이전트가 하는 중인 것은 내 일이 아니다
        if (s[i] ~ /^[- ]*[A-Za-z]+-[A-Za-z0-9-]+(이|가|은|는) /) continue
        if (s[i] ~ /(측정|확인|시험|빌드|돌리는|도는|견주는|만드는|맞추는|기다리는|고치는|하는) 중(임|입니다|이고|이며|이라)/) hit = 1
        if (s[i] ~ /(돌고|돌리고|측정하고|기다리고|만들고|견주고|확인하고|고치고) 있(음|습니다|고)/) hit = 1
        if (s[i] ~ /(지금|뒤에서) (도는|돌고 있는|측정하는) / && s[i] !~ /것과/) hit = 1
        if (s[i] ~ /(끝나면|나오면|마치면|(끝나|나오|되)는 대로|직후에|끝난 뒤),? .*(겠음|겠습니다|이어서 함|이어 감|보고함|알림|결과를 봄|보냅니다)[ -~]*$/ && s[i] !~ /시면/) hit = 1
        if (s[i] ~ /그때 한 번에 .*겠습니다[ -~]*$/) hit = 1
      } }
    END { printf "%s", hit ? "yes" : "no" }' 2>/dev/null
}

# @pure
# 역할: work 도우미의 머리말에 실을 LEAD 줄을 만든다 — 맡기기로 정해졌을 때만: 묶음들 · 에이전트 하나의 비용 · 끄는 명령
# 종류: 조립/lead
# 예: delegate $'1-3\n4-6\n7-8' "bash /x/settings-set.sh SCV_LEAD=off" → "LEAD: delegate | bundles: 1-3 4-6 7-8 | cost: 에이전트 하나에 토큰 약 7만 | off: bash /x/settings-set.sh SCV_LEAD=off"
# 예: direct $'1-3' "x" → ""
scv_lead_header() {
  local verdict="${1:-}" bundles="${2:-}" off="${3:-}"
  [[ "$verdict" == "delegate" && -n "$bundles" ]] || return 0
  printf '%s' "LEAD: delegate | bundles: ${bundles//$'\n'/ } | cost: 에이전트 하나에 토큰 약 7만 | off: $off"
}
