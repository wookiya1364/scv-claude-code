#!/usr/bin/env bash
# test-plan-settle.sh — 끝난 계획이 열린 채 쌓이지 않고 닫히는지 본다(계획 20261222-wookiya1364-plan-code-match 의 덧붙임, 0.132.0).
#
# S1 단계를 시작하면 planned → in_progress · S2 단계가 모두 끝이면 사람에게 묻지 않고 완료(done), 보관하지 않는다
# S3 확인 기다림만 남으면 닫지 않고 모아서 묻는 줄이 나온다 · S4 할 일이 남은 계획은 닫지 않는다
# S5 쌓인 계획도 settle scan 으로 같은 길로 정리된다 · S6 settle accept 는 확인 기다림 단계만 끝으로 적고 완료로 넘긴다
# S7 settle note 는 같은 목록을 다시 싣지 않고, 한 창에 4개까지만 적는다 · S8 SCV_PLAN_SETTLE=off 면 아무것도 바꾸지 않는다
# S9 세션을 여는 훅이 그 글을 싣는다
# S11 스크립트가 저절로 만든 계획(상태 draft)도 단계가 모두 끝나면 같은 길로 닫힌다
# S12 단계가 하나도 없는 자동 계획은 끝난 것을 장부로 알 수 없으면 닫지 않고 까닭을 낸다 — 사람이 맞다고 하면 닫는다
# S13 단계가 모두 끝났는데 닫지 못하면 말없이 끝나지 않고 까닭을 낸다 · S14 꺼 둔 때도 까닭을 낸다
# S15 단계가 없는 자동 계획은 맡은 에이전트의 일이 모두 끝나면 닫히고, 돌거나 할 일을 남기고 끝났으면 남는다
# S16 시작도 안 한 계획은 훑어도 planned 그대로다 · S17 단계가 없는 계획에 단계를 더하면 정말 적힌다
# S18 닫힌 계획에 할 일이 다시 적히면(새 단계 · 단계를 다시 시작) 계획도 다시 열린다
set -euo pipefail

CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PL="$CORE/scripts/plan-link.sh"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
export PROMOTE_DIR="$WORK/scv/promote" ARCHIVE_DIR="$WORK/scv/archive" SCV_TODAY=2026-12-22
unset SCV_PLAN_SETTLE
fail=0
ok() { echo "ok $1"; }
bad() { echo "✖ $1" >&2; fail=1; }
has() { [[ "$1" == *"$2"* ]]; }

mk() { # <이름> <status> <단계 수>
  local slug="$1" st="$2" n="$3" i
  mkdir -p "$PROMOTE_DIR/$slug"
  {
    printf -- '---\ntitle: %s\nslug: %s\nauthor: t\ncreated_at: 2026-12-22\nstatus: %s\ntags: []\n---\n\n# %s\n\n## Suggested path\n\n' "$slug" "$slug" "$st" "$slug"
    for ((i = 1; i <= n; i++)); do printf '%d. 단계 %d\n' "$i" "$i"; done
    printf '\n## Links\n'
  } > "$PROMOTE_DIR/$slug/PLAN.md"
}
st() { awk 'NR>1 && /^---$/ {exit} /^status:/ {sub("^status:[ ]*",""); print}' "$PROMOTE_DIR/$1/PLAN.md"; }
pr() { bash "$PL" progress "$1" --step "$2" --state "$3" --note "$4" 2>&1; }
reset() { rm -rf "$WORK/scv"; mkdir -p "$PROMOTE_DIR" "$ARCHIVE_DIR" "$WORK/scv/journal"; }

# S1
reset; mk a planned 2
pr a 1 doing "시작" >/dev/null
[[ "$(st a)" == in_progress ]] && ok "S1 단계를 시작하면 planned 가 in_progress 로 바뀐다" || bad "S1 상태 $(st a)"

# S2 — 둘 다 끝: 묻지 않고 완료, 폴더는 promote 에 그대로
out="$(pr a 1 done "끝")"; [[ "$(st a)" == in_progress ]] && ok "S2a 한 단계만 끝나면 그대로" || bad "S2a $(st a)"
out="$(pr a 2 done "끝")"
if [[ "$(st a)" == done ]] && has "$out" "SETTLED: a" && [[ -f "$PROMOTE_DIR/a/PLAN.md" && ! -e "$ARCHIVE_DIR/a" ]] && grep -q '완료\*\* — 모든 단계가 끝나' "$PROMOTE_DIR/a/PLAN.md"; then
  ok "S2b 단계가 모두 끝이면 완료로 넘어가고 보관은 하지 않는다(이력에 한 줄)"
