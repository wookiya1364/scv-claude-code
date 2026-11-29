#!/usr/bin/env bash
# lib/dead-code.sh — 안 쓰게 된 코드와 낡은 시험을 찾는 검사의 순수부 (0.107.0+, 계획 20261129-wookiya1364-one-shot-loop).
# 효과(git 읽기 · 파일 찾기 · 출력 · 종료 코드)는 scripts/dead-code.sh.
#
#   scv_dead_is_test <경로>                       → 1(시험 파일로 보이는 경로) | 0
#   scv_dead_refs <이름 줄들> <찾은 줄들>          → 이름마다 "이름<탭>쓰는 곳 수<탭>정의 수<탭>그 이름을 쓰는 시험 파일들(쉼표)<탭>정의가 있는 첫 파일"
#   scv_dead_callees <지워진 줄의 낱말들> <정의 줄의 낱말들> → 지워진 줄에서 불리던 이름 후보(둘 다에 있는 낱말, 언어의 예약어는 뺀다)
#   scv_dead_verdict <전에 있었나> <전의 수> <지금의 수> → used | old | plan-made
#   scv_dead_keep <이름> <남기는 목록>             → 그 이름을 남기는 이유(없으면 빈 값)
#   scv_finish_gate <안 쓰는 코드 수> <낡은 시험 수> <사전 검사 결과> → pass | 거절 이유 한 줄
#
# 왜: 계획이 끝난 뒤에도 부르는 곳이 없는 함수와, 없어진 함수를 부르는 시험이 남았다 — 찾는 검사가 없었고 규칙은 "지우기 전에 먼저
# 물어라"였다. 이름으로 찾는 어림이다: 이름을 글자로 조립해 부르거나 저장소 밖에서 부르는 함수는 안 쓰는 것으로 잡힐 수 있다 —
# 그런 이름은 남기는 목록(scv/core/dead-code.keep, "이름<탭>이유")에 적는다.
# 꺾쇠 글자는 쓰지 않는다 — 순수성 검사가 리다이렉션으로 본다.

