#!/usr/bin/env bash
# test-gear-runs.sh — 기어 실행 상태(지금 단계 · 멈춘 때) · 거절로 끝내기 · 멈춘 실행 목록 · 하루 뒤 치우기 · 버리기 · 기어 지우기를 본다
# (계획 20261130-wookiya1364-gear-pane-flow-delete-fold · TESTS.md T1 ~ T13 · 죽은 실행 치우기 T14).
#
# 시험용 프로젝트를 임시 폴더에 만든다. 실행 도중의 상태는 프로젝트 밖(SCV_GEAR_STATE_DIR)에 둔다.
set -uo pipefail

CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
G="$CORE/scripts/gear.sh"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
export SCV_GEAR_STATE_DIR="$WORK/state"
unset SCV_GEARS_DIR SCV_GEAR_TOOTH_MAX_LINES SCV_JOURNAL_DIR 2>/dev/null || true
fail=0
ok() { echo "ok $1"; }
bad() { echo "✖ $1" >&2; fail=1; }

# @effect tooth
# 이유: 톱니 하나를 만들고 본문 파일을 주어진 글로 바꿔 쓴다 — 인자: 이름 · 표시 · 본문 · (예시)
tooth() {
  if [[ -n "${4:-}" ]]; then bash "$G" new "$1" --kind tooth --mark "$2" --in text --out text --does "$1 톱니" --example "$4" >/dev/null
  else bash "$G" new "$1" --kind tooth --mark "$2" --in text --out text --does "$1 톱니" >/dev/null; fi
  printf '#!/usr/bin/env bash\n%s\n' "$3" > "scv/gears/teeth/$1.sh"
}
# @effect token_of
# 이유: 실행기가 멈추며 낸 글에서 이어가기 표를 꺼낸다(글을 읽기만 한다)
token_of() { sed -n -e 's/^GEAR_HANDOFF: //p' -e 's/^GEAR_CONFIRM: //p' <<< "$1" | head -n 1; }
# @effect stop_run
# 이유: 기어를 돌려 멈춘 실행 하나를 만들고 그 표를 낸다
stop_run() { token_of "$(echo hi | bash "$G" run "$1" 2>&1)"; }
# @effect fake_run
# 이유: 실행 상태 폴더 하나를 손으로 만든다 — 인자: 표 · 기어 · 종류 · 멈춘 단계 · 멈춘 때(빈 값이면 적지 않음)
fake_run() {
  local d="$SCV_GEAR_STATE_DIR/$1"; mkdir -p "$d"
  printf '%s\n' "$2" > "$d/name"; printf 'tooth\tup\ntooth\tsend\n' > "$d/steps"
  [[ -z "${3:-}" ]] || { printf '%s' "$3" > "$d/kind"; printf '%s' "$4" > "$d/wait"; printf '%s' "$4" > "$d/at"; }
  [[ -z "${5:-}" ]] || printf '%s\n' "$5" > "$d/since"
}
# @effect runs_n
# 이유: 실행 상태 폴더의 수를 센다
runs_n() { local n=0 d; for d in "$SCV_GEAR_STATE_DIR"/*/; do [[ -d "$d" ]] && n=$((n + 1)); done; printf '%s' "$n"; }
# @effect old_stamp
# 이유: 이틀 전의 시각을 touch 가 받는 모양(YYYYMMDDhhmm)으로 낸다 — 맥과 리눅스의 date 가 달라 둘 다 해 본다
old_stamp() { date -v-2d +%Y%m%d%H%M 2>/dev/null || date -d '2 days ago' +%Y%m%d%H%M; }

P="$WORK/proj"; mkdir -p "$P/scv/journal"; cd "$P" || exit 1
tooth up pure 'tr a-z A-Z' 'a → A'
tooth slow effect 'sleep 1; cat'
tooth send outward "cat; : > \"$WORK/sent\""
tooth tail pure 'cat' 'a → a'
bash "$G" new three --kind gear --flow "up | slow | tail" --does "셋을 잇는다" >/dev/null
bash "$G" new ship --kind gear --flow "up | send" --does "올린다" >/dev/null
bash "$G" new other --kind gear --flow "up | send" --does "다른 것을 올린다" >/dev/null
bash "$G" new judge --kind gear --flow "up | @ | tail" --does "판단한다" >/dev/null
printf '\n판단 단계의 글\n' >> scv/gears/judge/GEAR.md
bash "$G" new all --kind gear --flow "ship" --does "모두 올린다" >/dev/null
bash "$G" check >/dev/null 2>&1 || bad "준비: 시험용 기어가 검사를 통과하지 못함"

echo "── T1 본체가 지금 도는 단계를 적는다"
( echo hi | bash "$G" run three > "$WORK/t1.out" 2>&1 ) &
seen=""
for _ in $(seq 1 40); do
  for d in "$SCV_GEAR_STATE_DIR"/*/; do [[ -f "${d}at" ]] && seen+="$(cat "${d}at" 2>/dev/null) "; done
  sleep 0.1
  [[ -s "$WORK/t1.out" ]] && break
done
wait
[[ "$seen" == *"2 "* ]] && ok "T1 도는 동안 지금 단계 2 가 읽힘" || bad "T1 지금 단계 2 를 읽지 못함: [$seen]"
[[ "$(cat "$WORK/t1.out")" == "HI" && "$(runs_n)" == 0 ]] && ok "T1 끝난 뒤 결과가 나오고 실행 폴더가 없음" || bad "T1 끝난 뒤: $(cat "$WORK/t1.out") · 폴더 $(runs_n)"

echo "── T2 멈출 때 멈춘 때를 적는다"
tok="$(stop_run ship)"
d="$SCV_GEAR_STATE_DIR/$tok"
[[ "$(cat "$d/wait")" == 2 && "$(cat "$d/kind")" == confirm && "$(cat "$d/at")" == 2 ]] && ok "T2 멈춘 단계 2 · 종류 confirm · 지금 단계 2" || bad "T2 상태가 다름"
now="$(date +%s)"; since="$(cat "$d/since" 2>/dev/null)"
[[ "$since" =~ ^[0-9]+$ ]] && (( now - since >= 0 && now - since < 30 )) && ok "T2 멈춘 때가 방금(초)으로 적힘" || bad "T2 멈춘 때: [$since]"

echo "── T3 거절하면 실행이 끝난다"
out="$(bash "$G" confirm --question "보낼까요? [기어 확인 $tok:2]" --answer "실행하지 않음")"
[[ "$out" == *"GEAR_DECLINED: $tok:2"* && "$out" == *"GEAR_ENDED: $tok"* ]] && ok "T3 거절 · 끝냄을 알림" || bad "T3 출력: $out"
[[ "$(runs_n)" == 0 && ! -e "$WORK/sent" && -z "$(bash "$G" runs)" ]] && ok "T3 실행 폴더 0 · 톱니는 돌지 않음 · 목록 0줄" || bad "T3 폴더 $(runs_n) · sent $(ls "$WORK" | grep -c '^sent$')"
tok="$(stop_run ship)"
out="$(bash "$G" confirm --question "보낼까요? [기어 확인 $tok:2]" --answer "이게 뭐 하는 단계야?")"
[[ "$out" == "GEAR_DECLINED: $tok:2" && "$(runs_n)" == 1 ]] && ok "T3 되물음은 실행을 끝내지 않음(기다림 그대로)" || bad "T3 되물음: $out · 폴더 $(runs_n)"

echo "── T4 '실행' 답은 지금과 같다"
bash "$G" confirm --question "보낼까요? [기어 확인 $tok:2]" --answer "실행" >/dev/null
out="$(bash "$G" resume "$tok" 2>&1)"; rc=$?
[[ "$rc" == 0 && "$out" == "HI" && -e "$WORK/sent" && "$(runs_n)" == 0 ]] && ok "T4 톱니가 돌고 결과 HI · 종료 코드 0 · 폴더 없음" || bad "T4 rc=$rc out=$out"
rm -f "$WORK/sent"

echo "── T5 멈춘 실행 목록"
t1="$(stop_run ship)"; t2="$(stop_run other)"; t3="$(stop_run judge)"
rows="$(bash "$G" runs)"
[[ "$(printf '%s\n' "$rows" | grep -c .)" == 3 ]] && ok "T5 3줄" || bad "T5 줄 수: $(printf '%s\n' "$rows" | grep -c .)"
[[ "$(printf '%s\n' "$rows" | grep "^$t1" | cut -f2-6)" == "ship"$'\t'"confirm"$'\t'"2"$'\t'"2"$'\t'"2" ]] && ok "T5 확인 대기 줄: 기어 · 종류 · 멈춘 단계 · 지금 단계 · 단계 수" || bad "T5 줄: $(printf '%s\n' "$rows" | grep "^$t1")"
[[ "$(printf '%s\n' "$rows" | grep "^$t3" | cut -f2-6)" == "judge"$'\t'"handoff"$'\t'"2"$'\t'"2"$'\t'"3" ]] && ok "T5 판단 단계에서 멈춘 줄" || bad "T5 줄: $(printf '%s\n' "$rows" | grep "^$t3")"
[[ "$(bash "$G" runs)" == "$rows" ]] && ok "T5 두 번 돌려 같은 출력" || bad "T5 출력이 달라짐"
rm -rf "$SCV_GEAR_STATE_DIR"

echo "── T6 하루 한도의 경계"
now="$(date +%s)"
fake_run aaaaaaa1 ship confirm 2 "$((now - 86340))"
fake_run aaaaaaa2 ship confirm 2 "$((now - 86460))"
fake_run aaaaaaa3 three "" "" ""; printf '2' > "$SCV_GEAR_STATE_DIR/aaaaaaa3/at"
bash "$G" list >/dev/null
[[ -d "$SCV_GEAR_STATE_DIR/aaaaaaa1" ]] && ok "T6 23시간 59분 전의 멈춤은 남음" || bad "T6 하루가 안 된 멈춤이 지워짐"
[[ ! -d "$SCV_GEAR_STATE_DIR/aaaaaaa2" ]] && ok "T6 24시간 1분 전의 멈춤은 치움" || bad "T6 하루 넘은 멈춤이 남음"
[[ -d "$SCV_GEAR_STATE_DIR/aaaaaaa3" ]] && ok "T6 지금 돌고 있는 실행은 건드리지 않음" || bad "T6 도는 실행이 지워짐"
rm -rf "$SCV_GEAR_STATE_DIR"

echo "── T7 내용이 빈 폴더 · 옛 판이 만든 멈춤(멈춘 때 없음)"
mkdir -p "$SCV_GEAR_STATE_DIR/bbbbbbb1" "$SCV_GEAR_STATE_DIR/bbbbbbb3"
fake_run bbbbbbb2 ship confirm 1 ""
fake_run bbbbbbb4 ship confirm 1 ""
st="$(old_stamp)"
touch -t "$st" "$SCV_GEAR_STATE_DIR/bbbbbbb2/at" "$SCV_GEAR_STATE_DIR/bbbbbbb1" "$SCV_GEAR_STATE_DIR/bbbbbbb2"
bash "$G" runs >/dev/null
[[ ! -d "$SCV_GEAR_STATE_DIR/bbbbbbb1" ]] && ok "T7 이틀 된 빈 폴더를 치움" || bad "T7 빈 폴더가 남음"
[[ ! -d "$SCV_GEAR_STATE_DIR/bbbbbbb2" ]] && ok "T7 멈춘 때가 없는 이틀 된 멈춤을 치움" || bad "T7 옛 멈춤이 남음"
[[ -d "$SCV_GEAR_STATE_DIR/bbbbbbb3" && -d "$SCV_GEAR_STATE_DIR/bbbbbbb4" ]] && ok "T7 방금 만든 것은 남음" || bad "T7 새 폴더가 지워짐"
rm -rf "$SCV_GEAR_STATE_DIR"

echo "── T8 같은 기어를 새로 돌리면 옛 멈춤을 버린다"
a1="$(stop_run ship)"; b1="$(stop_run other)"
a2="$(stop_run ship)"
[[ ! -d "$SCV_GEAR_STATE_DIR/$a1" && -d "$SCV_GEAR_STATE_DIR/$a2" ]] && ok "T8 ship 의 옛 멈춤은 없고 새 멈춤만 있음" || bad "T8 ship 의 옛 멈춤이 남음"
[[ -d "$SCV_GEAR_STATE_DIR/$b1" ]] && ok "T8 other 의 멈춤은 그대로" || bad "T8 다른 기어의 멈춤이 지워짐"

echo "── T9 버리기"
out="$(bash "$G" drop "$a2" 2>&1)"; rc=$?
[[ "$rc" == 0 && "$out" == "GEAR_DROPPED: $a2" && ! -d "$SCV_GEAR_STATE_DIR/$a2" && ! -e "$WORK/sent" ]] && ok "T9 버림 — 폴더 없음 · 톱니는 돌지 않음" || bad "T9 rc=$rc out=$out"
out="$(bash "$G" drop "$a2" 2>&1)"; rc=$?
[[ "$rc" != 0 && "$out" == *"모르는 표"* ]] && ok "T9 없는 표는 거절" || bad "T9 없는 표: rc=$rc out=$out"
out="$(bash "$G" drop "../$b1" 2>&1)"; rc=$?
[[ "$rc" == 2 && -d "$SCV_GEAR_STATE_DIR/$b1" ]] && ok "T9 모양이 틀린 표는 거절(2)" || bad "T9 틀린 표: rc=$rc"
fake_run ccccccc1 three "" "" ""
out="$(bash "$G" drop ccccccc1 2>&1)"; rc=$?
[[ "$rc" == 1 && -d "$SCV_GEAR_STATE_DIR/ccccccc1" ]] && ok "T9 돌고 있는 실행은 버리지 않음" || bad "T9 도는 실행: rc=$rc"
rm -rf "$SCV_GEAR_STATE_DIR"

echo "── T10 기어 지우기"
teeth_before="$(cat scv/gears/teeth/*.sh scv/gears/teeth/TEETH.md | cksum)"
out="$(bash "$G" remove three 2>&1)"; rc=$?
[[ "$rc" == 0 && "$out" == "GEAR_REMOVED: three" && ! -d scv/gears/three ]] && ok "T10 기어 폴더가 없어짐" || bad "T10 rc=$rc out=$out"
! grep -qx three <<<"$(cut -f1 scv/gears/INDEX.tsv)" && ok "T10 사전에 그 이름이 없음" || bad "T10 사전에 남음"
[[ "$(cat scv/gears/teeth/*.sh scv/gears/teeth/TEETH.md | cksum)" == "$teeth_before" ]] && ok "T10 톱니 파일과 톱니 사전은 그대로" || bad "T10 톱니가 바뀜"
bash "$G" check >/dev/null 2>&1 && ok "T10 지운 뒤 검사 통과" || bad "T10 지운 뒤 검사 실패"

echo "── T11 다른 기어가 쓰는 기어는 지워지지 않는다"
out="$(bash "$G" remove ship 2>&1)"; rc=$?
[[ "$rc" == 1 && "$out" == *"지울 수 없음 — all 의 흐름이 이 기어를 씁니다"* && -f scv/gears/ship/GEAR.md ]] && ok "T11 거절 · 이유 · 폴더 그대로" || bad "T11 rc=$rc out=$out"

echo "── T12 돌고 있거나 멈춰 있는 기어는 지워지지 않는다"
o1="$(stop_run other)"
out="$(bash "$G" remove other 2>&1)"; rc=$?
[[ "$rc" == 1 && "$out" == *"돌고 있거나 멈춰 있는 실행이 있습니다($o1)"* && -f scv/gears/other/GEAR.md ]] && ok "T12 멈춘 실행이 있으면 거절" || bad "T12 rc=$rc out=$out"
bash "$G" drop "$o1" >/dev/null
bash "$G" remove other >/dev/null 2>&1 && [[ ! -d scv/gears/other ]] && ok "T12 실행을 버린 뒤에는 지워짐" || bad "T12 버린 뒤에도 지워지지 않음"

echo "── T13 톱니 이름 · 없는 이름 · 경로 글자"
before="$(find scv/gears -type f | LC_ALL=C sort | xargs cksum | cksum)"
for n in up nosuch "../ship" "ship/../all" ""; do
  out="$(bash "$G" remove "$n" 2>&1)"; rc=$?
  [[ "$rc" != 0 ]] || bad "T13 '$n' 이 거절되지 않음"
done
[[ "$(find scv/gears -type f | LC_ALL=C sort | xargs cksum | cksum)" == "$before" ]] && ok "T13 다섯 가지 모두 거절 · 어떤 파일도 바뀌지 않음" || bad "T13 파일이 바뀜"
out="$(bash "$G" remove up 2>&1)"
[[ "$out" == *"up 는 톱니입니다"* ]] && ok "T13 톱니는 이유와 함께 거절" || bad "T13 톱니 거절 글: $out"

echo "── T14 돌리던 프로세스가 없는 실행은 바로 치운다(창이 멈춘 실행 · 죽은 실행)"
rm -rf "$SCV_GEAR_STATE_DIR"
sleep 0 & dead=$!; wait "$dead" 2>/dev/null
fake_run ddddddd1 ship "" "" ""; printf '%s' "$dead" > "$SCV_GEAR_STATE_DIR/ddddddd1/pid"; printf '1' > "$SCV_GEAR_STATE_DIR/ddddddd1/at"
fake_run ddddddd2 ship "" "" ""; printf '%s' "$$" > "$SCV_GEAR_STATE_DIR/ddddddd2/pid"; printf '1' > "$SCV_GEAR_STATE_DIR/ddddddd2/at"
fake_run ddddddd3 ship confirm 2 "$(date +%s)"; printf '%s' "$dead" > "$SCV_GEAR_STATE_DIR/ddddddd3/pid"
rows="$(bash "$G" runs)"
[[ ! -d "$SCV_GEAR_STATE_DIR/ddddddd1" ]] && ok "T14 프로세스가 없는 실행은 치움" || bad "T14 죽은 실행이 남음"
[[ -d "$SCV_GEAR_STATE_DIR/ddddddd2" ]] && ok "T14 프로세스가 살아 있는 실행은 그대로" || bad "T14 도는 실행이 지워짐"
[[ -d "$SCV_GEAR_STATE_DIR/ddddddd3" && "$(printf '%s\n' "$rows" | grep -c .)" == 2 ]] && ok "T14 확인을 기다리는 실행은 프로세스가 없어도 그대로(이어갈 수 있음)" || bad "T14 멈춘 실행이 지워짐"
tok="$(stop_run ship)"; d="$SCV_GEAR_STATE_DIR/$tok"
[[ "$(cat "$d/pid" 2>/dev/null)" =~ ^[0-9]+$ ]] && ok "T14 실행이 자기 프로세스 번호를 적음" || bad "T14 프로세스 번호가 없음"
rm -rf "$SCV_GEAR_STATE_DIR"
fake_run ddddddd4 all "" "" ""; printf '%s' "$dead" > "$SCV_GEAR_STATE_DIR/ddddddd4/pid"
bash "$G" remove all >/dev/null 2>&1 && [[ ! -d scv/gears/all ]] && ok "T14 죽은 실행은 기어 지우기를 막지 않음" || bad "T14 죽은 실행이 지우기를 막음"

echo "── T15 기어 글의 confirm 줄을 넣고 뺀다(순수 함수)"
# shellcheck source=/dev/null
source "$CORE/scripts/lib/gear.sh"
c_none=$'flow: a | b\nin: text\nconfirm: none\ndoes: x\n\n본문'
c_bare=$'flow: a | b\nin: text\ndoes: x\n\n본문'
c_bad=$'flow: a | b\nconfirm: off\ndoes: x\n\n본문'
c_body=$'flow: a | b\ndoes: x\n\n본문 confirm: none 이라는 문장\nconfirm: none'
c_noeol=$'flow: a | b\ndoes: x'
t15=1
chk() { [[ "$2" == "$3" ]] || { t15=0; echo "  T15 $1: [$2] != [$3]" >&2; }; }
r="$(scv_gear_confirm_set "$c_bare" none; printf x)"; r="${r%x}"
chk "넣기" "$r" $'flow: a | b\nconfirm: none\nin: text\ndoes: x\n\n본문'
chk "넣기-읽기" "$(scv_gear_confirm_switch "$r")" off
r="$(scv_gear_confirm_set "$c_none" ask; printf x)"; r="${r%x}"
chk "빼기" "$r" "$c_bare"
r="$(scv_gear_confirm_set "$c_bad" none; printf x)"; r="${r%x}"
chk "틀린 값 → none" "$r" $'flow: a | b\nconfirm: none\ndoes: x\n\n본문'
r="$(scv_gear_confirm_set "$c_bad" ask; printf x)"; r="${r%x}"
chk "틀린 값 → ask" "$r" $'flow: a | b\ndoes: x\n\n본문'
chk "읽기 ask" "$(scv_gear_confirm_switch "$r")" ""
r="$(scv_gear_confirm_set "$c_body" none; printf x)"; r="${r%x}"
chk "본문 문장은 그대로" "$r" $'flow: a | b\nconfirm: none\ndoes: x\n\n본문 confirm: none 이라는 문장\nconfirm: none'
for t in "$c_none" "$c_bare" "$c_bad" "$c_body" "$c_noeol" "$c_none"$'\n' "$c_bare"$'\n'; do
  for v in none ask; do
    a="$(scv_gear_confirm_set "$t" "$v"; printf x)"; a="${a%x}"
    b="$(scv_gear_confirm_set "$a" "$v"; printf x)"; b="${b%x}"
    chk "두 번 부름 $v" "$b" "$a"
    # confirm 줄만 빼면 원래 글과 글자까지 같다(맨 위 칸 안의 줄만 센다)
    strip() { awk 'BEGIN{f=1} f && /^confirm:/ {next} !/^[a-z]+:/ && !/^예:/ {f=0} {print}' <<< "$1"; }
    chk "나머지 같음 $v" "$(strip "$a")" "$(strip "$t")"
  done
done
r="$(scv_gear_confirm_set "$c_bare"$'\n' none; printf x)"; r="${r%x}"
[[ "$r" == *$'본문\n' && "$r" != *$'\n\n' ]] || { t15=0; echo "  T15 끝 줄바꿈이 맞지 않음" >&2; }
r="$(scv_gear_confirm_set "$c_noeol" none; printf x)"; r="${r%x}"
[[ "$r" == $'flow: a | b\nconfirm: none\ndoes: x' ]] || { t15=0; echo "  T15 줄바꿈 없는 끝: [$r]" >&2; }
[[ $t15 == 1 ]] && ok "T15 confirm 줄 넣기 · 빼기 · 두 번 불러도 같음 · 나머지 글 그대로" || bad "T15 순수 함수"

echo "── T16 set-confirm 명령이 기어 글과 사전을 바꾼다"
rm -rf "$SCV_GEAR_STATE_DIR"
tooth sendx outward "cat"
bash "$G" new sw --kind gear --flow "up | sendx" --does "스위치 시험" >/dev/null
bash "$G" index >/dev/null
cols() { awk -F'\t' '$1 == "sw" { print NF }' scv/gears/INDEX.tsv; }
n0="$(cols)"
out="$(bash "$G" set-confirm sw none 2>&1)"; rc=$?
n1="$(cols)"
[[ "$rc" == 0 && "$out" == "GEAR_CONFIRM_SET: sw none" && "$(scv_gear_confirm_switch "$(cat scv/gears/sw/GEAR.md)")" == off ]] \
  && ok "T16 none — 기어 글에 줄이 생김" || bad "T16 none rc=$rc out=$out"
awk -F'\t' '$1 == "sw" && $NF == "confirm=none" { f=1 } END { exit !f }' scv/gears/INDEX.tsv \
  && [[ "$n1" -gt "$n0" ]] && ok "T16 사전의 줄 끝에 confirm=none 칸($n0 → $n1)" || bad "T16 사전 칸 $n0 → $n1"
c="$(bash "$G" check 2>&1)"
[[ "$(grep -c '^GEAR_NO_CONFIRM: sw' <<< "$c")" == 1 ]] && ok "T16 검사가 알림 한 줄을 냄" || bad "T16 검사: $c"
out="$(bash "$G" set-confirm sw none 2>&1)"; rc=$?
[[ "$rc" == 0 && "$out" == "GEAR_CONFIRM_SET: sw none" ]] && ok "T16 이미 none 이어도 0" || bad "T16 두 번째 none rc=$rc"
out="$(bash "$G" set-confirm sw ask 2>&1)"; rc=$?
n2="$(cols)"
[[ "$rc" == 0 && "$out" == "GEAR_CONFIRM_SET: sw ask" && -z "$(scv_gear_confirm_switch "$(cat scv/gears/sw/GEAR.md)")" && "$n2" == "$n0" ]] \
  && ok "T16 ask — 줄과 사전 칸이 없어짐($n0 → $n1 → $n2)" || bad "T16 ask rc=$rc out=$out n2=$n2"

echo "── T17 set-confirm 의 거절"
snap() { { cat scv/gears/sw/GEAR.md scv/gears/INDEX.tsv; } | cksum; }
before="$(snap)"; t17=1
chk17() { local desc="$1"; shift; local o r; o="$(bash "$G" "$@" 2>&1 >/dev/null)"; r=$?; if [[ "$r" == 0 || "$o" != *GEAR_ERROR:* ]]; then t17=0; echo "  T17 $desc: rc=$r [$o]" >&2; fi; }
chk17 "없는 이름" set-confirm nosuch none
chk17 "톱니의 이름" set-confirm up none
chk17 "틀린 값" set-confirm sw off
chk17 "인자 하나" set-confirm sw
chk17 "인자 셋" set-confirm sw none extra
chk17 "인자 없음" set-confirm
chk17 "경로 글자" set-confirm "../sw" none
bash "$G" set-confirm sw off >/dev/null 2>&1; [[ $? == 2 ]] || { t17=0; echo "  T17 틀린 값은 종료 2 가 아님" >&2; }
bash "$G" set-confirm sw >/dev/null 2>&1; [[ $? == 2 ]] || { t17=0; echo "  T17 인자 하나는 종료 2 가 아님" >&2; }
rm -rf "$SCV_GEAR_STATE_DIR"
lt="$(stop_run sw)"
chk17 "멈춘 실행이 있는 기어" set-confirm sw none
[[ -n "$lt" ]] || { t17=0; echo "  T17 멈춘 실행을 만들지 못함" >&2; }
[[ "$(snap)" == "$before" && $t17 == 1 ]] && ok "T17 일곱 경우와 도는 기어 모두 거절 · 기어 글과 사전 그대로" || bad "T17 거절 (t17=$t17)"
bash "$G" drop "$lt" >/dev/null 2>&1

echo
if (( fail == 0 )); then echo "PASS — 모든 시험 통과"; else echo "FAIL"; exit 1; fi
