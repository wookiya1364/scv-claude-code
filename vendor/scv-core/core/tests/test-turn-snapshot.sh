#!/usr/bin/env bash
# test-turn-snapshot.sh — 커밋하지 않은 파일의 사진: 바뀌지 않은 파일은 다시 읽지 않고, 사진은 모두 새로 읽은 것과 같고, 막는 검사는
# 사진을 기다리지 않는다. 계획 20261225-auto-afc1b0 10단계(TESTS.md T1 ~ T8).
#
# 견줄 값은 지문책을 모르는 다른 길(want)로 구한다 — 파일마다 git 에 하나씩 묻는다. 읽은 파일과 찍은 횟수는 시험용 git 이 적는다.
# 걸린 시간은 보지 않는다(맥이 바쁘면 흔들린다). 4초씩 쉬는 것은 파일이 지문책에 적힐 만큼 묵게 하려는 것이다.
#
# Run: bash core/tests/test-turn-snapshot.sh
set -uo pipefail
CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TC="$CORE/scripts/turn-check.sh"; LEAD="$CORE/scripts/lead.sh"; GUARD="$CORE/template/hooks/guard.sh"
FIX="$CORE/tests/fixtures/model-prompting"
command -v jq >/dev/null 2>&1 || { echo "jq 없음 — 이 검사는 jq 가 필요하다" >&2; exit 1; }
WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-snap.XXXXXX")"; WORK="$(cd "$WORK" && pwd -P)"
HANG="$WORK/hang"   # 이 파일이 있는 동안 시험용 git 의 사진 찍기는 끝나지 않는다
trap 'rm -f "$HANG"; chmod -R u+rwX "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT
pass=0; failc=0
ok()  { echo "ok $1"; pass=$((pass + 1)); }
bad() { echo "✖ $1" >&2; failc=$((failc + 1)); }
eq()  { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 — 기대 [$2] 실제 [$3]"; fi; }

P=20261225-demo-snap; T=$'\t'
unset CLAUDE_CODE_SESSION_ID SCV_LEAD SCV_LEAD_BUNDLE SCV_ASK_MODE SCV_JOURNAL_DIR SCV_TURN_PLAN_CHECK SCV_WORKSPACE_REPOS SCV_GUARD_EXEMPT 2>/dev/null || true
export CLAUDE_PLUGIN_ROOT="$CORE" GIT_CONFIG_GLOBAL="$WORK/gitconfig" GIT_CONFIG_SYSTEM=/dev/null SCV_TODAY=2026-12-25
printf '[user]\n\tname = t\n\temail = t@t\n' > "$WORK/gitconfig"
{ cat "$FIX/profile.env"; printf 'SCV_CHOICE_TOOL=PickTool\nSCV_LEAD_AGENT_TOOL=Agent\n'; } > "$WORK/on.env"
export SCV_HOST_PROFILE="$WORK/on.env"

# 진짜 git 을 부르면서 찍은 횟수(photo)와 읽은 파일(read)을 적는 git
REAL_GIT="$(command -v git)"; export REAL_GIT SNAP_LOG="$WORK/log" HANG
mkdir "$WORK/bin"
cat > "$WORK/bin/git" <<'E'
#!/usr/bin/env bash
case " $* " in
  *" ls-files -o "*)
    echo photo >> "$SNAP_LOG.photo"
    while [[ -e "$HANG" ]]; do sleep 1; done ;;
  *" hash-object --stdin-paths "*)
    if [[ -n "${STOP_AT:-}" ]]; then
      echo call >> "$SNAP_LOG.calls"
      if [[ "$(grep -c '' "$SNAP_LOG.calls")" -ge "$STOP_AT" ]]; then : > "$HANG.reached"; while [[ -e "$HANG.stop" ]]; do sleep 1; done; exit 1; fi
    fi
    tee -a "$SNAP_LOG.read" | "$REAL_GIT" "$@"; exit "${PIPESTATUS[1]}" ;;
