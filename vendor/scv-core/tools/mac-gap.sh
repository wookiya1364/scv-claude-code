#!/usr/bin/env bash
# mac-gap.sh — GitHub 가 맥 자리를 주지 않은 맥 조각만 이 맥에서 돌려, 통과했을 때만 합치게 한다.
#
# 왜: 맥 조각이 러너를 못 받고 15분 뒤 cancelled("The job was not acquired by Runner ...")로 끝나는 날이 있다.
# 그 조각은 시험 결과가 아니다. 그렇다고 맥 확인 없이 합치지도 않는다 — 시험의 진짜 실패는 그대로 막고,
# 자리를 못 받은 조각만 같은 커밋으로 이 맥에서 돌려 통과해야 "Contracts (macos-latest)" 가 통과한다.
# main 의 필수 검사 설정은 바꾸지 않는다(필수 이름은 그대로, 판정 방법만 이 도구가 한다).
#
# 쓰는 법: bash tools/mac-gap.sh <명령>
#   verdict         CI 의 "Contracts (macos-latest)" 가 부른다. 환경: REPO RUN_ID ATTEMPT HEAD_SHA GH_TOKEN
#                   0 = 맥 조각이 다 통과했거나, 못 돈 조각을 이 맥이 통과시켰다고 적혀 있다 · 1 = 진짜 실패 또는 이 맥 확인이 아직 없다
#   run <N>...      이 작업 폴더의 현재 커밋으로 맥 조각 N 번을 CI 와 같은 시험 목록으로 돌린다 (조각마다 차례로,
#                   시험은 한 번에 4개까지. 함께 돌다 실패한 것만 혼자 한 번 더 — GitHub 은 조각 안에서 하나씩 돌린다)
#   merge <PR>      PR 의 검사를 기다리다가 못 돈 조각만 있으면 이 맥에서 돌리고, 통과하면 확인 기록을 남겨 합친다
#                   환경: GITHUB_REPOSITORY · 작업 폴더 = PR 의 머리 커밋 · 시험 로그 폴더 MAC_GAP_DIR (없으면 임시 폴더)
#   wrapper <저장소> <PR> [--no-merge]   래퍼 저장소의 PR — 자리를 못 받은 맥 검사를 워크플로 파일에 적힌 그대로 이 맥에서 돌리고,
#                   통과한 그 커밋일 때만 합친다. 0 = 합쳤다 · 1 = 실패 · 3 = 이 맥에서 돌릴 수 없으니 GitHub 을 기다린다 (mac-wrapper.sh)
#   hold <저장소> <커밋> <N>...   GitHub 의 자동 재실행이 부른다. 맡음 신호가 살아 있는 동안 기다린다
#                   0 = 맡은 맥이 통과시켰다(다시 줄 세울 것이 없다) · 1 = 지금 다시 줄 세운다
#   classify        표준 입력 '조각이름<TAB>결론<TAB>못받음(0|1)' → OK | GAP <번호..> | REAL <이름..>
#   covers <목록> <기록>   기록(shards=6,7)이 못 돈 조각 목록(6 7)을 덮으면 yes
#
# 구별: 사람이 취소했거나 돌다 시간이 넘어 취소된 조각은 자리를 못 받은 것과 다르다 — 못 돈 것은 "러너가 배정된 적이
# 없음(runner_id 0 · 단계 없음)" 이고 "not acquired by Runner" 주석이 있는 것뿐이다. 나머지 취소는 진짜 실패로 막는다.
# 확인 기록: 커밋 상태 mac-gap/local (description: shards=7) — 이 맥이 통과시킨 조각 번호.
# 맡음 신호: 커밋 상태 mac-gap/claim (description: held … | released …) — merge 가 도는 동안 3분마다 새로 남긴다.
# GitHub 의 자동 재실행(.github/workflows/rerun-not-acquired.yml)이 이것을 보고, 이 맥이 맡은 조각을 다시 줄 세우지 않는다.
# 상태 값은 success 다: pending 이면 이 도구가 죽었을 때 "안 끝난 검사"로 남아 합칠 수 없게 된다. 판정은 이 신호를 통과로 세지 않는다.
# bash 3.2 에서도 돈다(맥 기본 bash).

set -uo pipefail
MG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MG_CONTEXT="mac-gap/local"
MG_CLAIM="mac-gap/claim"
MG_CLAIM_EVERY=180   # 신호를 새로 남기는 간격(초)
MG_CLAIM_DEAD=600    # 마지막 신호가 이보다 오래됐으면 그 맥이 꺼진 것으로 본다(초)
MG_HOLD_MAX=3600     # 자동 재실행이 신호를 보며 기다리는 한도(초)
MG_SHARDS=7
MG_JOBS=4            # 이 맥에서 한 번에 도는 시험(래퍼는 묶음) 수의 한도
MG_REPO=""; MG_SHA=""; MG_BEAT_AT=0; MG_CHILD=""   # merge 가 도는 동안의 자리: 저장소 · 커밋 · 마지막 신호 시각 · 뒤에서 도는 시험

