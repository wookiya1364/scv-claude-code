#!/usr/bin/env bash
# pr-precheck.sh (lib) — PR 전 검사(core/scripts/pr-precheck.sh)의 판단과 글 만들기.
#
#   scv_precheck_decide        검사를 건너뛸지 · 지난 통과를 다시 쓸지 · 돌릴지
#   scv_precheck_start_line    시작을 알리는 한 줄(지난번에 걸린 초)
#   scv_precheck_pass_line     통과를 알리는 한 줄
#   scv_precheck_fail_summary  기록에서 실패한 시험 이름과 실패 줄 고르기
#
# 읽기(설정 · git) · 명령 돌리기 · 통과 기록 쓰기는 pr-precheck.sh 가 한다. 여기는 글만 받고 글만 낸다.
# 통과 기록은 한 줄이다: <작업 폴더 내용의 지문><TAB><걸린 초><TAB><명령>.
# 언어 인자는 설정 SCV_LANG 의 값이다 — korean · ko 면 한국어, 그 밖은 영어.
# 맥(bash 3.2) · 리눅스 공통.

# @pure
# 역할: PR 전 검사를 건너뛸지 · 지난 통과를 다시 쓸지 · 돌릴지 정한다 — 명령이 비면 skip, 명령과 지문이 지난 통과 기록과 같으면 reuse
# 종류: 판정/release
# 예: '' k1 '' → "skip"
# 예: '  ' k1 $'k1\t54\tbash t.sh' → "skip"
# 예: 'bash t.sh' k1 $'k1\t54\tbash t.sh' → "reuse"
# 예: 'bash t.sh' k2 $'k1\t54\tbash t.sh' → "run"
# 예: 'bash u.sh' k1 $'k1\t54\tbash t.sh' → "run"
# 예: 'bash t.sh' '' $'\t54\tbash t.sh' → "run"
# 예: 'bash t.sh' k1 '' → "run"
# <명령> <지금 지문> <지난 통과 기록> → skip | reuse | run. 지문이 비면(git 저장소가 아님) 늘 run.
scv_precheck_decide() {
  local cmd="${1:-}" key="${2:-}" stamp="${3:-}" tab=$'\t' skey rest scmd
  [[ -n "${cmd//[[:space:]]/}" ]] || { printf 'skip'; return 0; }
  if [[ -n "$key" && "$stamp" == *"$tab"*"$tab"* ]]; then
    skey="${stamp%%"$tab"*}"; rest="${stamp#*"$tab"}"; scmd="${rest#*"$tab"}"
    [[ "$skey" == "$key" && "$scmd" == "$cmd" ]] && { printf 'reuse'; return 0; }
  fi
  printf 'run'
}

# @pure
# 역할: PR 전 검사의 시작을 알리는 한 줄을 만든다 — 지난 통과 기록에 걸린 초가 있으면 그 값을, 없으면 측정한 적 없다고 적는다
# 종류: 조립/release
# 예: korean 'bash t.sh' $'k1\t54\tbash t.sh' → "PR 전 검사 시작 — 지난번 54초 걸림 · 명령: bash t.sh"
# 예: korean 'bash t.sh' '' → "PR 전 검사 시작 — 걸린 시간을 아직 측정한 적 없음 · 명령: bash t.sh"
# 예: english 'bash t.sh' $'k1\t54\tbash t.sh' → "PR precheck started — took 54s last time · command: bash t.sh"
# 예: '' 'bash t.sh' $'k1\tx\tbash t.sh' → "PR precheck started — no time measured yet · command: bash t.sh"
# <언어> <명령> <지난 통과 기록> → 한 줄(줄바꿈 없음)
scv_precheck_start_line() {
  local lang="${1:-}" cmd="${2:-}" stamp="${3:-}" tab=$'\t' rest secs=""
  if [[ "$stamp" == *"$tab"*"$tab"* ]]; then
    rest="${stamp#*"$tab"}"; secs="${rest%%"$tab"*}"
    [[ "$secs" =~ ^[0-9]+$ ]] || secs=""
  fi
  case "$lang" in
    korean|ko)
      if [[ -n "$secs" ]]; then printf 'PR 전 검사 시작 — 지난번 %s초 걸림 · 명령: %s' "$secs" "$cmd"
      else printf 'PR 전 검사 시작 — 걸린 시간을 아직 측정한 적 없음 · 명령: %s' "$cmd"; fi ;;
    *)
      if [[ -n "$secs" ]]; then printf 'PR precheck started — took %ss last time · command: %s' "$secs" "$cmd"
      else printf 'PR precheck started — no time measured yet · command: %s' "$cmd"; fi ;;
  esac
}