esac
exec "$REAL_GIT" "$@"
E
chmod +x "$WORK/bin/git"
export PATH="$WORK/bin:$PATH"

clear_log() { : > "$SNAP_LOG.read"; : > "$SNAP_LOG.photo"; : > "$SNAP_LOG.calls"; }
reads()  { LC_ALL=C sort "$SNAP_LOG.read"; }
photos() { grep -c '' "$SNAP_LOG.photo"; }

new_repo() {  # <이름> → 계획 하나와 세션 s1 의 턴 폴더가 있는 저장소. R · S(상태 폴더)에 담는다
  R="$WORK/$1"; S="$R/scv/journal/.help-turns/s1/.turn-plan"
  mkdir -p "$R/scv/promote/$P" "$R/scv/journal/.help-turns/s1" "$R/src"
  printf '# 데모\n' > "$R/scv/promote/$P/PLAN.md"; printf 'scv/journal/\n' > "$R/.gitignore"
  printf 'a\n' > "$R/src/a.txt"; printf 'b\n' > "$R/src/b.txt"; printf 'c\n' > "$R/src/c.txt"
  (cd "$R" && "$REAL_GIT" init -q . && "$REAL_GIT" add -A && "$REAL_GIT" commit -qm init)
}
tc() { (cd "$R" && bash "$TC" "$@"); }
start() { printf '고쳐 줘' | tc start --session s1; }
photo() { tc touch --session s1 --kind shell; cat "$S"/pend.*; }   # 셸 명령 앞의 사진
want() {  # 지문책을 모르는 기대값 — 파일마다 하나씩 새로 읽는다
  # f 는 진짜 이름(-z), q 는 사진에 적히는 이름이다 — git 이 따옴표로 바꾸는 이름(탭 · 따옴표)만 둘이 다르다
  (cd "$R" && { "$REAL_GIT" diff --name-only -z HEAD; "$REAL_GIT" ls-files -o -z --exclude-standard; } | while IFS= read -r -d '' f; do
     q="$f"; case "$f" in *$'\t'*|*\"*) q="$(printf '%s' "$f" | sed -e 's/"/\\"/g' -e $'s/\t/\\\\t/g')"; q="\"$q\"" ;; esac
     if [[ -f "$f" ]]; then printf '%s\t%s\n' "$q" "$("$REAL_GIT" hash-object -- "$f" 2>/dev/null)"; else printf '%s\tgone\n' "$q"; fi
   done) | LC_ALL=C sort -u
}
same() {  # <이름> — 사진이 새로 읽은 것과 같은가
  local got exp; got="$(photo)"; exp="$(want)"
  if [[ "$got" == "$exp" ]]; then ok "$1"; else bad "$1"; diff <(printf '%s\n' "$exp") <(printf '%s\n' "$got") | head -8 >&2; fi
}
wait_for() { local i; for i in $(seq 60); do [[ ! -e "$1" ]] || return 0; sleep 1; done; return 1; }

echo "test-turn-snapshot: $CORE"