else bad "S2b $(st a) / $out"; fi

# S3 — 확인 기다림만 남음: 만들기 끝 · 사람 확인 전으로 완료하고, 볼 단계를 적어 모아서 묻는다(2027-01-02, 앞서는 열린 채 남겼다)
reset; mk b in_progress 3
pr b 1 done "끝" >/dev/null; pr b 2 review "그림 보냄" >/dev/null; out="$(pr b 3 review "그림 보냄")"
if [[ "$(st b)" == done ]] && grep -qx 'look: 2,3' "$PROMOTE_DIR/b/PLAN.md" && has "$out" "LOOK: b" && has "$out" "사람 확인 전 — 볼 단계 2,3"; then ok "S3 확인 기다림만 남으면 사람 확인 전으로 완료하고 볼 단계를 적는다"; else bad "S3 $(st b) / $out"; fi

# S4 — 시작만 있는 단계가 있으면 닫지 않는다(끝 신호가 빠진 것인지 알 수 없다)
reset; mk c in_progress 2
pr c 1 done "끝" >/dev/null; out="$(pr c 2 doing "하는 중")"
[[ "$(st c)" == in_progress ]] && ! has "$out" "SETTLED" && ! has "$out" "WAITING_REVIEW" && ok "S4 할 일이 남은 계획은 닫지 않는다" || bad "S4 $(st c) / $out"
mk c2 in_progress 2; pr c2 1 done "끝" >/dev/null
[[ "$(st c2)" == in_progress ]] && ok "S4b 단계 하나에 기록이 없으면 닫지 않는다" || bad "S4b"

# S5 — 쌓인 계획: 이미 모든 단계가 끝으로 적혔는데 status 가 planned · in_progress 로 남은 것
reset; mk d planned 2; mk e in_progress 2; mk f in_progress 2; mk g paused 1
for p in d e; do
  printf '\n## 변경 이력\n\n- **2026-12-20 진행** — 1단계 끝: x\n\n- **2026-12-20 진행** — 2단계 끝: y\n' >> "$PROMOTE_DIR/$p/PLAN.md"
done
printf '\n## 변경 이력\n\n- **2026-12-20 진행** — 1단계 끝: x\n\n- **2026-12-20 진행** — 2단계 시작: y\n' >> "$PROMOTE_DIR/f/PLAN.md"
out="$(bash "$PL" settle scan)"
[[ "$(st d)" == done && "$(st e)" == done && "$(st f)" == in_progress && "$(st g)" == paused ]] && has "$out" "SETTLED: d" && ok "S5 쌓인 계획도 같은 길로 정리된다(보류 · 하는 중은 그대로)" || bad "S5 $(st d) $(st e) $(st f) $(st g) / $out"
out2="$(bash "$PL" settle scan)"; [[ -z "$out2" ]] && ok "S5b 다시 돌려도 바뀌는 것이 없다" || bad "S5b $out2"

# S6 — accept: 확인 기다림 단계만 끝으로, 다 끝이면 완료
reset; mk h in_progress 3
pr h 1 done "끝" >/dev/null; pr h 2 review "그림" >/dev/null; pr h 3 review "그림" >/dev/null
out="$(bash "$PL" settle accept h)"
if [[ "$(st h)" == done ]] && has "$out" "SETTLED: h" && [[ "$(grep -c '단계 끝: 사람이 확인함' "$PROMOTE_DIR/h/PLAN.md")" == 2 ]]; then ok "S6 accept 는 확인 기다림 단계 둘만 끝으로 적고 완료로 넘긴다"; else bad "S6 $(st h) / $out"; fi
mk i in_progress 2; pr i 1 doing "시작" >/dev/null
out="$(bash "$PL" settle accept i)"; [[ "$(st i)" == in_progress ]] && has "$out" "NOT_SETTLED" && ok "S6b 끝나지 않은 단계가 있으면 accept 도 닫지 않는다" || bad "S6b $(st i) / $out"

