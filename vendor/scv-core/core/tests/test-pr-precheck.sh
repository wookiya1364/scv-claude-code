#!/usr/bin/env bash
# test-pr-precheck.sh — PR 을 만들기 전에 저장소가 정한 검사(설정 SCV_PR_PRECHECK)가 스스로 도는지 본다.
#
# 계획: scv/archive/20261206-wookiya1364-pr-precheck-outer-tests/TESTS.md (T1~T10)
#   T1 판단 · 글 만들기(순수)           T2 설정이 없으면 건너뜀            T3 실패하면 멈춤(시험 이름 · 실패 줄)
#   T4 통과하면 한 줄                   T5 같은 내용이면 다시 돌지 않음    T6 PR 도구 — 실패하면 PR 을 만들지 않음
#   T7 PR 도구 — 통과하면 PR 을 만듦    T8 PR 도구 — 설정 없음 · 미리 보기 T9 기어의 관문 — 마지막 줄
#   T10 test-turn-cost.sh — 낡은 jq 에서 건너뜀
# 모두 임시 저장소와 가짜 gh 로 본다. 네트워크와 실제 PR 은 쓰지 않는다.
#
# Run: bash core/tests/test-pr-precheck.sh
set -uo pipefail

HERE="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
CORE="$( cd "$HERE/.." && pwd )"
REPO="$( cd "$CORE/.." && pwd )"
PRH="$CORE/scripts/pr-helper.sh"
PRC="$CORE/scripts/pr-precheck.sh"
LIB="$CORE/scripts/lib/pr-precheck.sh"
SELF_BASH="${BASH:-bash}"

PASS=0; FAIL=0
ok()   { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✖ FAIL: $1"; FAIL=$((FAIL + 1)); }
N=0; BAD=0
eqc() { N=$((N + 1)); [[ "$2" == "$3" ]] || { BAD=$((BAD + 1)); echo "      ✖ $1: expected [$2] got [$3]"; }; }
for f in "$PRH" "$PRC" "$LIB"; do [[ -f "$f" ]] || { echo "✖ 없음: $f"; exit 1; }; done
command -v jq >/dev/null 2>&1 || { echo "test-pr-precheck: jq 없음 — 건너뜀(설정 파일을 읽지 못한다)"; exit 0; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-prc.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
SLUG="20261206-tester-precheck-feature"
TAB="$(printf '\t')"

# 가짜 gh: 받은 인자를 줄마다 기록한다. pr list 는 빈 목록(생성 경로), pr create 는 URL.
mkdir -p "$WORK/bin"
cat > "$WORK/bin/gh" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${SCV_FAKE_GH_LOG:-/dev/null}"
case "$1 ${2:-}" in
  "pr list")   ;;
  "pr create") echo "https://example.invalid/pull/7" ;;
  *)           exit 0 ;;
esac
FAKE
chmod +x "$WORK/bin/gh"

