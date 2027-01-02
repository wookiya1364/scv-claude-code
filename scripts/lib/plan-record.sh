#!/usr/bin/env bash
# lib/plan-record.sh — 에이전트가 코드를 고친 일에 계획 기록이 있고 다른 에이전트가 맞다고 확인했는지 가르는 순수부.
# 효과(끝 훅 입력 · 장부 · 계획 글 · 바뀐 파일 읽기, 장부 · 계획 줄 쓰기)는 scripts/lead.sh 의 stop-check.
# 계획 20261222-wookiya1364-plan-code-match.
#
#   scv_pr_files   기록 글 · 에이전트    → 그 에이전트의 기록 줄이 가리킨 파일들(한 줄에 하나)
#   scv_pr_diff    바뀐 파일들 · 가리킨 파일들 → "빠짐: …" · "남음: …" 두 줄(없으면 빈 칸)
#   scv_pr_verdict 바뀐 수 · 빠진 수 · 남은 수 · 확인 · 되돌린 횟수 · 한도 → pass | back-record | back-verify | verify | unmatched
#   scv_pr_read    확인 에이전트의 마지막 글 · 번호 → 맞음 | 다름 | 빈 글
#   scv_pr_receipt 날짜 · 에이전트 · 받은 말 → 접수 줄 글
#   scv_pr_verify_text 번호 · 빠짐 · 남음 · 기록 파일 → 확인 에이전트에게 줄 글
#
# 기록 줄의 모양(계획의 변경 이력 안): 줄머리 "- **날짜 갈래** — 글" 다음 줄들에 "  - 에이전트: 이름" · "  - 파일: 경로, 경로".

# @deterministic
# 역할: 계획 글의 변경 이력에서 그 에이전트의 기록 줄이 "파일:" 로 가리킨 경로를 모은다 — 같은 경로는 한 번만, 먼저 나온 차례대로
# 종류: 조립/plan-record
# 예: $'- **2026-12-22 진행** — 한 일\n  - 에이전트: A1\n  - 파일: a.js, b.css\n- **2026-12-22 진행** — 남의 일\n  - 에이전트: B2\n  - 파일: z.js' A1 → $'a.js\nb.css'
# 예: $'- **2026-12-22 진행** — 한 일\n  - 에이전트: A1\n  - 파일: a.js\n- **2026-12-22 진행** — 또\n  - 에이전트: A1\n  - 파일: a.js, c.js' A1 → $'a.js\nc.js'
# 예: $'- **2026-12-22 진행** — 한 일\n  - 파일: a.js' A1 → ""
# 예: $'- **2026-12-22 진행** — 옛 일\n  - 에이전트: A1\n  - 기록 시각: 100\n  - 파일: a.js\n- **2026-12-22 진행** — 새 일\n  - 에이전트: A1\n  - 기록 시각: 300\n  - 파일: b.js' A1 200 → "b.js"
# 예: $'- **2026-12-22 진행** — 옛 일\n  - 에이전트: A1\n  - 기록 시각: 100\n  - 파일: a.js\n- **2026-12-22 진행** — 새 일\n  - 에이전트: A1\n  - 기록 시각: 300\n  - 파일: b.js' A1 200 before → "a.js"
# 예: "" A1 → ""
# 예: "x" "" → ""
# 예: $'- **2026-12-22 안 맞음** — 되돌림 2번에도 안 맞음\n  - 에이전트: A1\n  - 파일: a.js' A1 → ""
# 넷째 값이 before 면 그 시각보다 앞에 적은 줄만 본다. 스크립트가 적은 "안 맞음" 줄은 에이전트의 기록이 아니다.
scv_pr_files() {
  local text="${1:-}" agent="${2:-}" since="${3:-0}" side="${4:-after}"
  [[ -n "$text" && -n "$agent" ]] || return 0
  [[ "$since" =~ ^[0-9]+$ ]] || since=0
  printf '%s\n' "$text" | LC_ALL=C awk -v agent="$agent" -v since="$since" -v side="$side" '
    function flush(   i, n, p, parts) {
      d = (ts + 0) - (since + 0)
      if (mine && !told && ((side == "before") ? (substr(d, 1, 1) == "-") : (since + 0 == 0 || substr(d, 1, 1) != "-"))) { n = split(files, parts, ","); for (i = 1; i != n + 1; i++) { p = parts[i]; gsub(/^[ \t]+|[ \t]+$/, "", p); if (p != "" && !(p in seen)) { seen[p] = 1; order[++cnt] = p } } }
      mine = 0; files = ""; ts = 0
    }
    /^- \*\*/ { flush(); told = ($0 ~ /^- \*\*[^*]* 안 맞음\*\*/); next }
    /^  - 기록 시각: / { ts = substr($0, length("  - 기록 시각: ") + 1) + 0; next }
    /^  - 에이전트: / { v = substr($0, length("  - 에이전트: ") + 1); gsub(/[ \t]+$/, "", v); if (v == agent) mine = 1; next }
    /^  - 파일: / { files = files (files == "" ? "" : ",") substr($0, length("  - 파일: ") + 1); next }
    END { flush(); for (i = 1; i != cnt + 1; i++) print order[i] }'
}

