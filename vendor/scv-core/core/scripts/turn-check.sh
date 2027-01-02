#!/usr/bin/env bash
# turn-check.sh — 턴 끝 계획 기록 검사의 어댑터: 사진 찍기 · 영수증 · 판정 · 선택 답 기록.
# 무언가를 고친 턴은 계획에 기록이 남아야 끝난다(scv_settings.json SCV_TURN_PLAN_CHECK=on, 기본 켬).
#
#   turn-check.sh start   --dir <턴 폴더> | --session <세션>            (표준 입력: 이번 턴 사용자 원문)
#   turn-check.sh touch   --dir <턴 폴더> [--kind write|shell|read] [--call <부름 번호>] [--tool <도구 이름>] <경로>…  (도구 앞: 쓴 파일 · 셸 앞 모습 · 단계 표시를 적음 — 같은 번호는 한 번만, 0.138.0+)
#   turn-check.sh receipt --dir <턴 폴더>            (표준 입력: 도구가 돌릴 명령 글)
#   turn-check.sh stop-begin --dir <턴 폴더>   (종료 훅 맨 처음: '멈춤 시작' 표시 — 판정 전에 끊겨도 다음 말은 새 턴, 0.95.1+)
#   turn-check.sh handed  --dir <턴 폴더>   (종료 훅: 본 세션이 맡기기만 한 턴 — 파일을 훑지 않고 끝 표시만 남긴다)
#   turn-check.sh end     --dir <턴 폴더> [--transcript <대화 기록 파일>]   → TURN_PLAN: pass|block|pass-unrecorded|off · TURN_PLAN_REASON: …
#   turn-check.sh choice  --question <질문> --answer <답> [--plans <묻는 쪽이 적어 둔 계획 이름> --nth <몇째 질문>/<질문 수>]
#   turn-check.sh step    --dir <턴 폴더> --tool <도구 이름>   (도구 앞: 단계 보고 도구면 표시)
#   turn-check.sh write-gate --dir <턴 폴더> [--transcript <대화 기록>] <경로>   (쓰기 도구 앞: 단계 신호 전의 첫 쓰기면 거절할 이유 한 줄)
#   turn-check.sh shell-gate --dir <턴 폴더>   (표준 입력: 셸 명령 — 코드 파일을 셸로 고치면 거절할 이유 한 줄, 같은 명령의 두 번째는 지나감)
#   turn-check.sh plan-gate --dir <턴 폴더> [<경로>]   (표준 입력: 쓰기 도구의 내용, 경로가 없으면 셸 명령 — 검토 표시 없는 새 계획 글이면 거절할 이유 한 줄, 한 턴에 한 번)
#   turn-check.sh ask     --dir <턴 폴더> --tool <도구 이름>   (도구 앞: 선택 도구면 — 일하는 중의 질문이면 거절할 이유 한 줄, 아니면 빈 값)
#   turn-check.sh info                               → TURN_ID: … · TURN_REQ: … (plan-link 이 읽음)
#   turn-check.sh close   --dir <턴 폴더> --kind startup|resume|clear|compact   (세션 시작 훅: 새로 열기 · 다시 열기면 앞 턴을 끝난 것으로 표시)
#
# 사람의 말이 왔는데 앞 턴이 아직 끝나지 않았으면(끝 표시 없음) start 는 새로 시작하지 않고 그 턴을 이어 간다 — 일하는 도중에
# 온 말과 사용자가 멈춘 턴 뒤의 말이 그렇다. 끝 표시는 end 가 통과를 낼 때와 close 가 남긴다.
#
# 호스트 설정 경로(SCV_GUARD_EXEMPT — 래퍼가 도구 앞 훅에 넘김)는 바뀐 파일에서 뺀다.
# 작업 공간 = 이 프로젝트 + SCV_WORKSPACE_REPOS(절대 경로를 : 로 이음) + 그 턴에 쓰기 도구 · 셸 명령이 건드린 저장소.
# 세는 파일 = 바뀐 파일 중 이 세션이 쓴 것(mine): 쓰기 도구에 적힌 파일 + 셸 명령 앞과 다음 도구 앞(또는 턴 끝) 모습의 차이.
# 읽기 도구는 세지 않는다. 계획 20261109-wookiya1364-turn-check-own-files.
# SCV 폴더(scv/)나 그 바로 아래 폴더를 다른 저장소로 연결(symlink)해 둔 프로젝트는, 연결이 가리키는 실제 폴더 안의 파일도 '일'로 세지 않는다(0.88.2+).
# git 저장소는 바뀐 파일 해시 + HEAD, git 아닌 폴더는 파일 목록 · 수정 시각 · 크기로 찍는다.
# 커밋하지 않은 파일의 해시는 지문책(<저널>/.help-turns/.prints/<저장소>)에 적어 두고, 모습이 그대로인 파일은 다시 읽지 않는다(0.138.0+).
# 다시 쓸지는 lib 의 scv_tc_snap_plan 이 가린다. 지문책이 없거나 깨졌거나 쓸 수 없으면 모두 새로 읽는다 — 지워도 되는 폴더다.
# 셸 명령의 비교 구간에 다른 세션이 같은 폴더를 고치면 그 파일은 섞인다(계획의 한계). 어떤 실패도 세션을 막지 않는다 — 판단할 수 없으면 pass.
# 순수부: lib/turn-check.sh. 계획 20261109-wookiya1364-turn-plan-check.
set -uo pipefail

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
# shellcheck source=lib/turn-check.sh
source "$SCRIPT_DIR/lib/turn-check.sh"
# shellcheck source=lib/plan-link.sh
source "$SCRIPT_DIR/lib/plan-link.sh"
# shellcheck source=lib/text.sh
source "$SCRIPT_DIR/lib/text.sh"
# shellcheck source=lib/settings.sh
source "$SCRIPT_DIR/lib/settings.sh" 2>/dev/null || true
# shellcheck source=lib/dash-dropped.sh
source "$SCRIPT_DIR/lib/dash-dropped.sh" 2>/dev/null || true
# 호스트 프로필(래퍼 파일)을 읽되, 환경에 직접 준 값이 있으면 그것을 쓴다(시험 · 다른 호스트).
_tc_e1="${SCV_STEP_TOOL:-}"; _tc_e2="${SCV_STEP_TOOL_ON_FILE:-}"; _tc_e3="${SCV_STEP_TOOL_ON_MARK:-}"; _tc_e4="${SCV_CHOICE_TOOL:-}"
# shellcheck source=lib/host-profile.sh
source "$SCRIPT_DIR/lib/host-profile.sh" 2>/dev/null || true
[[ -n "$_tc_e1" ]] && SCV_STEP_TOOL="$_tc_e1"
[[ -n "$_tc_e2" ]] && SCV_STEP_TOOL_ON_FILE="$_tc_e2"
[[ -n "$_tc_e3" ]] && SCV_STEP_TOOL_ON_MARK="$_tc_e3"
[[ -n "$_tc_e4" ]] && SCV_CHOICE_TOOL="$_tc_e4"

PROJECT="$(pwd -P)"
JDIR="${SCV_JOURNAL_DIR:-scv/journal}"
PROMOTE="${PROMOTE_DIR:-scv/promote}"
ARCHIVE="${ARCHIVE_DIR:-scv/archive}"
MAX_FILES="${SCV_TURN_SNAP_MAX:-20000}"

# @effect usage
# 이유: 사용법을 표준 오류에 쓰고 끝낸다
usage() { sed -n '5,13p' "${BASH_SOURCE[0]}" | sed 's/^#   //' >&2; exit 2; }

# @effect setting
# 이유: 설정 파일에서 값을 읽는다
setting() {
  local v=""
  declare -F settings_get >/dev/null 2>&1 && v="$(settings_get "$1" 2>/dev/null | tr -d '"' | tr -d "'" || true)"
  printf '%s' "${v:-${2:-}}"
}

# @effect enabled
# 이유: 설정을 읽어 검사가 켜졌는지 본다
enabled() { [[ "$(setting SCV_TURN_PLAN_CHECK on)" != off ]]; }

# @effect stat_lines
# 이유: 파일 시스템에서 수정 시각 · 크기를 읽는다(맥 BSD stat · 리눅스 GNU stat 모두)
stat_lines() {
  if stat -f '%m' . >/dev/null 2>&1; then xargs -0 stat -f $'%N\t%m:%z' 2>/dev/null
  else xargs -0 stat -c $'%n\t%Y:%s' 2>/dev/null; fi
}

# @effect stamp_lines
# 이유: 파일의 모습(고친 시각:바뀐 시각:크기:번호:종류)을 읽는다(맥 BSD stat · 리눅스 GNU stat 모두) — 링크는 가리키는 파일을 본다. 디스크 번호(%d)는 넣지 않는다: 맥은 그 이름을 찾느라 파일마다 0.7ms 를 쓴다(1,140개에 0.8초, 2026-12-25 측정)
stamp_lines() {
  if stat -f '%m' . >/dev/null 2>&1; then LC_ALL=C xargs -0 stat -L -f $'%N\t%Fm:%Fc:%z:%i:%Xp' -- 2>/dev/null
  else LC_ALL=C xargs -0 stat -L -c $'%n\t%.9Y:%.9Z:%s:%i:%f' -- 2>/dev/null; fi
}

