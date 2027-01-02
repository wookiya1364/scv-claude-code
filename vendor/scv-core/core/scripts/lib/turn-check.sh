#!/usr/bin/env bash
# lib/turn-check.sh — 턴 끝 계획 기록 검사의 순수부. 사진 찍기 · 파일 쓰기는 scripts/turn-check.sh.
#
# 무언가를 고친 턴은 계획에 기록이 남아야 끝난다: 턴 시작과 끝의 사진 차이로 바뀐 파일을 구하고,
# 그 턴에 성공한 plan-link 명령(영수증)과 이번 턴 요청 번호가 든 구조 줄이 계획에 생겼는지 본다.
# bash 3.2(맥 기본)에서도 돈다 — mapfile · 연관 배열 · ${v,,} 를 쓰지 않는다.
# 계획 20261109-wookiya1364-turn-plan-check.

# '하지 않음' 항목 꺼내기 · 다듬기는 lib/plan-link.sh 의 것을 쓴다.
declare -F scv_plan_goal_items >/dev/null 2>&1 || source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/plan-link.sh"

# @pure
# 역할: 도구가 돌린 명령 글이 계획 기록 명령(plan-link 의 기록 다섯 가지)인지 가려 영수증 한 줄을 낸다 — 이름만 적은 명령은 빈 값
# 종류: 판정
# 예: "bash /p/core/scripts/plan-link.sh progress a --step 1 --note x" → "plan-link progress"
# 예: $'cd /w && SCV_TODAY=2026-11-09 bash "/p/plan-link.sh" append a --after 1' → "plan-link append"
# 예: "echo plan-link.sh append; printf x" → ""
# 예: "bash plan-link.sh append a" → ""
# 앞에 `cd <폴더> &&` 하나와 `이름=값` 환경 설정은 허용한다. plan-link 경로는 / 로 시작하는 절대 경로여야 한다.
scv_tc_receipt() {
  local cmd="${1:-}" re
  # 첫 줄만 본다. 줄바꿈이 없는 긴 글에서 "첫 줄바꿈부터 지우기"는 길이의 제곱으로 느리다 — 있을 때만 자른다.
  [[ "$cmd" == *$'\n'* ]] && cmd="${cmd%%$'\n'*}"
  re='^[[:space:]]*(cd[[:space:]]+[^;&|]+(&&|;)[[:space:]]*)?([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*bash[[:space:]]+"?/[^"[:space:]]*/plan-link\.sh"?[[:space:]]+(append|pause|resume|progress|exempt)([[:space:]]|$)'
  if [[ "$cmd" =~ $re ]]; then
    printf 'plan-link %s' "${BASH_REMATCH[4]}"
  fi
}

# 큰 목록에서 줄마다 긴 글 전체를 훑으면 길이의 제곱으로 느려진다(바뀐 파일 2,000개 · 9초, 쓴 파일 목록 44만 줄 · 수 분 —
# 계획 20261119-wookiya1364-turn-check-fast-end). 그래서 아래 비교들은 awk 로 집합을 만들어 한 번만 훑는다.
# 두 글은 표준 입력으로 넘기고 사이에 \036 한 글자 줄을 둔다(경로에 들어가지 않는 글자).
_SCV_TC_AWK_DIFF='part == 0 && $0 == "\036" { part = 1; next }
    part == 0 { if ($0 != "") { s[$0] = 1; p = $0; sub(/\t.*/, "", p); sp[p] = 1 }; next }
    $0 != "" { p = $0; sub(/\t.*/, "", p); ep[p] = 1; if (!($0 in s)) out[p] = 1 }
    END { for (k in sp) if (!(k in ep)) out[k] = 1; for (k in out) print k }'
_SCV_TC_AWK_MINE='part == 0 && $0 == "\036" { part = 1; next }
    part == 0 { if ($0 != "") m[$0] = 1; next }
    $0 != "" && ($0 in m) { print }'
_SCV_TC_AWK_ABS='$0 != "" { print ENVIRON["SCV_TC_ROOT"] "/" $0 }'
# 작은 입력은 셸 반복이 더 빠르다(awk 를 띄우는 값이 더 크다) — 글 길이가 이 바이트 수보다 작으면 옛 셸 방식으로 돈다.
_SCV_TC_SMALL=8000
_SCV_TC_AWK_JOIN='NR > 1 { printf "\n" } { printf "%s", $0 }'   # 줄들을 끝 줄바꿈 없이 잇는다(옛 함수 출력과 같게)