# ---------- T1. 바뀌지 않은 파일은 다시 읽지 않고, 사진은 새로 읽은 것과 같다 ----------
new_repo one
cd "$R" || exit 1
printf '*.win text\n' > .gitattributes
printf 'aaaa' > size.txt; printf 'aaaa' > swap.txt; printf 'real' > real.txt; ln -s real.txt link.txt
printf 'one1' > one.txt; printf 'two2' > two.txt; ln -s one.txt turn.txt; ln -s nowhere broken.txt
printf 'bye' > gone.txt; printf 'dir' > dir.txt; printf 'back' > back.txt; : > empty.txt
printf 'x' > 'a b.txt'; printf 'x' > '-dash.txt'; printf 'x' > '한글.txt'; printf 'x' > $'tab\tname.txt'; printf 'x' > 'quote"x.txt'
printf 'l1\r\nl2\r\n' > note.win; printf 'l1\r\nl2\r\n' > note.raw
printf 'secret' > locked.txt; printf 'after' > zlast.txt
mkdir nested && (cd nested && "$REAL_GIT" init -q . && printf 'n' > n.txt)
printf 'changed\n' >> src/a.txt; printf 'changed\n' >> src/b.txt; rm src/c.txt
start
sleep 4
clear_log; same "T1 처음 찍은 사진"
[[ -n "$(reads)" ]] && ok "T1 처음에는 읽는다" || bad "T1 처음에 읽은 것이 없다"
clear_log; same "T1 두 번째 사진"
eq "T1 바뀌지 않은 파일은 하나도 읽지 않는다" "" "$(reads)"
clear_log; printf 'b' >> zlast.txt; same "T1 하나를 고친 뒤"
eq "T1 고친 파일만 읽는다" "zlast.txt" "$(reads)"
sleep 4; photo >/dev/null
mkdir -p "$R/scv/journal/.help-turns/s2"; clear_log; tc start --session s2 <<< '다른 세션'
eq "T1 같은 폴더의 다른 세션도 다시 읽지 않는다" "" "$(reads)"
[[ "$(cat "$R/scv/journal/.help-turns/s2/.turn-plan"/snap.*)" == "$(want)" ]] && ok "T1 다른 세션의 사진도 같다" || bad "T1 다른 세션의 사진이 다르다"

# ---------- T2. 놓치기 쉬운 변경 ----------
touch -r size.txt "$WORK/ref"; printf 'bbbb' > size.txt; touch -r "$WORK/ref" size.txt            # 같은 크기, 고친 시각을 되돌림
printf 'zzzz' > "$WORK/new"; touch -r swap.txt "$WORK/new"; mv "$WORK/new" swap.txt                 # 같은 크기 · 같은 시각의 다른 파일로 바꿔 놓음
touch -r real.txt "$WORK/ref"; printf 'REAL' > real.txt; touch -r "$WORK/ref" real.txt              # 링크가 가리키는 파일
ln -sf two.txt turn.txt                                                                             # 링크를 다른 파일로 돌림
rm gone.txt; rm dir.txt; mkdir dir.txt; printf 'in' > dir.txt/in.txt; rm back.txt; printf 'back' > back.txt
printf 'y' > 'a b.txt'; printf 'y' > '-dash.txt'; printf 'y' > '한글.txt'; printf 'y' > $'tab\tname.txt'
printf 'n2' > nested/n.txt; printf 'new' > new.txt; "$REAL_GIT" checkout -q -- src/b.txt
same "T2 크기와 시각이 같은 변경 · 바꿔 놓은 파일 · 링크 · 지움 · 폴더로 바뀜 · 이름이 특이한 파일"
bad_round=""
for i in 1 2 3; do   # 막 쓴 파일을 찍고, 같은 크기로 곧바로 다시 쓴다
  for f in size.txt swap.txt new.txt; do printf 'r%s%s' "$i" a > "$f"; done; photo >/dev/null
  for f in size.txt swap.txt new.txt; do printf 'r%s%s' "$i" b > "$f"; done
  [[ "$(photo)" == "$(want)" ]] || bad_round="$bad_round $i"
done
eq "T2 같은 초에 같은 크기로 두 번 고친 파일" "" "$bad_round"
sleep 4; photo >/dev/null
printf '*.win text\n*.raw text\n' > .gitattributes; same "T2 줄바꿈 규칙(.gitattributes)이 바뀌면 그 파일의 지문도 바뀐다"
"$REAL_GIT" config core.autocrlf input; same "T2 git 설정(core.autocrlf)이 바뀌어도 같다"
"$REAL_GIT" config --unset core.autocrlf
if [[ "$(id -u)" == 0 ]]; then ok "T2 읽을 수 없는 파일 — root 라 건너뜀"
else chmod 000 locked.txt; printf 'changed after' > zlast.txt; same "T2 읽을 수 없는 파일은 그 파일만 빈 지문이다"; chmod 644 locked.txt; fi

