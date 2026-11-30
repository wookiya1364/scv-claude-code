# Contract — 글 모양 (writing)

사용자가 읽는 글(답 · 보고 · 계획서 · README · PR 본문)을 덜 헤매게 쓰는 규칙. 이 문서가 그 요구의 **유일한** 본문이다
(`scv/SCV.md` Top-level rules 4조). 숫자(표 칸 · 문단 길이)는 `core/scripts/lib/writing.sh` 한 곳에만 있다.

왜: 글쓰기 글 네 편(Pragmatic Engineer "Becoming a Better Writer", GeekNews 24348 · 7042 · 36367)과 댓글에서 추린 것을 사용자가
고른 결과다(2026-11-02, 계획 `20261102-wookiya1364-writing-guidance`). 사용자가 휴대폰에서 줄글 표를 읽지 못한 일이 계기다. 1~4조는 줄글 · 낯선 말 때문에 답을 빨리
이해하지 못한다는 사용자 요구로 바꿨다(2026-11-02, 계획 `20261102-wookiya1364-answer-bullets`). 1 · 2조는 한 번 더 바꿨다
(2026-11-15, 계획 `20261115-wookiya1364-answer-lead-paragraph-bullets`): 불릿마다 한 가지씩만 쓰면 이어진 이유의 이음말이 빠지고,
이 모델의 공식 가이드도 이어지는 생각은 문단으로 쓰라고 한다 — 사용자가 견본을 보고 골랐다.

## 규칙

1. **답 모양은 굵은 주제 → 결론 줄 → 불릿.** 주제마다 굵은 줄 하나, 그 아래 불릿 없는 줄로 결론을 짧게 먼저(두괄식 —
   문장 수를 세지 않는다), 그 아래 불릿이 풀이다.
   - 이어지는 생각은 문단 불릿: 이유가 이어지는 생각("A 라서 B, 그래서 C")은 불릿 하나에 문단으로 이어 쓴다 — 한 가지씩
     끊으면 이음말이 빠져 읽는 사람이 다시 이어야 한다. 사용자가 휴대폰으로 읽으니 문단은 한 화면에 들어오게 짧게 쓴다.
   - 따로인 항목은 짧은 불릿: 서로 따로인 항목(상태 목록 · 남은 일 · 확인 범위)은 불릿마다 한 가지씩 쓴다. 그런 항목만
     있는 주제는 결론 줄 없이 불릿만 둔다. 불릿 수에는 상한이 없다.
   - 불릿 밖 줄글 문단은 결론 줄처럼 짧게 쓴다. 문장 수 · 길이를 숫자로 세지 않는다 — 숫자로 박은 길이 규칙은 글을
     뚝뚝 끊는다(Fable 5.2 가이드, 2026-11-20 사용자 결정). 풀 문제가 있으면 결론 줄 다음에 해결책 표
     (`contracts/rewrite-principle.md`)를 두고, 표 아래 메모는 불릿으로 쓴다.
   - 예: `**README 검사**` → `세 저장소 모두 통과함.` → `- 문단 기준이 글자 수로 바뀜. 그래서 한글 판은 절반 값으로 봄.`
2. **결론 줄과 불릿은 개조식으로 끝낸다.** 한국어는 '~함 · ~임'(예: "통과함", "남은 일 없음"). '~습니다 · ~해요'로 끝내지 않는다.
   질문만 예외 — "이대로 쓸까요?"
3. **쉬운 말, 사용자의 말.** 잘 안 쓰는 단어와 그 단어들을 이은 말을 피하고, 사용자가 쓴 말을 그대로 쓴다.
   새 말이 꼭 필요하면 처음 나온 줄에서 풀어 쓴다(예: "회귀 시험 — 예전 계획의 시험을 다시 돌리는 것").
   앞 턴을 읽어야만 뜻이 통하는 이름은 쓰지 않는다.
4. **다시 쓴 요청은 답 맨 위.** 등록한 턴은 `> **다시 쓴 요청**: …` 인용이 답의 첫 줄이다(`protocols/help/prompt-refine.md`).
   짧은 답에서도 인용은 줄이지 않는다 — 요청을 어떻게 읽었는지 사용자가 확인하는 자리다. 기어 턴(매 턴 훅이
   `[SCV 기어 턴]` 안내를 실은 턴)은 등록도 인용도 없다(0.103.0+).
5. **굵게는 줄 머리에만.** 문장 가운데를 굵게 하지 않는다 — 굵게 할 말을 줄 앞으로 옮긴다.
6. **번호 목록.** 번호는 답장에서 가리킬 것(고칠 곳 · 남은 일 · 고를 대상)에만 매겨 "2번"처럼 부를 수 있게 한다.
   그 밖의 나열은 불릿(`-`). 상태 보고는 항목 표, 풀 문제는 해결책 표(`contracts/rewrite-principle.md`).
7. **남은 일에는 맡은 사람.** 끝에 남은 일을 적으면 줄마다 누가 할지 붙인다(예: "1. 휴대폰에서 확인 — 사용자").
8. **제목이 내용을 말한다.** "서론 · 개요" 같은 자리 제목 대신 요지를 쓴다. 도구가 읽는 고정 제목(계획서의 Summary ·
   Guardrails …)은 그대로 두고, 바로 아래 첫 줄에 요지를 한 줄로 쓴다.
9. **표 칸은 짧은 구절.** 칸에 문장을 넣지 않는다 — 자세한 말은 표 아래나 링크로. README 는 검사가 막는다
   (`scv_writing_limits` — 휴대폰 한 줄 · 한 화면 기준).