# @deterministic
# 역할: 시작 사진과 끝 사진("경로<TAB>지문" 줄들)을 견줘 이번 턴에 바뀐 경로만 낸다 — 새로 생김 · 지문이 바뀜 · 사라짐
# 종류: 비교
# 예: $'a\t1\nb\t2' $'a\t1\nb\t3\nc\t9' → $'b\nc'
# 예: $'a\t1\nb\t2' $'a\t1' → "b"
# 예: $'a\t1' $'a\t1' → ""
scv_tc_diff() {
  if (( ${#1} + ${#2} < _SCV_TC_SMALL )); then
    local start="${1:-}" end="${2:-}" line path out="" seen=$'\n'
    while IFS= read -r line; do
      [[ -n "$line" ]] || continue
      if [[ $'\n'"$start"$'\n' != *$'\n'"$line"$'\n'* ]]; then
        path="${line%%$'\t'*}"
        [[ "$seen" == *$'\n'"$path"$'\n'* ]] || { seen+="$path"$'\n'; out+="$path"$'\n'; }
      fi
    done <<< "${end%$'\n'}"
    while IFS= read -r line; do
      [[ -n "$line" ]] || continue
      path="${line%%$'\t'*}"
      if [[ $'\n'"$end" != *$'\n'"$path"$'\t'* ]]; then
        [[ "$seen" == *$'\n'"$path"$'\n'* ]] || { seen+="$path"$'\n'; out+="$path"$'\n'; }
      fi
    done <<< "${start%$'\n'}"
    out="${out%$'\n'}"
    [[ -z "$out" ]] || printf '%s' "$out" | LC_ALL=C sort
    return 0
  fi
  printf '%s\n\036\n%s\n' "${1:-}" "${2:-}" | LC_ALL=C awk "$_SCV_TC_AWK_DIFF" | LC_ALL=C sort   # 끝 줄바꿈까지 옛 출력과 같게
}

# 커밋하지 않은 파일의 지문을 다시 쓰는 규칙(0.138.0+). 전에는 셸 명령마다 그런 파일을 모두 다시 읽어, 많고 큰 저장소에서는 명령
# 하나에 몇 초가 들었다. 이제 한 번 읽은 지문을 그때의 모습(고친 시각 · 바뀐 시각 · 크기 · 번호)과 함께 지문책에 적어 두고, 모습이
# 그대로면 다시 읽지 않는다.
#   놓치지 않는 까닭: 내용이 바뀌면 "바뀐 시각"이 지금으로 바뀌고, 고친 시각과 달리 프로그램이 되돌릴 수 없다 — 모습이 같으면 내용도 같다.
#   남는 틈 하나: 파일을 읽은 그 순간에 또 고치면 두 시각이 같게 적힐 수 있다. 그래서 바뀐 지 3초가 안 된 파일은 적지 않고 매번 읽는다.
#   "지금"은 같은 폴더에 방금 쓴 기준 파일의 시각이다. 시각을 1/1000초 아래까지 적지 않는 디스크의 파일도 적지 않는다(바뀐 시각이 따로
#   없는 디스크를 여기서 거른다). 줄바꿈 규칙(.gitattributes)과 git 설정이 바뀌면 지문도 바뀐다 — 앞의 것은 모습에 붙이고 뒤의 것은
#   지문책의 첫 줄로 견준다.
#   한계: 파일을 메모리에 걸어 놓고 고치는 프로그램은 바뀐 시각이 늦게 적힐 수 있다. git 이 바뀐 파일을 가릴 때와 같은 한계다.
_SCV_TC_AWK_SNAP='BEGIN { FS = "\t" }
    function settled(at,  p) {
      return split(at, p, ".") == 2 && length(p[2]) == 9 && substr(p[2], 4) + 0 > 0 && now > 0 && at + 3 <= now
    }
    $0 == "\036" { part++; line = 0; next }
    { line++ }
    part == 0 {
      if (line == 1) key = $0
      else if (line == 2) usable = ($0 == key)
      else if (usable && NF == 3 && $3 ~ /^[0-9a-f]+$/ && (length($3) == 40 || length($3) == 64)) { was[$1] = $2; mark[$1] = $3 }
      next
    }
    part == 1 {
      if (line == 1) ref = $0
      else if (ref != "" && $1 == ref) { split($2, t, ":"); now = t[2] + 0 }
      else look[$1] = $2
      next
    }
    part == 2 {
      if (match($0, /: [^ ]+: [^ ]*$/)) { p = substr($0, 1, RSTART - 1); rule[p] = rule[p] "," substr($0, RSTART + 2) }
      next
    }
    $0 != "" {
      s = look[$0]; plain = (split(s, t, ":") == 5 && t[5] ~ /^8...$/); at = t[2]; size = plain ? t[3] + 0 : 0
      if (plain) s = s rule[$0]
      if (plain && ($0 in was) && was[$0] == s) { out[++n] = "=\t" $0 "\t" s "\t" mark[$0]; next }
      if (!group || files == 1000 || bytes > 64000000) { group++; files = bytes = 0 }
      files++; bytes += size
      if (plain && settled(at)) { keep++; out[++n] = "+\t" $0 "\t" s "\t" group } else out[++n] = "-\t" $0 "\t\t" group
    }
    END { print "#\t" group + 0 "\t" keep + 0; for (i = 1; i <= n; i++) print out[i] }'
_SCV_TC_AWK_SNAP_OUT='BEGIN { FS = "\t" }
    !part { if ($0 == "\036") part = 1; else got[$1] = $2; next }
    $1 == "=" { print $2 "\t" (book ? $3 "\t" $4 : $4); next }
    $1 == "#" || !($2 in got) { next }
    !book { print $2 "\t" got[$2]; next }
    $1 == "+" && got[$2] != "" && got[$2] != "gone" { print $2 "\t" $3 "\t" got[$2] }'

# @deterministic
# 역할: 사진에 담을 파일을 셋으로 가른다 — 적어 둔 지문을 다시 쓸 것(=) · 읽고 지문책에 적을 것(+) · 읽기만 할 것(-). 첫 줄(#)은 읽을 묶음의 수와 적을 파일의 수다
# 종류: 판정/turn
# 예: <<< $'k\nk\na.txt\t5.000000001:5.000000001:4:7:81a4\taaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n\036\n/now\n/now\t9.000000001:9.000000001:1:8:81a4\na.txt\t5.000000001:5.000000001:4:7:81a4\n\036\n\036\na.txt' → $'#\t0\t0\n=\ta.txt\t5.000000001:5.000000001:4:7:81a4\taaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
# 예: <<< $'k\n\036\n/now\n/now\t9.000000001:9.000000001:1:8:81a4\nold.txt\t5.000000001:5.000000001:4:7:81a4\nnew.txt\t5.000000001:8.000000001:4:6:81a4\n\036\nold.txt: text: set\n\036\ngone.txt\nnew.txt\nold.txt' → $'#\t1\t1\n-\tgone.txt\t\t1\n-\tnew.txt\t\t1\n+\told.txt\t5.000000001:5.000000001:4:7:81a4,text: set\t1'
# 표준 입력은 네 덩이고 사이에 \036 한 글자 줄이 있다: 지금의 설정 한 줄 + 지문책(첫 줄은 그때의 설정, 다음은 "경로<TAB>모습<TAB>지문") ·
# 기준 파일의 이름 + "경로<TAB>모습" 줄들 · git 이 답한 줄바꿈 규칙("경로: 이름: 값") · 찍을 경로들.
# 모습은 "고친 시각:바뀐 시각:크기:번호:종류" 이고, 보통 파일은 종류가 8 로 시작한다. 한 묶음은 1000개 또는 64MB 까지다.
scv_tc_snap_plan() { LC_ALL=C awk "$_SCV_TC_AWK_SNAP"; }

# @deterministic
# 역할: 가른 줄과 새로 읽은 지문을 합쳐 사진("경로<TAB>지문") 또는 지문책("경로<TAB>모습<TAB>지문")의 줄들을 만든다 — 아직 읽지 않은 파일은 싣지 않는다
# 종류: 조립/turn
# 예: photo <<< $'b\tbb\nc\tcc\n\036\n#\t1\t1\n=\ta\tA\taa\n+\tb\tB\t1\n-\tc\t\t1' → $'a\taa\nb\tbb\nc\tcc'
# 예: book <<< $'b\tbb\nc\tcc\n\036\n#\t1\t1\n=\ta\tA\taa\n+\tb\tB\t1\n-\tc\t\t1' → $'a\tA\taa\nb\tB\tbb'
# 표준 입력: 새로 읽은 "경로<TAB>지문" 줄들, \036 한 글자 줄, scv_tc_snap_plan 이 낸 줄들.
scv_tc_snap_merge() {
  local book=0; [[ "${1:-photo}" != book ]] || book=1
  LC_ALL=C awk -v book="$book" "$_SCV_TC_AWK_SNAP_OUT"
}

# @deterministic
# 역할: git 이 HEAD 를 옮긴 기록("커밋 번호<TAB>까닭" 줄들)과 새로 보이는 커밋 번호들을 견줘, 이 자리에서 만든 커밋(commit · cherry-pick · revert · am · rebase 로 다시 쓴 것)만 낸다 — pull · merge · checkout 으로 받아 온 커밋은 내지 않는다
# 종류: 고르기
# 예: $'c3\tcommit: 고침\nc2\tpull: Fast-forward\nc1\tcommit (initial): 처음' $'c3\nc2' → "c3"
# 예: $'c5\tpull --rebase origin main (finish): returning to refs/heads/main\nc5\tpull --rebase origin main (pick): 고침' $'c5\nc4' → "c5"
# 예: $'c4\tpull origin main: Merge made by the recursive strategy.\nc3\tcheckout: moving from main to w' $'c4\nc3' → ""
# 예: "" "c1" → ""
scv_tc_made_here() {
  printf '%s\n\036\n%s\n' "${1:-}" "${2:-}" | LC_ALL=C awk -F'\t' '
    $0 == "\036" { part = 1; next }
    part == 0 { if ($2 ~ /^(commit|cherry-pick|revert|am)([: (]|$)/ || $2 ~ /^[^:]*\((pick|reword|edit|squash|fixup|continue)\):/) m[$1] = 1; next }
    $0 != "" && ($0 in m) { print }'
}

# @pure
# 역할: 바뀐 경로 목록에서 SCV 기록 폴더 · graft 그래프와 호스트가 알려 준 설정 경로(: 로 이은 글롭)를 뺀다 — 계획 · 저널 · 대화는 '일'이 아니다
# 종류: 고르기
# 예: $'scv/promote/a/PLAN.md\nsrc/a.ts\nhost/settings.json\nREADME.md' "host/settings.json" → $'src/a.ts\nREADME.md'
# 예: $'graft/x.md\n.scv-pr-artifacts/a.png\nconf/a.toml' "conf/*" → ""
# 예: "" "" → ""
scv_tc_filter() {
  local paths="${1:-}" extra="${2:-}" p g out="" skip globs=()
  # 뺄 글롭은 한 번만 나눠 둔다 — 경로마다 다시 나누면 경로 수만큼 임시 입력을 만들어 느렸다.
  if [[ -n "$extra" ]]; then
    while IFS= read -r g; do [[ -n "$g" ]] && globs+=("$g"); done <<< "${extra//:/$'\n'}"
  fi
  while IFS= read -r p; do
    [[ -n "$p" ]] || continue
    case "$p" in
      scv/*|*/scv/*|graft/*|*/graft/*|.scv-pr-artifacts/*) continue ;;
    esac
    skip=0
    for g in ${globs[@]+"${globs[@]}"}; do
      # shellcheck disable=SC2053
      if [[ "$p" == $g || "$p" == *:$g ]]; then skip=1; break; fi
    done
    (( skip )) || out+="$p"$'\n'
  done <<< "$paths"
  printf '%s' "${out%$'\n'}"
}

# @pure
# 역할: 기록 폴더의 실제 경로들 중 이 저장소 뿌리 아래에 있는 것을 '뺄 글롭'(: 로 이음)으로 바꾼다 — 기록 폴더를 다른 저장소로 연결해 둔 프로젝트에서 그 안 파일을 '일'로 세지 않으려고
# 종류: 변환
# 예: "/b" $'/b/core/raw\n/b/core/journal\n/x/y' → "core/raw/*:core/journal/*"
# 예: "/b" "/b" → "*"
# 예: "/b" "" → ""
scv_tc_record_globs() {
  local root="${1%/}" reals="${2:-}" r out=""
  while IFS= read -r r; do
    [[ -n "$r" ]] || continue
    r="${r%/}"
    if [[ "$r" == "$root" ]]; then out="$out${out:+:}*"
    elif [[ "$r" == "$root"/* ]]; then out="$out${out:+:}${r#"$root"/}/*"; fi
  done <<< "$reals"
  printf '%s' "$out"
}

# @pure
# 역할: 도구 입력에 어떤 칸이 있는지로 이 도구가 파일을 쓰는지 가른다 — 명령 글이 있으면 shell, 경로와 쓸 내용이 있으면 write, 그 밖(읽기 · 찾기)은 read
# 종류: 판정
# 예: "ls" "" "" → "shell"
# 예: "" "/a/b.ts" "yes" → "write"
# 예: "" "/a/b.ts" "" → "read"
# 세 인자: 명령 글 · 파일 경로 · 쓸 내용이 있는지(비지 않으면 있음). 도구 이름은 보지 않는다(호스트마다 다름).
scv_tc_tool_kind() {
  local cmd="${1:-}" path="${2:-}" body="${3:-}"
  if [[ -n "$cmd" ]]; then printf 'shell'
  elif [[ -n "$path" && -n "$body" ]]; then printf 'write'
  else printf 'read'; fi
}

# @deterministic
# 역할: 저장소 맨 위 경로와 그 안의 상대 경로 줄들을 이어 절대 경로 줄들로 바꾼다
# 종류: 변환
# 예: "/r" $'a.ts\nsrc/b.ts' → $'/r/a.ts\n/r/src/b.ts'
# 예: "/r" "" → ""
scv_tc_abs_paths() {
  [[ -n "${2:-}" ]] || return 0
  if (( ${#2} < _SCV_TC_SMALL )); then
    local root="${1%/}" p out=""
    while IFS= read -r p; do [[ -n "$p" ]] && out+="$root/$p"$'\n'; done <<< "$2"
    printf '%s' "${out%$'\n'}"; return 0
  fi
  printf '%s\n' "$2" | SCV_TC_ROOT="${1%/}" awk "$_SCV_TC_AWK_ABS" | awk "$_SCV_TC_AWK_JOIN"
}

# @deterministic
# 역할: 경로 줄들 중 '이 세션이 쓴 파일' 목록에 있는 것만 남긴다 — 다른 세션이 같은 폴더에서 고친 파일을 뺀다
# 종류: 고르기
# 예: $'/r/a\n/r/b' $'/r/b\n/x/c' → "/r/b"
# 예: "/r/a" "" → ""
scv_tc_mine_only() {
  [[ -n "${1:-}" && -n "${2:-}" ]] || return 0
  if (( ${#1} + ${#2} < _SCV_TC_SMALL )); then
    local mine=$'\n'"$2"$'\n' p out=""
    while IFS= read -r p; do [[ -n "$p" && "$mine" == *$'\n'"$p"$'\n'* ]] && out+="$p"$'\n'; done <<< "$1"
    printf '%s' "${out%$'\n'}"; return 0
  fi
  printf '%s\n\036\n%s\n' "$2" "$1" | LC_ALL=C awk "$_SCV_TC_AWK_MINE" | awk "$_SCV_TC_AWK_JOIN"
}

# 내 파일 줄들 앞에 세 목록이 \036 한 글자 줄로 갈려 온다: 내가 쓰기 도구로 쓴 파일 · 남이 쓰기 도구로 쓴 파일 · 남의 집 파일.
_SCV_TC_AWK_FOREIGN='$0 == "\036" && part < 3 { part++; next }
    $0 == "" { next }
    part == 0 { w[$0] = 1; next }
    part == 1 { tw[$0] = 1; next }
    part == 2 { th[$0] = 1; next }
    ($0 in w) { print; next }
    ($0 in tw) { next }
    ($0 in th) && (proj == "" || index($0, proj "/") != 1) { next }
    { print }'

# @deterministic
# 역할: 내 파일 목록에서 다른 세션의 파일을 뺀다 — 내가 쓰기 도구로 쓴 파일은 언제나 남기고, 남이 쓰기 도구로 쓴 파일과 남의 프로젝트 안에서 남이 제 것으로 적은 파일(내 프로젝트 밖)을 뺀다
# 종류: 고르기
# 예: $'/p/a\n/p/b' "/p/a" "/p/a" "" "/p" → $'/p/a\n/p/b'
# 예: $'/p/a\n/p/b' "" "/p/b" "" "/p" → "/p/a"
# 예: $'/q/x.ts\n/p/y.ts' "" "" $'/q/x.ts\n/p/y.ts' "/p" → "/p/y.ts"
# 예: $'/q/x.ts\n/q/z.ts' "" "" "/q/x.ts" "/p" → "/q/z.ts"
# 예: "/p/a" "" "" "" "/p" → "/p/a"
# 예: "" "" "/p/a" "" "/p" → ""
# <내 파일들> <내가 쓰기 도구로 쓴 파일들> <남이 쓰기 도구로 쓴 파일들> <남의 집 파일들> <내 프로젝트 경로> → 남은 내 파일들(순서 그대로, 한 줄에 하나).
# 셸 명령 앞뒤 모습의 차이로 잡은 파일에는 그 사이 같은 저장소에서 다른 세션이 고친 파일이 섞인다(2026-12-06 실제 세션: 읽기만 한 턴이
# 파일 9개로 막힘). 남의 집 파일은 그 세션도 같은 방식으로 잡은 것이라 내 프로젝트 안의 파일이면 빼지 않는다 — 내 변경일 수 있다.
scv_tc_foreign_drop() {
  [[ -n "${1:-}" ]] || return 0
  printf '%s\n\036\n%s\n\036\n%s\n\036\n%s\n' "${2:-}" "${3:-}" "${4:-}" "$1" | LC_ALL=C awk -v proj="${5:-}" "$_SCV_TC_AWK_FOREIGN" | awk "$_SCV_TC_AWK_JOIN"
}

_SCV_TC_AWK_AGENTS='$0 == "\036" { part = 1; next }
    !part && ($4 == "" || $4 == "-") { next }
    !part && ($1 == "launch" || $1 == "resume") { if (!($4 in run)) order[++n] = $4; run[$4] = 1; at[$4] = $2 + 0; next }
    !part && ($1 == "end" || $1 == "close") { if ($4 in run) run[$4] = 0; next }
    part && ($1 == "pass" || $1 == "clean" || $1 == "unknown" || $1 == "unmatched") { if (($3 in run) && $2 + 0 >= at[$3]) seen[$3] = 1 }
    END { for (i = 1; i <= n; i++) print order[i] "\t" (run[order[i]] ? "run" : (order[i] in seen) ? "seen" : "owe") }'

# @deterministic
# 역할: 맡긴 에이전트마다 지금 도는지(run) · 끝났고 기록 대조를 받았는지(seen) · 대조 없이 끝났는지(owe) 가른다
# 종류: 판정/turn
# 예: $'launch\t100\ts\tA1\tp\t1' "" → $'A1\trun'
# 예: $'launch\t100\ts\tA1\tp\t1\nend\t200\ts\tA1\tp' $'pass\t190\tA1\td' → $'A1\tseen'
# 예: $'launch\t100\ts\tA1\tp\t1\nend\t200\ts\tA1\tp' $'back\t190\tA1\trecord' → $'A1\towe'
# 예: $'launch\t100\ts\tA1\tp\t1\nend\t200\ts\tA1\tp\nresume\t300\ts\tA1\tp\nend\t400\ts\tA1\tp' $'pass\t190\tA1\td' → $'A1\towe'
# 예: "" "" → ""
# <지휘 장부 글> <기록 장부 글> → "에이전트<탭>run|seen|owe" 줄들(장부에 맡긴 줄이 있는 에이전트만). 대조는 그 에이전트가 마지막으로 일을 받은
# 뒤의 것만 센다. 되돌림(back) · 확인 요청(ask)은 아직 끝난 대조가 아니다 — 그 뒤에 끊긴 에이전트의 파일은 본 세션이 챙긴다.
scv_tc_agents_state() {
  printf '%s\n\036\n%s\n' "${1:-}" "${2:-}" | LC_ALL=C awk -F'\t' "$_SCV_TC_AWK_AGENTS" | awk "$_SCV_TC_AWK_JOIN"
}

_SCV_TC_AWK_HELD='$0 == "\036" { part = 1; next }
    !part { st[$1] = $2; next }
    $2 != "" { kind = ($1 in st) ? st[$1] : "owe"; if (kind == want || (want == "covered" && kind != "owe")) print $2 }'

# @deterministic
# 역할: 에이전트가 고친 파일 가운데 고른 상태(run · seen · owe · covered)의 에이전트 것만 낸다 — covered 는 그 에이전트 쪽에서 기록을 요구받는 것(run 과 seen)
# 종류: 고르기
# 예: $'A1\trun\nA2\towe' $'A1\t/p/a\nA2\t/p/b' covered → "/p/a"
# 예: $'A1\trun\nA2\towe' $'A1\t/p/a\nA2\t/p/b\nA3\t/p/c' owe → $'/p/b\n/p/c'
# 예: "" "" covered → ""
# <scv_tc_agents_state 의 줄들> <"에이전트<탭>경로…" 줄들> <고를 상태> → 경로들. 장부에 없는 에이전트는 기록을 요구받지 않으므로 owe 로 본다.
scv_tc_held_files() {
  printf '%s\n\036\n%s\n' "${1:-}" "${2:-}" | LC_ALL=C awk -F'\t' -v want="${3:-covered}" "$_SCV_TC_AWK_HELD" | awk "$_SCV_TC_AWK_JOIN"
}

# @pure
# 역할: 계획 글에서 새로 생긴 줄들 중 구조 줄(이력 머리: 추가 · 보류 · 연결 · 재개 · 다시 하기 · 진행 · 예외)의 수를 센다
# 종류: 세기
# 예: $'- **2026-11-09 진행** — 6단계: x\n  - 요청: y (요청 ab12cd34)\n- **2026-11-09 10:00 선택** — 답: z' → "1"
# 예: $'- **2026-11-09 추가** — 7단계 뒤에 새 단계\n그냥 메모' → "1"
# 예: "그냥 메모" → "0"
scv_tc_struct_count() {
  local lines="${1:-}" l n=0 re
  re='^- \*\*[0-9]{4}-[0-9]{2}-[0-9]{2} (추가|보류|연결|재개|다시 하기|진행|예외)\*\* — '
  while IFS= read -r l; do
    [[ "$l" =~ $re ]] && n=$((n + 1))
  done <<< "$lines"
  printf '%s' "$n"
}

# @pure
# 역할: 계획 글에서 새로 생긴 줄들 중 이번 턴 요청 번호 꼬리 "(요청 <번호>)" 가 든 줄의 수를 센다
# 종류: 세기
# 예: $'  - 요청: 고쳐 줘 (요청 ab12cd34)\n- x' "ab12cd34" → "1"
# 예: $'  - 요청: 고쳐 줘 (요청 ab12cd34)' "ffff0000" → "0"
# 예: "x" "" → "0"
scv_tc_req_count() {
  local lines="${1:-}" id="${2:-}" l n=0
  [[ -n "$id" ]] || { printf '0'; return 0; }
  while IFS= read -r l; do
    [[ "$l" == *"(요청 $id)"* ]] && n=$((n + 1))
  done <<< "$lines"
  printf '%s' "$n"
}

# @pure
# 역할: 작은 일(예외)로 적은 턴이 그 뒤 계획에도 기록했는지 본다 — 이번 턴에 새로 생긴 계획 줄에 예외 아닌 구조 줄과 그 요청 줄이 있으면 yes
# 종류: 판정/turn
# 예: $'- **2026-11-09 예외** — small: x\n  - 요청: y (요청 ab)' "ab" → "no"
# 예: $'- **2026-11-09 예외** — small: x\n- **2026-11-09 진행** — 2단계: z\n  - 요청: y (요청 ab)\n  - 요청: y (요청 ab)' "ab" → "yes"
# 예: $'- **2026-11-09 진행** — 2단계: z\n  - 요청: y (요청 cd)' "ab" → "no"
# 예: "" "ab" → "no"
# <새로 생긴 줄들> <이번 턴 요청 번호> → yes | no.
# 예외 기록도 진행 중 계획의 이력에 구조 줄 하나와 요청 줄 하나를 남긴다 — 그 몫을 빼고도 남아야 계획에 적은 것이다.
scv_tc_small_replanned() {
  local lines="${1:-}" id="${2:-}" l ex=0 st rq re='^- \*\*[0-9]{4}-[0-9]{2}-[0-9]{2} 예외\*\* — '
  while IFS= read -r l; do [[ "$l" =~ $re ]] && ex=$((ex + 1)); done <<< "$lines"
  st="$(scv_tc_struct_count "$lines")"; rq="$(scv_tc_req_count "$lines" "$id")"
  if (( st > ex && rq > ex )); then printf yes; else printf no; fi
}

# @pure
# 역할: 요청 원문에서 첨부 파일의 경로를 지우고 그 자리에 "[첨부]"를 둔다 — 원문은 계획 기록(공개될 수 있는 글)에 붙으므로 내 컴퓨터의 경로가 남지 않게
# 종류: 다듬기
# 예: '@"/Users/x/uploads/s/a.png" 이 화면처럼 고쳐줘' → "[첨부] 이 화면처럼 고쳐줘"
# 예: '둘 다 봐 @"/Users/x/a b.png" @"~/c.pdf" 끝' → "둘 다 봐 [첨부] [첨부] 끝"
# 예: "이것 @/Users/x/shot.png 처럼" → "이것 [첨부] 처럼"
# 예: '이름에 골뱅이 @"/Users/x/a@2x.png" 끝' → "이름에 골뱅이 [첨부] 끝"
# 예: "전사 체력 87로 수정해" → "전사 체력 87로 수정해"
# 예: '메일은 a@b.com, 경로 글 @"상대/경로" 는 그대로' → '메일은 a@b.com, 경로 글 @"상대/경로" 는 그대로'
# 지우는 것은 "@" 바로 뒤에 오는 절대 경로(/ 또는 ~/ 로 시작)뿐이다 — 따옴표 꼴(@"…")은 닫는 따옴표까지,
# 맨 꼴(@/…)은 빈칸 앞까지이고 "@" 가 글의 처음이거나 빈칸 뒤일 때만이다(메일 주소는 건드리지 않는다).
# 글을 "@" 에서 한 번만 나눠 조각마다 본다 — 남은 글을 되풀이해 복사하면 첨부 수 × 글 길이만큼 느려진다
# (2026-11-12 실측, 입력 4배에 10.4배 → 나눠 보기로 바꾼 뒤의 값은 계획 20261112-wookiya1364-small-fixes-bundle).
scv_tc_strip_attach() {
  local t="${1:-}" out="" piece prev="" tok held="" mode="" i=0 tail_at="" had_f=""
  [[ "$t" == *@* ]] || { printf '%s' "$t"; return 0; }
  # 바이트로 본다 — 찾는 글(@ · " · / · ~ · 빈칸)이 모두 한 바이트라 답이 같다
  local LC_ALL="${LC_ALL-}"; LC_ALL=C
  [[ "$t" == *@ ]] && tail_at=1
  [[ $- == *f* ]] && had_f=1
  local IFS=@
  set -f; set -- $t; [[ -n "$had_f" ]] || set +f
  for piece in "$@"; do
    if (( i == 0 )); then out="$piece"
    elif [[ "$mode" == quoted ]]; then          # 따옴표 꼴의 경로 안 — 닫는 따옴표를 찾는다
      if [[ "$piece" == *\"* ]]; then tok="${piece%%\"*}"; out+="[첨부]${piece:${#tok}+1}"; mode=""; held=""
      else held+="@$piece"; fi
    elif [[ "$mode" == bare ]]; then            # 맨 꼴의 경로 안 — 빈칸을 찾는다
      if [[ "$piece" == *[[:space:]]* ]]; then tok="${piece%%[[:space:]]*}"; out+="${piece:${#tok}}"; mode=""; fi
    elif [[ "$piece" == \"/* || "$piece" == \"~/* ]]; then
      tok="${piece:1}"
      if [[ "$tok" == *\"* ]]; then tok="${tok%%\"*}"; out+="[첨부]${piece:${#tok}+2}"
      else mode=quoted; held="@$piece"; fi
    elif [[ ( "$piece" == /* || "$piece" == '~/'* ) && ( ( $i == 1 && -z "$prev" ) || "$prev" == *[[:space:]] ) ]]; then
      out+="[첨부]"
      if [[ "$piece" == *[[:space:]]* ]]; then tok="${piece%%[[:space:]]*}"; out+="${piece:${#tok}}"; else mode=bare; fi
    else out+="@$piece"; fi
    prev="$piece"; i=$((i + 1))
  done
  [[ "$mode" == quoted ]] && out+="$held"       # 닫는 따옴표가 없었다 — 경로가 아니다, 그대로 둔다
  [[ -n "$tail_at" ]] && out+="@"
  printf '%s' "$out"
}

# @pure
# 역할: 기록 줄에 붙일 요청 꼬리를 만든다 — 사용자 원문 앞부분(줄바꿈은 빈칸, 80자) + "(요청 <번호>)"
# 종류: 변환
# 예: "ab12cd34" "전사 체력 87로 수정해" → "요청: 전사 체력 87로 수정해 (요청 ab12cd34)"
# 예: "ab12cd34" $'두 줄\n요청' → "요청: 두 줄 요청 (요청 ab12cd34)"
# 예: "" "x" → ""
scv_tc_req_tag() {
  local id="${1:-}" text="${2:-}"
  [[ -n "$id" ]] || return 0
  text="${text//$'\r'/ }"; text="${text//$'\n'/ }"; text="${text//$'\t'/ }"
  while [[ "$text" == *"  "* ]]; do text="${text//  / }"; done
  text="${text# }"; text="${text% }"
  if (( ${#text} > 80 )); then text="${text:0:80}…"; fi
  [[ -n "$text" ]] || text="(원문 없음)"
  printf '요청: %s (요청 %s)' "$text" "$id"
}

# @pure
# 역할: 계획 안 일의 진행 한 줄(이력 항목)을 만든다 — 머리 줄(단계 · 시작/끝/막힘) + 요청 꼬리. 대시보드가 이 줄로 단계 상태를 센다. 상태를 안 주면 시작(0.87.4 — 끝은 직접 말할 때만)
# 종류: 조립
# 예: "2026-11-09" 6 done "2인 적 배수" "요청: x (요청 ab12cd34)" → $'**2026-11-09 진행** — 6단계 끝: 2인 적 배수\n요청: x (요청 ab12cd34)'
# 예: "2026-11-09" 1 doing "준비" "" → "**2026-11-09 진행** — 1단계 시작: 준비"
# 예: "2026-11-09" 1 "" "측정 중" "" → "**2026-11-09 진행** — 1단계 시작: 측정 중"
# 예: "2026-11-09" 2 blocked "키 없음" "" → "**2026-11-09 진행** — 2단계 막힘: 키 없음"
# 예: "2026-11-09" 2 review "영상 보냄" "" → "**2026-11-09 진행** — 2단계 확인 기다림: 영상 보냄"
scv_tc_progress_entry() {
  local day="${1:-}" step="${2:-}" state="${3:-doing}" note="${4:-}" tag="${5:-}" word=시작
  case "$state" in done) word=끝 ;; blocked) word=막힘 ;; review) word="확인 기다림" ;; esac
  printf '**%s 진행** — %s단계 %s: %s' "$day" "$step" "$word" "$note"
  [[ -z "$tag" ]] || printf '\n%s' "$tag"
}

# @pure
# 역할: 항목 낱말들 중 메모 낱말에 있는 것의 수와 항목 낱말 수를 "겹친 수 전체 수"로 낸다 — 같은 낱말은 한 번만 센다
# 종류: 세기
# 예: "환불" "환불 버튼" → "1 1"
# 예: "가나 다라 마바 사아" "가나 사아 자차" → "2 4"
# 예: "" "가나" → "0 0"
scv_tc_overlap_count() {
  local item="${1:-}" text=" ${2:-} " w n=0 t=0 seen=" "
  for w in $item; do
    [[ "$seen" == *" $w "* ]] && continue
    seen="$seen$w "
    t=$((t + 1))
    [[ "$text" == *" $w "* ]] && n=$((n + 1))
  done
  printf '%s %s' "$n" "$t"
}

# @pure
# 역할: 덧붙이거나 진행으로 적으려는 글에 계획의 '하지 않음'(Non-Goals) 항목 낱말의 절반 이상이 들어 있으면 한 줄씩 낸다 — 겹치면 사용자에게 물을 일
# 종류: 판정
# 예: $'## Goals / Non-Goals\n- **Goals**\n  - 결제 버튼\n- **Non-Goals**\n  - 환불 기능' "환불 버튼 추가" → "충돌 · 하지 않기로 함: 환불 기능 ↔ 적으려는 글: 환불 버튼 추가"
# 예: $'## Goals / Non-Goals\n- **Non-Goals**\n  - 환불 기능' "결제 버튼 색" → ""
# 예: $'## Goals / Non-Goals\n- **Non-Goals**\n  - 답 모양 같은 output 규칙의 내용을 바꾸는 일' "시험 파일을 새 모양에 맞춤" → ""
# 예: "# a" "x" → ""
# 낱말 = 2자 이상, 조사 · 흔한 말(기능 · 추가 · 수정 · 변경 · 화면 · 단계 · 계획 · 사용자)은 뺀다. 항목 낱말의 절반 이상(겹친 수 × 2 ≥ 항목 낱말 수)일 때만 충돌 —
# 낱말 하나만 같은 글을 막지 않으려고(0.88.2). 뜻의 충돌은 모델이 판단한다.
scv_tc_nongoal_hits() {
  local plan="${1:-}" text="${2:-}" ng tw out="" n t
  tw="$(scv_tc_words "$text")"
  [[ -n "$tw" ]] || return 0
  while IFS= read -r ng; do
    [[ -n "$ng" ]] || continue
    read -r n t <<< "$(scv_tc_overlap_count "$(scv_tc_words "$(scv_plan_norm_req "$ng")")" "$tw")"
    if (( ${t:-0} > 0 && ${n:-0} * 2 >= t )); then
      [[ -n "$out" ]] && out="$out"$'\n'
      out="${out}충돌 · 하지 않기로 함: $ng ↔ 적으려는 글: $text"
    fi
  done <<< "$(scv_plan_goal_items "$plan" Non-Goals)"
  printf '%s' "$out"
}

# @pure
# 역할: 글을 맞대기용 낱말들로 나눈다 — 2자 이상, 끝 조사를 떼고, 흔한 말은 뺀다(빈칸으로 이음)
# 종류: 다듬기
# 예: "환불 버튼을 추가해" → "환불 버튼 추가해"
# 예: "결제 화면 기능" → "결제"
# 예: "서버에서 받는다" → "서버 받는다"
# 예: "x" → ""
# 답은 지역 설정을 타지 않는다(0.93.1). 낱말은 글자로 나눈다 — 지역 설정이 UTF-8 이 아니면 이 함수 안에서만
# 쓸 수 있는 UTF-8 설정을 고르고, 돌아가면 원래대로다. 조사는 "아무 글자 하나"가 아니라 그 조사 글자를 뗀다 —
# UTF-8 설정이 하나도 없는 기계에서도 글자가 반만 잘려 깨지는 일은 없다(전에는 바이트 하나만 떨어졌다).
scv_tc_words() {
  local t="${1:-}" w out="" c clean="" i=0 n step=8 one='가' l keep
  if [[ ${#one} -ne 1 ]]; then
    local LC_ALL="${LC_ALL-}"; keep="$LC_ALL"
    for l in C.UTF-8 en_US.UTF-8 ko_KR.UTF-8; do
      { LC_ALL="$l"; } 2>/dev/null
      [[ ${#one} -eq 1 ]] && break
    done
    [[ ${#one} -eq 1 ]] || { LC_ALL="$keep"; } 2>/dev/null
  fi
  # 낱말 글자가 아닌 것을 빈칸으로 바꾼다 — 긴 글을 통째로 바꾸면 길이의 제곱으로 느려서(옛 셸은 훨씬 더)
  # 짧은 토막으로 잘라 바꾼다. 글자 하나짜리 무늬라 어디서 잘라도 답은 같다.
  [[ ${BASH_VERSINFO[0]} -ge 4 ]] && step=32
  n=${#t}
  while [[ $i -lt $n ]]; do c="${t:i:step}"; clean+="${c//[^[:alnum:]가-힣%]/ }"; i=$((i + step)); done
  for w in $clean; do
    case "$w" in
      *으로) w="${w%으로}" ;; *에서) w="${w%에서}" ;; *에게) w="${w%에게}" ;; *부터) w="${w%부터}" ;; *까지) w="${w%까지}" ;;
      *은) w="${w%은}" ;; *는) w="${w%는}" ;; *이) w="${w%이}" ;; *가) w="${w%가}" ;; *을) w="${w%을}" ;;
      *를) w="${w%를}" ;; *의) w="${w%의}" ;; *에) w="${w%에}" ;; *로) w="${w%로}" ;; *도) w="${w%도}" ;;
      *만) w="${w%만}" ;; *와) w="${w%와}" ;; *과) w="${w%과}" ;;
    esac
    (( ${#w} >= 2 )) || continue
    case "$w" in 기능|추가|수정|변경|화면|단계|계획|사용자|하기|한다|있음|없음) continue ;; esac
    out+="${out:+ }$w"
  done
  printf '%s' "$out"
}

# 대화 기록 줄에서 "시작 시각 뒤에 어시스턴트가 그 도구를 부른 줄"만 고르는 jq 프로그램 — 함수 밖 상수(순수성 검사가 부등호를 리다이렉션으로 본다).
# 줄 모양은 호스트 판마다 다를 수 있다: JSON 이 아닌 줄 · 칸이 없는 줄 · 내용이 글 하나인 줄은 조용히 버린다.
_SCV_TC_JQ_STEP_CALLS='fromjson? | select(type == "object" and .type == "assistant") | select((.timestamp // "") >= $s)
  | select([(.message.content? // [])[]? | select(type == "object" and .type == "tool_use" and .name == $t)] | length > 0) | 1'

# @deterministic
# 역할: 대화 기록 줄들에서 시작 시각 뒤에 어시스턴트가 그 도구를 부른 줄을 센다 — 도구 이름이 글에만 나온 줄 · 다른 도구 · 시작 앞의 호출 · JSON 이 아닌 줄은 세지 않는다
# 종류: 세기
# 예: '{"type":"assistant","timestamp":"2026-01-02T00:00:00.000Z","message":{"content":[{"type":"tool_use","name":"t"}]}}' t "2026-01-01T00:00:00" → "1"
# 예: '{"type":"assistant","timestamp":"2025-12-31T00:00:00.000Z","message":{"content":[{"type":"tool_use","name":"t"}]}}' t "2026-01-01T00:00:00" → "0"
# 예: '{"type":"user","timestamp":"2026-01-02T00:00:00.000Z","message":{"content":"t 를 불러라 — tool_use"}}' t "2026-01-01T00:00:00" → "0"
# 예: "" t "2026-01-01T00:00:00" → "0"
# 예: "x" t "" → "0"
# <대화 기록 줄들(줄마다 JSON 하나)> <도구 이름> <턴 시작 시각(UTC, 2026-01-01T00:00:00 꼴)> → 수.
# 단계 보고 도구를 앱이 직접 처리하는 호스트에서는 도구 앞 훅이 돌지 않아 표시가 남지 않는다(2026-11-13 실제 세션에서 확인).
# 그때 턴 끝 검사가 이 수를 표시 수 대신 쓴다. 시각은 글자 순서로 견준다 — 둘 다 UTC 이고 같은 꼴이라 순서가 같다.
scv_tc_step_calls() {
  local lines="${1:-}" tool="${2:-}" start="${3:-}" n
  [[ -n "$lines" && -n "$tool" && -n "$start" ]] || { printf '0'; return 0; }
  n="$(printf '%s\n' "$lines" | jq -R -r --arg t "$tool" --arg s "$start" "$_SCV_TC_JQ_STEP_CALLS" 2>/dev/null | grep -c 1)"
  printf '%s' "${n:-0}"
}

# @pure
# 역할: 호스트 설정 글에 대시보드(단계 보고 도구를 주는 모드)가 켜졌다는 표시가 있는지 가린다
# 종류: 판정
# 예: $'{"enabledPlugins": {"scv-dashboard@scv-mods": true}}' '"scv-dashboard@scv-mods": true' → "yes"
# 예: $'{"enabledPlugins": {"scv-dashboard@scv-mods": false}}' '"scv-dashboard@scv-mods": true' → "no"
# 예: "x" "" → "no"
scv_tc_step_on() {
  local text="${1:-}" mark="${2:-}"
  [[ -n "$mark" && "$text" == *"$mark"* ]] && { printf 'yes'; return 0; }
  printf 'no'
}

# @pure
# 역할: 계획 없이 해도 되는 정한 예외 종류인지 가린다 — 릴리스 · 동기화 · 작은 일
# 종류: 판정/gate
# 예: "release" → "yes"
# 예: "sync" → "yes"
# 예: "small" → "yes"
# 예: "misc" → "no"
# small(0.107.0+, 계획 20261129-wookiya1364-one-shot-loop): 계획 파일 없이 한 줄 기록으로 끝내는 작은 일 — 크기 한도는 턴 끝 검사가 본다(scv_small_fits).
scv_tc_exempt_ok() {
  case "${1:-}" in release|sync|small) printf 'yes' ;; *) printf 'no' ;; esac
}

# @pure
# 역할: 바뀐 파일 수와 줄 수가 작은 일의 한도 안인지 본다 — 둘 다 한도 안이어야 fits
# 종류: 판정/gate
# 예: 3 40 3 40 → "fits"
# 예: 4 10 3 40 → "too-big"
# 예: 1 41 3 40 → "too-big"
# 예: 1 x 3 40 → "too-big"
# 예: 2 5 "" "" → "fits"
# <바뀐 파일 수> <바뀐 줄 수> <파일 한도, 없으면 3> <줄 한도, 없으면 40> → fits | too-big. 수가 아닌 값은 넘은 것으로 본다(셀 수 없으면 작다고 하지 않는다).
scv_small_fits() {
  local files="${1:-}" lines="${2:-}" mf="${3:-}" ml="${4:-}"
  [[ "$mf" =~ ^[0-9]+$ ]] || mf=3
  [[ "$ml" =~ ^[0-9]+$ ]] || ml=40
  [[ "$files" =~ ^[0-9]+$ && "$lines" =~ ^[0-9]+$ ]] || { printf 'too-big'; return 0; }
  if (( files <= mf && lines <= ml )); then printf 'fits'; else printf 'too-big'; fi
}

# @pure
# 역할: 예외 기록 한 줄(이력 항목)을 만든다 — 종류 · 이유 + 요청 꼬리
# 종류: 조립
# 예: "2026-11-09" "release" "래퍼 0.86.0" "요청: x (요청 ab12cd34)" → $'**2026-11-09 예외** — release: 래퍼 0.86.0\n요청: x (요청 ab12cd34)'
scv_tc_exempt_entry() {
  local day="${1:-}" kind="${2:-}" why="${3:-}" tag="${4:-}"
  printf '**%s 예외** — %s: %s' "$day" "$kind" "$why"
  [[ -z "$tag" ]] || printf '\n%s' "$tag"
}

# @pure
# 역할: 글을 글자 수로 자른다 — 언어 설정과 상관없이 글자 경계에서 자르고, 잘렸으면 끝에 … 를 붙인다
# 종류: 다듬기
# 예: "가나다라" 2 → "가나…"
# 예: "abc" 3 → "abc"
# 예: "a가b" 2 → "a가…"
# 예: "" 5 → ""
scv_tc_cut_chars() {
  # 바이트로 본다 — 언어 설정이 없는 환경에서는 셸이 글자를 바이트로 세어 한글(3바이트) 중간에서 잘랐다(2026-11-24).
  # 글자의 첫 바이트(이어지는 바이트 0x80 ~ 0xBF 가 아닌 것)만 세면 설정이 있든 없든 같은 자리에서 잘린다.
  local LC_ALL=C
  local s="${1:-}" max="${2:-0}" n i=0 c=0
  n=${#s}
  if (( n <= max )); then printf '%s' "$s"; return 0; fi   # 바이트 수가 한도 이하면 글자 수도 한도 이하다
  while (( i < n )); do
    case "${s:i:1}" in
      [$'\x80'-$'\xbf']) ;;
      *) (( c == max )) && break; c=$((c + 1)) ;;
    esac
    i=$((i + 1))
  done
  if (( i < n )); then printf '%s…' "${s:0:i}"; else printf '%s' "$s"; fi
}

# @pure
# 역할: 선택 답 한 개를 계획 변경 이력 항목으로 만든다 — 답이 머리, 질문이 아래(각 120자, 글자 경계에서 자름)
# 종류: 조립
# 예: "2026-11-09" "10:24" "어떻게 할까요?" "추천대로" → $'**2026-11-09 10:24 선택** — 답: 추천대로\n질문: 어떻게 할까요?'
# 예: "2026-11-09" "10:24" $'두\n줄' "a" → $'**2026-11-09 10:24 선택** — 답: a\n질문: 두 줄'
scv_tc_choice_entry() {
  local LC_ALL=C   # 아래 길이는 바이트 수다 — 120바이트 이하면 자를 일이 없어 자르기 함수를 부르지 않는다
  local day="${1:-}" hm="${2:-}" q="${3:-}" a="${4:-}"
  q="${q//$'\n'/ }"; a="${a//$'\n'/ }"
  (( ${#q} > 120 )) && q="$(scv_tc_cut_chars "$q" 120)"
  (( ${#a} > 120 )) && a="$(scv_tc_cut_chars "$a" 120)"
  printf '**%s %s 선택** — 답: %s\n질문: %s' "$day" "$hm" "$a" "$q"
}

# @pure
# 역할: 계획 하나가 이번 턴에 다뤄졌는지 가린다. 받는 값은 "글 길이 탭 일의 길이 탭 상태" 둘(턴 시작 때 · 지금 — turn-check.sh 의 plan_sizes 가 센 것)과 턴 시작보다 새것인가(1|0). 일의 길이는 스크립트가 스스로 적은 줄을 뺀 것이고, 저절로 만든 계획이면 앞에 a 가 붙는다. 턴 시작 때 없던 계획이거나, 일의 길이가 달라졌거나, 상태가 바뀌었거나(완료로 닫힌 것 · 다른 계획으로 옮긴 것 · 자동 계획이 draft 로 다시 열린 것은 스크립트가 한 일이라 뺀다), 글 길이가 같은 채 새것이면 다룬 것이다. 스크립트가 스스로 적은 줄만 늘었으면 다룬 것이 아니다 — 묻는 일과 상관없는 계획에 선택 답이 적혔다(2026-12-25)
# 종류: 판정/plan
# 예: $'100\t80\tplanned' $'100\t80\tplanned' 0 → "no"
# 예: $'100\t80\tplanned' $'130\t110\tplanned' 1 → "yes"
# 예: $'100\t80\tplanned' $'130\t80\tplanned' 1 → "no"
# 예: $'100\t80\ttesting' $'130\t80\tdone' 1 → "no"
# 예: $'100\t80\tplanned' $'99\t80\tpaused' 1 → "yes"
# 예: $'100\t80\tplanned' $'100\t80\tplanned' 1 → "yes"
# 예: "" $'50\t40\tplanned' 1 → "yes"
# 예: "" $'50\ta0\tdraft' 1 → "no"
# 예: $'100\ta0\tdone' $'130\ta0\tdraft' 1 → "no"
# 예: $'100\ta0\tdraft' $'130\ta0\tsuperseded' 1 → "no"
# 예: $'100\ta0\tdraft' $'130\ta0\tpaused' 1 → "yes"
# 예: "@none" $'100\t80\tplanned' 1 → "yes"
# 예: "100" $'130\t110\tplanned' 0 → "no"
scv_tc_plan_handled() {
  local was="${1:-}" now="${2:-}" newer="${3:-0}" T=$'\t' out=no a b
  a="${was#*"$T"}"; b="${now#*"$T"}"
  if [[ -z "$was" ]]; then
    # 이 턴에 생긴 계획 — 훅이 만들기만 한 자동 계획은 이 턴의 일이 아니다
    [[ "$b" == "a0$T"* ]] || out=yes
  elif [[ "$was" != *"$T"* ]]; then
    # 턴 시작 때의 목록이 없거나(@none) 옛 판이 적은 것이면(칸이 모자람) 시각으로만 가린다
    [[ "$newer" == 1 ]] && out=yes
  elif [[ "${a%%"$T"*}" != "${b%%"$T"*}" ]]; then out=yes
  elif [[ "${was%%"$T"*}" == "${now%%"$T"*}" ]]; then [[ "$newer" == 1 ]] && out=yes
  elif [[ "${a#*"$T"}" != "${b#*"$T"}" ]]; then
    case "$b" in *"${T}done"|*"${T}superseded"|a*"${T}draft") ;; *) out=yes ;; esac
  fi
  printf '%s' "$out"
}

# @pure
# 역할: 이번 턴에 다룬 계획 이름들(최근에 고친 순) 가운데 선택 답을 적을 계획 하나를 고른다 — 없으면 빈 값
# 종류: 고르기
# 예: $'p2\np1' → "p2"
# 예: $'\np1' → "p1"
# 예: "" → ""
scv_tc_choice_target() {
  local l
  while IFS= read -r l; do
    [[ -n "$l" ]] && { printf '%s' "$l"; return 0; }
  done <<< "${1:-}"
  return 0
}

# @pure
# 역할: 묻는 쪽이 적어 둔 값에서 질문 하나의 답을 적을 계획들을 고른다(contracts/choices.md 11). 받는 값은 적어 둔 글(질문 차례대로 쉼표로 나누고, 두 계획의 일이면 + 로 잇고, 어느 계획의 일도 아니면 -) · "몇째 질문/질문 수" · 열린 계획의 폴더 이름들(줄마다 하나). 폴더 이름의 앞(날짜 · 만든 사람)은 빼고 적어도 된다 — 그렇게 끝나는 계획이 하나뿐일 때만 그 계획이다. 칸이 하나면 모든 질문의 것이다. 고른 계획을 줄마다 내고, 적을 계획이 없으면 -, 적어 둔 것이 없는 것과 같으면(빈 글 · 아는 이름이 하나도 없음 · 칸 수가 질문 수와 다름) 빈 값을 낸다
# 종류: 고르기
# 예: "order+fix, fix, -" "1/3" $'d-me-order\nd-you-fix' → $'d-me-order\nd-you-fix'
# 예: "order+fix, fix, -" "2/3" $'d-me-order\nd-you-fix' → "d-you-fix"
# 예: "order+fix, fix, -" "3/3" $'d-me-order\nd-you-fix' → "-"
# 예: "d-me-order" "2/3" $'d-me-order\nd-you-fix' → "d-me-order"
# 예: "order,,gone+fix" "2/3" $'d-me-order\nd-you-fix' → "-"
# 예: "order,,gone+fix" "3/3" $'d-me-order\nd-you-fix' → "d-you-fix"
# 예: "order,fix" "1/3" $'d-me-order\nd-you-fix' → ""
# 예: "order,fix" "0/2" $'d-me-order\nd-you-fix' → ""
# 예: "remember" "1/1" $'d-me-order\nd-you-fix' → ""
# 예: "fix" "1/1" $'d-me-fix\nd-you-fix' → ""
# 예: "fix" "1/1" $'d-me-fix\nfix' → "fix"
# 예: "" "1/1" "d-me-order" → ""
scv_tc_choice_plans() {
  local src="${1:-}" nth="${2:-}" open="${3:-}" i n k=0 cells cell name l hit same out="" known=0 NL=$'\n'
  src="${src//[[:space:]]/}"; i="${nth%%/*}"; n="${nth##*/}"
  [[ -n "$src" ]] || return 0
  cells="${src//[!,]/}"; cells=$(( ${#cells} + 1 ))
  if (( cells == 1 )); then i=1; elif [[ "$cells" != "$n" || "$i" == 0 ]]; then return 0; fi
  src="$src,"
  while [[ -n "$src" ]]; do
    cell="${src%%,*}"; src="${src#*,}"; k=$((k + 1))
    [[ "$cell" != "-" ]] || known=1
    cell="$cell+"
    while [[ -n "$cell" ]]; do
      name="${cell%%+*}"; cell="${cell#*+}"; hit=""; same=0
      [[ -n "$name" ]] || continue
      while IFS= read -r l; do
        if [[ "$l" == "$name" ]]; then hit="$l"; same=1; break; fi
        [[ "$l" != *"-$name" ]] || { hit="$l"; same=$((same + 1)); }
      done <<< "$open"
      [[ "$same" == 1 ]] || continue
      known=1
      [[ "$k" != "$i" || "$NL$out" == *"$NL$hit$NL"* ]] || out="$out$hit$NL"
    done
  done
  # 다른 질문의 칸에라도 계획이 적혀 있으면 묻는 쪽이 가려 적은 것이다 — 빈 칸을 짐작으로 채우지 않는다
  if [[ -n "$out" ]]; then printf '%s' "${out%"$NL"}"; elif (( known )); then printf '%s' "-"; fi
}

# @pure
# 역할: 계획에 못 적은 선택 답을 턴 기록 한 줄로 만든다 — 시각 · 답 · 질문 + 요청 꼬리
# 종류: 조립
# 예: "2026-11-09T10:24:00" $'**2026-11-09 10:24 선택** — 답: a\n질문: q' "요청: x (요청 ab12cd34)" → "2026-11-09T10:24:00 선택 답 · 적을 계획 없음 · 답: a · 질문: q · 요청: x (요청 ab12cd34)"
# 예: "2026-11-09T10:24:00" $'**2026-11-09 10:24 선택** — 답: a\n질문: q' "" → "2026-11-09T10:24:00 선택 답 · 적을 계획 없음 · 답: a · 질문: q"
scv_tc_choice_log_line() {
  local ts="${1:-}" e="${2:-}" tag="${3:-}" head q
  head="${e%%$'\n'*}"; q=""
  [[ "$e" == *$'\n'* ]] && q="${e#*$'\n'}"
  printf '%s 선택 답 · 적을 계획 없음 · 답: %s · 질문: %s' "$ts" "${head#*— 답: }" "${q#질문: }"
  [[ -z "$tag" ]] || printf ' · %s' "$tag"
}

# @pure
# 역할: 사람의 말이 왔을 때 턴 상태를 새로 시작할지 이어 갈지 가린다 — 앞 턴이 끝나지 않았을 때만 이어 간다
# 종류: 판정
# 예: 1 0 → "continue"
# 예: 1 1 → "fresh"
# 예: 0 0 → "fresh"
# 예: 0 1 → "fresh"
# 받는 값: 요청 번호가 있는가(1|0) · 끝 표시가 있는가(1|0). 번호가 없으면 이어 갈 턴이 없다.
# 일하는 도중에 온 말을 새 턴으로 보면 그 앞에 남긴 계획 기록 · 영수증이 '앞 턴 것'이 되어 같은 일에 기록을
# 한 번 더 요구했다(2026-11-12 두 번). 끝 표시는 턴 끝이 통과를 낼 때와 세션을 새로 열거나 다시 열 때 생긴다.
scv_tc_start_mode() {
  if [[ "${1:-0}" == 1 && "${2:-0}" != 1 ]]; then printf 'continue'; else printf 'fresh'; fi
}

# @pure
# 역할: 이어 가는 턴의 요청 글 — 지금 요청 글 뒤에 도중에 온 말을 덧붙이고 글자 수 한도에서 자른다
# 종류: 조립
# 예: "앞 말" "새 말" 4000 → $'앞 말\n(도중에 온 말) 새 말'
# 예: "" "새 말" 4000 → "새 말"
# 예: "앞 말" "" 4000 → "앞 말"
# 예: "abc" "def" 3 → "abc"
# 요청 번호는 처음 것 그대로라, 계획 줄에 붙는 "요청: …" 글은 처음 말로 시작한다.
scv_tc_req_join() {
  local cur="${1:-}" add="${2:-}" max="${3:-4000}" out
  if [[ -z "$cur" ]]; then out="$add"
  elif [[ -z "$add" ]]; then out="$cur"
  else out="$cur"$'\n'"(도중에 온 말) $add"; fi
  printf '%s' "${out:0:max}"
}

# @pure
# 역할: 세션 열기의 종류가 앞 턴을 끝난 것으로 만드는지 가린다 — 새로 열기 · 다시 열기만 그렇다
# 종류: 판정
# 예: "startup" → "1"
# 예: "resume" → "1"
# 예: "compact" → "0"
# 예: "clear" → "0"
# 예: "" → "0"
# 압축(compact)은 턴 도중에 일어난다 — 끝난 것으로 보면 그 턴의 기록이 다시 0 이 된다.
# 비우기(clear)는 새 세션 번호를 받아 턴 폴더가 달라지므로 표시할 것이 없다.
scv_tc_session_closes() {
  case "${1:-}" in startup|resume) printf '1' ;; *) printf '0' ;; esac
}

# @pure
# 역할: 턴 끝 판정 — 바뀐 파일 · 영수증 · 새 구조 줄 · 요청 번호 줄 · 예외 · 진행 중 계획 수 · 막힌 횟수 · 단계 보고 필요/횟수 · 되돌아갈 계획으로 통과 여부를 정한다
# 종류: 판정/gate
# 예: 0 0 0 0 no 1 0 no 0 "" → "pass"
# 예: 2 1 1 1 no 1 0 no 0 "" → "pass"
# 예: 2 0 1 1 no 1 0 no 0 "" → "block in-plan"
# 예: 2 1 0 0 no 0 0 no 0 "" → "block no-plan"
# 예: 2 1 0 0 yes 0 0 no 0 "" → "pass"
# 예: 2 0 0 0 no 1 2 no 0 "" → "pass-unrecorded"
# 예: 2 1 1 1 no 1 0 yes 0 "" → "block step"
# 예: 2 1 1 1 no 1 0 yes 1 "" → "pass"
# 예: 2 1 1 1 no 1 0 no 0 "b" → "block return"
# 차례: 계획 기록 → 단계 보고 → 되돌아가기. 막힘이 2번 쌓이면 통과시키고 '계획 기록 없음'을 남긴다 — 호스트가 끝없는 막힘을 끊기 전에.
scv_tc_judge() {
  local changed="${1:-0}" receipts="${2:-0}" structs="${3:-0}" reqs="${4:-0}" exempt="${5:-no}" plans="${6:-0}" blocks="${7:-0}"
  local need_step="${8:-no}" steps="${9:-0}" orphan="${10:-}"
  (( changed > 0 )) || { printf 'pass'; return 0; }
  local recorded=0
  if (( receipts > 0 )) && { [[ "$exempt" == yes ]] || (( structs > 0 && reqs > 0 )); }; then recorded=1; fi
  if (( recorded )) && { [[ "$need_step" != yes ]] || (( steps > 0 )); } && [[ -z "$orphan" ]]; then printf 'pass'; return 0; fi
  (( blocks >= 2 )) && { printf 'pass-unrecorded'; return 0; }
  if (( ! recorded )); then
    if (( plans > 0 )); then printf 'block in-plan'; else printf 'block no-plan'; fi
  elif [[ "$need_step" == yes ]] && (( steps == 0 )); then printf 'block step'
  else printf 'block return'; fi
}

# @pure
# 역할: 막을 때 모델에게 줄 말을 만든다 — 무엇이 빠졌는지와 할 일 한 줄(명령 꼴 그대로)
# 종류: 조립
# 예: "in-plan" "a" 3 "/p/plan-link.sh" → $'[SCV 계획 기록] 이번 턴에 파일 3개가 바뀌었는데 계획 기록이 없다 — 계획 안 일이면: bash /p/plan-link.sh progress a --step 번호 --state doing --note "한 일" (단계가 끝났을 때만 --state done)\n계획 밖 일이면: bash /p/plan-link.sh append a --after 번호 --step "단계" --why "이유"'
# 예: "no-plan" "" 1 "/p/plan-link.sh" → $'[SCV 계획 기록] 이번 턴에 파일 1개가 바뀌었는데 진행 중 계획이 없다 — 작은 일(파일 몇 개 · 몇십 줄)이면 한 줄 기록: bash /p/plan-link.sh exempt --kind small --why "한 일". 그보다 크면 계획을 만들어라(promote). 릴리스 · 동기화: bash /p/plan-link.sh exempt --kind release --why "이유"'
# 예: "small" "파일 5개 · 12줄, 한도 파일 3개 · 40줄" 5 "/p/plan-link.sh" → $'[SCV 작은 일] 작은 일로 적었는데 한도를 넘었다(바뀐 것: 파일 5개 · 12줄, 한도 파일 3개 · 40줄) — 작은 일이 아니다. 계획을 만들어라(promote), 진행 중 계획의 일이면: bash /p/plan-link.sh progress 계획이름 --step 번호 --state doing --note "한 일"'
# 예: "step" "tool_x" 2 "/p/plan-link.sh" → "[SCV 단계 보고] 대시보드가 켜져 있다 — 이번 턴에 한 단계를 tool_x 로 알려라(시작 · 끝 · 막힘)."
# 예: "return" "b" 2 "/p/plan-link.sh" → "[SCV 되돌아가기] 계획 b 가 끝났는데 그것 때문에 보류한 계획이 아직 보류다 — bash /p/plan-link.sh resume b"
# 예: "detour" "b a" 1 "/p/plan-link.sh" → "[SCV 나온 계획] 이번 턴에 만든 계획 b 가 열린 계획 a 를 적었는데 멈춤 기록이 없다 — a 를 하다가 나온 일이면: bash /p/plan-link.sh pause a --by b --resume-at 돌아갈단계번호 --why \"한 줄\" (창이 \"끝나면 돌아감\"을 그린다). 따로인 일이면 그렇다고 한 줄 적고 턴을 끝내라."
scv_tc_block_msg() {
  local kind="${1:-}" slug="${2:-}" n="${3:-0}" pl="${4:-plan-link.sh}"
  case "$kind" in
    in-plan) printf '[SCV 계획 기록] 이번 턴에 파일 %s개가 바뀌었는데 계획 기록이 없다 — 계획 안 일이면: bash %s progress %s --step 번호 --state doing --note "한 일" (단계가 끝났을 때만 --state done)\n계획 밖 일이면: bash %s append %s --after 번호 --step "단계" --why "이유"' "$n" "$pl" "$slug" "$pl" "$slug" ;;
    step) printf '[SCV 단계 보고] 대시보드가 켜져 있다 — 이번 턴에 한 단계를 %s 로 알려라(시작 · 끝 · 막힘).' "$slug" ;;
    detour) printf '[SCV 나온 계획] 이번 턴에 만든 계획 %s 가 열린 계획 %s 를 적었는데 멈춤 기록이 없다 — %s 를 하다가 나온 일이면: bash %s pause %s --by %s --resume-at 돌아갈단계번호 --why "한 줄" (창이 "끝나면 돌아감"을 그린다). 따로인 일이면 그렇다고 한 줄 적고 턴을 끝내라.' "${slug%% *}" "${slug#* }" "${slug#* }" "$pl" "${slug#* }" "${slug%% *}" ;;
    return) printf '[SCV 되돌아가기] 계획 %s 가 끝났는데 그것 때문에 보류한 계획이 아직 보류다 — bash %s resume %s' "$slug" "$pl" "$slug" ;;
    small) printf '[SCV 작은 일] 작은 일로 적었는데 한도를 넘었다(바뀐 것: %s) — 작은 일이 아니다. 계획을 만들어라(promote), 진행 중 계획의 일이면: bash %s progress 계획이름 --step 번호 --state doing --note "한 일"' "$slug" "$pl" ;;
    *) printf '[SCV 계획 기록] 이번 턴에 파일 %s개가 바뀌었는데 진행 중 계획이 없다 — 작은 일(파일 몇 개 · 몇십 줄)이면 한 줄 기록: bash %s exempt --kind small --why "한 일". 그보다 크면 계획을 만들어라(promote). 릴리스 · 동기화: bash %s exempt --kind release --why "이유"' "$n" "$pl" "$pl" ;;
  esac
}

