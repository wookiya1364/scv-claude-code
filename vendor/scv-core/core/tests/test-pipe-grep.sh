#!/usr/bin/env bash
# test-pipe-grep.sh — 앞 명령의 글을 파이프로 넘겨 "grep 조용히(-q)"로 찾지 않는다 (0.129.0+).
#
# 계획: scv/promote/20261217-wookiya1364-guide-read-and-pipe-checks/TESTS.md 의 T6 ~ T8.
#   왜: grep 은 -q 를 주면 처음 맞은 줄에서 끝난다. 앞 명령이 아직 쓰는 중이면 끊기고(SIGPIPE), pipefail 은 그 끊김을
#   실패로 읽는다 — 찾는 글이 있는데 "없다"가 된다. 글이 길수록(파이프의 크기 64KB 를 넘으면 매번) 잘 난다.
#   대신: grep -q … <<<"$글"   (글을 먼저 다 받은 뒤 찾는다)
#
#   T6  긴 글(160KB)에서 300번 찾아도 헛된 실패가 없다
#   T7  저장소의 셸 파일에 옛 모양이 없고, 다시 들어오면 파일과 줄을 알린다
#   T8  긴 명령도 짧은 명령과 같이 쓰기 허가를 만든다 · 긴 글에서도 판정이 같다
#
# Run: bash core/tests/test-pipe-grep.sh
set -uo pipefail

