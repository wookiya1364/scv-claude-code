#!/usr/bin/env bash
# install.sh — 첫 설치를 한 번에 끝낸다: 수화 · 설정 파일 · 언어 · 필요한 도구 점검 (계획 20261130-wookiya1364-help-rewrite-only 5단계).
#
#   install.sh [--lang <언어>] [--project-dir <폴더>]          할 일을 하고 끝 보고를 낸다
#   install.sh --plan [--lang <언어>] [--project-dir <폴더>]   아무것도 바꾸지 않고 할 일만 낸다
#
# 출력(하기):  끝 보고 — 첫 줄 "INSTALL: done|already|incomplete|failed — …", 이어서 단계마다 한 줄(hydrate · settings · lang · tools).
# 출력(--plan): 할 일마다 "PLAN: <할 일>[<탭><값>]" 한 줄, 없으면 "PLAN: none".
#   할 일: hydrate · hydrate-blocked · settings · lang <값> · lang-ask · tools <없는 도구들>
#   lang-ask 는 언어가 정해지지 않았고 --lang 도 없는 때다 — 사용자에게 한 번 물어 --lang 으로 다시 돌린다.
# 여러 번 돌려도 같다: 이미 된 것은 건드리지 않는다.
#   - 수화는 임시 폴더에 템플릿을 펴고(hydrate.sh) 프로젝트에 없는 파일만 옮긴다 — 있는 파일은 덮어쓰지 않는다.
#   - 설정 파일은 없을 때만 만든다(settings-ensure.sh). 있는 파일은 한 글자도 바꾸지 않는다.
#   - 언어는 정해지지 않았을 때만 적는다(settings-set.sh). 이미 정해진 언어는 --lang 이 달라도 바꾸지 않는다.
#   - 도구는 있는지만 본다. 설치는 사용자의 기기를 바꾸는 일이라 install-deps 가 사용자에게 묻고 한다.
# 자리: --project-dir 가 없으면 지금 폴더. 지금 폴더에 scv/ 가 없고 같은 git 저장소의 위쪽 폴더에 있으면 그 프로젝트에서 한다.
# 판단은 lib/install.sh 의 순수 함수가 하고, 여기는 읽기 · 단계 실행 · 출력만 한다.
# 시험용: SCV_INSTALL_TOOLS(점검할 도구 이름들, 빈칸으로 나눔).
# Exit: 0 끝남(done · already · incomplete) · 1 단계 실패(failed) · 2 잘못된 인자
set -uo pipefail
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
# shellcheck source=lib/install.sh
source "$SCRIPT_DIR/lib/install.sh" || exit 1
# shellcheck source=lib/host-profile.sh
source "$SCRIPT_DIR/lib/host-profile.sh" || exit 1
# shellcheck source=lib/scvroot.sh
source "$SCRIPT_DIR/lib/scvroot.sh" || exit 1

INSTALL_TOOLS="${SCV_INSTALL_TOOLS:-git gh glab curl jq ffmpeg python3}"
SETTINGS_FILE="${SCV_SETTINGS_FILE:-scv/scv_settings.json}"
TAB=$'\t'

# @effect die
# 이유: 오류 한 줄을 표준 오류에 쓰고 주어진 종료 코드로 끝낸다
die() { printf 'install.sh: %s\n' "$2" >&2; exit "$1"; }

# @effect inst_hydrated
# 이유: 프로젝트의 상태 파일들을 읽어 수화 여부를 낸다 — yes · no · conflict(어긋난 상태 파일이 있어 SCV 가 고르지 않는 때)
inst_hydrated() {
  local idx
  idx="$(scv_state_index_path scv 2>/dev/null || true)"
  if [[ -n "$idx" && -f "$idx" && -f scv/PROMOTE.md ]]; then printf 'yes'; return 0; fi
  if [[ -n "$(scv_state_index_broken_pointers scv 2>/dev/null || true)" || -n "$(scv_state_index_conflicts scv 2>/dev/null || true)" ]]; then
    printf 'conflict'; return 0
  fi
  printf 'no'
}

# @effect inst_lang_now
# 이유: 설정 파일에 적힌 언어를 읽는다 — 환경 변수는 빼고 읽는다(파일에 적을지 정하는 값이라서)
inst_lang_now() {
  [[ -f "$SETTINGS_FILE" ]] || return 0
  env -u SCV_LANG bash "$SCRIPT_DIR/settings-set.sh" --get SCV_LANG 2>/dev/null | tr -d '\r\n"' || true
}

# @effect inst_missing_tools
# 이유: 이 기기에 없는 도구 이름들을 낸다(있는지만 본다)
inst_missing_tools() {
  local t out=""
  for t in $INSTALL_TOOLS; do
    command -v "$t" >/dev/null 2>&1 || out+="${out:+ }$t"
  done
  printf '%s' "$out"
}