# @effect stamp_quoted
# 이유: 이름 줄들 가운데 git 이 따옴표로 바꿔 적은 것(탭 · 따옴표가 든 이름)만 진짜 이름으로 파일의 모습을 읽어 "적힌 이름<TAB>모습" 줄로 낸다 — 읽는 사이 파일이 없어져 수가 어긋나면 내지 않는다(그 파일들은 새로 읽는다)
stamp_quoted() {
  local list q name seen; local -a raw=()
  list="$(LC_ALL=C grep '^"' <<<"$1")" || return 0
  seen=""
  while IFS= read -r q <&3 && IFS= read -r name <&4; do
    [[ -e "$name" ]] && { raw+=("$name"); seen+="$q"$'\n'; }
  done 3<<<"$list" 4<<<"$(scv_git_names "$list")"
  [[ ${#raw[@]} -gt 0 ]] || return 0
  list="$(printf '%s\0' "${raw[@]}" | stamp_lines | LC_ALL=C sed $'s/^.*\t//')"
  [[ "$(grep -c '' <<<"$list")" == "${#raw[@]}" ]] || return 0
  paste <(printf '%s' "$seen") <(printf '%s\n' "$list")
}

# @effect git_names
# 이유: git 에게 파일 이름들을 묻는다 — 한글 이름을 숫자로 바꿔 적지 않게 하고, 못 읽으면 빈 글. 탭 · 따옴표가 든 이름은 git 이 따옴표로 적은 꼴 그대로 둔다(한 줄 · 탭 없음이 지켜진다). 견준 뒤 scv_git_names 로 되돌린다
git_names() { git -c core.quotepath=off "$@" 2>/dev/null; }

# @effect book_dir
# 이유: 지문책을 두는 폴더(저널의 턴 폴더 안 — git 이 보지 않는다)를 만들고 "지금" 을 알 기준 파일을 새로 써서 그 자리를 낸다. 링크이거나 쓸 수 없으면 빈 글: 지문책 없이 모두 읽는다
book_dir() {
  local d="$JDIR/.help-turns"
  [[ "$d" == /* ]] || d="$PROJECT/$d"
  [[ ! -L "$d" && ! -L "$d/.prints" ]] || return 0
  [[ -d "$d/.prints" ]] || mkdir -p "$d/.prints" 2>/dev/null || return 0
  printf x 2>/dev/null > "$d/.prints/now" && printf '%s' "$d/.prints"
}

# @effect read_prints
# 이유: 목록 파일의 경로들을 지금 폴더에서 읽어 "경로<TAB>지문" 줄을 낸다 — 보통 파일이 아니면 gone, 읽을 수 없으면 빈 지문. git 은 읽지 못한 파일 하나에서 멈추므로 그 파일만 빈 지문으로 두고 나머지를 이어서 읽는다. git 의 이 명령은 경로를 저장소 맨 위에서 찾으므로, 아래 폴더면(둘째 값: 맨 위에서 본 이 폴더의 자리) 그 자리를 앞에 붙인다
read_prints() {
  local list="$1" at="${2:-}" top="." p name tries=0
  if [[ -n "$at" ]]; then top="$(git rev-parse --show-toplevel 2>/dev/null)"; [[ -n "$top" ]] || top="."; fi
  while IFS= read -r p; do
    name="$p"; [[ "$p" != '"'* ]] || name="$(scv_git_names "$p")"
    if [[ ! -f "$name" ]]; then printf '%s\tgone\n' "$p"; elif [[ ! -r "$name" ]]; then printf '%s\t\n' "$p"; else printf '%s\n' "$p" >&3; fi
  done < "$list" 3> "$list.ok"
  while [[ -s "$list.ok" ]]; do
    : > "$list.got"
    (( tries++ < 20 )) && SCV_AT="$at" LC_ALL=C awk 'BEGIN { at = in_q = ENVIRON["SCV_AT"]; gsub(/[\\"]/, "\\\\&", in_q) } /^"/ { print "\"" in_q substr($0, 2); next } { print at $0 }' "$list.ok" \
      | git -C "$top" hash-object --stdin-paths > "$list.got" 2>/dev/null
    LC_ALL=C awk -v rest="$list.rest" -v all="$(( tries > 20 ))" '
      part == 1 { got[++n] = $0; next }
      FNR <= n { print $0 "\t" got[FNR]; next }
      FNR == n + 1 || all { print $0 "\t"; next }
      { print > rest }' part=1 "$list.got" part=2 "$list.ok"
    [[ -s "$list.rest" ]] || break
    mv -f "$list.rest" "$list.ok"
  done
}

# @effect snap_git
# 이유: git 저장소의 커밋하지 않은 파일마다 "경로<TAB>지문" 줄을 낸다(보통 파일이 아니면 gone). 지난번과 모습이 같은 파일은 지문책의 지문을 쓰고 나머지만 읽어 지문책에 적는다 — 가르는 일은 scv_tc_snap_plan. 읽은 묶음마다 적어, 훅이 한도에 끊겨도 다음에는 남은 것만 읽는다
snap_git() {
  local root="$1" files conf books book="" w="$RUN" part parts=0 keep=0 at
  cd "$root" 2>/dev/null || return 0
  # 이름은 모두 이 폴더에서 본 것으로 받는다 — diff 는 그냥 두면 저장소 맨 위에서 본 이름을 낸다
  files="$( { git_names diff --name-only --relative HEAD; git_names ls-files -o --exclude-standard; } | LC_ALL=C sort -u)"
  [[ -n "$files" ]] || return 0
  at="$(git rev-parse --show-prefix 2>/dev/null)"
  conf="$(git config --get-regexp '^(core\.(autocrlf|eol|safecrlf)|filter\.)' 2>/dev/null)"
  [[ -z "$conf" ]] || conf="$(printf '%s' "$conf" | cksum)"
  conf="prints 1 $conf"
  books="$(book_dir)"; [[ -z "$books" ]] || book="$books/$(key_of "$root")"
  # 새 지문책을 만들 때 청소한다: 끊긴 훅이 남긴 쓰다 만 것과, 두 주 동안 고치지 않은 저장소의 것(없으면 새로 읽을 뿐이다).
  [[ -z "$book" || -f "$book" ]] || find "$books" -type f \( -name '.part.*' -mmin +10 -o -mtime +14 \) -exec rm -f {} + 2>/dev/null
  { printf '%s\n' "$conf"; [[ -n "$book" && -f "$book" && ! -L "$book" ]] && cat "$book"
    printf '\n\036\n%s\n' "${books:+$books/now}"   # 앞의 빈 줄: 끝이 잘린 지문책이 가르는 줄에 붙지 않게
    printf '%s\n' ${books:+"$books/now"} "$files" | LC_ALL=C grep -v '^"' | tr '\n' '\0' | stamp_lines
    stamp_quoted "$files"
    printf '\036\n'; printf '%s\n' "$files" | git_names check-attr --stdin -a
    printf '\036\n%s\n' "$files"; } | scv_tc_snap_plan > "$w/plan"
  : > "$w/new"
  IFS=$'\t' read -r _ parts keep < "$w/plan"
  for (( part = 1; part <= ${parts:-0}; part++ )); do
    LC_ALL=C awk -F'\t' -v g="$part" '($1 == "+" || $1 == "-") && $4 == g { print $2 }' "$w/plan" > "$w/ask"
    read_prints "$w/ask" "$at" >> "$w/new"
    [[ -n "$book" && "${keep:-0}" != 0 ]] || continue
    { printf '%s\n' "$conf"; { cat "$w/new"; printf '\036\n'; cat "$w/plan"; } | scv_tc_snap_merge book; } 2>/dev/null > "$books/.part.$$" \
      && mv -f "$books/.part.$$" "$book" 2>/dev/null || rm -f "$books/.part.$$" 2>/dev/null
  done
  { cat "$w/new"; printf '\036\n'; cat "$w/plan"; } | scv_tc_snap_merge photo
}

# @effect snap_root
# 이유: 폴더 하나를 읽어 "경로<TAB>지문" 줄들로 찍는다 — git 이면 바뀐 파일 해시, 아니면 모든 파일의 시각 · 크기
snap_root() {
  local root="$1" n
  if git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then snap_git "$root"
  else
    n="$(cd "$root" && find . \( -name node_modules -o -name .git -o -name scv -o -name .venv -o -name dist -o -name build \) -prune -o -type f -print 2>/dev/null | head -n $((MAX_FILES + 1)) | wc -l | tr -d ' ')"
    (( n > MAX_FILES )) && { printf '@too-many\t%s\n' "$n"; return 0; }
    ( cd "$root" && find . \( -name node_modules -o -name .git -o -name scv -o -name .venv -o -name dist -o -name build \) -prune -o -type f -print0 2>/dev/null | stat_lines | sed 's#^\./##' )
  fi | LC_ALL=C sort
}

# @effect record_roots
# 이유: SCV 폴더와 그 바로 아래 폴더 중 연결(symlink)인 것이 가리키는 실제 경로를 읽는다 — 기록 폴더를 다른 저장소에 둔 프로젝트용
record_roots() {
  local base d r
  base="$(dirname "$PROMOTE")"
  for d in "$base" "$base"/*; do
    [[ -L "$d" && -d "$d" ]] || continue
    r="$(cd "$d" 2>/dev/null && pwd -P)" && [[ -n "$r" ]] && printf '%s\n' "$r"
  done
  return 0
}

# @effect head_of
# 이유: git 저장소의 HEAD 를 읽는다
head_of() { git -C "$1" rev-parse HEAD 2>/dev/null || true; }

# @pure
# 역할: 폴더 경로를 사진 파일 이름으로 바꾼다 — 슬래시 · 빈칸을 밑줄로
# 종류: 변환
# 예: "/Users/a/b c" → "_Users_a_b_c"
key_of() {
  # / 와 빈칸은 한 바이트 글자다 — 바이트 단위로 바꿔도 같은 글이 나온다.
  # 옛 셸은 바꿀 곳이 많은 긴 글을 통째로 바꾸면 길이의 제곱으로 느려서, 128바이트씩 잘라 바꾼다(새 셸은 4096바이트씩).
  local LC_ALL=C s="$1" c out="" i=0 n step=128
  [[ ${BASH_VERSINFO[0]} -ge 4 ]] && step=4096
  n=${#s}
  while [[ $i -lt $n ]]; do
    c="${s:i:step}"; c="${c//\//_}"; out+="${c// /_}"; i=$((i + step))
  done
  printf '%s' "$out"
}

# @effect snap_now
# 이유: 폴더의 지금 사진을 임시 폴더에 찍어 그 자리(SNAP)와 HEAD(HEAD_NOW)를 남긴다. 스크립트가 한 번 도는 동안 폴더마다 한 번만 찍는다 — 정산 · 새 사진 · 턴 끝이 같은 사진을 쓴다. 두 값을 남기므로 하위 셸에서 부르지 않는다
snap_now() {
  local k; k="$(key_of "$1")"
  [[ -n "$RUN" ]] || RUN="$(mktemp -d 2>/dev/null || { mkdir "/tmp/scv-tc.$$" && printf '/tmp/scv-tc.%s' "$$"; } 2>/dev/null)"
  if [[ -z "$RUN" ]]; then SNAP=/dev/null; HEAD_NOW="$(head_of "$1")"; return 0; fi
  SNAP="$RUN/snap.$k"
  if [[ ! -f "$SNAP" ]]; then snap_root "$1" > "$SNAP" 2>/dev/null; head_of "$1" > "$RUN/head.$k"; fi
  HEAD_NOW="$(<"$RUN/head.$k")"
}

# @effect take_snap
# 이유: 폴더를 찍어 턴 폴더에 사진 · HEAD 를 쓴다(이미 찍었으면 그대로 둔다)
take_snap() {
  local root="$1" k; k="$(key_of "$root")"
  [[ -f "$S/snap.$k" ]] && return 0
  snap_now "$root"
  cp "$SNAP" "$S/snap.$k" 2>/dev/null || : > "$S/snap.$k"
  printf '%s\n' "$HEAD_NOW" > "$S/head.$k"
  grep -qxF "$root" "$S/roots" 2>/dev/null || printf '%s\n' "$root" >> "$S/roots"
}

# @effect plan_texts
# 이유: 진행 중 계획 파일들과, 이번 턴에 보관한 계획 파일들을 읽는다
plan_texts() {
  local f
  for f in "$PROMOTE"/*/PLAN.md; do [[ -f "$f" ]] && cat "$f" && printf '\n'; done
  # 이번 턴에 보관한 계획의 글도 읽는다(0.91.2+) — 턴 도중 보관하면 그 턴에 남긴 기록이 진행 중 자리에서 사라져
  # "기록 없음"으로 막혔다. 보관 기록 파일이 턴 시작 표시보다 새것인 계획만 본다(예전에 보관된 것은 읽지 않는다).
  [[ -n "${S:-}" && -f "$S/id" ]] || return 0
  for f in "$ARCHIVE"/*/ARCHIVED_AT.md; do
    [[ -f "$f" && "$f" -nt "$S/id" && -f "${f%/*}/PLAN.md" ]] && cat "${f%/*}/PLAN.md" && printf '\n'
  done
  return 0
}

# @effect active_plans
# 이유: 계획 파일들을 읽어 진행 중(in_progress · testing) 계획 이름을 최근에 고친 것부터 낸다
active_plans() {
  local f st
  for f in $(ls -t "$PROMOTE"/*/PLAN.md 2>/dev/null); do
    st="$(scv_plan_fm_get "$(cat "$f")" status)"
    [[ "$st" == in_progress || "$st" == testing ]] && basename "$(dirname "$f")"
  done
}

# 계획 파일마다(이름은 그 폴더) 글 길이 · 일의 길이 · 상태를 센다. 일의 길이에서는 일하지 않아도 스크립트가 적는 것을 뺀다: 선택 답,
# 다른 일의 예외 · 기록 없음 줄, 저절로 붙는 완료 줄, 상태 줄, 안 본 단계(look) 줄, 이력 제목, 빈 줄. 저절로 만든 계획(origin: auto)은 글을 훅이 쓰므로 단계 줄과
# 진행 같은 기록만 세고 앞에 a 를 붙인다. 길이는 바이트다. 턴마다 돌아서 awk 한 번으로 모든 파일을 읽는다(계획 32개에 CPU 0.04초).
_TC_SIZES_AWK='
  function begin(s) {
    if (name != "") printf "%s\t%d\t%s\t%s\n", name, total, (auto ? "a" noted : work), state
    name = s; total = work = noted = auto = head = block = 0; state = "-"
  }
  FNR == 1 { n = split(FILENAME, p, "/"); begin(p[n - 1]) }
  { n = length($0) + 1; total += n }
  $0 == "---" { head++ }
  head == 1 && /^status: / { state = substr($0, 9); next }
  head == 1 && /^look: / { next }
  head == 1 && $0 == "origin: auto" { auto = 1 }
  /^- \*\*[0-9]/ {
    block = "work"
    if (/^- \*\*[0-9-]+ (예외|기록 없음|[0-9:]+ 선택)\*\* / || (/^- \*\*[0-9-]+ 완료\*\* / && !/사람이 확인해/)) block = "script"
    else if (/^- \*\*[0-9-]+ (접수|안 맞음|옮김|다시 엶)\*\* /) block = "hook"
  }
  !/^(- \*\*[0-9]|  )/ { block = 0 }
  block != "script" && $0 != "" && $0 != "## 변경 이력" { work += n }
  block == "work" || /^[0-9]+\. / { noted += n }
  END { begin("") }'

# @effect plan_sizes
# 이유: 계획 파일들을 한 번에 읽어 "이름<TAB>글 길이<TAB>일의 길이<TAB>상태" 줄들을 낸다 — 턴이 시작될 때 적어 두고, 선택 답이 올 때 견준다
plan_sizes() {
  local f; local -a list=()
  for f in "$PROMOTE"/*/PLAN.md; do [[ ! -f "$f" || ! -r "$f" ]] || list+=("$f"); done
  [[ ${#list[@]} -eq 0 ]] || LC_ALL=C awk "$_TC_SIZES_AWK" "${list[@]}" 2>/dev/null || true
}

# @effect handled_plans
# 이유: 계획 파일들의 길이 · 상태 · 고친 시각을 읽어 이번 턴이 다룬 계획 이름을 최근에 고친 것부터 낸다 — 가리는 법은 scv_tc_plan_handled
handled_plans() {
  local LC_ALL=C
  local f d was now start="" sizes newer NL=$'\n' T=$'\t'
  [[ -f "$S/id" ]] || return 0
  [[ -f "$S/plan-sizes" ]] && start="$NL$(<"$S/plan-sizes")$NL"
  sizes="$NL$(plan_sizes)$NL"
  for f in $(ls -t "$PROMOTE"/*/PLAN.md 2>/dev/null); do
    d="${f%/PLAN.md}"; d="${d##*/}"
    [[ "$sizes" == *"$NL$d$T"* ]] || continue
    now="${sizes#*"$NL$d$T"}"; was="@none"
    if [[ -n "$start" ]]; then was=""; [[ "$start" != *"$NL$d$T"* ]] || was="${start#*"$NL$d$T"}"; fi
    newer=0; [[ "$f" -nt "$S/id" ]] && newer=1
    [[ "$(scv_tc_plan_handled "${was%%"$NL"*}" "${now%%"$NL"*}" "$newer")" == yes ]] && printf '%s\n' "$d"
  done
  return 0
}

# @effect choice_put
# 이유: 표준 입력의 선택 답들(줄마다 하나, 안의 줄바꿈은 \x1f)을 계획 하나의 변경 이력에 쓴다
choice_put() {
  local f="$PROMOTE/$1/PLAN.md" t n line
  t="$(cat "$f"; printf x)"; t="${t%x}"
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    n="$(scv_plan_history_add "$t" "${line//$'\x1f'/$'\n'}"; printf x)"; t="${n%x}"
  done
  printf '%s' "$t" > "$f"
}

# @effect choice_log
# 이유: 표준 입력의 선택 답들을 턴 기록(.turn-plan.log)에 한 줄씩 내려놓는다 — 적을 계획이 없는 답. 이 턴의 요청을 함께 적는다
choice_log() {
  local line tag
  tag="$(scv_tc_req_tag "$(cat "${S:-}/id" 2>/dev/null)" "$(cat "${S:-}/req" 2>/dev/null)")"
  mkdir -p "$JDIR" 2>/dev/null
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    printf '%s\n' "$(scv_tc_choice_log_line "$(date +%Y-%m-%dT%H:%M:%S)" "${line//$'\x1f'/$'\n'}" "$tag")" >> "$JDIR/.turn-plan.log" 2>/dev/null || true
  done
}

# @effect choice_named
# 이유: 열린 계획의 폴더 이름을 읽어, 묻는 쪽이 적어 둔 계획들에 선택 답 하나를 쓴다. 어느 계획의 일도 아니라고 적었으면 턴 기록에 남긴다.
# 적어 둔 것이 없으면 1 을 내고 아무것도 쓰지 않는다 — 그때는 이번 턴이 다룬 계획을 고르는 choice_flush 의 몫이다
choice_named() {
  local f open="" list slug
  [[ -n "$NAMED" ]] || return 1
  for f in "$PROMOTE"/*/PLAN.md; do [[ ! -f "$f" ]] || { f="${f%/PLAN.md}"; open="$open${f##*/}"$'\n'; }; done
  list="$(scv_tc_choice_plans "$NAMED" "$NTH" "$open")"
  case "$list" in
    "") return 1 ;;
    -) choice_log <<< "$1"; CF=logged ;;
    *) while IFS= read -r slug; do choice_put "$slug" <<< "$1"; done <<< "$list"; CF="recorded:${list//$'\n'/ }" ;;
  esac
}

# @effect choice_flush
# 이유: 들고 있던 선택 답(상태 폴더의 choices)을 이번 턴이 다룬 계획의 변경 이력에 쓰고 비운다. 다룬 계획이 없으면 이 턴에 앞의 답을
# 적은 계획(choice-plan)에, 그것도 없으면 그대로 두고, 턴이 끝난 때(drop)에는 턴 기록에 내려놓는다 — 결과를 CF 에 남긴다(recorded:<계획> · logged · held)
choice_flush() {
  local mode="${1:-hold}" slug last=""
  CF=held
  [[ -s "$S/choices" ]] || return 0
  [[ ! -s "$S/choice-plan" ]] || IFS= read -r last < "$S/choice-plan"
  slug="$(scv_tc_choice_target "$(handled_plans)"$'\n'"$last")"
  if [[ -n "$slug" && -f "$PROMOTE/$slug/PLAN.md" ]]; then
    choice_put "$slug" < "$S/choices"
    printf '%s\n' "$slug" > "$S/choice-plan"
    rm -f "$S/choices"
    CF="recorded:$slug"
  elif [[ "$mode" == drop ]]; then
    choice_log < "$S/choices"
    rm -f "$S/choices"
    CF=logged
  fi
  return 0
}

# @effect step_call_lines
# 이유: 대화 기록 파일의 끝 8 ~ 9MB 에서 단계 보고 도구의 이름과 도구 호출 표시가 함께 든 줄의 끝 쪽(200줄)을 읽는다
# 끝 쪽만 읽는 것은 이 길이 대시보드를 켠 세션에서 턴마다 돌기 때문이다. 맥에서 30MB 를 통째로 훑으면 0.28초,
# tail -c 로 끝을 자르면 0.58초, dd 로 끝 16MB 를 건너뛰어 읽으면 0.16초였다(2026-11-13 실측) — 그래서 dd 로 건너뛴다.
# 이번 턴의 호출은 파일의 끝 쪽에 있다(이 저장소의 긴 턴이 1.5MB 안팎). 잘린 첫 줄은 세는 함수가 버린다.
step_call_lines() {
  local f="$1" sz skip=0
  sz="$(wc -c < "$f" 2>/dev/null | tr -d '[:space:]')"
  [[ "$sz" =~ ^[0-9]+$ ]] || return 0
  (( sz > 8388608 )) && skip=$(( sz / 1048576 - 8 ))
  dd if="$f" bs=1048576 skip="$skip" 2>/dev/null | LC_ALL=C grep -F -- "$2" | LC_ALL=C grep -F -- 'tool_use' | tail -n 200
}

# @effect turn_started_at
# 이유: 턴 번호 파일의 고친 시각을 읽어 UTC 글(2026-01-01T00:00:00 꼴)로 낸다(맥 BSD · 리눅스 GNU 둘 다) — 읽지 못하면 빈 글
turn_started_at() {
  local m
  if m="$(stat -f '%m' "$S/id" 2>/dev/null)" && [[ "$m" =~ ^[0-9]+$ ]]; then date -u -r "$m" +%Y-%m-%dT%H:%M:%S 2>/dev/null
  elif m="$(stat -c '%Y' "$S/id" 2>/dev/null)" && [[ "$m" =~ ^[0-9]+$ ]]; then date -u -d "@$m" +%Y-%m-%dT%H:%M:%S 2>/dev/null
  fi
}

# @effect step_needed
# 이유: 호스트 설정 파일과 이 프로젝트의 같은 이름 설정을 읽어 대시보드(단계 보고 도구)가 켜졌는지 본다 — 래퍼가 준 파일 · 표시가 없으면 "no". 표시가 "이름@배포처": true 꼴이면 이름만 견준다(배포처는 옮겨진다). 켜 두었어도 이 세션에 그 도구가 없다고 매 턴 훅이 적어 두었으면(.dash-gone 의 gone · missing) "no" — 부를 수 없는 도구를 요구하지 않는다
step_needed() {
  local f="${SCV_STEP_TOOL_ON_FILE:-}" mark="${SCV_STEP_TOOL_ON_MARK:-}" text shared="" own="" at state=""
  [[ -n "${SCV_STEP_TOOL:-}" && -n "$f" && -n "$mark" ]] || { printf 'no'; return 0; }
  at="${f/#\~/$HOME}"
  [[ -f "$at" ]] || { printf 'no'; return 0; }
  text="$(head -c 262144 "$at" 2>/dev/null)"
  if [[ "$mark" != *@* ]] || ! declare -F scv_dash_on >/dev/null; then scv_tc_step_on "$text" "$mark"; return 0; fi
  { IFS= read -r shared; IFS= read -r own; } <<< "$(scv_dash_project_files "$f")"
  if [[ -n "$shared" && -f "$PROJECT/$shared" ]]; then shared="$(head -c 262144 "$PROJECT/$shared" 2>/dev/null)"; else shared=""; fi
  if [[ -n "$own" && -f "$PROJECT/$own" ]]; then own="$(head -c 262144 "$PROJECT/$own" 2>/dev/null)"; else own=""; fi
  [[ "$(scv_dash_on "$mark" "$text" "$shared" "$own")" == on ]] || { printf 'no'; return 0; }
  if [[ -f "$DIR/.dash-gone" && ! -L "$DIR/.dash-gone" ]]; then IFS=$'\t' read -r _ state _ < "$DIR/.dash-gone" || true; fi
  case "$state" in gone|missing) printf 'no' ;; *) printf 'yes' ;; esac
}

