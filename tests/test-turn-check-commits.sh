#!/usr/bin/env bash
# test-turn-check-commits.sh — 본 세션의 턴 끝 검사(turn-check.sh)가 셸 명령으로 받아 온 커밋(pull · merge · checkout)을 내 변경으로 세지 않고, 이 자리에서 만든 커밋은 그대로 센다.
# 계획 20261222-wookiya1364-plan-code-match 의 T19. 임시 git 저장소로 돈다.
set -uo pipefail
CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TC="$CORE/scripts/turn-check.sh"
unset PROMOTE_DIR ARCHIVE_DIR SCV_JOURNAL_DIR SCV_WORKSPACE_REPOS SCV_TURN_PLAN_CHECK SCV_STEP_TOOL SCV_STEP_TOOL_ON_FILE SCV_STEP_TOOL_ON_MARK 2>/dev/null || true
export SCV_TODAY=2026-12-22
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
pass=0; failc=0
eq() { if [[ "$2" == "$3" ]]; then echo "ok $1"; pass=$((pass + 1)); else echo "✖ $1 — 기대 [$2] 실제 [$3]" >&2; failc=$((failc + 1)); fi; }
WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-tcc.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT
WORK="$(cd "$WORK" && pwd -P)"

# 내 저장소 R 과 원격 F(남이 src/far.ts 를 고쳐 커밋해 둠), 진행 중 계획 하나, 시작된 턴
setup() {
  R="$WORK/$1/main"; F="$WORK/$1/far"
  mkdir -p "$R/scv/promote/p1" "$R/src"
  ( cd "$R" && git init -q . && git checkout -q -b main 2>/dev/null; printf 'a\n' > src/a.ts; printf 'f\n' > src/far.ts; printf 'scv/journal/\n' > .gitignore
    printf -- '---\ntitle: 시험\nslug: p1\nstatus: in_progress\n---\n\n# 시험\n\n## Suggested path\n\n1. 하나\n\n## Links\n' > scv/promote/p1/PLAN.md
    git add -A && git commit -qm init && git clone -q "$R" "$F" && git remote add origin "$F" ) >/dev/null 2>&1
  ( cd "$F" && printf 'far\n' >> src/far.ts && git commit -qam far ) >/dev/null 2>&1
  ( cd "$R" && printf '이 저장소를 최신으로 해 줘' | bash "$TC" start --session s1 ) >/dev/null 2>&1
}
# 셸 명령 하나: 도구 앞 훅이 모습을 찍은 뒤 돈다
sh_run() { ( cd "$R" && bash "$TC" touch --session s1 --kind shell; eval "$1" ) >/dev/null 2>&1; }
# 턴 끝: 판정 · 센 파일
verdict() { ( cd "$R" && bash "$TC" end --session s1 | sed -n 's/^TURN_PLAN: //p'; tr '\n' ' ' < scv/journal/.turn-plan/changed 2>/dev/null ) | tr '\n' ' ' | sed 's/ *$//'; }

# ================= 받아 온 것은 세지 않는다 =================
setup a1; sh_run 'git pull -q origin main'
eq "준비 · 정말 받아 왔다" far "$(tail -n 1 "$R/src/far.ts")"
eq "pull 만 하면 막지 않는다" pass "$(verdict)"
setup a2; sh_run 'git fetch -q origin main && git merge -q FETCH_HEAD'
eq "fetch 와 merge 도 막지 않는다" pass "$(verdict)"
setup a3; ( cd "$R" && git fetch -q origin main && git branch far FETCH_HEAD ) >/dev/null 2>&1; sh_run 'git checkout -q far'
eq "다른 분기로 옮겨 가기만 해도 막지 않는다" pass "$(verdict)"
setup a4; ( cd "$R" && printf 'b\n' > src/b.ts && git add -A && git commit -qm before ); sh_run 'git checkout -q -b w HEAD'; sh_run 'git pull -q --no-rebase --no-edit origin main'
eq "합치는 커밋이 생기는 pull 도 막지 않는다(턴 앞의 내 커밋이 있음)" pass "$(sed -e 's/ .*//' <<<"$(verdict)")"

# ================= 이 자리에서 만든 커밋은 그대로 센다 =================
setup b1; sh_run 'printf "x\n" >> src/a.ts; git commit -qam c'
eq "한 명령에서 고치고 커밋하면 막는다" "block src/a.ts" "$(verdict)"
setup b2; sh_run 'printf "x\n" >> src/a.ts; git commit -qam c; git pull -q --no-rebase --no-edit origin main'
eq "고쳐 커밋하고 pull 까지 한 명령: 내 것만 센다" "block src/a.ts" "$(verdict)"
setup b3; sh_run 'printf "x\n" >> src/a.ts; git commit -qam c'; sh_run 'git pull -q --rebase origin main'
eq "커밋한 뒤 pull --rebase: 내 것만 센다" "block src/a.ts" "$(verdict)"
setup b4; sh_run 'git pull -q origin main; printf "x\n" >> src/a.ts; git commit -qam c; git commit -q --amend -m d'
eq "받은 뒤 고쳐 커밋하고 고쳐 쓴(amend) 커밋: 내 것만 센다" "block src/a.ts" "$(verdict)"
setup b5; ( cd "$R" && git config core.logAllRefUpdates false ); mv "$R/.git/logs" "$R/.git/logs-off"; sh_run 'printf "x\n" >> src/a.ts; git commit -qam c'
eq "git 의 옮긴 기록이 없으면 지금처럼 모두 센다" "block src/a.ts" "$(verdict)"
setup b6; sh_run 'git pull -q origin main; printf "x\n" >> src/a.ts'
eq "받은 뒤 고치고 커밋하지 않은 것도 센다" "block src/a.ts" "$(verdict)"

