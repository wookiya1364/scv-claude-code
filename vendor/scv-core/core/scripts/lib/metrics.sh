#!/usr/bin/env bash
# lib/metrics.sh — 과정 계기판의 순수부. 문자열을 받아 문자열을 낸다.
#
# 이미 디스크에 있는 기록(아카이브 색인 · 계획서 · 대화 파일 · 결정 로그)을
# 효과층(metrics.sh)이 문자열로 읽어 넘기면, 여기 함수들이 레코드 → 지표 → 표로
# 바꾼다. 파일·시각·난수·네트워크·외부 명령을 만지지 않는다 — bash 3.2 내장만.
#
# 레코드 형식(탭 구분, 한 줄 한 레코드):
#   색인   : slug \t status \t obsoleted_by
#   계획   : conv1,conv2 \t supersedes_n \t has_purity(0|1)
#   결정   : slug|unmatched \t verdict \t minutes
#   지표   : slug \t value|none
#   요약   : n \t m \t sum \t avg10 \t med10     (x10 = 소수 한 자리 고정)
#
# 계약: core/contracts/purity.md

# ---------------------------------------------------------------- 내부 도우미

# @pure
# 역할: 앞뒤 공백 · 탭 · 줄바꿈을 지운다
# 종류: 다듬기
# 예: "  a b  " → "a b"
# <문자열> → 앞뒤 공백을 뗀 문자열.
scv_mx_trim() {
  local s="${1:-}"
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  printf '%s' "$s"
}

# @pure
# 역할: 값 뒤의 " # 주석" 과 감싼 따옴표를 떼고 남은 값을 낸다
# 종류: 다듬기
# 예: '"my title" # note' → "my title"
# <값> → 뒤따르는 " # 주석" 과 감싼 따옴표를 뗀 값. 첫 낱말만 남기지 않는다 —
# 경로에 공백은 없지만 제목에는 있다.
scv_mx_strip_comment() {
  local v="${1:-}"
  v="${v%%[[:space:]]#*}"
  v="$(scv_mx_trim "$v")"
  v="${v#\"}"; v="${v%\"}"
  v="${v#\'}"; v="${v%\'}"
  printf '%s' "$v"
}

# ---------------------------------------------------------------- 시각