# @effect wrote_here
# 이유: 도구 앞 훅이 남긴 이 턴의 표시(.lead-marks)를 읽어, 본 세션이 스스로 파일을 썼는지 답한다 — 표시 파일이 없으면(지휘 방식을 안 씀) 썼다고 본다
wrote_here() {
  [[ -s "$DIR/.lead-marks" && ! -L "$DIR/.lead-marks" ]] || return 0
  grep -qx wrote "$DIR/.lead-marks" 2>/dev/null
}

# @effect detour_missing
# 이유: 계획 파일들을 읽어, 이번 턴에 새로 생긴 계획(턴 시작 때의 계획 크기 목록에 없음)이 다른 열린 계획의 이름을 적었는데
# 멈춤 기록이 없으면 "새 계획 열린 계획"을 낸다 — 판정은 순수 함수 scv_tc_detour_named
detour_missing() {
  local f d t open named before
  before="$(cut -f1 "$S/plan-sizes" 2>/dev/null)"
  [[ -f "$S/plan-sizes" ]] || return 0
  open="$(for f in "$PROMOTE"/*/PLAN.md; do
    [[ -f "$f" ]] || continue
    # planned 는 뺀다 — 시작하지 않은 계획은 멈출 일이 없다. "그 계획 다음에 만든다"고 차례만 적은 것이다(0.140.0)
    case "$(scv_plan_fm_get "$(cat "$f")" status)" in (in_progress|testing|paused) basename "$(dirname "$f")" ;; esac
  done)"
  for f in "$PROMOTE"/*/PLAN.md; do
    [[ -f "$f" ]] || continue
    d="$(basename "$(dirname "$f")")"
    grep -qxF -- "$d" <<<"$before" && continue
    t="$(head -c 262144 "$f" 2>/dev/null)"
    named="$(scv_tc_detour_named "$d" "$t" "$open")"
    [[ -n "$named" ]] && { printf '%s %s' "$d" "$named"; return 0; }
  done
  return 0
}

# @effect orphan_return
# 이유: 계획 파일들을 읽어, 보류시킨 계획(paused_by)이 이미 보관됐는데 아직 보류인 계획이 있으면 그 보관된 계획 이름을 낸다
orphan_return() {
  local f t by
  for f in "$PROMOTE"/*/PLAN.md; do
    [[ -f "$f" ]] || continue
    t="$(cat "$f")"
    [[ "$(scv_plan_fm_get "$t" status)" == paused ]] || continue
    by="$(scv_plan_fm_get "$t" paused_by)"
    [[ -n "$by" && ! -d "$PROMOTE/$by" && -d "$ARCHIVE/$by" ]] && { printf '%s' "$by"; return 0; }
  done
}