10. **글 대신 그림.** 흐름 · 구조 · 수치 비교를 설명할 때는 그림을 먼저 보여 준다 — 순서나 갈래는 흐름도, 무엇 안에 무엇이
    있는지는 구성 그림, 전후나 여러 항목의 숫자는 차트. 이 세션에 그림 도구(호스트 프로필 `SCV_DRAW_TOOL`)가 있으면 그 도구로
    그린다 — 화살표 한 줄과 표는 그 도구를 대신하지 못한다(0.103.0+: 규칙이 실린 실제 세션 22턴에서 그림 도구는 2턴뿐이고 표 11턴 ·
    화살표 줄 5턴으로 갈음했다). 그림 도구가 없는 세션에서만 화살표 한 줄(`읽기 → 나누기 → 쓰기`)과 짧은 표로 대신한다. 그림은 작게 — 한 장에 한 가지 — 그리고 그림에
    있는 내용을 글로 다시 적지 않는다. 짧은 답 · 한 줄 답은 글 그대로다(2026-11-24 사용자 결정: 그림이 글보다 훨씬 빨리 이해됨).
11. **답의 자리 여섯 — 질문이 부르는 자리만 쓴다.** 1 · 2조가 결론(굵은 주제와 결론 줄)을 다스리고, 이 조는 그 뒤를 다스린다.
    아래 본문은 도움말 규약의 "Answer shape" 절에 있던 글 그대로다(0.109.0 까지 — 도움말이 모델별 재작성만 하게 되면서 여기로
    옮겼다, 계획 `20261130-wookiya1364-help-rewrite-only`). 문장마다 시험(`core/tests/test-help-shape.sh`)이 잠그므로 영어 그대로 둔다.

    Rule 1 governs the lead — the bold topic and its result lines. This part governs everything after the lead.
    Six slots form a vocabulary, not a form: use only the slots the question calls for, never adds a slot to look
    complete; they appear in this order:

    1. **Lead** — a bold topic line and the result lines under it, no bullet. The only slot every answer has.
    2. **Surprises** — unexpected facts that bear on a decision, each marked `(confirmed)`.
    3. **Item table** — `item | now (confirmed) | change | size`, one row per item raised; `now`
       reads `none` — that is a fact, not an empty table. A problem to solve uses the solution table of
       `contracts/rewrite-principle.md` instead.
    4. **Detail** — a short subsection per `large` item only.
    5. **Cross-cutting** — a few bullets for what spans the items: speed, cost, operations.
    6. **Decisions** — `# | question | my recommendation`; the user can answer by number. The
       recommendation column is never omitted. When the host names a choice tool, ask each decision through it
       instead, recommended option first (`core/contracts/choices.md`).

    Which slots: a one-word acknowledgement → Lead only; a fresh idea with no code behind it → Lead, Item table (`now` = none), Decisions if any;
    a search of past work → Lead, then the records found; a diagnosis → Lead, the diagnosis, one next
    action; several items checked against code → all six.

    - **Facts and estimates never mix.** Verified facts carry `(confirmed)`; the rest is an estimate.
    - **Dependent questions vs independent decisions.** When the next question depends on this
      answer, ask that one question and stop. When several decisions are independent of each other, put them in one Decisions table, a recommendation on every
      row — with a choice tool, one call of up to four questions.
    - **One shape per answer.** The lead, the slots the question calls for, then either one
      dependent question or one Decisions table — never both. Ask one question per turn when the next depends on this answer.
    - **Speak in the user's words — never coin a label.** The slot names are for you, not for the user; they never appear in an answer.
      Call things in plain words and reuse the user's own word; if a term is unavoidable, define it in the same sentence with an example, then stop using it.

## 검사

답이 끝날 때 종료 훅이 답 골격을 본다(`lib/help-state.sh scv_answer_lint`) — 벗어나면 다음 턴에 한 줄로 알리고 규칙 전문을 다시 싣는다.
다시 쓴 요청이 맨 위가 아님 · '~습니다' 불릿 · '~습니다' 결론 줄 · 첫 내용의 코드값 · 결정표 추천 빈칸.
문장 수 · 불릿 길이는 세지 않는다(0.96.0+). 불릿에 이어 쓴 줄은 그 불릿의 글로 센다.
낯선 말(3조)과, 이어지는 생각인지 따로인 항목인지(1조)는 기계로 판별할 수 없어 지시로만 둔다.
글 대신 그림(10조)은 따로 본다(`scv_hs_picture_due` — 끄기: 설정 `SCV_PICTURE_NOTICE=off`, 답 모양 검사를 끄면 함께 꺼진다): 번호 순서가 4줄 이상이거나 화살표
한 개짜리 줄이 3줄 이상인 답에 그림 도구 호출도, 화살표가 둘 이상인 한 줄도, 표도 없으면 다음 턴에 알림 한 줄을 싣는다 —
규약은 다시 싣지 않는다.

## 다른 곳에 있는 짝

- 통과 기준에는 값이나 정확한 문구를 쓴다(예: "4초", "`OK readme` 출력") — work 머리말이 값 없는 기준을 `TESTS_VAGUE:` 로 경고한다.
- 처음 실물을 보이며 묻는 말은 결과에서 볼 곳을 짚는다 — `contracts/show-real.md` 2.
- 계획서는 쓰기 전에 개요를 확인받는다 — `protocols/promote.md` Step 4.5. 그 확인이 폴더 승인이라 묻는 횟수는 늘지 않는다.
