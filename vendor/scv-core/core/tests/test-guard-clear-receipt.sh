#!/usr/bin/env bash
# test-guard-clear-receipt.sh — 비운 뒤 세션이 앞 세션의 편집 허가를 이어받는다
# (계획 20261202-wookiya1364-clear-keeps-edit-permit · TESTS.md T1 ~ T7).
#
# 대화를 비우면 호스트가 세션 번호를 새로 준다. 허가 기록은 세션 번호에 묶여 있어 비운 뒤 첫 편집이 거절됐다(실제 세션 2026-12-02).
# 호스트가 대화 기록 머리에 적는 앞 세션 줄(derived-from)로 앞 세션의 허가를 이어받는지, 이어받으면 안 되는 때에는 전과 같이
# 거절하는지 본다. 이 규칙의 거절인지는 이유 글로 가른다 — 다른 규칙의 거절과 섞이지 않게.
#
# Run: bash core/tests/test-guard-clear-receipt.sh
set -uo pipefail
CORE="$( cd "$( dirname "${BASH_SOURCE[0]}" )/.." && pwd )"; GUARD="$CORE/template/hooks/guard.sh"
command -v jq >/dev/null 2>&1 || { echo "jq 없음 — 이 검사는 jq 가 필요하다" >&2; exit 1; }
fail=0
ok() { echo "ok $1"; }
bad() { echo "✖ $1" >&2; fail=1; }
WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-gcr.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT
GS="$WORK/gs"
mkproj() {  # <이름> → 프로젝트 폴더(등록 규칙은 끈다 — 이 시험은 허가 규칙만 본다)
  local p="$WORK/$1"; mkdir -p "$p/scv/journal" "$p/scv/promote" "$p/src"
  printf '%s\n' '{"SCV_LANG":"korean","SCV_MODEL_PROMPTING":"off"}' > "$p/scv/scv_settings.json"; printf '%s' "$p"
}
transcript() {  # <이름> [<앞 세션 번호>…] → 대화 기록 파일(번호를 주면 머리에 앞 세션 줄을 적는다)
  local f="$WORK/tr-$1.jsonl"; shift
  { printf '%s\n' '{"type":"custom-title","customTitle":"t"}'
    if (( $# )); then jq -cn '{type:"derived-from",v:1,sessions:[$ARGS.positional[]|{type:"claude_code_session",id:.,via:"clear"}]}' --args "$@"; fi
    printf '%s\n' '{"type":"mode","mode":"normal"}'; } > "$f"
  printf '%s' "$f"
}
run_guard() {  # <프로젝트> <모드> <훅 입력 JSON> → 가드가 낸 글
  ( cd "$1" && printf '%s' "$3" | SCV_GUARD_MODE="$2" SCV_GUARD_SCRIPTS="$CORE/scripts" SCV_GUARD_STATE="$GS" bash "$GUARD" 2>/dev/null )
}
action() {  # <프로젝트> <세션> — 액션 시작(허가를 적는다)
  run_guard "$1" mint "$(jq -cn --arg c "$1" --arg s "$2" '{session_id:$s,cwd:$c,tool_name:"Skill",tool_input:{skill:"scv:work"}}')" >/dev/null
}
edit() {  # <프로젝트> <세션> <대화 기록 경로 또는 빈 글> [<프로젝트 안 경로>] → 쓰기 검사가 낸 글
  run_guard "$1" gate-write "$(jq -cn --arg c "$1" --arg s "$2" --arg t "$3" --arg f "$1/${4:-src/app.js}" \
    '{session_id:$s,cwd:$c,tool_name:"Write",tool_input:{file_path:$f,content:"x"}} + (if $t == "" then {} else {transcript_path:$t} end)')"
}
no_action() { grep -c 'no SCV action has run in this session' <<<"$1" || true; }
by_hand() { grep -c 'may not be created by hand' <<<"$1" || true; }
receipts() { ls "$GS" 2>/dev/null | grep -c "^$1-" || true; }  # <세션> → 그 세션의 허가 파일 수

P="$(mkproj p1)"; action "$P" sess-a
[[ "$(receipts sess-a)" == 1 ]] || bad "준비: 세션 A 의 허가가 적히지 않았다"

# ---------- T1 — 앞 세션이 허가를 받았으면 비운 뒤 첫 편집이 거절되지 않는다 ----------
TB="$(transcript b sess-a)"
o="$(edit "$P" sess-b "$TB")"
if [[ "$(no_action "$o")" == 0 && "$(receipts sess-b)" == 1 ]]; then ok "T1 앞 세션의 허가를 이어받아 첫 편집 통과 · 새 세션의 허가가 생김"
else bad "T1 거절 글=$(no_action "$o") 새 세션 허가=$(receipts sess-b)"; fi

# ---------- T2 — 이어받은 뒤에는 대화 기록 없이도 통과한다 ----------
o="$(edit "$P" sess-b "")"
[[ "$(no_action "$o")" == 0 ]] && ok "T2 이어받은 뒤에는 자기 허가로 통과" || bad "T2 거절 글=$(no_action "$o")"

# ---------- T3 — 앞 세션에 허가가 없으면 전과 같이 거절한다 ----------
TD="$(transcript d sess-c)"
o="$(edit "$P" sess-d "$TD")"
if [[ "$(no_action "$o")" == 1 && "$(receipts sess-d)" == 0 ]]; then ok "T3 앞 세션에 허가가 없으면 거절 · 허가를 만들지 않음"
else bad "T3 거절 글=$(no_action "$o") 허가=$(receipts sess-d)"; fi

# ---------- T4 — 앞 세션 줄이 없거나 대화 기록 경로가 없으면 전과 같이 거절한다 ----------
TE="$(transcript e)"
oe="$(edit "$P" sess-e "$TE")"; of="$(edit "$P" sess-f "")"; og="$(edit "$P" sess-g "$WORK/no-such-file.jsonl")"
if [[ "$(no_action "$oe")" == 1 && "$(no_action "$of")" == 1 && "$(no_action "$og")" == 1 ]]; then ok "T4 앞 세션 줄 없음 · 경로 없음 · 없는 파일: 모두 거절"
else bad "T4 줄 없음=$(no_action "$oe") 경로 없음=$(no_action "$of") 없는 파일=$(no_action "$og")"; fi

# ---------- T5 — 다른 프로젝트에서 받은 허가는 넘어오지 않는다 ----------
Q="$(mkproj p2)"; TH="$(transcript h sess-a)"
o="$(edit "$Q" sess-h "$TH")"
[[ "$(no_action "$o")" == 1 && "$(receipts sess-h)" == 0 ]] && ok "T5 다른 프로젝트의 허가로는 열리지 않음" || bad "T5 거절 글=$(no_action "$o") 허가=$(receipts sess-h)"

# ---------- T6 — 파일 이름으로 못 쓰는 앞 세션 번호는 버린다 ----------
KEY="$(printf '%s' "$P" | cksum | tr -cd '0-9' | cut -c1-12)"
printf 'planted\n' > "$WORK/outside-$KEY"                      # 허가 저장소 바깥의 파일 — 경로 조각으로 닿으면 안 된다
TI="$(transcript i '../outside')"
o="$(edit "$P" sess-i "$TI")"
fn="$(sed -n '/^scv_guard_parent_ids() {/,/^}/p' "$GUARD")"
got=""; [[ -n "$fn" ]] && got="$( eval "$fn"; scv_guard_parent_ids $'a-1\n../x\nme\n\nNone\na/b' me | tr '\n' ' ' )"
if [[ "$(no_action "$o")" == 1 && "$(receipts sess-i)" == 0 && "$got" == "a-1 None " ]]; then ok "T6 경로 조각은 버림 · 순수 함수 scv_guard_parent_ids: 자기 번호 · 빈 줄 · 경로 조각을 뺌"
else bad "T6 거절 글=$(no_action "$o") 허가=$(receipts sess-i) 함수=[$got]"; fi

# ---------- T7 — 계획 파일 만들기도 이어받은 허가로 통과한다 ----------
TJ="$(transcript j sess-a)"; mkdir -p "$P/scv/promote/x"
o="$(edit "$P" sess-j "$TJ" scv/promote/x/PLAN.md)"
[[ "$(by_hand "$o")" == 0 && "$(receipts sess-j)" == 1 ]] && ok "T7 계획 파일 만들기도 이어받은 허가로 통과" || bad "T7 손으로 만들기 거절=$(by_hand "$o") 허가=$(receipts sess-j)"

exit "$fail"
