#!/usr/bin/env bash
# test-foreign-claims.sh — 다른 세션이 고친 파일을 이 턴의 변경으로 세지 않는다 (계획 20261207-wookiya1364-other-session-changes-not-mine · TESTS.md T1 ~ T8).
#
# 왜: 셸 명령이 들어간 저장소는 명령 앞과 다음 도구 앞의 모습을 견줘 달라진 파일을 모두 '내 파일'로 적는다. 그 사이 그 저장소에서 다른
# 세션이 고친 파일도 내 것이 됐다 — 실제 세션(2026-12-06)에서 읽기만 한 턴이 "파일 9개가 바뀌었는데"로 막혔고 시작 질문도 거절됐다.
# F1 ~ F3 순수 판정 · F4 ~ F6 두 세션을 흉내 낸 임시 프로젝트 둘 · F7 옛 판 턴 폴더와 속도 · F8 묻기 검사 ·
# F9 같은 프로젝트의 두 세션 · F10 한 번 끝난 세션에서도 도중에 온 말은 턴을 이어 간다(0.120.0 ~ 0.122.0 은 새로 시작했다).
# 다른 세션의 목록이 내 턴의 시작보다 새것인지를 파일 시각으로 본다 — 옛 bash 는 초 단위로 견주므로 장면 사이에 1초씩 쉰다.
# scv-test: serial
set -uo pipefail

CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TC="$CORE/scripts/turn-check.sh"
WORK="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$WORK"' EXIT
export SCV_TODAY=2026-12-07
unset PROMOTE_DIR ARCHIVE_DIR SCV_JOURNAL_DIR SCV_WORKSPACE_REPOS SCV_TURN_PLAN_CHECK SCV_STEP_TOOL SCV_STEP_TOOL_ON_FILE SCV_STEP_TOOL_ON_MARK SCV_ASK_MODE 2>/dev/null || true
export SCV_CHOICE_TOOL=AskQ
fail=0
ok() { echo "ok $1"; }
bad() { echo "✖ $1" >&2; fail=1; }

# shellcheck source=../scripts/lib/turn-check.sh
source "$CORE/scripts/lib/turn-check.sh"
d() { scv_tc_foreign_drop "$@"; }

echo "── F1 ~ F3 순수: 빼는 판정"
r="$(d $'/p/a\n/p/b' "/p/a" "/p/a" "" /p)"
[[ "$r" == $'/p/a\n/p/b' ]] && ok "F1 내가 쓰기 도구로 쓴 파일은 남이 적어도 남는다" || bad "F1 [$r]"
r="$(d $'/p/a\n/p/b' "" "/p/b" "" /p)"
[[ "$r" == "/p/a" ]] && ok "F2 남이 쓰기 도구로 쓴 파일은 내 프로젝트 안이어도 빠진다" || bad "F2 [$r]"
r="$(d $'/q/x.ts\n/p/y.ts' "" "" $'/q/x.ts\n/p/y.ts' /p)"
[[ "$r" == "/p/y.ts" ]] && ok "F3a 남의 집 파일은 내 프로젝트 밖일 때만 빠진다" || bad "F3a [$r]"
r="[$(d $'/q/x.ts\n/q/z.ts' "" "" "/q/x.ts" /p)] [$(d "/p/a" "" "" "" /p)] [$(d "" "" "/p/a" "" /p)] [$(d $'/q/b\n/q/a\n/q/c' "" "/q/a" "" /p)] [$(d "/pp/a" "" "" "/pp/a" /p)]"
[[ "$r" == "[/q/z.ts] [/p/a] [] [/q/b"$'\n'"/q/c] []" ]] && ok "F3b 적히지 않은 파일은 남음 · 남의 목록이 비면 그대로 · 빈 목록 · 순서 그대로 · 이름이 비슷한 다른 폴더는 내 프로젝트가 아님" || bad "F3b $r"

echo "── 저장소 둘 준비(내 프로젝트 · 남의 프로젝트)"
P="$WORK/mine"; Q="$WORK/theirs"
for r in "$P" "$Q"; do
  mkdir -p "$r/scv/promote" "$r/src" "$r/scv/journal/.help-turns"
  ( cd "$r" && git init -q . && git config user.email t@t && git config user.name t \
    && printf 'a\n' > src/a.ts && printf 'x\n' > src/x.ts && printf 'y\n' > src/y.ts && printf 'z\n' > src/z.ts \
    && : > scv/promote/.keep && printf 'journal/\n' > scv/.gitignore && git add -A && git commit -qm init ) || exit 1
done
mkdir -p "$P/scv/journal/.help-turns/me" "$P/scv/journal/.help-turns/peer" "$Q/scv/journal/.help-turns/them"
cd "$P" || exit 1
ME="$P/scv/journal/.help-turns/me/.turn-plan"; THEM="$Q/scv/journal/.help-turns/them/.turn-plan"; PEER="$P/scv/journal/.help-turns/peer/.turn-plan"
clean() {
  ( cd "$P" && git reset -q --hard HEAD && git clean -qfd ); ( cd "$Q" && git reset -q --hard HEAD && git clean -qfd )
  rm -rf "$ME" "$THEM" "$PEER"
}
me() { bash "$TC" "$@" --session me; }                         # 내 세션(내 프로젝트에서 돎)
them() { ( cd "$Q" && bash "$TC" "$@" --session them ); }      # 남의 세션(제 프로젝트에서 돎)
peer() { bash "$TC" "$@" --session peer; }                     # 내 프로젝트의 다른 세션
verdict() { me end 2>&1; }

