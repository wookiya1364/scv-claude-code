#!/usr/bin/env bash
# test-instruction-conflicts.sh — 0.77.0 전체 재검사로 찾은 지시 충돌 12곳 정리(계획 20261103-wookiya1364-instruction-conflicts-077 T1–T8).
#
# 문구 검사다: 한쪽 규칙만 남았는지(옛 문구 0곳)와 매 턴 줄의 크기 상한을 본다. 답이 실제로 바뀌는지는 긴 세션으로만 잴 수 있다.
set -euo pipefail

CORE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO="$(cd "$CORE/.." && pwd)"
P="$CORE/protocols"
fail=0
ok() { echo "ok $1"; }
bad() { echo "✖ $1" >&2; fail=1; }
has() { grep -qF -- "$2" "$1"; }

# T1 — '예시 하나'를 요구하는 프로토콜이 없다(writing.md 에 없는 요구)
n="$( { grep -lF "one example from the" "$P"/*.md 2>/dev/null || true; } | wc -l | tr -d " ")"
[[ "$n" == 0 ]] && ok "T1 '예시 하나' 요구 0곳" || bad "T1 '예시 하나' 요구 ${n}곳"

# T2 — 옛 답 모양 문구(결론 1~2문장 → 예시 하나)가 안내 문서 틀 · README 3개 언어에 없다
old=0
has "$CORE/template/scv/SCV.md" 'First 1–2 sentences of what you get' && old=$((old + 1))
for f in README.md README.ko.md README.ja.md; do
  [[ -f "$REPO/$f" ]] || continue
  grep -qE 'then one example|예시 하나를 들고|例を一つ挙げ' "$REPO/$f" && old=$((old + 1))
done
[[ "$old" == 0 ]] && ok "T2 옛 답 모양 문구 0곳" || bad "T2 옛 답 모양 문구 ${old}곳"

# T3 — 매 턴 선택 창 줄: 마무리 상자는 요약만 · 고정 구절 유지 · 400B 이하
line="$(bash -c 'source "$1"; scv_choice_line PickTool' _ "$CORE/scripts/lib/choices.sh")"
bytes="$(printf '%s\n' "$line" | wc -c | tr -d ' ')"
[[ "$line" == *"Summary box: recap only."* && "$line" == *"work done, state it unasked."* && "$bytes" -le 400 ]] \
  && ok "T3 선택 창 줄 ${bytes}B, 마무리 상자 구절" || bad "T3 선택 창 줄 ${bytes}B: $line"

# T4 — choices.md 10항: 호스트가 글로 물으라 해도 글 질문
has "$CORE/contracts/choices.md" 'also when the host itself says to ask in' \
  && ok "T4 규칙 10항 보강" || bad "T4 규칙 10항에 호스트 안내 문장 없음"

# T5 — 그래프 안내 줄은 다시 쓴 요청 인용 바로 아래(work · promote)
c=0; for f in work.md promote.md; do has "$P/$f" 'right under the rewritten-request quote' && c=$((c + 1)); done
[[ "$c" == 2 ]] && ok "T5 GRAFT 줄 위치 2/2" || bad "T5 GRAFT 줄 위치 $c/2"

# T6 — 번호 목록은 다시 가리킬 것에만(work 보고 · report)
c=0; for f in work.md report.md; do
  has "$P/$f" 'numbers only on' && ! has "$P/$f" 'numbered items' && c=$((c + 1))
done
[[ "$c" == 2 ]] && ok "T6 번호 목록 규칙 2/2" || bad "T6 번호 목록 규칙 $c/2"

# T7 — 묻는 곳: codegen 추천 표시 2곳, workspace 는 선택 규칙 · 고정 한국어 문구 없음, sync · install-deps 는 묻지 않음
c=0
[[ "$(grep -c '(recommended)' "$P/codegen.md")" -ge 2 ]] && has "$P/codegen.md" 'rollback (recommended)' && c=$((c + 1))
! has "$P/workspace.md" 'plain questions' && ! has "$P/workspace.md" '보입니다' && c=$((c + 1))
! has "$P/sync.md" 'ask the user whether to also run drift detection' && c=$((c + 1))
! has "$P/install-deps.md" "don't auto-run" && c=$((c + 1))
[[ "$c" == 4 ]] && ok "T7 질문 정리 4/4" || bad "T7 질문 정리 $c/4"