# ---------- T3. 지문책이 없거나 깨져도 사진은 같다 ----------
BOOKS="$R/scv/journal/.help-turns/.prints"
sleep 4; photo >/dev/null
BOOK="$(find "$BOOKS" -type f -name '_*' 2>/dev/null | head -n 1)"
if [[ -n "$BOOK" ]]; then
  ok "T3 지문책이 저널의 턴 폴더에 있다"
  LC_ALL=C awk -F'\t' 'NF == 3 { print $1 "\t" $2 "\t" substr($3, 1, 12); print $1; print $1 "\t" $2 "\t" $3 "\t" $3; next } { print }' "$BOOK" > "$WORK/book"; cp "$WORK/book" "$BOOK"
  same "T3 잘린 줄 · 깨진 줄은 쓰지 않는다"
  photo >/dev/null; head -c "$(( $(wc -c < "$BOOK") - 20 ))" "$BOOK" > "$WORK/book"; cp "$WORK/book" "$BOOK"
  same "T3 끝이 잘린 지문책이어도 사진은 같다"
  photo >/dev/null; sed '1s/.*/prints 0 old/' "$BOOK" > "$WORK/book"; cp "$WORK/book" "$BOOK"
  clear_log; same "T3 다른 꼴의 지문책은 쓰지 않는다"; [[ -n "$(reads)" ]] && ok "T3 그때는 새로 읽는다" || bad "T3 다른 꼴의 지문책을 썼다"
else bad "T3 지문책이 없다"; fi
rm -rf "$BOOKS"; mkdir "$WORK/outside"; ln -s "$WORK/outside" "$BOOKS"
same "T3 지문책 폴더가 링크여도 사진은 같다"; eq "T3 링크 너머에는 쓰지 않는다" "" "$(ls -A "$WORK/outside")"
rm "$BOOKS"; mkdir "$BOOKS"; chmod 555 "$BOOKS"; same "T3 쓸 수 없는 폴더여도 사진은 같다"; chmod 755 "$BOOKS"

# ---------- T4. 도중에 끊겨도 읽은 것은 남는다 ----------
new_repo many; cd "$R" || exit 1
mkdir gen; for i in $(seq 1300); do printf '%s\n' "$i" > "gen/f$i.txt"; done
start; rm -rf "$R/scv/journal/.help-turns/.prints"
sleep 4; clear_log; : > "$HANG.stop"
set -m; (cd "$R" && STOP_AT=2 exec bash "$TC" touch --session s1 --kind shell) & CUT=$!; set +m
if wait_for "$HANG.reached"; then kill -9 -- "-$CUT" 2>/dev/null; ok "T4 두 번째 묶음에서 끊었다"; else kill -9 -- "-$CUT" 2>/dev/null; bad "T4 묶음이 하나뿐이다"; fi
wait "$CUT" 2>/dev/null; rm -f "$HANG.stop"
clear_log; same "T4 끊긴 뒤의 사진"
n="$(reads | grep -c '')"; { [[ "$n" -gt 0 && "$n" -lt 1300 ]]; } && ok "T4 남은 것만 읽는다(${n}개)" || bad "T4 읽은 수 $n"

# ---------- T2(이어서). 지운 파일만 있는 저장소 — 전에는 그때 사진이 통째로 비어, 남이 지운 것이 이 세션의 일로 세어졌다 ----------
new_repo gone; cd "$R" || exit 1
rm src/a.txt; start; same "T2 지운 파일만 있어도 사진이 비지 않는다"
eq "T2 그 사진은 지운 파일 한 줄이다" "src/a.txt${T}gone" "$(cat "$S"/pend.*)"