# ── 순수: 줄 '조각이름<TAB>결론<TAB>못받음' → OK | GAP <번호..> | REAL <이름..>
mg_classify() {
  awk -F'\t' '
    $1 !~ /^Shard \(macos / { next }
    { match($1, /[0-9]+\//); n = substr($1, RSTART, RLENGTH - 1) }
    $2 == "success" || $2 == "skipped" || $2 == "" { next }
    $2 == "cancelled" && $3 == 1 { gap = gap " " n; next }
    { real = real " " $1 }
    END {
      if (real != "") print "REAL" real
      else if (gap != "") print "GAP" gap
      else print "OK"
    }'
}

# ── 순수: '6 7' 과 'shards=6,7' → yes | no
mg_covers() {
  local need="$1" have="${2#shards=}" n
  have="${have%% *}"; have=",${have},"
  [[ -n "${need// /}" ]] || { echo no; return; }
  for n in $need; do
    [[ "$have" == *",${n},"* ]] || { echo no; return; }
  done
  echo yes
}

# ── 순수: PR 의 statusCheckRollup JSON(표준 입력) → 모드별 값. 이름 없는 항목(StatusContext, 예: mac-gap/local)은 context 를 이름으로 쓴다.
#   real      필수 맥 판정을 뺀 끝난 검사 중 실패 · 취소(맥 검사의 취소는 제외)의 이름들을 ', ' 로 이은 것
#   pending   안 끝난 검사 수(필수 맥 판정 제외)
#   others    그 가운데 맥이 아닌 것의 수
#   macrows   맥 검사마다 '이름<TAB>상태<TAB>결론<TAB>detailsUrl' 줄 (필수 맥 판정 제외, 빈 값은 '-')
#   contracts / contracts-url   필수 맥 판정의 결론 · 상세 주소
mg_rollup() {
  local mode="$1" pre='[.statusCheckRollup[]? | .name = (.name // .context // "")]'
  case "$mode" in
    real) jq -r "$pre"' | [.[] | select(.name != "Contracts (macos-latest)") | select(.conclusion=="FAILURE" or .conclusion=="TIMED_OUT" or .conclusion=="ACTION_REQUIRED" or (.conclusion=="CANCELLED" and (.name | test("macos") | not)))] | map(.name) | join(", ")' ;;
    pending) jq "$pre"' | [.[] | select((.status // "COMPLETED") != "COMPLETED") | select(.name != "Contracts (macos-latest)")] | length' ;;
    others) jq "$pre"' | [.[] | select((.status // "COMPLETED") != "COMPLETED") | select(.name | test("macos") | not)] | length' ;;
    macrows) jq -r "$pre"' | .[] | select((.name | test("macos")) and .name != "Contracts (macos-latest)")
      | [.name, (.status // "COMPLETED"), (if (.conclusion // "") == "" then "-" else .conclusion end), (.detailsUrl // "-")] | @tsv' ;;
    contracts) jq -r "$pre"' | [.[] | select(.name=="Contracts (macos-latest)")][0].conclusion // ""' ;;
    contracts-url) jq -r "$pre"' | [.[] | select(.name=="Contracts (macos-latest)")][0].detailsUrl // ""' ;;
  esac
}

# ── 순수: 조각 번호들 → 'shards=6,7'
mg_record() { local out="" n; for n in "$@"; do out="${out:+$out,}$n"; done; echo "shards=$out"; }

# @pure mg_seat
# 역할: 맥 검사 하나를 이 맥에서 돌릴지 정한다
# 종류: 판정/release
# 예: "COMPLETED" "CANCELLED" "1" → "here"
# 예: "IN_PROGRESS" "-" "0" → "wait"
#   here 이 맥에서 돌린다 · theirs GitHub 이 통과시켰다 · wait GitHub 이 돌리는 중이거나 첫 시도의 줄에 서 있다 · real 진짜 실패다
mg_seat() { # <상태> <결론> <자리를 못 받음 0|1>
  case "$1:$2" in
    COMPLETED:SUCCESS|COMPLETED:SKIPPED|COMPLETED:NEUTRAL) echo theirs ;;
    COMPLETED:CANCELLED) [[ "$3" == 1 ]] && echo here || echo real ;;
    COMPLETED:*) echo real ;;
    IN_PROGRESS:*) echo wait ;;
    *) [[ "$3" == 1 ]] && echo here || echo wait ;;
  esac
}

# @pure mg_todo
# 역할: 못 돈 것에서 이미 통과한 것을 빼, 이 맥에서 돌릴 번호만 남긴다
# 종류: 고르기/release
# 예: "2 3 5" "3" → "2 5"
mg_todo() { # <못 돈 번호들> <통과한 번호들>
  local n out=""
  for n in $1; do [[ " $2 $out " == *" $n "* ]] || out="${out:+$out }$n"; done
  echo "$out"
}