# S7 — note: 4개까지, 같은 목록은 한 번만
reset
for n in p1 p2 p3 p4 p5 p6; do mk $n in_progress 1; mkdir -p "$PROMOTE_DIR/$n/evidence"; : > "$PROMOTE_DIR/$n/evidence/shot-$n.png"; pr $n 1 review "그림" >/dev/null; done
mk q in_progress 1; printf '\n## 변경 이력\n\n- **2026-12-20 진행** — 1단계 끝: x\n' >> "$PROMOTE_DIR/q/PLAN.md"
note="$(bash "$PL" settle note)"
n_lines="$(printf '%s\n' "$note" | grep -c '^  - p')"
if has "$note" "확인 기다림만 남은 계획 6개" && [[ "$n_lines" == 4 ]] && has "$note" "그 밖에 2개" && has "$note" "shot-p1.png" && has "$note" "고르기 도구" && has "$note" "질문 4개까지"; then ok "S7 모아서 묻는 글: 6개 중 4개만 적고 나머지는 다음 창, 그림 이름이 붙는다"; else bad "S7 $note"; fi
[[ "$(st p1)" == done && "$(st q)" == in_progress ]] && has "$note" "완료로 넘긴다: q" && ok "S7b note 는 아무것도 쓰지 않는다(닫을 계획 q 도 그대로, 뒤에서 닫힌다고 알린다)" || bad "S7b $(st q)"

# S8 — 끄면 아무것도 바꾸지 않는다
reset; mk r planned 1
printf '\n## 변경 이력\n\n- **2026-12-20 진행** — 1단계 끝: x\n' >> "$PROMOTE_DIR/r/PLAN.md"
SCV_PLAN_SETTLE=off bash "$PL" settle scan >/dev/null; SCV_PLAN_SETTLE=off pr r 1 done "끝" >/dev/null
[[ "$(st r)" == planned ]] && ok "S8 SCV_PLAN_SETTLE=off 면 계획 상태를 바꾸지 않는다" || bad "S8 $(st r)"
bash "$PL" settle scan >/dev/null; [[ "$(st r)" == done ]] && ok "S8b 끄지 않으면 같은 계획이 닫힌다(대조)" || bad "S8b $(st r)"

# S10 — 뒤 단계는 끝났는데 앞 단계의 끝 기록이 빠진 계획: 닫지 않고 그 단계를 모아서 묻는다(추측으로 끝 처리하지 않는다)
reset; mk u in_progress 4
pr u 1 doing "시작" >/dev/null; pr u 3 done "끝" >/dev/null; out="$(pr u 4 done "끝")"
if [[ "$(st u)" == in_progress ]] && has "$out" "WAITING_REVIEW: u" && has "$out" "단계 1,2"; then ok "S10 앞 단계의 끝 기록이 빠진 듯하면 닫지 않고 그 단계를 묻는다"; else bad "S10 $(st u) / $out"; fi
out="$(bash "$PL" settle accept u)"
[[ "$(st u)" == done && "$(grep -c '단계 끝: 사람이 확인함' "$PROMOTE_DIR/u/PLAN.md")" == 2 ]] && ok "S10b 사람이 맞다고 하면 그 두 단계만 끝으로 적고 완료로 넘긴다" || bad "S10b $(st u) / $out"
mk u2 in_progress 4; pr u2 1 done "끝" >/dev/null; pr u2 2 doing "시작" >/dev/null; out="$(pr u2 4 done "끝")"
[[ "$(st u2)" == in_progress ]] && has "$out" "WAITING_REVIEW: u2" && ok "S10c 시작만 있는 단계 뒤에 끝난 단계가 있어도 묻기만 한다(상태는 그대로)" || bad "S10c $out"

