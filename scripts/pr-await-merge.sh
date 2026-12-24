#!/usr/bin/env bash
# pr-await-merge.sh — PR 하나가 합칠 수 있게 될 때까지 기다렸다가 합친다.
#
#   pr-await-merge.sh <PR 번호> [--no-merge]
#
#   --no-merge   기다리기만 하고 합치지 않는다
#
# 환경: GH_TOKEN(gh 가 쓰는 토큰) · GITHUB_REPOSITORY(owner/repo — 러너가 오지 않은 작업을 다시 돌릴 때 쓴다)
# 끝 코드: 0 합쳤다(다른 쪽이 이미 합친 것도. --no-merge 면 합칠 수 있다) · 1 검사 실패 · 충돌 · 초안 · 시간 초과 · 합치기 실패 · 2 잘못된 인자
# 합치기 명령이 GitHub 서버의 잠깐 오류로 실패하면 네 번까지 다시 한다(0.130.0+). 거절은 한 번에 실패한다.
#
# 래퍼가 본체를 싣는 PR 을 사람 손 없이 합칠 때 쓴다. 기다리는 구간은 예전 승격 실행에 있던 것을 그대로 옮겼다 —
# 두 번 틀렸던 자리라 긴 설명과 표식을 함께 옮겼고, tests/test-promote-wait.sh 가 표식 사이를 잘라 녹화된 PR 상태로 다시 돌린다.
# 필요한 도구: gh · jq.
set -uo pipefail
# shellcheck source=lib/pr-flow.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/pr-flow.sh"