# @pure
# 역할: 경로가 시험 파일로 보이는지 1 또는 0 으로 낸다 — 시험 폴더 안이거나 파일 이름이 시험 꼴일 때
# 종류: 판정/dead
# 예: "core/tests/test-a.sh" → "1"
# 예: "src/a.test.ts" → "1"
# 예: "pkg/a_test.go" → "1"
# 예: "tests/unit/a.py" → "1"
# 예: "e2e/login.spec.ts" → "1"
# 예: "src/latest.ts" → "0"
# 예: "core/scripts/a.sh" → "0"
scv_dead_is_test() {
  local p="/${1:-}" b
  b="${p##*/}"
  case "$p" in */test/*|*/tests/*|*/__tests__/*|*/spec/*|*/specs/*|*/e2e/*) printf '1'; return 0 ;; esac
  case "$b" in test-*|test_*|*_test.*|*.test.*|*.spec.*|*-test.*) printf '1'; return 0 ;; esac
  printf '0'
}

# 찾은 줄들을 한 번 훑어 이름마다 센다. 첫 묶음(\036 한 글자 줄 앞)은 이름들, 뒤는 "경로<탭>줄 글".
# 세지 않는 줄: 주석 줄(#, //, *, /*, --, ; 로 시작), 그 이름의 정의 줄. 시험 파일의 줄은 쓰는 곳으로 세지 않고 시험 파일 목록에만 넣는다.
_SCV_DEAD_AWK='
function esc(s,   r) { r = s; gsub(/[][\\.^$*+?(){}|]/, "\\\\&", r); return r }
function is_test(p,   b) {
  p = "/" p; b = p; sub(/^.*\//, "", b)
  if (p ~ /\/(tests?|__tests__|specs?|e2e)\//) return 1
  if (b ~ /^test[-_]/ || b ~ /_test\./ || b ~ /\.test\./ || b ~ /\.spec\./ || b ~ /-test\./) return 1
  return 0
}
part == 0 && $0 == "\036" { part = 1; next }
part == 0 { if ($0 != "" && !($0 in seen)) { seen[$0] = 1; names[++n] = $0; e = esc($0); word[$0] = "(^|[^A-Za-z0-9_$])" e "([^A-Za-z0-9_$]|$)"
    def[$0] = "(^|[^A-Za-z0-9_$])(" e "[ \t]*\\(\\)|function[ \t]+\\*?[ \t]*" e "([^A-Za-z0-9_$]|$)|(const|let|var)[ \t]+" e "[ \t]*[:=]|def[ \t]+" e "[ \t]*\\(|func[ \t]+(\\([^)]*\\)[ \t]*)?" e "[ \t]*[(\\[]|fn[ \t]+" e "([^A-Za-z0-9_]|$))" }
  next }
{
  tab = index($0, "\t"); if (tab == 0) next
  path = substr($0, 1, tab - 1); text = substr($0, tab + 1)
  t = text; sub(/^[ \t]+/, "", t)
  if (t ~ /^(#|\/\/|\*|\/\*|--|;)/) next
  tst = is_test(path)
  for (i = 1; i <= n; i++) {
    nm = names[i]
    if (index(text, nm) == 0) continue
    if (text !~ word[nm]) continue
    if (text ~ def[nm]) { defs[nm]++; if (!(nm in dpath) && !tst) dpath[nm] = path; continue }
    if (tst) { if (!((nm, path) in tseen)) { tseen[nm, path] = 1; tests[nm] = (tests[nm] == "" ? path : tests[nm] "," path) } }
    else uses[nm]++
  }
}
END { for (i = 1; i <= n; i++) printf "%s\t%d\t%d\t%s\t%s\n", names[i], uses[names[i]] + 0, defs[names[i]] + 0, tests[names[i]], dpath[names[i]] }'

# @deterministic
# 역할: 찾은 줄들에서 이름마다 쓰는 곳 수 · 정의 수 · 그 이름을 쓰는 시험 파일을 센다 — 주석 줄과 정의 줄은 세지 않고, 시험 파일의 줄은 쓰는 곳으로 치지 않는다
# 종류: 세기/dead
# 예: $'a\nb' $'x.sh\ta() {\nx.sh\t  b 1\ny.sh\ta 2\ntests/test-x.sh\tb 3\nx.sh\t# a 는 주석' → $'a\t1\t1\t\tx.sh\nb\t1\t0\ttests/test-x.sh\t'
# 예: "f" $'x.sh\tf() { :; }\ntests/test-x.sh\tf 1' → $'f\t0\t1\ttests/test-x.sh\tx.sh'
# 예: "" "x.sh"$'\t'"a" → ""
# <이름들(줄마다 하나)> <찾은 줄들 "경로<탭>줄 글"> → 이름마다 한 줄. 줄들을 한 번만 훑는다(이름 수 × 줄 수의 비교는 그 안에서 한다).
scv_dead_refs() {
  local names="${1:-}" lines="${2:-}"
  [[ -n "$names" ]] || return 0
  printf '%s\n\036\n%s\n' "$names" "$lines" | LC_ALL=C awk "$_SCV_DEAD_AWK"
}

# @deterministic
# 역할: 지워진 줄의 낱말 가운데 정의 줄에도 나오는 것만 고른다 — 지워진 줄에서 불리던 함수 이름의 후보. 언어의 예약어와 두 글자 안 되는 낱말은 뺀다
# 종류: 고르기/dead
# 예: $'bb\necho\nif\nzz' $'aa\nbb\nfunction\nzz' → $'bb\nzz'
# 예: "" "a" → ""
# <지워진 줄의 낱말들(정렬됨, 줄마다 하나)> <정의로 보이는 줄의 낱말들(정렬됨)> → 둘 다에 있는 낱말. 후보일 뿐이다 — 정말 정의가 있는지는 세는 함수가 본다.
scv_dead_callees() {
  local gone="${1:-}" defs="${2:-}"
  [[ -n "$gone" && -n "$defs" ]] || return 0
  printf '%s\n\036\n%s\n' "$defs" "$gone" | LC_ALL=C awk '
    BEGIN { split("function const let var def func fn export default async await return local declare readonly typeset if then else elif fi for while do done case esac in echo printf true false null undefined new class import from static public private pub mut self this type interface", k, " "); for (i in k) stop[k[i]] = 1 }
    part == 0 && $0 == "\036" { part = 1; next }
    part == 0 { d[$0] = 1; next }
    length($0) != 1 && ($0 in d) && !($0 in stop) && !($0 in seen) { seen[$0] = 1; print }'
}

# @pure
# 역할: 한 이름이 지금 쓰이는지, 안 쓰이면 이번 일 때문인지 전부터인지 가른다
# 종류: 판정/gate
# 예: 1 2 3 → "used"
# 예: 1 0 0 → "old"
# 예: 1 2 0 → "plan-made"
# 예: 0 0 0 → "plan-made"
# 예: 0 "" 1 → "used"
# <일을 시작하기 전에도 있던 이름인가 0|1> <그때 쓰는 곳 수> <지금 쓰는 곳 수> → used | old | plan-made.
# 지금 쓰는 곳이 있으면 used. 없는데 전부터 있었고 그때도 쓰는 곳이 없었으면 old(전부터 안 쓰임 — 막지 않는다). 그 밖은 plan-made:
# 이번 일이 부르는 곳을 없앴거나, 새로 만들고 부르지 않았다.
scv_dead_verdict() {
  local was="${1:-0}" before="${2:-0}" now="${3:-0}"
  [[ "$now" =~ ^[1-9][0-9]*$ ]] && { printf 'used'; return 0; }
  [[ "$was" == 1 && ! "$before" =~ ^[1-9][0-9]*$ ]] && { printf 'old'; return 0; }
  printf 'plan-made'
}

# @pure
# 역할: 남기는 목록에서 한 이름의 이유를 꺼낸다 — 줄 모양 "이름<탭>이유", # 줄과 이유 없는 줄은 건너뛴다
# 종류: 꺼내기/dead
# 예: "main" $'# 남기는 이름\nmain\t바깥에서 부른다\nx\t' → "바깥에서 부른다"
# 예: "x" $'main\t바깥에서 부른다\nx\t' → ""
# 예: "y" "" → ""
scv_dead_keep() {
  local want="${1:-}" list="${2:-}" n why
  [[ -n "$want" ]] || return 0
  while IFS=$'\t' read -r n why || [[ -n "$n" ]]; do
    [[ -z "$n" || "$n" == \#* ]] && continue
    [[ "$n" == "$want" && "$why" == *[![:space:]]* ]] && { printf '%s' "$why"; return 0; }
  done <<< "$list"
  return 0
}

# @pure
# 역할: 계획을 끝낼 때의 세 검사 결과로 보관해도 되는지 정한다 — 모두 깨끗하면 pass, 아니면 무엇이 남았는지 한 줄
# 종류: 판정/gate
# 예: 0 0 ok → "pass"
# 예: 2 0 ok → "이번 일이 안 쓰게 만든 코드 2개가 남았다"
# 예: 0 1 fail → "없는 함수를 부르는 시험 1개가 남았다 · 순수 함수 사전이 코드와 다르다"
# 예: 0 0 none → "pass"
# <안 쓰는 코드 수> <낡은 시험 수> <사전 검사 결과 ok|fail|none> → pass | 이유. none 은 사전이 없는 프로젝트다(막지 않는다).
scv_finish_gate() {
  local dead="${1:-0}" stale="${2:-0}" cat="${3:-none}" why=""
  [[ "$dead" =~ ^[1-9][0-9]*$ ]] && why="이번 일이 안 쓰게 만든 코드 ${dead}개가 남았다"
  [[ "$stale" =~ ^[1-9][0-9]*$ ]] && why="${why:+$why · }없는 함수를 부르는 시험 ${stale}개가 남았다"
  [[ "$cat" == fail ]] && why="${why:+$why · }순수 함수 사전이 코드와 다르다"
  printf '%s' "${why:-pass}"
}
