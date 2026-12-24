#!/usr/bin/env bash
# mac-wrapper.sh — 래퍼 저장소의 맥 검사를 이 맥에서 돌리고, 통과한 그 커밋일 때만 합친다. 함수만 담는다.
# 부르는 법: bash tools/mac-gap.sh wrapper <소유자/저장소> <PR 번호> [--no-merge]
#
# 왜: 래퍼의 맥 검사도 GitHub 이 자리를 안 주면 몇십 분씩 기다린다. 자리를 못 받은 검사는 이 맥이 같은 커밋으로 돌린다.
# 무엇을: 그 커밋의 워크플로 파일에서 맥 작업의 단계를 적힌 그대로 뽑는다(mac-steps.py). 검사 하나가 묶음 하나이고, 묶음마다
#   깨끗한 복사본 · 빈 홈 폴더 · 새 환경에서 단계 차례대로 돈다. 한 번에 4묶음까지, 함께 돌다 실패한 것만 혼자 한 번 더.
# 언제: 맥이 아닌 검사가 다 통과했고, 그 맥 검사가 첫 시도에서 자리를 못 받았을 때만. GitHub 이 맡고 있는 검사는 기다린다.
# 합치는 때: 워크플로 파일의 맥 검사가 모두 통과했고(GitHub 이든 이 맥이든), PR 의 커밋이 그대로이고, 기준 가지가 앞서 가지 않았을 때.
# 이 맥에는 아무것도 깔지 않고, 돌리는 복사본에서는 아무 데로도 푸시하지 못한다. 다른 저장소에서 온 PR 은 돌리지 않는다.
# 끝 코드: 0 합쳤다(이미 합쳐진 것도) · 1 실패했거나 커밋이 바뀌었다 — 합치지 않는다 · 3 이 맥에서 돌릴 수 없다 — GitHub 을 기다려야 한다
#   --no-merge  모든 맥 검사를 이 맥에서 돌리기만 한다. 합치지 않고 GitHub 에 아무것도 남기지 않는다 (시간을 재거나 미리 볼 때)
MG_SIDE_MAX=2700     # 함께 도는 묶음들이 이만큼 지나도 안 끝나면 멈춘 것으로 본다(초)

# @deterministic mg_places
# 역할: 워크플로 파일의 묶음마다 지금 자리를 맞춘다
# 종류: 고르기/release
# 예: 묶음 [{"job":"a"},{"job":"b"}] + 검사 "a<TAB>here" → "1 here" · "2 wait"
#   검사 목록에 아직 없는 묶음은 wait. 이름이 같은 검사가 여럿이면 가장 나쁜 자리. 파일에 없는 맥 검사는 번호 0 으로 낸다
mg_places() { # <묶음 파일> — 표준 입력: mg_seats 의 줄
  jq -r --arg seats "$(cat)" '
    ["theirs", "here", "wait", "real"] as $rank
    | ($seats | split("\n") | map(split("\t") | select(length == 2)) | group_by(.[0])
       | map({key: .[0][0], value: (max_by(.[1] as $w | $rank | index($w)) | .[1])}) | from_entries) as $seat
    | map(.job) as $jobs
    | ($jobs | to_entries[] | "\(.key + 1) \($seat[.value] // "wait")"),
      ($seat | to_entries[] | select(.key as $k | $jobs | index($k) | not) | "0 \(.value)")' "$1"
}

# @effect mg_fetch
# 이유: 저장소를 한 번 받고 PR 의 커밋을 mac-gap 가지로 둔다 → 0 · 1 못 받았거나 그 사이 커밋이 바뀌었다
mg_fetch() { # <저장소> <PR> <커밋> <폴더>
  local src="$4/repo.git"
  [[ -d "$src" ]] || gh repo clone "$1" "$src" -- --bare --quiet || return 1
  git -C "$src" fetch -q origin "+refs/pull/$2/head:refs/heads/mac-gap" || return 1
  [[ "$(git -C "$src" rev-parse refs/heads/mac-gap)" == "$3" ]]
}