# ---------- 가드로 보는 것 ----------
hook() {  # <모드> <입력> → 훅의 출력
  (cd "$R" && printf '%s' "$2" | SCV_GUARD_STATE="$WORK/gstate" SCV_GUARD_RULE_B=off SCV_GUARD_SCRIPTS="$CORE/scripts" SCV_GUARD_MODE="$1" bash "$GUARD" 2>/dev/null)
}
call() {  # <도구> <부름 번호> <에이전트> <도구 입력 JSON>
  jq -cn --arg c "$R" --arg t "$1" --arg u "$2" --arg a "$3" --argjson i "$4" \
    '{cwd:$c,session_id:"s1",tool_name:$t,tool_input:$i} + (if $u == "" then {} else {tool_use_id:$u} end) + (if $a == "" then {} else {agent_id:$a} end)'
}
sh_in() { jq -cn --arg c "$1" '{command:$c}'; }
denied() { grep -q '"permissionDecision":"deny"' <<< "$1"; }
pair() { hook gate-bash "$1" >/dev/null & hook gate-any "$1" >/dev/null & wait; }   # 래퍼는 셸 명령마다 훅 둘을 함께 돌린다

# ---------- T5. 명령 하나에 사진 하나 ----------
new_repo guard; cd "$R" || exit 1
tc_row() { (cd "$R" && bash "$LEAD" row "$@" >/dev/null 2>&1); }
tc_row launch --session s1 --agent A --plan "$P" --steps 1-3 --scope "계획의 1-3단계"
printf 'x\n' >> src/a.txt; start
clear_log; pair "$(call Bash c1 A "$(sh_in 'make build')")"; eq "T5 훅 둘이 함께 돌아도 한 번만 찍는다" 1 "$(photos)"
printf 'y\n' >> src/a.txt; printf 'n\n' > made.txt
clear_log; pair "$(call Bash c2 A "$(sh_in 'make test')")"; eq "T5 다음 명령 앞에서 정산과 새 사진이 한 번이다" 1 "$(photos)"
# 맡긴 에이전트의 명령이 바꾼 파일은 본 세션 몫(mine)이 아니라 그 에이전트의 것(held)으로 적힌다(계획 20270102-auto-a345e4)
eq "T5 앞 명령이 바꾼 파일이 그 에이전트의 파일이다" "A $R/made.txt A $R/src/a.txt" "$(LC_ALL=C sort "$S/held" | LC_ALL=C awk -F'\t' '{ printf "%s%s %s", (NR == 1 ? "" : " "), $1, $2 }')"
eq "T5 본 세션의 파일로는 적히지 않는다" "" "$(cat "$S/mine" 2>/dev/null)"
[[ "$(cat "$S"/pend.*)" == "$(want)" ]] && ok "T5 명령 앞의 사진이 맞다" || bad "T5 명령 앞의 사진이 다르다"
clear_log; hook gate-any "$(call Read r1 A "$(jq -cn --arg f "$R/src/a.txt" '{file_path:$f}')")" >/dev/null; hook gate-any "$(call Read r2 A "$(jq -cn --arg f "$R/src/b.txt" '{file_path:$f}')")" >/dev/null
eq "T5 읽기 도구 둘에는 정산 한 번뿐이다" 1 "$(photos)"
printf 'z\n' >> src/b.txt; pair "$(call Bash c3 A "$(sh_in 'make lint')")"; printf 'z\n' >> src/b.txt
clear_log; tc end --session s1 >/dev/null; eq "T5 턴 끝도 한 번만 찍는다" 1 "$(photos)"
tc stop-begin --session s1; printf '그다음 일' | tc start --session s1; [[ ! -e "$S/calls/c1" ]] && ok "T5 새 턴은 부름 표시를 비운다" || bad "T5 부름 표시가 남았다"