# @effect inst_do_hydrate
# 이유: 임시 폴더에 템플릿을 펴고(hydrate.sh) 프로젝트에 없는 파일만 옮긴다 — 못 하면 이유 한 줄을 내고 1
inst_do_hydrate() {
  local stage rel dst frag first legacy="" idx
  stage="$(mktemp -d "${TMPDIR:-/tmp}/scv-install.XXXXXX" 2>/dev/null)" || { printf 'could not create a temporary folder'; return 1; }
  if ! bash "$SCRIPT_DIR/hydrate.sh" init "$stage/p" > "$stage/log" 2>&1; then
    printf 'hydrate.sh failed: %s' "$(tail -n 1 "$stage/log" 2>/dev/null | head -c 200)"
    rm -rf "$stage"; return 1
  fi
  # 래퍼가 알린 옛 상태 파일이 있으면 새 상태 파일을 만들지 않는다 — 둘이 생기면 어느 쪽이 맞는지 SCV 가 고르지 않는다(옮기기는 sync 의 일).
  idx="$(scv_state_index_path scv 2>/dev/null || true)"
  [[ -n "$idx" && -f "$idx" && "$idx" != "scv/$SCV_STATE_INDEX" ]] && legacy=1
  while IFS= read -r rel; do
    [[ -n "$rel" ]] || continue
    case "$rel" in
      .gitignore|scv/scv_settings.json|scv/scv_settings.secret.json) continue ;;
    esac
    [[ -n "$legacy" && "$rel" == "scv/$SCV_STATE_INDEX" ]] && continue
    dst="./$rel"
    [[ -e "$dst" || -L "$dst" ]] && continue
    if ! { mkdir -p "$(dirname "$dst")" && cp -p "$stage/p/$rel" "$dst"; } 2>/dev/null; then
      printf 'could not write %s' "$rel"; rm -rf "$stage"; return 1
    fi
  done < <(cd "$stage/p" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)
  rm -rf "$stage"
  # 무시 규칙은 hydrate.sh 와 같은 모양으로: 파일이 없으면 만들고, 있으면 끝에 덧붙인다. 이미 든 파일(조각의 첫 줄이 있음)은 그대로 둔다.
  frag="$SCRIPT_DIR/../template/.gitignore.fragment"
  if [[ -f "$frag" && ! -L .gitignore ]]; then
    first="$(head -n 1 "$frag")"
    if [[ ! -e .gitignore ]]; then
      cp "$frag" .gitignore 2>/dev/null || { printf 'could not write .gitignore'; return 1; }
    elif ! grep -qxF -- "$first" .gitignore 2>/dev/null; then
      { echo ""; echo "# --- appended by scv hydrate.sh ---"; cat "$frag"; } >> .gitignore 2>/dev/null || { printf 'could not extend .gitignore'; return 1; }
    fi
  fi
  [[ "$(inst_hydrated)" == "yes" ]] || { printf 'the workflow files are still incomplete after copying'; return 1; }
  return 0
}

# @effect inst_do_settings
# 이유: 설정 파일을 기본값으로 만든다(settings-ensure.sh) — 못 하면 이유 한 줄을 내고 1
inst_do_settings() {
  local out
  out="$(bash "$SCRIPT_DIR/settings-ensure.sh" --project-dir . 2>&1 || true)"
  [[ -f "$SETTINGS_FILE" ]] && return 0
  printf '%s' "$(printf '%s\n' "${out:-settings-ensure.sh wrote nothing}" | tail -n 1 | head -c 200)"
  return 1
}

# @effect inst_do_lang
# 이유: 고른 언어를 설정 파일에 적는다(settings-set.sh) — 못 하면 이유 한 줄을 내고 1
inst_do_lang() {
  local want="$1"
  bash "$SCRIPT_DIR/settings-set.sh" "SCV_LANG=$want" >/dev/null 2>&1 || true
  [[ "$(inst_lang_now)" == "$want" ]] && return 0
  printf 'could not write SCV_LANG to %s' "$SETTINGS_FILE"
  return 1
}

# @effect inst_has_step
# 이유: 전역에 둔 할 일 목록(STEPS)에 그 이름의 줄이 있는지 본다
inst_has_step() {
  local line
  while IFS= read -r line; do
    [[ "${line%%$TAB*}" == "$1" ]] && return 0
  done <<< "$STEPS"
  return 1
}

