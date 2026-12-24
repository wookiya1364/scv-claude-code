#!/usr/bin/env bash
# file-hashes.sh — 여러 파일의 지문(SHA-256)을 프로그램 한 번으로 낸다.
#
# 왜 한 번인가: 파일마다 프로그램을 띄우면 파일 수만큼 느려진다. 본체 490개의 목록 하나를 만드는 데 프로그램이 2천 번쯤 떴고,
# 바쁜 컴퓨터에서는 본체를 한 번 싣는 데 57초가 걸렸다(2026-12-24).
#
# 지문을 내지 못한 파일이 하나라도 있으면 그 이름을 말하고 실패한다. 빈 지문이 섞이면 그럴듯한 틀린 값이 그대로 나간다.

# 이름들 · \036 한 글자 줄 · 프로그램이 낸 줄들을 받는다. 이름에 역슬래시가 있으면 GNU 도구는 줄 앞에 역슬래시를 붙이고
# 이름의 역슬래시를 겹쳐 적는다 — single 이 겹친 것을 하나로 되돌린다.
_SCV_FH_AWK_MATCH='function single(s,   o, k) { while ((k = index(s, "\\\\")) > 0) { o = o substr(s, 1, k); s = substr(s, k + 2) } return o s }
  !rows && $0 == "\036" { rows = 1; next }
  !rows { name[++n] = $0; next }
  { row[++r] = $0 }
  END {
    for (i = 1; i <= n; i++) {
      k = index(row[i], " "); value[i] = substr(row[i], 1, k - 1); seen = substr(row[i], k + 1)
      if (substr(value[i], 1, 1) == "\\") { value[i] = substr(value[i], 2); seen = single(seen) }
      if (value[i] !~ ("^[" chars "]+$") || (width > 0 && length(value[i]) != width) || \
          (seen != name[i] && seen != " " name[i] && seen != "*" name[i])) { print name[i]; exit 1 }
    }
    for (i = 1; i <= n; i++) print value[i] "  " name[i]
  }'

# @deterministic
# 역할: 프로그램이 낸 "값 이름" 줄들이 이름 목록과 차례까지 하나씩 맞는지 보고 "값  이름" 줄로 낸다 — 줄이 빠졌거나 값의 글자 · 길이가 다르면 처음 어긋난 이름만 내고 1
# 종류: 지문
# 예: $'a b\nc' $'11  a b\n22 *c' 0-9 → $'11  a b\n22  c'
# 예: $'a\nb\nc' $'11  a\n33  c' 0-9 → "b" [1]
# 예: $'a\nb' $'  a\n22  b' 0-9 → "a" [1]
# 예: $'a\nb' $'f1  a\ne  b' 0-9a-f 2 → "b" [1]
# 예: 'a\b' '\11  a\\b' 0-9 → '11  a\b'
# 예: "" "" 0-9 → ""
scv_rows_match() { # 이름들 · 줄들 · 값에 올 수 있는 글자 · [값의 길이]
  [[ -n "${1:-}" ]] || return 0
  printf '%s\n\036\n%s\n' "$1" "${2:-}" | LC_ALL=C awk -v chars="${3:-}" -v width="${4:-0}" "$_SCV_FH_AWK_MATCH"
}

# @effect scv_sha256_tool
# 이유: 이 컴퓨터에 있는 지문 프로그램의 이름을 낸다 — 둘은 같은 꼴의 줄을 낸다. 둘 다 없으면 말하고 1
scv_sha256_tool() {
  if command -v sha256sum >/dev/null 2>&1; then echo "sha256sum"
  elif command -v shasum >/dev/null 2>&1; then echo "shasum -a 256"
  else echo "sha256sum or shasum is required" >&2; return 1; fi
}

# @effect scv_hash_files
# 이유: 폴더 안의 파일들을 읽어 "지문  이름" 줄을 목록 차례대로 낸다 — 프로그램은 한 번만 띄운다. 하나라도 못 내면 이름을 말하고 1
scv_hash_files() { # <폴더> <이름 목록 — 줄마다 하나, 폴더 기준>
  local names="$2" tool rows out rc=0
  [[ -n "$names" ]] || return 0
  tool="$(scv_sha256_tool)" || return 1
  # shellcheck disable=SC2086
  rows="$(cd "$1" && printf '%s\n' "$names" | tr '\n' '\0' | xargs -0 $tool)" || rc=$?
  out="$(scv_rows_match "$names" "$rows" 0-9a-f 64)" || { echo "✖ no SHA-256 for: $out" >&2; return 1; }
  [[ $rc -eq 0 ]] || { echo "✖ the SHA-256 tool failed (exit $rc)" >&2; return 1; }
  printf '%s\n' "$out"
}