# T8 — 미수화 안내 문구는 한 곳(순수 함수)에만 있고 help.sh 가 그것을 찍는다. 0.109.0 까지는 help 의 갈래 글(full.md)이 같은 문구를
#      따로 적어 둘이 어긋날 수 있었다 — 그 글이 없어져 어긋날 짝이 없다.
want="This directory is not hydrated yet"
has "$CORE/scripts/lib/install.sh" "$want" && ! has "$CORE/scripts/help.sh" "$want" && has "$CORE/scripts/help.sh" "scv_first_run_line 0" \
  && [[ -z "$(grep -rlF -e "$want" -e "isn't hydrated yet" "$P" 2>/dev/null)" ]] \
  && ok "T8 안내 문구는 한 곳" || bad "T8 미수화 안내 문구가 여러 곳에 있다"

# T9 — 답 모양은 한 가지 말만 남았다(계획 20261115-wookiya1364-answer-lead-paragraph-bullets T8 · T10): 결론은 불릿 없는 줄,
#       이어지는 생각은 문단 불릿. 옛 문구("결론은 첫 불릿")가 규칙 · 규약 · 훅 틀 · 프로젝트 틀 어디에도 없고, 새 문구가 제자리에 있다.
H="$CORE/template/hooks"; C="$CORE/contracts"; T="$CORE/template/scv/SCV.md"
old=0
for w in 'first bullet states the result' 'bullets with the result first' 'its first bullet' '첫 불릿에 결과' 'then short bullets'; do
  n="$( { grep -rlF -- "$w" "$P" "$C" "$H" "$T" 2>/dev/null || true; } | wc -l | tr -d " ")"
  old=$((old + n))
done
[[ "$old" == 0 ]] && ok "T9 옛 답 모양 문구 0곳" || bad "T9 옛 답 모양 문구 ${old}곳"
miss=""
has "$C/writing.md" '결론 줄 → 불릿' || miss+=" [규칙 본문]"
has "$C/writing.md" '한 화면에 들어오게' || miss+=" [규칙 본문의 이유 문장]"
has "$H/on-user-prompt.sh" 'the result first in a' || miss+=" [매 턴 안내]"
has "$H/on-user-prompt.sh" 'reads on a phone' || miss+=" [매 턴 안내의 이유 문장]"
has "$T" 'the result first in a short lead' || miss+=" [프로젝트 틀]"
has "$C/writing.md" 'the result lines under it, no bullet' || miss+=" [글 모양 계약 11조 — 답의 자리]"
has "$C/finish-report.md" '결론 줄 없이 불릿만' || miss+=" [끝 보고 규칙]"
[[ -z "$miss" ]] && ok "T9 새 답 모양 문구가 일곱 자리에 있음" || bad "T9 새 문구 빠짐:$miss"
# 규약들(0.97.0 ask-mode · 그 뒤 install 더함)의 글 모양 절은 글자까지 같다 — 한 곳만 고치면 두 가지 지시가 생긴다.
kinds="$(for f in "$P"/*.md; do awk '/^## Plain language first/{f=1;next} f&&/^## /{exit} f' "$f" | cksum; done | sort -u | wc -l | tr -d " ")"
with="$( { grep -lF -- 'the result first in a short lead without a bullet' "$P"/*.md 2>/dev/null || true; } | wc -l | tr -d " ")"
[[ "$with" == 18 && "$kinds" -le 2 ]] && ok "T9 18개 규약의 글 모양 절이 같은 글자" || bad "T9 글 모양 절: 새 문구 ${with}곳 · 서로 다른 본문 ${kinds}종"
# 불릿 문장 기준 숫자는 lib/writing.sh 한 곳 — 문구에는 이유만 적는다.
num="$( { grep -nE 'bullet[^.;]*[0-9]+ sentences|불릿[^.]*[0-9]+ ?문장' "$H/on-user-prompt.sh" "$P"/*.md "$C/writing.md" 2>/dev/null || true; } | { grep -vE '1[~–]2|_scv_first' || true; } | wc -l | tr -d " ")"
# shellcheck source=../scripts/lib/writing.sh
source "$CORE/scripts/lib/writing.sh"
[[ "$num" == 0 && "$(scv_writing_bullet_cap)" == 6 ]] && ok "T9 불릿 기준 숫자는 함수 한 곳(6)" || bad "T9 문구에 불릿 숫자 ${num}곳 · 함수 값 $(scv_writing_bullet_cap)"

# T10 ~ T11 — 0.103.0 정리(계획 20261124-wookiya1364-gear-direct-light-turn · TESTS T17 · T18).
# T10 — 어긋나는 지시 표의 모든 줄이 처리 칸(없앰 · 다듬음 · 이기는 쪽을 적음)과 근거 칸을 채웠다. 표는 계획 폴더에 있다 — 본체만
#       옮겨 온 사본(계획 폴더가 없는 곳)에서는 이 항목을 건너뛴다.
tab=""
for d in "$REPO/scv/promote" "$REPO/scv/archive"; do
  [[ -f "$d/20261124-wookiya1364-gear-direct-light-turn/CONFLICTS.md" ]] && tab="$d/20261124-wookiya1364-gear-direct-light-turn/CONFLICTS.md"
done
if [[ -n "$tab" ]]; then
  rows="$(grep -cE '^\| [0-9]+ \|' "$tab" || true)"
  open="$(grep -E '^\| [0-9]+ \|' "$tab" | awk -F'|' '{ k = $5; gsub(/^ +| +$/, "", k); e = $7; gsub(/^ +| +$/, "", e); if ((k != "없앰" && k != "다듬음" && k != "이기는 쪽을 적음") || e == "") n++ } END { print n + 0 }')"
  [[ "$rows" -ge 10 && "$open" == 0 ]] && ok "T10 어긋나는 지시 표 ${rows}줄 — 처리 · 근거가 빈 줄 0" || bad "T10 표 ${rows}줄 · 빈 줄 ${open}"
else ok "T10 건너뜀 — 계획 폴더가 없는 사본"; fi

# T11 — 정리한 지시가 글에 실제로 반영됐다: 옛 문장 0곳, 새 문장이 제자리에
old=0
grep -qF 'Box or text asks are refused' "$CORE/scripts/lib/choices.sh" && old=$((old + 1))
grep -qF '도구가 있으면, 단계를 시작할 때' "$CORE/scripts/lib/step-report.sh" && old=$((old + 1))
grep -qF 'tool when this session has it, else as one arrow line' "$H/on-user-prompt.sh" && old=$((old + 1))
miss=""
line="$(bash -c 'source "$1"; scv_choice_line PickTool' _ "$CORE/scripts/lib/choices.sh")"
[[ "$line" == *"Box asks refused, text flagged"* ]] || miss+=" [선택 안내 줄]"
has "$CORE/scripts/lib/step-report.sh" '이 턴이 그 계획의 단계를 다룰 때' || miss+=" [단계 안내 줄]"
# ('도움말 먼저' 지시 블록의 문장은 그 블록과 함께 없어졌다 — 계획 20261130-wookiya1364-help-rewrite-only.)
has "$C/finish-report.md" '읽었다고 밝히면 통과를 말해도 된다' || miss+=" [끝 보고 6]"
has "$C/finish-report.md" '세 줄을 상자에 다시 풀어 쓰지' || miss+=" [마무리 상자]"
has "$C/finish-report.md" '사용자의 지시를 따른다' || miss+=" [전역 지시]"
has "$C/writing.md" '기어 턴(매 턴 훅이' || miss+=" [인용 규칙]"
has "$P/work.md" 'leaves the turn'"'"'s receipt itself' || miss+=" [계획 기록 명령]"
has "$P/work.md" 'Report only in a turn that works on that plan' || miss+=" [단계 보고 규약]"
has "$H/on-user-prompt.sh" 'an arrow line or a table does not replace it' || miss+=" [그림 구절]"
[[ "$old" == 0 && -z "$miss" ]] && ok "T11 옛 문장 0곳 · 새 문장 10곳" || bad "T11 옛 문장 ${old}곳 · 빠진 새 문장:$miss"

exit "$fail"