# 계획 글이 길면(긴 턴에 보관한 계획이 여럿) 줄마다 긴 글을 고쳐 쓰는 방식이 길이의 제곱으로 느렸다 — 한 번 훑기로.
_SCV_TC_AWK_PLANL='index($0, "- **") == 1 || index($0, "  - ") == 1 { print }'
_SCV_TC_AWK_NEWL='part == 0 && $0 == "\036" { part = 1; next }
    part == 0 { if ($0 != "") c[$0]++; next }
    $0 != "" { if (c[$0] > 0) c[$0]--; else print }'

# @deterministic
# 역할: 계획 글 여러 개의 이력 · 단계 줄을 모아 정렬한 묶음으로 만든다 — 시작 · 끝 묶음의 차이가 '새로 생긴 줄'
# 종류: 변환
# 예: $'# a\n- **2026-11-09 진행** — 1단계: x\n본문\n  - 요청: y (요청 ab)' → $'  - 요청: y (요청 ab)\n- **2026-11-09 진행** — 1단계: x'
# 예: "본문만" → ""
scv_tc_plan_lines() {
  [[ -n "${1:-}" ]] || return 0
  if (( ${#1} < _SCV_TC_SMALL )); then
    local l out=""
    while IFS= read -r l; do case "$l" in "- **"*|"  - "*) out+="$l"$'\n' ;; esac; done <<< "$1"
    [[ -z "$out" ]] || printf '%s' "${out%$'\n'}" | LC_ALL=C sort
    return 0
  fi
  printf '%s\n' "$1" | LC_ALL=C awk "$_SCV_TC_AWK_PLANL" | LC_ALL=C sort   # 끝 줄바꿈까지 옛 출력과 같게
}

# @deterministic
# 역할: 정렬된 두 묶음에서 뒤 묶음에만 있는 줄을 낸다 — 같은 줄이 늘어난 것도 센다
# 종류: 비교
# 예: $'a\nb' $'a\nb\nc' → "c"
# 예: $'a' $'a\na' → "a"
# 예: $'a\nb' $'a' → ""
scv_tc_new_lines() {
  [[ -n "${2:-}" ]] || return 0
  if (( ${#1} + ${#2} < _SCV_TC_SMALL )); then
    local rest=$'\n'"${1:-}"$'\n' l out=""
    while IFS= read -r l; do
      [[ -n "$l" ]] || continue
      if [[ "$rest" == *$'\n'"$l"$'\n'* ]]; then rest="${rest/$'\n'"$l"$'\n'/$'\n'}"; else out+="$l"$'\n'; fi
    done <<< "$2"
    printf '%s' "${out%$'\n'}"; return 0
  fi
  printf '%s\n\036\n%s\n' "${1:-}" "$2" | LC_ALL=C awk "$_SCV_TC_AWK_NEWL" | awk "$_SCV_TC_AWK_JOIN"
}

# @pure
# 역할: 쓰기 도구 앞 판정 — 대시보드가 켜졌고 진행 중 계획이 있는데 이번 턴에 단계 신호가 아직 없으면, scv 밖 파일을 쓰는 첫 호출을 한 번 막는다
# 종류: 판정/gate
# 예: yes 1 0 0 "src/a.ts" → "deny"
# 예: yes 1 1 0 "src/a.ts" → "allow"
# 예: yes 1 0 1 "src/a.ts" → "allow"
# 예: no 1 0 0 "src/a.ts" → "allow"
# 예: yes 0 0 0 "src/a.ts" → "allow"
# 예: yes 1 0 0 "scv/promote/x/PLAN.md" → "allow"
# 예: yes 1 0 0 "/tmp/x" → "allow"
# 예: yes 1 0 0 "" → "allow"
# <단계 보고 필요 yes|no> <진행 중 계획 수> <이번 턴 단계 신호 수> <이번 턴에 이미 막음 0|1> <프로젝트 기준 경로> → deny | allow.
# 턴 끝까지 신호를 미루면 그동안 SCV 창이 앞 계획을 "지금 하는 계획"으로 보인다(2026-12-04, 17분) — 일을 시작할 때 막는다.
# 한 턴에 한 번만 막는다: 계획 밖의 작은 일이나 신호를 보낼 수 없는 경우에 끝없이 막지 않게.
scv_tc_write_gate() {
  local need="${1:-no}" plans="${2:-0}" steps="${3:-0}" denied="${4:-0}" rel="${5:-}"
  case "$plans$steps" in *[!0-9]*) printf 'allow'; return 0 ;; esac
  if [[ "$need" == yes && "$denied" != 1 && -n "$rel" && "$rel" != /* && "$rel" != scv/* ]] && (( plans > 0 && steps == 0 )); then
    printf 'deny'
  else
    printf 'allow'
  fi
}

# @pure
# 역할: 이번 턴에 새로 만든 계획이 본문에 다른 열린 계획의 이름을 적었고 멈춤 기록이 없으면, 그 열린 계획의 이름을 낸다
# 종류: 판정
# 예: "b-new" $'---\ntitle: B\n---\n결제 계획(a-pay) 도중 나왔다' $'a-pay\nb-new' → "a-pay"
# 예: "b-new" $'---\nreturn_to: a-pay\n---\n결제 계획(a-pay) 도중 나왔다' "a-pay" → ""
# 예: "b-new" $'---\nsplit_with: a-pay\n---\na-pay' "a-pay" → ""
# 예: "b-new" $'---\ncame_from: a-pay\n---\na-pay 를 하다가 나왔다' "a-pay" → ""
# 예: "b-new" "본문만" "a-pay" → ""
# 예: "b-new" "b-new 자신" "b-new" → ""
# 예: "b-new" "a-pay" "" → ""
# <새 계획 이름> <새 계획 글> <열린 계획 이름들(줄마다 하나)> → 적힌 열린 계획 이름 하나, 없으면 빈 글.
# 다른 계획을 하다가 나온 일은 멈춤 기록(return_to · paused_by)이 있어야 SCV 창이 그 관계를 그린다 — 본문의 글만으로는 그리지 못한다.
scv_tc_detour_named() {
  local self="${1:-}" text="${2:-}" open="${3:-}" line s
  while IFS= read -r line; do
    case "$line" in
      return_to:*|came_from:*|split_with:*|joined_with:*) [[ "${line#*:}" == *[![:space:]]* ]] && return 0 ;;
    esac
  done <<< "$text"
  while IFS= read -r s; do
    [[ -n "$s" && "$s" != "$self" && "$text" == *"$s"* ]] && { printf '%s' "$s"; return 0; }
  done <<< "$open"
  return 0
}

# @pure
# 역할: 경로를 프로젝트 기준 경로로 바꾼다 — 프로젝트 밖 · scv 안 · node_modules 면 빈 글
# 종류: 다듬기
# 예: "./src/a.ts" "/p" → "src/a.ts"
# 예: "/p/src/a.ts" "/p" → "src/a.ts"
# 예: "/tmp/a.ts" "/p" → ""
# 예: "../o/a.ts" "/p" → ""
# 예: "scv/x.json" "/p" → ""
# 예: "web/node_modules/m/i.js" "/p" → ""
# <경로> <프로젝트 경로> → 프로젝트 기준 경로 | 빈 글
scv_tc_project_rel() {
  local p="${1#./}" proj="${2:-}"
  [[ -n "$proj" && "$p" == "$proj"/* ]] && p="${p#"$proj"/}"
  case "$p" in /*|../*|~*|scv/*|node_modules/*|*/node_modules/*) return 0 ;; esac
  printf '%s' "$p"
}

# @pure
# 역할: 셸 명령을 따옴표 밖의 ; & | 줄바꿈에서 토막 낸다 — 한 줄에 한 토막. 따옴표 안의 줄바꿈은 빈칸으로 바꾼다
# 종류: 다듬기
# 예: "cat a.ts; sed -i '' 's/a|b/c;d/' b.ts" → $'cat a.ts\n sed -i \'\' \'s/a|b/c;d/\' b.ts'
# 예: 'a && b' → $'a \n\n b'
# 예: $'echo "x\ny" | wc' → $'echo "x y" \n wc'
# 예: 'echo a\;b' → 'echo a\;b'
# 예: "" → ""
# <셸 명령 글> → 토막들(한 줄에 하나).
# sed 식 안의 | ; & 에서 자르면 그 뒤의 파일이 다른 토막이 된다 — 측정(2026-12-06)에서 그렇게 자른 판정이 진짜 편집 106개를 놓쳤다.
# 글을 한 글자씩이 아니라 덩어리(보통 글 · 따옴표 글 · 가르는 글자)로 읽는다. 앞의 16384자까지만 토막 내고, 그 뒤의 글은 자르지 않고
# 한 토막으로 낸다 — 아주 긴 명령의 뒤쪽에 있는 편집을 놓치지 않으려는 것이다.
# 긴 글을 다시 만들지 않는다: 자리 번호로 256바이트 창만 떼어 보고, 덩어리는 모으지 않고 바로 낸다 — 남은 글을 덩어리마다 다시 만들던
# 첫 판은 2만 자 명령에 옛 bash 로 3.4초가 걸렸다(2026-12-06 측정). 바이트로 읽는다: 가르는 글자는 모두 한 바이트라 한글이 깨지지 않는다.
scv_tc_shell_segments() {
  local s="${1:0:16384}" tail="${1:16384}" w m q body part closed pass n off=0 nl=$'\n' bs='\'
  local special="[';&|\"${bs}${bs}${nl}]*" to_sq="'*" to_dq="[\"${bs}${bs}]*"
  local LC_ALL=C
  n=${#s}
  while (( off < n )); do
    w="${s:off:256}"
    m="${w%%$special}"
    if [[ -n "$m" ]]; then printf '%s' "$m"; off=$((off + ${#m})); continue; fi
    q="${w:0:1}"
    case "$q" in
      "'")
        body="${w:1}"; part="${body%%$to_sq}"
        if (( ${#part} == ${#body} )); then body="${s:off+1}"; part="${body%%$to_sq}"; fi
        if (( ${#part} < ${#body} )); then m="'${part}'"; else m="${s:off}"; fi
        printf '%s' "${m//$nl/ }" ;;
      '"')
        for pass in 1 2; do
          if (( pass == 1 )); then body="${w:1}"; else body="${s:off+1}"; fi
          m='"'; closed=0
          while :; do
            part="${body%%$to_dq}"; m+="$part"; body="${body:${#part}}"
            case "${body:0:1}" in
              '"') m+='"'; closed=1; break ;;
              "$bs") m+="${body:0:2}"; body="${body:2}" ;;
              *) break ;;
            esac
          done
          (( closed )) && break
        done
        printf '%s' "${m//$nl/ }" ;;
      "$bs") m="${w:0:2}"; printf '%s' "$m" ;;
      *) m="$q"; printf '%s' "$nl" ;;
    esac
    off=$((off + ${#m}))
  done
  [[ -z "$tail" ]] || printf '%s%s' "$nl" "${tail//$nl/ }"
}

# @pure
# 역할: 경로 앞의 변수를 같은 명령 글의 대입 값으로 바꾼다 — 대입이 없거나 값이 명령 치환이면 그대로 낸다
# 종류: 변환
# 예: '$F' "F=src/a.ts; sed -i '' 's/a/b/' \"\$F\"" → "src/a.ts"
# 예: '$D/out.json' 'D=/tmp/w; echo 1 > "$D/out.json"' → "/tmp/w/out.json"
# 예: '${D}/out.json' 'D="src"; echo 1 > "${D}/out.json"' → "src/out.json"
# 예: '$D/out.json' 'D="$(mktemp -d)"; echo 1 > "$D/out.json"' → '$D/out.json'
# 예: '$U/out.json' 'echo 1 > "$U/out.json"' → '$U/out.json'
# 예: 'src/a.ts' 'cat src/a.ts' → "src/a.ts"
# <경로> <셸 명령 글> → 경로.
# 같은 명령 안의 글자 그대로의 대입(이름=값)만 본다. 세 번까지 이어서 푼다(A=…; B=$A/x).
scv_tc_shell_resolve() {
  local p="${1:-}" cmd="${2:-}" name val tail re i
  local re_var='^\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?(.*)$'
  for i in 1 2 3; do
    [[ "$p" =~ $re_var ]] || break
    name="${BASH_REMATCH[1]}"; tail="${BASH_REMATCH[2]}"
    re="(^|[;&[:space:](])${name}=([^[:space:];&)]+)"
    [[ "$cmd" =~ $re ]] || break
    val="${BASH_REMATCH[2]}"; val="${val#[\"\']}"; val="${val%[\"\']}"
    case "$val" in *'$('*|*'`'*) break ;; esac
    p="${val}${tail}"
  done
  printf '%s' "$p"
}

# @pure
# 역할: 반복문(for 이름 in 목록)의 목록을 한 줄에 하나씩 낸다 — 그런 반복문이 없으면 빈 글
# 종류: 고르기
# 예: f "for f in src/a.ts src/b.ts; do sed -i '' 's/a/b/' \"\$f\"; done" → $'src/a.ts\nsrc/b.ts'
# 예: f 'for f in "a b.txt"; do cat "$f"; done' → $'a\nb.txt'
# 예: f 'for g in x y; do echo $g; done' → ""
# 예: f 'cat a.ts' → ""
# <변수 이름> <셸 명령 글> → 낱말들(한 줄에 하나).
# 낱말은 빈칸에서만 가른다. 별표 같은 글자는 펼치지 않는다 — 파일 시스템을 보지 않는다.
scv_tc_shell_for_list() {
  local name="${1:-}" cmd="${2:-}" re list w out="" nl=$'\n' tab=$'\t'
  [[ -n "$name" ]] || return 0
  re="for[[:space:]]+${name}[[:space:]]+in[[:space:]]+([^;]+)"
  [[ "$cmd" =~ $re ]] || return 0
  list="${BASH_REMATCH[1]//$nl/ }"; list="${list//$tab/ }"
  while [[ -n "$list" ]]; do
    w="${list%% *}"
    if [[ "$list" == *" "* ]]; then list="${list#* }"; else list=""; fi
    w="${w#[\"\']}"; w="${w%[\"\']}"
    [[ -n "$w" ]] && out+="${w}${nl}"
  done
  printf '%s' "${out%"$nl"}"
}

# @pure
# 역할: 쓰는 자리의 후보 하나가 프로젝트의 코드 파일이면 그 경로를 낸다 — 앞의 변수는 대입과 반복문 목록으로 풀고, 못 풀면 빈 글
# 종류: 판정/turn
# 예: 'src/a.ts' 'echo 1 > src/a.ts' "/p" → "src/a.ts"
# 예: '$F' "F=src/a.ts; sed -i '' 's/a/b/' \"\$F\"" "/p" → "src/a.ts"
# 예: '$f' "for f in notes.txt src/b.ts; do sed -i '' 's/a/b/' \"\$f\"; done" "/p" → "src/b.ts"
# 예: '$D/out.json' 'D=/tmp/w; echo 1 > "$D/out.json"' "/p" → ""
# 예: '$U/out.json' 'echo 1 > "$U/out.json"' "/p" → ""
# 예: 'notes.txt' 'echo 1 > notes.txt' "/p" → ""
# 예: 'scv/x.json' 'echo 1 > scv/x.json' "/p" → ""
# <후보 경로> <셸 명령 글> <프로젝트 경로> → 프로젝트 기준 경로 | 빈 글
scv_tc_shell_code_target() {
  local cand="${1:-}" cmd="${2:-}" proj="${3:-}" r got w list nl=$'\n'
  local ext='\.(tsx|ts|jsx|js|mjs|cjs|rs|py|go|java|kt|swift|scss|css|html|vue|svelte|sh|json|yaml|yml|toml|cpp|c|h|rb)$'
  local re_lone='^\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?$'
  r="$(scv_tc_shell_resolve "$cand" "$cmd")"
  if [[ "$r" == \$* ]]; then
    [[ "$r" =~ $re_lone ]] || return 0
    list="$(scv_tc_shell_for_list "${BASH_REMATCH[1]}" "$cmd")"
    while [[ -n "$list" ]]; do
      w="${list%%"$nl"*}"
      if [[ "$list" == *"$nl"* ]]; then list="${list#*"$nl"}"; else list=""; fi
      [[ "$w" =~ $ext ]] || continue
      got="$(scv_tc_project_rel "$w" "$proj")"; if [[ -n "$got" ]]; then printf '%s' "$got"; return 0; fi
    done
    return 0
  fi
  [[ "$r" =~ $ext ]] || return 0
  scv_tc_project_rel "$r" "$proj"
}

# @pure
# 역할: 셸 명령이 고치려는 프로젝트의 코드 파일 하나를 낸다 — 그런 파일이 없으면 빈 글. 코드 파일은 쓰기 도구로 고친다
# 종류: 판정/turn
# 예: "sed -i '' 's/a/b/' src/a.ts" "/p" → "src/a.ts"
# 예: "echo 1 > src/out.json" "/p" → "src/out.json"
# 예: "sed -i '' 's/a/b/' /p/src/a.ts" "/p" → "src/a.ts"
# 예: "sed -i '' 's/a|b/c;d/' src/a.ts" "/p" → "src/a.ts"
# 예: "cat src/a.ts" "/p" → ""
# 예: "echo x > /tmp/a.ts" "/p" → ""
# 예: "sed -i '' 's/a/b/' scv/x/PLAN.md" "/p" → ""
# 예: "sed -n '1,5p' src/a.ts" "/p" → ""
# 예: "cat src/a.ts; sed -i '' 's/a/b/' notes.txt" "/p" → ""
# 예: 'P=/tmp/w; echo 1 > "$P/out.json"' "/p" → ""
# 예: 'bash tools/teeth/build.sh | bash tools/teeth/up.sh' "/p" → ""
# 예: "echo 1 > a.json; sed -i '' 's/a/b/' src/b.ts; echo 2 > a.json" "/p" all → $'a.json\nsrc/b.ts'
# <셸 명령 글> <프로젝트 경로> [all] → 프로젝트 기준 경로 | 빈 글. 셋째 값을 주면 쓰는 코드 파일을 모두 낸다(한 줄에 하나, 겹침 없이).
# 폴더를 옮긴 뒤 쓰는 파일을 지나가게 할 때는 모두를 본다 — 첫 파일만 보면 같은 명령의 다른 파일(프로젝트의 코드)을 놓친다.
# 셸로 고친 줄은 앱 화면에 보이지 않고, 도구 앞 검사는 무엇을 고칠지 미리 알지 못한다(2026-12-05 실제 세션: 셸 36번 · 쓰기 도구 3번).
# 쓰는 자리만 본다: 내보내기(> · >>)와 tee(낱말일 때)의 대상, sed -i · perl -i 가 있는 단순 명령 한 토막 안의 파일,
# 파일을 쓰는 파이썬 · node 줄(.write( · write_text( · writeFile)이 있는 명령에서 따옴표째 적힌 코드 파일 이름.
# 명령 글의 다른 곳에 보이는 파일 이름(읽기만 · 실행만 · 글 속)으로는 막지 않는다 — 실제 셸 명령 6973개의 측정(2026-12-06)에서
# 글 전체를 보던 판정은 잘못 막음 215개, 쓰는 자리만 보는 판정은 21개였고 진짜 편집 1118개는 둘 다 모두 잡았다.
# 막지 않는 것: 프로젝트 밖(절대 경로 · ../), scv 안, node_modules, 코드가 아닌 파일, 풀리지 않는 변수로 시작하는 경로.
# 글만 보고 가린다 — 드문 꼴은 놓칠 수 있다.
scv_tc_shell_write_target() {
  local cmd="${1:-}" proj="${2:-}" all="${3:-}" ext='\.(tsx|ts|jsx|js|mjs|cjs|rs|py|go|java|kt|swift|scss|css|html|vue|svelte|sh|json|yaml|yml|toml|cpp|c|h|rb)'
  local rest cand whole got seg out="" nl=$'\n' gt=$'\x3e' lt=$'\x3c'
  local re_redir="(${gt}${gt}?|(^|[[:space:]|;&(])tee[[:space:]]+(-a[[:space:]]+)?)[[:space:]]*['\"]?([^[:space:]'\";&|${lt}${gt}()]+)(['\"]|[[:space:];&|)]|$)"
  local re_inplace="(^|[[:space:](])(sed|perl)[[:space:]]+-[a-zA-Z]*i[a-zA-Z]*([[:space:]]|$)"
  local re_tok="(\\\$\{?[A-Za-z_][A-Za-z0-9_]*\}?[A-Za-z0-9_./@+-]*|[A-Za-z0-9_./@+-]+${ext})(['\"]|[[:space:]),]|$)"
  local re_lit="['\"]([A-Za-z0-9_./@+-]+${ext})['\"]"
  rest="$cmd"
  while [[ "$rest" =~ $re_redir ]]; do
    cand="${BASH_REMATCH[4]}"; whole="${BASH_REMATCH[0]}"
    got="$(scv_tc_shell_code_target "$cand" "$cmd" "$proj")"
    if [[ -n "$got" ]]; then
      if [[ -z "$all" ]]; then printf '%s' "$got"; return 0; fi
      [[ "${nl}${out}" == *"${nl}${got}${nl}"* ]] || out+="${got}${nl}"
    fi
    rest="${rest#*"$whole"}"
  done
  if [[ "$cmd" =~ $re_inplace ]]; then
    while IFS= read -r seg || [[ -n "$seg" ]]; do
      [[ "$seg" =~ $re_inplace ]] || continue
      rest="$seg"
      while [[ "$rest" =~ $re_tok ]]; do
        cand="${BASH_REMATCH[1]}"
        got="$(scv_tc_shell_code_target "$cand" "$cmd" "$proj")"
        if [[ -n "$got" ]]; then
          if [[ -z "$all" ]]; then printf '%s' "$got"; return 0; fi
          [[ "${nl}${out}" == *"${nl}${got}${nl}"* ]] || out+="${got}${nl}"
        fi
        rest="${rest#*"$cand"}"
      done
    done <<< "$(scv_tc_shell_segments "$cmd")"
  fi
  case "$cmd" in *'.write('*|*'write_text('*|*'writeFileSync('*|*'writeFile('*|*'write_bytes('*) ;; *) printf '%s' "${out%"$nl"}"; return 0 ;; esac
  rest="$cmd"
  while [[ "$rest" =~ $re_lit ]]; do
    cand="${BASH_REMATCH[1]}"; whole="${BASH_REMATCH[0]}"
    got="$(scv_tc_project_rel "$cand" "$proj")"
    if [[ -n "$got" ]]; then
      if [[ -z "$all" ]]; then printf '%s' "$got"; return 0; fi
      [[ "${nl}${out}" == *"${nl}${got}${nl}"* ]] || out+="${got}${nl}"
    fi
    rest="${rest#*"$whole"}"
  done
  printf '%s' "${out%"$nl"}"
  return 0
}

# @pure
# 역할: 글 안에서 파일 이름이 어떤 꼴로 적혔는지 가린다 — 그대로 적혔으면 bare, 따옴표 바로 안이면 quoted, 대입 값이면 assign, 프로젝트의 절대 경로나 변수 뒤면 unsure, 그런 곳이 없으면 빈 글. 여러 곳이면 unsure · assign · quoted · bare 순으로 앞의 것을 낸다
# 종류: 판정/turn
# 예: 'echo 1 > out.json' 'out.json' '/p' → "bare"
# 예: 'echo 1 > ./out.json' 'out.json' '/p' → "bare"
# 예: "open('out.json','w')" 'out.json' '/p' → "quoted"
# 예: 'F=out.json; cat x' 'out.json' '/p' → "assign"
# 예: 'F="out.json"; echo 1 > out.json' 'out.json' '/p' → "assign"
# 예: 'echo 1 > /p/out.json' 'out.json' '/p' → "unsure"
# 예: 'echo 1 > "$D/out.json"' 'out.json' '/p' → "unsure"
# 예: 'cat /tmp/w/out.json' 'out.json' '/p' → ""
# 예: 'cat sub/out.json' 'out.json' '/p' → ""
# 예: 'cat out.jsonl' 'out.json' '/p' → ""
# <글> <파일(프로젝트 기준 경로)> <프로젝트 경로> → bare | quoted | assign | unsure | 빈 글.
# 다른 절대 경로(/tmp/w/out.json)나 더 긴 상대 경로(sub/out.json) 뒤에 적힌 것은 다른 파일이므로 세지 않는다.
scv_tc_shell_path_use() {
  local s="${1:-}" tgt="${2:-}" proj="${3:-}" pre tok d d2 out="" rank=0
  local dl=$' \t\n\'"\x3c\x3e();&|=,`'
  [[ -n "$tgt" ]] || return 0
  while [[ "$s" == *"$tgt"* ]]; do
    pre="${s%%"$tgt"*}"; s="${s#*"$tgt"}"
    case "${s:0:1}" in ''|' '|$'\t'|$'\n'|\'|\"|$'\x3c'|$'\x3e'|'('|')'|';'|'&'|'|'|','|'`') ;; *) continue ;; esac
    tok="${pre##*[$dl]}"; pre="${pre%"$tok"}"; tok="${tok#./}"
    case "$tok" in
      '')
        d="${pre:${#pre}-1:1}"; d2=""; (( ${#pre} >= 2 )) && d2="${pre:${#pre}-2:1}"
        [[ -n "$pre" ]] || d=""
        if [[ "$d" == '=' ]] || { [[ "$d" == \" || "$d" == \' || "$d" == '(' ]] && [[ "$d2" == '=' ]]; }; then
          (( rank < 3 )) && { rank=3; out=assign; }
        elif [[ "$d" == \" || "$d" == \' ]]; then
          (( rank < 2 )) && { rank=2; out=quoted; }
        else
          (( rank < 1 )) && { rank=1; out=bare; }
        fi ;;
      *'$'*|'~'*) printf unsure; return 0 ;;
      /*) if [[ -n "$proj" && "$tok" == "$proj"/* ]]; then printf unsure; return 0; fi ;;
    esac
  done
  printf '%s' "$out"
}

# @pure
# 역할: 스크립트 글(파이썬 · node 줄)이 파일 이름에 다른 폴더를 붙여 쓸 수 있는지 본다 — 폴더를 옮기거나(chdir) 경로를 잇거나(join) 바깥 값(환경 · 인자 · 변수)을 쓰거나 프로젝트 경로가 보이면 yes
# 종류: 판정/turn
# 예: "open('a.py','w').write('x')" "/p" → ""
# 예: "open(os.path.join(d,'a.py'),'w').write('x')" "/p" → "yes"
# 예: "os.chdir('/q'); open('a.py','w')" "/p" → "yes"
# 예: "open('/p/src/a.py','w')" "/p" → "yes"
# 예: 'open(f"$D/a.py","w")' "/p" → "yes"
# <스크립트 글> <프로젝트 경로> → yes | 빈 글
scv_tc_shell_script_risky() {
  local s="${1:-}" proj="${2:-}"
  case "$s" in *chdir*|*'join('*|*'resolve('*|*environ*|*argv*|*expanduser*|*__file__*|*__dirname*|*'cwd('*|*'$'*) printf yes; return 0 ;; esac
  if [[ -n "$proj" && "$s" == *"$proj"* ]]; then printf yes; fi
  return 0
}

# @pure
# 역할: 셸 명령이 폴더를 옮긴 뒤(cd) 쓰는 파일이면 쓰는 자리에서의 폴더를 낸다 — 옮기지 않았으면 ".", 알 수 없으면 빈 글
# 종류: 고르기/turn
# 예: 'cd /tmp/w && echo 1 > out.json' 'out.json' '/p' → "/tmp/w"
# 예: 'echo 1 > src/a.ts' 'src/a.ts' '/p' → "."
# 예: 'cd build && echo 1 > gen.json' 'gen.json' '/p' → "./build"
# 예: 'cd /tmp/w && cd sub && echo 1 > a.py' 'a.py' '/p' → "/tmp/w/sub"
# 예: 'cd /tmp/w && echo 1 > /p/src/a.ts' 'src/a.ts' '/p' → ""
# 예: 'cd "$D" && echo 1 > a.py' 'a.py' '/p' → ""
# 예: '(cd /tmp/w && echo 1 > a.py)' 'a.py' '/p' → ""
# 예: 'cd /tmp/w && echo 1 > a.py && cd /q && ls' 'a.py' '/p' → "/tmp/w"
# 예: 'cd /tmp/w && echo 1 > a.py && cd /q && cat a.py' 'a.py' '/p' → ""
# 예: 'F=a.py; cd /tmp/w; echo 1 > "$F"' 'a.py' '/p' → ""
# <셸 명령 글> <쓰는 파일(프로젝트 기준 경로)> <프로젝트 경로> → 폴더 경로 | "." | 빈 글.
# 실제 셸 명령 6973개의 측정(2026-12-07)에서 필요 없는 거절 가운데 30번이 "임시 폴더로 옮긴 뒤 그 안의 파일을 쓴" 명령이었다.
# 모름(빈 글)이면 부르는 쪽이 지금처럼 막는다 — 틀리면 막는 쪽으로 기운다:
#   - 따라가는 것은 명령의 맨 앞에 적힌 cd <글자 그대로의 경로> 뿐이다. 괄호 안 · then 뒤 · 따옴표 안의 cd, 변수 · ~ · - 로 옮긴 폴더, pushd · popd 는 모름.
#   - 파일 이름이 적힌 자리마다 폴더가 같아야 한다. 다르면 모름.
#   - 파일 이름을 변수에 담거나(대입 · for 목록 · 배열 · read · xargs) 그럴 수 있는 명령이면, 처음 적힌 자리 뒤에 폴더를 옮길 때 모름.
#   - 파일이 프로젝트의 절대 경로나 변수 뒤에 적혔으면 모름. 스크립트(파이썬 · node) 안에 적혔는데 그 글이 다른 폴더를 붙일 수 있으면 모름(scv_tc_shell_script_risky).
# 여기 문서(heredoc)의 몸통은 셸 글에서 빼고 본다 — 몸통의 파일 이름은 여기 문서가 시작된 자리에서 쓰는 것으로 본다.
scv_tc_shell_cwd_at() {
  local cmd="${1:-}" tgt="${2:-}" proj="${3:-}" nl=$'\n' tab=$'\t' mark=$'\x01' lt=$'\x3c'
  local line t flat="" word="" dash="" hq="" body="" inbody=0 hit=0 bcd=0 seg cwd=. found="" arg use wcall=0 strict=0 moved=0 ended=0
  local re_hd="(^|[^${lt}])${lt}${lt}(-?)[[:space:]]*(['\"\\\\]?)([A-Za-z_][A-Za-z0-9_]*)"
  local re_cdw="(^|[[:space:];\"'!{]|[^\$]\\(|^\\()cd([[:space:]]|\$)"
  local re_bcd='^[[:space:]]*cd([[:space:]]|$)'
  [[ -n "$cmd" && -n "$tgt" ]] || return 0
  case "$cmd" in *pushd*|*popd*) return 0 ;; esac
  case "$cmd" in *'.write('*|*'write_text('*|*'writeFileSync('*|*'writeFile('*|*'write_bytes('*) wcall=1 ;; esac
  while IFS= read -r line || [[ -n "$line" ]]; do
    ended=0
    if (( inbody )); then
      t="$line"; [[ -n "$dash" ]] && t="${t#"${t%%[!$tab]*}"}"
      if [[ "$t" == "$word" ]]; then inbody=0; ended=1
      else
        body+="${line}${nl}"
        if [[ "$line" == *"$tgt"* ]]; then
          use="$(scv_tc_shell_path_use "$line" "$tgt" "$proj")"
          [[ "$use" == unsure ]] && return 0
          [[ -n "$use" ]] && hit=1
        fi
        [[ "$line" =~ $re_bcd ]] && bcd=1
        continue
      fi
    fi
    if (( ended )); then
      # 몸통이 끝났다: 몸통에 파일 이름이 없으면 표시를 지우고, 있으면 몸통이 다른 폴더를 붙일 수 있는지 본다
      if (( hit )); then
        (( bcd )) && return 0
        [[ -n "$hq" ]] && body="${body//\$/}"
        [[ -z "$(scv_tc_shell_script_risky "$body" "$proj")" ]] || return 0
      else
        flat="${flat%"$mark"*}${flat##*"$mark"}"
      fi
      continue
    fi
    if [[ "$line" =~ $re_hd ]]; then
      dash="${BASH_REMATCH[2]}"; hq="${BASH_REMATCH[3]}"; word="${BASH_REMATCH[4]}"; inbody=1; hit=0; bcd=0; body=""
      line="${line%%"${lt}${lt}"*}${mark} ${lt}${lt}${line#*"${lt}${lt}"}"
    fi
    flat+="${line}${nl}"
  done <<< "$cmd"
  if (( inbody )); then
    if (( hit )); then
      (( bcd )) && return 0
      [[ -n "$hq" ]] && body="${body//\$/}"
      [[ -z "$(scv_tc_shell_script_risky "$body" "$proj")" ]] || return 0
    else
      flat="${flat%"$mark"*}${flat##*"$mark"}"
    fi
  fi
  (( ${#flat} <= 16384 )) || return 0
  case "$flat" in *"for "*" in "*|*'=('*|*"read "*|*xargs*|*"set -- "*) strict=1 ;; esac
  while IFS= read -r seg || [[ -n "$seg" ]]; do
    seg="${seg#"${seg%%[![:space:]]*}"}"
    if [[ "$seg" == '{'[[:space:]]* ]]; then seg="${seg#\{}"; seg="${seg#"${seg%%[![:space:]]*}"}"; fi
    [[ -n "$seg" ]] || continue
    if [[ "$seg" == cd || "$seg" == cd[[:space:]]* ]]; then
      [[ -z "$found" ]] || moved=1
      arg="${seg#cd}"; arg="${arg#"${arg%%[![:space:]]*}"}"; arg="${arg%"${arg##*[![:space:]]}"}"
      case "$arg" in
        \"*\") arg="${arg#\"}"; arg="${arg%\"}" ;;
        \'*\') arg="${arg#\'}"; arg="${arg%\'}" ;;
        *[[:space:]]*) return 0 ;;
      esac
      case "$arg" in ''|-*|'~'*|*'$'*|*'`'*|*\"*|*\'*|*'*'*|*'?'*|*'('*|*')'*|*'{'*|*'}'*) return 0 ;; esac
      [[ "$arg" == / ]] || arg="${arg%/}"
      if [[ "$arg" == /* ]]; then cwd="$arg"; else cwd="${cwd}/${arg}"; fi
      continue
    fi
    [[ "$seg" =~ $re_cdw ]] && return 0
    use=""
    [[ "$seg" == *"$tgt"* ]] && use="$(scv_tc_shell_path_use "$seg" "$tgt" "$proj")"
    [[ "$use" == unsure ]] && return 0
    [[ "$use" == assign ]] && strict=1
    if (( wcall )) && [[ "$use" == quoted || "$use" == assign ]]; then
      [[ -z "$(scv_tc_shell_script_risky "${seg//"$mark"/}" "$proj")" ]] || return 0
    fi
    if [[ -n "$use" || "$seg" == *"$mark"* ]]; then
      if [[ -z "$found" ]]; then found="$cwd"; elif [[ "$found" != "$cwd" ]]; then return 0; fi
    fi
  done <<< "$(scv_tc_shell_segments "$flat")"
  (( strict && moved )) && return 0
  printf '%s' "$found"
}

# @pure
# 역할: 폴더를 옮긴 뒤 쓰는 파일을 막지 않을지 정한다 — 파일이 놓일 폴더가 프로젝트 밖이고 깃 저장소 밖일 때만 pass
# 종류: 판정/turn
# 예: "/tmp/w" "/p" no → "pass"
# 예: "/tmp/w" "/p" yes → "keep"
# 예: "/p/build" "/p" no → "keep"
# 예: "/p" "/p" no → "keep"
# 예: "" "/p" no → "keep"
# 예: "tmp/w" "/p" no → "keep"
# <파일이 놓일 폴더의 실제 경로> <프로젝트의 실제 경로> <그 폴더가 깃 저장소 안인가 yes|no> → pass | keep.
# 임시 폴더 안에 만든 깃 작업 폴더와 다른 저장소의 코드는 실제 코드다 — 지금처럼 막는다.
scv_tc_shell_scratch_pass() {
  local d="${1:-}" proj="${2:-}" ingit="${3:-yes}"
  if [[ "$d" != /* || -z "$proj" || "$ingit" != no ]]; then printf keep; return 0; fi
  if [[ "$d" == "$proj" || "$d" == "$proj"/* ]]; then printf keep; return 0; fi
  printf pass
}

# @pure
# 역할: 셸 명령이 쓰는 자리(내보내기 · tee 의 대상) 가운데 계획 글(PLAN.md) 경로 하나를 낸다 — 없으면 빈 글
# 종류: 고르기/turn
# 예: "cat > scv/promote/p-a/PLAN.md <<'EOF'" → "scv/promote/p-a/PLAN.md"
# 예: 'D=scv/promote/p-a; mkdir -p "$D" && cat > "$D/PLAN.md" <<EOF' → "scv/promote/p-a/PLAN.md"
# 예: "printf x | tee -a /p/scv/promote/p-a/PLAN.md" → "/p/scv/promote/p-a/PLAN.md"
# 예: "cat scv/promote/p-a/PLAN.md" → ""
# 예: "echo 'scv/promote/p-a/PLAN.md 를 고쳤음' > notes.txt" → ""
# 예: "cat > scv/promote/p-a/TESTS.md <<EOF" → ""
# <셸 명령 글> → 경로(명령에 적힌 꼴, 앞의 변수는 같은 명령의 대입으로 풂) | 빈 글.
# 쓰는 자리만 본다(scv_tc_shell_write_target 과 같은 꼴). 어느 폴더의 계획 글인지는 부르는 쪽이 가린다(scv_flow_plan_path).
scv_tc_shell_plan_target() {
  local cmd="${1:-}" rest cand whole gt=$'\x3e' lt=$'\x3c'
  local re_redir="(${gt}${gt}?|(^|[[:space:]|;&(])tee[[:space:]]+(-a[[:space:]]+)?)[[:space:]]*['\"]?([^[:space:]'\";&|${lt}${gt}()]+)(['\"]|[[:space:];&|)]|$)"
  case "$cmd" in *PLAN.md*) ;; *) return 0 ;; esac
  rest="$cmd"
  while [[ "$rest" =~ $re_redir ]]; do
    cand="${BASH_REMATCH[4]}"; whole="${BASH_REMATCH[0]}"
    cand="$(scv_tc_shell_resolve "$cand" "$cmd")"
    case "$cand" in PLAN.md|*/PLAN.md) printf '%s' "$cand"; return 0 ;; esac
    rest="${rest#*"$whole"}"
  done
  return 0
}