# ================= 이름이 특이한 파일도 센다(git 은 이런 이름을 따옴표로 바꿔 적는다) =================
odd() {  # 특이한 이름의 파일들이 커밋된 저장소와 시작된 턴
  setup "$1"
  ( cd "$R" && printf 'k\n' > 'src/한글 이름.ts' && printf 'k\n' > $'src/tab\tname.ts' && printf 'k\n' > 'src/q"u\x.ts' && git add -A && git commit -qm names
    bash "$TC" close --session s1 --kind startup; printf 'go' | bash "$TC" start --session s1 ) >/dev/null 2>&1
}
wr() { ( cd "$R" && bash "$TC" touch --session s1 --kind write "$1" && printf 'x\n' >> "$1" ) >/dev/null 2>&1; }   # 쓰기 도구로 고친다
odd c1; sh_run 'printf "x\n" >> "src/한글 이름.ts"'
eq "한글 이름의 파일을 고친 것을 센다" "block src/한글 이름.ts" "$(verdict)"
odd c2; sh_run "printf 'x\n' >> \$'src/tab\tname.ts'"
eq "탭이 든 이름의 파일을 고친 것을 센다" $'block src/tab\tname.ts' "$(verdict)"
odd c3; sh_run "printf 'x\n' >> 'src/q\"u\\x.ts'"
eq "따옴표와 역슬래시가 든 이름의 파일을 고친 것을 센다" 'block src/q"u\x.ts' "$(verdict)"
odd c4; sh_run "printf 'x\n' >> 'src/한글 이름.ts'; printf 'x\n' >> \$'src/tab\tname.ts'; git commit -qam c"
eq "이름이 특이한 파일을 고쳐 커밋한 것도 센다" $'block src/tab\tname.ts src/한글 이름.ts' "$(verdict)"
odd c5; wr 'src/한글 이름.ts'; wr $'src/tab\tname.ts'
eq "쓰기 도구로 고친 것도 센다" $'block src/tab\tname.ts src/한글 이름.ts' "$(verdict)"
odd c6; sh_run 'git pull -q --no-rebase --no-edit origin main'
eq "이름이 특이한 파일이 있어도 고치지 않았으면 막지 않는다" pass "$(sed -e 's/ .*//' <<<"$(verdict)")"

# ================= 프로젝트가 큰 저장소의 아래 폴더일 때 =================
nest() {  # 저장소 맨 위 TOP 과, 그 아래 폴더의 프로젝트 R
  local TOP="$WORK/$1/top"; R="$TOP/apps/web"; mkdir -p "$R/scv/promote/p1" "$R/src" "$TOP/other"
  ( cd "$TOP" && git init -q . && printf 'a\n' > apps/web/src/a.ts; printf 'k\n' > 'apps/web/src/한글.ts'; printf 'q\n' > $'apps/web/src/t\tb.ts'
    printf 'o\n' > other/o.ts; printf 'scv/journal/\n' > .gitignore
    printf -- '---\ntitle: 시험\nslug: p1\nstatus: in_progress\n---\n\n# 시험\n' > apps/web/scv/promote/p1/PLAN.md; git add -A && git commit -qm init
    if [[ -n "${2:-}" ]]; then printf 'before\n' >> apps/web/src/a.ts; printf 'before\n' > apps/web/src/new.ts; printf 'before\n' >> $'apps/web/src/t\tb.ts'; fi ) >/dev/null 2>&1
  ( cd "$R" && printf 'go' | bash "$TC" start --session s1 ) >/dev/null 2>&1
}
nest n1; sh_run 'printf "x\n" >> src/a.ts; printf "x\n" >> src/한글.ts'
eq "아래 폴더: 셸로 고친 파일을 센다" "block src/a.ts src/한글.ts" "$(verdict)"
nest n2 dirty; sh_run "printf 'y\n' >> src/a.ts; printf 'y\n' >> src/new.ts; printf 'y\n' >> \$'src/t\tb.ts'"
eq "아래 폴더: 턴 앞에 이미 고쳐 둔 파일을 또 고친 것도 센다" $'block src/a.ts src/new.ts src/t\tb.ts' "$(verdict)"
nest n3; sh_run 'printf "x\n" >> src/a.ts; printf "o\n" >> ../../other/o.ts; git -C ../.. commit -qam c'
eq "아래 폴더: 고쳐 커밋한 것도 센다" "block src/a.ts" "$(verdict)"
nest n4; wr src/a.ts
eq "아래 폴더: 쓰기 도구로 고친 파일은 한 번만 센다" "block src/a.ts" "$(verdict)"
nest n5; wr ../../other/o.ts; wr src/a.ts; sh_run 'printf "x\n" >> src/한글.ts'
eq "아래 폴더: 프로젝트 안과 밖의 파일을 한 번씩 센다" "block src/a.ts src/한글.ts top:other/o.ts" "$(verdict)"

echo "통과 $pass · 실패 $failc"
[[ "$failc" -eq 0 ]]