# @effect real_path
# 이유: 파일 시스템을 읽어 경로의 실제 폴더(링크 풂)를 찾는다 — 아직 없는 파일은 폴더만 풀고, 폴더도 없으면 그대로
real_path() {
  local p="$1" d
  [[ "$p" == /* ]] || p="$PROJECT/$p"
  d="$(cd "$(dirname "$p")" 2>/dev/null && pwd -P)" || { printf '%s' "$p"; return 0; }
  printf '%s/%s' "$d" "$(basename "$p")"
}

# @effect pend_snap
# 이유: 셸 명령이 돌기 전 저장소 모습을 '대기 사진'으로 찍어 상태 폴더에 쓴다 — 다음 도구 앞이나 턴 끝에 정산한다
pend_snap() {
  local root="$1" k; k="$(key_of "$root")"
  snap_now "$root"
  cp "$SNAP" "$S/pend.$k" 2>/dev/null || : > "$S/pend.$k"
  printf '%s\n' "$HEAD_NOW" > "$S/phead.$k"
  grep -qxF "$root" "$S/pend-roots" 2>/dev/null || printf '%s\n' "$root" >> "$S/pend-roots"
}

# @effect first_of_call
# 이유: 도구 부름 하나에 훅이 둘 도는 호스트에서, 먼저 온 훅인지 표시 파일(calls/<부름 번호>)을 만들어 본다 — 늦게 온 쪽은 찍지 않는다. 번호가 없거나 표시를 만들 수 없으면 언제나 찍는다
first_of_call() {
  local at="$S/calls/$CALL"
  [[ "$CALL" =~ ^[A-Za-z0-9_-]{1,120}$ ]] || return 0
  [[ ${#PATHS[@]} -eq 0 ]] || at="$at.$(printf '%s\n' "${PATHS[@]}" | cksum | tr -cd 0-9)"
  [[ -d "$S/calls" ]] || mkdir "$S/calls" 2>/dev/null
  ( set -C; : > "$at" ) 2>/dev/null || [[ ! -e "$at" ]]
}

# @effect moved_files
# 이유: 셸 명령이 HEAD 를 옮겼을 때 달라진 파일 가운데 이 자리에서 만든 커밋이 바꾼 것만 git 에서 읽어 낸다 — pull · merge · checkout 으로 받아 온 남의 커밋은 이 세션의 변경이 아니다. git 의 옮긴 기록(reflog)이 없으면 가릴 수 없으므로 달라진 파일을 모두 낸다
moved_files() {
  local root="$1" h0="$2" h1="$3" all log own
  all="$(git_names -C "$root" diff --name-only --relative "$h0" "$h1")"
  [[ -n "$all" ]] || return 0
  log="$(git -C "$root" log -g -n 1000 --format='%H%x09%gs' HEAD 2>/dev/null)"
  if [[ "${log%%$'\t'*}" != "$h1" ]]; then printf '%s' "$all"; return 0; fi
  own="$(scv_tc_made_here "$log" "$(git -C "$root" rev-list "$h0..$h1" 2>/dev/null)")"
  [[ -n "$own" ]] || return 0
  LC_ALL=C awk 'NR == FNR { a[$0] = 1; next } $0 != "" && ($0 in a) && !s[$0]++' <(printf '%s\n' "$all") <(printf '%s\n' "$own" | git_names -C "$root" log --no-walk --stdin --cc --name-only --relative --format=)
}

# @effect settle
# 이유: 대기 사진과 지금 모습을 견줘 앞 셸 명령이 바꾼 파일을 '내 파일'(mine)에 적고 대기 사진을 지운다
settle() {
  local root k a b d h0 h1
  [[ -s "$S/pend-roots" ]] || return 0
  while IFS= read -r root; do
    [[ -n "$root" ]] || continue
    k="$(key_of "$root")"
    a="@too-many"; [[ ! -f "$S/pend.$k" ]] || a="$(<"$S/pend.$k")"   # 대기 사진이 없으면(다른 훅이 먼저 정산함) 견줄 것이 없다
    if [[ "$a" != @too-many* ]]; then
      snap_now "$root"; b="$(<"$SNAP")"; h1="$HEAD_NOW"
      d=""; [[ "$a" == "$b" ]] || d="$(scv_tc_diff "$a" "$b")"
      h0="$(cat "$S/phead.$k" 2>/dev/null)"
      [[ -n "$h0" && "$h0" != "$h1" ]] && d="$d"$'\n'"$(moved_files "$root" "$h0" "$h1")"
      d="$(scv_tc_abs_paths "$root" "$(scv_git_names "$d")")"
      # 본 세션의 셸 명령이 도는 중일 수 없으면(지난 턴 끝 뒤로 셸을 안 썼고 뒤로 보낸 것도 없음), 에이전트의 셸 명령 앞뒤로 바뀐 것은
      # 본 세션이 한 일이 아니다. 도는 중일 수 있으면 지금처럼 본 세션 몫으로 둔다.
      if [[ -s "$S/pend-agent" && ! -e "$S/lead-shell" && ! -e "$S/lead-shell-bg" ]] && agent_watched "$root"; then
        held_add "$(<"$S/pend-agent")" "$d" s
      else add_mine "$d"; fi
    fi
    rm -f "$S/pend.$k" "$S/phead.$k"
  done < "$S/pend-roots"
  rm -f "$S/pend-roots" "$S/pend-agent"
}

# @effect held_add
# 이유: 에이전트가 고친 파일을 "에이전트<탭>경로<탭>길(w 쓰기 도구 · s 셸)<탭>턴 번호" 줄로 적는다 — 본 세션 몫으로 세지 않되, 그 에이전트가 기록 대조 없이 끝나면 본 세션이 챙긴다
held_add() {
  local f row id; id="$(cat "$S/id" 2>/dev/null)"
  [[ ! -L "$S/held" ]] || return 0
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    row="$1"$'\t'"$f"$'\t'"$3"$'\t'"$id"
    grep -qxF -- "$row" "$S/held" 2>/dev/null || printf '%s\n' "$row" >> "$S/held" 2>/dev/null || true
  done <<< "$2"
}

# @effect held_drop
# 이유: 에이전트가 고친 파일 목록에서 주어진 상태(seen · owe)의 에이전트 줄을 뺀다 — 대조를 받았거나 본 세션이 챙긴 것은 다시 묻지 않는다
held_drop() {
  local left
  [[ -s "$S/held" && ! -L "$S/held" ]] || return 0
  left="$(LC_ALL=C awk -F'\t' -v drop="$2" '$0 == "\036" { part = 1; next } !part { st[$1] = $2; next } $2 != "" && (($1 in st) ? st[$1] : "owe") != drop' <<<"$1"$'\n\036\n'"$(<"$S/held")")"
  printf '%s' "${left:+$left$'\n'}" > "$S/held" 2>/dev/null || true
}

# @effect agent_watched
# 이유: 저장소가 이 프로젝트이거나 같은 저장소의 다른 작업 폴더인지 git 에서 읽어 본다 — 에이전트의 끝 대조(record.sh)는 그 안의 파일만 기록을 요구하므로, 다른 저장소의 파일은 지금처럼 본 세션 몫으로 센다
agent_watched() {
  local a b
  [[ "$1" != "$PROJECT" ]] || return 0
  a="$(cd "$1" 2>/dev/null && cd "$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd -P)" || return 1
  b="$(cd "$PROJECT" 2>/dev/null && cd "$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd -P)" || return 1
  [[ -n "$a" && "$a" == "$b" && "$a" == */.git ]]
}

# @effect agent_listed
# 이유: 지휘 장부에 이 에이전트를 맡긴 줄이 있고 기록 대조가 켜져 있는지 본다 — 그럴 때만 에이전트가 끝날 때 기록을 요구받는다
agent_listed() {
  [[ -n "$1" && "${SCV_RECORD_CHECK:-on}" != off && -s "$JDIR/.lead-ledger" && ! -L "$JDIR/.lead-ledger" ]] || return 1
  LC_ALL=C awk -F'\t' -v a="$1" '$1 == "launch" && $4 == a { f = 1; exit } END { exit !f }' "$JDIR/.lead-ledger" 2>/dev/null
}

# @effect agents_now
# 이유: 지휘 장부와 기록 장부를 읽어 맡긴 에이전트마다의 상태(run · seen · owe)를 낸다 — 기록 대조를 꺼 두었거나 장부가 없으면 빈 값(모두 본 세션 몫)
agents_now() {
  local l="$JDIR/.lead-ledger" r="$JDIR/.record-ledger" t=""
  [[ "${SCV_RECORD_CHECK:-on}" != off && -s "$l" && ! -L "$l" && ! -L "$r" ]] || return 0
  [[ ! -s "$r" ]] || t="$(LC_ALL=C grep -E $'^(pass|clean|unknown|unmatched)\t' "$r" 2>/dev/null)"
  scv_tc_agents_state "$(LC_ALL=C grep -E $'^(launch|resume|end|close)\t' "$l" 2>/dev/null)" "$t"
}