echo "── F4 손님이 읽는 사이 집 세션이 고친 파일"
clean; printf '남의 일' | them start; printf '저 프로젝트 좀 봐' | me start; sleep 1
me touch --kind shell "$Q"                                       # 내 셸 명령이 남의 저장소로 들어감(읽기만)
them touch --kind write "$Q/src/x.ts"; printf 'x2\n' >> "$Q/src/x.ts"   # 그 사이 집 세션이 쓰기 도구로 고침
them touch --kind shell; printf 'z2\n' >> "$Q/src/z.ts"; them touch --kind read   # 집 세션이 셸로도 고침
me touch --kind read
n="$(grep -c . "$ME/mine" 2>/dev/null)"; o="$(verdict)"
[[ "$n" == 2 ]] && ok "F4a 적어 둔 내 파일 목록에는 남의 파일 둘이 그대로 있다(목록은 고치지 않는다)" || bad "F4a 목록 ${n}줄: $(cat "$ME/mine" 2>/dev/null)"
[[ "$o" == "TURN_PLAN: pass" ]] && ok "F4b 턴 끝 검사가 막지 않는다(남이 도구로 쓴 파일 · 남의 집에서 남이 셸로 고친 파일)" || bad "F4b [$o]"
[[ "$(grep -c . "$ME/mine")" == 2 && ! -e "$Q/scv/journal/.help-turns/me" ]] && ok "F4c 내 목록은 그대로이고 남의 프로젝트에 내 턴 폴더를 만들지 않는다" || bad "F4c"
clean; printf '남의 일' | them start; printf '저 프로젝트 좀 봐' | me start; sleep 1
me touch --kind shell "$Q"; them touch --kind write "$Q/src/x.ts"; printf 'x2\n' >> "$Q/src/x.ts"; me touch --kind read
rm -f "$THEM/wrote" "$THEM/mine"; o="$(verdict)"
[[ "$o" == *"TURN_PLAN: block"* && "$o" == *"파일 1개가 바뀌었는데"* ]] && ok "F4d 같은 장면에서 남의 목록이 없으면 지금처럼 막는다(목록이 차이를 만든다)" || bad "F4d [$o]"

echo "── F5 내가 스크립트로 고친 파일"
clean; printf '남의 일' | them start; printf '저 프로젝트를 고쳐' | me start; sleep 1
me touch --kind shell "$Q"; printf 'y2\n' >> "$Q/src/y.ts"       # 내 셸 명령이 고침
them touch --kind write "$Q/src/x.ts"; printf 'x2\n' >> "$Q/src/x.ts"   # 집 세션은 다른 파일을 고침
me touch --kind read; o="$(verdict)"
[[ "$o" == *"TURN_PLAN: block"* && "$o" == *"파일 1개가 바뀌었는데"* ]] && ok "F5a 남이 적지 않은 내 변경은 지금처럼 센다(1개)" || bad "F5a [$o]"
clean; printf '남의 일' | them start; printf '둘 다 고쳐' | me start; sleep 1
me touch --kind shell "$Q"; me touch --kind write "$Q/src/x.ts"; printf 'x1\n' >> "$Q/src/x.ts"
them touch --kind write "$Q/src/x.ts"; printf 'x2\n' >> "$Q/src/x.ts"
o="$(verdict)"
[[ "$o" == *"TURN_PLAN: block"* && "$o" == *"파일 1개가 바뀌었는데"* ]] && ok "F5b 내가 쓰기 도구로 쓴 파일은 남이 같은 파일을 적어도 센다" || bad "F5b [$o]"

echo "── F6 끝난 세션의 옛 목록"
clean; printf '남의 일' | them start; them touch --kind write "$Q/src/y.ts"; sleep 1
printf '저 프로젝트를 고쳐' | me start; sleep 1
me touch --kind shell "$Q"; printf 'y2\n' >> "$Q/src/y.ts"; me touch --kind read; o="$(verdict)"
[[ "$o" == *"TURN_PLAN: block"* && "$o" == *"파일 1개가 바뀌었는데"* ]] && ok "F6 내 턴이 시작되기 전에 고쳐진 남의 목록은 보지 않는다" || bad "F6 [$o]"

