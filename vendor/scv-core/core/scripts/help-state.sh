#!/usr/bin/env bash
# help-state.sh — 세션 상태 표식의 효과부 (v0.49.0+). 읽기·쓰기는 여기서만.
#
#   help-state.sh read                       표식 JSON 한 줄 (없으면 빈 줄), exit 0
#   help-state.sh prompt <session_id>        매 턴 훅: 세션 비교 · 턴 수 + 1(세션이 바뀌면 진단 해시와 맥락 지문을 비운다) → 저장, 새 JSON 출력
#   help-state.sh reset                      세션 시작 훅(요약 · 비움 · 재개 뒤): 맥락 지문을 비우고, 맥락에 묶인 표시들을 지운다
#   help-state.sh ctx                        모델별 가이드의 읽음 표시가 부른다: 맥락 지문이 없으면 새로 만들어 저장하고, 지문 한 줄을 낸다
#   help-state.sh diag <hhmm> < 진단본문     해시 비교 → "full"|"brief <diag_at>" 출력, 저장
#   help-state.sh stop [--lint on|off] [--cap N] [--now ISO] < 답본문   (v0.50.0+)
#                                            종료 훅: 답 모양 린트 → 벗어났으면 .help-warn(다음 턴 경고 — 그 턴에 규칙 전문이
#                                            다시 실린다) 저장, .help-drift 에 한 줄. "lint=<n> reload=<0|1>" 출력.
#                                            (옛 호출이 넘기는 --echo 는 받아서 버린다.)
#   (v0.65.0+) stop · reset 은 --turn-dir <폴더> 를 받는다 — 이번 턴 상태(.help-warn · .help-guide-turn)를 두는 이 세션의 자리
#   (종료 · 시작 훅이 model-prompting.sh session 으로 정한다). 없거나 모양이 다르면 저널 폴더(이 기능 전과 같다).
#
# 0.109.0 까지 있던 mark(도움말 규약 전문을 읽었다는 표시)와 N 턴마다 다시 읽기는 없다 — 그 전문이 없어졌다
# (계획 20261130-wookiya1364-help-rewrite-only). 옛 표식의 protocol 칸은 읽지 않고, 다음 저장 때 사라진다.
#
# 파일: ${SCV_JOURNAL_DIR:-scv/journal}/.help-state — 훅이 쓰는 자리(scv/journal/, ignore 대상). 같은 폴더의
#   .help-warn(다음 턴 훅이 싣고 지운다) · .help-drift(관찰 로그).
# 어떤 실패도 exit 0 — 표식이 없거나 깨지면 전체 진단으로 떨어진다(이전 동작).
set -u
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" 2>/dev/null && pwd )" || exit 0
# shellcheck source=lib/help-state.sh
source "$SCRIPT_DIR/lib/help-state.sh" 2>/dev/null || exit 0
JOURNAL_DIR="${SCV_JOURNAL_DIR:-scv/journal}"
STATE_FILE="$JOURNAL_DIR/.help-state"
WARN_FILE="$JOURNAL_DIR/.help-warn"; DRIFT_FILE="$JOURNAL_DIR/.help-drift"