# @effect owed_files
# 이유: 기록 대조 없이 끝난 에이전트의 파일 가운데 아직 커밋되지 않았고 진행 중 계획 어디에도 적히지 않은 것을 낸다(프로젝트 기준 경로)
owed_files() {
  local f rel
  while IFS= read -r f; do
    [[ "$f" == "$PROJECT"/* ]] || continue
    rel="${f#"$PROJECT"/}"
    [[ -n "$(git -C "$PROJECT" status --porcelain -- "$rel" 2>/dev/null)" ]] || continue
    grep -qF -- "$rel" <<<"$(LC_ALL=C grep -hE '^  - 파일: ' "$PROMOTE"/*/PLAN.md 2>/dev/null)" && continue
    printf '%s\n' "$rel"
  done <<< "${1:-}"
}

# 목록에 아직 없는 줄만 내보낸다 — \036 한 글자 줄 앞은 지금 목록, 뒤는 새 줄들.
_SCV_TC_AWK_NEWMINE='part == 0 && $0 == "\036" { part = 1; next }
    part == 0 { m[$0] = 1; next }
    $0 != "" && !($0 in m) { m[$0] = 1; print }'

# @effect add_mine
# 이유: '내 파일' 목록 파일에 아직 없는 경로만 덧붙인다 — 쓸 때마다 같은 경로가 쌓여 한 세션에 44만 줄이 된 일을 막는다
add_mine() {
  [[ -n "${1:-}" ]] || return 0
  { [[ -f "$S/mine" ]] && cat "$S/mine"; printf '\036\n%s\n' "$1"; } | LC_ALL=C awk "$_SCV_TC_AWK_NEWMINE" >> "$S/mine" 2>/dev/null || true
}

# @effect other_claims
# 이유: 이 턴이 시작된 뒤 고쳐진 다른 세션의 목록 파일을 읽어 두 변수에 담는다 — OC_WROTE(남이 쓰기 도구로 쓴 파일)와 OC_HOME(이 턴에 들어간 다른 저장소가 집인 세션이 그 저장소 안에서 제 것으로 적은 파일). 내 턴 폴더와 끝난 세션의 옛 목록은 읽지 않는다
other_claims() {
  local me d root f g
  OC_WROTE=""; OC_HOME=""
  [[ -f "$S/id" ]] || return 0
  me="$(cd "$S" 2>/dev/null && pwd -P)" || return 0
  for d in "$JDIR"/.help-turns/*/.turn-plan "$JDIR/.turn-plan"; do
    f="$d/wrote"; g="$d/held"
    [[ ( "$f" -nt "$S/id" || "$g" -nt "$S/id" ) && ! -L "$d" ]] || continue
    [[ "$(cd "$d" 2>/dev/null && pwd -P)" != "$me" ]] || continue
    [[ ! "$f" -nt "$S/id" ]] || OC_WROTE+="$(cat "$f" 2>/dev/null)"$'\n'
    # 다른 세션의 에이전트가 쓰기 도구로 쓴 파일 — 전에는 그 세션의 wrote 에 들어 있었다
    [[ ! "$g" -nt "$S/id" ]] || OC_WROTE+="$(LC_ALL=C awk -F'\t' '$3 == "w" { print $2 }' "$g" 2>/dev/null)"$'\n'
  done
  [[ -s "$S/roots" ]] || return 0
  while IFS= read -r root; do
    [[ -n "$root" && "$root" != "$PROJECT" && -d "$root/scv/journal" ]] || continue
    for d in "$root"/scv/journal/.help-turns/*/.turn-plan "$root/scv/journal/.turn-plan"; do
      f="$d/wrote"; g="$d/mine"
      [[ "$f" -nt "$S/id" || "$g" -nt "$S/id" ]] || continue
      [[ ! -L "$d" && "$(cd "$d" 2>/dev/null && pwd -P)" != "$me" ]] || continue
      [[ "$f" -nt "$S/id" ]] && OC_WROTE+="$(cat "$f" 2>/dev/null)"$'\n'
      [[ "$g" -nt "$S/id" ]] && OC_HOME+="$(grep -F -- "$root/" "$g" 2>/dev/null)"$'\n'
    done
  done < "$S/roots"
}

# @effect mine_now
# 이유: '내 파일' 목록 파일을 읽어, 다른 세션의 파일을 뺀 목록을 낸다 — 다른 세션의 목록이 없으면 파일을 그대로 낸다(지금과 같은 결과). 목록 파일은 고치지 않는다
mine_now() {
  [[ -s "$S/mine" ]] || return 0
  other_claims
  # 이 세션이 맡긴 에이전트가 이 턴에 고친 파일도 뺀다 — 기록은 그 에이전트가 끝날 때 요구받는다(record.sh stop-check)
  OC_WROTE+="${HELD_COVERED:-}"
  if [[ -z "${OC_WROTE//$'\n'/}" && -z "${OC_HOME//$'\n'/}" ]]; then cat "$S/mine" 2>/dev/null; return 0; fi
  scv_tc_foreign_drop "$(cat "$S/mine" 2>/dev/null)" "$(cat "$S/wrote" 2>/dev/null)" "$OC_WROTE" "$OC_HOME" "$PROJECT"
  printf '\n'
}

# @effect changed_lines
# 이유: 이번 턴에 바뀐 파일들의 바뀐 줄 수를 git 과 파일에서 읽어 더한다(작은 일의 한도 검사) — 다른 저장소의 파일과 셀 수 없는 것은 0 으로 둔다
changed_lines() {
  local f n=0 a d
  while IFS= read -r f; do
    [[ -n "$f" && "$f" != *:* ]] || continue
    if git -C "$PROJECT" ls-files --error-unmatch -- "$f" >/dev/null 2>&1; then
      while IFS=$'\t' read -r a d _; do
        [[ "$a" =~ ^[0-9]+$ ]] && n=$((n + a)); [[ "$d" =~ ^[0-9]+$ ]] && n=$((n + d))
      done < <(git -C "$PROJECT" diff --numstat HEAD -- "$f" 2>/dev/null)
    elif [[ -f "$PROJECT/$f" && ! -L "$PROJECT/$f" ]]; then
      a="$(wc -l < "$PROJECT/$f" 2>/dev/null | tr -d ' ')"; [[ "$a" =~ ^[0-9]+$ ]] && n=$((n + a))
    fi
  done <<< "${1:-}"
  printf '%s' "$n"
}

# @effect state_dir
# 이유: 턴 폴더 안 상태 폴더 경로를 정하고 만든다 — 링크면 쓰지 않는다
state_dir() {
  local d="$1"
  [[ -n "$d" && ! -L "$d" ]] || return 1
  S="$d/.turn-plan"
  [[ ! -L "$S" ]] || return 1
  mkdir -p "$S" 2>/dev/null
}

# @effect root_of
# 이유: 경로가 든 git 저장소 맨 위를 찾는다(파일 시스템을 읽음). 프로젝트가 큰 저장소의 아래 폴더이고 경로가 프로젝트 안이면 프로젝트를 낸다 — 시작할 때 이미 찍은 폴더라, 큰 저장소를 통째로 또 찍지 않는다
root_of() {
  local p="$1" d top
  [[ "$p" == /* ]] || p="$PROJECT/$p"
  d="$p"; [[ -d "$d" ]] || d="$(dirname "$d")"
  while [[ -n "$d" && ! -d "$d" ]]; do d="$(dirname "$d")"; done
  top="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" || return 0
  if [[ "$PROJECT" == "$top"/* ]]; then
    d="$(cd "$d" 2>/dev/null && pwd -P)"
    [[ "$d/" != "$PROJECT"/* ]] || top="$PROJECT"
  fi
  printf '%s\n' "$top"
}

# @effect write_place
# 이유: 파일 시스템과 git 을 읽어, 쓰려는 파일이 놓일 폴더의 실제 경로와 그 폴더가 깃 저장소 안인지(yes|no)를 탭으로 이어 낸다 — 아직 없는 폴더는 있는 윗폴더로 본다. 알 수 없으면 빈 글
write_place() {
  local d; d="$(dirname "$1")"
  if [[ ! -d "$d" ]]; then
    case "$1" in *..*) return 0 ;; esac
    while [[ -n "$d" && "$d" != / && ! -d "$d" ]]; do d="$(dirname "$d")"; done
  fi
  d="$(cd "$d" 2>/dev/null && pwd -P)" || return 0
  [[ -n "$d" ]] || return 0
  if git -C "$d" rev-parse --git-dir >/dev/null 2>&1; then printf '%s\tyes' "$d"; else printf '%s\tno' "$d"; fi
}

# @effect shell_place_verdict
# 이유: 셸 명령이 쓰는 파일 하나가 놓일 자리를 파일 시스템과 git 에서 확인해 pass(폴더를 옮긴 뒤 프로젝트 밖 · 깃 저장소 밖에 씀) 또는 keep 을 낸다 — 폴더를 알 수 없으면 keep
shell_place_verdict() {
  local cwd real ingit
  cwd="$(scv_tc_shell_cwd_at "$1" "$2" "$PROJECT")"
  [[ -n "$cwd" && "$cwd" != . ]] || { printf keep; return 0; }
  # 프로젝트 경로는 두 꼴로 본다(실제 경로와 셸이 아는 경로) — 한 꼴에서라도 폴더가 다르거나 모름이면 막는다
  if [[ "$PWD" != "$PROJECT" && "$(scv_tc_shell_cwd_at "$1" "$2" "$PWD")" != "$cwd" ]]; then printf keep; return 0; fi
  [[ "$cwd" == /* ]] || cwd="$PROJECT/$cwd"
  IFS=$'\t' read -r real ingit <<< "$(write_place "$cwd/$2")"
  scv_tc_shell_scratch_pass "${real:-}" "$PROJECT" "${ingit:-yes}"
}

# @effect shell_bad_write
# 이유: 막을 참인 셸 명령을 차례대로 따라가며(shell-writes.py — 명령 안의 변수 · cd · 여기 문서) 실제로 쓰는 코드 파일마다 자리를 파일 시스템과 git 에서 확인해, 프로젝트 · 깃 저장소 안이거나 자리를 모르는 첫 파일을 낸다 — 모두 그 밖이면 빈 글, 명령을 끝까지 읽지 못했으면 실패(1)
shell_bad_write() {
  local rows kind p real ingit rel n=0 seen=$'\n'
  command -v python3 >/dev/null 2>&1 && [[ -f "$SCRIPT_DIR/shell-writes.py" ]] || return 1
  rows="$(printf '%s' "$1" | python3 -I "$SCRIPT_DIR/shell-writes.py" "$PROJECT" "$PWD" 2>/dev/null)"
  [[ "${rows##*$'\n'}" == END ]] || return 1
  while IFS=$'\t' read -r kind p; do
    [[ "$kind" == A || "$kind" == '?' ]] || continue
    if [[ "$kind" == '?' ]]; then printf '%s' "$p"; return 0; fi
    [[ "$seen" != *$'\n'"${p%/*}"$'\n'* ]] || continue
    # scv 기록 · node_modules 는 쓰기 도구로 고치라고 하지 않는다(scv 안의 폴더는 다른 저장소로 이어진 링크일 수 있어 글로 먼저 본다)
    rel=""; case "$p" in "$PROJECT"/*) rel="${p#"$PROJECT"/}" ;; "$PWD"/*) rel="${p#"$PWD"/}" ;; esac
    [[ -z "$rel" || -n "$(scv_tc_project_rel "$rel" "$PROJECT")" ]] || continue
    n=$((n + 1)); (( n <= 20 )) || { printf '%s' "$p"; return 0; }
    IFS=$'\t' read -r real ingit <<< "$(write_place "$p")"
    if [[ -n "$real" && ( "$real" == "$PROJECT" || "$real" == "$PROJECT"/* ) ]]; then
      if [[ -z "$rel" ]]; then rel="$real/${p##*/}"; rel="$(scv_tc_project_rel "${rel#"$PROJECT"/}" "$PROJECT")"; fi
      if [[ -n "$rel" ]]; then printf '%s' "$rel"; return 0; fi
      continue
    fi
    if [[ "$(scv_tc_shell_scratch_pass "${real:-}" "$PROJECT" "${ingit:-yes}")" != pass ]]; then printf '%s' "$p"; return 0; fi
    seen+="${p%/*}"$'\n'
  done <<< "$rows"
  return 0
}

# @effect rec_choice_keep
# 이유: 선택 답 한 개(질문 · 답)를 이 턴의 턴 폴더에 한 줄("질문\x1f답")로 남긴다 — 턴 끝 훅이 대화 기록의 턴 블록에 싣고 지운다(turn-record.sh)
# 계획에 적는 선택 답(choices)은 턴이 끝나기 전에 계획으로 옮겨지고 지워져, 대화 기록이 읽을 것이 남지 않는다 — 그래서 따로 남긴다.
# 세션을 안 넘겨받았으면 가장 최근 턴의 폴더에 남긴다. 턴 폴더가 없거나 연결이면 남기지 않는다.
rec_choice_keep() {
  local d="$DIR" q="$Q" a="$A"
  [[ -n "$q$a" ]] || return 0
  [[ -n "$SID" || ! -s "$JDIR/.turn-latest" ]] || d="$(cat "$JDIR/.turn-latest" 2>/dev/null)"
  [[ -n "$d" && -d "$d" && ! -L "$d/.help-rec-choices" ]] || return 0
  [[ "$d" == "$JDIR" ]] || [[ ! -L "$JDIR/.help-turns" && ! -L "$d" ]] || return 0
  q="${q//$'\n'/ }"; q="${q//$'\r'/ }"; q="${q//$'\x1f'/ }"
  a="${a//$'\n'/ }"; a="${a//$'\r'/ }"; a="${a//$'\x1f'/ }"
  printf '%s\x1f%s\n' "${q:0:400}" "${a:0:400}" >> "$d/.help-rec-choices" 2>/dev/null || true
}

RUN=""; SNAP=""; HEAD_NOW=""   # 이번에 찍은 사진을 두는 임시 폴더(찍을 때만 만든다)와 snap_now 가 남기는 두 값
trap '[[ -z "$RUN" ]] || rm -rf "$RUN"' EXIT

[[ $# -ge 1 ]] || usage
NAMED=""; NTH=""   # choice — 묻는 쪽이 적어 둔 계획 이름과 이 질문의 차례
CMD="$1"; shift
DIR=""; SID=""; Q=""; A=""; TOOL=""; CALL=""; KIND="write"; TRANSCRIPT=""; PATHS=(); AGENT=""; BG=""; HELD_COVERED=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dir) DIR="${2:-}"; shift 2 ;;
    --session) SID="${2:-}"; shift 2 ;;
    --plans) NAMED="${2:-}"; shift 2 ;;
    --nth) NTH="${2:-}"; shift 2 ;;
    --question) Q="${2:-}"; shift 2 ;;
    --answer) A="${2:-}"; shift 2 ;;
    --tool) TOOL="${2:-}"; shift 2 ;;
    --call) CALL="${2:-}"; shift 2 ;;
    --kind) KIND="${2:-write}"; shift 2 ;;
    --agent) AGENT="${2:-}"; shift 2 ;;
    --background) BG="${2:-}"; shift 2 ;;
    --transcript) TRANSCRIPT="${2:-}"; shift 2 ;;
    *) PATHS+=("$1"); shift ;;
  esac
done

# --session 만 주면 그 세션의 턴 폴더(저널/.help-turns/<세션>, 없으면 저널 폴더)를 쓴다 — 훅마다 같은 자리.
if [[ -z "$DIR" ]]; then
  if [[ -n "$SID" && -d "$JDIR/.help-turns/$SID" ]]; then DIR="$JDIR/.help-turns/$SID"; else DIR="$JDIR"; fi
fi