# @deterministic mg_claim_state
# 역할: 커밋 상태 목록과 지금 시각으로, 못 돈 조각을 맡은 맥이 아직 있는지 낱말 하나로 낸다
# 종류: 판정/release
# 예: 1000 "2 3" <<< "[]" → "none"
#   passed 통과 기록이 그 조각을 모두 덮는다 · live 신호가 살아 있다 · gone 신호가 끊겼다 · released 손을 놓았다 · none 신호가 없다
mg_claim_state() { # <지금(초)> <못 돈 조각들> — 표준 입력: 이름마다 가장 새 커밋 상태들(JSON 배열)
  local state="-" desc="-" word="-" age=0
  IFS=$'\t' read -r state desc word age < <(jq -r --arg l "$MG_CONTEXT" --arg c "$MG_CLAIM" --argjson now "$1" '
    ([.[]? | select(.context == $l)][0] // {}) as $p | ([.[]? | select(.context == $c)][0] // {}) as $q
    | [($p.state // "-"), ($p.description // "-"), (($q.description // "-") | split(" ")[0]),
       (if $q.created_at then ($now - ($q.created_at | fromdateiso8601)) else 0 end)] | @tsv' 2>/dev/null)
  if [[ "$state" == success && "$(mg_covers "$2" "$desc")" == yes ]]; then echo passed
  elif [[ "$word" == released ]]; then echo released
  elif [[ "$word" != held ]]; then echo none
  elif [[ "$age" -gt "$MG_CLAIM_DEAD" ]]; then echo gone
  else echo live
  fi
}

# @effect mg_now
# 이유: 지금 시각을 읽는다(시험은 이 함수를 바꿔 정해 둔 시각을 넣는다)
mg_now() { date +%s; }

# @effect mg_claim
# 이유: 커밋 상태(맡음 신호)를 GitHub 에 남긴다
mg_claim() { # <저장소> <커밋> <held|released>
  local say="맡은 맥이 손을 놓음"
  [[ "$3" != held ]] || say="맥 하나가 못 돈 맥 조각을 맡음 (3분마다 새로 남긴다)"
  gh api "repos/$1/statuses/$2" -f state=success -f context="$MG_CLAIM" -f description="$3 · $say" >/dev/null 2>&1
}

# @effect mg_beat
# 이유: 시각을 읽고, 마지막 신호에서 3분이 지났으면 새 신호를 남긴다. 못 남기면 30초 뒤에 다시 한다
mg_beat() {
  local now; now="$(mg_now)"
  [[ $((now - MG_BEAT_AT)) -ge $MG_CLAIM_EVERY ]] || return 0
  if mg_claim "$MG_REPO" "$MG_SHA" held; then MG_BEAT_AT="$now"; else MG_BEAT_AT=$((now - MG_CLAIM_EVERY + 30)); fi
}

# @effect mg_watch
# 이유: 뒤에서 도는 시험(MG_CHILD)이 끝날 때까지 신호를 남기며 기다린다 → 그 시험의 끝 코드.
#   신호는 이 도구 자신이 남긴다 — 따로 띄운 프로그램이 남기면 이 도구만 죽었을 때 신호가 계속 나간다
mg_watch() {
  while kill -0 "$MG_CHILD" 2>/dev/null; do mg_beat; sleep 5; done
  wait "$MG_CHILD"
}

# @effect mg_drop
# 이유: 도구가 밖에서 끊겼다 — 돌던 시험을 끝내고, 신호를 남기던 중이면 "놓음"을 남긴 뒤 끝난다
mg_drop() {
  trap - INT TERM HUP
  [[ -z "$MG_CHILD" ]] || kill -TERM -- "-$MG_CHILD" 2>/dev/null
  [[ -z "$MG_REPO" ]] || mg_claim "$MG_REPO" "$MG_SHA" released
  exit 130
}

# @effect mg_hold
# 이유: GitHub 의 자동 재실행이 부른다 — 커밋 상태를 1분마다 읽으며 기다린다
#   끝 코드 0 = 맡은 맥이 통과시켰다(다시 줄 세울 것이 없다) · 1 = 지금 다시 줄 세운다(신호 없음 · 끊김 · 놓음 · 60분)
mg_hold() { # <저장소> <커밋> <못 돈 조각 번호..>
  local repo="$1" sha="$2" need json="" new state waited=0 unread=0; shift 2; need="$*"
  while :; do
    # 한 번 못 읽으면 앞에 읽은 것으로 본다. 그 사이에도 시각은 가므로, 계속 못 읽으면 "끊김"이 된다
    new="$(gh api "repos/$repo/commits/$sha/status?per_page=100" --jq .statuses 2>/dev/null)" && [[ -n "$new" ]] && json="$new"
    if [[ -z "$json" && $unread -lt 3 ]]; then unread=$((unread + 1)); sleep 20; continue; fi
    state="$(mg_claim_state "$(mg_now)" "$need" <<<"${json:-[]}")"
    case "$state" in
      passed) echo "맥 조각 ${need} 은 맡은 맥이 같은 커밋으로 돌려 통과시켰다 — 다시 줄 세울 것이 없다"; return 0 ;;
      live) [[ $waited -lt $MG_HOLD_MAX ]] || { echo "맡은 맥을 $((waited / 60))분 기다렸다 — 다시 줄 세운다"; return 1; } ;;
      gone) echo "맡은 맥의 신호가 $((MG_CLAIM_DEAD / 60))분 넘게 끊겼다 — 다시 줄 세운다"; return 1 ;;
      released) echo "맡은 맥이 손을 놓았다 — 다시 줄 세운다"; return 1 ;;
      *) echo "맥 조각 ${need} 을 맡은 맥이 없다 — 다시 줄 세운다"; return 1 ;;
    esac
    [[ $waited -gt 0 ]] || echo "GitHub 밖의 맥이 조각 ${need} 을 맡고 있다(커밋 상태 ${MG_CLAIM}) — 통과 기록이 나오거나 신호가 끊길 때까지 1분마다 본다"
    sleep 60; waited=$((waited + 60))
  done
}

mg_ann() { # <repo> <job id> → 못 받음 주석이 있으면 1
  local c
  c="$(gh api "repos/$1/check-runs/$2/annotations" --jq '[.[]?.message // "" | select(test("not acquired by Runner"))] | length' 2>/dev/null || echo 0)"
  [[ "${c:-0}" -gt 0 ]] && echo 1 || echo 0
}

# ── 순수: 작업 JSON 하나(표준 입력) → '번호<TAB>결론<TAB>러너<TAB>단계 수<TAB>끝난 시각'. 빈 값은 '-' (탭 사이가 비면 읽을 때 밀린다)
mg_job_row() { jq -r '[(.id // "-"), (.conclusion // "-"), (.runner_id // 0), (.steps // [] | length), (.completed_at // "-")] | @tsv' 2>/dev/null; }