# @pure
# 역할: PR 전 검사의 통과를 알리는 한 줄을 만든다 — 셋째 인자가 reused 면 같은 내용으로 이미 통과해 다시 돌지 않았다고 적는다
# 종류: 조립/release
# 예: korean 54 → "PR 전 검사 통과 — 54초"
# 예: korean 54 reused → "PR 전 검사 건너뜀 — 같은 내용으로 이미 통과함(그때 54초)"
# 예: english 54 → "PR precheck passed — 54s"
# 예: '' 54 reused → "PR precheck skipped — already passed on the same content (54s then)"
# <언어> <걸린 초> [reused] → 한 줄(줄바꿈 없음)
scv_precheck_pass_line() {
  local lang="${1:-}" secs="${2:-0}" how="${3:-}"
  case "$lang" in
    korean|ko)
      if [[ "$how" == reused ]]; then printf 'PR 전 검사 건너뜀 — 같은 내용으로 이미 통과함(그때 %s초)' "$secs"
      else printf 'PR 전 검사 통과 — %s초' "$secs"; fi ;;
    *)
      if [[ "$how" == reused ]]; then printf 'PR precheck skipped — already passed on the same content (%ss then)' "$secs"
      else printf 'PR precheck passed — %ss' "$secs"; fi ;;
  esac
}

# @deterministic
# 역할: 검사 기록(표준입력)에서 실패한 시험 이름과 실패 줄을 한도만큼 고르고, 마지막 줄에 한 줄 요약을 붙인다 — 실패 표시가 없으면 끝의 몇 줄
# 종류: 고르기/release
# 예: korean 3 <<< $'==> test-a.sh\n  ✓ ok\n==> test-b.sh\n  ✖ FAIL: 줄이 없다\ntest-b: PASS=1 FAIL=1' → $'실패한 시험: test-b.sh\n  ✖ FAIL: 줄이 없다\nPR 전 검사 실패 — 실패한 시험: test-b.sh · 첫 실패 줄: ✖ FAIL: 줄이 없다'
# 예: english 3 <<< $'PASS     1s  tests/test-a.sh\nFAIL     3s  tests/test-b.sh\n  ✖ FAIL: no row\nrun-focused: pass=1 fail=1 jobs=4 wall=3s' → $'failed tests: tests/test-b.sh\n  ✖ FAIL: no row\nPR precheck failed — failed tests: tests/test-b.sh · first failing line: ✖ FAIL: no row'
# 예: korean 2 <<< $'a\nb\nc' → $'  b\n  c\nPR 전 검사 실패 — 마지막 줄: c'
# <언어> <줄 수 한도> + 표준입력: 기록 글 → 요약 줄들.
# 시험 이름은 겹쳐 돌리는 실행기의 'FAIL  <초>s  <이름>' 줄에서, 없으면 마지막 '==> <이름>' 줄에서 읽는다(차례로 도는
# 실행기는 첫 실패에서 멈추므로 마지막 이름이 실패한 시험이다). 실패 줄은 ✖ · 'FAIL:' · 'not ok' · 'ERROR' · 'Error:' 가 든 줄이다.
# awk 글 안에 부등호를 쓰지 않는다(크기 비교는 같지 않음으로, 꺾쇠 글자는 \\076 으로): 순수성 검사가 부등호를 파일 읽기 · 쓰기와 가르지 못한다.
scv_precheck_fail_summary() {
  local lang="${1:-}" max="${2:-8}"
  [[ "$max" =~ ^[0-9]+$ && "$max" -gt 0 ]] || max=8
  LC_ALL=C awk -v lang="$lang" -v max="$max" '
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t\r]+$/, "", s); return s }
    BEGIN { ko = (lang == "korean" || lang == "ko") }
    /^FAIL[ \t]+[0-9]+s[ \t]+/ { names = names (names == "" ? "" : ", ") $3; par = 1; next }
    index($0, "==\076 ") == 1 { if (!par) { last = trim(substr($0, 5)); nf = 0 } next }
    {
      line = trim($0); if (line == "") next
      tail[++nt] = line
      if (index(line, "\342\234\226") || line ~ /FAIL:|^not ok|ERROR|Error:/) { if (nf != max) fails[++nf] = line }
    }
    END {
      if (names == "") names = last
      if (names != "") print (ko ? "실패한 시험: " : "failed tests: ") names
      if (nf != 0) { for (i = 1; i != nf + 1; i++) print "  " fails[i]; first = fails[1] }
      else if (nt != 0) { s = nt - max + 1; if (s ~ /^-/ || s == 0) s = 1; for (i = s; i != nt + 1; i++) print "  " tail[i] }
      head = ko ? "PR 전 검사 실패" : "PR precheck failed"
      if (names != "") head = head " — " (ko ? "실패한 시험: " : "failed tests: ") names
      if (nf != 0) print head (names != "" ? " · " : " — ") (ko ? "첫 실패 줄: " : "first failing line: ") first
      else if (nt != 0) print head (names != "" ? " · " : " — ") (ko ? "마지막 줄: " : "last line: ") tail[nt]
      else print head
    }'
}
