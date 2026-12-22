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
#   run <N>...      이 작업 폴더의 현재 커밋으로 맥 조각 N 번을 CI 와 같은 명령으로 돌린다 (조각마다 차례로)
#   merge <PR>      PR 의 검사를 기다리다가 못 돈 조각만 있으면 이 맥에서 돌리고, 통과하면 확인 기록을 남겨 합친다
#                   환경: GITHUB_REPOSITORY · 작업 폴더 = PR 의 머리 커밋 · 시험 로그 폴더 MAC_GAP_DIR (없으면 임시 폴더)
#   classify        표준 입력 '조각이름<TAB>결론<TAB>못받음(0|1)' → OK | GAP <번호..> | REAL <이름..>
#   covers <목록> <기록>   기록(shards=6,7)이 못 돈 조각 목록(6 7)을 덮으면 yes
#
# 구별: 사람이 취소했거나 돌다 시간이 넘어 취소된 조각은 자리를 못 받은 것과 다르다 — 못 돈 것은 "러너가 배정된 적이
# 없음(runner_id 0 · 단계 없음)" 이고 "not acquired by Runner" 주석이 있는 것뿐이다. 나머지 취소는 진짜 실패로 막는다.
# 확인 기록: 커밋 상태 mac-gap/local (description: shards=7) — 이 맥이 통과시킨 조각 번호.
# bash 3.2 에서도 돈다(맥 기본 bash).

set -uo pipefail
MG_CONTEXT="mac-gap/local"
MG_SHARDS=7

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
#   real      필수 맥 판정을 뺀 끝난 검사 중 실패 · 취소(맥 조각 취소는 제외)의 이름들을 ', ' 로 이은 것
#   pending   안 끝난 검사 수(필수 맥 판정 제외)
#   gaprows   취소된 맥 조각 '이름<TAB>detailsUrl' 줄들
#   contracts / contracts-url   필수 맥 판정의 결론 · 상세 주소
mg_rollup() {
  local mode="$1" pre='[.statusCheckRollup[]? | .name = (.name // .context // "")]'
  case "$mode" in
    real) jq -r "$pre"' | [.[] | select(.name != "Contracts (macos-latest)") | select(.conclusion=="FAILURE" or .conclusion=="TIMED_OUT" or .conclusion=="ACTION_REQUIRED" or (.conclusion=="CANCELLED" and (.name | startswith("Shard (macos") | not)))] | map(.name) | join(", ")' ;;
    pending) jq "$pre"' | [.[] | select((.status // "COMPLETED") != "COMPLETED") | select(.name != "Contracts (macos-latest)")] | length' ;;
    gaprows) jq -r "$pre"' | .[] | select((.name | startswith("Shard (macos")) and .conclusion=="CANCELLED") | [.name, (.detailsUrl // "")] | @tsv' ;;
    contracts) jq -r "$pre"' | [.[] | select(.name=="Contracts (macos-latest)")][0].conclusion // ""' ;;
    contracts-url) jq -r "$pre"' | [.[] | select(.name=="Contracts (macos-latest)")][0].detailsUrl // ""' ;;
  esac
}

# ── 순수: 조각 번호들 → 'shards=6,7'
mg_record() { local out="" n; for n in "$@"; do out="${out:+$out,}$n"; done; echo "shards=$out"; }

mg_ann() { # <repo> <job id> → 못 받음 주석이 있으면 1
  local c
  c="$(gh api "repos/$1/check-runs/$2/annotations" --jq '[.[]?.message // "" | select(test("not acquired by Runner"))] | length' 2>/dev/null || echo 0)"
  [[ "${c:-0}" -gt 0 ]] && echo 1 || echo 0
}

# ── 순수: 작업 JSON 하나(표준 입력) → '번호<TAB>결론<TAB>러너<TAB>단계 수<TAB>끝난 시각'. 빈 값은 '-' (탭 사이가 비면 읽을 때 밀린다)
mg_job_row() { jq -r '[(.id // "-"), (.conclusion // "-"), (.runner_id // 0), (.steps // [] | length), (.completed_at // "-")] | @tsv' 2>/dev/null; }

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
    row="$(gh api "repos/$repo/actions/runs/$run/attempts/$a/jobs?per_page=100" 2>/dev/null | jq -c --arg n "$name" '[.jobs[]? | select(.name == $n)][0] // empty' 2>/dev/null | mg_job_row)"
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
        bash core/tests/run-focused.sh --dir tests --dir core/tests --also core/tests/run-dry.sh \
        --shard "${n}/${MG_SHARDS}" --timings core/tests/timings-macos.tsv ) || rc=1
  done
  [[ "$tmp" == "${TMPDIR:-/tmp}"/mac-gap-run.* ]] && rm -rf "$tmp"
  return $rc
}

# 이 PR 의 맥 조각 n 이 GitHub 에서 지금 어떻게 끝났는지: SUCCESS · FAILURE · CANCELLED · 빈 값(아직)
mg_gh_shard() { # <PR> <repo> <n>
  gh pr view "$1" -R "$2" --json statusCheckRollup --jq "[.statusCheckRollup[]? | select((.name // \"\")==\"Shard (macos $3/${MG_SHARDS})\")][0].conclusion // \"\"" 2>/dev/null
}