# @effect pr_await_mergeable
# 이유: gh 로 PR 의 상태와 검사를 되풀이해 읽고, 러너가 오지 않은 작업을 다시 돌리고, 뒤처진 가지를 기준 가지에 맞춘다
pr_await_mergeable() {
  local number="$1" head="$2" base="$3"
  # >>> await-mergeable — replayed verbatim by tests/test-promote-wait.sh.
  # Keep both markers. The test slices between them and runs the real
  # block against recorded fixtures; without them it fails loudly
  # rather than silently testing nothing.
  #
  # Wait for GitHub's own mergeability verdict, not for a check count.
  #
  # This block has now been wrong in both directions, so the reasoning
  # is worth keeping. First it asked whether checks had passed — but
  # `gh pr checks` exits non-zero while any check is pending, so that
  # read "not yet" for the whole wait. Then it asked how many checks
  # EXIST, which raced the moment of creation from the other side: a
  # matrix job that
  # a path filter skips is reported under its UNEXPANDED name — the
  # literal "Contract (<matrix.os placeholder>)", conclusion SKIPPED —
  # and it lands before the real jobs exist. So the count was 1
  # immediately, the loop broke, `gh pr checks --watch` saw one
  # COMPLETED entry and returned success, and the merge was then
  # rejected because the required checks had not started. That cost two
  # hand-merges in the 0.26.0 release.
  #
  # The fix is not "wait for more checks" — that same placeholder would
  # then hold the state at UNSTABLE forever and nothing would ever
  # merge. Three independent facts have to line up: nothing failed,
  # nothing is still running, and GitHub itself no longer calls the PR
  # BLOCKED. Only the last one knows what the required set is.
  echo "Waiting for #${number} to become mergeable..."
  local waited=0 total=0 state=UNKNOWN failed=0 pending=0 queued=0 ready=0 json="" reruns=0 never="" pair="" nap=10 verdicts=0
  # Two clocks (0.127.0). `waited` is the time in which the checks could have moved on: 1800s at most.
  # `total` also counts the time spent waiting for a machine — a job still queued, or one GitHub gave up
  # on — and ends the wait at 5400s: the wrappers' sync job has 120 minutes in all. While GitHub's arm64
  # macOS pool is short a job can wait for a machine far longer than it runs. A check that ran and failed
  # still stops at once.
  while [ "$waited" -lt 1800 ] && [ "$total" -lt 5400 ]; do
    json="$(gh pr view "$number" --json mergeStateStatus,statusCheckRollup,state 2>/dev/null || true)"
    if [ -n "$json" ]; then
      # Somebody else may merge it while this waits — a Mac that ran the checks no runner came for merges the PR
      # itself (tools/mac-gap.sh). GitHub answers UNKNOWN for a merged PR for good: fed the recorded state of one
      # (2026-12-24), this loop waited its whole 1800s and failed, and the release after it would not have gone out.
      if [ "$(printf '%s' "$json" | jq -r '.state // "OPEN"')" = MERGED ]; then
        echo "#${number} is already merged — nothing to wait for."
        ALREADY=1
        return 0
      fi
      state="$(printf '%s' "$json" | jq -r '.mergeStateStatus // "UNKNOWN"')"
      # Two shapes share this list: a check run carries status+conclusion,
      # a commit status carries state only. Read both or half the CI is
      # invisible here.
      failed="$(printf '%s' "$json" | jq '[.statusCheckRollup[]?
        | select(.conclusion=="FAILURE" or .conclusion=="TIMED_OUT"
              or .conclusion=="CANCELLED" or .conclusion=="ACTION_REQUIRED"
              or .state=="FAILURE" or .state=="ERROR")] | length')"
      pending="$(printf '%s' "$json" | jq '[.statusCheckRollup[]?
        | select((.status? // "COMPLETED") != "COMPLETED" or .state=="PENDING"
              or .state=="EXPECTED")] | length')"
      queued="$(printf '%s' "$json" | jq '[.statusCheckRollup[]? | select(.status=="QUEUED")] | length')"

      # A job GitHub never started is not a test result (0.81.3). When a hosted
      # pool runs dry (arm64 macOS, 2026-11-04/05) the job ends CANCELLED with the
      # annotation "The job was not acquired by Runner ...". If every failure is
      # one of those, re-run them and keep waiting until the total time is over
      # (0.127.0). GitHub refuses a re-run while the run is still going, so wait for the
      # rest of it first; a re-run takes 120s or more, which keeps the number of them
      # under GitHub's limit of 50 per run. Anything that ran and failed, or was
      # cancelled for any other reason, still stops.
      if [ "${failed:-0}" -gt 0 ]; then
        never=""
        for pair in $(printf '%s' "$json" | jq -r '.statusCheckRollup[]?
            | select(.conclusion=="CANCELLED") | (.detailsUrl // "")
            | capture("/actions/runs/(?<r>[0-9]+)/job/(?<j>[0-9]+)")? | "\(.r):\(.j)"'); do
          unstarted="$(gh api "repos/${GITHUB_REPOSITORY}/check-runs/${pair#*:}/annotations" \
               --jq '[.[]?.message // "" | select(test("not acquired by Runner"))] | length' 2>/dev/null || true)"
          if grep -qx '[1-9][0-9]*' <<<"$unstarted"; then
            never="${never} ${pair%%:*}"
          fi
        done
        # The result job of such a run fails with it ("Contracts (macos-latest)": one step, Verdict, that only
        # repeats how its shards ended). A shard that ran and failed is in this list on its own, so the result
        # job is not a failure of its own — but only beside a job no runner picked up.
        verdicts=0
        if [ -n "$never" ]; then
          for pair in $(printf '%s' "$json" | jq -r '.statusCheckRollup[]?
              | select(.conclusion=="FAILURE") | (.detailsUrl // "")
              | capture("/actions/runs/[0-9]+/job/(?<j>[0-9]+)")? | .j'); do
            if [ "$(gh api "repos/${GITHUB_REPOSITORY}/actions/jobs/${pair}" \
                 --jq '[.steps[]? | select(.conclusion=="failure") | .name] | join(",")' 2>/dev/null)" = "Verdict" ]; then
              verdicts=$((verdicts + 1))
            fi
          done
        fi
        if [ -n "$never" ] && [ "$(($(printf '%s\n' $never | grep -c .) + verdicts))" -eq "$failed" ]; then
          nap=30
          if [ "${pending:-0}" -eq 0 ]; then
            for pair in $(printf '%s\n' $never | sort -u); do
              if gh run rerun "$pair" --failed >/dev/null 2>&1; then
                reruns=$((reruns + 1)); waited=0; nap=120
                echo "No runner ever picked up a job in run ${pair} — re-running it (re-run ${reruns}, ${total}s in)."
              fi
            done
          fi
          sleep "$nap"
          total=$((total + nap))
          continue
        fi
        echo "::error::Checks failed on #${number} (${head} → ${base}). The chain stops here; the PR stays open."
        return 1
      fi
      case "$state" in
        DIRTY)
          echo "::error::#${number} (${head} → ${base}) conflicts with its base. Resolve it by hand; the chain stops here."
          return 1 ;;
        DRAFT)
          echo "::error::#${number} is still a draft."
          return 1 ;;
        BEHIND)
          # Strict required checks: the head has to carry the base's tip.
          gh pr update-branch "$number" >/dev/null 2>&1 || true ;;
      esac
      if [ "${pending:-0}" -eq 0 ] && [ "$state" != "BLOCKED" ] && [ "$state" != "UNKNOWN" ]; then
        ready=1
        break
      fi
    fi
    sleep 10
    total=$((total + 10))
    [ "${queued:-0}" -gt 0 ] || waited=$((waited + 10))
  done

  if [ "$ready" -ne 1 ] && [ "$total" -ge 5400 ]; then
    echo "::error::#${number} was still ${state} after ${total}s: no runner came for every job (${reruns} re-runs) — not merging. The PR stays open."
    return 1
  fi
  if [ "$ready" -ne 1 ]; then
    echo "::error::#${number} was still ${state} with ${pending} check(s) running after ${waited}s — not merging. Nothing is left half-promoted; the PR stays open."
    return 1
  fi
  # <<< await-mergeable
}