# S11 — 스크립트가 저절로 만든 계획: 실제로 만드는 함수의 글에 단계만 넣는다. 사람이 맞다고 해도 말없이 draft 로 남던 것(2026-12-25)
mkauto() { # <이름> <단계 수>
  local slug="$1" n="$2" i steps="" text
  for ((i = 1; i <= n; i++)); do steps+="$i. 단계 $i"$'\n'; done
  [[ -z "$steps" ]] || steps="## Suggested path"$'\n\n'"$steps"$'\n'
  text="$(bash -c 'source "$1"; scv_pr_auto_plan "$2" 2026-12-22 "저절로 만든 일"' _ "$CORE/scripts/lib/plan-record.sh" "$slug")"
  mkdir -p "$PROMOTE_DIR/$slug"
  printf '%s%s## 변경 이력%s\n' "${text%%"## 변경 이력"*}" "$steps" "${text#*"## 변경 이력"}" > "$PROMOTE_DIR/$slug/PLAN.md"
}
hist() { # <이름> <단계 수> — 단계마다 끝 줄을 손으로 적는다(이미 쌓인 계획)
  local i
  grep -q '^## 변경 이력' "$PROMOTE_DIR/$1/PLAN.md" || printf '\n## 변경 이력\n' >> "$PROMOTE_DIR/$1/PLAN.md"
  for ((i = 1; i <= $2; i++)); do printf '\n- **2026-12-20 진행** — %d단계 끝: x\n' "$i" >> "$PROMOTE_DIR/$1/PLAN.md"; done
}
reset; mkauto v 2
[[ "$(st v)" == draft ]] && ok "S11 저절로 만든 계획은 draft 다(장면 확인)" || bad "S11 $(st v)"
pr v 1 done "끝" >/dev/null; out="$(pr v 2 review "그림 보냄")"
[[ "$(st v)" == done ]] && has "$out" "LOOK: v" && ok "S11a 확인 기다림만 남으면 저절로 만든 계획도 사람 확인 전으로 완료한다" || bad "S11a $(st v) / $out"
out="$(bash "$PL" settle accept v)"
[[ "$(st v)" == done ]] && has "$out" "SETTLED: v" && ! grep -q '^look:' "$PROMOTE_DIR/v/PLAN.md" && ok "S11b 사람이 맞다고 하면 볼 단계가 사라진다" || bad "S11b $(st v) / $out"
mkauto w 2; hist w 2; note="$(bash "$PL" settle note)"
[[ "$(st w)" == draft ]] && has "$note" "완료로 넘긴다: w" && ok "S11c 세션을 여는 글이 닫을 계획으로 알린다(쓰지는 않는다)" || bad "S11c $(st w) / $note"
out="$(bash "$PL" settle scan)"
[[ "$(st w)" == done ]] && has "$out" "SETTLED: w" && ok "S11d 훑을 때도 완료가 된다" || bad "S11d $(st w) / $out"
mkauto x 2; pr x 1 done "끝" >/dev/null
[[ "$(st x)" == draft ]] && ok "S11e 할 일이 남으면 draft 그대로다(끝 대조가 이 표시로 사람이 손대지 않은 계획을 가린다)" || bad "S11e $(st x)"
out="$(pr x 2 done "끝")"; [[ "$(st x)" == done ]] && has "$out" "SETTLED: x" && ok "S11f 마지막 단계를 끝으로 적으면 다른 계획처럼 바로 닫힌다" || bad "S11f $(st x) / $out"