_read() { [[ -f "$STATE_FILE" && ! -L "$STATE_FILE" ]] && head -c 4096 "$STATE_FILE" 2>/dev/null | head -1 || printf ''; }
_write() {  # <json> — 임시 파일 뒤 mv. journal 디렉터리가 없으면 만든다(ignore 대상).
  local json="$1" tmp
  mkdir -p "$JOURNAL_DIR" 2>/dev/null || return 0
  [[ -L "$STATE_FILE" ]] && return 0
  tmp="$(mktemp "$JOURNAL_DIR/.help-state.XXXXXX" 2>/dev/null)" || return 0
  printf '%s\n' "$json" > "$tmp" 2>/dev/null && mv -f "$tmp" "$STATE_FILE" 2>/dev/null || rm -f "$tmp" 2>/dev/null
  return 0
}
_put() {  # <파일> <본문> — 같은 폴더의 부속 파일 한 개를 통째로 쓴다(임시 파일 뒤 mv). 심볼릭 링크면 안 쓴다.
  # (v0.65.0+) 세션 자리(.help-turns/<세션>)에 쓸 때는 그 폴더와 .help-turns 가 링크가 아니어야 한다. 저널 폴더 자신은 예전처럼
  # 링크여도 쓴다 — 작업 트리끼리 저널을 링크로 나눠 쓰는 경우가 있다(독립 검토).
  local file="$1" body="$2" tmp dir="${1%/*}"
  mkdir -p "$JOURNAL_DIR" 2>/dev/null || return 0
  if [[ "$dir" != "$JOURNAL_DIR" ]]; then
    [[ -L "$JOURNAL_DIR/.help-turns" || -L "$dir" ]] && return 0
    mkdir -p "$dir" 2>/dev/null || return 0
  fi
  [[ -L "$file" ]] && return 0
  tmp="$(mktemp "$file.XXXXXX" 2>/dev/null)" || return 0
  printf '%s\n' "$body" > "$tmp" 2>/dev/null && mv -f "$tmp" "$file" 2>/dev/null || rm -f "$tmp" 2>/dev/null
  return 0
}
_nonce_new() {  # 8자리 16진 무작위 — 효과부의 일. /dev/urandom 이 없으면 $RANDOM 둘.
  local n=""
  n="$(head -c 4 /dev/urandom 2>/dev/null | od -An -tx1 2>/dev/null | tr -d ' \n')"
  [[ "$n" =~ ^[0-9a-f]{8}$ ]] || n="$(printf '%04x%04x' "$RANDOM" "$RANDOM")"
  printf '%s' "$n"
}
cmd="${1:-read}"; shift || true
# v0.65.0+ — 이 세션의 턴 상태 자리(--turn-dir). 다른 인자는 각 명령이 읽는다.
_args=(); _tdir=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --turn-dir) _tdir="${2:-}"; shift 2 2>/dev/null || shift ;;
    *) _args+=("$1"); shift ;;
  esac
done
set -- ${_args[@]+"${_args[@]}"}
TURN_DIR="$JOURNAL_DIR"
if [[ -n "$_tdir" ]]; then
  _mplib0="$SCRIPT_DIR/lib/model-prompting.sh"
  if [[ -f "$_mplib0" ]] && { declare -F scv_mp_turn_dir_ok >/dev/null 2>&1 || source "$_mplib0" 2>/dev/null; }; then
    TURN_DIR="$(scv_mp_turn_dir_ok "$JOURNAL_DIR" "$_tdir")"
  fi
  # 세션 자리나 그 위 폴더가 심볼릭 링크면 쓰지 않는다 — 저널 폴더로 간다.
  [[ "$TURN_DIR" != "$JOURNAL_DIR" && ( -L "$JOURNAL_DIR/.help-turns" || -L "$TURN_DIR" ) ]] && TURN_DIR="$JOURNAL_DIR"
