#!/usr/bin/env bash
# test-clipboard.sh — 글 · 이미지 · 영상 여러 개를 클립보드에 한 번에 올리는 명령(scripts/clipboard.sh)을 본다.
#
# 계획 20261218-wookiya1364-agent-screen-control-clipboard 의 TESTS.md T10 · T11 · T13 (· T12).
# 순수 단계(항목 가르기 · JXA 글)는 맥 · 리눅스 둘 다. JXA 문법 검사는 맥에서만(osacompile — 실행하지 않는다).
# T12(실제 클립보드에 올림)는 사람의 클립보드를 덮으므로 SCV_CLIP_REAL=1 일 때만 돈다.
set -uo pipefail

CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../scripts/lib/clipboard.sh
source "$CORE/scripts/lib/clipboard.sh"
CLIP="$CORE/scripts/clipboard.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-clip.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
T=$'\t'
fail=0
ok() { echo "ok $1"; }
bad() { echo "✖ $1${2:+ — $2}" >&2; fail=1; }
eq() { [[ "$2" == "$3" ]] && ok "$1" || bad "$1" "기대 [$2] 받음 [$3]"; }
has() { [[ "$3" == *"$2"* ]] && ok "$1" || bad "$1" "[$2] 없음"; }

# T10 — 항목 가르기: 순서 그대로, 확장자 대소문자 무관
eq "T10 글 · 이미지 · 영상 · 파일 네 줄" "text${T}안녕"$'\n'"image${T}a.png"$'\n'"video${T}b.MOV"$'\n'"file${T}c.pdf" \
  "$(scv_clip_items --text "안녕" a.png b.MOV c.pdf)"
eq "T10 대문자 확장자 이미지" image "$(scv_clip_kind "/x/Y.JPEG")"
eq "T10 확장자 없음은 파일" file "$(scv_clip_kind "/x.d/noext")"
eq "T10 인자 없음 → 빈 글" "" "$(scv_clip_items)"

# T11 — JXA 글 모양
J="$(scv_clip_jxa "$(scv_clip_items --text $'따옴표 "a" 와\n줄바꿈 \\ 역슬래시' /tmp/x.png /tmp/y.mov)")"
has "T11 clearContents 는 괄호 없이" "p.clearContents;" "$J"
eq "T11 clearContents() 는 없다" 0 "$(grep -c 'clearContents()' <<<"$J")"
has "T11 배열은 \$([ 로 넘긴다" 'p.writeObjects($([' "$J"
has "T11 글은 NSString" '$.NSString.alloc.initWithUTF8String("따옴표 \"a\" 와\n줄바꿈 \\ 역슬래시")' "$J"
has "T11 파일은 파일 주소" '$.NSURL.fileURLWithPath("/tmp/y.mov")' "$J"
eq "T11 항목 없음 → 빈 글" "" "$(scv_clip_jxa "")"
if [[ "$(uname -s)" == "Darwin" ]]; then
  osacompile -l JavaScript -o "$WORK/t11.scpt" -e "$J" >/dev/null 2>&1 \
    && ok "T11 JXA 문법 검사 통과(osacompile, 실행하지 않음)" || bad "T11 JXA 문법 검사" "$(osacompile -l JavaScript -o "$WORK/t11.scpt" -e "$J" 2>&1 | head -2)"
fi

# T13 — 없는 파일 · macOS 가 아닌 곳 · 인자 없음
printf 'x' > "$WORK/a.png"
O="$(bash "$CLIP" --text hi "$WORK/없는.png" 2>&1)"; rc=$?
eq "T13 없는 파일 → 종료 1" 1 "$rc"; has "T13 없는 파일 이름을 댄다" "없는.png" "$O"
mkdir -p "$WORK/bin"; printf '#!/bin/sh\necho Linux\n' > "$WORK/bin/uname"
printf '#!/bin/sh\necho called > "%s/osa-called"\n' "$WORK" > "$WORK/bin/osascript"; chmod +x "$WORK/bin/uname" "$WORK/bin/osascript"
O="$(PATH="$WORK/bin:$PATH" bash "$CLIP" --text hi "$WORK/a.png" 2>&1)"; rc=$?
eq "T13 macOS 가 아님 → 종료 2" 2 "$rc"; has "T13 macOS 전용 한 줄" "macOS 전용" "$O"
[[ ! -e "$WORK/osa-called" ]] && ok "T13 macOS 가 아니면 osascript 를 부르지 않는다" || bad "T13 osascript 가 불렸다"
bash "$CLIP" >/dev/null 2>&1; eq "T13 인자 없음 → 종료 2" 2 "$?"
O="$(bash "$CLIP" --print --text hi "$WORK/a.png")"
has "T13 --print 는 올리지 않고 JXA 만 보인다(절대 경로)" "fileURLWithPath(\"$WORK/a.png\")" "$O"

# T12 — 실제 클립보드에 세 항목(맥, SCV_CLIP_REAL=1 일 때만 — 사람의 클립보드를 덮는다)
if [[ "${SCV_CLIP_REAL:-0}" == 1 && "$(uname -s)" == "Darwin" ]]; then
  printf 'img' > "$WORK/x.png"; printf 'vid' > "$WORK/y.mov"
  O="$(bash "$CLIP" --text "시험" "$WORK/x.png" "$WORK/y.mov" 2>&1)"; rc=$?
  eq "T12 올림 → 종료 0" 0 "$rc"; eq "T12 출력" "CLIPBOARD: 3 items" "$O"
  N="$(osascript -l JavaScript -e "ObjC.import('AppKit'); \$.NSPasteboard.generalPasteboard.pasteboardItems.count" 2>&1)"
  eq "T12 클립보드 항목 수 3" 3 "$N"
fi

exit "$fail"
