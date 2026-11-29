#!/usr/bin/env bash
# dead-code.sh — 이번 일이 안 쓰게 만든 코드와, 없어진 함수를 부르는 시험을 찾는다 (0.107.0+, 계획 20261129-wookiya1364-one-shot-loop).
#
#   dead-code.sh check [--base <커밋>] [--root <저장소>]
#
# 출력(줄마다 하나):
#   DEAD: <파일>: <함수>            이번 일이 부르는 곳을 없앴거나, 새로 만들고 부르지 않은 함수(시험만 부르는 것 포함) — 지운다
#   STALE-TEST: <시험 파일>: <함수>  이번 일이 지운 함수를 아직 부르는 시험 — 고치거나 지운다
#   OLD: <파일>: <함수>             전부터 안 쓰이던 함수 — 보이기만 한다(막지 않는다)
#   KEPT: <파일>: <함수> — <이유>    남기는 목록(scv/core/dead-code.keep, "이름<탭>이유")에 적힌 이름
#   DEAD_CODE: dead=N stale-tests=N old=N kept=N   (마지막 줄)
# Exit: 0 깨끗함(또는 볼 것이 없음) · 1 DEAD 나 STALE-TEST 가 남음 · 2 잘못된 인자
#
# 보는 범위: 일을 시작하기 전의 코드(--base, 없으면 기준 가지와 갈라진 지점 — 그 가지 위에서 일하면 마지막 커밋)와 지금 사이에 바뀐
# 코드 파일(셸 · JS/TS · 파이썬 · Go · 사전이 원본인 프로젝트는 러스트)에 정의된 함수. 쓰는 곳은 저장소 전체에서 이름으로 찾는다 —
# 주석 줄 · 그 함수의 정의 줄 · 문서(.md) · SCV 기록 폴더 · 순수 함수 사전은 세지 않고, 시험 파일에서만 부르는 함수는 안 쓰는 것으로 본다.
# 이름으로 찾는 어림이다: 이름을 조립해 부르거나 저장소 밖에서 부르는 함수는 남기는 목록에 이유와 함께 적는다.
# git 저장소가 아니거나 바뀐 코드 파일이 없으면 아무것도 보지 않고 0 으로 끝난다. 순수부: lib/dead-code.sh.
set -uo pipefail

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
# shellcheck source=lib/dead-code.sh
source "$SCRIPT_DIR/lib/dead-code.sh"
# shellcheck source=lib/pure-declare.sh
source "$SCRIPT_DIR/lib/pure-declare.sh"
# shellcheck source=lib/settings.sh
source "$SCRIPT_DIR/lib/settings.sh" 2>/dev/null || true
# shellcheck source=lib/pr-flow.sh
source "$SCRIPT_DIR/lib/pr-flow.sh" 2>/dev/null || true

# @effect dc_usage
# 이유: 사용법을 표준 오류에 쓰고 끝낸다
dc_usage() { sed -n '4,4p' "${BASH_SOURCE[0]}" | sed 's/^#   //' >&2; exit 2; }

# @effect dc_setting
# 이유: 설정 파일에서 값을 읽는다(없으면 둘째 인자)
dc_setting() {
  local v=""
  declare -F settings_get >/dev/null 2>&1 && v="$(settings_get "$1" 2>/dev/null | tr -d '"' | tr -d "'" || true)"
  printf '%s' "${v:-${2:-}}"
}

# @effect dc_before_ref
# 이유: 이 일을 시작하기 전의 코드가 있는 커밋을 git 에서 찾는다 — 기준 가지와 갈라진 지점, 그 가지 위에서 일하면 마지막 커밋
dc_before_ref() {
  local head base ref
  head="$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null)"; head="${head#origin/}"
  base=""; declare -F scv_pr_base_branch >/dev/null 2>&1 && base="$(scv_pr_base_branch "" "$(dc_setting SCV_PR_BASE "")" "$head" 2>/dev/null)"
  base="${base:-${head:-main}}"
  for ref in "origin/$base" "$base"; do
    ref="$(git merge-base HEAD "$ref" 2>/dev/null)" && [[ -n "$ref" ]] && { printf '%s' "$ref"; return 0; }
  done
  git rev-parse --verify --quiet HEAD 2>/dev/null
}

