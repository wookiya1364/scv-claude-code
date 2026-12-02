#!/usr/bin/env bash
# metrics.sh — 과정 계기판. 이 프로젝트의 파일로 SCV 과정을 숫자로 본다.
#
# 이미 디스크에 있는 기록만 읽는다 — 아카이브 색인, 계획서, 대화 파일, 결정 로그.
# 어떤 파일도 쓰지 않고, 시각·난수·네트워크를 읽지 않는다. 같은 입력에 같은 출력.
# (--signals 는 오늘 날짜가 입력이다: --today 로 받고, 받지 않았을 때만 입구에서 시계를 한 번 읽는다.)
#
# 지표 다섯 (각각 적용 범위 n/m 과 함께):
#   계획당 대화 턴 수      — 계획서 raw_sources 가 가리키는 대화 파일들의 Turn 수 합
#   승인→보관 리드타임(분) — 결정 로그의 같은 slug adopted → archived 시각 차
#   후속 재발률            — obsoleted_by 의 대상이거나 supersedes 가 비어 있지 않은 계획
#   순수 절 보유율         — 계획서에 "## 순수함수 · 파이프라인" 절이 있는 계획
#   모델별 답 수 (0.59.0+) — 저널 답 기록 머리줄의 모델 표기("assistant · <id>")별 답 수
#
# 이것은 각 프로젝트가 자기 파일로 자기를 재는 계기판이지 제품 통계가 아니다.
# 데이터가 없는 계획은 0 이 아니라 none — 적용 범위의 분모에만 든다.
#
# 신호 세 줄 (--signals — 상태 화면의 끝에도 같은 줄이 나온다):
#   뒤에 다시 손본 계획 — 후속 재발률의 전체 값과, 자리 잡은 30개(가장 새 30개의 앞) · 그 앞 30개를 견준 추세의 방향
#                          (2개 이상 다를 때만 오르는 중 · 내리는 중, 차이가 1개 이하면 그대로).
#                          가장 새 30개는 세어 보이기만 한다(아직 다시 손볼 때가 오지 않아 방향에 쓰지 않는다)
#   답을 기다린 시간     — 저널에서 답 바로 다음에 온 사람의 글까지의 초, 최근 7일의 중앙값과 열에 아홉 번째 값
#   재고                 — 열린 계획(scv/promote)의 수 · 상태별 수 · 가장 오래된 것의 나이(일)
# 값은 보이기만 한다. 자동 알림은 호스트 설정이 꼬리표 이름을 줄 때만 가려 세고, 못 가리면 줄에 "자동 알림 포함"을 적는다.
#
# Usage:
#   metrics.sh            표 (파이프 구분)
#   metrics.sh --tsv      원자료 (metric \t slug \t value; 매칭 안 된 결정은 unmatched)
#   metrics.sh --signals [--today YYYY-MM-DD]   신호 세 줄 (언어는 설정 SCV_LANG — korean 이 아니면 영어)
#
# Env:
#   SCV_DIR   scv 디렉터리 (기본: scv)
#
# 색인이 없으면 stderr 한 줄과 exit 0 — 부르는 쪽의 작업을 막지 않는다.
# --signals 는 색인이 없어도 돈다(그 줄만 "자료 없음"). 세 줄 모두 자료가 없으면 stderr 한 줄과 exit 0, 순수부를 읽지 못하면 exit 1.
set -uo pipefail

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
# shellcheck source=lib/metrics.sh
source "$SCRIPT_DIR/lib/metrics.sh"

MODE="table"; TODAY=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --tsv) MODE="tsv"; shift ;;
    --signals) MODE="signals"; shift ;;
    --today)
      [[ "${2:-}" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || { echo "metrics.sh: --today needs YYYY-MM-DD" >&2; exit 2; }
      TODAY="$2"; shift 2 ;;
    -h|--help) sed -n '2,35p' "$0"; exit 0 ;;
    *) echo "metrics.sh: unknown argument: $1" >&2; exit 2 ;;
  esac
done

SCV_DIR="${SCV_DIR:-scv}"
INDEX_FILE="$SCV_DIR/archive/INDEX.yaml"
DECISIONS_FILE="$SCV_DIR/DECISIONS.md"

