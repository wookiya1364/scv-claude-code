#!/usr/bin/env bash
# lib/clipboard.sh — 글 · 이미지 · 영상 여러 개를 macOS 클립보드에 한 번에 올리는 일의 순수 단계.
# 계획 20261218-wookiya1364-agent-screen-control-clipboard. 실행(osascript)은 scripts/clipboard.sh 가 한다.
#
#   scv_clip_items <인자…>   → "종류<탭>값" 줄들 (text | image | video | file)
#   scv_clip_jxa   <항목 줄들> → NSPasteboard writeObjects 를 한 번 부르는 JXA 글
# shellcheck source=text.sh
source "$(dirname "${BASH_SOURCE[0]}")/text.sh"

# @pure
# 역할: 파일 이름의 확장자로 클립보드 항목의 종류를 가른다 — 대소문자를 가리지 않는다
# 종류: 판정/clipboard
# 예: "a.png" → "image"
# 예: "b.MOV" → "video"
# 예: "c.pdf" → "file"
# 예: "noext" → "file"
scv_clip_kind() {
  local name="${1:-}" ext
  ext="${name##*/}"
  [[ "$ext" == *.* ]] || { printf 'file'; return 0; }
  ext="$(scv_lower "${ext##*.}")"
  case "$ext" in
    png|jpg|jpeg|gif|webp|heic|heif|tif|tiff|bmp) printf 'image' ;;
    mov|mp4|m4v|webm|avi|mkv) printf 'video' ;;
    *) printf 'file' ;;
  esac
}

# @pure
# 역할: 값을 항목 한 줄에 담을 수 있게 바꾼다 — 역슬래시 · 줄바꿈 · 탭 · CR 을 \\ · \n · \t · \r 로(JavaScript 문자열과 같은 표기)
# 종류: 변환/clipboard
# 예: 'a\b' → 'a\\b'
# 예: $'x\ny' → 'x\ny'
scv_clip_esc() {
  local s="${1:-}"
  s="${s//\\/\\\\}"
  s="${s//$'\n'/\\n}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\t'/\\t}"
  printf '%s' "$s"
}

# @pure
# 역할: 명령 인자를 클립보드 항목 줄로 바꾼다 — "--text 글" 은 글 항목, 그 밖은 파일 경로(확장자로 종류). 순서를 지키고, 값의 줄바꿈 · 탭 · 역슬래시는 한 줄 표기로 바꾼다
# 종류: 변환/clipboard
# 예: "--text" "안녕" "a.png" "b.MOV" "c.pdf" → $'text\t안녕\nimage\ta.png\nvideo\tb.MOV\nfile\tc.pdf'
# 예: "--text" $'두\n줄' → $'text\t두\\n줄'
# 예: → ""
scv_clip_items() {
  local out="" line
  while [[ $# -gt 0 ]]; do
    if [[ "$1" == "--text" ]]; then
      line="text"$'\t'"$(scv_clip_esc "${2:-}")"
      shift; [[ $# -gt 0 ]] && shift
    else
      line="$(scv_clip_kind "$1")"$'\t'"$(scv_clip_esc "$1")"
      shift
    fi
    out+="${out:+$'\n'}$line"
  done
  printf '%s' "$out"
}

# @pure
# 역할: 항목 줄들로 클립보드에 한 번에 올리는 JXA 글을 만든다 — 값은 이미 한 줄 표기라 큰따옴표만 더 막는다. 글은 NSString, 파일은 파일 주소(NSURL). clearContents 는 괄호 없이, 배열은 $([...]) 로 넘긴다. 항목이 없으면 빈 글
# 종류: 조립/clipboard
# 예: $'text\thi\nimage\t/a.png' → $'ObjC.import(\'AppKit\');\nvar p = $.NSPasteboard.generalPasteboard;\np.clearContents;\nvar ok = p.writeObjects($([\n  $.NSString.alloc.initWithUTF8String("hi"),\n  $.NSURL.fileURLWithPath("/a.png")\n]));\nok ? \'ok\' : \'fail\';'
# 예: "" → ""
scv_clip_jxa() {
  local rows="${1:-}" line kind val objs=""
  [[ -n "$rows" ]] || return 0
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    kind="${line%%$'\t'*}"; val="${line#*$'\t'}"; val="${val//\"/\\\"}"
    if [[ "$kind" == "text" ]]; then
      objs+="${objs:+,$'\n'}  \$.NSString.alloc.initWithUTF8String(\"$val\")"
    else
      objs+="${objs:+,$'\n'}  \$.NSURL.fileURLWithPath(\"$val\")"
    fi
  done <<< "$rows"
  printf '%s\n' "ObjC.import('AppKit');"
  printf '%s\n' "var p = \$.NSPasteboard.generalPasteboard;"
  printf '%s\n' "p.clearContents;"
  printf '%s\n' "var ok = p.writeObjects(\$(["
  printf '%s\n' "$objs"
  printf '%s\n' "]));"
  printf '%s' "ok ? 'ok' : 'fail';"
}