# @effect dc_defs
# 이유: 파일 목록의 본문(지금은 작업 파일, 전은 git 의 그 커밋)을 읽어 "함수 이름<탭>파일" 줄들을 낸다
dc_defs() {
  local ref="$1" files="$2" f lang body n
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    lang="$(scv_pd_lang "$f" "$RS")"; [[ -n "$lang" ]] || continue
    if [[ -n "$ref" ]]; then body="$(git show "$ref:$f" 2>/dev/null | head -c 2097152)" || continue
    else [[ -f "$f" && ! -L "$f" ]] || continue; body="$(head -c 2097152 "$f" 2>/dev/null)"; fi
    while IFS= read -r n; do [[ -n "$n" ]] && printf '%s\t%s\n' "$n" "$f"; done <<< "$(scv_pd_functions "$lang" "$body")"
  done <<< "$files"
}

# 이름이 낱말로 나오는 줄만 고른다. 첫 묶음(\036 한 글자 줄 앞)은 이름들, 뒤는 "경로:줄 번호:줄 글". 줄 글을 낱말로 잘라 이름 표에서 찾는다 —
# 이름마다 줄을 다시 훑지 않는다. 글자 · 숫자 · 밑줄 · $ 밖의 글자가 든 이름(몇 개 안 된다)만 줄에 들어 있는지 따로 본다.
_DC_PICK_AWK='
part == 0 && $0 == "\036" { part = 1; next }
part == 0 { if ($0 == "") next; if ($0 ~ /^[A-Za-z0-9_$]+$/) want[$0] = 1; else odd[++no] = $0; next }
{
  if (!match($0, /^[^:]*:[0-9]+:/)) next
  path = substr($0, 1, RLENGTH); sub(/:[0-9]+:$/, "", path); text = substr($0, RLENGTH + 1)
  s = text; hit = 0
  while (match(s, /[A-Za-z_$][A-Za-z0-9_$]*/)) {
    if (substr(s, RSTART, RLENGTH) in want) { hit = 1; break }
    s = substr(s, RSTART + RLENGTH)
  }
  if (!hit) for (i = 1; i in odd; i++) if (index(text, odd[i])) { hit = 1; break }
  if (hit) printf "%s\t%s\n", path, text
}'

# @effect dc_grep
# 이유: 이름들이 나오는 줄을 저장소에서 찾아 "경로<탭>줄 글"로 낸다 — 지금(작업 파일 + 새 파일) 또는 그 커밋의 모습에서.
# 코드의 모든 줄을 git 으로 한 번 내보내고 한 번 훑는다. 이름 목록을 git grep 에 통째로 주던 방식은 이름 369개에 CPU 6분을 썼다(이름 × 줄).
dc_grep() {
  local ref="$1" names_file="$2"
  [[ -s "$names_file" ]] || return 0
  { cat "$names_file"; printf '\036\n'
    if [[ -n "$ref" ]]; then git grep -I -n --full-name -e '' "$ref" -- . "${EXCL[@]}" 2>/dev/null | sed -E 's/^[^:]*://'
    else git grep --untracked -I -n --full-name -e '' -- . "${EXCL[@]}" 2>/dev/null; fi
  } | LC_ALL=C awk "$_DC_PICK_AWK"
}

[[ "${1:-}" == check ]] || dc_usage
shift
BASE_ARG=""; ROOT=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --base) BASE_ARG="${2:-}"; shift 2 2>/dev/null || dc_usage ;;
    --root) ROOT="${2:-}"; shift 2 2>/dev/null || dc_usage ;;
    *) dc_usage ;;
  esac
done
[[ -z "$ROOT" ]] || cd "$ROOT" 2>/dev/null || { echo "dead-code.sh: 폴더가 없다: $ROOT" >&2; exit 2; }
TOP="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "DEAD_CODE: dead=0 stale-tests=0 old=0 kept=0 (git 저장소가 아님 — 보지 않음)"; exit 0; }
cd "$TOP" || exit 0

SCV_SUB="${SCV_DIR_NAME:-scv}"
# 사전이 원본인 프로젝트만 러스트를 본다(선언 검사와 같은 기준).
RS=""; [[ -f "$SCV_SUB/core/catalog/pure/SOURCE" ]] && RS=on
EXCL=(":(exclude)$SCV_SUB" ':(exclude)*.md' ':(exclude)graft')
KEEP=""; [[ -f "$SCV_SUB/core/dead-code.keep" && ! -L "$SCV_SUB/core/dead-code.keep" ]] && KEEP="$(head -c 65536 "$SCV_SUB/core/dead-code.keep" 2>/dev/null)"