mg_merge() {
  local pr="$1" repo="${GITHUB_REPOSITORY:-}" head json pending gaprows gap real total=0 sha tries=0 out state contracts logdir recorded=""
  local rid cjid curl why last_why="" seen_job="" rerun_job="" same=0 fails=0 refused=0
  [[ "$pr" =~ ^[0-9]+$ ]] || { echo "PR 번호가 필요하다"; return 2; }
  [[ -n "$repo" ]] || { echo "GITHUB_REPOSITORY 가 없다"; return 2; }
  logdir="${MAC_GAP_DIR:-$(mktemp -d "${TMPDIR:-/tmp}/mac-gap.XXXXXX")}"; mkdir -p "$logdir"
  sha="$(git rev-parse HEAD)"
  [[ -z "$(git status --porcelain --untracked-files=no)" ]] || { echo "::error::작업 폴더에 커밋하지 않은 것이 있다"; return 1; }
  head="$(gh pr view "$pr" -R "$repo" --json headRefOid --jq .headRefOid)"
  [[ "$head" == "$sha" ]] || { echo "::error::PR 머리(${head:0:7})와 이 작업 폴더의 커밋(${sha:0:7})이 다르다"; return 1; }
  while [[ $total -lt 10800 ]]; do
    json="$(gh pr view "$pr" -R "$repo" --json statusCheckRollup,mergeStateStatus,state 2>/dev/null || true)"
    if [[ -n "$json" ]]; then
      [[ "$(jq -r .state <<<"$json")" == MERGED ]] && { echo "#${pr} 는 이미 합쳐졌다"; return 0; }
      # 필수 맥 판정(Contracts)을 뺀 나머지 검사에서 끝난 것 중 실패 · 취소를 모은다
      real="$(mg_rollup real <<<"$json")"
      [[ -z "$real" ]] || { echo "::error::실패한 검사가 있어 합치지 않는다: $real"; return 1; }
      pending="$(mg_rollup pending <<<"$json")"
      gaprows="$(mg_rollup gaprows <<<"$json")"
      # 이 커밋에서 이 맥이 이미 통과시켜 기록을 남긴 조각은 다시 돌리지 않는다 (Contracts 가 다시 돌기를 기다리는 동안 같은 조각이 또 돌던 것을 막는다)
      if [[ "$pending" -eq 0 && -n "$gaprows" && -z "$recorded" ]]; then
        # 취소된 맥 조각이 정말 못 받은 것인지 주석으로 읽는다 (복사본이면 앞 시도의 원래 조각에서)
        local rows="" nm url jid
        while IFS=$'\t' read -r nm url; do
          jid="${url##*/job/}"
          rows="${rows}${nm}"$'\t'"cancelled"$'\t'"$(mg_never_job "$repo" "$jid")"$'\n'
        done <<<"$gaprows"
        gap="$(printf '%s' "$rows" | mg_classify)"
        case "$gap" in
          REAL*) echo "::error::취소된 맥 조각이 자리를 못 받은 것이 아니다:${gap#REAL} — 합치지 않는다"; return 1 ;;
          GAP*)
            local nums="${gap#GAP }" n g mine="" theirs=""
            echo "자리를 못 받은 맥 조각:${nums} — 같은 커밋(${sha:0:7})을 조각마다 차례로(동시에 돌면 시간 재는 시험이 흔들려 한 번에 하나) 이 맥에서 돌린다"
            for n in $nums; do
              # 이 맥에서 도는 동안 GitHub 가 자리를 줘 끝냈으면 그 결과를 쓴다. 진짜 실패면 막는다.
              g="$(mg_gh_shard "$pr" "$repo" "$n")"
              case "$g" in
                SUCCESS) echo "맥 조각 ${n} 은 GitHub 가 그 사이 돌려 통과시켰다 — 이 맥에서는 돌리지 않는다"; theirs="$theirs $n"; continue ;;
                FAILURE|TIMED_OUT) echo "::error::맥 조각 ${n} 이 GitHub 에서 실패했다 — 합치지 않는다"; return 1 ;;
              esac
              if mg_run "$n" > "$logdir/shard-$n.log" 2>&1; then
                echo "맥 조각 ${n} 이 이 맥에서 통과 — $(tail -1 "$logdir/shard-$n.log")"; mine="$mine $n"
              else
                g="$(mg_gh_shard "$pr" "$repo" "$n")"
                case "$g" in
                  SUCCESS) echo "맥 조각 ${n} 은 이 맥에서 실패했지만 그 사이 GitHub 가 돌려 통과시켰다 — GitHub 결과를 쓴다 (이 맥 로그 $logdir/shard-$n.log)"; theirs="$theirs $n" ;;
                  *) echo "::error::맥 조각 ${n} 이 이 맥에서 실패함 · $logdir/shard-$n.log"; tail -25 "$logdir/shard-$n.log"; return 1 ;;
                esac
              fi
            done
            # shellcheck disable=SC2086
            gh api "repos/$repo/statuses/$sha" -f state=success -f context="$MG_CONTEXT" \
              -f description="$(mg_record $nums) · 이 맥${mine:- 없음} · GitHub${theirs:- 없음}" >/dev/null || return 1
            recorded="$nums"
            echo "확인 기록을 남겼다 ($MG_CONTEXT $(mg_record $nums) · 이 맥${mine:- 없음} · GitHub${theirs:- 없음})"
            continue ;; # 이 맥에서 도는 동안 검사 목록이 바뀌었을 수 있다 — 다시 읽고 판단한다
        esac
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
        while :; do
          tries=$((tries + 1))
          if out="$(gh pr merge "$pr" -R "$repo" --merge 2>&1)"; then echo "$out"; echo "#${pr} 를 합쳤다"; return 0; fi
          echo "$out"
          [[ "$(gh pr view "$pr" -R "$repo" --json state --jq .state 2>/dev/null)" == MERGED ]] && return 0
          [[ "$out" == *"Something went wrong"* || "$out" == *"Server Error"* || "$out" == *"502"* || "$out" == *"503"* ]] && [[ $tries -lt 4 ]] || { echo "::error::합치지 못함"; return 1; }
          sleep $((15 * tries))
        done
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
  merge) mg_merge "${1:-}" ;;
  *) sed -n '2,19p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