run_sh_fail() {  # <파일> <실행 표시 파일> — 차례로 도는 바깥층 시험을 흉내 낸다: 둘째 시험에서 실패
  cat > "$1" <<RUN
#!/usr/bin/env bash
echo ran >> "$2"
echo "==> test-a.sh"
echo "  ✓ 통과"
echo "==> test-b.sh"
echo "  ✖ FAIL: 시간표에 줄이 없다"
echo "test-b: PASS=0 FAIL=1"
exit 1
RUN
}
run_sh_pass() {  # <파일> <실행 표시 파일>
  cat > "$1" <<RUN
#!/usr/bin/env bash
echo ran >> "$2"
echo "==> test-a.sh"
echo "  ✓ 통과"
echo "all tests passed"
RUN
}
settings() {  # <저장소> <검사 명령 — 비면 키를 적지 않는다>
  if [[ -n "${2:-}" ]]; then printf '{ "SCV_LANG": "korean", "SCV_PR_PRECHECK": "%s" }\n' "$2" > "$1/scv/scv_settings.json"
  else printf '{ "SCV_LANG": "korean" }\n' > "$1/scv/scv_settings.json"; fi
}
make_repo() {  # <이름> → 기능 가지의 저장소. 보관 폴더는 커밋 전(작업 흐름에서 방금 보관한 상태)이다.
  local P="$WORK/prj-$1"
  mkdir -p "$P/src" "$P/tests" "$P/scv/archive/$SLUG"
  ( cd "$P" && git init -q && git config user.name t && git config user.email t@example.invalid \
    && git remote add origin https://github.com/example/repo.git )
  printf 'app\n' > "$P/src/app.js"
  settings "$P" ""
  run_sh_fail "$P/tests/run.sh" "$WORK/ran-$1"
  ( cd "$P" && git add -A && git commit -qm init && git checkout -q -b feat/precheck )
  printf -- '---\ntitle: precheck feature\nslug: %s\nauthor: tester\ncreated_at: 2026-12-06\nstatus: done\nkind: feature\nlang: english\n---\n\n# p\n\n## Summary\n\np.\n' "$SLUG" > "$P/scv/archive/$SLUG/PLAN.md"
  printf '# Test Plan\n\n## How to run\n\n```bash\ntrue\n```\n\n## Pass criteria\n\n- exit 0\n' > "$P/scv/archive/$SLUG/TESTS.md"
  printf '%s' "$P"
}
commit_all() { ( cd "$1" && git add scv/scv_settings.json tests src && git commit -qm "$2" ); }  # 보관 폴더는 올리지 않는다 — PR 도구가 커밋할 몫이다
ran() { if [[ -f "$WORK/ran-$1" ]]; then grep -c . "$WORK/ran-$1"; else echo 0; fi; }
run_prc() {  # <저장소> → 종료 코드. 출력은 $WORK/out · $WORK/err
  ( cd "$1" && "$SELF_BASH" "$PRC" ) > "$WORK/out" 2> "$WORK/err"
  echo $?
}
run_prh() {  # <저장소> [인자…] → 종료 코드. 출력은 $WORK/out · $WORK/err, gh 인자는 $WORK/gh.log
  local P="$1"; shift
  : > "$WORK/gh.log"
  ( cd "$P" && PATH="$WORK/bin:$PATH" SCV_FAKE_GH_LOG="$WORK/gh.log" "$SELF_BASH" "$PRH" "$SLUG" --no-push --no-rerun "$@" ) \
    > "$WORK/out" 2> "$WORK/err"
  echo $?
}
creates() { grep -c '^pr create' "$WORK/gh.log" 2>/dev/null || true; }
commits() { ( cd "$1" && git rev-list --count HEAD ); }

echo "T1. 판단 · 글 만들기 — 순수 함수"
N=0; BAD=0
# shellcheck source=../scripts/lib/pr-precheck.sh
source "$LIB"
ST="k1${TAB}54${TAB}bash t.sh"
eqc d-none   skip  "$(scv_precheck_decide '' k1 '')"
eqc d-blank  skip  "$(scv_precheck_decide '   ' k1 "$ST")"
eqc d-same   reuse "$(scv_precheck_decide 'bash t.sh' k1 "$ST")"
eqc d-key    run   "$(scv_precheck_decide 'bash t.sh' k2 "$ST")"
eqc d-cmd    run   "$(scv_precheck_decide 'bash u.sh' k1 "$ST")"
eqc d-nokey  run   "$(scv_precheck_decide 'bash t.sh' '' "${TAB}54${TAB}bash t.sh")"
eqc d-nost   run   "$(scv_precheck_decide 'bash t.sh' k1 '')"
eqc d-badst  run   "$(scv_precheck_decide 'bash t.sh' k1 'k1')"
eqc s-ko     "PR 전 검사 시작 — 지난번 54초 걸림 · 명령: bash t.sh" "$(scv_precheck_start_line korean 'bash t.sh' "$ST")"
eqc s-ko0    "PR 전 검사 시작 — 걸린 시간을 아직 측정한 적 없음 · 명령: bash t.sh" "$(scv_precheck_start_line ko 'bash t.sh' '')"
eqc s-en     "PR precheck started — took 54s last time · command: bash t.sh" "$(scv_precheck_start_line english 'bash t.sh' "$ST")"
eqc s-en0    "PR precheck started — no time measured yet · command: bash t.sh" "$(scv_precheck_start_line '' 'bash t.sh' "k1${TAB}x${TAB}bash t.sh")"
eqc s-lines  1 "$(scv_precheck_start_line korean 'bash t.sh' "$ST" | awk 'END { print NR }')"
eqc p-ko     "PR 전 검사 통과 — 54초" "$(scv_precheck_pass_line korean 54)"
eqc p-ko-re  "PR 전 검사 건너뜀 — 같은 내용으로 이미 통과함(그때 54초)" "$(scv_precheck_pass_line korean 54 reused)"
eqc p-en     "PR precheck passed — 54s" "$(scv_precheck_pass_line english 54)"
eqc p-en-re  "PR precheck skipped — already passed on the same content (54s then)" "$(scv_precheck_pass_line '' 54 reused)"
SEQ="$(printf '==> test-a.sh\n  ✓ ok\n==> test-b.sh\n  ✖ FAIL: 줄이 없다\ntest-b: PASS=1 FAIL=1\n' | scv_precheck_fail_summary korean 3)"
eqc f-seq    "$(printf '실패한 시험: test-b.sh\n  ✖ FAIL: 줄이 없다\nPR 전 검사 실패 — 실패한 시험: test-b.sh · 첫 실패 줄: ✖ FAIL: 줄이 없다')" "$SEQ"
PAR="$(printf 'PASS     1s  tests/test-a.sh\nFAIL     3s  tests/test-b.sh\nFAIL     2s  tests/test-c.sh\n==> 안쪽 표시\n  ✖ FAIL: no row\n  ✖ FAIL: second\nrun-focused: pass=1 fail=2 jobs=4 wall=3s\n' | scv_precheck_fail_summary english 5)"
eqc f-par    "$(printf 'failed tests: tests/test-b.sh, tests/test-c.sh\n  ✖ FAIL: no row\n  ✖ FAIL: second\nPR precheck failed — failed tests: tests/test-b.sh, tests/test-c.sh · first failing line: ✖ FAIL: no row')" "$PAR"
eqc f-tail   "$(printf '  b\n  c\nPR 전 검사 실패 — 마지막 줄: c')" "$(printf 'a\nb\nc\n' | scv_precheck_fail_summary korean 2)"
eqc f-cap    4 "$(printf '==> t.sh\n✖ 1\n✖ 2\n✖ 3\n✖ 4\n' | scv_precheck_fail_summary korean 2 | awk 'END { print NR }')"
eqc f-empty  "PR 전 검사 실패" "$(printf '' | scv_precheck_fail_summary korean 3)"
eqc f-same   "$SEQ" "$(printf '==> test-a.sh\n  ✓ ok\n==> test-b.sh\n  ✖ FAIL: 줄이 없다\ntest-b: PASS=1 FAIL=1\n' | scv_precheck_fail_summary korean 3)"
(( BAD == 0 )) && ok "순수 함수 넷 — 견준 ${N}개가 모두 같다" || fail "순수 함수 — ${N}개 중 ${BAD}개가 다르다"

echo "T2. 설정이 없으면 건너뛴다"
P="$(make_repo none)"
rc="$(run_prc "$P")"
[[ "$rc" == 0 && ! -s "$WORK/out" && ! -s "$WORK/err" && "$(ran none)" == 0 ]] \
  && ok "출력 없음 · 종료 코드 0 · 검사 명령은 돌지 않았다" || fail "설정 없음: rc=$rc ran=$(ran none) out=$(cat "$WORK/out" "$WORK/err")"
[[ ! -f "$P/.git/scv-pr-precheck" ]] && ok "통과 기록을 만들지 않는다" || fail "설정이 없는데 통과 기록이 생겼다"

echo "T3. 바깥층 시험이 실패하면 멈춘다"
P="$(make_repo run)"
settings "$P" "bash tests/run.sh"; commit_all "$P" settings
rc="$(run_prc "$P")"
[[ "$rc" == 1 ]] && ok "종료 코드 1" || fail "실패인데 rc=$rc"
[[ "$(grep -c . "$WORK/out")" == 1 ]] && grep -q 'PR 전 검사 시작 — 걸린 시간을 아직 측정한 적 없음 · 명령: bash tests/run.sh' "$WORK/out" \
  && ok "시작 줄 한 줄 — 걸린 시간을 측정한 적 없다고 알린다" || fail "시작 줄: $(cat "$WORK/out")"
grep -q '실패한 시험: test-b.sh' "$WORK/err" && grep -q '시간표에 줄이 없다' "$WORK/err" \
  && ok "실패한 시험 이름과 실패 줄이 보인다" || fail "실패 요약: $(cat "$WORK/err")"
[[ "$(tail -n 1 "$WORK/err")" == "PR 전 검사 실패 — 실패한 시험: test-b.sh · 첫 실패 줄: ✖ FAIL: 시간표에 줄이 없다" ]] \
  && ok "마지막 줄은 한 줄 요약이다" || fail "마지막 줄: $(tail -n 1 "$WORK/err")"
LOGF="$(sed -n 's/^전체 기록: //p' "$WORK/err")"
[[ -n "$LOGF" && -f "$LOGF" ]] && grep -q 'test-b: PASS=0 FAIL=1' "$LOGF" && ok "전체 기록 파일이 남아 있다" || fail "전체 기록: [$LOGF]"
[[ -n "$LOGF" ]] && rm -f "$LOGF"
[[ ! -f "$P/.git/scv-pr-precheck" ]] && ok "실패는 통과 기록에 적지 않는다" || fail "실패했는데 통과 기록이 있다"

echo "T4. 통과하면 한 줄만 내고 지나간다"
run_sh_pass "$P/tests/run.sh" "$WORK/ran-run"
before="$(ran run)"
rc="$(run_prc "$P")"
[[ "$rc" == 0 && "$(grep -c . "$WORK/out")" == 2 && ! -s "$WORK/err" ]] && grep -Eq '^PR 전 검사 통과 — [0-9]+초$' "$WORK/out" \
  && ok "종료 코드 0 · 시작 줄 1 + 통과 줄 1 · 명령의 출력은 보이지 않는다" || fail "통과: rc=$rc out=$(cat "$WORK/out") err=$(cat "$WORK/err")"
[[ "$(ran run)" == $((before + 1)) ]] && ok "검사 명령이 한 번 돌았다" || fail "실행 횟수: $before → $(ran run)"

echo "T5. 같은 내용이면 다시 돌지 않는다"
before="$(ran run)"
rc="$(run_prc "$P")"
[[ "$rc" == 0 && "$(ran run)" == "$before" && "$(grep -c . "$WORK/out")" == 1 ]] && grep -q '같은 내용으로 이미 통과함' "$WORK/out" \
  && ok "두 번째에는 한 줄만 내고 명령을 돌리지 않는다" || fail "다시 씀: rc=$rc ran $before → $(ran run) out=$(cat "$WORK/out")"
[[ -z "$( cd "$P" && git status --porcelain )" || "$( cd "$P" && git status --porcelain )" == *"tests/run.sh"* ]] \
  && [[ -z "$( cd "$P" && git diff --cached --name-only )" ]] && ok "지문을 떠도 저장소의 색인은 그대로다" || fail "색인이 바뀌었다: $( cd "$P" && git status --porcelain )"
printf 'changed\n' >> "$P/src/app.js"
rc="$(run_prc "$P")"
[[ "$rc" == 0 && "$(ran run)" == $((before + 1)) ]] && grep -Eq '^PR 전 검사 시작 — 지난번 [0-9]+초 걸림' "$WORK/out" \
  && ok "파일을 바꾸면 다시 돌고, 시작 줄에 지난번 초가 있다" || fail "내용 바뀜: rc=$rc ran=$(ran run) out=$(cat "$WORK/out")"
settings "$P" "bash tests/run.sh  "
rc="$(run_prc "$P")"
[[ "$rc" == 0 && "$(ran run)" == $((before + 2)) ]] && ok "명령이 바뀌어도 다시 돈다" || fail "명령 바뀜: rc=$rc ran=$(ran run)"

echo "T6. PR 도구 — 검사가 실패하면 PR 을 만들지 않는다"
P="$(make_repo prh)"
settings "$P" "bash tests/run.sh"; commit_all "$P" settings
c0="$(commits "$P")"
rc="$(run_prh "$P")"
[[ "$rc" == 1 ]] && ok "종료 코드 1" || fail "PR 도구 실패 경로 rc=$rc: $(cat "$WORK/err")"
grep -q '실패한 시험: test-b.sh' "$WORK/err" && grep -q 'Nothing was moved, committed, pushed or created' "$WORK/err" \
  && ok "실패한 시험 이름과, 아무것도 하지 않았다는 말이 보인다" || fail "PR 도구 오류 글: $(cat "$WORK/err")"
[[ "$(commits "$P")" == "$c0" && "$(creates)" == 0 ]] && ok "커밋이 늘지 않았고 PR 을 만들지 않았다" || fail "커밋 $c0 → $(commits "$P"), pr create $(creates)번"
[[ -n "$( cd "$P" && git status --porcelain scv/archive )" ]] && ok "보관 폴더는 커밋 전 그대로다" || fail "보관 폴더가 커밋됐다"
LOGF="$(sed -n 's/^전체 기록: //p' "$WORK/err")"; [[ -n "$LOGF" ]] && rm -f "$LOGF"

echo "T7. PR 도구 — 검사가 통과하면 PR 을 만든다"
run_sh_pass "$P/tests/run.sh" "$WORK/ran-prh"; commit_all "$P" "fix tests"
c0="$(commits "$P")"
rc="$(run_prh "$P")"
[[ "$rc" == 0 && "$(creates)" == 1 ]] && grep -q 'PR created: https://example.invalid/pull/7' "$WORK/out" \
  && ok "종료 코드 0 · PR 을 한 번 만들었다" || fail "PR 도구 통과 경로 rc=$rc creates=$(creates): $(cat "$WORK/out" "$WORK/err")"
grep -Eq '^PR 전 검사 통과 — [0-9]+초$' "$WORK/out" && ok "통과 줄이 보인다" || fail "통과 줄 없음: $(cat "$WORK/out")"
[[ "$(commits "$P")" == $((c0 + 1)) ]] && ok "보관 폴더를 커밋했다" || fail "커밋 $c0 → $(commits "$P")"

echo "T8. PR 도구 — 설정이 없으면 지금과 같다. 미리 보기는 검사를 돌리지 않는다"
P="$(make_repo plain)"
rc="$(run_prh "$P")"
[[ "$rc" == 0 && "$(creates)" == 1 && "$(ran plain)" == 0 ]] && ok "설정 없음 — PR 을 만들고, 실패하는 tests/run.sh 는 돌지 않았다" \
  || fail "설정 없음 rc=$rc creates=$(creates) ran=$(ran plain): $(cat "$WORK/err")"
if grep -Eq 'PR 전 검사|PR precheck' "$WORK/out" "$WORK/err"; then fail "설정이 없는데 검사 줄이 보인다"; else ok "출력에 검사 줄이 없다"; fi
P="$(make_repo bare)"
rm -f "$P/scv/scv_settings.json"; ( cd "$P" && git rm -q --cached scv/scv_settings.json && git commit -qm "no settings" )
rc="$(run_prh "$P")"
[[ "$rc" == 0 && "$(creates)" == 1 && "$(ran bare)" == 0 ]] && ok "설정 파일이 아예 없어도 PR 을 만든다(걷어 낼 설정 키가 0개인 경우)" \
  || fail "설정 파일 없음 rc=$rc creates=$(creates): $(cat "$WORK/err")"
P="$(make_repo dry)"
settings "$P" "bash tests/run.sh"; commit_all "$P" settings
rc="$(run_prh "$P" --dry-run)"
[[ "$rc" == 0 && "$(ran dry)" == 0 && "$(creates)" == 0 ]] && grep -q '=== PR body ===' "$WORK/out" \
  && ok "미리 보기 — 본문이 나오고 검사 명령은 돌지 않았다" || fail "미리 보기 rc=$rc ran=$(ran dry): $(cat "$WORK/err")"

echo "T9. 기어의 관문 — 실패한 명령의 마지막 줄이 보인다"
GATE="$REPO/scv/gears/teeth/ci-gate.sh"
if [[ -f "$GATE" ]]; then
  out="$(printf 'local\tfail\tbash core/scripts/pr-precheck.sh\t/tmp/7.log\tPR 전 검사 실패 — 실패한 시험: tests/test-b.sh\n' | bash "$GATE" 2>&1)"; rc=$?
  [[ "$rc" == 1 && "$out" == *"local 실패: bash core/scripts/pr-precheck.sh (기록 /tmp/7.log) — PR 전 검사 실패 — 실패한 시험: tests/test-b.sh"* && "$out" == *"RELEASE_BLOCKED"* ]] \
    && ok "실패 — 종료 코드 1, 명령 · 기록 경로 · 마지막 줄이 있다" || fail "관문 실패 글: rc=$rc $out"
  out="$(printf 'local\tok\ta\tx\t\n' | bash "$GATE" 2>&1)"; rc=$?
  [[ "$rc" == 0 && "$out" == "RELEASE_OK: 1개 통과" ]] && ok "통과 — RELEASE_OK: 1개 통과" || fail "관문 통과 글: rc=$rc $out"
  out="$(printf 'local\tfail\tbash x.sh\t/tmp/1.log\n' | bash "$GATE" 2>&1)"; rc=$?
  [[ "$rc" == 1 && "$out" == *"local 실패: bash x.sh (기록 /tmp/1.log)"$'\n'* ]] && ok "마지막 줄 칸이 없는 옛 결과 줄도 읽는다" || fail "옛 결과 줄: rc=$rc $out"
else
  ok "관문 톱니가 없는 사본 — 건너뜀"
fi

echo "T10. test-turn-cost.sh — 낡은 jq 에서는 건너뛴다"
TC="$REPO/tests/test-turn-cost.sh"
if [[ -f "$TC" && -f "$REPO/tools/turn-cost.sh" ]]; then
  mkdir -p "$WORK/oldjq"
  printf '#!/usr/bin/env bash\n[ "${1:-}" = "--version" ] && { echo "jq-1.6"; exit 0; }\necho "가짜 jq 가 불렸다" >&2; exit 97\n' > "$WORK/oldjq/jq"
  chmod +x "$WORK/oldjq/jq"
  out="$(PATH="$WORK/oldjq:$PATH" bash "$TC" 2>&1)"; rc=$?
  [[ "$rc" == 0 && "$out" == *"건너뜀"* && "$out" == *"1.7"* && "$out" != *"가짜 jq 가 불렸다"* ]] \
    && ok "jq 1.6 — 한 줄 알리고 종료 코드 0, 시험은 돌지 않았다" || fail "낡은 jq: rc=$rc $out"
else
  ok "그 시험 파일이 없는 사본 — 건너뜀"
fi

echo
echo "test-pr-precheck: PASS=$PASS FAIL=$FAIL"
(( FAIL == 0 ))