# @effect mg_attempt_row
# 이유: 실행의 한 시도에서 이름이 같은 작업의 결과를 GitHub 에서 읽는다 → mg_job_row 의 줄 (없거나 못 읽으면 빈 값)
mg_attempt_row() { # <저장소> <실행 번호> <시도> <작업 이름>
  gh api "repos/$1/actions/runs/$2/attempts/$3/jobs?per_page=100" 2>/dev/null | jq -c --arg n "$4" '[.jobs[]? | select(.name == $n)][0] // empty' 2>/dev/null | mg_job_row
}

# 이 조각이 자리를 못 받은 것인가 → 1 | 0. 러너가 배정된 적 없고 단계도 없는 취소에 "not acquired by Runner" 주석이 있어야 한다.
# Contracts 만 다시 돌리면 GitHub 가 끝난 조각을 새 번호로 복사하고 주석은 옮기지 않는다. 복사본은 끝난 시각이 원래 조각과 같다 —
# 그래서 제 주석이 없으면 같은 실행의 앞 시도로 거슬러 가며, 끝난 시각까지 같은 조각(복사본의 원래 것)에서만 주석을 찾는다.
# 끝난 시각이 다르면 새로 돈 결과다: 사람이 취소했거나 시간이 넘은 것이니 앞 시도에 주석이 있어도 0 이다. 읽지 못해도 0.
mg_never() { # <repo> <run id> <시도> <조각 이름> <번호> <결론> <러너> <단계 수> <끝난 시각>
  local repo="$1" run="$2" a="$3" name="$4" id="$5" concl="$6" runner="$7" steps="$8" done_at="$9" row at
  while :; do
    [[ "$concl" == cancelled && "$runner" == 0 && "$steps" == 0 ]] || { echo 0; return; }
    [[ "$(mg_ann "$repo" "$id")" == 1 ]] && { echo 1; return; }
    [[ "$a" =~ ^[0-9]+$ && "$a" -gt 1 && "$done_at" != "-" ]] || { echo 0; return; }
    a=$((a - 1))
    row="$(mg_attempt_row "$repo" "$run" "$a" "$name")"
    IFS=$'\t' read -r id concl runner steps at <<<"$row"
    [[ -n "$row" && "$at" == "$done_at" ]] || { echo 0; return; }
  done
}

# 검사 목록의 작업 번호 하나로 같은 것을 묻는다 → 1 | 0
mg_never_job() { # <repo> <job id>
  local job id concl runner steps at
  [[ "$(mg_ann "$1" "$2")" == 1 ]] && { echo 1; return; }
  job="$(gh api "repos/$1/actions/jobs/$2" 2>/dev/null)"
  [[ -n "$job" ]] || { echo 0; return; }
  IFS=$'\t' read -r id concl runner steps at <<<"$(mg_job_row <<<"$job")"
  mg_never "$1" "$(jq -r '.run_id // ""' <<<"$job")" "$(jq -r '.run_attempt // ""' <<<"$job")" "$(jq -r '.name // ""' <<<"$job")" "$id" "$concl" "$runner" "$steps" "$at"
}

# @effect mg_queued_again
# 이유: 줄만 서 있는 작업의 앞 시도를 GitHub 에서 읽는다 → 1 앞 시도에서 자리를 못 받아 다시 줄 섰다 · 0 첫 시도의 줄이다(GitHub 이 먼저다)
mg_queued_again() { # <저장소> <작업 번호>
  local job run a name row id concl runner steps at
  job="$(gh api "repos/$1/actions/jobs/$2" 2>/dev/null)"
  run="$(jq -r '.run_id // ""' <<<"$job" 2>/dev/null)"; a="$(jq -r '.run_attempt // 1' <<<"$job" 2>/dev/null)"; name="$(jq -r '.name // ""' <<<"$job" 2>/dev/null)"
  [[ "$a" =~ ^[0-9]+$ && "$a" -gt 1 ]] || { echo 0; return; }
  row="$(mg_attempt_row "$1" "$run" "$((a - 1))" "$name")"
  [[ -n "$row" ]] || { echo 0; return; }
  IFS=$'\t' read -r id concl runner steps at <<<"$row"
  mg_never "$1" "$run" "$((a - 1))" "$name" "$id" "$concl" "$runner" "$steps" "$at"
}

# @effect mg_lost
# 이유: 이 맥 검사가 자리를 못 받은 것인지 GitHub 에서 읽는다 → 1 | 0. 한 번 1 로 안 것은 파일에 적어 다시 묻지 않는다
mg_lost() { # <저장소> <아는 것 파일> <상태> <결론> <작업 번호>
  local never=0
  if grep -qx "$5 $3" "$2" 2>/dev/null; then echo 1; return; fi
  case "$3:$4" in
    COMPLETED:CANCELLED) never="$(mg_never_job "$1" "$5")" ;;
    COMPLETED:*|IN_PROGRESS:*|:*) ;;
    *)
      never="$(mg_queued_again "$1" "$5")" ;;
  esac
  [[ "$never" != 1 ]] || echo "$5 $3" >> "$2"
  echo "$never"
}