echo "── F7 옛 판 턴 폴더 · 속도"
clean; printf '고쳐' | me start; sleep 1
mkdir -p "$Q/scv/journal/.help-turns/old/.turn-plan" "$P/scv/journal/.help-turns/old/.turn-plan"
printf '%s\n' "$Q/src/other.ts" > "$Q/scv/journal/.help-turns/old/.turn-plan/mine"   # 옛 판: 쓰기 도구 목록(wrote)이 없다
printf '%s\n' "$P/src/other.ts" > "$P/scv/journal/.help-turns/old/.turn-plan/mine"
me touch --kind shell "$Q"; printf 'y2\n' >> "$Q/src/y.ts"; me touch --kind read
err="$(me end 2>&1 >/dev/null)"; o="$(cat "$ME/changed" 2>/dev/null)"
[[ -z "$err" && "$o" == "theirs:src/y.ts" ]] && ok "F7a 옛 판 꼴의 턴 폴더가 있어도 오류 글이 없고 내 변경은 그대로 센다" || bad "F7a err[$err] changed[$o]"
rm -rf "$Q/scv/journal/.help-turns/old" "$P/scv/journal/.help-turns/old"
BIG=""; TW=""; i=0; while (( i < 1000 )); do i=$((i+1)); BIG+="/q/src/f${i}.ts"$'\n'; (( i % 2 )) && TW+="/q/src/f${i}.ts"$'\n'; done
t0="$(perl -MTime::HiRes=time -e 'printf "%d", time()*1000')"; r="$(d "$BIG" "" "$TW" "" /p | grep -c .)"; t1="$(perl -MTime::HiRes=time -e 'printf "%d", time()*1000')"
[[ "$r" == 500 && $((t1 - t0)) -lt 500 ]] && ok "F7b 파일 1,000개 목록의 판정이 0.5초 안($((t1 - t0))ms, 500개 남음)" || bad "F7b ${r}개 $((t1 - t0))ms"

echo "── F8 묻기 검사"
clean; printf '남의 일' | them start; printf '저 프로젝트 좀 봐' | me start; sleep 1
me touch --kind shell "$Q"; them touch --kind write "$Q/src/x.ts"; printf 'x2\n' >> "$Q/src/x.ts"; me touch --kind read
o1="$(me ask --tool AskQ)"; rm -f "$THEM/wrote" "$THEM/mine"; o2="$(me ask --tool AskQ)"
[[ -z "$o1" ]] && ok "F8a 내 목록에 남의 파일만 있으면 질문이 지나간다" || bad "F8a [$o1]"
[[ "$o2" == *"일하는 중의 질문이다"* ]] && ok "F8b 같은 장면에서 남의 목록이 없으면 지금처럼 거절한다" || bad "F8b [$o2]"

echo "── F9 같은 프로젝트의 두 세션"
clean; printf '옆 일' | peer start; printf '읽기만' | me start; sleep 1
me touch --kind shell; peer touch --kind write "$P/src/a.ts"; printf 'a2\n' >> "$P/src/a.ts"; me touch --kind read
n="$(grep -c . "$ME/mine" 2>/dev/null)"; o="$(verdict)"
[[ "$n" == 1 && "$o" == "TURN_PLAN: pass" ]] && ok "F9a 옆 세션이 쓰기 도구로 고친 내 프로젝트의 파일은 세지 않는다" || bad "F9a 목록 ${n}줄 [$o]"
clean; printf '옆 일' | peer start; printf '고쳐' | me start; sleep 1
me touch --kind shell; printf 'y2\n' >> "$P/src/y.ts"; peer touch --kind shell; peer touch --kind read; me touch --kind read; o="$(verdict)"
[[ "$o" == *"TURN_PLAN: block"* && "$o" == *"파일 1개가 바뀌었는데"* ]] && ok "F9b 옆 세션이 셸 명령 뒤에 잡았을 뿐인 내 프로젝트의 파일은 뺄 수 없다 — 지금처럼 센다" || bad "F9b [$o]"

echo "── F10 한 번 끝난 세션에서 도중에 온 말"
clean; printf '첫 요청' | me start; : > "$ME/end-denied"; o="$(verdict)"
printf '둘째 요청' | me start; id2="$(cat "$ME/id")"; e2=0; [[ -e "$ME/ended" || -e "$ME/end-denied" ]] && e2=1
me touch --kind write "$P/src/a.ts"; printf '도중에 온 말' | me start; id3="$(cat "$ME/id")"
[[ "$o" == "TURN_PLAN: pass" && "$e2" == 0 ]] && ok "F10a 새 턴이 시작되면 앞 턴의 끝 표시와 한 번 거절 표시가 지워진다" || bad "F10a [$o] 남은 표시 $e2"
[[ -n "$id2" && "$id2" == "$id3" && -s "$ME/mine" && -s "$ME/wrote" ]] && ok "F10b 도중에 온 말은 턴을 이어 간다 — 번호와 내 파일 목록이 그대로" || bad "F10b [$id2] [$id3]"
printf '셋째 요청' | { me end >/dev/null 2>&1; me end >/dev/null 2>&1; me end >/dev/null 2>&1; cat >/dev/null; }
printf '셋째 요청' | me start
[[ ! -e "$ME/wrote" && ! -s "$ME/mine" ]] && ok "F10c 새 턴이 시작되면 쓰기 도구 목록도 비운다" || bad "F10c"

echo
[[ $fail -eq 0 ]] && echo "test-foreign-claims: PASS" || echo "test-foreign-claims: FAIL"
exit $fail