# @effect pr_merge_patient
# 이유: gh 로 PR 을 합치고, GitHub 서버의 잠깐 오류면 PR 의 상태를 읽은 뒤 기다렸다 다시 합친다
pr_merge_patient() {
  # The merge call (0.130.0). On 2026-12-17 every check of a wrapper's sync PR had passed and the one merge call got
  # "GraphQL: Something went wrong while executing your query"; the run failed and nothing was released. A short
  # server error is tried again: four calls in all, 15 · 30 · 60 seconds apart. After every failed call the PR's state
  # is read first — it may be merged all the same: the error came after the merge went through, or somebody else merged
  # it in between and GitHub refused this one. Otherwise a real refusal (a conflict, a draft, a required check) and an
  # answer this does not know still fail at the first call.
  local number="$1" tries=0 max=4 nap=15 out="" state=""
  while :; do
    tries=$((tries + 1))
    if out="$(gh pr merge "$number" --merge 2>&1)"; then
      [ -z "$out" ] || printf '%s\n' "$out"
      return 0
    fi
    [ -z "$out" ] || printf '%s\n' "$out"
    state="$(gh pr view "$number" --json state 2>/dev/null | jq -r '.state // empty' 2>/dev/null || true)"
    if [ "$state" = MERGED ]; then
      echo "GitHub answered the merge of #${number} with an error, but the pull request is merged."
      return 0
    fi
    if [ "$(scv_pr_merge_fail_kind "$out")" != again ]; then
      echo "::error::Could not merge #${number}."
      return 1
    fi
    if [ "$tries" -ge "$max" ]; then
      echo "::error::Could not merge #${number}: GitHub's server error stayed over ${tries} tries. The checks passed; merge it by hand or re-run this job."
      return 1
    fi
    echo "GitHub's server error at the merge of #${number} (try ${tries} of ${max}) — trying again in ${nap}s."
    sleep "$nap"
    nap=$((nap * 2))
  done
}

# @effect pam_usage
# 이유: 사용법을 표준 오류에 쓰고 끝낸다
pam_usage() { sed -n '4,6p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

NUMBER=""; MERGE=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-merge) MERGE=0; shift ;;
    -h|--help) pam_usage ;;
    -*) echo "pr-await-merge.sh: unknown flag: $1" >&2; pam_usage ;;
    *) [[ -z "$NUMBER" ]] || pam_usage; NUMBER="$1"; shift ;;
  esac
done
[[ "$NUMBER" =~ ^[0-9]+$ ]] || pam_usage
[[ -n "${GITHUB_REPOSITORY:-}" ]] || { echo "pr-await-merge.sh: GITHUB_REPOSITORY is not set (owner/repo)." >&2; exit 2; }

# 입구: 알림 글에 쓸 두 가지 이름을 읽는다. 읽지 못하면 기다리지 않는다 — 없는 PR 을 30분 기다리지 않게.
refs="$(gh pr view "$NUMBER" --json headRefName,baseRefName 2>/dev/null)" || refs=""
HEAD_REF="$(printf '%s' "$refs" | jq -r '.headRefName // empty' 2>/dev/null)"
BASE_REF="$(printf '%s' "$refs" | jq -r '.baseRefName // empty' 2>/dev/null)"
if [[ -z "$HEAD_REF" || -z "$BASE_REF" ]]; then
  echo "::error::Could not read pull request #${NUMBER}."
  exit 1
fi

ALREADY=0   # 1 = 기다리는 동안(또는 그 전에) 다른 쪽이 이미 합쳐 놓았다 — 합치기 명령을 부르지 않는다
pr_await_mergeable "$NUMBER" "$HEAD_REF" "$BASE_REF" || exit 1

if [[ $MERGE -eq 0 && $ALREADY -eq 0 ]]; then
  echo "#${NUMBER} (${HEAD_REF} → ${BASE_REF}) is mergeable — not merging (--no-merge)."
  exit 0
fi
[[ $ALREADY -eq 1 ]] || pr_merge_patient "$NUMBER" || exit 1
echo "Merged #${NUMBER} (${HEAD_REF} → ${BASE_REF})."