# @effect mg_seats
# 이유: 맥 검사마다 자리를 못 받았는지 GitHub 에서 읽어 '검사 이름<TAB>mg_seat 의 낱말' 줄로 낸다
mg_seats() { # <저장소> <아는 것 파일> — 표준 입력: PR 의 검사 목록(JSON)
  local name st concl url
  while IFS=$'\t' read -r name st concl url; do
    [[ -z "$name" ]] || printf '%s\t%s\n' "$name" "$(mg_seat "$st" "$concl" "$(mg_lost "$1" "$2" "$st" "$concl" "${url##*/job/}")")"
  done < <(mg_rollup macrows)
}

# @effect mg_where
# 이유: PR 의 맥 검사 하나가 지금 어떻게 됐는지 GitHub 에서 새로 읽는다 → mg_seat 의 낱말. 못 읽었거나 목록에 없으면 wait
mg_where() { # <PR> <저장소> <검사 이름> <아는 것 파일>
  local word
  word="$(gh pr view "$1" -R "$2" --json statusCheckRollup 2>/dev/null | jq -c --arg n "$3" '.statusCheckRollup |= map(select(.name == $n))' 2>/dev/null | mg_seats "$2" "$4" | sed -n '1s/^.*'$'\t''//p')"
  echo "${word:-wait}"
}

# @effect mg_recorded
# 이유: 이 커밋에 이미 남은 통과 기록을 GitHub 에서 읽는다 → 조각 번호들 (도구가 끊겼다 다시 돌 때, 통과한 조각을 또 돌리지 않는다)
mg_recorded() { # <저장소> <커밋>
  local desc
  desc="$(gh api "repos/$1/commits/$2/status?per_page=100" 2>/dev/null | jq -r --arg l "$MG_CONTEXT" '[.statuses[]? | select(.context == $l and .state == "success")][0].description // ""' 2>/dev/null)"
  [[ "$desc" == shards=* ]] || return 0
  desc="${desc#shards=}"; desc="${desc%% *}"; echo "${desc//,/ }"
}

# @effect mg_merge_at
# 이유: PR 의 머리가 아직 이 커밋일 때만 합친다(그 사이 바뀌었으면 GitHub 이 거절한다). 거절돼도 이미 합쳐져 있으면 된 것이고, 서버 오류는 네 번까지 다시 한다
mg_merge_at() { # <PR> <저장소> <커밋>
  local out tries=0
  while :; do
    tries=$((tries + 1))
    if out="$(gh pr merge "$1" -R "$2" --merge --match-head-commit "$3" 2>&1)"; then echo "$out"; echo "#$1 를 합쳤다"; return 0; fi
    echo "$out"
    [[ "$(gh pr view "$1" -R "$2" --json state --jq .state 2>/dev/null)" == MERGED ]] && return 0
    [[ "$out" == *"Something went wrong"* || "$out" == *"Server Error"* || "$out" == *"502"* || "$out" == *"503"* ]] && [[ $tries -lt 4 ]] || { echo "::error::합치지 못함"; return 1; }
    sleep $((15 * tries))
  done
}

# 실패한 작업의 로그에서 까닭 줄(::error)만 → 시각과 끝 코드 줄은 뺀다(되풀이를 견줄 때 쓴다)
mg_why() { # <repo> <job id>
  local w
  w="$(gh api "repos/$1/actions/jobs/$2/logs" 2>/dev/null | sed -n 's/^.*##\[error\]//p' | grep -v '^Process completed with exit code' | tail -3)"
  echo "${w:-까닭 줄 없음 — 작업 로그를 봐야 한다}"
}

mg_verdict() {
  local jobs rows id name concl runner steps at never gap_nums status desc verdict state
  jobs="$(gh api "repos/$REPO/actions/runs/$RUN_ID/attempts/$ATTEMPT/jobs?per_page=100" 2>/dev/null)" || { echo "::error::조각 결과를 읽지 못함"; return 1; }
  rows=""
  while IFS=$'\t' read -r id name concl runner steps at; do
    [[ -n "$id" ]] || continue
    never="$(mg_never "$REPO" "$RUN_ID" "$ATTEMPT" "$name" "$id" "$concl" "$runner" "$steps" "$at")"
    rows="${rows}${name}"$'\t'"${concl}"$'\t'"${never}"$'\n'
  done < <(jq -r '.jobs[] | select(.name | startswith("Shard (macos")) | [.id, .name, (.conclusion // ""), (.runner_id // 0), (.steps | length), (.completed_at // "-")] | @tsv' <<<"$jobs")
  verdict="$(printf '%s' "$rows" | mg_classify)"
  echo "맥 조각 판정: $verdict"
  case "$verdict" in
    OK) return 0 ;;
    REAL*) echo "::error::맥 조각이 실제로 실패했거나 사람이 · 시간 초과로 취소됨:${verdict#REAL} — 자리를 못 받은 것이 아니라서 막는다"; return 1 ;;
  esac
  gap_nums="${verdict#GAP }"
  status="$(gh api "repos/$REPO/commits/$HEAD_SHA/statuses?per_page=100" --jq "[.[] | select(.context==\"$MG_CONTEXT\")][0] | [.state // \"\", .description // \"\"] | @tsv" 2>/dev/null || true)"
  state="${status%%$'\t'*}"; desc="${status#*$'\t'}"
  if [[ "$state" == success && "$(mg_covers "$gap_nums" "$desc")" == yes ]]; then
    echo "::warning::맥 조각 ${gap_nums} 은 GitHub 가 자리를 주지 않아 이 맥에서 같은 커밋(${HEAD_SHA:0:7})으로 돌려 통과했다 (${desc})"
    [[ -z "${GITHUB_STEP_SUMMARY:-}" ]] || printf '### 못 돈 맥 조각 %s\n\nGitHub 가 맥 자리를 주지 않았다. 같은 커밋 `%s` 을 이 맥에서 돌려 통과한 기록이 있어 통과로 센다 (`%s`).\n' "$gap_nums" "${HEAD_SHA:0:7}" "$desc" >> "$GITHUB_STEP_SUMMARY"
    return 0
  fi
  echo "::error::맥 조각 ${gap_nums} 은 GitHub 가 자리를 주지 않아 돌지 못했고, 이 맥에서 돌려 통과한 기록(${MG_CONTEXT})이 아직 없다. 합치려면: bash tools/mac-gap.sh merge <PR 번호>"
  [[ -z "${GITHUB_STEP_SUMMARY:-}" ]] || printf '### 못 돈 맥 조각 %s — 이 맥 확인 기다림\n\n`bash tools/mac-gap.sh merge <PR>` 가 이 커밋을 이 맥에서 돌려 통과하면 기록을 남기고 이 검사를 다시 돌린다.\n' "$gap_nums" >> "$GITHUB_STEP_SUMMARY"
  return 1
}

