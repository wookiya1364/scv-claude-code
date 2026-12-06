#!/usr/bin/env bash
# test-flow.sh — 검토 자료: 흐름 자료 검사 · 칸의 자리 · 흐름 그림 · 기록기 · 재생 화면 (계획 20261206-wookiya1364-review-flow-replay-gallery).
#
# 왜: 사람은 코드가 아니라 그림으로 검토한다 — 만들기 전에는 동작의 흐름 그림을, 만든 뒤에는 실제 로그가 그 흐름의 어느 칸을
# 지났는지를 본다. 같은 흐름 자료에서 두 화면이 같은 틀로 나오는지, 기록이 실제 출력 그대로인지 본다.
# F1 설정값 · F2 자료 검사 · F3 칸의 자리 · F4 그림 · F5 그림 페이지 · F7 기록기(실행 하나 = 한 단계) · F8 기록기(여러 단계) ·
# F9 긴 출력 · 가림 · F10 재생 화면 · F11 지나지 않은 칸. 두 문은 test-flow-gates.sh.
set -uo pipefail

CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FLOW="$CORE/scripts/flow.sh"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
fail=0
ok() { echo "ok $1"; }
bad() { echo "✖ $1" >&2; fail=1; }
command -v jq >/dev/null 2>&1 || { echo "skip test-flow: jq 없음"; exit 0; }

# shellcheck source=../scripts/lib/flow.sh
source "$CORE/scripts/lib/flow.sh"

# 시안과 같은 흐름: 시작 → 갈림 셋 → 막음 · 지나감.
GATE='{"title":"셸 편집 검사","nodes":[
{"id":"in","label":"셸 명령이 옴","kind":"start"},
{"id":"d1","label":"턴 검사 켜짐?","kind":"decision"},
{"id":"d2","label":"코드 파일 고침?","kind":"decision"},
{"id":"d3","label":"방금 막은 명령?","kind":"decision"},
{"id":"stop","label":"한 번 막음","kind":"end"},
{"id":"pass","label":"지나감","kind":"end"}],
"edges":[
{"from":"in","to":"d1"},{"from":"d1","to":"d2","label":"예"},{"from":"d2","to":"d3","label":"예"},
{"from":"d3","to":"stop","label":"아니오"},{"from":"d3","to":"pass","label":"예"},
{"from":"d2","to":"pass","label":"아니오"},{"from":"d1","to":"pass","label":"아니오"}]}'

echo "── F1 설정값"
r="[$(scv_review_mode "")] [$(scv_review_mode off)] [$(scv_review_mode OFF)] [$(scv_review_mode flow)] [$(scv_review_mode yes)]"
[[ "$r" == "[replay] [off] [off] [flow] [replay]" ]] && ok "F1 없음 · off · OFF · flow · 모르는 값 → replay · off · off · flow · replay" || bad "F1 $r"

echo "── F2 흐름 자료 검사"
[[ -z "$(scv_flow_check "$GATE")" ]] && ok "F2a 맞는 자료 → 빈 글" || bad "F2a [$(scv_flow_check "$GATE")]"
o="$(scv_flow_check '{"nodes":[{"id":"a","label":"A"},{"id":"a","label":"B"}],"edges":[]}')"
[[ "$o" == *"칸 이름이 겹침: a"* ]] && ok "F2b 칸 이름 겹침 → 그 이름" || bad "F2b [$o]"
o="$(scv_flow_check '{"nodes":[{"id":"a","label":"A"},{"id":"b","label":"B"}],"edges":[{"from":"a","to":"zz"}]}')"
[[ "$o" == *"없는 칸을 가리키는 화살표: a → zz"* ]] && ok "F2c 없는 칸을 가리키는 화살표 → 두 이름" || bad "F2c [$o]"
o="$(scv_flow_check '{"nodes":[{"id":"a","label":"A"},{"id":"b","label":"B"},{"id":"c","label":"C"}],"edges":[{"from":"a","to":"b"}]}')"
[[ "$o" == "시작에서 닿지 않는 칸: c" ]] && ok "F2d 닿지 않는 칸 → 그 이름" || bad "F2d [$o]"
o="$(scv_flow_check '{"nodes":[{"id":"a","label":"A"}],"edges":[]}')"
[[ "$o" == *"칸이 2개보다 적음"* ]] && ok "F2e 칸이 하나뿐 → 알림" || bad "F2e [$o]"
[[ "$(scv_flow_check "그림")" == "JSON 이 아니거나 모양이 틀림" && "$(scv_flow_check '{"nodes":"x"}')" == "JSON 이 아니거나 모양이 틀림" ]] \
  && ok "F2f JSON 이 아님 · 모양이 틀림 → 알림 한 줄" || bad "F2f"