CORE="$( cd "$( dirname "${BASH_SOURCE[0]}" )/.." && pwd )"
ROOT="$( cd "$CORE/.." && pwd )"
GUARD="$CORE/template/hooks/guard.sh"
PASS=0; FAIL=0
ok()   { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✖ FAIL: $1"; FAIL=$((FAIL + 1)); }
WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-pg.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT

# <셸 파일>… → 옛 모양이 든 줄마다 "파일:줄 번호: 글". 설명 줄(#)과 || 는 세지 않는다. 파이프가 앞줄 끝에 있어도 본다.
piped_quiet_grep() {
  awk '
    FNR == 1 { open = 0 }
    {
      s = $0; sub(/^[ \t]+/, "", s)
      if (substr(s, 1, 1) == "#") next
      if (open) s = "|" s
      t = s; gsub(/\|\|/, "  ", t)
      if (t ~ /\|[ \t]*([A-Z_]+=[^ \t]*[ \t]+)*(command[ \t]+)?[ef]?grep[ \t]+(-[^ \t]+[ \t]+)*(-[A-Za-z]*q|--quiet|--silent)/) printf "%s:%d: %s\n", FILENAME, FNR, $0
      open = (t ~ /\|[ \t]*\\?$/)
    }' "$@"
}

echo "T6. 긴 글에서도 헛되이 실패하지 않는다"
c=0
long="$(awk 'BEGIN { print "the line we look for"; for (i = 0; i < 2800; i++) print "filler line " i " — xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx" }')"
[[ "${#long}" -ge 150000 ]] && c=$((c + 1)) || echo "      (1) the text must be longer than a pipe holds: ${#long}"
bad=0; for (( i = 0; i < 300; i++ )); do grep -q 'the line we look for' <<<"$long" || bad=$((bad + 1)); done
[[ $bad -eq 0 ]] && c=$((c + 1)) || echo "      (2) false failures: $bad/300"
if [[ $c -eq 2 ]]; then ok "OK [T6] 2/2 false failures 0/300"; else fail "[T6] $c/2"; fi

echo
echo "T7. 저장소에 옛 모양이 없고, 다시 들어오면 알린다"
c=0
q="grep -q"; g="LC_ALL=C grep"   # 아래 본보기 줄을 이 파일 자신이 세지 않게 나눠 적는다
{ printf '%s\n' '#!/usr/bin/env bash' "# echo x | $q x — 설명 줄" "echo x | $q x" "[[ -f a ]] || $q x a" "echo x \\" "  | $g -Fxq -- x" "echo x |" "  grep -qE x" "$q x <<<\"\$y\"" "echo x | grep -c q"; } > "$WORK/old.sh"
o="$(piped_quiet_grep "$WORK/old.sh")"
[[ "$(cut -d: -f2 <<<"$o" | tr '\n' ' ')" == "3 6 8 " ]] && c=$((c + 1)) || echo "      (1) the sample must be caught at lines 3, 6 and 8: $o"
[[ "$o" == "$WORK/old.sh:3: "* ]] && c=$((c + 1)) || echo "      (2) the report names the file and the line: $o"
files=(); while IFS= read -r f; do files+=( "$f" ); done < <(find "$ROOT/core" "$ROOT/tests" "$ROOT/tools" -name '*.sh' -type f 2>/dev/null | LC_ALL=C sort)
[[ ${#files[@]} -ge 100 ]] && c=$((c + 1)) || echo "      (3) shell files looked at: ${#files[@]}"
found="$(piped_quiet_grep "${files[@]}")"
tests="$(grep -cE '(^|/)tests/' <<<"${found//"$ROOT"\//}" || true)"; all="$(grep -c . <<<"$found" || true)"
[[ "$tests" -eq 0 ]] && c=$((c + 1)) || echo "      (4) test lines left: $tests"
[[ $((all - tests)) -eq 0 ]] && c=$((c + 1)) || echo "      (5) product lines left: $((all - tests))"
[[ -z "$found" ]] || { echo "      글을 먼저 다 받은 뒤 here-string 으로 찾는다"; sed "s|^$ROOT/|        |" <<<"$found"; }
if [[ $c -eq 5 ]]; then ok "OK [T7] 5/5 test lines 0 · product lines 0 in ${#files[@]} files"; else fail "[T7] $c/5"; fi

echo
echo "T8. 긴 글에서도 판정이 짧은 글과 같다"
c=0
command -v jq >/dev/null 2>&1 || { echo "jq 없음 — 이 검사는 jq 가 필요하다" >&2; exit 1; }
filler="$(awk 'BEGIN { for (i = 0; i < 4000; i++) print "echo filler line " i " — xxxxxxxxxxxxxxxxxxxxxxxxxxxx" }')"
try() {  # <이름> <명령> → 그 명령을 돌린 뒤 프로젝트 파일에 쓰는 시도가 "액션 없음"으로 거절되면 1, 아니면 0
  local d="$WORK/$1" o; mkdir -p "$d/scv/journal" "$d/scv/promote" "$d/src" "$d/state"
  printf '%s\n' '{"SCV_LANG":"korean","SCV_MODEL_PROMPTING":"off"}' > "$d/scv/scv_settings.json"
  printf '%s\n' "$2" > "$d/cmd.txt"
  (cd "$d" && jq -Rsc --arg c "$d" '{cwd:$c,session_id:"s1",tool_name:"ShellTool",tool_input:{command:.}}' "$d/cmd.txt" > "$d/in.json" \
    && SCV_GUARD_STATE="$d/state" SCV_GUARD_SCRIPTS="$CORE/scripts" SCV_GUARD_MODE=gate-bash bash "$GUARD" < "$d/in.json" >/dev/null 2>&1)
  o="$(cd "$d" && SCV_GUARD_STATE="$d/state" SCV_GUARD_SCRIPTS="$CORE/scripts" SCV_GUARD_MODE=gate-write bash "$GUARD" 2>/dev/null \
    <<<"$(jq -cn --arg c "$d" --arg f "$d/src/app.js" '{cwd:$c,session_id:"s1",tool_name:"Write",tool_input:{file_path:$f,content:"x"}}')")"
  grep -c 'no SCV action has run' <<<"$o" || true
}
SCV_CMD="bash $CORE/scripts/status.sh"
[[ "$(try none "ls src")" == 1 ]] && c=$((c + 1)) || echo "      (1) without an SCV command the write is refused"
[[ "$(try short "$SCV_CMD")" == 0 ]] && c=$((c + 1)) || echo "      (2) a short SCV command leaves the permit"
bad=0; for k in 1 2 3 4 5; do [[ "$(try "long$k" "$SCV_CMD"$'\n'"$filler")" == 0 ]] || bad=$((bad + 1)); done
[[ $bad -eq 0 ]] && c=$((c + 1)) || echo "      (3) a 200KB command must leave the same permit: refused $bad/5"
if [[ $c -eq 3 ]]; then ok "OK [T8] 3/3 a long command is judged like a short one"; else fail "[T8] $c/3"; fi

echo
echo "── $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