mg_run() { # <조각 번호..> — 현재 커밋의 깨끗한 복사본을 옆 저장소가 없는 자리에서, CI 와 같은 명령으로 조각마다 차례로
  # 이 작업 폴더 곁에는 옆 저장소(scv-claude-code 등)가 있고 커밋하지 않은 것도 있어 결과에 섞인다 — GitHub 러너에는 없다.
  # 그래서 같은 커밋을 임시 폴더에 새로 받아(추적하는 파일만) 거기서 돌린다. 시험을 건너뛰거나 기대를 바꾸지 않는다.
  local n rc=0 modern sha tmp copy
  modern="$(command -v brew >/dev/null 2>&1 && echo "$(brew --prefix)/bin" || echo /opt/homebrew/bin)"
  sha="$(git rev-parse HEAD)"
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/mac-gap-run.XXXXXX")"; copy="$tmp/scv-core"
  git clone -q --no-hardlinks . "$copy" && git -C "$copy" checkout -q "$sha" || { echo "::error::깨끗한 복사본을 만들지 못함"; return 1; }
  for n in "$@"; do
    echo "── 맥 조각 ${n}/${MG_SHARDS} 을 이 맥에서 돌린다 (${sha:0:7} · 깨끗한 복사본 · 옆 저장소 없음)"
    if [[ "$n" == 1 ]]; then
      ( cd "$copy" && find core/scripts core/tests tests tools -type f -name '*.sh' -exec bash -n {} + ) || rc=1
      ( cd "$copy" && bash core/scripts/check-frontmatter.sh --project-dir . ) || rc=1
    fi
    ( cd "$copy" && env -u CLAUDE_CODE_SESSION_ID -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT -u SCV_SKILLS_DIR PATH="$modern:$PATH" \
        bash core/tests/run-focused.sh --jobs "$MG_JOBS" --retry-alone --dir tests --dir core/tests --also core/tests/run-dry.sh \
        --shard "${n}/${MG_SHARDS}" --timings core/tests/timings-macos.tsv ) || rc=1
  done
  [[ "$tmp" == "${TMPDIR:-/tmp}"/mac-gap-run.* ]] && rm -rf "$tmp"
  return $rc
}

# @effect mg_shard
# 이유: 조각 하나를 뒤에서(제 프로세스 묶음으로) 돌리고, 도는 동안 맡음 신호를 남긴다 → 그 조각의 끝 코드
mg_shard() { # <조각 번호> <로그 파일>
  local rc
  set -m
  mg_run "$1" > "$2" 2>&1 < /dev/null &
  MG_CHILD=$!
  set +m
  mg_watch; rc=$?
  MG_CHILD=""
  # 끝 코드만 믿지 않는다 — 통과 기록은 합치는 근거다. 시험 실행기의 끝 줄(통과 1개 이상 · 실패 0)이 있어야 통과로 센다
  if [[ $rc -eq 0 ]] && ! grep -q '^run-focused: pass=[1-9][0-9]* fail=0 ' <<<"$(tail -n 1 "$2")"; then
    echo "::error::끝 코드는 0 인데 시험 실행기의 끝 줄이 없다 — 통과로 세지 않는다" >> "$2"; rc=1
  fi
  return "$rc"
}

mg_merge() {
  local pr="$1" repo="${GITHUB_REPOSITORY:-}" head sha logdir rc
  [[ "$pr" =~ ^[0-9]+$ ]] || { echo "PR 번호가 필요하다"; return 2; }
  [[ -n "$repo" ]] || { echo "GITHUB_REPOSITORY 가 없다"; return 2; }
  logdir="${MAC_GAP_DIR:-$(mktemp -d "${TMPDIR:-/tmp}/mac-gap.XXXXXX")}"; mkdir -p "$logdir"
  sha="$(git rev-parse HEAD)"
  [[ -z "$(git status --porcelain --untracked-files=no)" ]] || { echo "::error::작업 폴더에 커밋하지 않은 것이 있다"; return 1; }
  head="$(gh pr view "$pr" -R "$repo" --json headRefOid --jq .headRefOid)"
  [[ "$head" == "$sha" ]] || { echo "::error::PR 머리(${head:0:7})와 이 작업 폴더의 커밋(${sha:0:7})이 다르다"; return 1; }
  MG_REPO="$repo"; MG_SHA="$sha"; MG_BEAT_AT=0
  trap mg_drop INT TERM HUP
  mg_attend "$pr" "$repo" "$sha" "$logdir"; rc=$?
  trap - INT TERM HUP
  [[ $rc -eq 0 ]] || mg_claim "$repo" "$sha" released
  return "$rc"
}