# @deterministic
# 역할: 실제로 바뀐 파일과 기록이 가리킨 파일을 맞댄다 — 바뀌었는데 안 가리킨 것은 "빠짐", 가리켰는데 안 바뀐 것은 "남음". 계획 폴더(scv/) 아래 파일은 어느 쪽에서도 세지 않는다
# 종류: 판정/plan-record
# 예: $'a\nb\nc' $'a\nd' → $'빠짐: b, c\n남음: d'
# 예: $'a\nb' $'a\nb' → ""
# 예: $'a\nscv/x.md' "a" → ""
# 예: "" "d" → "남음: d"
# 예: "a" "" → "빠짐: a"
scv_pr_diff() {
  local changed="${1:-}" named="${2:-}"
  printf '%s\n\036\n%s\n' "$changed" "$named" | LC_ALL=C awk '
    function keep(p) { return p != "" && p !~ /^scv\// && p !~ /\/scv\// }
    function list(order, n,   i, s) { s = ""; for (i = 1; i != n + 1; i++) s = s (s == "" ? "" : ", ") order[i]; return s }
    part == 0 && $0 == "\036" { part = 1; next }
    !keep($0) { next }
    part == 0 { c[++n1] = $0; inc[$0] = 1; next }
    { d[++n2] = $0; inn[$0] = 1 }
    END {
      for (i = 1; i != n1 + 1; i++) if (!(c[i] in inn) && !(c[i] in sm)) { sm[c[i]] = 1; m[++mc] = c[i] }
      for (i = 1; i != n2 + 1; i++) if (!(d[i] in inc) && !(d[i] in se)) { se[d[i]] = 1; e[++ec] = d[i] }
      if (mc != 0) print "빠짐: " list(m, mc)
      if (ec != 0) print "남음: " list(e, ec)
    }'
}

# @pure
# 역할: 이름들 가운데 이 프로젝트 안의 것만 남긴다 — 전체 경로로 남은 것(프로젝트 밖 · 임시 폴더)과 윗폴더로 나가는 것(../)은 이 저장소로는 바뀌었는지 말할 수 없으므로 뺀다
# 종류: 고르기/plan-record
# 예: $'src/a.js\n/tmp/s/run.sh\n../other/b.js\nc.js' → $'src/a.js\nc.js'
# 예: "/tmp/x" → ""
# 예: "" → ""
scv_pr_inside() {
  local line out=""
  while IFS= read -r line; do
    case "$line" in ""|/*|../*|"~"*) continue ;; esac
    out="$out${out:+$'\n'}$line"
  done <<< "${1:-}"
  printf '%s' "$out"
}

# @deterministic
# 역할: "남음" 이라고 알려 준 이름 가운데 뒤의 기록이 바로잡은 것을 낸다 — 알려 준 글("남음: a, b")의 이름에서, 그 뒤에 새로 적은 이름들에 없는 것. 뒤에 새로 적은 것이 없으면 바로잡은 것도 없다
# 종류: 고르기/plan-record
# 예: "남음: a.js, b.js" $'b.js\nc.js' → "a.js"
# 예: "남음: a.js" "" → ""
# 예: "-" "b.js" → ""
scv_pr_corrected() {
  [[ "${1:-}" == "남음: "* && -n "${2:-}" ]] || return 0
  printf '%s\n\036\n%s\n' "$2" "${1#남음: }" | LC_ALL=C awk '
    $0 == "\036" { part = 1; next }
    part == 0 { again[$0] = 1; next }
    { n = split($0, p, ", "); for (i = 1; i != n + 1; i++) if (p[i] != "" && !(p[i] in again)) print p[i] }'
}

# @deterministic
# 역할: 파일 경로를 프로젝트 기준 이름으로 바꾼다 — 폴더 목록(프로젝트와, 같은 저장소의 다른 작업 폴더에서 프로젝트에 해당하는 자리) 가운데 가장 길게 맞는 것을 앞에서 뗀다. 어느 폴더에서 고쳤든 같은 파일은 같은 이름이 된다. 맞는 폴더가 없으면 그대로 두고, 줄 수와 차례는 바꾸지 않는다. "=" 로 시작하는 폴더 줄은 프로젝트의 다른 표기(링크를 거친 경로)다
# 종류: 변환/plan-record
# 예: $'/w/p/src/a.txt\n/w/wt/src/b.txt\nsrc/c.txt' $'/w/p\n/w/wt' → $'src/a.txt\nsrc/b.txt\nsrc/c.txt'
# 예: "/w/p/.wt/x/src/a.txt" $'/w/p\n/w/p/.wt/x' → "src/a.txt"
# 예: $'./a.txt\n/other/a.txt' "/w/p" → $'a.txt\n/other/a.txt'
# 예: "/w/p2/a.txt" "/w/p" → "/w/p2/a.txt"
# 예: "/tmp/p/a.txt" $'/private/tmp/p\n=/tmp/p' → "a.txt"
# 예: "" "/w/p" → ""
scv_pr_canon() {
  [[ -n "${1:-}" ]] || return 0
  printf '%s\n\036\n%s\n' "${2:-}" "$1" | LC_ALL=C awk '
    part == 0 && $0 == "\036" { part = 1; next }
    part == 0 { sub(/^=/, ""); if ($0 != "") r[++n] = $0 "/"; next }
    {
      best = 0
      for (i = 1; i != n + 1; i++) if (index($0, r[i]) == 1 && (length(r[i]) - best) !~ /^-/) best = length(r[i])
      p = substr($0, best + 1)
      while (substr(p, 1, 2) == "./") p = substr(p, 3)
      print p
    }'
}

# @deterministic
# 역할: 커밋 기록(깃 log 의 --raw 줄들)에서 일이 시작된 뒤 만들어진 커밋의 파일을 "이름 탭 내용 번호 탭 커밋 탭 커밋 시각" 줄로 낸다 — 새 커밋이 먼저 온다. 지운 파일의 내용 번호는 gone. 합침 커밋은 부모 어느 쪽과도 다른 파일만 줄이 있으므로 합쳐 들어온 것은 여기 안 나온다. 셋째 값(저장소 안에서 프로젝트의 자리)을 주면 그 아래 파일만 그 자리 기준 이름으로 낸다. 기준 시각보다 오래된 커밋(받아 온 옛 커밋)은 뺀다
# 종류: 고르기/plan-record
# 예: $'@c1 200\n\n:100644 100644 aa bb M\ta.js\n@c0 50\n\n:100644 100644 aa cc M\tb.js' 100 → $'a.js\tbb\tc1\t200'
# 예: $'@c1 200\n\n:100644 000000 aa 00 D\ta.js' 100 → $'a.js\tgone\tc1\t200'
# 예: $'@c2 200\n\n::100644 100644 100644 aa bb cc MM\ta.js' 100 → $'a.js\tcc\tc2\t200'
# 예: $'@c1 200\n\n:100644 100644 aa bb M\tsub/a.js\n:100644 100644 aa cc M\tb.js' 100 "sub/" → $'a.js\tbb\tc1\t200'
# 예: "" 100 → ""
scv_pr_commits() {
  local since="${2:-0}" prefix="${3:-}"
  [[ -n "${1:-}" ]] || return 0
  [[ "$since" =~ ^[0-9]+$ ]] || since=0
  printf '%s\n' "$1" | SCV_PR_PREFIX="$prefix" LC_ALL=C awk -v since="$since" '
    BEGIN { pre = ENVIRON["SCV_PR_PREFIX"] }
    /^@/ { split(substr($0, 2), h, " "); on = ((h[2] - since) !~ /^-/); next }
    on && /^:/ {
      at = index($0, "\t"); if (at == 0) next
      name = substr($0, at + 1); head = substr($0, 1, at - 1)
      if (pre != "") { if (index(name, pre) != 1) next; name = substr(name, length(pre) + 1) }
      k = 0; while (substr(head, k + 1, 1) == ":") k++
      split(head, p, " "); blob = p[2 * k + 2]
      if (blob ~ /^0+$/) blob = "gone"
      print name "\t" blob "\t" h[1] "\t" h[2]
    }'
}

# @deterministic
# 역할: 확인 에이전트가 차이를 읽을 자리를 글로 낸다 — 바뀐 것의 표("이름 탭 갈래 탭 내용 탭 자리")에서 이 에이전트의 파일이 다른 작업 폴더에 있으면(X) 그 폴더, 커밋됐으면(K) 커밋 번호(최근 다섯). 프로젝트에서 커밋 안 한 것뿐이면 빈 글
# 종류: 조립/plan-record
# 예: "a.js" $'a.js\tX\t1\t/w/wt\na.js\tK\tbb\tabcdef0123456 200\nb.js\tK\tcc\tffff 100' → " · 작업 폴더: /w/wt · 커밋: abcdef0123"
# 예: "a.js" $'a.js\tU\t1\t-' → ""
# 예: "a.js" $'a.js\tK\t1\t-' → ""
scv_pr_places() {
  [[ -n "${1:-}" && -n "${2:-}" ]] || return 0
  printf '%s\n\036\n%s\n' "$1" "$2" | LC_ALL=C awk -F'\t' '
    part == 0 && $0 == "\036" { part = 1; next }
    part == 0 { f[$0] = 1; next }
    !($1 in f) { next }
    $2 == "X" && !($4 in w) { w[$4] = 1; dirs = dirs (dirs == "" ? "" : ", ") $4 }
    $2 == "K" { split($4, p, " "); c = substr(p[1], 1, 10); if (c != "-" && !(c in s) && n != 5) { s[c] = 1; n++; ids = ids (ids == "" ? "" : ", ") c } }
    END { if (dirs != "") printf " · 작업 폴더: %s", dirs; if (ids != "") printf " · 커밋: %s", ids }'
}

# @deterministic
# 역할: 에이전트가 스스로 한 커밋을 가려 커밋 번호 줄로 낸다 — 도구 줄 K(커밋 명령 · 번호 · 시각)와 R(그 결과 · 번호 · 시각 · 결과 글에 찍힌 커밋 번호들)을 짝지어, 결과에 커밋 번호가 찍혔으면 그것, 안 찍혔으면(조용한 커밋) 명령이 돌던 사이(120초 이하)에 생긴 커밋. 커밋 목록은 "커밋 탭 시각"
# 종류: 고르기/plan-record
# 예: $'K\tt1\t100\nR\tt1\t103\tabc1234' $'abc1234ff\t102\ndef5678aa\t102' → "abc1234ff"
# 예: $'K\tt1\t100\nR\tt1\t103\t' $'abc1234ff\t102\ndef5678aa\t300' → "abc1234ff"
# 예: $'K\tt1\t100\nR\tt1\t900\t' $'abc1234ff\t102' → ""
# 예: $'R\tt1\t103\tabc1234' $'abc1234ff\t102' → ""
scv_pr_own_commits() {
  [[ -n "${1:-}" && -n "${2:-}" ]] || return 0
  printf '%s\n\036\n%s\n' "$1" "$2" | LC_ALL=C awk -F'\t' '
    function ge(a, b) { return (a - b) !~ /^-/ }
    part == 0 && $0 == "\036" { part = 1; next }
    part == 0 && $1 == "K" { k[$2] = $3; next }
    part == 0 && $1 == "R" && ($2 in k) {
      if ($4 != "") { m = split($4, x, ","); for (i = 1; i != m + 1; i++) if (x[i] != "") sha[++ns] = x[i] }
      else if (ge(k[$2] + 120, $3)) { nt++; from[nt] = k[$2] + 0; to[nt] = $3 + 0 }
      next
    }
    part == 1 && $1 != "" && !($1 in seen) {
      hit = 0
      for (i = 1; i != ns + 1; i++) if (index($1, sha[i]) == 1) hit = 1
      for (i = 1; i != nt + 1; i++) if (ge($2, from[i]) && ge(to[i], $2)) hit = 1
      if (hit) { seen[$1] = 1; print $1 }
    }'
}

# @pure
# 역할: 끝 훅이 낼 판정을 정한다 — 바뀐 파일이 없으면 pass, 기록과 파일이 안 맞으면 back-record, 맞는데 확인이 없으면 verify, 확인이 다름이면 back-verify, 확인이 맞음이면 pass. 되돌림(기록 빠짐 · 확인 다름)은 되돌림 한도에서, 확인 요청은 따로 센 요청 한도에서 unmatched 가 된다 — 확인 요청은 되돌림으로 세지 않는다
# 종류: 판정/plan-record
# 예: 0 0 0 "" 0 2 → "pass"
# 예: 3 1 0 "" 0 2 → "back-record"
# 예: 3 0 1 "" 1 2 → "back-record"
# 예: 3 1 0 "" 2 2 → "unmatched"
# 예: 3 0 0 "" 0 2 → "verify"
# 예: 3 0 0 "" 2 2 → "verify"
# 예: 3 0 0 "" 0 2 4 4 → "unmatched"
# 예: 3 0 0 "" 0 2 3 4 → "verify"
# 예: 3 0 0 맞음 2 2 → "pass"
# 예: 3 0 0 다름 1 2 → "back-verify"
# 예: 3 0 0 다름 2 2 → "unmatched"
# 예: x 0 0 "" 0 2 → "pass"
scv_pr_verdict() {
  local changed="${1:-0}" missing="${2:-0}" extra="${3:-0}" verify="${4:-}" backs="${5:-0}" cap="${6:-2}" asks="${7:-0}" askcap="${8:-4}"
  [[ "$changed" =~ ^[0-9]+$ && "$changed" -gt 0 ]] || { printf 'pass'; return 0; }
  [[ "$missing" =~ ^[0-9]+$ ]] || missing=0
  [[ "$extra" =~ ^[0-9]+$ ]] || extra=0
  [[ "$backs" =~ ^[0-9]+$ ]] || backs=0
  [[ "$cap" =~ ^[0-9]+$ ]] || cap=2
  [[ "$asks" =~ ^[0-9]+$ ]] || asks=0
  [[ "$askcap" =~ ^[0-9]+$ ]] || askcap=4
  if [[ "$missing" -gt 0 || "$extra" -gt 0 ]]; then
    if [[ "$backs" -ge "$cap" ]]; then printf 'unmatched'; else printf 'back-record'; fi
  elif [[ "$verify" == "맞음" ]]; then printf 'pass'
  elif [[ "$verify" == "다름" ]]; then
    if [[ "$backs" -ge "$cap" ]]; then printf 'unmatched'; else printf 'back-verify'; fi
  else
    if [[ "$asks" -ge "$askcap" ]]; then printf 'unmatched'; else printf 'verify'; fi
  fi
}

# @pure
# 역할: 확인 에이전트의 마지막 글에서 판정을 읽는다 — 글머리가 "확인: 맞음 번호" 또는 "확인: 다름 번호" 이고 번호가 같은 줄만 센다(인용 · 들여쓴 줄 · 다른 번호는 안 센다). 여럿이면 마지막 줄
# 종류: 판정/plan-record
# 예: $'조사했다\n확인: 맞음 n7' n7 → "맞음"
# 예: $'확인: 맞음 n7\n확인: 다름 n7' n7 → "다름"
# 예: $'확인: 맞음 n8' n7 → ""
# 예: $'  확인: 맞음 n7' n7 → ""
# 예: $'> 확인: 맞음 n7' n7 → ""
# 예: "" n7 → ""
# 예: "확인: 맞음 n7" "" → ""
scv_pr_read() {
  local text="${1:-}" nonce="${2:-}" line out="" word rest
  [[ -n "$text" && -n "$nonce" ]] || return 0
  while IFS= read -r line; do
    [[ "$line" == "확인: "* ]] || continue
    rest="${line#확인: }"; word="${rest%% *}"; rest="${rest#"$word"}"; rest="${rest# }"
    [[ "$rest" == "$nonce" ]] || continue
    case "$word" in 맞음|다름) out="$word" ;; esac
  done <<< "$text"
  printf '%s' "$out"
}

# @pure
# 역할: 말을 넘겼을 때 계획의 변경 이력에 넣을 접수 줄 글을 만든다 — 받은 말은 한 줄로 줄여 앞 80자만 싣는다
# 종류: 조립/plan-record
# 예: 2026-12-22 A1 "색을 바꿔 줘" → $'**2026-12-22 접수** — 색을 바꿔 줘\n에이전트: A1'
# 예: 2026-12-22 A1 $'두 줄\n이다' → $'**2026-12-22 접수** — 두 줄 이다\n에이전트: A1'
# 예: 2026-12-22 "" "x" → ""
# 예: "" A1 "x" → ""
# 예: 2026-12-22 A1 "" → ""
scv_pr_receipt() {
  local day="${1:-}" agent="${2:-}" said="${3:-}"
  [[ -n "$day" && -n "$agent" ]] || return 0
  said="${said//$'\n'/ }"; said="${said//$'\t'/ }"
  said="${said#"${said%%[![:space:]]*}"}"; said="${said%"${said##*[![:space:]]}"}"
  [[ -n "$said" ]] || return 0
  printf -- '**%s 접수** — %s\n에이전트: %s' "$day" "${said:0:80}" "$agent"
}

# @pure
# 역할: 고친 에이전트가 확인 에이전트에게 줄 글을 만든다 — 번호 · 맞댄 결과 · 읽을 곳을 싣고, 판정을 마지막 줄 "확인: 맞음 번호" 또는 "확인: 다름 번호" 로 쓰게 한다. 고친 에이전트의 설명이 아니라 차이를 직접 읽게 한다
# 종류: 조립/plan-record
# 예: n7 "" "" "" → $'[SCV 확인 n7] 다른 에이전트로서 아래 일이 맞는지 본다. 고친 에이전트의 설명을 믿지 말고, 계획의 변경 이력 줄과 고친 파일의 실제 차이(바뀐 줄 목록이나 파일)를 직접 읽어 줄의 뜻과 변경이 맞는지 판단한다.\n마지막 줄을 글머리 없이 꼭 이 모양으로 쓴다 — 확인: 맞음 n7  또는  확인: 다름 n7 (다르면 그 위에 까닭을 쓴다).'
# 예: "" "" "" "" → ""
scv_pr_verify_text() {
  local nonce="${1:-}" missing="${2:-}" extra="${3:-}" files="${4:-}"
  [[ -n "$nonce" ]] || return 0
  printf '%s\n' "[SCV 확인 $nonce] 다른 에이전트로서 아래 일이 맞는지 본다. 고친 에이전트의 설명을 믿지 말고, 계획의 변경 이력 줄과 고친 파일의 실제 차이(바뀐 줄 목록이나 파일)를 직접 읽어 줄의 뜻과 변경이 맞는지 판단한다."
  [[ -z "$files" ]] || printf '%s\n' "읽을 파일: $files"
  [[ -z "$missing" ]] || printf '%s\n' "$missing"
  [[ -z "$extra" ]] || printf '%s\n' "$extra"
  printf '%s' "마지막 줄을 글머리 없이 꼭 이 모양으로 쓴다 — 확인: 맞음 $nonce  또는  확인: 다름 $nonce (다르면 그 위에 까닭을 쓴다)."
}

# @pure
# 역할: 끝 훅이 고친 에이전트에게 돌려줄 이유 글을 판정별로 만든다 — back-record 는 빠진 · 남는 파일과 기록 명령(프로젝트 폴더를 받으면 그 폴더에서 돌게 감싼다 — 다른 작업 폴더의 계획 사본에 적히지 않게), verify 는 확인 에이전트를 띄워 줄 글, back-verify 는 다르다는 확인 결과. 그 밖의 판정은 빈 글
# 종류: 조립/plan-record
# 예: back-verify A1 p 2 "" "" "" "" 1 2 → "[SCV 확인 · 되돌림 2/2] 확인 에이전트가 기록과 변경이 다르다고 했다. 코드나 기록을 바로잡고, 다시 끝내면 새 확인을 받는다."
# 예: pass A1 p 2 "" "" "" "" 0 2 → ""
scv_pr_reason() {
  local verdict="${1:-}" agent="${2:-}" plan="${3:-}" step="${4:-1}" missing="${5:-}" extra="${6:-}" cmd="${7:-}" vtext="${8:-}" backs="${9:-0}" cap="${10:-2}" asks="${11:-0}" askcap="${12:-4}" home="${13:-}" n m run
  [[ "$backs" =~ ^[0-9]+$ ]] || backs=0
  [[ "$asks" =~ ^[0-9]+$ ]] || asks=0
  n=$((backs + 1)); m=$((asks + 1))
  run="bash \"$cmd\" progress $plan --step $step --state doing --note \"한 일 한 줄\" --agent $agent --files \"파일, 파일\""
  [[ -z "$home" ]] || run="(cd \"$home\" && $run)"
  case "$verdict" in
    back-record)
      printf '%s\n' "[SCV 기록 · 되돌림 $n/$cap] 코드를 고쳤는데 계획 기록과 고친 파일이 맞지 않는다."
      [[ -z "$missing" ]] || printf '%s\n' "$missing"
      [[ -z "$extra" ]] || printf '%s\n' "$extra" "남음은 적었는데 바뀌지 않은 파일이다 — 되돌렸거나 잘못 적었으면 그 이름을 빼고 한 줄을 새로 적는다(옛 줄은 그대로 둔다)."
      printf '%s' "기록 명령(고친 파일을 모두, 위에 나온 이름 그대로 적는다. 폴더를 통째로 적을 때는 이름 끝에 / 를 붙인다. 다른 작업 폴더에서 일했어도 이 명령 그대로 돌린다. 다만 그 단계를 다 했으면 doing 대신 done, 사람의 확인만 남았으면 review 로 적는다): $run — 하지 않은 일과 고치지 않은 파일은 적지 않는다. 이 일이 그 단계의 일이 아니면 맞는 단계 번호나 맞는 계획 이름으로 바꿔 적는다. 기록한 뒤 다시 끝낸다."
      ;;
    verify)
      printf '%s\n' "[SCV 확인 요청 $m/$askcap] 기록과 고친 파일은 맞다. 이제 다른 에이전트의 확인이 필요하다 — 고친 에이전트 스스로의 맞음은 인정되지 않는다."
      printf '%s\n' "Agent 도구로 새 에이전트를 띄워 아래 글을 그대로 주고, 그 에이전트가 끝나면 다시 끝낸다. 확인 줄을 이 에이전트가 쓰면 세지 않는다."
      printf '%s' "$vtext"
      ;;
    back-verify)
      printf '%s' "[SCV 확인 · 되돌림 $n/$cap] 확인 에이전트가 기록과 변경이 다르다고 했다. 코드나 기록을 바로잡고, 다시 끝내면 새 확인을 받는다."
      ;;
  esac
}

# @pure
# 역할: 에이전트가 끝나려 할 때 계획에 끝이 적히지 않은 단계 번호를 빈칸으로 이어 낸다 — 맡은 단계 가운데 마지막 상태가 시작이거나 없음인 것, 그리고 마지막 진행 줄을 그 에이전트가 "시작"으로 적은 단계. 막힘 · 확인 기다림 · 끝은 적힌 것이다. 받는 값은 계획 글 · 맡은 단계 번호들(빈칸으로 이음) · 단계 상태 줄 · 에이전트
# 종류: 꺼내기/plan-record
# 예: "" "4 5" $'4\t시작\n5\t확인 기다림' A1 → "4"
# 예: $'- **d 진행** — 6단계 시작: x\n  - 에이전트: A1' "" $'6\t시작' A1 → "6"
# 예: $'- **d 진행** — 6단계 시작: x\n  - 에이전트: B2' "" $'6\t시작' A1 → ""
# 예: "" "4" $'4\t막힘' A1 → ""
# 예: "" "" "" A1 → ""
scv_pr_open_steps() {
  local text="${1:-}" given=" ${2:-} " states="${3:-}" agent="${4:-}" num state line cur="" by=" " out=""
  local re='^- \*\*[^ ]+ 진행\*\* — ([0-9]+)단계 '
  while IFS= read -r line; do
    if [[ "$line" == "- **"* ]]; then
      cur=""
      [[ "$line" =~ $re ]] && { cur="${BASH_REMATCH[1]}"; by="${by// $cur / }"; }
    elif [[ -n "$cur" && -n "$agent" && "$line" == "  - 에이전트: $agent" ]]; then by="$by$cur "
    fi
  done <<< "$text"
  while IFS=$'\t' read -r num state; do
    case "$state" in
      시작) [[ "$given" == *" $num "* || "$by" == *" $num "* ]] || continue ;;
      없음) [[ "$given" == *" $num "* ]] || continue ;;
      *) continue ;;
    esac
    out="$out${out:+ }$num"
  done <<< "$states"
  printf '%s' "$out"
}

# @pure
# 역할: 끝나려는 에이전트에게 단계의 끝을 적으라고 돌려줄 글을 만든다 — 사실대로 고를 상태와, 아직 할 일이 남았으면 적지 말고 그대로 끝내라는 말을 넣는다. 단계 번호들이 없으면 빈 글. 받는 값은 에이전트 · 계획 · 단계 번호들(빈칸으로 이음) · 기록 명령의 자리 · 프로젝트 폴더
# 종류: 조립/plan-record
# 예: A1 p "" "/x/plan-link.sh" "/w" → ""
scv_pr_step_text() {
  local agent="${1:-}" plan="${2:-}" steps="${3:-}" cmd="${4:-}" home="${5:-}" n
  [[ -n "$steps" ]] || return 0
  printf '%s\n' "[SCV 단계의 끝] 계획 $plan 의 ${steps// / · }단계에 끝이 적혀 있지 않다. 마친 일이 계속 안 끝난 일로 보이므로, 단계마다 사실대로 적고 다시 끝낸다."
  for n in $steps; do printf '%s\n' "(cd \"$home\" && bash \"$cmd\" progress $plan --step $n --state review --note \"한 일 한 줄\" --agent $agent)"; done
  printf '%s' "--state 는 사실대로 고른다: done(다 했고 결과를 확인함) · review(다 했고 사람의 확인만 남음) · blocked(막혀서 못 함). 하지 않은 일을 끝으로 적지 않는다. 아직 할 일이 남았거나 뒤에서 도는 일을 기다리면 적지 말고 그대로 다시 끝낸다."
}

# @deterministic
# 역할: 에이전트가 부른 도구의 줄(record.sh 의 tool_chunks)에서 만들거나 고친 것의 이름을 "세기 탭 이름" 줄로 낸다 — 프로젝트 밖의 파일과 올린 화면도 센다. 세기 F 는 분명히 만든 것(쓰기 도구로 고친 파일 · 셸로 제자리에서 고친 파일 · 올린 화면), N 은 임시 폴더에 새로 쓴 글이나 옮긴 것이라 세는 글일 수도 있는 것이다. 읽기만 한 명령 · 계획과 기록(scv/) · 기록 글에 덧붙인 줄은 내지 않는다
# 종류: 고르기/plan-record
# 예: $'S\t/w/copy/look.js\t9\tE' → $'F\tlook.js'
# 예: $'S\t/tmp/x/count.py\t9\tW' → $'N\tcount.py'
# 예: $'S\t/tmp/x/count.py\t9\tW\nS\t/tmp/x/count.py\t12\tE' → $'F\tcount.py'
# 예: $'P\tpage.html\t9' → $'F\tpage.html'
# 예: $'M\tu1\t9\tcd /w/copy\036sed -i \'\' -e \'s/a;b/c/\' page.html && make' → $'F\tpage.html'
# 예: $'M\tu1\t9\tcd /w\036sed -i \'\' \'s/a/b' → $'F\t셸로 고친 파일'
# 예: $'M\tu1\t9\tcd /w\036cat > /tmp/x/p.txt <<E' → $'N\tp.txt'
# 예: $'M\tu1\t9\tcd /w\036cat >> notes.md <<E' → ""
# 예: $'M\tu1\t9\tcd /w\036cat a.js | tee /dev/null; git status' → ""
# 예: $'S\t/w/p/scv/promote/p/PLAN.md\t9\tE' → ""
# 예: "" → ""
scv_pr_made() {
  printf '%s\n' "${1:-}" | LC_ALL=C awk -F'\t' '
    function full(p) { return (p ~ /^[\/~$]/ || dir == "") ? p : dir "/" p }
    function put(p, st,   k, a) {
      if (p == "" || p ~ /(^|\/)scv\// || p ~ /^\/dev\//) return
      k = split(p, a, "/"); p = a[k]; gsub(/["\047]/, "", p)
      if (p == "") return
      if (!(p in best)) { order[++n] = p; best[p] = st } else if (st == "F") best[p] = "F"
    }
    function temp(p) { return p ~ /^(\/private)?\/(tmp|var\/folders)\// }
    $1 == "S" { put($2, (temp($2) && $4 == "W") ? "N" : "F"); next }
    $1 == "P" { put($2 == "" ? "올린 화면" : $2, "F"); next }
    $1 != "M" { next }
    { dir = ""; rows = split($4, row, "\036"); c = ""
      for (i = 1; i != rows + 1; i++) {
        # 따옴표 안의 글은 명령이 아니다 — 줄이 바뀌어 닫히지 않은 따옴표는 그 줄 끝까지다
        x = row[i]; gsub(/\047[^\047]*\047/, " \047q\047 ", x); gsub(/"[^" ]* [^"]*"/, " \047q\047 ", x)
        gsub(/\047q\047/, "\035", x); sub(/\047.*$/, "\035", x); gsub(/\035/, "\047q\047", x); c = c ";" x
      }
      m = split(c, seg, /[;&|]+/)
      for (i = 1; i != m + 1; i++) {
        x = seg[i]; if (x !~ /\074\074/) gsub(/ [0-9]?[\076]+ *[^ \074\076]*/, "", x); sub(/^[ ({]+/, "", x)
        while (x ~ /^(do|then|else|nice|sudo|env|command|time) /) sub(/^[a-z]+ +/, "", x)
        k = split(x, w, / +/); while (k != 0 && w[k] ~ /^[ )}]*$/) k--
        if (w[1] == "cd") { dir = w[2]; gsub(/"/, "", dir); continue }
        if (w[1] == "sed" && x ~ / (-i|-[a-zA-Z]+i|--in-place)/ || w[1] == "perl" && x ~ / -[0-9a-zA-Z]*i(\.[a-z]+)?( |$)/) {
          put((w[k] ~ /^(-|\047)/ || w[k] !~ /[.\/]/) ? "셸로 고친 파일" : full(w[k]), "F"); continue }
        if ((w[1] == "cp" || w[1] == "mv") && k != 2) { t = full(w[k]); put(t, (t ~ /^\// && !temp(t)) ? "F" : "N"); continue }
        if ((w[1] == "cat" || w[1] == "tee") && x ~ /\074\074/ && match(x, /(tee( -a)?|[\076]+) *[^ \074\076]+/)) {
          t = substr(x, RSTART, RLENGTH); more = (t ~ /^(\076\076|tee -a)/); sub(/^(tee( -a)?|[\076]+) */, "", t)
          if (more && t ~ /\.(md|txt|log|tsv|csv|jsonl)$/) continue
          t = full(t); put(t, (t ~ /^\// && !temp(t)) ? "F" : "N") }
      } }
    END { for (i = 1; i != n + 1; i++) printf "%s%s\t%s", (i == 1 ? "" : "\n"), best[order[i]], order[i] }' 2>/dev/null
}

# @deterministic
# 역할: 작은 일로 적은 줄(plan-link.sh exempt)이 이번 일에서 만든 것을 덮는지 본다 — 만든 것이 하나뿐일 때만 "yes". 까닭이 글(설계 글 · 문서)에 적었다는 것인데 만든 것이 글이 아니면 "no"(몇 시간 일하고 "설계 글에 적음"만 작은 일로 적는 일이 많았다). 받는 값은 만든 것(scv_pr_made) · 도구 입력 줄
# 종류: 판정/plan-record
# 예: $'F\ta.js' 'plan-link.sh exempt --kind small --why "오타 고침"' → "yes"
# 예: $'F\ta.js' 'plan-link.sh exempt --kind small --why "설계 글에 적음"' → "no"
# 예: $'F\ta.md' 'plan-link.sh exempt --kind small --why "설계 글에 적음"' → "yes"
# 예: $'F\ta.js\nF\tb.js' 'plan-link.sh exempt --kind small --why "오타 고침"' → "no"
# 예: $'F\ta.js' 'ls' → "no"
# 예: "" "" → "no"
scv_pr_small_covers() {
  local made="${1:-}" why
  why="$(LC_ALL=C grep -oE 'plan-link\.sh["'\'']? +exempt [^|;]*' <<< "${2:-}" || true)"
  if [[ -z "$why" || "$made" == *$'\n'* ]]; then printf 'no'; return 0; fi
  case "$made" in ""|*.md|*.txt) printf 'yes'; return 0 ;; esac
  case "$why" in *"글에 "*|*"글만"*|*"문서에 "*|*".md"*) printf 'no' ;; *) printf 'yes' ;; esac
}

# @deterministic
# 역할: 계획 글(여럿을 이어도 된다)에 그 에이전트가 그 시각부터 적은 진행 줄이 있는지 본다 — 있으면 "yes", 없으면 "no". 접수 줄과 스크립트가 적은 줄은 세지 않는다. 받는 값은 글 · 에이전트 · 시각(초)
# 종류: 판정/plan-record
# 예: $'- **d 진행** — 2단계 끝: x\n  - 에이전트: A1\n  - 기록 시각: 30' A1 20 → "yes"
# 예: $'- **d 진행** — 2단계 끝: x\n  - 에이전트: A1\n  - 기록 시각: 30' A1 31 → "no"
# 예: $'- **d 진행** — 2단계 끝: x\n  - 에이전트: B2\n  - 기록 시각: 30' A1 20 → "no"
# 예: $'- **d 접수** — 말\n  - 에이전트: A1' A1 0 → "no"
# 예: "" A1 0 → "no"
scv_pr_recorded() {
  printf '%s\n' "${1:-}" | LC_ALL=C awk -v a="  - 에이전트: ${2:-}" -v since="$((${3:-0}))" '
    /^- \*\*/ { on = ($0 ~ /^- \*\*[^*]* 진행\*\*/); mine = 0; next }
    on && $0 == a { mine = 1; next }
    mine && /^  - 기록 시각: [0-9]+$/ { if (($NF + 0 >= since + 0)) hit = 1 }
    END { printf "%s", hit ? "yes" : "no" }' 2>/dev/null
}

# @pure
# 역할: 끝나려는 에이전트에게 이번 일의 기록을 물을지 정한다 — 만든 것이 있고 · 이번 일의 기록이 없고 · 마지막 말이 마친 말이고 · 이번 일에서 아직 묻지 않았으면 "ask", 만든 것은 있는데 아직 하는 중이라고 말하면 "held"(정말 끝날 때 묻게 적어 둔다), 그 밖은 빈 글. 받는 값은 만든 것 · 기록이 있는지(yes|no) · 말의 갈래(하는 중이면 빈 값이 아닌 글) · 물은 수
# 종류: 판정/plan-record
# 예: $'F\tlook.js' no "" 0 → "ask"
# 예: $'F\tlook.js' no "said:wait" 0 → "held"
# 예: $'F\tlook.js' yes "" 0 → ""
# 예: $'F\tlook.js' no "" 1 → ""
# 예: "" no "" 0 → ""
scv_pr_end_ask() {
  [[ -n "${1:-}" && "${2:-no}" != yes && "${4:-0}" == 0 ]] || return 0
  if [[ -n "${3:-}" ]]; then printf 'held'; else printf 'ask'; fi
}

# @pure
# 역할: 이번 일의 기록이 없는 에이전트에게 돌려줄 글을 만든다 — 만든 것의 이름(셋까지), 아직 안 끝난 단계(다섯까지), 적는 명령, 사실대로 고를 네 답, 적을 것이 없으면 그대로 끝내라는 말을 넣는다. 만든 것이 없으면 빈 글. 받는 값은 에이전트 · 계획 · 열린 단계 줄("번호 탭 글") · 만든 것("세기 탭 이름" 줄) · 기록 명령의 자리 · 프로젝트 폴더 · 단계를 더할 수 있는지(yes)
# 종류: 조립/plan-record
# 예: A1 p "" "" "/x/plan-link.sh" "/w" yes → ""
scv_pr_end_text() {
  local agent="${1:-}" plan="${2:-}" steps="${3:-}" made="${4:-}" cmd="${5:-}" home="${6:-}" names="" line n=0 run
  [[ -n "$agent" && -n "$plan" && -n "$made" ]] || return 0
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    n=$((n + 1)); [[ "$n" -gt 3 ]] || names="$names${names:+ · }${line#*$'\t'}"
  done <<< "$made"
  [[ "$n" -le 3 ]] || names="$names · 그 밖에 $((n - 3))개"
  run="(cd \"$home\" && bash \"$cmd\""
  printf '%s\n' "[SCV 일의 끝] 이번 일에서 만들거나 고친 것($names)이 계획 $plan 에 적혀 있지 않다. 맞는 단계에 사실대로 한 줄을 적고 다시 끝낸다."
  printf '%s\n' "$run progress $plan --step 번호 --state review --note \"한 일 한 줄\" --agent $agent)"
  if [[ -n "$steps" ]]; then
    n=0; printf '%s\n' "아직 안 끝난 단계:"
    while IFS= read -r line; do
      n=$((n + 1)); [[ "$n" -le 5 ]] || { printf '%s\n' "- 그 밖에도 있다 — 계획 글을 본다"; break; }
      line="${line//$'\t'/. }"; printf '%s\n' "- ${line:0:80}"
    done <<< "$steps"
  fi
  # 마지막 단계가 끝난 계획에는 단계를 더하지 못한다(plan-link.sh append 가 사람의 답을 바란다) — 가장 가까운 단계에 한 일을 덧붙인다
  if [[ "${7:-}" == yes ]]; then printf '%s\n' "맞는 단계가 없으면 먼저 더한다: $run append $plan --after 999 --step \"한 일\" --why \"까닭\")"
  else printf '%s\n' "마지막 단계가 끝난 계획이라 단계를 더할 수 없다 — 맞는 단계가 없으면 가장 가까운 단계의 번호로 이번에 한 일을 적는다."; fi
  printf '%s' "--state 는 사실대로 고른다: done(다 했고 결과를 확인함) · doing(할 일이 남음) · blocked(막혀서 못 함) · review(다 했고 사람의 확인만 남음 — --note 에 볼 것을 쓴다). 하지 않은 일을 끝으로 적지 않고, 사람이 볼 것이 남은 단계(확인 기다림)를 done 으로 바꾸지 않는다. 이 계획의 일이 아니거나 적을 것이 없으면 그대로 다시 끝낸다."
}

# @pure
# 역할: 한 에이전트가 부른 도구의 입력 글에서, 바뀐 파일 가운데 이름이 나오는 것을 "에이전트 탭 파일 탭 세기" 줄로 낸다(세기 S = 쓰기 도구, W = 셸 명령). 셸 명령은 고치는 명령(리다이렉트 · tee · mv · cp · rm · touch · sed -i · perl -i · 한 줄 파이썬/노드 등)일 때만 센다 — 읽기만 하는 명령(cat · grep · ls)은 세지 않는다. 파일 이름은 앞뒤가 끊는 글자이거나 줄의 끝일 때만 나온 것으로 세고, 셸 명령은 cd 를 따라가 상대 경로를 풀어 본 뒤, 못 풀면 바뀐 파일 가운데 이름이 하나뿐인 것에 한해 이름만으로 센다(같은 이름이 둘 이상이면 세지 않는다). 폴더를 여러 줄로 받으면 첫 줄이 프로젝트이고 나머지는 같은 저장소의 다른 작업 폴더라, 거기서 고친 파일도 같은 이름으로 센다. 파일 줄에 탭 뒤로 폴더를 붙이면 그 폴더에서 바뀐 파일이라, 다른 자리의 같은 이름은 세지 않는다. 여섯째 값이 1 이면 이름만으로 세는 것을 cd 가 안 풀린 자리에서만 한다. 변수에 든 경로 · 다른 명령이 만든 경로 · 스크립트 파일 안의 고침은 따라가지 못한다
# 종류: 판정/plan-record
# 예: A1 W $'sed -i s/x/y/ src/a.txt\nls' $'src/a.txt\nsrc/b.txt' → $'A1\tsrc/a.txt\tW'
# 예: A1 S "/w/p/src/a.txt" "src/a.txt" → $'A1\tsrc/a.txt\tS'
# 예: A1 W "cat src/ba.txt" "src/a.txt" → ""
# 예: A1 W "" "src/a.txt" → ""
# 예: A1 W "cat src/a.txt" "src/a.txt" → ""
# 예: A1 W "cd /w/p/src && printf x >> d.txt" "src/d.txt" "/w/p" → $'A1\tsrc/d.txt\tW'
# 예: A1 W "cd sub && printf x >> d.txt" $'src/d.txt\nsub/d.txt' "/w/p" → $'A1\tsub/d.txt\tW'
# 예: A1 W "cd /elsewhere && printf x >> d.txt" $'src/d.txt\nsub/d.txt' "/w/p" → ""
# 예: A1 W "cd /w/wt && printf x >> src/d.txt" "src/d.txt" $'/w/p\n/w/wt' 1 → $'A1\tsrc/d.txt\tW'
# 예: A1 W "cd /elsewhere && printf x >> d.txt" "src/d.txt" "/w/p" 1 → ""
# 예: A1 S "/w/wt/src/d.txt" "src/d.txt" $'/w/p\n/w/wt' → $'A1\tsrc/d.txt\tS'
# 예: A1 W "cd /w/p && cat src/d.txt > /tmp/o" $'src/d.txt\t/w/wt' $'/w/p\n/w/wt' 1 → ""
# 예: A1 W "cd /w/wt && printf x >> src/d.txt" $'src/d.txt\t/w/wt' $'/w/p\n/w/wt' 1 → $'A1\tsrc/d.txt\tW'
scv_pr_claims() {
  local agent="${1:-}" strength="${2:-}" chunk="${3:-}" files="${4:-}" roots="${5:-}" strict="${6:-0}"
  [[ -n "$agent" && -n "$strength" && -n "$chunk" && -n "$files" ]] || return 0
  printf '%s\n\036\n%s\n\036\n%s\n' "$roots" "$files" "$chunk" | LC_ALL=C awk -v agent="$agent" -v st="$strength" -v strict="$((strict))" '
    function norm(p,   n, a, i, k, stk, out) {
      n = split(p, a, "/"); k = 0
      for (i = 1; i != n + 1; i++) {
        if (a[i] == "" || a[i] == ".") continue
        if (a[i] == "..") { if (k != 0) k--; continue }
        stk[++k] = a[i]
      }
      out = ""
      for (i = 1; i != k + 1; i++) out = out "/" stk[i]
      return out
    }
    function base(p,   n, a) { n = split(p, a, "/"); return a[n] }
    function writes(line,   gt) {
      gt = sprintf("%c", 62)
      if (index(line, gt) != 0) return 1
      if (line ~ /(^|[^A-Za-z0-9_.\/-])(tee|mv|cp|rm|touch|install|truncate|dd|patch|ln|sponge|chmod|chown)([^A-Za-z0-9_]|$)/) return 1
      if (line ~ /sed +(-[^ ]+ +)*-[A-Za-z]*i/) return 1
      if (line ~ /perl +(-[^ ]+ +)*-[A-Za-z]*i/) return 1
      if (line ~ /(python3?|node|ruby|perl|php) +-[ce]/) return 1
      if (index(line, sprintf("%c%c", 60, 60)) != 0 && line ~ /(python3?|node|ruby|perl|php)( +-)? /) return 1
      return 0
    }
    function edge(c) { return c == "" || c ~ /[ \t"\047=:,;()|&\/\\]/ }
    function mentioned(line, f,   at, rest, pos, before, after) {
      rest = line; pos = 0
      while ((at = index(rest, f)) != 0) {
        before = (pos + at == 1) ? "" : substr(line, pos + at - 1, 1)
        after = substr(rest, at + length(f), 1)
        if (edge(before) && edge(after)) return 1
        pos += at; rest = substr(rest, at + 1)
      }
      return 0
    }
    function hit(f) { if (!(f in done)) { print agent "\t" f "\t" st; done[f] = 1 } }
    function elsewhere(p,   i) { for (i = 2; i != nr + 1 && nr != 0; i++) if (!(i in same) && index(p "/", rs[i] "/") == 1) return 1; return 0 }
    # A name can only be mentioned where its last part stands as a whole word: a command is split into words once and
    # only the files with one of those last parts are looked for (hundreds of files times hundreds of commands took
    # seconds). A last part that holds a separator itself (odd) is looked for in every command.
    function ready(   i, j, b) {
      root = (nr == 0) ? "" : rs[1]
      sep = "[\"\047();|&\074\076=,`{}]"
      gap = "[ \t\"\047=:,;()|&/\\\\\074\076`{}]+"
      for (j = 1; j != nf + 1; j++) {
        b = base(fs[j])
        if (!(fs[j] in known)) {
          known[fs[j]] = 1; bc[b]++; bf[b] = fs[j]
          if (b ~ gap) odd[++no] = fs[j]; else same_end[b, bc[b]] = fs[j]
        }
        # the folder where the file changed is given: only that place counts (the first root also under its other names)
        if (fd[j] != "") {
          ab[norm(fd[j] "/" fs[j])] = fs[j]
          if (index(fd[j], "/private/") == 1) ab[norm(substr(fd[j], 9) "/" fs[j])] = fs[j]
        }
        for (i = 1; i != nr + 1; i++) if (fd[j] == "" || (norm(fd[j]) == rs[1] && (i in same))) ab[norm(rs[i] "/" fs[j])] = fs[j]
      }
    }
    # near: the files whose names may stand in this command (nn of them)
    function look(raw,   i, j, n, w) {
      nn = 0; turn++
      for (j = 1; j != no + 1 && no != 0; j++) near[++nn] = odd[j]
      n = split(raw, w, gap)
      for (i = 1; i != n + 1; i++) {
        if (w[i] == "" || !(w[i] in bf) || at_turn[w[i]] == turn) continue
        at_turn[w[i]] = turn
        for (j = 1; (w[i], j) in same_end; j++) near[++nn] = same_end[w[i], j]
      }
    }
    function claim(raw,   i, j, line, nt, tk, t, tok, p, b, q, cwd, lost, moved, text) {
      if (raw == "" || (st == "W" && !writes(raw))) return
      if (st == "S" && nr != 0) {
        p = (substr(raw, 1, 1) == "/") ? norm(raw) : norm(root "/" raw)
        if (p in ab) hit(ab[p])
        return
      }
      text = !strict
      for (i = 2; i != nr + 1 && nr != 0; i++) if (!(i in same) && index(raw, rs[i]) != 0) text = 0
      look(raw)
      for (j = 1; j != nn + 1; j++) if ((text || index(near[j], " ") != 0) && !(near[j] in done) && mentioned(raw, near[j])) hit(near[j])
      if (st != "W") return
      line = raw; gsub(sep, " ", line)
      nt = split(line, tk, /[ \t]+/); cwd = root; lost = 0; moved = 0
      for (t = 1; t != nt + 1; t++) {
        tok = tk[t]
        if (tok == "" || substr(tok, 1, 1) == "-") continue
        if (tok == "cd" || tok == "pushd") {
          t++; tok = tk[t]; moved = 1
          if (tok == "" || substr(tok, 1, 1) == "-" || substr(tok, 1, 1) == "~" || index(tok, "$") != 0) { lost = 1; continue }
          if (substr(tok, 1, 1) == "/") { cwd = norm(tok); lost = 0 } else cwd = norm(cwd "/" tok)
          continue
        }
        if (index(tok, "$") != 0) {
          for (j = 1; j != nn + 1; j++) if (!(near[j] in done) && mentioned(tok, near[j])) hit(near[j])
          continue
        }
        p = (substr(tok, 1, 1) == "/") ? norm(tok) : norm(cwd "/" tok)
        if (p in ab) { hit(ab[p]); continue }
        if (substr(tok, 1, 1) == "/") continue
        # a relative path while the folder of the command is not known counts by its own name
        if ((lost || !moved) && nr != 0) { q = substr(norm(tok), 2); if (q in known) { hit(q); continue } }
        b = base(tok)
        if (bc[b] != 1 || (!lost && (strict || elsewhere(p)))) continue
        hit(bf[b])
      }
    }
    $0 == "\036" { part++; if (part == 2) ready(); next }
    part == 0 { if ($0 != "") { nr++; if (sub(/^=/, "")) same[nr] = 1; rs[nr] = norm($0) }; next }
    part == 1 { if ($0 == "") next; at = index($0, "\t"); nf++; fs[nf] = at ? substr($0, 1, at - 1) : $0; fd[nf] = at ? substr($0, at + 1) : ""; next }
    { claim($0) }'
}

# @pure
# 역할: 셸 명령에 이름이 나온 것(W)을 고친 근거로 볼 수 있는지 때를 맞대어 거른다 — 파일이 바뀐 때(시각 줄 "파일 탭 시각 탭 시각")가 그 에이전트의 명령이 돌던 사이에 들고, 그 명령이 파일의 이름(끝 글자 .js 등은 없어도 됨)을 대거나 파일의 이름을 댄 앞 명령과 같은 스크립트를 돌릴 때만 남긴다. 읽어서 다른 곳에 저장한 명령, 남이 뒤에 고친 파일을 여기서 뺀다. 지워진 파일("파일 탭 gone")은 이름을 댄 명령에 지우거나 옮기는 말이 있을 때만 남긴다. 뒤에서 도는 명령과 결과가 안 보이는 명령은 끝난 때를 모르므로 그 뒤를 모두 본다. 명령이나 파일의 시각을 모르면 그대로 남긴다. 명령 줄은 "W 탭 번호 탭 시작 탭 뒤에서(1|0) 탭 명령", 끝난 때는 "R 탭 번호 탭 시각"
# 종류: 판정/plan-record
# 예: $'A\tsrc/a.js\tW' $'W\tb1\t100\t0\tsed -i s/x/y/ src/a.js\nR\tb1\t105\t' $'src/a.js\t103\t103' → $'A\tsrc/a.js\tW'
# 예: $'A\tsrc/a.js\tW' $'W\tb1\t100\t0\tcmp src/a.js b > o\nR\tb1\t105\t' $'src/a.js\t500\t500' → ""
# 예: $'A\tsrc/a.js\tW' $'W\tb1\t100\t0\tcat src/a.js > f.py\nR\tb1\t101\t\nW\tb2\t200\t0\tpython3 f.py\nR\tb2\t205\t' $'src/a.js\t203\t203' → $'A\tsrc/a.js\tW'
# 예: $'A\tsrc/a.js\tW' $'W\tb1\t100\t1\tsleep 9; touch src/a.js\nR\tb1\t100\t' $'src/a.js\t500\t500' → $'A\tsrc/a.js\tW'
# 예: $'A\tsrc/a.js\tW' $'W\tb1\t100\t0\tcat src/a.js > o\nR\tb1\t105\t' $'src/a.js\tgone' → ""
# 예: $'A\tsrc/a.js\tW' $'W\tb1\t0\t0\tcat src/a.js > o' $'src/a.js\t500\t500' → $'A\tsrc/a.js\tW'
# 예: $'A\tsrc/a.js\tW' $'W\tb1\t100\t0\tcat src/a.js > o' "" → $'A\tsrc/a.js\tW'
# 예: "" "" "" → ""
scv_pr_timed() {
  local claims="${1:-}" chunk="${2:-}" times="${3:-}"
  [[ -n "$claims" ]] || return 0
  printf '%s\n\036\n%s\n\036\n%s\n' "$times" "$chunk" "$claims" | LC_ALL=C awk -F'\t' '
    # is a at or after b? (written without the comparison signs the purity check reads as a redirect)
    function since(a, b) { return (a - b) !~ /^-/ }
    function inside(i, f,   k) {
      for (k = 1; k != nt[f] + 1; k++) if (since(at[f, k] + 1, from[i]) && (to[i] == "" || since(to[i] + 2, at[f, k]))) return 1
      return 0
    }
    # does this command run a script file that an earlier command naming b also names?
    function runs(i, b,   n, w, j, k, s, on, m, q) {
      n = split(cmd[i], w, /[ \t;|&()"\047`]+/); on = 0
      for (j = 1; j != n + 1; j++) {
        if (w[j] == "") continue
        if (w[j] ~ /(^|\/)(python[0-9.]*|node|bun|deno|tsx|bash|sh|zsh|perl|ruby|php|source)$/) { on = 1; continue }
        if (on && (substr(w[j], 1, 1) == "-" || w[j] == "run")) continue
        s = w[j]
        if ((on || s ~ /^\.\.?\//) && s ~ /\.(py|sh|mjs|cjs|js|ts|pl|rb|php)$/) {
          m = split(s, q, "/"); s = q[m]
          if (s != b) for (k = 1; k != i; k++) if (index(cmd[k], b) != 0 && index(cmd[k], s) != 0) return 1
        }
        on = 0
      }
      return 0
    }
    function wrote(f,   n, p, b, stem, i) {
      if (!(f in nt) && !(f in gone)) return 1
      n = split(f, p, "/"); b = p[n]; stem = b
      if (match(stem, /\.[^.]*$/) && RSTART != 1) stem = substr(stem, 1, RSTART - 1)
      for (i = 1; i != nc + 1; i++) {
        if (from[i] + 0 == 0 && index(cmd[i], b) != 0) return 1
        if (f in gone) {
          if (index(cmd[i], b) != 0 && cmd[i] ~ /(^|[^A-Za-z0-9_])(rm|mv|git|unlink|unlinkSync|rmSync|rename|renameSync|remove|rmtree|move|clean|delete|rsync)([^A-Za-z0-9_]|$)/) return 1
          continue
        }
        if (from[i] + 0 != 0 && inside(i, f) && (index(cmd[i], stem) != 0 || runs(i, b))) return 1
      }
      return 0
    }
    $0 == "\036" { part++; if (part == 2) for (i = 1; i != nc + 1; i++) to[i] = (bg[i] == 1 || !(id[i] in ended)) ? "" : ended[id[i]]; next }
    part == 0 { if ($1 == "") next; if ($2 == "gone") { gone[$1] = 1; next } for (i = 2; i != NF + 1; i++) if ($i != "") at[$1, ++nt[$1]] = $i + 0; next }
    part == 1 && $1 == "W" { nc++; id[nc] = $2; from[nc] = $3 + 0; bg[nc] = $4 + 0; cmd[nc] = $5; next }
    part == 1 && $1 == "R" { if ($3 + 0 != 0) ended[$2] = $3 + 0; next }
    part == 1 { next }
    $0 == "" { next }
    { if (!($2 in kept)) kept[$2] = wrote($2); if (kept[$2]) print }'
}

# @pure
# 역할: 기록에 묶어 적은 이름(별표가 든 part-* , 끝이 / 인 폴더)을 바뀐 파일 이름들로 푼다 — 별표는 폴더를 넘지 않고, 폴더는 그 아래 모두다. 끝의 / 를 빠뜨렸어도 그 아래에 바뀐 파일이 있으면 폴더로 본다. 맞는 파일이 없는 묶음은 뺀다(저장소가 안 보는 파일이거나 다른 저장소의 것이라 바뀌었는지 모른다). 그 밖의 이름은 그대로 두고, 같은 이름은 한 번만 낸다
# 종류: 변환/plan-record
# 예: $'src/part-*\nb.js' $'src/part-1.js\nsrc/part-2.js\nsrc/x.js' → $'src/part-1.js\nsrc/part-2.js\nb.js'
# 예: "src/*" "src/d/a.js" → ""
# 예: "src/" $'src/d/a.js\nsrcs/b.js' → "src/d/a.js"
# 예: "src/d" $'src/d/a.js\nsrc/d2.js' → "src/d/a.js"
# 예: "src/d" "lib/a.js" → "src/d"
# 예: "a.js" "b.js" → "a.js"
# 예: "" "a.js" → ""
scv_pr_unglob() {
  local names="${1:-}" files="${2:-}"
  [[ -n "$names" ]] || return 0
  printf '%s\n\036\n%s\n' "$files" "$names" | LC_ALL=C awk '
    function put(p) { if (!(p in seen)) { seen[p] = 1; print p } }
    function covers(g, p,   n, a, i, rest, at) {
      n = split(g, a, "*")
      if (substr(p, 1, length(a[1])) != a[1]) return 0
      rest = substr(p, length(a[1]) + 1)
      for (i = 2; i != n; i++) { at = index(rest, a[i]); if (a[i] == "") continue; if (at == 0 || index(substr(rest, 1, at - 1), "/") != 0) return 0; rest = substr(rest, at + length(a[i])) }
      if ((length(rest) - length(a[n])) ~ /^-/ || substr(rest, length(rest) - length(a[n]) + 1) != a[n]) return 0
      return index(substr(rest, 1, length(rest) - length(a[n])), "/") == 0
    }
    $0 == "\036" { part = 1; next }
    $0 == "" { next }
    part == 0 { f[++nf] = $0; have[$0] = 1; next }
    $0 ~ /[^\/]\/$/ && index($0, "*") == 0 { for (i = 1; i != nf + 1; i++) if (index(f[i], $0) == 1) put(f[i]); next }
    index($0, "*") == 0 && !($0 in have) { hit = 0; for (i = 1; i != nf + 1; i++) if (index(f[i], $0 "/") == 1) { put(f[i]); hit = 1 } if (hit) next }
    index($0, "*") == 0 { put($0); next }
    { for (i = 1; i != nf + 1; i++) if (covers($0, f[i])) put(f[i]) }'
}

# @pure
# 역할: 바뀐 파일마다 이 에이전트의 것인지 가린다 — 쓰기 도구로 고친 것(S)이 있으면 그 에이전트들의 것, 없으면 셸 명령에 이름이 나온 것(W)이 이 에이전트 하나뿐일 때만 이 에이전트의 것. 다른 에이전트만 고쳤거나 이름을 댔으면 other, 누구의 것인지 모르거나 둘 이상이 W 로 다투면 none. 남이 고친 흔적이 없고 이 에이전트가 스스로 커밋한 파일(C)이면 이 에이전트의 것 — 스크립트로 고친 뒤 커밋한 것이 여기 잡힌다. "파일 탭 mine|other|none" 줄을 낸다
# 종류: 판정/plan-record
# 예: $'a\nb\nc' $'A1\ta\tS\nB1\tb\tS' A1 → $'a\tmine\nb\tother\nc\tnone'
# 예: "a" $'A1\ta\tW\nB1\ta\tW' A1 → $'a\tnone'
# 예: "a" $'A1\ta\tW\nB1\ta\tS' A1 → $'a\tother'
# 예: "a" $'A1\ta\tS\nB1\ta\tS' B1 → $'a\tmine'
# 예: "a" $'A1\ta\tW' A1 → $'a\tmine'
# 예: "a" $'A1\ta\tC' A1 → $'a\tmine'
# 예: "a" $'A1\ta\tC\nB1\ta\tW' A1 → $'a\tother'
# 예: "" $'A1\ta\tS' A1 → ""
scv_pr_owned() {
  local files="${1:-}" claims="${2:-}" agent="${3:-}"
  [[ -n "$files" && -n "$agent" ]] || return 0
  printf '%s\n\036\n%s\n' "$claims" "$files" | LC_ALL=C awk -F'\t' -v me="$agent" '
    part == 0 && $0 == "\036" { part = 1; next }
    part == 0 {
      if (NF != 3) next
      if ($3 == "S" && !(($2 SUBSEP $1) in seenS)) { seenS[$2 SUBSEP $1] = 1; sc[$2]++; if ($1 == me) sm[$2] = 1 }
      if ($3 == "W" && !(($2 SUBSEP $1) in seenW)) { seenW[$2 SUBSEP $1] = 1; wc[$2]++; if ($1 == me) wm[$2] = 1 }
      if ($3 == "C" && $1 == me) cm[$2] = 1
      next
    }
    $0 != "" {
      f = $0
      if (f in sm) c = "mine"
      else if ((f in wm) && sc[f] + 0 == 0 && wc[f] == 1) c = "mine"
      else if (sc[f] + 0 != 0) c = "other"
      else if ((f in wc) && !(f in wm)) c = "other"
      else if (f in cm) c = "mine"
      else c = "none"
      print f "\t" c
    }'
}

# @pure
# 역할: 임시 계획의 일이 코드를 고쳤을 때 붙일 만한 계획을 "점수 탭 이름" 줄로 낸다 — 후보 줄("이름 탭 계획 글")마다 고친 파일의 이름이 글에 나오면 3점, 말의 낱말(두 글자 이상)이 나오면 1점(같은 이름 · 낱말은 한 번만). 셋 이상의 계획에 나오는 이름 · 낱말과 어느 프로젝트에나 있는 파일 이름(CHANGELOG · README · VERSION · package.json · index 등)은 세지 않는다. 파일이 하나도 안 맞으면 낱말이 아무리 많이 맞아도 내지 않고, 4점 이상만 낸다. 후보 줄의 셋째 칸(탭 뒤)은 변경 이력에만 나온 파일 이름들이다 — 이력에는 지나간 남의 일의 파일도 쌓이므로, 말의 낱말이 둘 이상 계획 글에 나올 때(주제가 같을 때)만 센다
# 종류: 고르기/plan-record
# 예: $'p-a\t로그인 화면 login.js 를 고친다\np-b\t결제 pay.js' "src/login.js" "로그인 버튼" → $'4\tp-a'
# 예: $'p-a\t로그인 화면 login.js\np-b\t로그인 login.js' "src/login.js" "로그인 화면" → $'5\tp-a\n4\tp-b'
# 예: $'p-a\t릴리스 준비 도구 원인' "src/x.js" "릴리스 준비 도구 원인" → ""
# 예: $'p-a\t릴리스 CHANGELOG.md' "CHANGELOG.md" "릴리스" → ""
# 예: $'p-a\t릴리스 a.js\np-b\t릴리스\np-c\t릴리스' "a.js" "릴리스" → ""
# 예: $'p-a\t서버에 올리기\tlook.js view.js' $'src/look.js\nsrc/view.js' "주문 목록 새로" → ""
# 예: $'p-a\t주문 목록 그리기\tlook.js' "src/look.js" "주문 목록 고치기" → $'5\tp-a'
# 예: "" "a.js" "x" → ""
scv_pr_attach_scores() {
  local cands="${1:-}" files="${2:-}" said="${3:-}" names="" words="" list f w
  [[ -n "$cands" && -n "$files" ]] || return 0
  while IFS= read -r f; do
    f="${f##*/}"
    case "$f" in ""|CHANGELOG*|README*|VERSION*|LICENSE*|PLAN.md|TESTS.md|package.json|package-lock.json|index.*|main.*|__init__.py|Makefile|Dockerfile|.gitignore) continue ;; esac
    [[ $'\n'"$names" == *$'\n'"$f"$'\n'* ]] || names="$names$f"$'\n'
  done <<< "$files"
  [[ -n "$names" ]] || return 0
  read -r -a list <<< "${said//$'\n'/ }"
  for w in ${list[@]+"${list[@]}"}; do
    [[ "${#w}" -ge 2 ]] || continue
    [[ $'\n'"$words" == *$'\n'"$w"$'\n'* ]] || words="$words$w"$'\n'
  done
  # 이름 · 낱말마다 나온 계획을 모아, 둘 이하의 계획에만 나온 것만 센다(이름 3점 · 낱말 1점). 이름이 하나도 안 나온 계획과
  # 4점 아래는 뺀다. 계획마다 셸로 글을 훑으면 계획 수십 개에 초가 걸려 awk 한 번으로 한다
  { printf '%s\n' "$cands"; printf '\036\n'; printf '%s' "$names"; printf '\036\n'; printf '%s' "$words"; } | LC_ALL=C awk '
    # the name stands as a file name of its own, not inside a longer one (data.js does not hold a.js)
    function named(text, name,   at, before) {
      before = ""
      while ((at = index(text, name)) != 0) {
        if (at != 1) before = substr(text, at - 1, 1)
        text = substr(text, at + length(name))
        if (before !~ /[A-Za-z0-9_.-]/ && text !~ /^[A-Za-z0-9_-]/) return 1
        before = substr(name, length(name), 1)
      }
      return 0
    }
    $0 == "\036" { part++; next }
    $0 == "" { next }
    part == 0 {
      if (split($0, cell, "\t") != 1 && cell[1] != "") { slug[++n] = cell[1]; body[n] = cell[2]; past[n] = cell[3] }
      next
    }
    { worth = (part == 1) ? 3 : 1; got = 0; hit[1] = 0; hit[2] = 0
      for (i = 1; i != n + 1; i++) {
        old[i] = 0
        if (index(body[i], $0) == 0 || (part == 1 && !named(body[i], $0))) {
          if (part != 1 || !named(past[i], $0)) continue
          old[i] = 1
        }
        got++; if (got == 3) next
        hit[got] = i
      }
      for (i = 1; i != got + 1; i++) {
        k = hit[i]
        if (old[k]) { aged[k] += worth; continue }
        score[k] += worth
        if (part == 1) byname[k] = 1; else topic[k]++
      }
    }
    END {
      for (i = 1; i != n + 1; i++) {
        if (aged[i] + 0 != 0 && topic[i] + 0 !~ /^[01]$/) { score[i] += aged[i]; byname[i] = 1 }
        if ((i in byname) && score[i] !~ /^[0-3]$/) { printf "%s%s\t%s", sep, score[i], slug[i]; sep = "\n" }
      }
    }'
}

# @pure
# 역할: "점수 탭 이름" 줄에서 붙일 계획 하나를 정한다 — 점수가 가장 높은 것이 하나뿐이면 그 이름, 1등이 둘 이상이거나 줄이 없으면 빈 글(확실하지 않으면 남의 계획에 붙이지 않는다)
# 종류: 판정/plan-record
# 예: $'4\tp-a\n7\tp-b' → "p-b"
# 예: $'5\tp-a\n5\tp-b' → ""
# 예: $'5\tp-a\n5\tp-b\n6\tp-c' → "p-c"
# 예: "" → ""
scv_pr_attach() {
  local rows="${1:-}" n slug best="" top=0
  while IFS=$'\t' read -r n slug; do
    [[ "$n" =~ ^[0-9]{1,6}$ && -n "$slug" ]] || continue
    if [[ "$n" -gt "$top" ]]; then top="$n"; best="$slug"; elif [[ "$n" -eq "$top" ]]; then best=""; fi
  done <<< "$rows"
  printf '%s' "$best"
}

# @pure
# 역할: 자동 계획 글의 제목과 목표를 실제 한 일로 바꾼다 — 앞머리의 title · 큰 제목 · Goals 아래 줄들만 바꾸고 단계와 변경 이력은 그대로 둔다. 제목이나 목표를 빈 글로 주면 그쪽은 그대로
# 종류: 변환/plan-record
# 예: $'---\ntitle: 옛\n---\n# 옛\n- **Goals**\n  - 옛\n- **Non-Goals**\n  - x' "새 이름" $'하나\n둘' → $'---\ntitle: 새 이름\n---\n# 새 이름\n- **Goals**\n  - 하나\n  - 둘\n- **Non-Goals**\n  - x'
# 예: $'# 옛\n- **Goals**\n  - 옛' "" "" → $'# 옛\n- **Goals**\n  - 옛'
# 예: $'- **Goals**\n  - 옛\n\n## 변경 이력\n- **Goals**\n  - 이력' "" "새" → $'- **Goals**\n  - 새\n\n## 변경 이력\n- **Goals**\n  - 이력'
scv_pr_shape() {
  local text="${1:-}" title="${2:-}" goals="${3:-}" line g out="" first=1 skip="" titled="" headed="" aimed=""
  title="${title//$'\n'/ }"
  while IFS= read -r line; do
    if [[ -n "$skip" ]]; then
      [[ "$line" != "  "* ]] || continue
      skip=""
    fi
    if [[ -n "$title" && -z "$titled" && "$line" == "title: "* ]]; then line="title: $title"; titled=1
    elif [[ -n "$title" && -z "$headed" && "$line" == "# "* ]]; then line="# $title"; headed=1
    elif [[ -n "$goals" && -z "$aimed" && "$line" == "- **Goals**"* ]]; then
      skip=1; aimed=1
      while IFS= read -r g; do [[ -z "$g" ]] || line="$line"$'\n'"  - $g"; done <<< "$goals"
    fi
    if [[ -n "$first" ]]; then out="$line"; first=""; else out="$out"$'\n'"$line"; fi
  done <<< "$text"
  printf '%s' "$out"
}

# @pure
# 역할: 자동 계획의 일을 마친 에이전트에게, 제목 · 목표 · 단계를 실제 한 일로 고쳐 쓰라고 돌려줄 글을 만든다 — 에이전트나 계획 이름이 없으면 빈 글. 받는 값은 에이전트 · 계획 · 명령(record.sh)의 자리 · 프로젝트 폴더
# 종류: 조립/plan-record
# 예: A1 "" "/x/record.sh" "/w" → ""
# 예: "" p "/x/record.sh" "/w" → ""
scv_pr_shape_text() {
  local agent="${1:-}" plan="${2:-}" cmd="${3:-}" home="${4:-}"
  [[ -n "$agent" && -n "$plan" ]] || return 0
  printf '%s\n' "[SCV 자동 계획 다듬기] 계획 $plan 은 받은 첫마디로 저절로 만든 것이다. 계획 글을 읽고, 제목 · 목표 · 단계를 실제 한 일로 고쳐 쓴 뒤 끝낸다:"
  printf '%s\n' "(cd \"$home\" && bash \"$cmd\" shape --agent $agent $plan --title \"무엇을 하는 일인지\" --goal \"이룬 것이나 이루려는 것 한 줄\" --step \"done|한 일 한 줄\")"
  printf '%s' "--goal 과 --step 은 여러 번 쓴다. 목표는 준 것으로 모두 바뀌므로 아직 맞는 옛 목표도 함께 적는다. 단계는 글이 같으면 상태만 바뀌고 새 글이면 뒤에 붙는다. 상태는 done · doing(할 일이 남음) · blocked · review(사람의 확인이 꼭 있어야 끝나는 일) 가운데 사실대로 고른다. 지난번에 고쳐 쓴 그대로가 맞으면 --same 만 붙인다."
}

# @pure
# 역할: 스크립트가 자동으로 만드는 정식 계획 글을 만든다 — 앞머리에 origin: auto, 제목은 받은 말 앞 40자. 손으로 쓰는 계획이 아니므로 검토 표시는 없다
# 종류: 조립/plan-record
# 예: "" 2026-12-22 "x" → ""
scv_pr_auto_plan() {
  local slug="${1:-}" day="${2:-}" said="${3:-}" title
  [[ -n "$slug" && -n "$day" ]] || return 0
  said="${said//$'\n'/ }"; said="${said//$'\t'/ }"
  title="${said:0:40}"; [[ -n "$title" ]] || title="자동 계획"
  printf -- '---\ntitle: %s\nslug: %s\nauthor: auto\ncreated_at: %s\nstatus: draft\nkind: feature\nlang: korean\norigin: auto\nraw_sources: []\nrefs: []\n---\n\n' "$title" "$slug" "$day"
  printf -- '# %s\n\n## Summary\n\n임시 계획의 일이 코드를 고쳐 스크립트가 자동으로 만든 계획이다. 받은 말: %s\n\n## Goals / Non-Goals\n\n- **Goals**\n  - %s\n- **Non-Goals**\n  - (자동 계획 — 사람이 다듬을 때 적는다)\n\n## 변경 이력\n\n## Links\n' "$title" "${said:0:200}" "$title"
}