o="$(scv_flow_check '{"nodes":[{"id":"a b","label":"A"},{"id":"b","label":"이 글은 스물네 자를 넘기려고 일부러 아주 길게 적은 칸의 글이다"}],"edges":[{"from":"a b","to":"b"}]}')"
[[ "$o" == *"칸 이름은 영문"*"a b"* && "$o" == *"칸의 글이 김(24자까지): b"* ]] && ok "F2g 이름의 빈칸 · 너무 긴 글 → 각각 알림" || bad "F2g [$o]"

echo "── F3 칸의 자리"
o="$(scv_flow_layout "$GATE" | tr '\n\t' ' :')"
[[ "$o" == "in:0:0 d1:1:0 d2:2:0 d3:3:0 stop:4:0 pass:4:1 " ]] && ok "F3a 줄은 가장 먼 길 · 같은 줄은 열이 다름" || bad "F3a [$o]"
LOOP='{"nodes":[{"id":"a","label":"A","kind":"start"},{"id":"b","label":"B"},{"id":"c","label":"C"}],"edges":[{"from":"a","to":"b"},{"from":"b","to":"c"},{"from":"c","to":"a"},{"from":"c","to":"b"}]}'
o="$(scv_flow_layout "$LOOP" | tr '\n\t' ' :')"
[[ "$o" == "a:0:0 b:1:0 c:2:0 " ]] && ok "F3b 되돌아가는 화살표가 있어도 끝남" || bad "F3b [$o]"
o="$(scv_flow_layout '{"nodes":[{"id":"a","label":"A"},{"id":"b","label":"B","row":3,"col":2}],"edges":[{"from":"a","to":"b"}]}' | tr '\n\t' ' :')"
[[ "$o" == "a:0:0 b:3:2 " ]] && ok "F3c 적어 둔 row · col 을 그대로 씀" || bad "F3c [$o]"
[[ "$(scv_flow_layout "$GATE" | cut -f2,3 | sort | uniq -d | wc -l | tr -d ' ')" == 0 ]] && ok "F3d 같은 자리에 두 칸이 없음" || bad "F3d"