# @effect usage
# 이유: 쓰는 법을 표준 오류에 쓰고 종료 코드 2 로 끝낸다
usage() {
  sed -n '4,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

MODE="run"; PROJECT_DIR="."; DIR_GIVEN=0; LANG_RAW=""; LANG_GIVEN=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --plan) MODE="plan"; shift ;;
    --lang) [[ $# -ge 2 ]] || die 2 "--lang needs a value"; LANG_RAW="$2"; LANG_GIVEN=1; shift 2 ;;
    --lang=*) LANG_RAW="${1#--lang=}"; LANG_GIVEN=1; shift ;;
    --project-dir) [[ $# -ge 2 ]] || die 2 "--project-dir needs a path"; PROJECT_DIR="$2"; DIR_GIVEN=1; shift 2 ;;
    -h|--help) usage ;;
    *) die 2 "unknown argument: $1" ;;
  esac
done
WANT=""
if [[ $LANG_GIVEN -eq 1 ]]; then
  WANT="$(scv_install_lang "$LANG_RAW")"
  [[ -n "$WANT" ]] || die 2 "--lang is not a usable language name: $LANG_RAW"
fi
cd "$PROJECT_DIR" 2>/dev/null || die 1 "cannot enter $PROJECT_DIR"
# 프로젝트의 하위 폴더에서 불렸으면 그 프로젝트로 올라간다 — 하위 폴더에 scv/ 를 하나 더 만들지 않는다.
# (같은 git 저장소 안에서 위쪽의 scv/ 를 찾는 일은 lib/scvroot.sh 가 한다. 폴더를 직접 준 때와 위에 없을 때는 여기 그대로다.)
if [[ $DIR_GIVEN -eq 0 && ! -d scv ]]; then
  cd "$(pwd -P)" 2>/dev/null || true   # 링크를 거쳐 들어온 길이면 git 이 알려 주는 저장소 자리와 글자가 달라 위쪽을 못 찾는다
  _root="$(scv_root_dir 2>/dev/null || true)"
  if [[ "$_root" == /*/scv && -d "$_root" ]]; then cd "${_root%/scv}" 2>/dev/null || die 1 "cannot enter ${_root%/scv}"; fi
fi

scv_power_tell   # SCV 를 꺼 둔 프로젝트면 그 사실을 한 줄로 알린다(lib/power.sh)

# ---------------------------------------------------------------- 진단 읽기(입구)
HYDRATED="$(inst_hydrated)"
LANG_NOW="$(inst_lang_now)"
HAS_SETTINGS="no"; [[ -f "$SETTINGS_FILE" ]] && HAS_SETTINGS="yes"
MISSING="$(inst_missing_tools)"
STEPS="$(scv_install_steps "$HYDRATED" "$LANG_NOW" "$HAS_SETTINGS" "$MISSING" "$WANT")"

if [[ "$MODE" == "plan" ]]; then
  if [[ -z "$STEPS" ]]; then printf 'PLAN: none\n'
  else while IFS= read -r _line; do printf 'PLAN: %s\n' "$_line"; done <<< "$STEPS"; fi
  exit 0
fi

# ---------------------------------------------------------------- 설치 단계 실행(출구)
RESULTS=""
if inst_has_step hydrate; then
  if _why="$(inst_do_hydrate)"; then RESULTS+="hydrate${TAB}done"$'\n'; else RESULTS+="hydrate${TAB}failed${TAB}${_why}"$'\n'; fi
elif inst_has_step hydrate-blocked; then
  _why="$( { scv_state_index_broken_pointers scv; scv_state_index_conflicts scv; } 2>/dev/null | tr '\n' ' ' | sed 's/[[:space:]]*$//' | head -c 300)"
  RESULTS+="hydrate${TAB}blocked${TAB}${_why}"$'\n'
else
  RESULTS+="hydrate${TAB}already"$'\n'
fi

if inst_has_step settings; then
  if _why="$(inst_do_settings)"; then RESULTS+="settings${TAB}done"$'\n'; else RESULTS+="settings${TAB}failed${TAB}${_why}"$'\n'; fi
else
  RESULTS+="settings${TAB}already"$'\n'
fi

if inst_has_step lang; then
  if _why="$(inst_do_lang "$WANT")"; then RESULTS+="lang${TAB}done${TAB}${WANT}"$'\n'; else RESULTS+="lang${TAB}failed${TAB}${_why}"$'\n'; fi
elif inst_has_step lang-ask; then
  RESULTS+="lang${TAB}need"$'\n'
elif [[ -n "$WANT" && "$WANT" != "$LANG_NOW" ]]; then
  RESULTS+="lang${TAB}kept${TAB}${LANG_NOW}"$'\n'
else
  RESULTS+="lang${TAB}already${TAB}${LANG_NOW}"$'\n'
fi

if [[ -n "$MISSING" ]]; then RESULTS+="tools${TAB}missing${TAB}${MISSING}"$'\n'; else RESULTS+="tools${TAB}ok"$'\n'; fi

REPORT="$(scv_install_report "$RESULTS")"
printf '%s\n' "$REPORT"
[[ "$REPORT" == "INSTALL: failed"* ]] && exit 1
exit 0