# @effect mg_units
# 이유: 맥 검사를 만든 실행마다 그 커밋의 워크플로 파일을 읽어, 묶음 목록을 units.json 으로 둔다 → 0 · 1 아직 못 읽음 · 3 모르는 모양
mg_units() { # <저장소> <커밋> <폴더> — 표준 입력: PR 의 검사 목록(JSON)
  local run path paths=""
  for run in $(mg_rollup macrows | sed -n 's|.*/actions/runs/\([0-9]*\)/.*|\1|p' | sort -u); do
    path="$(gh api "repos/$1/actions/runs/$run" 2>/dev/null | jq -r '.path // "" | split("@")[0]')"
    [[ "$path" == .github/workflows/* ]] || return 1
    paths="${paths}${path}"$'\n'
  done
  [[ -n "$paths" ]] || return 1
  : > "$3/units.part"
  for path in $(sort -u <<<"$paths"); do
    git -C "$3/repo.git" show "$2:$path" > "$3/workflow.yml" 2>/dev/null || return 1
    python3 "$MG_DIR/mac-steps.py" "$3/workflow.yml" >> "$3/units.part" || return 3
  done
  jq -s 'add // []' "$3/units.part" > "$3/units.json"
}

# @effect mg_brew
# 이유: brew 자리에 놓을 대신 명령을 만든다 — 읽는 명령만 진짜 brew 로 넘기고, 깔거나 바꾸는 명령은 거절하고 표시를 남긴다
mg_brew() { # <폴더>
  mkdir -p "$1/bin"
  cat > "$1/bin/brew" <<EOF
#!/bin/bash
case "\${1:-}" in
  list|--prefix|--version) exec "$(command -v brew)" "\$@" ;;
esac
echo "brew \$* 은 하지 않는다 — 이 맥에 없는 도구가 있다" >&2; : > "$1/no-tool"; exit 1
EOF
  chmod +x "$1/bin/brew"
}

# @effect mg_unit
# 이유: 묶음 하나를 깨끗한 복사본과 새 환경에서 단계 차례대로 돌린다. 끝 코드(0 통과 · 1 실패)와 걸린 초를 파일에 남긴다
mg_unit() { # <저장소> <폴더> <번호>
  local dir="$2" n="$3" home="$2/u$3" unit depth opts=(-e) prefix extra="" line i=0 count rc=0
  [[ -n "$dir" && "$n" =~ ^[1-9][0-9]*$ ]] || return 0
  rm -rf "$home"; mkdir -p "$home/home" "$home/tmp"; : > "$home/path"
  unit="$(jq -c --argjson i "$((n - 1))" '.[$i]' "$dir/units.json")"
  depth="$(jq -r .depth <<<"$unit")"; count="$(jq '.steps | length' <<<"$unit")"; prefix="$(brew --prefix)"
  [[ "$(jq -r .shell <<<"$unit")" != bash ]] || opts=(--noprofile --norc -eo pipefail)
  if [[ "$depth" == 0 ]]; then git clone -q --branch mac-gap "file://$dir/repo.git" "$home/repo" || rc=1
  else git clone -q --depth "$depth" --branch mac-gap "file://$dir/repo.git" "$home/repo" || rc=1; fi
  git -C "$home/repo" checkout -q --detach || rc=1
  git -C "$home/repo" remote set-url origin "https://github.com/$1.git"; git -C "$home/repo" remote set-url --push origin "no-push://mac-gap"
  [[ "$count" -gt 0 ]] || rc=1
  while [[ $rc -eq 0 && $i -lt $count ]]; do
    echo "── $(jq -r --argjson i $i '.steps[$i].name' <<<"$unit")"
    jq -r --argjson i $i '.steps[$i].run' <<<"$unit" > "$home/step.sh"
    ( cd "$home/repo" && env -i HOME="$home/home" TMPDIR="$home/tmp" USER=runner LOGNAME=runner SHELL=/bin/bash TERM=dumb LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 \
        COPYFILE_DISABLE=1 HOMEBREW_NO_AUTO_UPDATE=1 GITHUB_PATH="$home/path" PATH="$dir/bin:${extra}$prefix/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
        bash "${opts[@]}" "$home/step.sh" < /dev/null ) || rc=1
    # 단계가 GITHUB_PATH 에 적은 자리는 다음 단계부터 앞에 온다 (GitHub 과 같다)
    extra=""; while IFS= read -r line; do [[ -z "$line" ]] || extra="$line:$extra"; done < "$home/path"
    i=$((i + 1))
  done
  echo "$rc $SECONDS" > "$dir/unit-$n.end"
}

# @effect mg_side
# 이유: 묶음들을 뒤에서(제 프로세스 묶음으로) 한 번에 MG_JOBS 개까지 돌리고 끝날 때까지 기다린다. 너무 오래 걸리면 끝낸다
mg_side() { # <저장소> <폴더> <번호..>
  local repo="$1" dir="$2" n waited=0; shift 2
  for n in "$@"; do rm -f "$dir/unit-$n.end"; echo "$n"; done > "$dir/todo"
  set -m
  xargs -P "$MG_JOBS" -n 1 bash -c 'bash "$1" unit "$2" "$3" "$4" > "$3/unit-$4.log" 2>&1' - "$MG_DIR/mac-gap.sh" "$repo" "$dir" < "$dir/todo" &
  MG_CHILD=$!
  set +m
  while kill -0 "$MG_CHILD" 2>/dev/null; do
    sleep 5; waited=$((waited + 5))
    [[ $waited -lt $MG_SIDE_MAX ]] || { echo "::error::$((MG_SIDE_MAX / 60))분이 지나도 안 끝난 맥 검사가 있어 끝낸다"; kill -TERM -- "-$MG_CHILD" 2>/dev/null; break; }
  done
  wait "$MG_CHILD" 2>/dev/null; MG_CHILD=""
}

# @effect mg_bundles
# 이유: 묶음들을 함께 돌리고, 함께 돌다 실패한 것만 혼자 한 번 더 돌린다 → 0 모두 통과 · 1 실패 · 3 이 맥에 없는 도구가 있다.
#       통과한 묶음의 번호는 passed 파일에 남긴다
mg_bundles() { # <저장소> <폴더> <번호..>
  local repo="$1" dir="$2" n rc=0 name end took; shift 2
  rm -f "$dir/no-tool"; : > "$dir/passed"
  mg_side "$repo" "$dir" "$@"
  [[ ! -f "$dir/no-tool" ]] || { echo "이 맥에 없는 도구가 있어 맥 검사를 돌릴 수 없다 — GitHub 을 기다려야 한다"; return 3; }
  for n in "$@"; do
    name="$(jq -r --argjson i "$((n - 1))" '.[$i].job' "$dir/units.json")"
    read -r end took 2>/dev/null < "$dir/unit-$n.end" || end=1
    if [[ "$end" == 0 ]]; then echo "맥 검사 '${name}' 이 이 맥에서 통과 (${took}초)"; echo "$n" >> "$dir/passed"; continue; fi
    if [[ $# -gt 1 ]]; then
      mv "$dir/unit-$n.log" "$dir/unit-$n.first.log"
      echo "맥 검사 '${name}' 이 함께 돌다 실패함 — 혼자 한 번 더 돌린다 (첫 로그 $dir/unit-$n.first.log)"
      mg_side "$repo" "$dir" "$n"; read -r end took 2>/dev/null < "$dir/unit-$n.end" || end=1
      if [[ "$end" == 0 ]]; then echo "맥 검사 '${name}' 이 혼자 돌려 통과 (${took}초)"; echo "$n" >> "$dir/passed"; continue; fi
    fi
    echo "::error::맥 검사 '${name}' 이 이 맥에서 실패함 · $dir/unit-$n.log"; tail -n 25 "$dir/unit-$n.log"; rc=1
  done
  return $rc
}

# @effect mg_ahead
# 이유: 기준 가지가 이 커밋보다 앞서 갔는지 GitHub 에서 읽는다 → 0 앞서 갔거나 못 읽음(합치지 않는다) · 1 그대로
#   그대로면 합친 모습이 이 커밋의 내용과 같다 — 이 맥에서 통과한 것이 곧 합친 것의 결과다
mg_ahead() { # <저장소> <기준 가지> <커밋>
  local n
  n="$(gh api "repos/$1/compare/$2...$3" 2>/dev/null | jq -r '.behind_by // "-"')"
  [[ "$n" == 0 ]] && return 1
  echo "::error::기준 가지 $2 가 이 커밋보다 ${n}개 앞서 있다 — 이 맥의 결과로는 합칠 수 없다. 가지를 다시 맞춰 올려야 한다"
}

# @effect mg_escort
# 이유: 래퍼 PR 을 지켜본다 — 자리를 못 받은 맥 검사를 이 맥에서 돌리고, 모두 통과하면 그 커밋으로 합친다
mg_escort() { # <저장소> <PR> <폴더>
  local repo="$1" pr="$2" dir="$3" json state head base sha="" real places todo n passed="" got name total=0 rc why said=""
  while [[ $total -lt 10800 ]]; do
    why="검사가 끝나기를 기다린다"
    json="$(gh pr view "$pr" -R "$repo" --json headRefOid,baseRefName,statusCheckRollup,mergeStateStatus,state 2>/dev/null)"
    if [[ -n "$json" ]]; then
      IFS=$'\t' read -r state head base < <(jq -r '[.state, .headRefOid, .baseRefName] | @tsv' <<<"$json")
      [[ "$state" != MERGED ]] || { echo "#${pr} 는 이미 합쳐졌다"; return 0; }
      [[ "$state" == OPEN ]] || { echo "::error::#${pr} 가 ${state:-모르는} 상태다 — 합치지 않는다"; return 1; }
      [[ -n "$sha" ]] || { sha="$head"; passed="$(mg_recorded "$repo" "$sha")"; }
      [[ "$head" == "$sha" ]] || { echo "::error::도는 동안 #${pr} 의 커밋이 바뀌었다 (${sha:0:7} → ${head:0:7}) — 합치지 않는다"; return 1; }
      real="$(mg_rollup real <<<"$json")"
      [[ -z "$real" ]] || { echo "::error::실패한 검사가 있어 합치지 않는다: $real"; return 1; }
      if [[ "$(mg_rollup others <<<"$json")" -eq 0 && -n "$(mg_rollup macrows <<<"$json")" ]]; then
        if [[ ! -f "$dir/units.json" ]]; then
          mg_fetch "$repo" "$pr" "$sha" "$dir" && mg_units "$repo" "$sha" "$dir" <<<"$json"; rc=$?
          [[ $rc -ne 3 ]] || { echo "맥 검사의 워크플로 파일이 모르는 모양이다 — 이 맥에서 돌리지 않고 GitHub 을 기다려야 한다"; return 3; }
        fi
        if [[ -f "$dir/units.json" ]]; then
          places="$(mg_seats "$repo" "$dir/never.txt" <<<"$json" | mg_places "$dir/units.json")"
          grep -q ' real$' <<<"$places" && { echo "::error::취소된 맥 검사가 자리를 못 받은 것이 아니다 — 합치지 않는다"; return 1; }
          todo="$(mg_todo "$(sed -n 's/^\([1-9][0-9]*\) here$/\1/p' <<<"$places" | tr '\n' ' ')" "$passed")"
          if [[ -n "$todo" ]]; then
            mg_ahead "$repo" "$base" "$sha" && return 1
            echo "자리를 못 받은 맥 검사 $(wc -w <<<"$todo" | tr -d ' ')개를 같은 커밋(${sha:0:7})으로 이 맥에서 돌린다 (한 번에 ${MG_JOBS}개까지)"
            # shellcheck disable=SC2086
            mg_bundles "$repo" "$dir" $todo; rc=$?; [[ $rc -ne 3 ]] || return 3
            got="$(tr '\n' ' ' < "$dir/passed")"
            if [[ -n "$got" ]]; then
              # 하나가 실패했어도 통과한 것은 남긴다 — 다시 켰을 때 통과한 묶음을 또 돌리지 않는다
              # shellcheck disable=SC2086
              passed="$(printf '%s\n' $passed $got | sort -nu | tr '\n' ' ')"; passed="${passed% }"
              # shellcheck disable=SC2086
              gh api "repos/$repo/statuses/$sha" -f state=success -f context="$MG_CONTEXT" -f description="$(mg_record $passed) · 자리를 못 받은 맥 검사를 이 맥에서 돌려 통과" >/dev/null 2>&1 \
                || echo "알림: 통과 기록($MG_CONTEXT)을 커밋에 남기지 못했다 — 합치는 데는 쓰이지 않는다"
            fi
            for n in $(mg_todo "$todo" "$passed"); do
              name="$(jq -r --argjson i "$((n - 1))" '.[$i].job' "$dir/units.json")"
              [[ "$(mg_where "$pr" "$repo" "$name" "$dir/never.txt")" == theirs ]] || return 1
              echo "맥 검사 '${name}' 은 이 맥에서 실패했지만 그 사이 GitHub 이 돌려 통과시켰다 — GitHub 결과를 쓴다"
            done
            continue # 도는 동안 검사 목록과 커밋이 바뀌었을 수 있다 — 다시 읽고 판단한다
          fi
          n="$(mg_todo "$(sed -n -e 's/^\([0-9]*\) wait$/\1/p' -e 's/^0 here$/0/p' <<<"$places" | tr '\n' ' ')" "$passed")"
          state="$(jq -r .mergeStateStatus <<<"$json")"
          [[ "$state" != DIRTY && "$state" != DRAFT ]] || { echo "::error::#${pr} 가 ${state} 상태라 합칠 수 없다"; return 1; }
          if [[ -n "$n" ]]; then why="GitHub 이 맡고 있는 맥 검사 $(wc -w <<<"$n" | tr -d ' ')개를 기다린다"
          elif [[ "$state" == UNKNOWN || "$state" == BLOCKED ]]; then why="검사는 다 통과했다 — GitHub 이 합칠 수 있다고 할 때까지 기다린다 (${state})"
          else
            [[ -z "$passed" ]] || { mg_ahead "$repo" "$base" "$sha" && return 1; }
            mg_merge_at "$pr" "$repo" "$sha"; return $?
          fi
        fi
      fi
    fi
    [[ "$why" == "$said" ]] || { echo "$why"; said="$why"; }
    sleep 30; total=$((total + 30))
  done
  echo "::error::3시간 안에 합칠 수 있게 되지 않음"; return 1
}

# @effect mg_try
# 이유: PR 의 모든 맥 검사를 이 맥에서 돌리기만 한다 — 합치지 않고, 기록도 남기지 않는다 → mg_bundles 의 끝 코드
mg_try() { # <저장소> <PR> <폴더>
  local json sha rc
  json="$(gh pr view "$2" -R "$1" --json headRefOid,statusCheckRollup 2>/dev/null)"; sha="$(jq -r '.headRefOid // ""' <<<"$json")"
  [[ -n "$sha" ]] && mg_fetch "$1" "$2" "$sha" "$3" || { echo "::error::PR 의 커밋을 받지 못했다"; return 1; }
  mg_units "$1" "$sha" "$3" <<<"$json"; rc=$?; [[ $rc -eq 0 ]] || return $rc
  echo "맥 검사 $(jq length "$3/units.json")개를 이 맥에서 돌린다 (${sha:0:7} · 한 번에 ${MG_JOBS}개까지 · 합치지 않는다)"
  # shellcheck disable=SC2046
  mg_bundles "$1" "$3" $(jq -r 'to_entries[] | .key + 1' "$3/units.json")
}

# @effect mg_wrapper
# 이유: 인자와 도구를 확인하고, 래퍼 PR 하나를 끝까지 맡는다. 끝나면 받은 저장소와 복사본을 지우고 로그만 남긴다
mg_wrapper() { # <소유자/저장소> <PR 번호> [--no-merge]
  local repo="$1" pr="$2" dir need rc=0
  [[ "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ && "$pr" =~ ^[0-9]+$ ]] || { echo "소유자/저장소 와 PR 번호가 필요하다"; return 2; }
  for need in gh jq git python3 brew; do command -v "$need" >/dev/null 2>&1 || { echo "이 맥에 ${need} 가 없다 — GitHub 을 기다려야 한다"; return 3; }; done
  [[ "$(gh pr view "$pr" -R "$repo" --json isCrossRepository 2>/dev/null | jq -r .isCrossRepository)" == false ]] \
    || { echo "::error::#${pr} 가 ${repo} 안의 가지에서 온 PR 인지 확인하지 못했다 — 이 맥에서 돌리지 않는다"; return 1; }
  dir="${MAC_GAP_DIR:-$(mktemp -d "${TMPDIR:-/tmp}/mac-gap.XXXXXX")}"; mkdir -p "$dir"; dir="$(cd "$dir" && pwd)"
  rm -rf "$dir/repo.git" "$dir/units.json"; mg_brew "$dir"
  trap mg_drop INT TERM HUP
  if [[ "${3:-}" == --no-merge ]]; then mg_try "$repo" "$pr" "$dir"; else mg_escort "$repo" "$pr" "$dir"; fi; rc=$?
  trap - INT TERM HUP
  rm -rf "$dir/repo.git" "$dir"/u[0-9]*
  return "$rc"
}