# @effect mg_attend
# 이유: PR 을 합칠 수 있을 때까지 지켜본다 — 신호를 남기고, 못 돈 조각을 이 맥에서 돌리고, 다 통과하면 합친다
mg_attend() { # <PR> <저장소> <커밋> <로그 폴더>
  local pr="$1" repo="$2" sha="$3" logdir="$4" json pending seats todo real total=0 state contracts n ran
  local recorded mine="" theirs="" known="$4/never.txt" note
  local rid cjid curl why last_why="" seen_job="" rerun_job="" same=0 fails=0 refused=0
  recorded="$(mg_recorded "$repo" "$sha")"
  [[ -z "$recorded" ]] || echo "이 커밋에서 이미 통과한 맥 조각: ${recorded} — 다시 돌리지 않는다"
  while [[ $total -lt 10800 ]]; do
    mg_beat
    json="$(gh pr view "$pr" -R "$repo" --json statusCheckRollup,mergeStateStatus,state 2>/dev/null || true)"
    if [[ -n "$json" ]]; then
      [[ "$(jq -r .state <<<"$json")" == MERGED ]] && { echo "#${pr} 는 이미 합쳐졌다"; return 0; }
      # 필수 맥 판정(Contracts)을 뺀 나머지 검사에서 끝난 것 중 실패 · 취소를 모은다
      real="$(mg_rollup real <<<"$json")"
      [[ -z "$real" ]] || { echo "::error::실패한 검사가 있어 합치지 않는다: $real"; return 1; }
      pending="$(mg_rollup pending <<<"$json")"
      # 맥이 아닌 검사가 다 끝났으면, 자리를 못 받은 맥 조각을 이 맥에서 돌린다. 이 커밋에서 이미 통과 기록이 있는 조각,
      # GitHub 이 지금 돌리는 조각, 첫 시도의 줄에 서 있는 조각은 돌리지 않는다 (같은 검사를 두 번 돌리지 않는다)
      if [[ "$(mg_rollup others <<<"$json")" -eq 0 ]]; then
        seats="$(mg_seats "$repo" "$known" <<<"$json")"
        real="$(sed -n 's/'$'\t''real$//p' <<<"$seats" | tr '\n' ' ')"
        [[ -z "$real" ]] || { echo "::error::취소된 맥 조각이 자리를 못 받은 것이 아니다: ${real}— 합치지 않는다"; return 1; }
        todo="$(mg_todo "$(sed -n 's|^Shard (macos \([0-9]*\)/.*'$'\t''here$|\1|p' <<<"$seats" | tr '\n' ' ')" "$recorded")"
        if [[ -n "$todo" ]]; then
          echo "자리를 못 받은 맥 조각: ${todo} — 같은 커밋(${sha:0:7})을 이 맥에서 조각마다 차례로 돌린다 (시험은 한 번에 ${MG_JOBS}개까지, 함께 돌다 실패한 것만 혼자 한 번 더)"
          ran=0
          for n in $todo; do
            # 앞 조각이 도는 동안 GitHub 이 자리를 줬을 수 있다 — 돌리기 바로 앞에서 다시 읽는다. 진짜 실패면 막는다
            case "$(mg_where "$pr" "$repo" "Shard (macos $n/$MG_SHARDS)" "$known")" in
              theirs) echo "맥 조각 ${n} 은 GitHub 이 그 사이 돌려 통과시켰다 — 이 맥에서는 돌리지 않는다"; theirs="$theirs $n" ;;
              wait) echo "맥 조각 ${n} 은 지금 GitHub 이 맡고 있다 — 이 맥에서는 돌리지 않는다"; continue ;;
              real) echo "::error::맥 조각 ${n} 이 GitHub 에서 실패했다 — 합치지 않는다"; return 1 ;;
              *)
                if mg_shard "$n" "$logdir/shard-$n.log"; then
                  echo "맥 조각 ${n} 이 이 맥에서 통과 — $(tail -n 1 "$logdir/shard-$n.log")"; mine="$mine $n"
                elif [[ "$(mg_where "$pr" "$repo" "Shard (macos $n/$MG_SHARDS)" "$known")" == theirs ]]; then
                  echo "맥 조각 ${n} 은 이 맥에서 실패했지만 그 사이 GitHub 이 돌려 통과시켰다 — GitHub 결과를 쓴다 (이 맥 로그 $logdir/shard-$n.log)"; theirs="$theirs $n"
                else
                  echo "::error::맥 조각 ${n} 이 이 맥에서 실패함 · $logdir/shard-$n.log"; tail -n 25 "$logdir/shard-$n.log"; return 1
                fi ;;
            esac
            # 조각마다 바로 남긴다 — 도중에 끊겨도 통과한 조각을 다시 돌리지 않는다. 판정은 가장 새 기록 하나만 읽으므로 앞의 것과 합쳐 쓴다
            # shellcheck disable=SC2086
            recorded="$(printf '%s\n' $recorded "$n" | sort -nu | tr '\n' ' ')"; recorded="${recorded% }"; ran=1
            # shellcheck disable=SC2086
            note="$(mg_record $recorded) · 이 맥${mine:- 없음} · GitHub${theirs:- 없음}"
            gh api "repos/$repo/statuses/$sha" -f state=success -f context="$MG_CONTEXT" -f description="$note" >/dev/null || return 1
            echo "확인 기록을 남겼다 ($MG_CONTEXT $note)"
          done
          # 이 맥에서 도는 동안 검사 목록이 바뀌었을 수 있다 — 다시 읽고 판단한다
          [[ $ran -eq 1 ]] || { sleep 30; total=$((total + 30)); }
          continue
        fi
      fi
      contracts="$(mg_rollup contracts <<<"$json")"
      # 확인 기록이 있어도 이미 실패로 끝난 Contracts 는 다시 돌려야 한다 (끝난 실행만 다시 돌릴 수 있다)
      # 같은 까닭으로 3번(까닭이 달라도 모두 6번) 실패하면 다시 돌려도 같다 — 까닭을 찍고 멈춘다. 끝없이 다시 돌리지 않는다
      if [[ "$contracts" == FAILURE && "$pending" -eq 0 ]]; then
        curl="$(mg_rollup contracts-url <<<"$json")"
        rid="$(sed -n 's|.*/runs/\([0-9]*\)/job/.*|\1|p' <<<"$curl")"
        cjid="$(sed -n 's|.*/job/\([0-9]*\).*|\1|p' <<<"$curl")"
        if [[ -n "$cjid" && "$cjid" != "$seen_job" ]]; then
          seen_job="$cjid"; fails=$((fails + 1)); why="$(mg_why "$repo" "$cjid")"
          if [[ "$why" == "$last_why" ]]; then same=$((same + 1)); else same=1; last_why="$why"; fi
          if [[ $same -ge 3 || $fails -ge 6 ]]; then
            [[ $same -ge 3 ]] && echo "::error::Contracts (macos-latest) 가 같은 까닭으로 ${same}번 실패했다 — 더 다시 돌리지 않는다:" \
              || echo "::error::Contracts (macos-latest) 가 ${fails}번 실패했다 — 더 다시 돌리지 않는다. 마지막 까닭:"
            echo "$why"; return 1
          fi
          echo "Contracts (macos-latest) 실패 ${fails}번째 — $(head -1 <<<"$why")"
        fi
        if [[ -n "$rid" && -n "$cjid" && "$cjid" != "$rerun_job" ]]; then
          if gh run rerun "$rid" -R "$repo" --job "$cjid" >/dev/null 2>&1; then rerun_job="$cjid"; refused=0
          else
            refused=$((refused + 1))
            [[ $refused -lt 20 ]] || { echo "::error::Contracts (macos-latest) 의 다시 돌리기를 GitHub 가 ${refused}번 거절했다 (실행 $rid). 마지막 실패 까닭:"; echo "$last_why"; return 1; }
          fi
        fi
      fi
      state="$(jq -r .mergeStateStatus <<<"$json")"
      case "$state" in
        DIRTY|DRAFT) echo "::error::#${pr} 가 ${state} 상태라 합칠 수 없다"; return 1 ;;
        BEHIND) echo "::error::#${pr} 가 main 보다 뒤처졌다 — 가지를 main 위로 옮겨 다시 올려야 한다(머리 커밋이 바뀌면 검사와 이 맥 확인을 다시 한다)"; return 1 ;;
      esac
      if [[ "$pending" -eq 0 && "$contracts" == SUCCESS && "$state" != BLOCKED && "$state" != DIRTY && "$state" != DRAFT ]]; then
        mg_merge_at "$pr" "$repo" "$sha"; return $?
      fi
    fi
    sleep 30; total=$((total + 30))
  done
  echo "::error::3시간 안에 합칠 수 있게 되지 않음"; return 1
}