# ---------------------------------------------------------------- 신호 세 줄 (--signals)
# 입구에서 기록과 오늘 날짜를 읽어 순수 단계에 넘기고, 출구에서 세 줄을 찍는다. 아래의 표 · 원자료 길과는 따로 돈다 —
# 대화 파일 · 결정 로그 · 계획서 본문은 읽지 않는다(상태 화면이 부를 때마다 도는 길이라 읽는 것을 줄인다).
if [[ "$MODE" == "signals" ]]; then
  declare -F scv_mx_signal_lines >/dev/null 2>&1 || { echo "metrics.sh: the gauge library could not be read" >&2; exit 1; }
  SIGNAL_WINDOW=30; SIGNAL_DAYS=7
  [[ -n "$TODAY" ]] || TODAY="$(date +%Y-%m-%d)"

  # 언어: 환경 SCV_LANG, 없으면 설정 파일. 호스트 설정: 자동 알림의 꼬리표 이름(없으면 가리지 못한다).
  sig_lang="${SCV_LANG:-}"
  if [[ -z "$sig_lang" && -f "$SCRIPT_DIR/lib/settings.sh" ]]; then
    SCV_SETTINGS_FILE="${SCV_SETTINGS_FILE:-$SCV_DIR/scv_settings.json}"
    SCV_SETTINGS_SECRET_FILE="${SCV_SETTINGS_SECRET_FILE:-$SCV_DIR/scv_settings.secret.json}"
    # shellcheck source=lib/settings.sh
    source "$SCRIPT_DIR/lib/settings.sh" 2>/dev/null || true
    declare -F settings_get >/dev/null 2>&1 && sig_lang="$(settings_get SCV_LANG 2>/dev/null || true)"
  fi
  sig_lang="$(printf '%s' "$sig_lang" | tr -d '"[:space:]' | tr -d "'" | tr '[:upper:]' '[:lower:]')"
  sig_tags=""
  if [[ -f "$SCRIPT_DIR/lib/host-profile.sh" ]]; then
    # shellcheck source=lib/host-profile.sh
    source "$SCRIPT_DIR/lib/host-profile.sh" 2>/dev/null || true
    sig_tags="${SCV_AUTO_PROMPT_TAGS:-}"
  fi
  sig_filtered=0; [[ "$sig_tags" == *[![:space:]]* ]] && sig_filtered=1

  # 뒤에 다시 손본 계획: 색인과, 보관된 계획서의 머리(프런트매터)만.
  sig_index=""; sig_sups=""
  [[ -f "$INDEX_FILE" ]] && sig_index="$(scv_mx_parse_index "$(<"$INDEX_FILE")")"
  while IFS=$'\t' read -r slug status obs || [[ -n "$slug" ]]; do
    [[ -z "$slug" ]] && continue
    plan_file="$SCV_DIR/archive/$slug/PLAN.md"; sup_n=0
    if [[ -f "$plan_file" ]]; then
      head_text=""; bars=0
      while IFS= read -r hline || [[ -n "$hline" ]]; do
        head_text+="$hline"$'\n'
        [[ "$hline" == "---" ]] && { bars=$(( bars + 1 )); (( bars == 2 )) && break; }
      done < "$plan_file"
      IFS=$'\t' read -r convs sup_n purity <<< "$(scv_mx_parse_plan "$head_text")"
    fi
    sig_sups+="$slug	$sup_n"$'\n'
  done <<< "$sig_index"
  sig_trend="$(scv_mx_followup_trend "$(scv_mx_metric_followup "$sig_index" "$sig_sups")" "$SIGNAL_WINDOW")"

  # 답을 기다린 시간: 저널을 한 번 훑어 날(파일 이름) · 머리줄 · 사용자 글의 첫 줄만 뽑는다. 숨김 파일은 훅 상태라 읽지 않는다.
  sig_heads=""; sig_files=()
  if [[ -d "$SCV_DIR/journal" ]]; then
    for jf in "$SCV_DIR/journal"/*.md; do
      [[ -f "$jf" && ! -L "$jf" ]] && sig_files+=("$jf")
    done
  fi
  if [[ ${#sig_files[@]} -gt 0 ]]; then
    sig_heads="$(awk '
      FNR == 1 {
        if (held != "") { print held; held = "" }
        n = FILENAME; sub(/.*\//, "", n)
        if (n ~ /^[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-/) print "# Journal — " substr(n, 1, 4) "-" substr(n, 5, 2) "-" substr(n, 7, 2)
        else print "# Journal — "
      }
      /^### \[[0-9][0-9]:[0-9][0-9]:[0-9][0-9]\] / {
        if (held != "") { print held; held = "" }
        if ($0 ~ /^### \[[0-9][0-9]:[0-9][0-9]:[0-9][0-9]\] user$/) held = $0; else print
        next
      }
      held != "" && NF { print held "\t" $0; held = "" }
      END { if (held != "") print held }
    ' "${sig_files[@]}" 2>/dev/null || true)"
  fi
  sig_gaps="$(scv_mx_gap_summary "$(scv_mx_reply_gaps "$sig_heads" "$sig_tags" "$TODAY" "$SIGNAL_DAYS")")"

  # 재고: 열린 계획(상태 화면의 "active plans" 와 같은 셋 — 낱 파일 · 폴더의 PLAN.md · 없으면 index.md)의 상태와 만든 날.
  sig_open=""
  if [[ -d "$SCV_DIR/promote" ]]; then
    for pf in "$SCV_DIR/promote"/*.md "$SCV_DIR/promote"/*/; do
      if [[ -d "$pf" ]]; then
        if [[ -f "${pf}PLAN.md" ]]; then pf="${pf}PLAN.md"; elif [[ -f "${pf}index.md" ]]; then pf="${pf}index.md"; else continue; fi
      fi
      [[ -f "$pf" ]] || continue
      p_status=""; p_made=""; bars=0
      while IFS= read -r hline || [[ -n "$hline" ]]; do
        if [[ "$hline" == "---" ]]; then bars=$(( bars + 1 )); (( bars == 2 )) && break; continue; fi
        (( bars == 1 )) || continue
        case "$hline" in
          status:*)     p_status="$(scv_mx_strip_comment "${hline#status:}")" ;;
          created_at:*) p_made="$(scv_mx_strip_comment "${hline#created_at:}")" ;;
        esac
      done < "$pf"
      sig_open+="${p_status:--}	${p_made:--}"$'\n'
    done
  fi
  sig_inv="$(scv_mx_inventory "$sig_open" "$TODAY")"

  if [[ "$sig_trend" == "none" && "$sig_gaps" == "none" && "$sig_inv" == "none" ]]; then
    echo "metrics.sh: no records to read signals from ($SCV_DIR)" >&2
    exit 0
  fi
  scv_mx_signal_lines "$sig_trend" "$sig_gaps" "$sig_inv" "$sig_lang" "$sig_filtered" "$SIGNAL_DAYS"
  exit 0
fi

if [[ ! -f "$INDEX_FILE" ]]; then
  echo "metrics.sh: no archive index ($INDEX_FILE)" >&2
  exit 0
fi

# ---------------------------------------------------------------- 효과: 읽기 (입구)

index_text="$(<"$INDEX_FILE")"
index_lines="$(scv_mx_parse_index "$index_text")"

decisions_text=""
[[ -f "$DECISIONS_FILE" ]] && decisions_text="$(<"$DECISIONS_FILE")"
decision_lines="$(scv_mx_parse_decisions "$decisions_text")"

turn_lines=""; sup_lines=""; purity_lines=""
while IFS=$'\t' read -r slug status obs || [[ -n "$slug" ]]; do
  [[ -z "$slug" ]] && continue
  plan_file="$SCV_DIR/archive/$slug/PLAN.md"
  convs=""; sup_n=0; purity=0
  if [[ -f "$plan_file" ]]; then
    plan_text="$(<"$plan_file")"
    IFS=$'\t' read -r convs sup_n purity <<< "$(scv_mx_parse_plan "$plan_text")"
    [[ "$convs" == "-" ]] && convs=""
  fi
  turns="none"
  if [[ -n "$convs" ]]; then
    total=0; found=0
    IFS=',' read -r -a conv_paths <<< "$convs"
    for p in "${conv_paths[@]}"; do
      while IFS= read -r cand || [[ -n "$cand" ]]; do
        [[ -z "$cand" ]] && continue
        f="$SCV_DIR/$cand"
        if [[ -f "$f" ]]; then
          conv_text="$(<"$f")"
          total=$(( total + $(scv_mx_count_turns "$conv_text") ))
          found=1
          break
        fi
      done <<< "$(scv_mx_resolve_conv_path "$p")"
    done
    (( found )) && turns="$total"
  fi
  turn_lines+="$slug	$turns"$'\n'
  sup_lines+="$slug	$sup_n"$'\n'
  purity_lines+="$slug	$purity"$'\n'
done <<< "$index_lines"

# v0.59.0+: 저널의 답 기록 머리줄 — 모델별 답 수. 숨김 파일(.help-*)은 훅 상태라 읽지 않는다.
journal_text=""
if [[ -d "$SCV_DIR/journal" ]]; then
  for jf in "$SCV_DIR/journal"/*.md; do
    [[ -f "$jf" && ! -L "$jf" ]] || continue
    journal_text+="$(<"$jf")"$'\n'
  done
fi
answer_lines="$(scv_mx_count_answers "$journal_text")"

# ---------------------------------------------------------------- 순수: 지표 → 요약

lead_lines="$(scv_mx_metric_lead_time "$index_lines" "$decision_lines")"
followup_lines="$(scv_mx_metric_followup "$index_lines" "$sup_lines")"

# ---------------------------------------------------------------- 효과: 출력 (출구)

if [[ "$MODE" == "tsv" ]]; then
  printf 'metric\tslug\tvalue\n'
  scv_mx_render_tsv turns "$turn_lines"
  scv_mx_render_tsv lead_time_minutes "$lead_lines"
  scv_mx_render_tsv followup "$followup_lines"
  scv_mx_render_tsv purity_section "$purity_lines"
  while IFS=$'\t' read -r alabel acount || [[ -n "$alabel" ]]; do
    [[ -n "$alabel" ]] && printf 'model_answers\t%s\t%s\n' "$alabel" "$acount"
  done <<< "$answer_lines"
  while IFS=$'\t' read -r dslug verdict mins || [[ -n "$dslug" ]]; do
    [[ "$dslug" == "unmatched" ]] && printf 'unmatched\t%s\t%s\n' "$verdict" "$mins"
  done <<< "$decision_lines"
  exit 0
fi

scv_mx_render_table \
  "$(scv_mx_aggregate "$turn_lines")" \
  "$(scv_mx_aggregate "$lead_lines")" \
  "$(scv_mx_aggregate "$followup_lines")" \
  "$(scv_mx_aggregate "$purity_lines")"
scv_mx_render_models "$answer_lines"