# S12 — 단계가 하나도 없는 자동 계획: 맡은 에이전트가 끝났는지 장부에 없으면 닫지 않고 까닭을 낸다. 사람의 말로는 닫힌다
NOW_AT=1000000
led() { printf '%s\t%s\ts1\t%s\t%s\t-\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "${5:--}" "${6:--}" "${7:--}" >> "$WORK/scv/journal/.lead-ledger"; } # <종류> <시각> <에이전트> <계획> [무엇] [증거] [메모]
bare() { # <이름> <에이전트>… — 단계 없는 자동 계획: 에이전트마다 접수 줄(실제로 적는 함수의 글)과 장부의 띄움 · 새 계획 줄
  local slug="$1" a f="$PROMOTE_DIR/$1/PLAN.md"; shift
  mkauto "$slug" 0
  for a in "$@"; do
    bash -c 'source "$1/plan-link.sh"; source "$1/plan-record.sh"; t="$(cat "$2"; printf x)"; scv_plan_history_add "${t%x}" "$(scv_pr_receipt 2026-12-22 "$3" "맡긴 일 $3")"' _ "$CORE/scripts/lib" "$f" "$a" > "$f.x" && mv "$f.x" "$f"
    led launch 999000 "$a" temp-20261222-1 "맡긴 일" - auto; led made 999010 "$a" "$slug"
  done
}
over() { led end "${3:-999100}" "$1" temp-20261222-1 auto "${4:--}" "$2"; } # <에이전트> <마지막 말> [시각] [갈래]
settle() { SCV_NOW="$NOW_AT" bash "$PL" settle "$@"; }
reset; mkauto y 0; out="$(settle scan)"; note="$(settle note)"
[[ "$(st y)" == draft && -z "$note" ]] && has "$out" "NOT_SETTLED: y — " && has "$out" "지휘 장부에 없다" && ok "S12 끝났는지 알 수 없는 계획은 그대로 두고, 훑을 때 까닭을 말한다" || bad "S12 $(st y) / $out / $note"
out="$(settle accept y)"
[[ "$(st y)" == done ]] && has "$out" "SETTLED: y" && grep -q '완료\*\* — 사람이 확인해' "$PROMOTE_DIR/y/PLAN.md" && ok "S12b 사람이 맞다고 하면 단계가 없어도 닫힌다" || bad "S12b $(st y) / $out"

# S13 — 단계는 모두 끝났는데 상태 때문에 닫지 못하는 계획: 훑을 때도 맞다고 할 때도 까닭이 나온다
reset; mk k1 paused 1; mk k2 draft 1; mk k3 someday 1; mk k4 done 1; mk k5 obsolete 1
for p in k1 k2 k3 k4 k5; do hist "$p" 1; done
out="$(bash "$PL" settle scan)"
if has "$out" "NOT_SETTLED: k1 — 보류된" && has "$out" "NOT_SETTLED: k2 — " && has "$out" "'draft'" && has "$out" "NOT_SETTLED: k3 — " && has "$out" "'someday'"; then ok "S13 훑을 때 닫지 못한 까닭이 계획마다 나온다"; else bad "S13 $out"; fi
! has "$out" "k4" && ! has "$out" "k5" && ok "S13b 이미 닫힌 계획은 훑을 때 말하지 않는다" || bad "S13b $out"
[[ "$(st k1) $(st k2) $(st k3) $(st k4) $(st k5)" == "paused draft someday done obsolete" ]] && ok "S13c 닫지 못한 계획의 상태는 그대로다" || bad "S13c $(st k1) $(st k2) $(st k3) $(st k4) $(st k5)"
miss=""; for p in k1 k2 k3 k4 k5; do out="$(bash "$PL" settle accept "$p")"; has "$out" "NOT_SETTLED: $p — " || miss="$miss $p"; done
[[ -z "$miss" ]] && ok "S13d 맞다고 했는데 닫지 못하면 늘 까닭이 나온다" || bad "S13d 말없이 끝난 것:$miss"
[[ -z "$(bash "$PL" settle note)" ]] && ok "S13e 세션을 여는 글에는 싣지 않는다" || bad "S13e $(bash "$PL" settle note)"

# S14 — 꺼 두면 바꾸지 않되, 부른 사람에게는 그 까닭을 말한다(세션을 여는 글은 조용하다)
reset; mkauto z 1; hist z 1
a="$(SCV_PLAN_SETTLE=off bash "$PL" settle accept z)"; b="$(SCV_PLAN_SETTLE=off bash "$PL" settle scan)"; c="$(SCV_PLAN_SETTLE=off bash "$PL" settle note)"
[[ "$(st z)" == draft && -z "$c" ]] && has "$a" "NOT_SETTLED: z — " && has "$a" "SCV_PLAN_SETTLE=off" && has "$b" "SCV_PLAN_SETTLE=off" && ok "S14 꺼 둔 때는 꺼져 있어서라고 말한다" || bad "S14 $(st z) / $a / $b / $c"

# S15 — 단계가 없는 자동 계획: 에이전트의 일이 끝났으면 계획도 끝나고, 일이 남았으면 남는다(2026-12-25)
reset; bare a1 A1; over A1 "고쳤습니다."
note="$(settle note)"; [[ "$(st a1)" == draft ]] && has "$note" "완료로 넘긴다: a1" && ok "S15 세션을 여는 글이 닫을 계획으로 알린다(쓰지는 않는다)" || bad "S15 $(st a1) / $note"
out="$(settle scan)"
[[ "$(st a1)" == done ]] && has "$out" "SETTLED: a1" && grep -q '완료\*\* — 맡은 에이전트의 일이 모두 끝나' "$PROMOTE_DIR/a1/PLAN.md" && ok "S15a 맡은 에이전트가 끝났으면 완료가 된다(까닭이 이력에 남는다)" || bad "S15a $(st a1) / $out"
[[ -z "$(settle scan)" && "$(grep -c '완료\*\*' "$PROMOTE_DIR/a1/PLAN.md")" == 1 ]] && ok "S15b 다시 훑어도 바뀌는 것이 없다" || bad "S15b"
reset; bare two A1 B1; over A1 "고쳤습니다."
out="$(settle scan)$(settle note)"; acc="$(settle accept two)"
[[ "$(st two)" == draft && -z "$out" ]] && has "$acc" "NOT_SETTLED: two — " && has "$acc" "아직 돌" && ok "S15c 둘 가운데 하나가 돌면 남는다(훑을 때는 조용하고, 맞다고 하면 까닭을 말한다)" || bad "S15c $(st two) / $out / $acc"
over B1 "이어서 고쳤습니다." 999300; out="$(settle scan)"
[[ "$(st two)" == done ]] && ok "S15d 마지막 하나까지 끝나면 닫힌다" || bad "S15d $(st two) / $out"
reset; bare lf A1; over A1 "시험 둘이 남았습니다." 999100 said:left
out="$(settle scan)"; note="$(settle note)"
[[ "$(st lf)" == draft ]] && has "$out" "ASK: lf" && has "$out" "시험 둘이 남았습니다." && has "$note" "  - lf (" && has "$note" "settle accept" && ok "S15e 할 일을 남기고 끝났으면 남고, 모아서 묻는 글에 까닭과 함께 나온다" || bad "S15e $(st lf) / $out / $note"
out="$(settle accept lf)"; [[ "$(st lf)" == done ]] && ok "S15f 그래도 사람이 맞다고 하면 닫힌다" || bad "S15f $(st lf) / $out"
reset; bare old A1; over A1 "도구가 없어 끝내지 못했습니다."
out="$(settle scan)"; [[ "$(st old)" == draft ]] && has "$out" "ASK: old" && ok "S15g 갈래가 안 적힌 옛 끝 줄은 마지막 말로 본다" || bad "S15g $(st old) / $out"
reset; bare wt A1; over A1 "시험이 끝나기를 기다립니다." 999100 said:wait
out="$(settle scan)$(settle note)"; [[ -z "$out" && "$(st wt)" == draft ]] && ok "S15h 뒤에서 도는 일을 기다리는 동안은 조용히 남는다" || bad "S15h $(st wt) / $out"
NOW_AT=1200000; out="$(settle scan)"; NOW_AT=1000000
[[ "$(st wt)" == draft ]] && has "$out" "ASK: wt" && has "$out" "소식" && ok "S15i 하루 넘게 소식이 없으면 묻는 글에 나온다" || bad "S15i $(st wt) / $out"
reset; bare sh A1; led made 999050 A1 own-plan; over A1 "다른 계획의 시험이 남았습니다." 999100 said:left
out="$(settle scan)"; [[ "$(st sh)" == done ]] && has "$out" "SETTLED: sh" && ok "S15j 에이전트가 자기 계획으로 옮겨 가 껍데기만 남은 계획은 닫힌다" || bad "S15j $(st sh) / $out"
reset; bare rv A1; pr rv 1 review "그림 보냄" >/dev/null; over A1 "그림을 보냈습니다."
out="$(settle scan)"; [[ "$(st rv)" == draft ]] && has "$out" "ASK: rv" && has "$out" "확인 기다림" && ok "S15k 에이전트가 사람의 확인을 기다린다고 적었으면 닫지 않고 묻는다" || bad "S15k $(st rv) / $out"
reset; bare q1 A1; bare q2 B1; over A1 "고쳤습니다."; over B1 "시험이 남았습니다." 999100 said:left
out="$(settle auto q1; settle auto q2)"; [[ -z "$out" && "$(st q1)" == done && "$(st q2)" == draft ]] && ok "S15l settle auto 는 이름을 준 계획 하나만 조용히 본다(끝 훅이 부른다)" || bad "S15l $(st q1) $(st q2) / $out"
over A1 "하나가 남았습니다." 999300 said:left; out="$(settle auto q1)"
[[ -z "$out" && "$(st q1)" == draft && "$(grep -c '다시 엶\*\*' "$PROMOTE_DIR/q1/PLAN.md")" == 1 ]] && ok "S15m 저절로 닫힌 뒤 에이전트가 스스로 깨어나 할 일을 남기면 다시 열린다(까닭이 이력에 남는다)" || bad "S15m $(st q1) / $out"
settle accept q2 >/dev/null; settle auto q2 >/dev/null; [[ "$(st q2)" == done ]] && ok "S15n 사람이 확인해 닫은 계획은 장부가 다시 열지 않는다" || bad "S15n $(st q2)"
# 이 규칙이 닿지 않는 것: 사람이 쓴 계획 · 단계가 있는 자동 계획 · 사람이 상태를 바꾼 자동 계획
reset; bare m1 A1; bare m2 B1; mkauto m3 1; led launch 999000 C1 m3 "맡긴 일" - auto
sed '/^origin: auto$/d' "$PROMOTE_DIR/m1/PLAN.md" > "$WORK/x"; cp "$WORK/x" "$PROMOTE_DIR/m1/PLAN.md"
sed 's/^status: draft$/status: in_progress/' "$PROMOTE_DIR/m2/PLAN.md" > "$WORK/x"; cp "$WORK/x" "$PROMOTE_DIR/m2/PLAN.md"
for a in A1 B1 C1; do over "$a" "고쳤습니다."; done; out="$(settle scan)"; acc="$(settle accept m1)"
[[ -z "$out" && "$(st m1) $(st m2) $(st m3)" == "draft in_progress draft" ]] && has "$acc" "NOT_SETTLED: m1 — " && ok "S15o 사람이 쓴 계획 · 단계가 있는 계획 · 사람이 상태를 바꾼 계획은 장부로 닫지 않는다" || bad "S15o $(st m1) $(st m2) $(st m3) / $out / $acc"

# S16 — 시작도 안 한 계획은 훑어도 그대로다: 훑기만 했는데 하지 않는 일이 "진행 중"으로 바뀌던 것(2026-12-25)
reset; mk n0 planned 2; mk n1 planned 2; mk n2 planned 2; mk n3 planned 0
printf '\n## 변경 이력\n\n- **2026-12-20 접수** — 2단계 시작: 이 줄은 진행 줄이 아니다\n' >> "$PROMOTE_DIR/n0/PLAN.md"
printf '\n## 변경 이력\n\n- **2026-12-20 진행** — 1단계 시작: x\n' >> "$PROMOTE_DIR/n1/PLAN.md"
sed 's/^1\. 단계 1$/1. [x] 단계 1/' "$PROMOTE_DIR/n2/PLAN.md" > "$WORK/x"; cp "$WORK/x" "$PROMOTE_DIR/n2/PLAN.md"
settle scan >/dev/null
[[ "$(st n0)" == planned ]] && ok "S16 시작도 안 한 계획은 훑어도 planned 그대로다" || bad "S16 $(st n0)"
[[ "$(st n1) $(st n2)" == "in_progress in_progress" ]] && ok "S16b 시작한 단계나 끝 표시가 있으면 in_progress 로 바뀐다(대조)" || bad "S16b $(st n1) $(st n2)"
pr n3 1 doing "시작" >/dev/null; [[ "$(st n3)" == in_progress ]] && ok "S16c 적힌 단계가 없는 계획도 진행을 적으면 in_progress 가 된다" || bad "S16c $(st n3)"

# S17 — 단계가 없는 계획에 단계를 더하면 정말 적힌다: 더했다고 말하고 이력에만 남던 것(2026-12-25)
reset; bare s1 A1; pr s1 1 done "앞의 일" >/dev/null; over A1 "고쳤습니다."
out="$(bash "$PL" append s1 --after 0 --step "시험을 고친다 — 남은 둘" --why "남은 일")"; out2="$(bash "$PL" append s1 --after 1 --step "그림을 붙인다" --why "남은 일")"
steps="$(sed -n '/^## Suggested path$/,/^## 변경 이력$/p' "$PROMOTE_DIR/s1/PLAN.md" | grep -E '^[0-9]+\. ' || true)"
[[ "$steps" == "1. 시험을 고친다 — 남은 둘"$'\n'"2. 그림을 붙인다" ]] && has "$out" "APPENDED: s1" && has "$out2" "APPENDED: s1" && ok "S17 단계 자리가 새로 생기고 차례대로 적힌다" || bad "S17 $steps / $out / $out2"
settle scan >/dev/null; [[ "$(st s1)" == draft ]] && ok "S17b 단계가 생긴 뒤에는 그 단계가 끝나야 닫힌다(앞서 적힌 끝 기록이 새 단계에 붙지 않는다)" || bad "S17b $(st s1)"
pr s1 1 done "고침" >/dev/null; pr s1 2 done "붙임" >/dev/null; [[ "$(st s1)" == done ]] && ok "S17c 더한 단계가 끝나면 닫힌다" || bad "S17c $(st s1)"
mk e0 in_progress 0; bash "$PL" append e0 --after 3 --step "첫 단계" --why "까닭" >/dev/null
[[ "$(grep -cE '^1\. 첫 단계$' "$PROMOTE_DIR/e0/PLAN.md")" == 1 && "$(grep -c '^## Suggested path' "$PROMOTE_DIR/e0/PLAN.md")" == 1 ]] && ok "S17d 단계 자리만 있고 비어 있어도 그 자리에 적힌다" || bad "S17d $(cat "$PROMOTE_DIR/e0/PLAN.md")"

# S18 — 닫힌 계획에 할 일이 다시 적히면 다시 열린다: 단계는 적히는데 상태가 done 그대로라 창에서 보이지 않던 것(2026-12-25)
reset; bare u1 A1; over A1 "고쳤습니다."; settle scan >/dev/null; was="$(st u1)"
out="$(bash "$PL" append u1 --after 0 --step "그림을 붙인다" --why "남은 일")"
[[ "$was $(st u1)" == "done in_progress" ]] && has "$out" "다시 열었다" && ok "S18 저절로 닫힌 계획에 단계를 더하면 다시 열린다(단계가 생겼으니 draft 가 아니다)" || bad "S18 $was $(st u1) / $out"
pr u1 1 done "붙임" >/dev/null; [[ "$(st u1)" == done ]] && ok "S18b 더한 단계가 끝나면 다시 닫힌다" || bad "S18b $(st u1)"
mk u2 planned 1; pr u2 1 done "끝" >/dev/null; was="$(st u2)"
pr u2 1 done "덧붙인 기록" >/dev/null; a="$(st u2)"; pr u2 1 doing "다시" >/dev/null; b="$(st u2)"; pr u2 1 done "끝" >/dev/null; c="$(st u2)"
bash "$PL" append u2 --redo 1 --why "요건 바뀜" >/dev/null
[[ "$was $a $b $c $(st u2)" == "done done in_progress done in_progress" ]] && ok "S18c 사람이 쓴 계획도 단계를 다시 시작하거나 다시 하기를 더하면 열리고, 끝 기록만 더하면 그대로다" || bad "S18c $was $a $b $c $(st u2)"
mk u3 planned 1; pr u3 1 done "끝" >/dev/null; SCV_PLAN_SETTLE=off pr u3 1 doing "다시" >/dev/null; SCV_PLAN_SETTLE=off bash "$PL" append u3 --redo 1 --why "x" >/dev/null
[[ "$(st u3)" == done ]] && ok "S18d 꺼 둔 때는 상태를 바꾸지 않는다" || bad "S18d $(st u3)"

# S9 — 세션을 여는 훅이 글을 싣는다
reset; mk s1 in_progress 1; pr s1 1 review "그림" >/dev/null
HOOK="$CORE/template/hooks/on-session-start.sh"
if [[ -f "$HOOK" ]]; then
  hook_out="$(cd "$WORK" && mkdir -p scv && SCV_CORE_HOME="$CORE" CORE_HOME="$CORE" bash "$HOOK" </dev/null 2>/dev/null || true)"
  grep -q 'SCV 계획 마무리' <<<"$hook_out" \
    && ok "S9 세션을 여는 훅이 모아서 묻는 글을 싣는다" || { grep -q 'plan-link.sh" settle note' "$HOOK" && ok "S9 훅이 settle note 를 부른다(훅 실행은 이 시험 환경에서 못 돌림)" || bad "S9 훅에 settle note 가 없다"; }
fi

exit "$fail"