# ---------- T6. 막는 검사는 사진을 기다리지 않는다 ----------
stuck() {  # <이름> <모드> <입력> — 사진이 끝나지 않는 저장소에서도 거절이 나오고 훅이 끝나는가
  local out="$WORK/out.$RANDOM" pid i
  { hook "$2" "$3" > "$out"; : > "$out.done"; } & pid=$!
  if wait_for "$out.done" && denied "$(cat "$out")"; then ok "$1"; else bad "$1 — [$(cat "$out")]"; fi
}
pair "$(call Bash c4 A "$(sh_in 'make all')")"; printf 'w\n' >> src/b.txt   # 정산할 것이 있는 자리
: > "$HANG"; clear_log
stuck "T6 허가 없는 지우기는 사진 앞에서 막힌다" gate-bash "$(call Bash d1 A "$(sh_in 'rm -rf src')")"
stuck "T6 셸로 코드 파일을 고치는 명령도 사진 앞에서 막힌다" gate-bash "$(call Bash d2 A "$(sh_in "printf 'x' > src/new.js")")"
stuck "T6 끝나지 않는 기다림도 사진 앞에서 막힌다" gate-any "$(call Bash d3 A "$(sh_in 'while true; do sleep 60; done')")"
stuck "T6 쓰기 도구의 거절도 사진 앞에서 나온다" gate-write "$(call Write d4 A "$(jq -cn --arg f "$R/scv/promote/$P/TRACE.jsonl" '{file_path:$f,content:"x"}')")"
eq "T6 막힌 명령은 사진을 찍지 않는다" 0 "$(photos)"
{ hook gate-bash "$(call Bash d5 A "$(sh_in 'make again')")" > "$WORK/free"; : > "$WORK/free.done"; } & FREE=$!
for i in $(seq 30); do [[ "$(photos)" == 0 ]] || break; sleep 1; done
{ [[ "$(photos)" == 1 && ! -e "$WORK/free.done" ]]; } && ok "T6 지나가는 명령만 사진을 찍는다(이 저장소에서는 거기서 기다린다)" || bad "T6 지나가는 명령이 사진을 기다리지 않았다"
rm -f "$HANG"; wait "$FREE" 2>/dev/null

# ---------- T7. 다른 검사가 막은 명령은 허가를 쓰지 않는다 ----------
# shellcheck disable=SC1091
source "$CORE/scripts/lib/lead.sh"
printf '%s\n' "$(scv_lead_ledger_row permit 5 s1 A "$P" 1-3 delete "" "됨")" >> "$R/scv/journal/.lead-ledger"
uses() { grep -c "^use${T}.*${T}delete${T}" "$R/scv/journal/.lead-ledger" 2>/dev/null || true; }
BOTH="$(sh_in "printf 'x' > src/new.js && rm -rf src")"
denied "$(hook gate-bash "$(call Bash e1 A "$BOTH")")" && ok "T7 셸로 코드 파일을 쓰는 명령은 허가가 있어도 먼저 막힌다" || bad "T7 막히지 않았다"
eq "T7 그때 허가는 그대로다" 0 "$(uses)"
denied "$(hook gate-bash "$(call Bash e2 A "$BOTH")")" && bad "T7 같은 명령의 두 번째가 막혔다" || ok "T7 같은 명령의 두 번째는 지나간다"
eq "T7 지나갈 때 허가를 쓴다" 1 "$(uses)"

# ---------- T8. 물음은 막지 않고, 그 앞에서 앞 명령이 바꾼 파일을 센다 ----------
new_repo ask; cd "$R" || exit 1
start; hook gate-bash "$(call Bash q1 "" "$(sh_in 'make build')")" >/dev/null; printf 'q\n' >> src/a.txt
denied "$(hook gate-any "$(call PickTool q2 "" '{"questions":[]}')")" && bad "T8 물음을 막았다" || ok "T8 셸 명령이 파일을 바꾼 뒤의 물음도 막지 않는다"
eq "T8 물음 앞에서 앞 명령이 바꾼 파일을 센다" "$R/src/a.txt" "$(cat "$S/mine" 2>/dev/null)"

echo; echo "통과 $pass · 실패 $failc"
[[ "$failc" == 0 ]]