fi
WARN_FILE="$TURN_DIR/.help-warn"
st="$(scv_hstate_parse "$(_read)")"
case "$cmd" in
  read)   _read; echo ;;
  prompt) st="$(scv_hstate_advance "$st" "${1:-}" prompt)"; json="$(scv_hstate_render "$st")"; _write "$json"; printf '%s\n' "$json" ;;
  reset)  st="$(scv_hstate_advance "$st" "" reset)"; json="$(scv_hstate_render "$st")"; _write "$json"
          # 맥락이 비워졌으니 맥락에 묶인 표시들도 지운다. 예약된 경고도 의미를 잃는다.
          # v0.59.0+: 모델별 가이드 읽음 기록 — 지워서 다음 사람 턴이 원문을 다시 읽게 한다.
          # 0.97.1+: 규칙 전문을 이 맥락에 실었다는 표시(.rules-seen)도 — 다음 사람 턴이 규칙 전문을 다시 싣는다.
          # 0.104.0+: 원칙 전문을 실었다는 표시(.principle-seen)도 같다 — 다음 사람 턴이 원칙 전문을 다시 싣는다.
          # 낱말 사전의 안내 묶음을 실었다는 표시(.words-seen)도 같다 — 다음 사람 턴이 안내 묶음을 다시 싣는다(계획 20261125-wookiya1364-words).
          for _f in "$JOURNAL_DIR/.help-guide" "$TURN_DIR/.help-guide-turn" "$TURN_DIR/.rules-seen" "$TURN_DIR/.principle-seen" "$TURN_DIR/.words-seen"; do [[ -f "$_f" && ! -L "$_f" ]] && rm -f "$_f" 2>/dev/null; done
          # v0.60.1+: 경고는 가이드 경고 블록만 남긴다 — 원문을 건너뛴 사실은 초기화로 사라지지 않는다(재개마다 지워져
          # 다음 턴 모델에게 닿지 않던 0.60.0 실측). 남길 것이 없거나 라이브러리가 없으면 이전처럼 지운다.
          if [[ -f "$WARN_FILE" && ! -L "$WARN_FILE" ]]; then
            _kept=""; _mplib="$SCRIPT_DIR/lib/model-prompting.sh"
            if [[ -f "$_mplib" ]] && source "$_mplib" 2>/dev/null; then
              _kept="$(scv_mp_warn_keep "$(head -c 4096 "$WARN_FILE" 2>/dev/null)")"
            fi
            if [[ "$_kept" == *[![:space:]]* ]]; then _put "$WARN_FILE" "$_kept"; else rm -f "$WARN_FILE" 2>/dev/null; fi
          fi
          printf '%s\n' "$json" ;;
  ctx)    # 맥락 지문이 없으면 새로 만든다 — 가이드 읽음 기록이 이 값을 함께 적어 '같은 맥락에서 읽었나'를 가린다.
          _n="$(scv_hstate_nonce "$st")"
          if [[ -z "$_n" ]]; then
            st="$(scv_hstate_with_nonce "$st" "$(_nonce_new)")"; _write "$(scv_hstate_render "$st")"
            _n="$(scv_hstate_nonce "$(scv_hstate_parse "$(_read)")")"   # 저장을 다시 읽는다 — 못 남겼으면 빈 값(증거가 아니다)
          fi
          printf '%s\n' "$_n" ;;
  stop)   # 인자: --lint on|off · --cap N · --now ISO · --src host|transcript|none. stdin = 직전 답 본문(없으면 린트 생략).
          _lsw=on; _cap=0; _now=""; _src=""; _lang=""; _ltf=""; _psw=off; _dc=""; _dk=""
          while [[ $# -gt 0 ]]; do
            case "$1" in
              --src)  _src="${2:-}"; shift 2 ;;   # v0.51.0+: 본문 출처 host|transcript|none — 드리프트 줄 끝에 남긴다
              --echo) shift 2 ;;                  # 옛 인자(지문 메아리 스위치) — 받아서 버린다
              --lint) _lsw="$(scv_switch "${2:-}")"; shift 2 ;;
              --cap)  _cap="${2:-0}"; shift 2 ;;
              --lang) _lang="${2:-}"; shift 2 ;;   # 0.77.0+: 설정 SCV_LANG — 답 언어 검사
              --lang-text) _ltf="${2:-}"; shift 2 ;;   # 0.78.0+: 이번 턴 글 전체가 든 파일 — 언어 검사는 중간 보고까지 본다
              --now)  _now="${2:-}"; shift 2 ;;
              --picture) [[ "${2:-}" == on ]] && _psw=on; shift 2 ;;   # 0.101.0+: 글 대신 그림 알림(설정 SCV_PICTURE_NOTICE)
              --draw-calls) _dc="${2:-}"; shift 2 ;;                    # 이번 턴에 그림 도구를 부른 횟수(모르면 빈 값)
              --draw-known) _dk="${2:-}"; shift 2 ;;                    # 0.103.0+: 이 세션이 그림 도구를 쓴 적이 있는가(yes — 도구가 있다는 증거)
              *) shift ;;
            esac
          done
          # 둘 다 꺼져 있으면 아무 것도 읽지도 쓰지도 않는다 — 0.49 와 같은 동작.
          [[ "$_lsw" == "off" && "$_psw" == "off" ]] && exit 0
          [[ -n "$_now" ]] || _now="$(date -Iseconds 2>/dev/null || date +%Y-%m-%dT%H:%M:%S)"
          _text="$(head -c 65536 2>/dev/null || true)"
          IFS=$'\x1f' read -r _s _t _d _at _n <<<"$st"
          _viol=""
          if [[ "$_lsw" == "on" && "$_text" == *[![:space:]]* ]]; then
            # 0.96.0+ — 불릿 길이 기준을 넘기지 않는다(숫자 상한 없음, 계획 rules-once-no-caps).
            _bcap=""
            if [[ -n "$_lang" && -n "$_ltf" && -f "$_ltf" && ! -L "$_ltf" ]]; then
              _viol="$(scv_answer_lint "$_text" "$_cap" "" "$_bcap")"
              _lv="$(scv_lint_lang_turn "$_text" "$(head -c 65536 "$_ltf" 2>/dev/null)" "$_lang")"
              [[ -n "$_lv" ]] && _viol="$(printf '%s%s%s' "$_viol" "${_viol:+$'\n'}" "$_lv")"
            else
              _viol="$(scv_answer_lint "$_text" "$_cap" "$_lang" "$_bcap")"
            fi
          fi
          _dec="$(scv_drift_decide "$_viol" "$_lsw" "$_lang")"; _reload="${_dec%%$'\x1f'*}"; _warn="${_dec#*$'\x1f'}"
          # 벗어났으면 다음 턴 경고만 남긴다 — 경고가 남은 턴에 매 턴 규칙 글이 전문으로 다시 실린다. 표식은 건드리지 않는다
          # (0.109.0 까지는 도움말 규약 전문을 다시 읽게 하려고 표식을 되돌렸다).
          [[ "$_reload" == "1" ]] && _put "$WARN_FILE" "$_warn"
          # 0.101.0+ — 긴 순서 글인데 그림도 화살표 한 줄도 표도 없었으면 다음 턴에 한 줄로 알린다. 규칙 전문은 다시 싣지 않는다(알림일 뿐).
          _pic=""
          if [[ "$_psw" == "on" && "$_text" == *[![:space:]]* ]] && declare -F scv_hs_picture_due >/dev/null 2>&1; then
            _pic="$(scv_hs_picture_due "$(scv_hs_seq_prose "$_text")" "$_dc" "$(scv_hs_picture_shown "$_text")")"
            if [[ -n "$_pic" ]]; then
              mkdir -p "${WARN_FILE%/*}" 2>/dev/null
              [[ -L "$WARN_FILE" ]] || printf '%s\n' "[SCV 그림] 직전 답이 순서 · 갈래를 글로만 길게 적었다 — 흐름 · 구조 · 수치 비교는 그림 먼저(그림 도구가 없으면 화살표 한 줄 · 표)." >> "$WARN_FILE" 2>/dev/null
            fi
            # 0.103.0+ — 그림 도구가 있는 세션(이 세션이 그 도구를 쓴 적이 있음)에서 흐름을 화살표 줄로만 보였으면 한 줄로 알린다.
            # 도구가 있는지 모르는 세션(쓴 적 없음 · 다른 호스트)은 잡지 않는다 — 화살표 한 줄이 맞는 모양인 세션에 틀린 알림을 내지 않게.
            if [[ -z "$_pic" ]] && declare -F scv_hs_picture_tool_due >/dev/null 2>&1; then
              _pic="$(scv_hs_picture_tool_due "$(scv_hs_flow_line "$_text")" "$_dc" "${_dk:-}" "$(printf '%s' "$_text" | LC_ALL=C wc -c | tr -d '[:space:]')")"
              if [[ -n "$_pic" ]]; then
                mkdir -p "${WARN_FILE%/*}" 2>/dev/null
                [[ -L "$WARN_FILE" ]] || printf '%s\n' "[SCV 그림] 직전 답이 흐름을 화살표 줄로만 보였다 — 이 세션에는 그림 도구가 있다: 흐름 · 구조 · 수치 비교는 그 도구로 그려라(화살표 줄 · 표는 도구가 없는 세션에서만)." >> "$WARN_FILE" 2>/dev/null
              fi
            fi
          fi
          mkdir -p "$JOURNAL_DIR" 2>/dev/null && [[ ! -L "$DRIFT_FILE" ]] && { scv_drift_line "$_now" "${_t:-0}" "$_viol" "$_reload" "$_src"; echo; } >> "$DRIFT_FILE" 2>/dev/null
          _nv=0; [[ "$_viol" == *[![:space:]]* ]] && _nv="$(printf '%s\n' "$_viol" | grep -c . || true)"
          printf 'lint=%s reload=%s%s\n' "$_nv" "$_reload" "${_pic:+ $_pic}" ;;
  diag)   text="$(cat 2>/dev/null || true)"; r="$(scv_hstate_diag "$st" "$text" "${1:-}")"; mode="${r%%$'\x1f'*}"; st="${r#*$'\x1f'}"
          json="$(scv_hstate_render "$st")"; _write "$json"
          if [[ "$mode" == "brief" ]]; then IFS=$'\x1f' read -r _s _t _d _at _n <<<"$st"; printf 'brief %s\n' "${_at:-}"; else printf 'full\n'; fi ;;
  *) echo "usage: help-state.sh read|prompt <session_id>|reset|ctx|diag <hhmm>|stop [--lint on|off] [--cap N] [--now ISO] [--src host|transcript|none]" >&2 ;;
esac
exit 0