case "$CMD" in
  start)
    enabled || exit 0
    state_dir "$DIR" || exit 0
    # 원문은 저장 전에 비밀 가리개(journal-append.sh --redact-only)를 거친다 — 계획 줄에도 이 글이 붙는다.
    # 첨부 파일의 경로도 지운다(0.92.2+) — 파일을 붙여 보낸 요청은 원문에 내 컴퓨터의 경로가 들어 있다.
    REQ="$(head -c 4004 2>/dev/null || true)"
    REQ="$(scv_cut_bytes "$REQ" 4000 | bash "$SCRIPT_DIR/journal-append.sh" --redact-only 2>/dev/null || true)"
    REQ="$(scv_tc_strip_attach "$REQ")"
    # 앞 턴이 아직 끝나지 않았으면(턴 끝이 통과를 낸 적이 없고 세션을 새로 열거나 다시 연 것도 아니면) 이 말은 그 턴의
    # 도중에 온 것이다 — 번호 · 사진 · 영수증 · 내가 쓴 파일 · 계획 기준선 · 막힌 횟수를 그대로 두고 요청 글만 잇는다.
    # 새로 시작하면 그 앞의 기록이 '앞 턴 것'이 되고, 그 턴에 보관한 계획은 시작 표시보다 옛것이 되어 읽히지 않는다.
    HAS_ID=0; [[ -s "$S/id" ]] && HAS_ID=1
    HAS_END=0; [[ -e "$S/ended" ]] && HAS_END=1
    # 종료 훅이 돌기 시작했는데 판정을 못 낸 채 죽었으면(시간 초과) '멈춤 시작' 표시만 남는다 — 앞 턴은 끝난 것으로 본다.
    # 막힌 뒤 이어지는 턴은 막을 때 이 표시를 지우므로 그대로 이어진다(계획 20261119-wookiya1364-turn-check-fast-end).
    [[ -e "$S/stopping" ]] && HAS_END=1
    if [[ "$(scv_tc_start_mode "$HAS_ID" "$HAS_END")" == continue ]]; then
      CUR="$(cat "$S/req" 2>/dev/null; printf x)"; CUR="${CUR%x}"
      printf '%s' "$(scv_tc_req_join "$CUR" "$REQ" 4000)" > "$S/req"
      mkdir -p "$JDIR" 2>/dev/null && printf '%s\n' "$(cd "$DIR" && pwd -P)" > "$JDIR/.turn-latest" 2>/dev/null
      exit 0
    fi
    # 앞 턴이 들고 있던 선택 답은 그 턴의 것이다 — 번호 · 요청 글을 지우기 전에 내려놓는다(다음 턴의 계획에 섞이지 않게).
    [[ -s "$S/choices" ]] && choice_flush drop
    rm -f "$S"/snap.* "$S"/head.* "$S"/pend.* "$S"/phead.* "$S/pend-roots" "$S/mine" "$S/wrote" "$S/roots" "$S/receipts" "$S/blocks" "$S/exempt" "$S/steps" "$S/write-denied" "$S/shell-denied" "$S/ended" "$S/stopping" "$S/choices" "$S/plan-sizes" "$S/pend-agent" "$S/lead-shell" "$S/lead-shell-bg" 2>/dev/null
    [[ ! -s "$S/held" ]] || held_drop "$(agents_now)" seen   # 아직 돌거나 대조 없이 끝난 에이전트의 것은 다음 턴에도 지켜본다
    [[ ! -d "$S/calls" ]] || rm -rf "$S/calls" 2>/dev/null
    printf '%s' "$REQ" > "$S/req"
    od -An -N4 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n' > "$S/id"
    [[ -s "$S/id" ]] || printf '%08x' "$$" > "$S/id"
    : > "$S/receipts"; : > "$S/choice-plan"; printf '0' > "$S/blocks"
    take_snap "$PROJECT"
    IFS=':' read -r -a WS <<< "$(setting SCV_WORKSPACE_REPOS "")"
    for r in ${WS[@]+"${WS[@]}"}; do [[ "$r" == /* && -d "$r" ]] && take_snap "$r"; done
    plan_texts | { t="$(cat)"; scv_tc_plan_lines "$t"; } > "$S/plans"
    plan_sizes > "$S/plan-sizes" 2>/dev/null || true   # 선택 답을 적을 때 '이번 턴이 다룬 계획'을 가리는 기준
    mkdir -p "$JDIR" 2>/dev/null && printf '%s\n' "$(cd "$DIR" && pwd -P)" > "$JDIR/.turn-latest" 2>/dev/null
    exit 0
    ;;

  touch)
    [[ -f "$DIR/.turn-plan/id" ]] || exit 0
    state_dir "$DIR" || exit 0
    # 호스트 설정 경로는 먼저 온 훅인지 보기 전에 적는다 — 이 값을 넘기지 않는 훅이 먼저 올 수 있다.
    [[ -n "${SCV_GUARD_EXEMPT:-}" ]] && printf '%s' "$SCV_GUARD_EXEMPT" > "$S/host-exempt"
    first_of_call || exit 0
    enabled || exit 0
    [[ -n "${SCV_STEP_TOOL:-}" && "$TOOL" == "$SCV_STEP_TOOL" ]] && printf '%s\n' "$TOOL" >> "$S/steps"
    # 앞 셸 명령이 바꾼 파일부터 정산한다 — 읽기 도구여도 정산은 한다(셸 명령이 끝난 뒤의 첫 도구).
    settle
    # 이 세션이 맡긴 에이전트의 도구면 그 에이전트의 것으로 적는다 — 기록은 그 에이전트가 끝날 때 요구받는다. 맡긴 줄이 없으면 본 세션 몫이다.
    agent_listed "$AGENT" || AGENT=""
    case "$KIND" in
      write)
        # 쓰기 도구: 적힌 파일만 '내 파일'. 저장소는 쓰기 전에 시작 사진을 찍는다.
        for p in ${PATHS[@]+"${PATHS[@]}"}; do
          a="$(real_path "$p")"; r="$(root_of "$a")"
          [[ -z "$r" && "$a" == "$PROJECT"/* ]] && r="$PROJECT"
          [[ -n "$r" ]] && take_snap "$r"
          if [[ -n "$AGENT" && -n "$r" ]] && agent_watched "$r"; then held_add "$AGENT" "$a" w; continue; fi
          add_mine "$a"
          # 쓰기 도구로 쓴 파일은 따로도 적는다(0.123.0+) — 확실한 내 파일이고, 다른 세션은 이 목록을 보고 제 변경에서 뺀다.
          grep -qxF -- "$a" "$S/wrote" 2>/dev/null || printf '%s\n' "$a" >> "$S/wrote" 2>/dev/null || true
        done ;;
      shell)
        # 셸 명령: 이 프로젝트 · 이미 찍은 저장소(작업 공간 포함) · cd · -C 대상 저장소를 대기 사진으로 찍는다
        # — 명령 글에 경로가 안 보여도 작업 공간 저장소의 변경을 잡는다.
        if [[ -n "$AGENT" ]]; then printf '%s' "$AGENT" > "$S/pend-agent" 2>/dev/null
        elif [[ "$BG" == true ]]; then : > "$S/lead-shell-bg"
        else : > "$S/lead-shell"; fi
        R="$PROJECT"$'\n'
        while IFS= read -r r; do [[ -n "$r" && $'\n'"$R" != *$'\n'"$r"$'\n'* ]] && R="$R$r"$'\n'; done < "$S/roots"
        for p in ${PATHS[@]+"${PATHS[@]}"}; do
          r="$(root_of "$p")"; [[ -n "$r" && $'\n'"$R" != *$'\n'"$r"$'\n'* ]] && R="$R$r"$'\n'
        done
        while IFS= read -r r; do [[ -n "$r" ]] && { take_snap "$r"; pend_snap "$r"; }; done <<< "$R" ;;
      *) : ;;  # 읽기 · 찾기: 폴더도 파일도 세지 않는다
    esac
    exit 0
    ;;

  receipt)
    enabled || exit 0
    state_dir "$DIR" || exit 0
    [[ -f "$S/id" ]] || exit 0
    [[ -n "${SCV_GUARD_EXEMPT:-}" ]] && printf '%s' "$SCV_GUARD_EXEMPT" > "$S/host-exempt"
    C="$(head -c 65536 2>/dev/null || true)"
    R="$(scv_tc_receipt "$C")"
    [[ -n "$R" ]] && printf '%s\n' "$R" >> "$S/receipts"
    exit 0
    ;;

  shell-gate)
    # 셸 명령 앞(0.119.0+): 프로젝트의 코드 파일을 셸로 고치려 하면 "쓰기 도구로 고쳐라"는 이유 한 줄을 낸다. 같은 명령을 다시 보내면
    # 지나간다(생성 스크립트처럼 셸이어야 하는 일). 판정은 순수 함수 scv_tc_shell_write_target, 여기는 읽기와 표시 하나.
    enabled || exit 0
    state_dir "$DIR" || exit 0
    [[ -f "$S/id" ]] || exit 0
    SCMD="$(head -c 65536 2>/dev/null || true)"
    [[ -n "$SCMD" ]] || exit 0
    STGT="$(scv_tc_shell_write_target "$SCMD" "$PROJECT")"
    [[ -z "$STGT" && "$PWD" != "$PROJECT" ]] && STGT="$(scv_tc_shell_write_target "$SCMD" "$PWD")"
    [[ -n "$STGT" ]] || exit 0
    SKEY="$(printf '%s' "$SCMD" | cksum | tr -cd '0-9 ' | tr ' ' '-')"
    grep -qxF -- "$SKEY" "$S/shell-denied" 2>/dev/null && exit 0
    # 위의 물음은 글만 보는 싼 물음이다. 막을 참일 때만 명령을 차례대로 따라가 실제로 쓰는 자리를 본다(shell-writes.py) — 프로젝트 밖 ·
    # 깃 저장소 밖에만 쓰는 명령은 지나간다. 임시 폴더 안의 깃 작업 폴더와 다른 저장소는 실제 코드이므로 막고, 모르는 자리도 막는다.
    if SBAD="$(shell_bad_write "$SCMD")"; then
      [[ -n "$SBAD" ]] || exit 0
      STGT="$SBAD"
    # 파이썬이 없거나 끝까지 읽지 못한 명령: 맨 앞에 적힌 cd 만 따라가는 옛 물음. 한 명령이 쓰는 코드 파일을 모두 본다 — 하나라도
    # 지나갈 수 없으면 그 파일로 막는다(파일이 20개를 넘으면 보지 않고 막는다).
    elif [[ "$(shell_place_verdict "$SCMD" "$STGT")" == pass ]]; then
      SN=0; SBAD=""; SALL="$(scv_tc_shell_write_target "$SCMD" "$PROJECT" all)"
      [[ "$PWD" == "$PROJECT" ]] || SALL+=$'\n'"$(scv_tc_shell_write_target "$SCMD" "$PWD" all)"
      while IFS= read -r ST; do
        [[ -n "$ST" && "$ST" != "$STGT" ]] || continue
        SN=$((SN + 1))
        if (( SN > 20 )) || [[ "$(shell_place_verdict "$SCMD" "$ST")" != pass ]]; then SBAD="$ST"; break; fi
      done <<< "$SALL"
      [[ -n "$SBAD" ]] || exit 0
      STGT="$SBAD"
    fi
    printf '%s\n' "$SKEY" >> "$S/shell-denied" 2>/dev/null || true
    printf '[SCV 쓰기 도구로] 셸 명령으로 코드 파일 %s 을(를) 고치려 한다 — 쓰기 도구(Edit · Write)로 고쳐라. 바뀐 줄이 화면에 보이고, SCV 검사가 고칠 파일을 미리 안다. 생성 스크립트처럼 셸이어야 하는 일이면 같은 명령을 그대로 한 번 더 보내라(두 번째는 지나간다).\n' "$STGT"
    exit 0
    ;;

  write-gate)
    # 쓰기 도구 앞(0.118.0+): 대시보드가 켜졌고 진행 중 계획이 있는데 이번 턴에 단계 신호가 아직 없으면, scv 밖 파일의 첫 쓰기에
    # 거절할 이유 한 줄을 낸다(한 턴에 한 번). 판정은 순수 함수 scv_tc_write_gate, 여기는 읽기와 표시 하나.
    enabled || exit 0
    state_dir "$DIR" || exit 0
    [[ -f "$S/id" ]] || exit 0
    WREL="${PATHS[0]:-}"; [[ -n "$WREL" ]] || exit 0
    # 프로젝트 경로는 두 꼴로 견준다: 실제 경로(pwd -P)와 셸이 아는 경로 — 임시 폴더처럼 연결을 거친 경로가 있다.
    case "$WREL" in "$PROJECT"/*) WREL="${WREL#"$PROJECT"/}" ;; "$PWD"/*) WREL="${WREL#"$PWD"/}" ;; /*) exit 0 ;; esac
    WACT="$(active_plans)"; WNPL=0; [[ -n "$WACT" ]] && WNPL="$(printf '%s\n' "$WACT" | wc -l | tr -d ' ')"
    WNEED=no; (( WNPL > 0 )) && WNEED="$(step_needed)"
    [[ "$WNEED" == yes ]] || exit 0
    WSTEP="$(grep -c . "$S/steps" 2>/dev/null || true)"; WSTEP="${WSTEP:-0}"
    if [[ "$WSTEP" == 0 && -n "$TRANSCRIPT" && -f "$TRANSCRIPT" ]]; then
      WSTEP="$(scv_tc_step_calls "$(step_call_lines "$TRANSCRIPT" "$SCV_STEP_TOOL")" "$SCV_STEP_TOOL" "$(turn_started_at)")"
    fi
    WDEN=0; [[ -e "$S/write-denied" ]] && WDEN=1
    if [[ "$(scv_tc_write_gate "$WNEED" "$WNPL" "${WSTEP:-0}" "$WDEN" "$WREL")" == deny ]]; then
      : > "$S/write-denied" 2>/dev/null || true
      printf '[SCV 단계 먼저] 진행 중 계획이 있는데 이번 턴에 단계 신호가 아직 없다 — 파일을 고치기 전에 지금 하는 계획의 단계를 %s 로 알려라(state doing). 그래야 SCV 창이 지금 하는 계획을 바로 보인다. 계획 밖의 일이면 먼저 계획에 적어라(plan-link.sh). 이 거절은 이번 턴에 한 번뿐이다.\n' "$SCV_STEP_TOOL"
    fi
    exit 0
    ;;

  flow-gate)
    # 쓰기 도구 앞(0.120.0+, 계획 20261206-wookiya1364-review-flow-replay-gallery): 표시(review_visual)가 있는 진행 중 계획에
    # 만들기 전 흐름 그림이 없으면 scv 밖 파일의 쓰기에 거절할 이유 한 줄을 낸다 — 그림이 생길 때까지. 판정은 순수 함수
    # scv_flow_gate, 여기는 읽기뿐. 설정 SCV_REVIEW_VISUAL=off, 표시 없는 계획, jq 없음은 모두 의견 없음(지나감).
    WREL="${PATHS[0]:-}"; [[ -n "$WREL" ]] || exit 0
    case "$WREL" in "$PROJECT"/*) WREL="${WREL#"$PROJECT"/}" ;; "$PWD"/*) WREL="${WREL#"$PWD"/}" ;; /*) exit 0 ;; esac
    [[ "$WREL" == scv/* ]] && exit 0
    source "$SCRIPT_DIR/lib/flow.sh" 2>/dev/null || exit 0
    FMODE="$(scv_review_mode "$(setting SCV_REVIEW_VISUAL "")")"
    [[ "$FMODE" != off ]] || exit 0
    for FP in $(active_plans); do
      FMARK="$(scv_plan_fm_get "$(head -c 16384 "$PROMOTE/$FP/PLAN.md" 2>/dev/null)" review_visual)"
      [[ "$FMARK" == flow || "$FMARK" == replay ]] || continue
      FST="$(bash "$SCRIPT_DIR/flow.sh" state "$PROMOTE/$FP" 2>/dev/null | sed -n 's/^FLOW: //p')"
      [[ -n "$FST" ]] || continue
      FHAS=no; [[ "$FST" == ok ]] && FHAS=yes
      if [[ "$(scv_flow_gate "$FMODE" "$FMARK" "$FHAS" "$WREL")" == deny ]]; then
        if [[ "$FST" == bad ]]; then
          printf '[SCV 흐름 그림 먼저] 계획 %s 의 흐름 자료(FLOW.json)가 틀렸다 — bash %s check %s 로 틀린 점을 보고 고친 뒤, bash %s page %s 로 흐름 그림을 만들어 사람에게 보여라. 그 뒤에 코드를 고친다.\n' "$FP" "$SCRIPT_DIR/flow.sh" "$FP" "$SCRIPT_DIR/flow.sh" "$FP"
        else
          printf '[SCV 흐름 그림 먼저] 계획 %s 에 만들기 전 흐름 그림이 없다 — 코드를 고치기 전에 계획 폴더에 FLOW.json(칸 nodes · 화살표 edges)을 쓰고, bash %s page %s 로 흐름 그림(evidence/flow.html)을 만들어 사람에게 보여라. 사람은 코드가 아니라 그 그림으로 검토한다.\n' "$FP" "$SCRIPT_DIR/flow.sh" "$FP"
        fi
        exit 0
      fi
    done
    exit 0
    ;;

  plan-gate)
    # 새 계획 글을 쓰는 자리(0.122.0+, 계획 20261206-wookiya1364-new-plan-needs-review-mark): 아직 없는 계획 글(PLAN.md)을 검토 표시
    # (review_visual) 없이 쓰려 하면 거절할 이유 한 줄을 낸다 — 계획 하나에 한 턴에 한 번. 경로가 인자로 오면 쓰기 도구(표준 입력: 쓸 내용),
    # 없으면 셸 명령(표준 입력: 명령 글)이다. 판정은 순수 함수 scv_flow_plan_gate, 여기는 읽기와 표시 하나.
    # 설정 SCV_REVIEW_VISUAL=off, 이미 있는 계획 글, 표시가 있는 글, 계획 글이 아닌 파일은 모두 의견 없음(지나감).
    state_dir "$DIR" || exit 0
    [[ -f "$S/id" ]] || exit 0
    source "$SCRIPT_DIR/lib/flow.sh" 2>/dev/null || exit 0
    FMODE="$(scv_review_mode "$(setting SCV_REVIEW_VISUAL "")")"
    [[ "$FMODE" != off ]] || exit 0
    PBODY="$(head -c 65536 2>/dev/null || true)"
    PREL="${PATHS[0]:-}"
    [[ -n "$PREL" ]] || PREL="$(scv_tc_shell_plan_target "$PBODY")"
    [[ -n "$PREL" ]] || exit 0
    case "$PREL" in "$PROJECT"/*) PREL="${PREL#"$PROJECT"/}" ;; "$PWD"/*) PREL="${PREL#"$PWD"/}" ;; /*) exit 0 ;; esac
    PFOLD="$(scv_flow_plan_path "$PREL" "$PROMOTE")"
    [[ -n "$PFOLD" ]] || exit 0
    PHAS=no; [[ -e "$PROMOTE/$PFOLD/PLAN.md" ]] && PHAS=yes
    PDEN=0; grep -qxF -- "$PFOLD" "$S/plan-denied" 2>/dev/null && PDEN=1
    if [[ "$(scv_flow_plan_gate "$FMODE" "$PFOLD" "$PHAS" "$(scv_flow_plan_mark "$PBODY")" "$PDEN")" == deny ]]; then
      printf '%s\n' "$PFOLD" >> "$S/plan-denied" 2>/dev/null || exit 0
      printf '[SCV 계획은 액션으로] 새 계획 글 %s/%s/PLAN.md 에 검토 표시(review_visual)가 없다 — 계획 쓰기 액션(promote)을 지금 다시 불러 그 글대로 써라. 대화에 남아 있는 액션 글은 옛 판일 수 있다: 지금의 글은 윤곽 질문 전에 흐름 그림을 만들어 보이고, 승인 뒤 흐름 자료(FLOW.json) · 흐름 그림 · 표시를 함께 쓴다. 액션을 쓸 수 없는 일이면 같은 쓰기를 다시 보내라 — 두 번째는 지나가고, 그 계획은 흐름 그림 없는 계획으로 남는다.\n' \
        "$PROMOTE" "$PFOLD"
    fi
    exit 0
    ;;

  step)
    enabled || exit 0
    state_dir "$DIR" || exit 0
    [[ -f "$S/id" ]] || exit 0
    [[ -n "${SCV_STEP_TOOL:-}" && "$TOOL" == "$SCV_STEP_TOOL" ]] && printf '%s\n' "$TOOL" >> "$S/steps"
    exit 0
    ;;

  close)
    # 세션을 새로 열거나 다시 열었다 — 앞 프로세스의 턴은 끝났다. 번호가 있을 때만 끝 표시를 남긴다.
    enabled || exit 0
    [[ "$(scv_tc_session_closes "$KIND")" == 1 ]] || exit 0
    state_dir "$DIR" || exit 0
    [[ -f "$S/id" ]] && : > "$S/ended" 2>/dev/null
    exit 0
    ;;

  info)
    D="$(cat "$JDIR/.turn-latest" 2>/dev/null || true)"
    [[ -n "$D" && -f "$D/.turn-plan/id" ]] || exit 0
    printf 'TURN_ID: %s\n' "$(cat "$D/.turn-plan/id")"
    printf 'TURN_REQ: %s\n' "$(scv_cut_bytes "$(LC_ALL=C tr '\n\r\t' '   ' < "$D/.turn-plan/req" | head -c 404)" 400)"
    printf 'TURN_DIR: %s\n' "$D"
    exit 0
    ;;

  stop-begin)
    # 종료 훅이 맨 처음 부른다 — 판정 전에 죽어도 다음 말이 새 턴으로 열리게(start 가 이 표시를 본다).
    enabled || exit 0
    state_dir "$DIR" || exit 0
    [[ -f "$S/id" ]] && : > "$S/stopping" 2>/dev/null
    exit 0
    ;;

  handed)
    # 본 세션이 명령도 쓰기도 없이 맡기기만 한 턴의 끝(계획 20261217-wookiya1364-host-hands-over-at-once) — 바꾼 파일이 없으니 훑지 않고
    # 끝 표시만 남긴다. 들고 있던 선택 답은 통과로 끝난 턴과 같이 내려놓는다.
    enabled || exit 0
    state_dir "$DIR" || exit 0
    [[ -f "$S/id" ]] || exit 0
    : > "$S/ended" 2>/dev/null || true
    : > "$S/changed" 2>/dev/null || true
    [[ -s "$S/choices" ]] && choice_flush drop
    exit 0
    ;;

  end)
    enabled || { echo "TURN_PLAN: off"; exit 0; }
    state_dir "$DIR" || { echo "TURN_PLAN: pass"; exit 0; }
    [[ -f "$S/id" ]] || { echo "TURN_PLAN: pass"; exit 0; }
    ID="$(cat "$S/id")"
    [[ -s "$S/choices" ]] && choice_flush hold   # 들고 있던 선택 답 — 이 턴이 다룬 계획이 생겼으면 거기에 적는다
    # 시간 예산 — 종료 훅의 한도(60초)보다 먼저 스스로 끝낸다. 넘으면 통과시키고 '확인 생략'을 남기며 끝 표시를 쓴다.
    BUDGET="$(setting SCV_TURN_CHECK_BUDGET 30)"; [[ "$BUDGET" =~ ^[0-9]+$ ]] || BUDGET=30
    OVER=0
    settle
    # 다른 세션이 고친 파일은 뺀다(0.123.0+, 계획 20261207-wookiya1364-other-session-changes-not-mine) — 다른 세션의 목록이 없으면 파일 그대로다.
    rm -f "$S/lead-shell" 2>/dev/null   # 턴의 끝이다 — 본 세션이 앞에서 돌린 셸 명령은 모두 끝났다
    # 맡긴 에이전트가 이 턴에 고친 파일은 뺀다. 기록 대조 없이 끝난 에이전트의 것은 본 세션이 챙긴다(앞 턴의 것도).
    AGS=""; OWE=""
    if [[ -s "$S/held" && ! -L "$S/held" ]]; then
      AGS="$(agents_now)"; HELD="$(<"$S/held")"
      HELD_COVERED="$(scv_tc_held_files "$AGS" "$(LC_ALL=C awk -F'\t' -v id="$ID" '$4 == id' <<<"$HELD")" covered)"$'\n'
      OWE="$(scv_tc_held_files "$AGS" "$HELD" owe)"
    fi
    MINE="$({ mine_now; printf '%s\n' "$OWE"; } | LC_ALL=C sort -u 2>/dev/null)"   # 옛 버전이 쌓은 중복도 여기서 한 번 걷힌다
    RREC="$(record_roots)"
    CHANGED=""
    while IFS= read -r root; do
      [[ -n "$root" ]] || continue
      (( SECONDS < BUDGET )) || { OVER=1; break; }
      k="$(key_of "$root")"
      start_snap="$(cat "$S/snap.$k" 2>/dev/null)"
      [[ "$start_snap" != @too-many* ]] || continue
      snap_now "$root"; end_snap="$(<"$SNAP")"
      d=""; [[ "$start_snap" == "$end_snap" ]] || d="$(scv_tc_diff "$start_snap" "$end_snap")"
      h0="$(cat "$S/head.$k" 2>/dev/null)"; h1="$HEAD_NOW"
      [[ -n "$h0" && "$h0" != "$h1" ]] && d="$d"$'\n'"$(git_names -C "$root" diff --name-only --relative "$h0" "$h1")"
      d="$(scv_git_names "$d")"
      # 프로젝트가 이 저장소의 아래 폴더면 그 안의 파일은 프로젝트의 사진이 센다 — 두 번 세지 않는다
      [[ "$PROJECT" != "${root%/}"/* ]] || d="$(SCV_IN="${PROJECT#"${root%/}"/}/" LC_ALL=C awk 'index($0, ENVIRON["SCV_IN"]) != 1' <<<"$d")"
      # 호스트 설정 경로와, 다른 저장소로 연결된 기록 폴더 안의 것을 뺀다.
      xg="$(cat "$S/host-exempt" 2>/dev/null)"; rg="$(scv_tc_record_globs "$root" "$RREC")"
      [[ -n "$rg" ]] && xg="${xg:+$xg:}$rg"
      d="$(scv_tc_filter "$d" "$xg")"
      # 이 세션이 쓴 파일만 — 다른 세션이 같은 폴더에서 고친 파일은 뺀다.
      d="$(scv_tc_mine_only "$(scv_tc_abs_paths "$root" "$d")" "$MINE")"
      d="$(printf '%s' "$d" | LC_ALL=C sed "s#^${root%/}/##")"
      [[ -n "$d" ]] || continue
      pre=""; [[ "$root" == "$PROJECT" ]] || pre="$(basename "$root"):"
      while IFS= read -r f; do [[ -n "$f" ]] && CHANGED="$CHANGED$pre$f"$'\n'; done <<< "$d"
    done < <(LC_ALL=C sort -u "$S/roots" 2>/dev/null)   # 옛 버전은 같은 저장소를 두 번 적기도 했다
    (( SECONDS < BUDGET )) || OVER=1
    if (( OVER )); then
      : > "$S/ended" 2>/dev/null || true
      [[ -s "$S/choices" ]] && choice_flush drop
      printf '%s\n' "$(date +%Y-%m-%dT%H:%M:%S) 확인 생략 · 시간 예산 ${BUDGET}초 넘음 · $(scv_tc_req_tag "$ID" "$(cat "$S/req" 2>/dev/null)")" >> "$JDIR/.turn-plan.log" 2>/dev/null || true
      echo "TURN_PLAN: pass"
      exit 0
    fi
    [[ -z "$OWE" ]] || CHANGED="$CHANGED$(scv_tc_filter "$(owed_files "$OWE")" "$(cat "$S/host-exempt" 2>/dev/null)")"$'\n'
    CHANGED="$(printf '%s' "$CHANGED" | LC_ALL=C sort -u | sed '/^$/d')"
    printf '%s\n' "$CHANGED" > "$S/changed" 2>/dev/null || true   # 재는 검사(pure-bench.sh turn-end)가 읽는다
    NCH=0; [[ -n "$CHANGED" ]] && NCH="$(printf '%s\n' "$CHANGED" | wc -l | tr -d ' ')"
    NEWL="$(scv_tc_new_lines "$(cat "$S/plans" 2>/dev/null)" "$(plan_texts | { t="$(cat)"; scv_tc_plan_lines "$t"; })")"
    NST="$(scv_tc_struct_count "$NEWL")"; NRQ="$(scv_tc_req_count "$NEWL" "$ID")"
    NRC="$(grep -c . "$S/receipts" 2>/dev/null || true)"; NRC="${NRC:-0}"
    EX=no; grep -q "(요청 $ID)" "$S/exempt" 2>/dev/null && EX=yes
    ACT="$(active_plans)"; NPL=0; [[ -n "$ACT" ]] && NPL="$(printf '%s\n' "$ACT" | wc -l | tr -d ' ')"
    BL="$(cat "$S/blocks" 2>/dev/null || echo 0)"
    NEED=no; (( NPL > 0 )) && NEED="$(step_needed)"
    # 0.103.0+ — 이 턴의 기록이 진행 중 계획에 남지 않았으면 단계 보고를 요구하지 않는다: 릴리스 · 동기화 예외만 남긴 턴, 이 턴에 보관한
    # 계획에만 적은 턴. 단계 도구는 진행 중 계획만 받는다 — 보관한 계획의 단계를 알리라고 막으면 풀 길이 없었다(계획 gear-direct-light-turn).
    [[ "$EX" == yes ]] && NEED=no   # 릴리스 · 동기화 예외를 남긴 턴은 계획의 단계를 다룬 턴이 아니다
    [[ "$NEED" != yes ]] || wrote_here || NEED=no   # 0.135.0+ 뒤에서 도는 에이전트가 고친 것이다 — 단계는 그 에이전트가 알린다
    if [[ "$NEED" == yes ]]; then
      NSTA="$(scv_tc_struct_count "$(scv_tc_new_lines "$(cat "$S/plans" 2>/dev/null)" "$(while IFS= read -r f; do f="$PROMOTE/$f/PLAN.md"; [[ -f "$f" ]] && cat "$f" && printf '\n'; done <<< "$ACT" | { t="$(cat)"; scv_tc_plan_lines "$t"; })")")"
      (( ${NSTA:-0} > 0 )) || NEED=no
    fi
    NSTEP="$(grep -c . "$S/steps" 2>/dev/null || true)"; NSTEP="${NSTEP:-0}"
    # 단계 보고 도구를 앱이 직접 처리하는 호스트에서는 도구 앞 훅이 돌지 않아 표시가 0 이다(0.93.2). 막을 참일 때만
    # 대화 기록에서 이번 턴의 그 도구 호출을 센다 — 표시가 있거나 보고가 필요 없는 턴은 대화 기록을 열지 않는다.
    # 이번 턴이 시작된 시각은 턴 번호 파일이 만들어진 시각이다 — 턴을 시작할 때 따로 적지 않는다(시작 길에 프로그램 호출을
    # 하나 더하면 사진 0.3초 한도에 닿았다). 도중에 온 말로 이어지는 턴은 그 파일을 건드리지 않으므로 처음 시각이 남는다.
    if [[ "$NEED" == yes && "$NSTEP" == 0 && -n "$TRANSCRIPT" && -f "$TRANSCRIPT" ]]; then
      NSTEP="$(scv_tc_step_calls "$(step_call_lines "$TRANSCRIPT" "$SCV_STEP_TOOL")" "$SCV_STEP_TOOL" "$(turn_started_at)")"
    fi
    ORPH="$(orphan_return)"
    V="$(scv_tc_judge "$NCH" "$NRC" "$NST" "$NRQ" "$EX" "$NPL" "$BL" "$NEED" "$NSTEP" "$ORPH")"
    # 0.118.0+ 나온 계획: 이번 턴에 새로 만든 계획이 다른 열린 계획의 이름을 적었는데 멈춤 기록이 없으면 막는다(2번 막히면 통과).
    DETOUR=""
    if [[ "$V" == pass ]] && (( ${BL:-0} < 2 )); then
      DETOUR="$(detour_missing)"
      [[ -n "$DETOUR" ]] && V="block detour"
    fi
    # 0.107.0+ 작은 일(계획 20261129-wookiya1364-one-shot-loop) — 한 줄 기록으로 끝내는 예외는 크기 한도 안에서만 받는다. 넘으면 막고
    # 계획을 만들게 한다(2번 막힌 뒤에는 다른 막힘과 같이 '기록 없음'으로 통과). 한도: 설정 SCV_SMALL_FILES(3) · SCV_SMALL_LINES(40).
    SMALLOVER=""
    if [[ "$V" == pass && "$EX" == yes ]] && grep -q '예외\*\* — small:' "$S/exempt" 2>/dev/null; then
      NLN="$(changed_lines "$CHANGED")"; MF="$(setting SCV_SMALL_FILES 3)"; ML="$(setting SCV_SMALL_LINES 40)"
      # 한도를 넘은 것을 알고 계획에 다시 적었으면(안내가 시킨 일) 작은 일이 아니라 계획의 일이다 — 막지 않는다.
      if [[ "$(scv_small_fits "$NCH" "$NLN" "$MF" "$ML")" != fits && "$(scv_tc_small_replanned "$NEWL" "$ID")" != yes ]]; then
        SMALLOVER="파일 ${NCH}개 · ${NLN}줄, 한도 파일 ${MF}개 · ${ML}줄"
        if (( BL >= 2 )); then V="pass-unrecorded"; else V="block small"; fi
      fi
    fi
    # 0.103.0+ 기어 턴(계획 gear-direct-light-turn) — 저장해 둔 기어를 돌리라는 턴은 계획 기록 · 단계 보고로 막지 않는다: 기어가 하는 일은
    # 기어 글에 적혀 있고 실행기가 저널에 한 줄을 남긴다. 막을 일이었던 것은 기록 파일에 한 줄로 남기고 통과로 끝낸다.
    # 턴 끝 훅이 이 턴의 기어 이름을 환경 변수(SCV_TC_GEAR_TURN)로 준다.
    if [[ "$V" == block* && "${SCV_TC_GEAR_TURN:-}" =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
      : > "$S/ended" 2>/dev/null || true
      [[ -s "$S/choices" ]] && choice_flush drop
      printf '%s\n' "$(date +%Y-%m-%dT%H:%M:%S) 기어 턴 · 막지 않음(${V#block }) · 기어 ${SCV_TC_GEAR_TURN} · 파일 ${NCH}개 · $(scv_tc_req_tag "$ID" "$(cat "$S/req" 2>/dev/null)")" >> "$JDIR/.turn-plan.log" 2>/dev/null || true
      echo "TURN_PLAN: pass"
      exit 0
    fi
    # 0.97.0+ 가벼운 루프(SCV_LEAN_LOOP=on) — 이 검사는 턴을 막지 않는다. 막을 일이었던 것은 기록 · 계획 이력에 남기고
    # 통과로 끝낸다(사람이 처음과 끝에만 있게 — 계획 lean-loop). 바로 고칠 수 있는 어김(인용 · 언어)은 다른 검사가 막는다.
    if [[ "$V" == block* && "$(setting SCV_LEAN_LOOP off | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')" == on ]]; then
      : > "$S/ended" 2>/dev/null || true
      [[ -s "$S/choices" ]] && choice_flush drop
      line="$(date +%Y-%m-%dT%H:%M:%S) 가벼운 루프 · 막지 않음(${V#block }) · 파일 ${NCH}개 · $(scv_tc_req_tag "$ID" "$(cat "$S/req" 2>/dev/null)")"
      printf '%s\n' "$line" >> "$JDIR/.turn-plan.log" 2>/dev/null || true
      slug="$(printf '%s\n' "$ACT" | head -n 1)"
      if [[ -n "$slug" && -f "$PROMOTE/$slug/PLAN.md" ]]; then
        t="$(cat "$PROMOTE/$slug/PLAN.md"; printf x)"; t="${t%x}"
        n="$(scv_plan_history_add "$t" "**${SCV_TODAY:-$(date +%Y-%m-%d)} 막지 않음(${V#block })** — 가벼운 루프에서 파일 ${NCH}개를 바꾼 턴이 그대로 끝남"$'\n'"$(scv_tc_req_tag "$ID" "$(cat "$S/req" 2>/dev/null)")"; printf x)"
        printf '%s' "${n%x}" > "$PROMOTE/$slug/PLAN.md"
      fi
      echo "TURN_PLAN: pass-unrecorded"
      exit 0
    fi
    # 통과를 내면 이 턴은 끝난 것이다 — 다음에 오는 사람의 말은 새 턴으로 시작한다. 막힘이면 턴이 이어진다.
    case "$V" in pass|pass-unrecorded) [[ -z "$OWE" ]] || held_drop "$AGS" owe; : > "$S/ended" 2>/dev/null || true; [[ -s "$S/choices" ]] && choice_flush drop ;; esac
    case "$V" in
      pass) echo "TURN_PLAN: pass" ;;
      pass-unrecorded)
        echo "TURN_PLAN: pass-unrecorded"
        line="$(date +%Y-%m-%dT%H:%M:%S) 계획 기록 없음 · 파일 ${NCH}개 · $(scv_tc_req_tag "$ID" "$(cat "$S/req" 2>/dev/null)")"
        printf '%s\n' "$line" >> "$JDIR/.turn-plan.log" 2>/dev/null || true
        slug="$(printf '%s\n' "$ACT" | head -n 1)"
        if [[ -n "$slug" && -f "$PROMOTE/$slug/PLAN.md" ]]; then
          t="$(cat "$PROMOTE/$slug/PLAN.md"; printf x)"; t="${t%x}"
          n="$(scv_plan_history_add "$t" "**${SCV_TODAY:-$(date +%Y-%m-%d)} 기록 없음** — 파일 ${NCH}개를 바꾼 턴이 계획 기록 없이 끝남"$'\n'"$(scv_tc_req_tag "$ID" "$(cat "$S/req" 2>/dev/null)")"; printf x)"
          printf '%s' "${n%x}" > "$PROMOTE/$slug/PLAN.md"
        fi
        ;;
      block*)
        rm -f "$S/stopping" 2>/dev/null   # 막힌 턴은 이어진다 — 이 표시가 남으면 다음 말이 새 턴으로 열린다
        printf '%s' "$((BL + 1))" > "$S/blocks"
        echo "TURN_PLAN: block"
        slug="$(printf '%s\n' "$ACT" | head -n 1)"
        case "$V" in "block detour") slug="$DETOUR" ;; "block step") slug="$SCV_STEP_TOOL" ;; "block return") slug="$ORPH" ;; "block small") slug="$SMALLOVER" ;; esac
        msg="$(scv_tc_block_msg "${V#block }" "$slug" "$NCH" "$SCRIPT_DIR/plan-link.sh")"
        printf 'TURN_PLAN_REASON: %s\n' "${msg//$'\n'/ / }"
        printf 'TURN_PLAN_FILES: %s\n' "$(printf '%s' "$CHANGED" | head -n 5 | tr '\n' ' ')"
        printf 'TURN_PLAN_ID: %s\n' "$ID"
        ;;
    esac
    exit 0
    ;;

  choice)
    rec_choice_keep   # 대화 기록에 실을 이 턴의 선택 답 — 계획 기록 검사를 꺼 두어도 남긴다(계획 20261130-wookiya1364-help-rewrite-only)
    # 밖으로 나가는 톱니 앞의 확인 물음에 "실행"으로 답했으면 그 실행에 확인을 적는다 — 그 물음일 때만 띄운다.
    # 계획 기록 검사를 꺼 두어도 적는다(끄면 밖으로 나가는 톱니를 영영 못 돌리게 된다).
    [[ "$Q" != *"[기어 확인 "* ]] || bash "$SCRIPT_DIR/gear.sh" confirm --question "$Q" --answer "$A" >/dev/null 2>&1 || true
    enabled || exit 0
    [[ -n "$Q$A" ]] || exit 0
    # 재는 검사의 물음에 "이대로"로 답했으면 받아들인 값으로 적는다(계획이 없어도).
    # 그 물음일 때만 띄운다 — 선택 답마다 띄우면 답 17개에 1초가 더 든다(2026-11-11 시험 T12 가 잡음).
    [[ "$Q" != *"[재는 검사]"* ]] || bash "$SCRIPT_DIR/pure-bench.sh" accept --question "$Q" --answer "$A" >/dev/null 2>&1 || true
    # 적을 곳은 묻는 쪽이 적어 둔 계획이고(contracts/choices.md 11), 적어 둔 것이 없으면 이번 턴이 다룬 계획이다
    # (계획 20261124-wookiya1364-choice-record-right-plan) — 진행 중이라는 것만으로 적으면 관계없는 계획에 적힌다(2026-11-24, 12건).
    # 다룬 계획이 아직 없으면 상태 폴더에 들고 있다가 다음 답 · 턴 끝에 다시 보고, 끝까지 없으면 턴 기록에 남긴다.
    # 세션을 안 넘겨받았으면 가장 최근 턴의 폴더를 쓴다.
    [[ -n "$SID" || ! -s "$JDIR/.turn-latest" ]] || DIR="$(cat "$JDIR/.turn-latest" 2>/dev/null)"
    e="$(scv_tc_choice_entry "${SCV_TODAY:-$(date +%Y-%m-%d)}" "$(date +%H:%M)" "$Q" "$A")"
    e="${e//$'\x1f'/ }"; e="${e//$'\n'/$'\x1f'}"
    CF=logged; TURN=0; state_dir "$DIR" && [[ -f "$S/id" ]] && TURN=1
    if choice_named "$e"; then :
    elif [[ $TURN == 1 ]]; then
      printf '%s\n' "$e" >> "$S/choices"
      choice_flush hold
    else
      choice_log <<< "$e"
    fi
    case "$CF" in
      recorded:*) echo "CHOICE_RECORDED: ${CF#recorded:}" ;;
      logged) echo "CHOICE_LOGGED" ;;
      *) echo "CHOICE_HELD" ;;
    esac
    ;;

  *) usage ;;
esac