REF="$BASE_ARG"; [[ -n "$REF" ]] || REF="$(dc_before_ref)"
if [[ -n "$REF" ]] && ! git rev-parse --verify --quiet "$REF^{commit}" >/dev/null 2>&1; then
  echo "dead-code.sh: 커밋을 찾을 수 없다: $REF" >&2; exit 2
fi

TMP="$(mktemp -d 2>/dev/null || echo "/tmp/scv-dead.$$")"; mkdir -p "$TMP" 2>/dev/null
trap 'rm -rf "$TMP"' EXIT

# 바뀐 파일: 추적 파일의 차이(전 ↔ 지금 작업 파일) + 새 파일. 지워진 파일은 '전' 쪽 정의만 읽는다.
CHANGED="$( { [[ -n "$REF" ]] && git diff --name-only "$REF" -- . "${EXCL[@]}" 2>/dev/null; git ls-files --others --exclude-standard -- . "${EXCL[@]}" 2>/dev/null; } | LC_ALL=C sort -u )"
if [[ -z "$CHANGED" ]]; then echo "DEAD_CODE: dead=0 stale-tests=0 old=0 kept=0 (바뀐 코드 파일 없음)"; exit 0; fi

NOW_DEFS="$(dc_defs "" "$CHANGED")"
OLD_DEFS=""; [[ -n "$REF" ]] && OLD_DEFS="$(dc_defs "$REF" "$CHANGED")"
# 시험 파일에 정의된 함수는 보지 않는다 — 시험 도우미는 시험 실행기가 부른다.
NOW_DEFS="$(while IFS=$'\t' read -r n f; do [[ -n "$n" && "$(scv_dead_is_test "$f")" == 0 ]] && printf '%s\t%s\n' "$n" "$f"; done <<< "$NOW_DEFS")"
OLD_DEFS="$(while IFS=$'\t' read -r n f; do [[ -n "$n" && "$(scv_dead_is_test "$f")" == 0 ]] && printf '%s\t%s\n' "$n" "$f"; done <<< "$OLD_DEFS")"
NOW_NAMES="$(printf '%s\n' "$NOW_DEFS" | cut -f1 | sed '/^$/d' | LC_ALL=C sort -u)"
OLD_NAMES="$(printf '%s\n' "$OLD_DEFS" | cut -f1 | sed '/^$/d' | LC_ALL=C sort -u)"
GONE_NAMES="$(LC_ALL=C comm -23 <(printf '%s\n' "$OLD_NAMES") <(printf '%s\n' "$NOW_NAMES") | sed '/^$/d')"
# 정의가 든 파일은 안 바뀌고 부르는 줄만 지워진 함수도 본다: 지워진 줄의 낱말 가운데 저장소의 정의 줄에도 나오는 것이 후보다.
CALLEES=""
if [[ -n "$REF" ]]; then
  DEFRE='(^|[^A-Za-z0-9_$])[A-Za-z_][A-Za-z0-9_:.-]*[[:space:]]*\(\)|function[[:space:]]|(const|let|var)[[:space:]]+[A-Za-z_$][A-Za-z0-9_$]*[[:space:]]*[:=]|def[[:space:]]+[A-Za-z_]|^func[[:space:]]|fn[[:space:]]+[A-Za-z_]'
  GONE_TOK="$(git diff -U0 --no-color "$REF" -- . "${EXCL[@]}" 2>/dev/null | grep '^-[^-]' | grep -oE '[A-Za-z_$][A-Za-z0-9_$]*' | LC_ALL=C sort -u | head -n 5000)"
  if [[ -n "$GONE_TOK" ]]; then
    DEF_TOK="$(git grep -I -h -E "$DEFRE" -- . "${EXCL[@]}" 2>/dev/null | grep -oE '[A-Za-z_$][A-Za-z0-9_$]*' | LC_ALL=C sort -u)"
    CALLEES="$(scv_dead_callees "$GONE_TOK" "$DEF_TOK")"
  fi
fi
ALL_NAMES="$(printf '%s\n%s\n%s\n' "$NOW_NAMES" "$GONE_NAMES" "$CALLEES" | sed '/^$/d' | LC_ALL=C sort -u)"
if [[ -z "$ALL_NAMES" ]]; then echo "DEAD_CODE: dead=0 stale-tests=0 old=0 kept=0 (볼 함수 없음)"; exit 0; fi

