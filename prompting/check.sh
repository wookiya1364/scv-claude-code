#!/usr/bin/env bash
# check.sh — 모델별 프롬프팅 가이드 폴더가 온전한지 본다 (SCV help 가 읽는 오프라인 사본).
#
#   bash prompting/check.sh            오프라인: 색인 행마다 파일이 있고, 머리 표기(Source · Fetched · Copyright)가
#                                      색인과 맞고, 모델 id 가 겹치지 않는지
#   bash prompting/check.sh --online   위 + 각 원문 본문이 원본(.md)과 바이트 단위로 같은지 (가져온 날 기준)
# 맥·리눅스 공통. 통과하면 "OK prompting guides: <n> model id(s), <m> file(s)" 를 찍고 exit 0.
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INDEX="$DIR/INDEX.tsv"; ONLINE=0; [[ "${1:-}" == "--online" ]] && ONLINE=1
fail=0; ids=" "; files=" "; nid=0; nfile=0
err() { echo "✖ $*" >&2; fail=1; }
[[ -f "$INDEX" ]] || { err "no INDEX.tsv"; exit 1; }
HOLDER="$(awk -F'\t' '$1=="@holder"{print $2; exit}' "$INDEX")"
[[ -n "$HOLDER" ]] || err "INDEX.tsv has no @holder row"
REFRESH="$(awk -F'\t' '$1=="@refresh"{print $2; exit}' "$INDEX")"
[[ -n "$REFRESH" && -f "$DIR/$REFRESH" ]] || err "INDEX.tsv @refresh missing or points at no file"
while IFS=$'\t' read -r mid key file url fetched || [[ -n "$mid" ]]; do
  [[ -z "$mid" || "$mid" == \#* || "$mid" == @* ]] && continue
  [[ -n "$key" && -n "$file" && -n "$url" && "$fetched" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || { err "bad row: $mid"; continue; }
  if [[ "$mid" != "*" ]]; then
    [[ "$ids" == *" $mid "* ]] && err "duplicate model id: $mid"
    ids+="$mid "; nid=$((nid + 1))
  fi
  [[ "$file" == */* || "$file" == .* ]] && { err "file must be a plain name in this folder: $file"; continue; }
  [[ -f "$DIR/$file" ]] || { err "missing file: $file"; continue; }
  [[ "$files" == *" $file "* ]] && continue
  files+="$file "; nfile=$((nfile + 1))
  grep -qxF "Source: $url" <<<"$(head -n 6 "$DIR/$file")" || err "$file: Source line does not match the index"
  grep -qxF "Fetched: $fetched" <<<"$(head -n 6 "$DIR/$file")" || err "$file: Fetched line does not match the index ($fetched)"
  grep -q "^Copyright: $HOLDER\. Verbatim copy" <<<"$(head -n 6 "$DIR/$file")" || err "$file: Copyright line missing"
  if (( ONLINE )); then
    start="$(grep -n '^-->$' "$DIR/$file" | head -1 | cut -d: -f1)"
    tmpl="$(mktemp)"; tmpr="$(mktemp)"
    tail -n +$((start + 2)) "$DIR/$file" > "$tmpl"
    if curl -fsSL --max-time 60 "$url" -o "$tmpr"; then
      cmp -s "$tmpl" "$tmpr" || err "$file: body differs from the source today (run $REFRESH)"
    else
      err "$file: could not fetch $url"
    fi
    rm -f "$tmpl" "$tmpr"
  fi
done < "$INDEX"
# 코어 0.88.0+ — 요구 항목 목록(checklist-<키>.tsv)은 없다: 다시 쓰는 법은 원문만 정한다. 남아 있으면 지우라고 알린다.
for _cl in "$DIR"/checklist-*.tsv; do [[ -e "$_cl" ]] && err "leftover requirement list: $(basename "$_cl") (core 0.88.0 no longer reads it — delete it)"; done
# 코어 0.89.0+ — 권장 effort 표(EFFORT.tsv, 있을 때만): 모델 id 가 색인에 있고, 값이 다섯 낱말 중 하나이며, 근거 문장이
# 출처 파일(이 폴더의 가이드 사본)에 글자 그대로 있는지. 표의 값과 문장이 공식 가이드에서 왔다는 증거다.
neff=0
if [[ -f "$DIR/EFFORT.tsv" ]]; then
  eseen=" "
  while IFS=$'\t' read -r emid erec econd equote esrc eextra || [[ -n "$emid" ]]; do
    [[ -z "$emid" || "$emid" == \#* ]] && continue
    [[ -n "$erec" && -n "$econd" && -n "$equote" && -n "$esrc" && -z "${eextra:-}" ]] || { err "EFFORT.tsv: bad row: $emid"; continue; }
    [[ "$ids" == *" $emid "* ]] || err "EFFORT.tsv: $emid is not a model id in INDEX.tsv"
    [[ "$eseen" == *" $emid "* ]] && err "EFFORT.tsv: duplicate model id: $emid"; eseen+="$emid "
    case "$erec" in low|medium|high|xhigh|max) ;; *) err "EFFORT.tsv: $emid: '$erec' is not an effort level" ;; esac
    [[ "$esrc" == */* || "$esrc" == .* ]] && { err "EFFORT.tsv: $emid: source must be a plain file name in this folder"; continue; }
    [[ "$files" == *" $esrc "* && -f "$DIR/$esrc" ]] || { err "EFFORT.tsv: $emid: source $esrc is not a guide in INDEX.tsv"; continue; }
    grep -qF -- "$equote" "$DIR/$esrc" || err "EFFORT.tsv: $emid: the sentence is not verbatim in $esrc"
    neff=$((neff + 1))
  done < "$DIR/EFFORT.tsv"
fi
# 발췌본은 원문에서 기계적으로 뽑은 것이어야 한다(손으로 고친 발췌 금지)
bash "$DIR/excerpt.sh" --check >/dev/null || err "excerpts are stale or broken (run excerpt.sh)"
(( fail )) && exit 1
echo "OK prompting guides: $nid model id(s), $nfile file(s)$( (( neff > 0 )) && echo ", $neff effort row(s)")$( (( ONLINE )) && echo ', bodies match the source')"