# 직접 실행했을 때만 명령을 받는다(시험이 이 파일을 불러 쓸 수 있게)
[[ "${BASH_SOURCE[0]}" == "$0" ]] || return 0 2>/dev/null
cmd="${1:-}"; shift || true
case "$cmd" in
  rollup) mg_rollup "${1:-}" ;;
  classify) mg_classify ;;
  covers) mg_covers "${1:-}" "${2:-}" ;;
  verdict) : "${REPO:?}" "${RUN_ID:?}" "${ATTEMPT:?}" "${HEAD_SHA:?}"; mg_verdict ;;
  run) [[ $# -gt 0 ]] || { echo "조각 번호가 필요하다"; exit 2; }; mg_run "$@" ;;
  merge|wrapper|unit)
    # shellcheck source=tools/mac-wrapper.sh
    [[ "$cmd" == merge ]] || . "$MG_DIR/mac-wrapper.sh" || exit 3
    # 도는 동안 이 맥이 잠들지 않게 한다 (맥에만 있는 명령이고, 이 도구가 끝나면 함께 끝난다)
    if [[ "$cmd" != unit ]] && command -v caffeinate >/dev/null 2>&1; then caffeinate -i -w $$ >/dev/null 2>&1 & fi
    case "$cmd" in
      merge) mg_merge "${1:-}" ;;
      unit) mg_unit "$@" ;; # wrapper 가 묶음마다 부르는 속 명령
      *) [[ "$(uname -s)" == Darwin ]] || { echo "맥 검사는 맥에서만 돌릴 수 있다 — GitHub 을 기다려야 한다"; exit 3; }
         mg_wrapper "${1:-}" "${2:-}" "${3:-}" ;;
    esac ;;
  hold) [[ $# -ge 3 ]] || { echo "저장소 · 커밋 · 조각 번호가 필요하다"; exit 2; }; mg_hold "$@" ;;
  *) awk 'NR > 1 { if ($0 !~ /^#/) exit; sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}" >&2; exit 2 ;;
esac