echo "── F4 흐름 그림"
s1="$(scv_flow_svg "$GATE")"; s2="$(scv_flow_svg "$GATE")"
[[ "$s1" == "$s2" && -n "$s1" ]] && ok "F4a 같은 자료 → 같은 그림(두 번이 글자까지 같음)" || bad "F4a"
[[ "$(printf '%s\n' "$s1" | grep -c 'class="node')" == 6 && "$(printf '%s\n' "$s1" | grep -c 'class="edge"')" == 7 ]] && ok "F4b 칸 6 · 화살표 7 — 자료와 같음" || bad "F4b"
[[ "$s1" == *'id="n-d1"><polygon class="shape"'* && "$s1" == *'id="n-in"><rect class="shape"'* ]] && ok "F4c 갈림 칸은 마름모, 나머지는 네모" || bad "F4c"
[[ "$s1" == *'id="e-d3--pass"'*'class="hd"'*'>예</text>'* && "$s1" == *'id="e-d1--pass"'*'>아니오</text>'* ]] && ok "F4d 화살표마다 이름표 · 화살촉 · 라벨" || bad "F4d"
[[ "$(scv_flow_svg '{"title":"a<b","nodes":[{"id":"a","label":"x & <y>"},{"id":"b","label":"B"}],"edges":[{"from":"a","to":"b"}]}')" == *'aria-label="a&lt;b"'*'x &amp; &lt;y&gt;'* ]] \
  && ok "F4e 글의 꺾쇠 · & 는 바꿔 싣는다" || bad "F4e"

echo "── F5 흐름 그림 페이지"
P="$WORK/p1"; mkdir -p "$P"; printf '%s' "$GATE" > "$P/FLOW.json"
printf -- '---\ntitle: 셸 편집 검사\nreview_visual: replay\n---\n# x\n' > "$P/PLAN.md"
o="$(cd "$WORK" && bash "$FLOW" page "$P" 2>&1)"; H="$P/evidence/flow.html"
[[ "$o" == "FLOW_PAGE: $P/evidence/flow.html" && -f "$H" ]] && ok "F5a 페이지 파일이 생김" || bad "F5a [$o]"
[[ "$(head -1 "$H")" == '<!DOCTYPE html>' && "$(cat "$H")" == *'<h1>셸 편집 검사</h1>'*'<svg viewBox='*'칸 6개 · 화살표 7개'* ]] && ok "F5b DOCTYPE · 제목 · 그림 · 칸과 화살표의 수" || bad "F5b"
grep -qE 'https?://|src="//' "$H" && bad "F5c 밖의 주소를 부르는 줄이 있음" || ok "F5c 밖의 주소를 부르지 않음"
grep -qF "$WORK" "$H" && bad "F5d 절대 경로가 있음" || ok "F5d 절대 경로가 없음"
B="$WORK/p2"; mkdir -p "$B"; printf '%s' '{"nodes":[{"id":"a","label":"A"}],"edges":[]}' > "$B/FLOW.json"
o="$(bash "$FLOW" page "$B" 2>&1)"; rc=$?
[[ $rc -ne 0 && ! -e "$B/evidence/flow.html" && "$o" == *"칸이 2개보다 적음"* ]] && ok "F5e 틀린 자료 → 파일을 쓰지 않고 틀린 점을 냄" || bad "F5e rc=$rc [$o]"
o="$(bash "$FLOW" page --flow "$P/FLOW.json" --out "$WORK/tmp/pre.html" 2>&1)"
[[ -f "$WORK/tmp/pre.html" ]] && ok "F5f 계획 폴더 없이(윤곽 질문 전) --flow · --out 으로 만듦" || bad "F5f [$o]"

echo "── F7 기록기 — 실행 하나가 한 단계"
o="$(bash "$FLOW" run "$P" --node in,d1,pass --label 첫실행 -- printf 'hello\n' 2>/dev/null)"; rc=$?
[[ $rc -eq 0 && "$o" == hello ]] && ok "F7a 명령의 출력 · 끝 코드가 그대로 나옴" || bad "F7a rc=$rc [$o]"
bash "$FLOW" run "$P" --node in,d1,d2,d3,stop -- bash -c 'echo boom; exit 3' >/dev/null 2>&1; rc=$?
[[ $rc -eq 3 ]] && ok "F7b 실패한 명령의 끝 코드(3)를 그대로 돌려줌" || bad "F7b rc=$rc"
[[ "$(grep -c . "$P/TRACE.jsonl")" == 2 ]] && ok "F7c 기록 줄이 둘" || bad "F7c"
l1="$(sed -n 1p "$P/TRACE.jsonl")"; l2="$(sed -n 2p "$P/TRACE.jsonl")"
[[ "$(printf '%s' "$l1" | jq -r '[.label,.cmd,(.exit|tostring),(.ok|tostring),.out,(.nodes|join(","))]|join("|")')" == "첫실행|printf hello\n|0|true|hello|in,d1,pass" ]] \
  && ok "F7d 첫 줄: 이름 · 명령 · 끝 코드 · 결과 · 출력 · 칸들" || bad "F7d [$l1]"
[[ "$(printf '%s' "$l2" | jq -r '[(.exit|tostring),(.ok|tostring),.out]|join("|")')" == "3|false|boom" && "$(printf '%s' "$l2" | jq -r '.at')" =~ ^20[0-9]{2}- ]] \
  && ok "F7e 둘째 줄: 실패로 적힘 · 때가 있음" || bad "F7e [$l2]"
o="$(bash "$FLOW" run "$P" --node in,nope -- printf 'x\n' 2>&1)"; rc=$?
[[ $rc -eq 2 && "$o" == *"흐름 자료에 없는 칸이다: nope"* && "$(grep -c . "$P/TRACE.jsonl")" == 2 ]] && ok "F7f 없는 칸 → 명령을 돌리지 않고 거절, 줄이 늘지 않음" || bad "F7f rc=$rc [$o]"

echo "── F8 기록기 — 실행 하나가 여러 단계"
Q="$WORK/p3"; mkdir -p "$Q"; cp "$P/FLOW.json" "$P/PLAN.md" "$Q/"
bash "$FLOW" run "$Q" --mark 'W1=in,d1,pass' --mark 'W2=in,d1,d2,pass' --mark 'W3=in,d1,d2,d3,stop' -- printf 'ok W1 첫째\nok W2 둘째\nbad W3 셋째\n끝\n' >/dev/null 2>&1
o="$(jq -r '[.label,(.ok|tostring),.out,(.nodes|length|tostring)]|join("|")' "$Q/TRACE.jsonl" | tr '\n' ' ')"
[[ "$o" == "W1|true|ok W1 첫째|3 W2|true|ok W2 둘째|4 W3|false|bad W3 셋째|5 " ]] && ok "F8a 글이 든 줄마다 한 단계 · bad 로 시작한 줄은 실패" || bad "F8a [$o]"
Q2="$WORK/p3b"; mkdir -p "$Q2"; cp "$P/FLOW.json" "$P/PLAN.md" "$Q2/"
bash "$FLOW" run "$Q2" --mark 'K1=in,d1,pass' --mark 'K2=in,d1,d2,pass' -- printf '(pass) K1 첫째 [1ms]\n(fail) K2 둘째 [2ms]\n' >/dev/null 2>&1
o="$(jq -r '[.label,(.ok|tostring)]|join("|")' "$Q2/TRACE.jsonl" | tr '\n' ' ')"
[[ "$o" == "K1|true K2|false " ]] && ok "F8c 괄호 꼴 시험 줄: (pass) 는 통과 · (fail) 은 실패" || bad "F8c [$o]"
rm -f "$Q/TRACE.jsonl"
bash "$FLOW" run "$Q" --node in,d1,pass --mark 'ZZ=in,d1,pass' -- printf '아무 표시도 없음\n' >/dev/null 2>&1
[[ "$(grep -c . "$Q/TRACE.jsonl")" == 1 && "$(jq -r '.out' "$Q/TRACE.jsonl")" == "아무 표시도 없음" ]] && ok "F8b 표시가 하나도 안 맞으면 실행 전체가 한 단계" || bad "F8b"

echo "── F9 출력을 꾸미지 않는다 · 가린다"
rm -f "$Q/TRACE.jsonl"
bash "$FLOW" run "$Q" --node in,d1,pass -- bash -c 'for i in $(seq 1 400); do echo "줄 $i 0123456789"; done' >/dev/null 2>&1
[[ "$(jq -r '.cut' "$Q/TRACE.jsonl")" == true && "$(jq -r '.out|length' "$Q/TRACE.jsonl")" == 2000 && "$(jq -r '.out' "$Q/TRACE.jsonl" | tail -1)" == "줄 400 0123456789" ]] \
  && ok "F9a 긴 출력 → 끝 2000자만, 잘랐다는 표시" || bad "F9a"
rm -f "$Q/TRACE.jsonl"
(cd "$WORK" && bash "$FLOW" run "$Q" --node in,d1,pass -- bash -c "echo 'password=hunter2abc'; echo \"$WORK/p3/x.txt\"") >/dev/null 2>&1
o="$(jq -r '.out' "$Q/TRACE.jsonl")"
[[ "$o" != *hunter2abc* && "$o" == *"[REDACTED]"* ]] && ok "F9b 비밀값 모양(기록의 가림 필터가 아는 꼴)은 가려짐" || bad "F9b [$o]"
[[ "$o" != *"$WORK/"* ]] && ok "F9c 지금 폴더의 절대 경로는 실리지 않음" || bad "F9c [$o]"

echo "── F10 재생 화면"
R="$WORK/p4"; mkdir -p "$R"; cp "$P/FLOW.json" "$P/PLAN.md" "$R/"
o="$(bash "$FLOW" replay "$R" 2>&1)"; rc=$?
[[ $rc -ne 0 && "$o" == *"기록이 없다"* ]] && ok "F10a 기록이 없으면 만들지 않고 알림" || bad "F10a rc=$rc [$o]"
bash "$FLOW" run "$R" --mark 'W3a=in,d1,d2,d3,stop' --mark 'W3b=in,d1,d2,d3,pass' --mark 'W3c=in,d1,d2,d3,stop' --mark 'W3d=in,d1,d2,pass' --mark 'W3e=in,d1,pass' --mark 'W4a=in,d1,d2,d3,stop' \
  -- printf 'ok W3a 막음\nok W3b 지나감\nok W3c 막음\nok W3d 지나감\nok W3e 지나감\nok W4a 막음\n' >/dev/null 2>&1
o="$(bash "$FLOW" replay "$R" 2>&1)"; H="$R/evidence/replay.html"; T="$(cat "$H" 2>/dev/null)"
[[ "$o" == *"REPLAY: $R/evidence/replay.html"*"STEPS: 6"*"UNVISITED: "* && -f "$H" ]] && ok "F10b 재생 화면 파일 · 단계 수 6" || bad "F10b [$o]"
[[ "$T" == *'<h1>셸 편집 검사</h1>'*'실제 로그 재생 · 6단계'*'id="prev">이전<'*'id="next">다음<'*'id="play" class="main">재생<'*'id="count"'* ]] && ok "F10c 위 줄: 제목 · 이전 · 다음 · 재생 · 번호" || bad "F10c"
[[ "$T" == *'로그 (단계별)'*'id="log"'*'흐름 (지금 단계에 색칠)'*'<svg viewBox='*'지금 단계'*'앞에서 지난 칸'*'아직 안 지난 칸'*'id="sum"'* ]] && ok "F10d 로그 칸 · 흐름 그림 · 범례 셋 · 지난 칸 수 줄" || bad "F10d"
D="$(printf '%s' "$T" | sed -n 's/.*<script type="application\/json" id="flow-data">\(.*\)<\/script>.*/\1/p')"
[[ "$(printf '%s' "$D" | jq -r '[(.steps|length|tostring), .steps[0].label, .steps[0].cmd, .steps[0].out, (.steps[0].ok|tostring), .labels.stop]|join("|")')" == "6|W3a|printf ok W3a 막음\nok W3b 지나감\nok W3c 막음\nok W3d 지나감\nok W3e 지나감\nok W4a 막음\n|ok W3a 막음|true|한 번 막음" ]] \
  && ok "F10e 기록이 페이지 안에 자료로 들어 있음(단계 6 · 이름 · 명령 · 출력 · 결과 · 칸의 글)" || bad "F10e"
grep -qE 'https?://|src="//' "$H" && bad "F10f 밖의 주소를 부르는 줄이 있음" || ok "F10f 밖의 주소를 부르지 않음"
grep -qF "$WORK" "$H" && bad "F10g 절대 경로가 있음" || ok "F10g 절대 경로가 없음"
pg="$(scv_flow_replay_page "t" "$GATE" '{"label":"x","cmd":"c","out":"o","ok":true,"nodes":["in"]}')"
[[ "$pg" != *scrollIntoView* && "$pg" != *".focus("* && "$pg" != *"scrollTo("* ]] && ok "F10i 재생이 페이지를 옮기지 않음 — 화면을 끌어가는 호출이 없음" || bad "F10i"
[[ "$(scv_flow_replay_page "t" "$GATE" '{"label":"x","cmd":"echo </script>","out":"o","ok":true,"nodes":["in"]}')" != *'echo </script>'* ]] && ok "F10h 기록의 글이 스크립트 칸을 닫지 못함" || bad "F10h"

echo "── F11 지나지 않은 칸"
[[ -z "$(scv_flow_unvisited "$GATE" "$(cat "$R/TRACE.jsonl")")" ]] && ok "F11a 모두 지남 → 빈 글" || bad "F11a"
o="$(scv_flow_unvisited "$GATE" '{"nodes":["in","d1","d2","d3","stop"]}' | tr '\n' ' ')"
[[ "$o" == "pass " ]] && ok "F11b 칸 6개 중 5개만 지남 → 남은 칸의 이름" || bad "F11b [$o]"
S="$WORK/p5"; mkdir -p "$S"; cp "$P/FLOW.json" "$P/PLAN.md" "$S/"
bash "$FLOW" run "$S" --node in,d1,d2,d3,stop -- true >/dev/null 2>&1
[[ "$(bash "$FLOW" replay "$S" 2>&1)" == *"UNVISITED: pass"* ]] && ok "F11c 재생 화면을 만들 때 남은 칸을 알림" || bad "F11c"

echo "── F12 상태"
o="$(bash "$FLOW" state "$R" | tr '\n' ' ')"
[[ "$o" == "MARK: replay FLOW: missing REPLAY: ok " ]] && ok "F12a 표시 · 흐름 그림 없음 · 재생 화면 있음" || bad "F12a [$o]"
bash "$FLOW" page "$R" >/dev/null 2>&1; sleep 1; bash "$FLOW" run "$R" --node in,d1,pass -- true >/dev/null 2>&1
o="$(bash "$FLOW" state "$R" | tr '\n' ' ')"
[[ "$o" == "MARK: replay FLOW: ok REPLAY: stale " ]] && ok "F12b 기록이 재생 화면보다 새로움 → 낡음" || bad "F12b [$o]"

echo
[[ $fail -eq 0 ]] && echo "test-flow: PASS" || echo "test-flow: FAIL"
exit $fail
