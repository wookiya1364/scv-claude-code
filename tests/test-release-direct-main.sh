#!/usr/bin/env bash
# test-release-direct-main.sh — 작업 가지는 main 으로 바로 들어오고, 릴리스는 버튼으로만 나간다
# (계획 20261202-wookiya1364-release-direct-to-main — T1–T8 과 T11 의 본체 몫).
#
# 판단은 순수 단계를 직접 불러 보고, 자동 실행 글은 글로 읽는다. 본체 사본만 있는 자리(래퍼가 싣는
# core/ 폴더)에는 저장소 파일(.github · README · tools · tests)이 없다 — 그 부분은 건너뛰고 그렇게 적는다.
#
# Run: bash core/tests/test-release-direct-main.sh
set -uo pipefail

CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(cd "$CORE/.." && pwd)"
FLOW="$CORE/scripts/check-branch-flow.sh"
PROV="$CORE/scripts/check-provenance.sh"
VEND="$CORE/scripts/check-vendor-provenance.sh"
PLAN="$CORE/scripts/release-tag-plan.sh"
WRAP="$CORE/scripts/wrapper-release.sh"
WAIT="$CORE/scripts/pr-await-merge.sh"
WF="$ROOT/.github/workflows"

PASS=0; FAIL=0
ok()   { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✖ FAIL: $1"; FAIL=$((FAIL + 1)); }
eq()   { if [[ "$2" == "$3" ]]; then ok "$1"; else fail "$1 — 나온 것 [$2] · 기대 [$3]"; fi; }
got()  { local o rc; o="$("$@" 2>/dev/null)"; rc=$?; printf '%s [%s]' "$o" "$rc"; }   # 출력과 끝 코드를 한 줄로

TMP="$(mktemp -d "${TMPDIR:-/tmp}/scv-release-direct.XXXXXX")"; trap 'rm -rf "$TMP"' EXIT

# 저장소 전체가 있는 자리인가(본체 사본만 있으면 0)
REPO=0
[[ -d "$WF" && -f "$ROOT/README.md" && -f "$ROOT/tools/check-readme.sh" && -f "$ROOT/tests/test-actions.sh" ]] && REPO=1

# 가지 이름으로 쓰인 두 낱말을 센다(낱말 단위 — 다른 낱말의 일부는 세지 않는다)
OLD_WORDS='develop|stage'
count_old() { cat "$@" 2>/dev/null | grep -owE "$OLD_WORDS" | grep -c . ; }

# ---------------------------------------------------------------- T1 · T2 가지 규칙
echo "T1. 작업 가지는 main 으로 바로 들어온다"
flow() { TARGET_BRANCH="$1" SOURCE_BRANCH="$2" sh "$FLOW" 2>&1; }
n=0
for src in feat/x fix/x docs/x chore/x refactor/x test/x; do
  flow main "$src" >/dev/null && n=$((n + 1))
done
eq "여섯 작업 가지 → main 허용" "$n" 6
out="$(flow main tmp/x)"; rc=$?
eq "tmp/x → main 거절(끝 코드 1)" "$rc" 1
eq "거절할 때 허용 목록 한 줄" "$(grep -cF 'feat/*, fix/*, docs/*, chore/*, refactor/*, test/*' <<< "$out")" 1
out="$(TARGET_BRANCH= SOURCE_BRANCH= sh "$FLOW" 2>&1)"; eq "가지 이름이 없으면 끝 코드 2" "$?" 2

echo "T2. 옛 두 가지는 더 이상 보호 대상이 아니다"
for old in ${OLD_WORDS//|/ }; do
  out="$(flow "$old" tmp/x)"; rc=$?
  eq "tmp/x → $old 는 건너뜀(끝 코드 0)" "$rc" 0
  eq "'보호 대상이 아님'이라고 말한다($old)" "$(grep -c '보호 대상' <<< "$out")" 1
done
out="$(flow main "${OLD_WORDS##*|}")"; eq "옛 승격 가지 → main 은 거절" "$?" 1
eq "가지 규칙 글에 두 낱말 0번" "$(count_old "$FLOW")" 0

# ---------------------------------------------------------------- T3 계획 검사 · 벤더 검사
echo "T3. main 으로 가는 기능 PR 은 계획 검사를 받는다"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e
mkrepo() {  # <이름> <파일>... — 기준 커밋 하나 + 그 파일들을 더한 커밋 하나. 기준 커밋은 <폴더>.base 에 적는다
  local d="$TMP/$1" f; shift
  mkdir -p "$d"
  ( cd "$d" || exit 1
    git init -q .
    git config user.email t@e; git config user.name t; git config core.excludesFile /dev/null
    echo seed > seed.txt
    git add -A -f && git commit -qm base
    git rev-parse HEAD > "$d.base"
    for f in "$@"; do
      mkdir -p "$(dirname "$f")"
      case "$f" in
        *PLAN.md) printf -- '---\ntitle: A thing\nslug: a-thing\nauthor: t\ncreated_at: 2026-08-13\nstatus: done\ntags: [test]\n---\n\nbody\n' > "$f" ;;
        *)        echo x > "$f" ;;
      esac
    done
    git add -A -f && git commit -qm change
  ) >/dev/null 2>&1
}
gate() {  # <검사> <저장소 이름> <대상> <출발> <제목> → 끝 코드
  ( cd "$TMP/$2" && BASE_SHA="$(cat "$TMP/$2.base")" BASE_REF="$3" HEAD_REF="$4" PR_TITLE="$5" bash "$1" >/dev/null 2>&1 ); echo $?
}
mkrepo code src/app.ts
mkrepo planned src/app.ts scv/archive/20260813-a-thing/PLAN.md
mkrepo vendored vendor/scv-core/core.lock.json
eq "계획 없는 코드 PR(feat/x → main)은 거절"        "$(gate "$PROV" code main feat/x 'feat: add a thing')" 1
eq "봇의 싣기 가지(chore/core-v1.2.3 → main)는 통과" "$(gate "$PROV" code main chore/core-v1.2.3 'chore(core): sync')" 0
eq "제목에 [no-plan: 이유] 가 있으면 통과"            "$(gate "$PROV" code main fix/x 'fix: 오타 [no-plan: 주석의 오타 하나]')" 0
eq "이유 없는 [no-plan] 은 거절"                      "$(gate "$PROV" code main fix/x 'fix: 오타 [no-plan]')" 1
eq "보관된 계획을 실은 코드 PR 은 통과"               "$(gate "$PROV" planned main feat/x 'feat: add a thing')" 0
eq "출발 가지가 무엇이든 main 대상이라고 봐주지 않는다" "$(gate "$PROV" code main "${OLD_WORDS##*|}" 'chore: promote')" 1
eq "손으로 실은 본체 사본(feat/x → main)은 거절"       "$(gate "$VEND" vendored main feat/x 'feat: bump')" 1
eq "봇의 싣기 가지는 벤더 검사를 통과"                "$(gate "$VEND" vendored main chore/core-v1.2.3 'chore(core): sync')" 0
eq "제목에 [manual-vendor: 이유] 가 있으면 통과"      "$(gate "$VEND" vendored main fix/x 'fix: x [manual-vendor: 봇이 풀 수 없는 계약 변경]')" 0
eq "본체 사본을 건드리지 않은 PR 은 벤더 검사 통과"   "$(gate "$VEND" code main feat/x 'feat: add a thing')" 0

# ---------------------------------------------------------------- T5 버튼의 판단
echo "T5. 버튼은 새 번호만 낸다"
if [[ -f "$PLAN" ]]; then
  # shellcheck source=../scripts/release-tag-plan.sh
  source "$PLAN"
  set +e
  tags=$'v1.2.1\nv1.2.2\nv1.2.3-rc.1\nv11.2.3'
  eq "태그가 없는 번호 → 낼 태그"       "$(got release_tag_plan 1.2.3 "$tags")" "tag v1.2.3 [0]"
  eq "줄바꿈이 붙은 번호도 읽는다"       "$(got release_tag_plan $'1.2.3\n' "$tags")" "tag v1.2.3 [0]"
  eq "태그가 하나도 없어도 낸다"         "$(got release_tag_plan 1.2.3 '')" "tag v1.2.3 [0]"
  eq "이미 나간 번호 → 거절"             "$(got release_tag_plan 1.2.3 "$tags"$'\nv1.2.3')" "refuse already-released v1.2.3 [1]"
  n=0
  for bad in '' ' ' abc 1.2 v1.2.3 1.2.3.4 '1.2.3 4' 1.2.x; do
    [[ "$(got release_tag_plan "$bad" "$tags")" == "refuse version-unreadable [1]" ]] && n=$((n + 1))
  done
  eq "비었거나 형식이 틀린 번호 8가지 → 거절" "$n" 8
  a="$(release_tag_plan 1.2.3 "$tags"; release_tag_plan 1.2.3 "$tags"$'\nv1.2.3'; release_tag_plan '' "$tags")"
  b="$(release_tag_plan 1.2.3 "$tags"; release_tag_plan 1.2.3 "$tags"$'\nv1.2.3'; release_tag_plan '' "$tags")"
  eq "같은 입력에 같은 출력(두 번)" "$a" "$b"
  # 입구(읽기): 판 번호 파일과 태그 목록 파일을 읽어 같은 판단을 낸다
  echo 1.2.3 > "$TMP/VERSION"; printf '%s\n' "$tags" > "$TMP/tags"; printf '%s\nv1.2.3\n' "$tags" > "$TMP/tags-has"
  eq "명령: 새 번호"       "$(got bash "$PLAN" --version-file "$TMP/VERSION" --tags-file "$TMP/tags")" "tag v1.2.3 [0]"
  eq "명령: 이미 나간 번호" "$(got bash "$PLAN" --version-file "$TMP/VERSION" --tags-file "$TMP/tags-has")" "refuse already-released v1.2.3 [1]"
  eq "명령: 번호 파일 없음" "$(got bash "$PLAN" --version-file "$TMP/none" --tags-file "$TMP/tags")" "refuse version-unreadable [1]"
  bash "$PLAN" --version-file "$TMP/VERSION" --tags-file "$TMP/none" >/dev/null 2>&1
  eq "명령: 태그 목록을 못 읽으면 판단하지 않는다(끝 코드 2)" "$?" 2
else
  fail "버튼의 판단 스크립트가 없다: scripts/release-tag-plan.sh"
fi

# ---------------------------------------------------------------- T11(본체 몫) 래퍼의 판 번호와 릴리스 글
echo "T11. 래퍼의 판 번호와 릴리스 글이 스스로 정해진다"
if [[ -f "$WRAP" ]]; then
  # shellcheck source=../scripts/wrapper-release.sh
  source "$WRAP"
  set +e
  eq "덧붙임 없음 → 본체 번호 그대로"     "$(got wrapper_version_of 1.2.3 '' '')" "1.2.3 [0]"
  eq "덧붙임 host · 태그 없음 → .1"       "$(got wrapper_version_of 1.2.3 host '')" "1.2.3-host.1 [0]"
  eq "덧붙임 host · .1 이 있음 → .2"      "$(got wrapper_version_of 1.2.3 host $'v1.2.2-host.4\nv1.2.3-host.1\nv1.2.3')" "1.2.3-host.2 [0]"
  eq "가장 높은 번호 + 1(10 > 9)"         "$(got wrapper_version_of 1.2.3 host $'v1.2.3-host.9\nv1.2.3-host.10\nv1.2.3-host.2')" "1.2.3-host.11 [0]"
  eq "다른 덧붙임 · 숫자가 아닌 꼬리는 세지 않는다" "$(got wrapper_version_of 1.2.3 host $'v1.2.3-other.7\nv1.2.3-host.x\nv1.2.3-host.3-rc')" "1.2.3-host.1 [0]"
  n=0
  for bad in '' abc 1.2 v1.2.3 1.2.3-host.1; do
    [[ "$(got wrapper_version_of "$bad" host '')" == " [1]" ]] && n=$((n + 1))
  done
  eq "읽을 수 없는 본체 번호 5가지 → 아무것도 내지 않고 실패" "$n" 5
  want=$'# 1.2.3-host.1\n\nCore 1.2.3 을 싣습니다.'
  body=$'## 바뀐 것\n\n- 하나\n- 둘'
  eq "본체 글이 비면 제목과 한 문장만"   "$(wrapper_notes_of 1.2.3 1.2.3-host.1 <<< '')" "$want"
  eq "공백뿐인 본체 글도 빈 글로 본다"   "$(wrapper_notes_of 1.2.3 1.2.3-host.1 <<< $' \n\t\n')" "$want"
  eq "본체 글이 있으면 빈 줄 뒤에 그대로" "$(wrapper_notes_of 1.2.3 1.2.3-host.1 <<< "$body")" "$want"$'\n\n'"$body"
  eq "첫 줄은 래퍼 번호"                 "$(wrapper_notes_of 1.2.3 1.2.3 <<< "$body" | head -n 1)" "# 1.2.3"
  eq "같은 입력에 같은 출력(두 번)"       "$(wrapper_notes_of 1.2.3 1.2.3-host.1 <<< "$body")" "$(wrapper_notes_of 1.2.3 1.2.3-host.1 <<< "$body")"
  printf '%s\n' v1.2.3-host.1 > "$TMP/wtags"; printf '%s\n' "$body" > "$TMP/core-notes.md"
  eq "명령: version"            "$(got bash "$WRAP" version 1.2.3 host --tags-file "$TMP/wtags")" "1.2.3-host.2 [0]"
  eq "명령: version(덧붙임 없음)" "$(got bash "$WRAP" version 1.2.3)" "1.2.3 [0]"
  eq "명령: notes(파일)"         "$(bash "$WRAP" notes 1.2.3 1.2.3-host.2 --notes-file "$TMP/core-notes.md")" $'# 1.2.3-host.2\n\nCore 1.2.3 을 싣습니다.\n\n'"$body"
  eq "명령: notes(표준 입력)"    "$(bash "$WRAP" notes 1.2.3 1.2.3-host.2 < /dev/null)" $'# 1.2.3-host.2\n\nCore 1.2.3 을 싣습니다.'
else
  fail "래퍼 릴리스 스크립트가 없다: scripts/wrapper-release.sh"
fi

# ---------------------------------------------------------------- 기다렸다 합치기(래퍼가 싣기 PR 에 쓴다)
echo "T12 준비. 검사를 기다렸다 합치는 구간이 스크립트로 남아 있다"
if [[ -f "$WAIT" ]]; then
  eq "구간의 두 표식이 한 번씩 있다" "$(grep -c '# >>> await-mergeable' "$WAIT") $(grep -c '# <<< await-mergeable' "$WAIT")" "1 1"
  bash "$WAIT" >/dev/null 2>&1; eq "PR 번호가 없으면 끝 코드 2" "$?" 2
else
  fail "기다렸다 합치는 스크립트가 없다: scripts/pr-await-merge.sh"
fi

# ---------------------------------------------------------------- T7 채널 기능이 없다
echo "T7. 채널 기능이 없다(본체)"
# 명령 정의와 규약은 본체 사본에만 있다 — 시험과 스크립트만 제 뿌리로 옮겨 쓰는 래퍼에서는 건너뛴다
if [[ -f "$CORE/actions.json" ]]; then
  eq "명령 정의에 channel 0개" "$(grep -cE '"id":[[:space:]]*"channel"|protocols/channel\.md' "$CORE/actions.json")" 0
else
  echo "  - (건너뜀) 명령 정의가 없는 자리 — 본체 사본에서 본다"
fi
eq "도움말에 action:channel 0줄" "$(grep -c 'action:channel' "$CORE/scripts/help.sh")" 0
if [[ -f "$CORE/contracts/guard.md" ]]; then
  eq "규약(guard)에 channel 줄 0개" "$(grep -cE '^channel$|\| channel \||`channel`' "$CORE/contracts/guard.md")" 0
else
  echo "  - (건너뜀) 규약 글이 없는 자리 — 본체 사본에서 본다"
fi
gone=0
for f in "$CORE/scripts/lib/channel.sh" "$CORE/protocols/channel.md" "$CORE/tests/test-channel.sh"; do [[ -e "$f" ]] || gone=$((gone + 1)); done
if [[ $REPO -eq 1 ]]; then
  [[ -e "$WF/channel-dispatch.yml" ]] || gone=$((gone + 1))
  eq "채널 파일 넷이 없다(순수부 · 규약 · 시험 · 알림 실행)" "$gone" 4
  eq "README 세 언어에 채널 명령 · 채널 가지 0줄" \
    "$(cat "$ROOT/README.md" "$ROOT/README.ko.md" "$ROOT/README.ja.md" | grep -cE 'action:channel|channel/(dev|stage)|`channel`')" 0
  bash "$ROOT/tools/check-readme.sh" --profile core "$ROOT" >/dev/null 2>&1; eq "README 검사 통과" "$?" 0
  bash "$ROOT/tests/test-actions.sh" >/dev/null 2>&1; eq "명령 목록 시험 통과" "$?" 0
else
  eq "채널 파일 셋이 없다(순수부 · 규약 · 시험)" "$gone" 3
  echo "  - (건너뜀) 본체 사본만 있는 자리 — README · 알림 실행 · 명령 목록 시험은 저장소에서 본다"
fi

# ---------------------------------------------------------------- T4 · T6 · T8 자동 실행 글 (저장소에서만)
if [[ $REPO -eq 1 ]]; then
  # 맨 위 열쇠 하나의 글 — '<열쇠>:' 줄부터 다음 맨 위 열쇠 앞까지
  top_block() { awk -v k="$2" '$0 ~ "^" k ":" { on = 1; print; next } on && /^[A-Za-z]/ { exit } on { print }' "$1"; }
  # 작업 하나의 글 — '  <이름>:' 줄부터 다음 작업 줄 앞까지
  job_block() { awk -v j="$2" '$0 ~ "^  " j ":[[:space:]]*$" { on = 1; print; next } on && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { exit } on { print }' "$1"; }

  echo "T4. main 으로 가는 PR 마다 무거운 검사가 돈다"
  CI="$WF/core-ci.yml"
  cond="$(awk '/^  SCV_CI_FULL:/ { on = 1 } /^jobs:/ { on = 0 } on' "$CI")"
  eq "무거운 검사 조건에 base_ref == 'main'" "$(grep -c "github.base_ref == 'main'" <<< "$cond")" 1
  eq "조건이 출발 가지 이름을 보지 않는다" "$(grep -cE 'head_ref|startsWith' <<< "$cond")" 0
  eq "손으로 돌릴 때도 켠다" "$(grep -c "github.event_name == 'workflow_dispatch'" <<< "$cond")" 1
  eq "PR 검사 글에 두 낱말 0번" "$(count_old "$CI")" 0
  eq "PR 검사가 걸리는 대상은 main 뿐" "$(top_block "$CI" on | grep -E '^[[:space:]]+branches:' | tr -d ' ')" "branches:[main]"
  eq "가지 규칙 검사가 걸리는 대상은 main 뿐" "$(top_block "$WF/branch-flow.yml" on | grep -E '^[[:space:]]+branches:' | tr -d ' ')" "branches:[main]"
  eq "가지 규칙 검사가 세 검사를 그대로 돈다" \
    "$(grep -cE 'check-branch-flow\.sh|check-provenance\.sh|check-privacy\.sh' "$WF/branch-flow.yml")" 3

  echo "T6. 릴리스 실행은 검사 → 태그 순서다"
  REL="$WF/release.yml"
  on="$(top_block "$REL" on)"
  eq "사람이 누르는 실행으로 시작한다" "$(grep -cE '^  workflow_dispatch:' <<< "$on")" 1
  eq "push · 태그 · 시간표로는 시작하지 않는다" "$(grep -cE '^  (push|schedule|release|workflow_run|repository_dispatch):|^[[:space:]]+tags:' <<< "$on")" 0
  eq "PR 조건은 이 글을 고치는 PR 의 리허설뿐" \
    "$(grep -E '^  pull_request:' -A 4 <<< "$on" | grep -cE "branches: \[main\]|- '\.github/workflows/release\.yml'")" 2
  eq "시작 조건은 둘뿐(수동 · 리허설)" "$(grep -cE '^  [a-z_]+:' <<< "$on")" 2
  p="$(job_block "$REL" plan)"; v="$(job_block "$REL" verify)"; r="$(job_block "$REL" release)"
  eq "첫 일이 순수 단계로 태그를 정한다" "$(grep -c 'core/scripts/release-tag-plan\.sh' <<< "$p")" 1
  eq "main 이 아닌 자리에서는 돌지 않는다" "$(grep -c 'refs/heads/main' <<< "$p")" 1
  eq "검사 조각은 첫 일을 기다린다" "$(grep -cE '^    needs:[[:space:]]*(plan|\[[[:space:]]*plan[[:space:]]*\])[[:space:]]*$' <<< "$v")" 1
  eq "릴리스 일은 첫 일과 검사 조각 모두를 기다린다" "$(grep -cE '^    needs:[[:space:]]*\[[[:space:]]*plan,[[:space:]]*verify[[:space:]]*\][[:space:]]*$' <<< "$r")" 1
  eq "릴리스 일은 수동 실행 · 새 번호일 때만 돈다" \
    "$(grep -E '^    if:' <<< "$r" | grep -c "github.event_name == 'workflow_dispatch'.*needs.plan.outputs.tag != ''")" 1
  eq "태그는 릴리스 일에서만 만든다" "$(grep -c 'git tag -a' <<< "$r") $(grep -c 'git tag' <<< "$p$v")" "1 0"
  eq "릴리스 글 · 파일을 올린다" "$(grep -c 'gh release create' <<< "$r") $(grep -c 'tools/release-artifact.sh --output-dir dist' <<< "$r")" "2 1"
  line_of() { grep -n -m 1 -- "$1" <<< "$r" | cut -d: -f1; }
  a="$(line_of 'Verify DeckUI')"; b="$(line_of 'git tag -a')"; c="$(line_of 'gh release create')"; d="$(line_of 'event_type=scv-core-released')"
  if [[ -n "$a" && -n "$b" && -n "$c" && -n "$d" ]] && (( a < b && b < c && c < d )); then ok "차례: 확인 → 태그 → 릴리스 → 래퍼 알림"; else fail "차례가 어긋났다: 확인 ${a:-없음} · 태그 ${b:-없음} · 릴리스 ${c:-없음} · 알림 ${d:-없음}"; fi
  n=0
  for want in '-f event_type=scv-core-released \' '-F "client_payload[version]=$version" \' '-f "client_payload[tag]=v$version" \' \
              '-f "client_payload[asset_url]=$asset_url" \' '-f "client_payload[checksum_url]=$checksum_url"; then'; do
    grep -qF -- "$want" <<< "$r" && n=$((n + 1))
  done
  eq "래퍼를 깨우는 알림의 이름 · 내용 다섯 줄이 그대로" "$n" 5
  eq "입력 값을 명령 글에 바로 끼워 넣지 않는다" "$(grep -F '${{ inputs.' "$REL" | grep -cvE '^[[:space:]]+[A-Z_]+: \$\{\{ inputs\.[a-z_]+ \}\}[[:space:]]*$')" 0

  echo "T8. 자동 실행 글에 옛 가지 이름이 없다"
  eq "자동 실행 글 전체에 두 낱말 0번" "$(count_old "$WF"/*.yml)" 0
  gone=0; for f in "$WF/promote.yml" "$WF/channel-dispatch.yml"; do [[ -e "$f" ]] || gone=$((gone + 1)); done
  eq "승격 실행 · 채널 알림 실행이 없다" "$gone" 2
else
  echo "T4 · T6 · T8. (건너뜀) 본체 사본만 있는 자리 — 자동 실행 글은 저장소에서 본다"
fi

echo "test-release-direct-main: PASS=$PASS FAIL=$FAIL"
[[ "$FAIL" -eq 0 ]]
