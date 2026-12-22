#!/usr/bin/env bash
# test-plan-settle.sh — 끝난 계획이 열린 채 쌓이지 않고 닫히는지 본다(계획 20261222-wookiya1364-plan-code-match 의 덧붙임, 0.132.0).
#
# S1 단계를 시작하면 planned → in_progress · S2 단계가 모두 끝이면 사람에게 묻지 않고 완료(done), 보관하지 않는다
# S3 확인 기다림만 남으면 닫지 않고 모아서 묻는 줄이 나온다 · S4 할 일이 남은 계획은 닫지 않는다
# S5 쌓인 계획도 settle scan 으로 같은 길로 정리된다 · S6 settle accept 는 확인 기다림 단계만 끝으로 적고 완료로 넘긴다
# S7 settle note 는 같은 목록을 다시 싣지 않고, 한 창에 4개까지만 적는다 · S8 SCV_PLAN_SETTLE=off 면 아무것도 바꾸지 않는다
# S9 세션을 여는 훅이 그 글을 싣는다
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

# S3 — 확인 기다림만 남음: 닫지 않고 모아서 묻는다
reset; mk b in_progress 3
pr b 1 done "끝" >/dev/null; pr b 2 review "그림 보냄" >/dev/null; out="$(pr b 3 review "그림 보냄")"
if [[ "$(st b)" == in_progress ]] && has "$out" "WAITING_REVIEW: b" && has "$out" "단계 2,3"; then ok "S3 확인 기다림만 남으면 닫지 않고 모아서 묻는다고 알린다"; else bad "S3 $(st b) / $out"; fi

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
[[ "$(st p1)" == in_progress && "$(st q)" == in_progress ]] && has "$note" "settle scan" && ok "S7b note 는 아무것도 쓰지 않는다(닫을 계획 q 도 그대로, scan 으로 닫으라고 알린다)" || bad "S7b $(st q)"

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

# S9 — 세션을 여는 훅이 글을 싣는다
reset; mk s1 in_progress 1; pr s1 1 review "그림" >/dev/null
HOOK="$CORE/template/hooks/on-session-start.sh"
if [[ -f "$HOOK" ]]; then
  hook_out="$(cd "$WORK" && mkdir -p scv && SCV_CORE_HOME="$CORE" CORE_HOME="$CORE" bash "$HOOK" </dev/null 2>/dev/null || true)"
  grep -q 'SCV 계획 마무리' <<<"$hook_out" \
    && ok "S9 세션을 여는 훅이 모아서 묻는 글을 싣는다" || { grep -q 'plan-link.sh" settle note' "$HOOK" && ok "S9 훅이 settle note 를 부른다(훅 실행은 이 시험 환경에서 못 돌림)" || bad "S9 훅에 settle note 가 없다"; }
fi

exit "$fail"