# @pure
# 역할: "YYYY-MM-DD HH:MM" 을 1970-01-01 00:00 기준 분 수로 바꾼다 (형식이 아니면 빈 값)
# 종류: 변환
# 예: "1970-01-02 00:30" → "1470"
# 예: "nope" → ""
# "YYYY-MM-DD HH:MM" → 1970-01-01 00:00 기준 분(정수). 형식이 아니면 빈 값.
# days-from-civil 공식 — date 를 부르지 않는다.
scv_mx_civil_to_minutes() {
  local s="${1:-}" y m d hh mi era yoe doy doe days
  [[ "$s" =~ ^([0-9]{4})-([0-9]{2})-([0-9]{2})\ ([0-9]{2}):([0-9]{2})$ ]] || return 0
  y=$((10#${BASH_REMATCH[1]})); m=$((10#${BASH_REMATCH[2]})); d=$((10#${BASH_REMATCH[3]}))
  hh=$((10#${BASH_REMATCH[4]})); mi=$((10#${BASH_REMATCH[5]}))
  (( m >= 1 && m <= 12 && d >= 1 && d <= 31 && hh <= 23 && mi <= 59 )) || return 0
  (( m <= 2 )) && y=$(( y - 1 ))
  era=$(( y / 400 ))
  yoe=$(( y - era * 400 ))
  if (( m > 2 )); then doy=$(( (153 * (m - 3) + 2) / 5 + d - 1 )); else doy=$(( (153 * (m + 9) + 2) / 5 + d - 1 )); fi
  doe=$(( yoe * 365 + yoe / 4 - yoe / 100 + doy ))
  days=$(( era * 146097 + doe - 719468 ))
  printf '%s' $(( days * 1440 + hh * 60 + mi ))
}

# ---------------------------------------------------------------- 파싱

# @pure
# 역할: INDEX.yaml 텍스트에서 slug · status · obsoleted_by 를 탭 구분 줄로 뽑는다
# 종류: 꺼내기
# 예: $'- slug: a\n  status: adopted\n- slug: b\n  status: archived\n  obsoleted_by: a\n' → $'a\tadopted\t\nb\tarchived\ta'
# <INDEX.yaml 텍스트> → 색인 레코드 줄들 (slug \t status \t obsoleted_by).
scv_mx_parse_index() {
  local text="${1:-}" line key val slug="" status="" obs="" out=""
  while IFS= read -r line || [[ -n "$line" ]]; do
    # 줄마다 하위 셸을 띄우지 않는다 — 다듬기(scv_mx_trim · scv_mx_strip_comment 와 같은 일)를 이 자리에서 한다.
    # 보관된 계획 174개의 색인에서 1.4초가 들던 것이 그 하위 셸이었다(2026-12-02 측정).
    line="${line#"${line%%[![:space:]]*}"}"; line="${line%"${line##*[![:space:]]}"}"
    [[ -z "$line" || "$line" == \#* ]] && continue
    key="${line%%:*}"
    case "$key" in
      "- slug") ;;
      status|obsoleted_by) [[ -n "$slug" ]] || continue ;;
      *) continue ;;
    esac
    val="${line#*:}"; val="${val%%[[:space:]]#*}"
    val="${val#"${val%%[![:space:]]*}"}"; val="${val%"${val##*[![:space:]]}"}"
    val="${val#\"}"; val="${val%\"}"; val="${val#\'}"; val="${val%\'}"
    case "$key" in
      "- slug")
        [[ -n "$slug" ]] && out+="$slug	$status	$obs"$'\n'
        slug="$val"; status=""; obs="" ;;
      status)       status="$val" ;;
      obsoleted_by) obs="$val" ;;
    esac
  done <<< "$text"
  [[ -n "$slug" ]] && out+="$slug	$status	$obs"$'\n'
  printf '%s' "$out"
}

# @pure
# 역할: PLAN.md 프런트매터에서 대화 경로 · supersedes 개수 · 순수함수 절 유무를 한 줄로 뽑는다
# 종류: 꺼내기
# 예: $'---\nraw_sources:\n  - scv/conversations/c1.md\n  - docs/x.md\nsupersedes: [a, b]\n---\n## 순수함수 · 파이프라인\n' → $'scv/conversations/c1.md\t2\t1'
# <PLAN.md 텍스트> → 계획 레코드 한 줄 (conv1,conv2 \t supersedes_n \t has_purity).
# 프런트매터의 raw_sources(블록·인라인) 중 conversations/ 경로만, supersedes 의
# 항목 수, 본문에 "## 순수함수 · 파이프라인" 헤딩이 있는지.
scv_mx_parse_plan() {
  local text="${1:-}" line t key in_fm=0 fm_seen=0 list="" convs="" sup_n=0 purity=0 item inline
  while IFS= read -r line || [[ -n "$line" ]]; do
    if (( ! fm_seen )); then
      if (( ! in_fm )); then
        [[ "$line" == "---" ]] && in_fm=1
        continue
      fi
      if [[ "$line" == "---" ]]; then in_fm=0; fm_seen=1; continue; fi
      # 줄마다 하위 셸을 띄우지 않는다 — 다듬기(scv_mx_trim · scv_mx_strip_comment 와 같은 일)를 이 자리에서 한다.
      # 계획서 174개에 8초가 넘게 들던 것이 그 하위 셸이었다(2026-12-02 측정).
      t="${line#"${line%%[![:space:]]*}"}"; t="${t%"${t##*[![:space:]]}"}"
      [[ -z "$t" || "$t" == \#* ]] && continue
      if [[ "$t" == "- "* ]]; then
        [[ -n "$list" ]] || continue
        item="${t#- }"; item="${item%%[[:space:]]#*}"
        item="${item#"${item%%[![:space:]]*}"}"; item="${item%"${item##*[![:space:]]}"}"
        item="${item#\"}"; item="${item%\"}"; item="${item#\'}"; item="${item%\'}"
        [[ -z "$item" ]] && continue
        case "$list" in
          raw_sources) [[ "$item" == *conversations/* ]] && convs+="${convs:+,}$item" ;;
          supersedes)  sup_n=$(( sup_n + 1 )) ;;
        esac
        continue
      fi
      # 맥 기본 bash 3.2 는 UTF-8 지역 설정에서 [a-z] 범위가 대문자까지 맞춘다 — 글자를 하나하나 적는다
      if [[ "$line" == [abcdefghijklmnopqrstuvwxyz_]*:* ]]; then
        list=""
        key="${line%%:*}"; inline="${line#*:}"; inline="${inline%%[[:space:]]#*}"
        inline="${inline#"${inline%%[![:space:]]*}"}"; inline="${inline%"${inline##*[![:space:]]}"}"
        inline="${inline#\"}"; inline="${inline%\"}"; inline="${inline#\'}"; inline="${inline%\'}"
        case "$key" in
          raw_sources|supersedes)
            if [[ -z "$inline" ]]; then
              list="$key"
            elif [[ "$inline" == \[*\] ]]; then
              inline="${inline#[}"; inline="${inline%]}"
              local parts=()
              IFS=',' read -r -a parts <<< "$inline"
              # bash 3.2 + set -u: 빈 배열의 "${a[@]}" 는 unbound — ${a[@]+"${a[@]}"} 꼴로 편다
              for item in ${parts[@]+"${parts[@]}"}; do
                item="${item%%[[:space:]]#*}"
                item="${item#"${item%%[![:space:]]*}"}"; item="${item%"${item##*[![:space:]]}"}"
                item="${item#\"}"; item="${item%\"}"; item="${item#\'}"; item="${item%\'}"
                [[ -z "$item" ]] && continue
                case "$key" in
                  raw_sources) [[ "$item" == *conversations/* ]] && convs+="${convs:+,}$item" ;;
                  supersedes)  sup_n=$(( sup_n + 1 )) ;;
                esac
              done
            fi ;;
        esac
      fi
      continue
    fi
    [[ "$line" == "## 순수함수 · 파이프라인"* ]] && purity=1
  done <<< "$text"
  # 첫 필드가 비면 read 가 앞 탭을 공백으로 보고 잘라 필드가 밀린다 — 빈 값은 "-" 로 낸다
  printf '%s\t%s\t%s\n' "${convs:--}" "$sup_n" "$purity"
}

# @pure
# 역할: 계획서에 적힌 대화 경로를 SCV_DIR 기준 후보 경로 두 줄(그대로 · archive 아래)로 바꾼다
# 종류: 변환
# 예: "scv/conversations/c1.md" → $'conversations/c1.md\nconversations/archive/c1.md'
# <계획서에 적힌 대화 경로> → SCV_DIR 기준 후보 경로 두 줄: 그대로(앞의 scv/ 는 뗀다),
# conversations/archive/<basename>. 실존 확인은 효과층이 한다.
scv_mx_resolve_conv_path() {
  local p="${1:-}" rel base
  [[ -n "$p" ]] || return 0
  rel="${p#scv/}"
  base="${p##*/}"
  printf '%s\n%s\n' "$rel" "conversations/archive/$base"
}

# @pure
# 역할: 대화 파일 텍스트의 "## Turn N" 헤딩 수를 센다 (코드 블록 안은 제외)
# 종류: 세기
# 예: $'## Turn 1 — a\n```\n## Turn 2 — x\n```\n## Turn 3 — b\n' → "2"
# <대화 파일 텍스트> → "## Turn N —" 헤딩 수. 코드 블록(```) 안은 세지 않는다.
scv_mx_count_turns() {
  local text="${1:-}" line n=0 fence=0
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == '```'* ]]; then fence=$(( 1 - fence )); continue; fi
    (( fence )) && continue
    [[ "$line" =~ ^##[[:space:]]+Turn[[:space:]]+[0-9]+ ]] && n=$(( n + 1 ))
  done <<< "$text"
  printf '%s' "$n"
}

# @pure
# 역할: DECISIONS.md 에서 (slug, verdict, 분 단위 시각) 결정 레코드를 탭 구분 줄로 뽑는다
# 종류: 꺼내기
# 예: $'## [2026-10-01 09:00] me — t\n- verdict: adopted | x\n- refs: scv/promote/foo/PLAN.md\n' → $'foo\tadopted\t29847420'
# <DECISIONS.md 텍스트> → 결정 레코드 줄들 (slug|unmatched \t verdict \t minutes).
# 헤더 "## [YYYY-MM-DD HH:MM] author — title" 만 엔트리다 — 템플릿 행([YYYY-…])은
# 시각이 아니라서 버려지고, 그 아래 verdict/refs 도 함께 버려진다.
scv_mx_parse_decisions() {
  local text="${1:-}" line mins="" verdict="" slug="" valid=0 out="" v
  _scv_mx_flush() {
    if (( valid )) && [[ -n "$verdict" ]]; then
      out+="${slug:-unmatched}	$verdict	$mins"$'\n'
    fi
  }
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == "## ["* ]]; then
      _scv_mx_flush
      valid=0; verdict=""; slug=""; mins=""
      if [[ "$line" =~ ^##\ \[([0-9]{4}-[0-9]{2}-[0-9]{2}\ [0-9]{2}:[0-9]{2})\] ]]; then
        mins="$(scv_mx_civil_to_minutes "${BASH_REMATCH[1]}")"
        [[ -n "$mins" ]] && valid=1
      fi
      continue
    fi
    (( valid )) || continue
    if [[ "$line" == "- verdict:"* && -z "$verdict" ]]; then
      v="$(scv_mx_trim "${line#- verdict:}")"
      verdict="${v%%[[:space:]|]*}"
      continue
    fi
    if [[ "$line" == "- refs:"* && -z "$slug" ]]; then
      if [[ "$line" =~ scv/(promote|archive)/([^/[:space:]]+)/ ]]; then
        slug="${BASH_REMATCH[2]}"
      fi
    fi
  done <<< "$text"
  _scv_mx_flush
  unset -f _scv_mx_flush
  printf '%s' "$out"
}

# ---------------------------------------------------------------- 지표

# @pure
# 역할: 색인의 slug 마다 가장 이른 adopted 에서 archived 까지 걸린 분 수를 낸다 (없으면 none)
# 종류: 세기
# 예: $'a\tx\ty\n' $'a\tadopted\t100\na\tarchived\t160\n' → $'a\t60'
# <색인 레코드들> <결정 레코드들> → 지표 줄들 (slug \t minutes|none).
# 같은 slug 의 가장 이른 adopted 시각과, 그 뒤 가장 이른 archived 시각의 차.
scv_mx_metric_lead_time() {
  local index="${1:-}" decisions="${2:-}" line slug verdict mins rest out="" i
  local slugs=() adopted=() archived=()
  while IFS=$'\t' read -r slug verdict mins || [[ -n "$slug" ]]; do
    [[ -z "$slug" || "$slug" == "unmatched" || -z "$mins" ]] && continue
    [[ "$verdict" == "adopted" || "$verdict" == "archived" ]] || continue
    local found=-1
    for (( i = 0; i < ${#slugs[@]}; i++ )); do [[ "${slugs[$i]}" == "$slug" ]] && { found=$i; break; }; done
    if (( found < 0 )); then slugs+=("$slug"); adopted+=(""); archived+=(""); found=$(( ${#slugs[@]} - 1 )); fi
    if [[ "$verdict" == "adopted" ]]; then
      [[ -z "${adopted[$found]}" || mins -lt ${adopted[$found]} ]] && adopted[$found]="$mins"
    else
      [[ -z "${archived[$found]}" || mins -lt ${archived[$found]} ]] && archived[$found]="$mins"
    fi
  done <<< "$decisions"
  while IFS=$'\t' read -r slug rest || [[ -n "$slug" ]]; do
    [[ -z "$slug" ]] && continue
    local a="" b=""
    for (( i = 0; i < ${#slugs[@]}; i++ )); do [[ "${slugs[$i]}" == "$slug" ]] && { a="${adopted[$i]}"; b="${archived[$i]}"; break; }; done
    if [[ -n "$a" && -n "$b" && b -ge a ]]; then out+="$slug	$(( b - a ))"$'\n'; else out+="$slug	none"$'\n'; fi
  done <<< "$index"
  printf '%s' "$out"
}

# @pure
# 역할: 색인의 slug 마다 후속 계획이 있으면 1, 없으면 0 을 낸다 (obsoleted_by 대상 또는 supersedes 보유)
# 종류: 판정
# 예: $'a\tx\tb\nb\tx\t\n' "" → $'a\t0\nb\t1'
# <색인 레코드들> <slug\tsupersedes_n 줄들> → 지표 줄들 (slug \t 0|1).
# 1 = 누군가의 obsoleted_by 대상이거나 supersedes 가 비어 있지 않다 (합집합).
scv_mx_metric_followup() {
  local index="${1:-}" sups="${2:-}" line slug status obs n targets=" " out="" v
  while IFS=$'\t' read -r slug status obs || [[ -n "$slug" ]]; do
    [[ -n "$obs" ]] && targets+="$obs "
  done <<< "$index"
  local sup_slugs=" "
  while IFS=$'\t' read -r slug n || [[ -n "$slug" ]]; do
    [[ -n "$slug" && "$n" =~ ^[0-9]+$ ]] && (( n > 0 )) && sup_slugs+="$slug "
  done <<< "$sups"
  while IFS=$'\t' read -r slug status obs || [[ -n "$slug" ]]; do
    [[ -z "$slug" ]] && continue
    v=0
    [[ "$targets" == *" $slug "* || "$sup_slugs" == *" $slug "* ]] && v=1
    out+="$slug	$v"$'\n'
  done <<< "$index"
  printf '%s' "$out"
}

# @pure
# 역할: 지표 줄들을 값 있는 수 · 전체 수 · 합 · 평균x10 · 중앙값x10 한 줄로 요약한다
# 종류: 세기
# 예: $'a\t10\nb\t20\nc\tnone\n' → $'2\t3\t30\t150\t150'
# <지표 줄들 (slug \t value|none)> → 요약 한 줄 (n \t m \t sum \t avg10 \t med10).
# n = 값이 있는 계획 수, m = 전체. avg10·med10 은 소수 한 자리를 정수로 (x10).
# none 만 있으면 avg10·med10 은 빈 값.
scv_mx_aggregate() {
  local lines="${1:-}" slug v n=0 m=0 sum=0 i j tmp gap avg10="" med10=""
  local vals=()
  while IFS=$'\t' read -r slug v || [[ -n "$slug" ]]; do
    [[ -z "$slug" ]] && continue
    m=$(( m + 1 ))
    [[ "$v" =~ ^[0-9]+$ ]] || continue
    n=$(( n + 1 )); sum=$(( sum + v )); vals+=("$v")
  done <<< "$lines"
  if (( n > 0 )); then
    # 간격을 줄여 가는 삽입 정렬(셸 정렬, 간격 … 40 · 13 · 4 · 1) — sort 를 부르지 않는다.
    # 한 칸씩만 옮기는 삽입 정렬은 값이 많아지면 제곱으로 느려졌다. 정렬된 결과는 같다.
    gap=1
    while (( gap < n / 3 )); do gap=$(( gap * 3 + 1 )); done
    while (( gap >= 1 )); do
      for (( i = gap; i < n; i++ )); do
        tmp=${vals[$i]}; j=$(( i - gap ))
        # bash 3.2 는 단락 평가 뒤에도 음수 첨자를 오류로 본다 — 조건을 둘로 나눈다
        while (( j >= 0 )); do
          (( vals[j] > tmp )) || break
          vals[$(( j + gap ))]=${vals[$j]}; j=$(( j - gap ))
        done
        vals[$(( j + gap ))]=$tmp
      done
      gap=$(( gap / 3 ))
    done
    avg10=$(( (sum * 10 + n / 2) / n ))
    if (( n % 2 )); then med10=$(( vals[n / 2] * 10 )); else med10=$(( (vals[n / 2 - 1] + vals[n / 2]) * 5 )); fi
  fi
  printf '%s\t%s\t%s\t%s\t%s\n' "$n" "$m" "$sum" "$avg10" "$med10"
}

# @pure
# 역할: 10배 한 정수를 소수 한 자리 "d.d" 로 바꾼다 (빈 값이면 "—")
# 종류: 변환
# 예: 25 → "2.5"
# 예: "" → "—"
# <x10 정수> → "d.d". 빈 값이면 "—".
scv_mx_fmt10() {
  local x="${1:-}"
  [[ "$x" =~ ^[0-9]+$ ]] || { printf '%s' "—"; return 0; }
  printf '%s.%s' $(( x / 10 )) $(( x % 10 ))
}

# @pure
# 역할: 네 요약 줄(턴 · 리드타임 · 후속 · 순수)을 파이프 구분 지표 표로 만든다
# 종류: 조립
# 예: $'1\t2\t3\t30\t30' $'1\t1\t5\t50\t50' $'1\t2\t1\t\t' $'1\t2\t1\t\t' → $'지표 | 값 | 적용 범위 | 중앙값\n계획당 대화 턴 수 | 평균 3.0 | 1/2 | 3.0\n승인→보관 리드타임(분) | 평균 5.0 | 1/1 | 5.0\n후속 재발률 | 1/2 | 1/2 | —\n순수 절 보유율 | 1/2 | 1/2 | —'
# <턴 요약> <리드타임 요약> <후속 요약> <순수 요약> → 표 텍스트 (파이프 구분, 네 지표 한 줄씩).
scv_mx_render_table() {
  local t="${1:-}" l="${2:-}" f="${3:-}" p="${4:-}" n m sum avg10 med10
  printf '%s\n' "지표 | 값 | 적용 범위 | 중앙값"
  IFS=$'\t' read -r n m sum avg10 med10 <<< "$t"
  printf '%s\n' "계획당 대화 턴 수 | 평균 $(scv_mx_fmt10 "$avg10") | $n/$m | $(scv_mx_fmt10 "$med10")"
  IFS=$'\t' read -r n m sum avg10 med10 <<< "$l"
  printf '%s\n' "승인→보관 리드타임(분) | 평균 $(scv_mx_fmt10 "$avg10") | $n/$m | $(scv_mx_fmt10 "$med10")"
  IFS=$'\t' read -r n m sum avg10 med10 <<< "$f"
  printf '%s\n' "후속 재발률 | $sum/$m | $n/$m | —"
  IFS=$'\t' read -r n m sum avg10 med10 <<< "$p"
  printf '%s\n' "순수 절 보유율 | $sum/$m | $n/$m | —"
}

# @pure
# 역할: 지표 이름과 지표 줄들을 (지표, slug, 값) TSV 행들로 만든다
# 종류: 조립
# 예: lead $'a\t5\nb\tnone\n' → $'lead\ta\t5\nlead\tb\tnone'
# <지표 이름> <지표 줄들> → TSV 행들 (metric \t slug \t value).
scv_mx_render_tsv() {
  local name="${1:-}" lines="${2:-}" slug v
  while IFS=$'\t' read -r slug v || [[ -n "$slug" ]]; do
    [[ -z "$slug" ]] && continue
    printf '%s\t%s\t%s\n' "$name" "$slug" "$v"
  done <<< "$lines"
}

# @pure
# 역할: 저널에서 답 기록 머리줄을 모델 id 별로 세어 많은 순으로 낸다 (표기 없는 답은 라벨 "-")
# 종류: 세기
# 예: $'### [09:00:00] assistant · m1\n### [09:01:00] assistant\n### [09:02:00] assistant · m1\n' → $'m1\t2\n-\t1'
# <저널 텍스트(여러 파일 이어붙임)> → "라벨\t답 수" 줄들, 답 수가 많은 순(같으면 처음 나온 순 — 안정 정렬).
# 답 기록 머리줄 "### [HH:MM:SS] assistant · <모델 id>" 의 모델 id 가 라벨이다(v0.59.0+).
# 모델 표기가 없는 옛 답("### [..] assistant")은 라벨 "-" 로 센다.
scv_mx_count_answers() {
  local text="${1:-}" line label labels=() counts=() i j n=0 tl tc
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^\#\#\#\ \[[0-9:]+\]\ assistant(\ ·\ (.+))?$ ]] || continue
    label="${BASH_REMATCH[2]:--}"
    for (( i = 0; i < n; i++ )); do [[ "${labels[$i]}" == "$label" ]] && break; done
    if (( i == n )); then labels[$n]="$label"; counts[$n]=0; n=$((n + 1)); fi
    counts[$i]=$(( ${counts[$i]} + 1 ))
  done <<< "$text"
  # 삽입 정렬: 답 수 내림차순, 같으면 처음 나온 순 (안정 — sort 를 부르지 않는다)
  for (( i = 1; i < n; i++ )); do
    tl="${labels[$i]}"; tc="${counts[$i]}"; j=$((i - 1))
    while (( j >= 0 )); do
      if (( ${counts[$j]} < tc )); then
        labels[$((j + 1))]="${labels[$j]}"; counts[$((j + 1))]="${counts[$j]}"; j=$((j - 1))
      else break; fi
    done
    labels[$((j + 1))]="$tl"; counts[$((j + 1))]="$tc"
  done
  for (( i = 0; i < n; i++ )); do printf '%s\t%s\n' "${labels[$i]}" "${counts[$i]}"; done
}

# @pure
# 역할: 모델별 답 수 줄들을 표의 "모델별 답 수" 한 줄로 만든다
# 종류: 조립
# 예: $'m1\t2\n-\t1\n' → "모델별 답 수 | m1 2 · 표기 없음 1 | 2/3 | —"
# 예: "" → "모델별 답 수 | — | 0/0 | —"
# <"라벨\t답 수" 줄들> → 표의 한 줄: "모델별 답 수 | A 3 · B 2 · 표기 없음 1 | <표기된 답>/<모든 답> | —".
# 답이 하나도 없으면 "모델별 답 수 | — | 0/0 | —".
scv_mx_render_models() {
  local lines="${1:-}" label c parts="" tagged=0 total=0
  while IFS=$'\t' read -r label c || [[ -n "$label" ]]; do
    [[ -n "$label" && "$c" =~ ^[0-9]+$ ]] || continue
    total=$((total + c))
    if [[ "$label" == "-" ]]; then parts+="${parts:+ · }표기 없음 $c"; else tagged=$((tagged + c)); parts+="${parts:+ · }$label $c"; fi
  done <<< "$lines"
  printf '%s\n' "모델별 답 수 | ${parts:-—} | $tagged/$total | —"
}

# ---------------------------------------------------------------- 신호 세 가지
#
# 상태 화면 끝에 보이는 세 줄(계획 20261202-wookiya1364-three-signals-gauge): 뒤에 다시 손본 계획의 추세,
# 답을 기다린 시간, 재고. 값은 보이기만 한다 — 어느 값이 좋고 나쁜지는 여기서 정하지 않는다.
#
# 요약 형식(탭 구분 한 줄, 자료가 없으면 낱말 none 하나):
#   추세   : 전체 재발 \t 전체 수 \t 가장 새 창 재발 \t 수 \t 자리 잡은 창 재발 \t 수 \t 그 앞 창 재발 \t 수 \t up|down|flat|short
#   기다림 : 개수 \t 중앙값(초) \t 열에 아홉 번째 값(초)
#   재고   : 수 \t 가장 오래된 나이(일)|- \t 상태 수,상태 수,…

# @pure
# 역할: 보관 순서의 재발 여부 줄을 전체 · 가장 새 창 · 자리 잡은 창 · 그 앞 창으로 나눠 세고, 자리 잡은 창과 그 앞 창만 견줘 추세(2개 이상 다르면 up · down, 아니면 flat, 창 셋이 안 차면 short)를 낸다 — 줄이 없으면 none
# 종류: 세기
# 예: $'a\t0\nb\t0\nc\t1\nd\t1\ne\t0\nf\t0\n' 2 → $'2\t6\t0\t2\t2\t2\t0\t2\tup'
# 예: $'a\t1\nb\t1\nc\t0\nd\t0\ne\t1\nf\t0\n' 2 → $'3\t6\t1\t2\t0\t2\t2\t2\tdown'
# 예: $'a\t1\nb\t0\nc\t1\n' 1 → $'2\t3\t1\t1\t0\t1\t1\t1\tflat'
# 예: $'a\t1\nb\t0\nc\t0\nd\t1\n' 1 → $'2\t4\t1\t1\t0\t1\t0\t1\tflat'
# 예: $'a\t1\nb\t0\n' 30 → $'1\t2\t1\t2\t0\t0\t0\t0\tshort'
# 예: "" 30 → "none"
# <지표 줄들 (slug \t 0|1, 보관 순서 — 첫 줄이 가장 오래된 것)> <창 크기(기본 30)> → 추세 요약 한 줄.
# 가장 새 창 = 끝의 <창 크기>줄, 자리 잡은 창 = 그 앞의 <창 크기>줄, 그 앞 창 = 다시 그 앞의 <창 크기>줄. 더 오래된 줄은 전체에만 든다.
# 추세는 자리 잡은 창과 그 앞 창의 재발 수를 견준 방향이다(견줄 때 두 창의 크기는 같다): 2개 이상 많으면 up, 2개 이상 적으면 down,
# 차이가 1개 이하면 flat — 계획 하나로 방향 낱말이 뒤집히지 않게 한다(이 저장소의 2026-12-02 값은 0/30 대 1/30 이었다).
# 가장 새 창은 세어 보이기만 하고 방향에는 쓰지 않는다 — 갓 보관된 계획은 아직 다시 손볼 때가 오지 않아 비율이 늘 낮고,
# 그것을 견주면 방향이 늘 "내리는 중" 쪽으로 기운다(이 저장소의 2026-12-02 값: 가장 새 30개 0/30).
# 전체 줄 수가 창 크기의 세 배보다 적으면 short — 그때도 있는 만큼의 창은 센다(없는 창은 0 \t 0).
scv_mx_followup_trend() {
  local lines="${1:-}" win="${2:-30}" slug v n=0 i hits=0 way="short"
  local nh=0 nn sh=0 sn bh=0 bn s0 b0
  local vals=()
  [[ "$win" =~ ^[0-9]+$ ]] || win=30
  (( win >= 1 )) || win=30
  while IFS=$'\t' read -r slug v || [[ -n "$slug" ]]; do
    [[ "$v" == 0 || "$v" == 1 ]] || continue
    vals[$n]=$v; n=$(( n + 1 )); hits=$(( hits + v ))
  done <<< "$lines"
  if (( n == 0 )); then printf 'none'; return 0; fi
  nn=$win; (( nn <= n )) || nn=$n
  sn=$(( n - nn )); (( sn <= win )) || sn=$win
  bn=$(( n - nn - sn )); (( bn <= win )) || bn=$win
  s0=$(( n - nn - sn )); b0=$(( s0 - bn ))
  for (( i = n - nn; i < n; i++ )); do nh=$(( nh + vals[i] )); done
  for (( i = s0; i < s0 + sn; i++ )); do sh=$(( sh + vals[i] )); done
  for (( i = b0; i < b0 + bn; i++ )); do bh=$(( bh + vals[i] )); done
  if (( n >= 3 * win )); then
    if (( sh - bh >= 2 )); then way="up"; elif (( bh - sh >= 2 )); then way="down"; else way="flat"; fi
  fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s' "$hits" "$n" "$nh" "$nn" "$sh" "$sn" "$bh" "$bn" "$way"
}

# @pure
# 역할: 저널 머리줄에서 답 바로 다음에 온 사람의 글까지 걸린 초를 모은다 — 같은 날 안에서만, 자동 알림은 빼고
# 종류: 꺼내기
# 예: $'### [10:00:00] assistant · m1\n### [10:01:30] user\n### [10:05:00] assistant\n### [10:06:00] assistant\n### [10:16:00] user\n### [10:17:00] user\n' → $'90\n600'
# 예: $'# Journal — 2026-12-01 — a\n### [23:50:00] assistant\n# Journal — 2026-12-02 — a\n### [00:10:00] user\n' → ""
# 예: $'### [09:00:00] assistant\n### [09:01:00] user\t\x3cnote\x3e\n### [09:02:00] user\n### [09:10:00] assistant\n### [09:10:40] user\tok\n' note → "40"
# 예: $'# Journal — 2026-12-01 — a\n### [09:00:00] assistant\n### [09:00:11] user\n# Journal — 2026-12-08 — a\n### [09:00:00] assistant\n### [09:00:33] user\n' "" 2026-12-08 7 → "33"
# <저널 머리줄들> [자동 알림의 꼬리표 이름들(빈칸으로 나눔)] [오늘 YYYY-MM-DD] [날 수] → 초, 한 줄에 하나.
# 받는 줄: 날을 가르는 줄 "# Journal — YYYY-MM-DD…", 머리줄 "### [시:분:초] 화자". 사용자 글의 머리줄에는 탭과 그 글의 첫 줄이
# 붙을 수 있다("### [시:분:초] user<TAB>첫 줄" — 계기판의 입구가 저널에서 그렇게 뽑는다). 그 밖의 줄은 보지 않는다.
# 짝: 답(assistant) 바로 다음의 사람 글(user)만. 답이 연달아 오면 뒤의 답에서 세고, 사람 글이 연달아 오면 둘째는 짝이 아니다.
# 날을 가르는 줄 · 다른 화자의 글 · 자동 알림은 짝을 끊는다(그 뒤의 사람 글은 앞의 답과 짝이 아니다).
# 자동 알림: 첫 줄이 받은 꼬리표 이름의 여는 꼬리표로 시작하는 사용자 글. 이름을 받지 않으면 가릴 수 없어 모두 사람 글로 센다 —
# 그때는 부르는 쪽이 세 줄에 그 사실을 적는다(scv_mx_signal_lines 의 다섯째 인자).
# 오늘과 날 수를 받으면 오늘까지 그 날 수 안의 날만 센다(날을 모르는 줄은 세지 않는다). 시계는 읽지 않는다.
# 꺾쇠는 글자 코드로 적는다 — 순수성 검사가 그 글자를 파일 읽기 · 쓰기로 본다.
scv_mx_reply_gaps() {
  local lines="${1:-}" tags="${2:-}" today="${3:-}" days="${4:-}"
  local line rest who first t lt=$'\x3c' gt=$'\x3e' tab=$'\t'
  local pending="" secs inwin=1 tmin="" dmin age auto
  local names=()
  IFS=$' \t\n' read -r -a names <<< "${tags//$'\n'/ }"
  if [[ -n "$today" && "$days" =~ ^[0-9]+$ ]]; then tmin="$(scv_mx_civil_to_minutes "$today 00:00")"; fi
  [[ -n "$tmin" ]] && inwin=0
  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in
      "# Journal — "*)
        pending=""
        [[ -n "$tmin" ]] || continue
        inwin=0
        rest="${line#"# Journal — "}"
        dmin="$(scv_mx_civil_to_minutes "${rest:0:10} 00:00")"
        [[ -n "$dmin" ]] || continue
        age=$(( (tmin - dmin) / 1440 ))
        (( age >= 0 && age < days )) && inwin=1 ;;
      "### ["*)
        (( inwin )) || continue
        [[ "$line" =~ ^\#\#\#\ \[([0-9][0-9]):([0-9][0-9]):([0-9][0-9])\]\ (.*)$ ]] || continue
        secs=$(( 10#${BASH_REMATCH[1]} * 3600 + 10#${BASH_REMATCH[2]} * 60 + 10#${BASH_REMATCH[3]} ))
        rest="${BASH_REMATCH[4]}"
        who="${rest%%"$tab"*}"; first=""
        [[ "$rest" == *"$tab"* ]] && first="${rest#*"$tab"}"
        case "$who" in
          assistant|"assistant "*) pending="$secs" ;;
          user)
            auto=0
            if [[ "$first" == "$lt"* ]]; then
              for t in ${names[@]+"${names[@]}"}; do
                [[ "$first" == "$lt$t$gt"* || "$first" == "$lt$t "* ]] && { auto=1; break; }
              done
            fi
            if (( ! auto )) && [[ -n "$pending" ]]; then
              (( secs >= pending )) && printf '%s\n' $(( secs - pending ))
            fi
            pending="" ;;
          *) pending="" ;;
        esac ;;
    esac
  done <<< "$lines"
  return 0
}

# @pure
# 역할: 초 목록의 개수 · 중앙값 · 열에 아홉 번째 값을 한 줄로 낸다 — 목록이 비면 none
# 종류: 세기
# 예: $'10\n20\n30\n40\n50\n60\n70\n80\n90\n100\n' → $'10\t55\t90'
# 예: $'9\nx\n7\n' → $'2\t8\t9'
# 예: "42" → $'1\t42\t42'
# 예: "" → "none"
# <초 목록(한 줄에 하나)> → 기다림 요약 한 줄 (개수 \t 중앙값 \t 열에 아홉 번째 값). 숫자가 아닌 줄은 세지 않는다.
# 중앙값: 개수가 짝수면 가운데 두 값의 평균(소수는 버림). 열에 아홉 번째 값: 작은 순으로 세운 뒤 (개수 × 0.9)를 올림한 자리의 값.
# 정렬은 간격을 줄여 가는 삽입 정렬(scv_mx_aggregate 와 같은 방식) — sort 를 부르지 않는다.
scv_mx_gap_summary() {
  local lines="${1:-}" v n=0 i j tmp gap med rank
  local vals=()
  while IFS= read -r v || [[ -n "$v" ]]; do
    [[ "$v" =~ ^[0-9]+$ ]] || continue
    vals[$n]=$(( 10#$v )); n=$(( n + 1 ))
  done <<< "$lines"
  if (( n == 0 )); then printf 'none'; return 0; fi
  gap=1
  while (( gap < n / 3 )); do gap=$(( gap * 3 + 1 )); done
  while (( gap >= 1 )); do
    for (( i = gap; i < n; i++ )); do
      tmp=${vals[$i]}; j=$(( i - gap ))
      while (( j >= 0 )); do
        (( vals[j] > tmp )) || break
        vals[$(( j + gap ))]=${vals[$j]}; j=$(( j - gap ))
      done
      vals[$(( j + gap ))]=$tmp
    done
    gap=$(( gap / 3 ))
  done
  if (( n % 2 )); then med=${vals[$(( n / 2 ))]}; else med=$(( (vals[n / 2 - 1] + vals[n / 2]) / 2 )); fi
  rank=$(( (n * 9 + 9) / 10 ))
  printf '%s\t%s\t%s' "$n" "$med" "${vals[$(( rank - 1 ))]}"
}

# @pure
# 역할: 열린 계획의 상태 · 만든 날 줄에서 수 · 가장 오래된 것의 나이(일) · 상태별 수를 한 줄로 낸다 — 줄이 없으면 none
# 종류: 세기
# 예: $'testing\t2026-11-27\nin_progress\t2026-11-30\nin_progress\t2026-12-01\nplanned\t2026-12-02\n' 2026-12-02 → $'4\t5\ttesting 1,in_progress 2,planned 1'
# 예: $'planned\t2025-12-30\n' 2026-01-02 → $'1\t3\tplanned 1'
# 예: $'planned\t-\n' 2026-12-02 → $'1\t-\tplanned 1'
# 예: "" 2026-12-02 → "none"
# <"상태 \t 만든 날(YYYY-MM-DD)" 줄들> <오늘 YYYY-MM-DD> → 재고 요약 한 줄 (수 \t 나이|- \t 상태 수,상태 수,…).
# 오늘은 인자로 받는다 — 시계를 읽지 않는다. 날의 차이는 scv_mx_civil_to_minutes 로 낸다(달 · 해를 넘어도 같다).
# 상태별 수는 처음 나온 순서다. 상태가 적히지 않은 계획은 부르는 쪽이 "-" 로 넘긴다(빈 칸은 탭 읽기에서 밀린다).
# 만든 날이 날짜 모양이 아닌 계획은 수에만 든다. 나이를 하나도 낼 수 없으면 나이 칸은 "-". 오늘보다 뒤에 만든 계획의 나이는 0.
scv_mx_inventory() {
  local lines="${1:-}" today="${2:-}" st made n=0 i k tmin dmin age oldest="" by=""
  local names=() counts=()
  tmin="$(scv_mx_civil_to_minutes "$today 00:00")"
  while IFS=$'\t' read -r st made || [[ -n "$st" ]]; do
    [[ -n "$st" ]] || continue
    st="${st//,/ }"
    n=$(( n + 1 )); k=${#names[@]}
    for (( i = 0; i < k; i++ )); do [[ "${names[$i]}" == "$st" ]] && break; done
    if (( i == k )); then names[$k]="$st"; counts[$k]=0; fi
    counts[$i]=$(( ${counts[$i]} + 1 ))
    [[ -n "$tmin" ]] || continue
    dmin="$(scv_mx_civil_to_minutes "$made 00:00")"
    [[ -n "$dmin" ]] || continue
    age=$(( (tmin - dmin) / 1440 ))
    (( age >= 0 )) || age=0
    [[ -n "$oldest" ]] || oldest=$age
    (( age > oldest )) && oldest=$age
  done <<< "$lines"
  if (( n == 0 )); then printf 'none'; return 0; fi
  for (( i = 0; i < ${#names[@]}; i++ )); do by+="${by:+,}${names[$i]} ${counts[$i]}"; done
  printf '%s\t%s\t%s' "$n" "${oldest:--}" "$by"
}

# @pure
# 역할: 세 요약(추세 · 기다림 · 재고)을 상태 화면의 세 줄로 만든다 — 언어가 korean 이면 한국어, 그 밖은 영어, 자료가 없는 줄은 "자료 없음"
# 종류: 조립
# 예: $'10\t100\t2\t30\t6\t30\t1\t30\tup' $'10\t55\t90' $'4\t5\ttesting 1,in_progress 2,planned 1' korean 1 7 → $'뒤에 다시 손본 계획: 전체 10/100 · 자리 잡은 30개 6/30 · 그 앞 30개 1/30 · 오르는 중 (가장 새 30개 2/30 은 아직 일러 뺌)\n답을 기다린 시간: 중앙값 55초 · 열에 아홉 번째 값 1분 30초 · 10번 (최근 7일)\n재고: 열린 계획 4개 · testing 1 · in_progress 2 · planned 1 · 가장 오래된 것 5일'
# 예: $'10\t100\t2\t30\t6\t30\t1\t30\tup' $'10\t55\t90' $'4\t5\ttesting 1,in_progress 2,planned 1' english 1 7 → $'Plans reworked later: all 10/100 · settled 30 6/30 · 30 before them 1/30 · rising (newest 30 2/30 left out, too early)\nWait for a reply: median 55s · 9 in 10 within 1m 30s · 10 replies (last 7 days)\nOpen plans: 4 · testing 1 · in_progress 2 · planned 1 · oldest 5 days'
# 예: $'3\t40\t2\t30\t1\t10\t0\t0\tshort' $'2\t50\t60' none korean → $'뒤에 다시 손본 계획: 전체 3/40 · 자리 잡은 10개 1/10 · 추세는 자료 부족 (가장 새 30개 2/30 은 아직 일러 뺌)\n답을 기다린 시간: 중앙값 50초 · 열에 아홉 번째 값 1분 · 2번 · 자동 알림 포함\n재고: 자료 없음'
# 예: $'8\t174\t0\t30\t0\t30\t1\t30\tflat' none none korean 1 7 → $'뒤에 다시 손본 계획: 전체 8/174 · 자리 잡은 30개 0/30 · 그 앞 30개 1/30 · 그대로 (차이 1개 이하) (가장 새 30개 0/30 은 아직 일러 뺌)\n답을 기다린 시간: 자료 없음\n재고: 자료 없음'
# 예: none none none english → $'Plans reworked later: no data\nWait for a reply: no data\nOpen plans: no data'
# <추세 요약> <기다림 요약> <재고 요약> <언어> [자동 알림을 가렸는가 1|0] [기다림을 센 날 수] → 세 줄.
# 다섯째 인자가 1 이 아니면 둘째 줄 끝에 "자동 알림 포함"을 적는다 — 가리지 못한 값을 가린 값처럼 보이지 않는다.
# 여섯째 인자가 숫자면 둘째 줄에 "(최근 N일)"을 적는다. 요약이 none 이거나 모양이 다르면 그 줄은 "자료 없음"이고 숫자를 적지 않는다.
# 시간: 60초 아래는 초, 한 시간 아래는 분과 초, 그 위는 시간과 분(초는 적지 않는다). 상태 "-" 는 "표기 없음"으로 적는다.
# 첫 줄: 두 창의 차이가 1개 이하면 "그대로 (차이 1개 이하)"로 까닭까지 적는다. 방향은 자리 잡은 창과 그 앞 창에서만 나온 것이고, 가장 새 창은 괄호 안에 "아직 일러 뺌"으로 따로 적는다. 줄이 없는 창은 적지 않는다.
# 값이 좋은지 나쁜지는 적지 않는다 — 추세는 방향만 적는다.
scv_mx_signal_lines() {
  local trend="${1:-}" gaps="${2:-}" inv="${3:-}" lang="${4:-}" filt="${5:-0}" days="${6:-}"
  local ko=0 a b c d e f g h way x txt pair label cnt body="" times=""
  local parts=()
  case "$lang" in korean|ko) ko=1 ;; esac

  IFS=$'\t' read -r a b c d e f g h way <<< "$trend"
  if [[ "$a$b$c$d$e$f$g$h" =~ ^[0-9]+$ && -n "$h" ]]; then
    case "$way" in up|down|flat|short) ;; *) way="" ;; esac
  else
    way=""
  fi
  if [[ -n "$way" ]] && (( ko )); then
    body="전체 $a/$b"
    [[ "$f" == 0 ]] || body+=" · 자리 잡은 ${f}개 $e/$f"
    [[ "$h" == 0 ]] || body+=" · 그 앞 ${h}개 $g/$h"
    case "$way" in
      up) body+=" · 오르는 중" ;; down) body+=" · 내리는 중" ;; flat) body+=" · 그대로 (차이 1개 이하)" ;; *) body+=" · 추세는 자료 부족" ;;
    esac
    [[ "$d" == 0 ]] || body+=" (가장 새 ${d}개 $c/$d 은 아직 일러 뺌)"
  elif [[ -n "$way" ]]; then
    body="all $a/$b"
    [[ "$f" == 0 ]] || body+=" · settled $f $e/$f"
    [[ "$h" == 0 ]] || body+=" · $h before them $g/$h"
    case "$way" in
      up) body+=" · rising" ;; down) body+=" · falling" ;; flat) body+=" · steady (differs by 1 or less)" ;; *) body+=" · trend: not enough data" ;;
    esac
    [[ "$d" == 0 ]] || body+=" (newest $d $c/$d left out, too early)"
  fi
  if (( ko )); then printf '%s\n' "뒤에 다시 손본 계획: ${body:-자료 없음}"; else printf '%s\n' "Plans reworked later: ${body:-no data}"; fi

  body=""
  IFS=$'\t' read -r a b c d <<< "$gaps"
  if [[ "$a$b$c" =~ ^[0-9]+$ && -n "$c" && -z "$d" ]]; then
    for x in "$b" "$c"; do
      x=$(( 10#$x ))
      if (( x < 60 )); then
        if (( ko )); then txt="${x}초"; else txt="${x}s"; fi
      elif (( x < 3600 )); then
        if (( ko )); then txt="$(( x / 60 ))분"; (( x % 60 )) && txt+=" $(( x % 60 ))초"
        else txt="$(( x / 60 ))m"; (( x % 60 )) && txt+=" $(( x % 60 ))s"; fi
      else
        if (( ko )); then txt="$(( x / 3600 ))시간"; (( x % 3600 / 60 )) && txt+=" $(( x % 3600 / 60 ))분"
        else txt="$(( x / 3600 ))h"; (( x % 3600 / 60 )) && txt+=" $(( x % 3600 / 60 ))m"; fi
      fi
      times+="${times:+|}$txt"
    done
    if (( ko )); then
      body="중앙값 ${times%%|*} · 열에 아홉 번째 값 ${times#*|} · ${a}번"
      [[ "$days" =~ ^[0-9]+$ ]] && body+=" (최근 ${days}일)"
      [[ "$filt" == 1 ]] || body+=" · 자동 알림 포함"
    else
      body="median ${times%%|*} · 9 in 10 within ${times#*|} · $a "
      if [[ "$a" == 1 ]]; then body+="reply"; else body+="replies"; fi
      if [[ "$days" == 1 ]]; then body+=" (last 1 day)"; elif [[ "$days" =~ ^[0-9]+$ ]]; then body+=" (last $days days)"; fi
      [[ "$filt" == 1 ]] || body+=" · automatic notices included"
    fi
  fi
  if (( ko )); then printf '%s\n' "답을 기다린 시간: ${body:-자료 없음}"; else printf '%s\n' "Wait for a reply: ${body:-no data}"; fi

  body=""
  IFS=$'\t' read -r a b c <<< "$inv"
  if [[ "$a" =~ ^[0-9]+$ && -n "$c" ]]; then
    if (( ko )); then body="열린 계획 ${a}개"; else body="$a"; fi
    IFS=',' read -r -a parts <<< "$c"
    for pair in ${parts[@]+"${parts[@]}"}; do
      label="${pair% *}"; cnt="${pair##* }"
      if [[ "$label" == "-" ]]; then
        if (( ko )); then label="표기 없음"; else label="unlabeled"; fi
      fi
      body+=" · $label $cnt"
    done
    if [[ "$b" =~ ^[0-9]+$ ]]; then
      if (( ko )); then body+=" · 가장 오래된 것 ${b}일"
      elif [[ "$b" == 1 ]]; then body+=" · oldest 1 day"
      else body+=" · oldest $b days"; fi
    fi
  fi
  if (( ko )); then printf '%s\n' "재고: ${body:-자료 없음}"; else printf '%s\n' "Open plans: ${body:-no data}"; fi
}