printf '%s\n' "$ALL_NAMES" > "$TMP/names"
NOW_REFS="$(scv_dead_refs "$ALL_NAMES" "$(dc_grep "" "$TMP/names")")"

# 지금 안 쓰이는 이름: 쓰는 곳이 0 이고, 지금 정의가 있다(바뀐 파일에서 찾았거나 저장소 어딘가의 정의 줄).
UNUSED_NOW="$(printf '%s\n' "$NOW_REFS" | awk -F'\t' '$2 == 0 && $3 > 0 { print $1 }' | LC_ALL=C sort -u)"
UNUSED_NOW="$(printf '%s\n%s\n' "$UNUSED_NOW" "$(LC_ALL=C comm -12 <(printf '%s\n' "$NOW_REFS" | awk -F'\t' '$2 == 0 { print $1 }' | LC_ALL=C sort -u) <(printf '%s\n' "$NOW_NAMES"))" | sed '/^$/d' | LC_ALL=C sort -u)"
# 그 이름들만 '전'의 모습에서 다시 센다 — 전에도 있었는지, 그때는 쓰였는지.
OLD_REFS=""
if [[ -n "$REF" && -n "$UNUSED_NOW" ]]; then
  printf '%s\n' "$UNUSED_NOW" > "$TMP/was"
  OLD_REFS="$(scv_dead_refs "$UNUSED_NOW" "$(dc_grep "$REF" "$TMP/was")")"
fi

DEAD=0; STALE=0; OLDN=0; KEPT=0
while IFS= read -r n; do
  [[ -n "$n" ]] || continue
  f="$(printf '%s\n' "$NOW_DEFS" | awk -F'\t' -v n="$n" '$1 == n { print $2; exit }')"
  [[ -n "$f" ]] || f="$(printf '%s\n' "$NOW_REFS" | awk -F'\t' -v n="$n" '$1 == n { print $5; exit }')"
  [[ -n "$f" ]] || continue   # 정의가 시험 파일에만 있다 — 시험 도우미
  was=0; before=0
  oline="$(printf '%s\n' "$OLD_REFS" | awk -F'\t' -v n="$n" '$1 == n { print; exit }')"
  if [[ -n "$oline" ]]; then
    [[ "$(printf '%s' "$oline" | cut -f3)" =~ ^[1-9][0-9]*$ ]] && was=1
    printf '%s\n' "$OLD_NAMES" | grep -qxF -- "$n" && was=1
    before="$(printf '%s' "$oline" | cut -f2)"
  fi
  v="$(scv_dead_verdict "$was" "${before:-0}" 0)"
  why="$(scv_dead_keep "$n" "$KEEP")"
  if [[ -n "$why" ]]; then printf 'KEPT: %s: %s — %s\n' "$f" "$n" "$why"; KEPT=$((KEPT + 1))
  elif [[ "$v" == old ]]; then printf 'OLD: %s: %s\n' "$f" "$n"; OLDN=$((OLDN + 1))
  else printf 'DEAD: %s: %s\n' "$f" "$n"; DEAD=$((DEAD + 1)); fi
done <<< "$UNUSED_NOW"

# 지운 함수: 지금 어디에도 정의가 없는데(다른 파일로 옮긴 것이 아님) 시험이 아직 부르면 낡은 시험이다.
while IFS= read -r n; do
  [[ -n "$n" ]] || continue
  line="$(printf '%s\n' "$NOW_REFS" | awk -F'\t' -v n="$n" '$1 == n { print; exit }')"
  [[ "$(printf '%s' "$line" | cut -f3)" == 0 ]] || continue
  [[ -z "$(scv_dead_keep "$n" "$KEEP")" ]] || continue
  tests="$(printf '%s' "$line" | cut -f4)"
  [[ -n "$tests" ]] || continue
  while IFS= read -r t; do [[ -n "$t" ]] && { printf 'STALE-TEST: %s: %s\n' "$t" "$n"; STALE=$((STALE + 1)); }; done <<< "${tests//,/$'\n'}"
done <<< "$GONE_NAMES"

echo "DEAD_CODE: dead=$DEAD stale-tests=$STALE old=$OLDN kept=$KEPT"
(( DEAD == 0 && STALE == 0 ))
