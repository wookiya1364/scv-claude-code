<div align="center">

<img src="assets/scv-circle.png" width="160" height="160" alt="SCV mascot" />

<h1>SCV</h1>

<p><b>Standard · Cowork · Verify</b></p>

<p><b>팀을 위한 Claude Code 플러그인.<br>
모든 변경은 계획과 테스트와 함께 나가고 — 테스트는 영원히 돕니다.</b></p>

<p>
<a href="https://github.com/wookiya1364/scv-claude-code/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/wookiya1364/scv-claude-code?label=release&color=blue&cacheSeconds=300" /></a>
<img alt="License" src="https://img.shields.io/badge/license-MIT-green" />
<img alt="Claude Code plugin" src="https://img.shields.io/badge/Claude%20Code-plugin-D97757" />
<img alt="i18n" src="https://img.shields.io/badge/i18n-EN_·_KO_·_JA-purple" />
</p>

<img src="assets/scv-demo.gif" width="720" alt="SCV 30초 워크스루" />

</div>

---

> **Languages**: [English](./README.md) · 한국어 · [日本語](./README.ja.md)

## SCV가 뭔가요

변경 얘기를 꺼내면 → SCV가 실행 가능한 테스트가 딸린 계획으로 다듬고 →
구현하고 → 증적을 PR에 붙이고 → 계획을 아카이브합니다. 아카이브된 테스트는
전부 회귀 스위트에 쌓여 이후 모든 변경을 검사합니다. 6개월 뒤, 아무도
기억 못 하는 테스트가 고장을 잡아냅니다.

## 설치

```bash
/plugin marketplace add https://github.com/wookiya1364/scv-claude-code
/plugin install scv@scv-claude-code
```

- **macOS**: `brew install bash` 한 번 (SCV 스크립트는 bash 4+ 필요; 시스템 bash는 그대로).
- **Linux / WSL**: 할 것 없음. **Windows 네이티브**: 미지원 — WSL 또는 Git Bash.
- 권장 CLI: `git`, `curl`, `jq`, `gh` (또는 `glab`). 없으면 SCV가 알려줍니다.

**업데이트**는 명령 하나로 합니다 — 터미널 세션에서도 클로드 앱에서도 됩니다:

```bash
/scv:update
```

SCV 와 설치된 SCV 모드를 모두 올리고, 앞뒤 버전을 알려 줍니다. 올라간 버전은 새 세션을 열면
적용됩니다. 업데이트 뒤 각 프로젝트는 첫 액션에서 SCV 파일을 스스로 갱신하고, 갱신했다고 말해 줍니다.
"SCV 가 최신이야?"처럼 묻기만 하면 확인만 하고 아무것도 바꾸지 않습니다.
(터미널 세션에서는 기본 명령 두 개로도 됩니다: `/plugin marketplace update scv-claude-code` 다음 `/reload-plugins`.)

SCV 모드는 SCV 에 덧붙이는 작은 플러그인입니다 — 지금은 데스크톱 앱의 SCV 창
[`scv-dashboard`](#대시보드) 하나가 있습니다. `/scv:mods` 가 업데이트하고 목록을 보여 주고,
`/scv:mods-install` · `/scv:mods-remove` 는 하나를 골라 설치 · 삭제합니다. 인자는 없습니다.

## 쓰는 법

**그냥 말 걸면 됩니다.** 외울 명령이 없습니다 — SCV가 대화에 스스로 끼어듭니다:

```text
나:   결제 화면에 환불 버튼 넣고 싶어.
SCV:  (대화 모드 진입 — 목표 / 범위 / 인수 기준을 묻고,
       충분해지면 계획과 테스트 초안을 제안)
```

만들고 싶은 걸 말하면 계획으로 다듬어 주고, 다음에 뭘 할지 물으면 프로젝트를
진단하고, "작년에 환불 어떻게 처리했었지?"라고 물으면 지난 작업을 찾습니다 —
제목만이 아니라 계획 본문, 테스트, 결정, 대화까지 훑습니다. `/scv:help`는 같은
일을 명시적으로 하는 입구이고, `scv/scv_settings.json`의 `SCV_ALWAYS_ON=off`가
명령 전용 동작으로 되돌립니다.

SCV는 매 턴 이런 일도 합니다:

- **쉬운 말로 답합니다** — 한두 문장의 결론이 먼저, 그다음 예시 하나, 코드 값은
  물어볼 때만 (`SCV_PLAIN_LANGUAGE`);
- **모델 회사가 권하는 방식으로 모델에 요청합니다** — 쓰고 있는 모델의 공식
  프롬프팅 가이드를 싣고, 요청을 그 가이드가 말하는 대로 다시 써서 답 맨 위에
  인용합니다. 이번 턴이 등록되기 전에는 파일을 쓰지
  않습니다 (`SCV_MODEL_PROMPTING`);
- **하던 곳에서 이어 갑니다** — `/clear`, 압축, 재개 뒤에 진행 중인 계획, 최근
  결정, 미결 항목, 진행 중인 대화를 다시 실어 줍니다 (`SCV_RESUME_RECAP`);
- **실제로 돌려 보여 줍니다** — 결과물이 바뀌는 턴이면 처음 돌아가는 순간 가장
  작은 것을 실제로 실행해 그 결과(명령 출력 · 화면 · 함수 결과)를 그대로 보이고,
  계속할지 고칠지를 선택 창으로 묻습니다. 바뀌는 것이 없으면 "결과물 변화 없음"이라고
  적고 묻지 않습니다 (`SCV_SHOW_REAL`);
- **확인한 것과 못 한 것을 가릅니다** — 도구를 쓴 턴의 끝 보고에 확인한 것 · 확인 못 한
  것 · 대신 정한 것을 따로 적습니다 (`SCV_FINISH_REPORT`);
- **물을 자리를 고를 수 있습니다** — 처음(요구 · 계획 개요)과 끝(검증), 되돌릴 수 없는
  일 앞에서만 묻게 하면, 나머지는 추천대로 정하고 끝 보고에 남깁니다
  (`/scv:ask-mode`, `SCV_ASK_MODE`);
- **시안 여러 개 중에서 고릅니다** — 켜면 계획을 구현할 때 시안을 여러 개(기본 3개)
  나란히 만들고, 계획의 확인으로 거른 뒤 한 장에 모아 보입니다. 끝에서 하나를
  고릅니다. 토큰은 시안 수만큼 더 씁니다. 기본은 꺼짐
  (`SCV_VARIANTS`, `SCV_VARIANT_COUNT`);
- **반복을 알아챕니다** — 비슷한 요청이 되풀이되면 기어(다시 쓰는 작업 단위)로 만들지
  묻고, 맞는 기어가 이미 있으면 알려 줍니다 (`/scv:gear`, `SCV_GEAR_DETECT`);
- **정한 말로 말합니다** — 낱말 사전에 적어 둔 피할 말을, 그 활용까지 정한 말로 바꿔
  씁니다 (`/scv:words`, `SCV_WORDS`).

대화 뒤에서는 루프 하나가 모든 것을 돌립니다:

```mermaid
%%{init: {'theme':'base', 'themeVariables': {'primaryColor':'#1e1e1e','primaryTextColor':'#fff','primaryBorderColor':'#9096a8','lineColor':'#e7e9f0','secondaryColor':'#2d2d2d','tertiaryColor':'#1e1e1e','background':'#171922','edgeLabelBackground':'#171922'}}}%%
flowchart LR
  Raw["scv/raw/<br>자료"]
  Promote["계획 + 테스트<br>(scv/promote/)"]
  Work["구현<br>+ 테스트 실행"]
  Archive["scv/archive/"]
  Regression["회귀<br>(아카이브된 테스트 전부)"]

  Raw -->|"대화"| Promote
  Promote --> Work
  Work -->|"테스트 통과 + 승인"| Archive
  Archive --> Regression
  Regression -.->|"다음 변경의 안전망"| Promote

  classDef key fill:#FFE082,stroke:#F57C00,stroke-width:2px,color:#000
  class Promote,Regression key
```

<img src="assets/the-loop.gif" width="720" alt="SCV 루프 애니메이션" />

## 대시보드

Claude 데스크톱 앱에서는 채팅 옆에 **SCV 창**이 열립니다. 계획이 어디까지 왔는지,
Claude 가 지금 무엇을 하는지, 무엇이 나를 기다리는지를 대화를 읽지 않고 봅니다.
창은 별도 모드 `scv-dashboard` 입니다.

<p align="center"><img src="docs/images/dashboard.png" width="380" alt="SCV 창 위쪽: 버전 · 폴더 · 브랜치 · 컨텍스트 · 사용 한도 · 자동 비우기 · 언어, 결정마다 물어보기와 시안 고르기 스위치, 기어, 지금 하는 계획" /> <img src="docs/images/dashboard-plan.png" width="380" alt="SCV 창 아래쪽: 계획의 단계 흐름, 갤러리, 낱말 사전" /></p>

**설치** — 인자 없이 치고, 목록에서 `scv-dashboard` 를 고릅니다:

```bash
/scv:mods-install
```

그다음 새 세션을 열거나 `/reload-plugins` 를 칩니다. 셸에서는
`claude plugin install scv-dashboard --marketplace wookiya1364/scv-mods`,
데스크톱 앱에서는 입력창 옆 **+** → Plugins → Add marketplace 에
`wookiya1364/scv-mods` 를 넣어도 됩니다. 업데이트는 `/scv:update` 가 SCV 와 함께 올립니다.

**쓰는 법** — 창은 세션을 열면 스스로 열립니다. 닫았으면 `/scv-dashboard` 로 다시 엽니다.

| 보고 싶은 것 · 하고 싶은 일 | 창에서 |
|---|---|
| 어디까지 왔나 | 맨 위 한 줄 요약 · 단계 흐름 |
| 다음에 할 일 | 버튼을 누르면 명령이 입력창에 |
| 단계가 한 일 | 단계를 누름 — 그림 · 영상 증거 |
| Claude 가 지금 하는 일 | 도구 · 걸린 시간 · 뒤에서 도는 일 |
| 나를 기다리는 것 | 답 · 허락 · 실패한 시험 카드와 알림 |
| 남은 여유 | 컨텍스트 · 사용 한도 |
| 기어 돌리기 | 기어 줄의 [실행] — 모델을 거치지 않음 |
| 결정마다 물어보기 · 시안 여러 개 | 한 칸의 스위치 둘 |
| 긴 대화 줄이기 | 기준(%)을 넘으면 자동으로 비움 |
| 낱말 사전 | 넣기 · 고치기 · 지우기 |
| 언어 | 한국어 · English · 日本語 · 직접 적기 |
| 브랜치 바꾸기 | 브랜치 이름을 누름 |
| 다른 컴퓨터에서 보기 | `/scv-mirror <주소>` |

- 창은 데스크톱 앱에서 연 세션에만 그려집니다. 터미널과 원격 화면(claude.ai · 휴대폰)에는
  창이 없습니다 — 다른 컴퓨터에서는 그 컴퓨터의 앱에서 `/scv-mirror` 로 봅니다.
- 대화를 자동으로 비운 뒤에는 직전 대화와 할 일 목록을 다시 보여 줍니다.
- 기능 전체 · 거울 쓰는 법 · 판별 바뀐 내용:
  [scv-mods](https://github.com/wookiya1364/scv-mods#readme).

## 얻는 것

| 팀의 문제 | SCV가 하는 일 | 어디서 |
|---|---|---|
| AI 변경을 직접 돌려 봐야 믿는다 | PR에 테스트 영상이 붙는다 | `/scv:work` |
| 티켓 · PR · 채팅 설명이 제각각 | 계획서 하나에서 PR · 보고를 만든다 | `PLAN.md` |
| 결정이 세션과 함께 사라진다 | 결정 기록에 자동으로 남는다 | `scv/DECISIONS.md` |
| 옛 기능이 소리 없이 깨진다 | 지난 계획의 테스트를 다시 돌린다 | `/scv:regression` |
| 계획서가 글자 벽이다 | 번호 붙은 그림 한 장 | `/scv:deck` · `FEATURE_ARCHITECTURE.md` |
| 어디까지 닿을지 모른다 | 함께 바뀌는 파일을 보인다 | `SCV_GRAPH` · `SCV_GRAFT` |
| 같은 함수를 또 만든다 | 함수 사전에서 먼저 찾는다 | [순수함수 사전](vendor/scv-core/core/contracts/purity.md) |
| 결과가 하나뿐이라 비교할 수 없다 | 시안 여러 개를 만들어 고르게 한다 | `SCV_VARIANTS` |
| 과정이 잘 도는지 모른다 | 되돌린 비율 · 답을 기다린 시간 · 쌓인 계획 | `/scv:status` · `metrics.sh` |

## 설정

파일 하나: `scv/scv_settings.json` — 모든 키가 기본값·설명(`_doc`)과 함께
자동 생성되므로, 열어보면 뭘 설정할 수 있는지 다 보입니다. 비밀(토큰, 채널
ID)은 git 무시되는 별도 파일로 갑니다. `.env`는 읽지도 쓰지도 않습니다.

| 키 | 기본 | 하는 일 |
|---|---|---|
| `SCV_ALWAYS_ON` | `on` | 일반 대화에도 SCV가 끼어듦; `off` = 명령 전용 |
| `SCV_PLAIN_LANGUAGE` | `on` | 쉬운말 우선 답 모양(+매 턴 알림); `off`로 끔 |
| `SCV_MODEL_PROMPTING` | `on` | 모델별 프롬프팅: 모델의 가이드를 읽고 매 요청을 비교 · 등록 |
| `SCV_RESUME_RECAP` | `on` | `/clear` · 압축 · 재개 뒤 진행 상황을 다시 실음 |
| `SCV_SHOW_REAL` | `on` | 결과물이 바뀌면 가장 작은 것을 실제로 돌려 결과를 보임; `off`면 끔 |
| `SCV_FINISH_REPORT` | `on` | 끝 보고에 확인한 것 · 못 한 것 · 대신 정한 것을 적음 |
| `SCV_ASK_MODE` | `ends` | `ends` 처음과 끝에만 묻기 · `every` 결정마다 묻기 |
| `SCV_VARIANTS` | `off` | `on` 이면 계획을 시안 여러 개로 구현해 하나를 고름 |
| `SCV_VARIANT_COUNT` | `3` | 시안 개수(2~10) |
| `SCV_GEAR_DETECT` | `on` | 되풀이되는 요청을 알아채 기어를 권함 |
| `SCV_WORDS` | `on` | 낱말 사전의 피할 말을 정한 말로 바꿔 씀 |
| `SCV_CATALOG_SOURCE` | `on` | 코드 주석을 순수 함수 사전으로 옮기고 새 주석을 막음 |
| `SCV_BACKGROUND_FIRST` | `on` | 오래 도는 일은 뒤에서 돌리게 함 |
| `SCV_DELEGATE_EFFORT` | `off` | 깊은 질문을 배경 조사 담당에게 넘김; 보고서는 `scv/raw/`에 |
| `SCV_LANG` | 자동 | 출력 언어: `english` · `korean` · `japanese` |
| `NOTIFIER_PROVIDER` | 꺼짐 | 팀 보고 채널: `slack` 또는 `discord` |

나머지 키와 기본값:
[`scv_settings.example.json`](vendor/scv-core/core/template/scv/scv_settings.example.json).
스크립트로 쓰면 비밀이 알맞은 파일로 저절로 갈라집니다:

```bash
CORE="$HOME/.claude/plugins/cache/scv-claude-code/scv/<version>/vendor/scv-core/core"
bash "$CORE/scripts/settings-set.sh" NOTIFIER_PROVIDER=slack
bash "$CORE/scripts/settings-set.sh" SLACK_BOT_TOKEN=xoxb-...   # → 비밀 파일
bash "$CORE/scripts/metrics.sh"                                 # 과정 숫자
bash "$CORE/scripts/metrics.sh" --signals                       # 신호 세 줄
```

## 명령 참조

이 표는 몰라도 됩니다 — 대화가 알아서 라우팅합니다. 명시적으로 쓰고 싶을 때:

| 명령 | 하는 일 |
|---|---|
| `/scv:help` | 프로젝트 진단 · 아이디어 다듬기 · 지난 작업 찾기 |
| `/scv:status` | 진행 중인 것: raw 변화, 활성 계획, 에픽, handoff |
| `/scv:promote` | 자료 → 계획 폴더 (`PLAN.md` + `TESTS.md` + 다이어그램) |
| `/scv:work <slug>` | 구현 · 테스트 · 아카이브 · 증적 붙은 PR |
| `/scv:codegen <slug>` | TDD-first 변형: 테스트가 코드를 이끈다, Red → Green |
| `/scv:regression` | 아카이브된 모든 계획의 테스트를 하나의 스위트로 실행 |
| `/scv:deck [<md>]` | 계획 → 번호식 화면설계서; 마크다운 → 기획서 · 슬라이드 |
| `/scv:report` | 페이즈 결과를 Slack/Discord에 증적과 함께 보고 |
| `/scv:sync` | SCV 템플릿 갱신 + 코드↔계획 드리프트 감지 |
| `/scv:routine [<name>]` | 파일 하나짜리 유지보수 루틴 실행 |
| `/scv:workspace` · `/scv:handoff` | 멀티레포: 우산 구성 · 타 저장소 작업 선언 |
| `/scv:update` · `/scv:set-models` · `/scv:install-deps` | 플러그인 · 모드 업데이트 · 모델 정책 · CLI 의존성 |
| `/scv:mods` · `/scv:mods-install` · `/scv:mods-remove` | SCV 모드 업데이트 + 목록 · 하나 설치 · 하나 삭제 |
| `/scv:ask-mode` | 처음과 끝에만 묻기 ↔ 매번 묻기 |
| `/scv:catalog-source` | 코드 주석 없이 순수 함수 사전이 원본 |
| `/scv:gear` | 기어 실행 · 만들기 — `scv/gears/` 의 재사용 작업 단위 |
| `/scv:words` | 낱말 사전 — 피할 말과 그 활용을 정한 말로 바꿔 말하기 |
| `/scv:install` | 이 프로젝트에 SCV 를 한 번에 설치하기 |

## 가드레일

워크플로를 정직하게 지키는 세 겹:

- **세션 안**: `PreToolUse` 가드가 손으로 만든 계획 파일과 `scv/` 밖 쓰기를
  거부합니다 — 세션에서 SCV 액션이 한 번이라도 돌기 전까지 (`/scv:status`면
  충분). 내부 오류에는 열리는 쪽으로, SCV 미도입 프로젝트에서는 무반응.
  끄기: 프로세스 환경변수 `SCV_GUARD=off`.
- **매 턴**: 이번 턴의 다시 쓴 요청이 등록되기 전까지 파일
  쓰기를 기다리게 하고, 다시 쓴 요청 없이 끝나는 턴은 그것을 더하도록 한 번
  멈춥니다 (`SCV_MODEL_PROMPTING=off`면 둘 다 꺼짐).
- **머지 시점**: CI 게이트가 아카이브된 계획 없는 코드 변경 PR을 거부하고
  (`[no-plan: <이유>]`로 예외 선언), 손으로 다시 쓴 벤더 코어를 거부합니다
  (`[manual-vendor: <이유>]`).

계약: [`vendor/scv-core/core/contracts/guard.md`](vendor/scv-core/core/contracts/guard.md).

## 멀티레포

기본은 단일 저장소. FE/BE/서비스로 갈라진 시스템은 우산 하나 아래 묶을 수
있습니다: `/scv:workspace`로 만들거나 합류하고, `/scv:handoff`로 "저 저장소의
대응 작업이 필요하다"를 상대가 보게 될 곳에 선언합니다. 연결을 끊으면 이주
없이 단독 동작으로 돌아갑니다. 모듈별 `scv/`를 둔 모노레포는 선행 인자로
모듈을 지정합니다: `/scv:status FE`.

## 철학 — Standard · Cowork · Verify

- **Standard**: 표준은 워크플로이지 스냅샷 문서가 아니다. 결정은 낡아가는 문서가 아니라 추가 전용 로그에 남는다.
- **Cowork**: 계획은 대화에서 나오고 절마다 승인받는다 — 모델의 짐작이 아니라 당신이 말한 것.
- **Verify**: 테스트는 실행 가능하고, 아카이브된 테스트는 영원히 돈다. 실패는 명시적으로 분류한다 — 조용히 건너뛰는 일은 없다.

<details>
<summary><b>참고 — 도입 후 프로젝트 구조</b></summary>

```
my-project/
├── CLAUDE.md              # 당신 것 — SCV는 건드리지 않음
├── scv/                   # SCV 소유는 전부 이 아래
│   ├── SCV.md PROMOTE.md REPORTING.md
│   ├── DECISIONS.md       # 추가 전용 결정 로그
│   ├── conversations/     # 계획이 된 대화 (커밋됨)
│   ├── journal/           # 모든 프롬프트, 훅이 기록 (기본 gitignore)
│   ├── promote/  archive/  raw/  routines/
│   ├── scv_settings.json         # 설정 (자동 생성, 커밋됨)
│   └── scv_settings.secret.json  # 토큰 (자동 생성, git 무시)
└── .gitignore             # SCV 규칙이 append됨
```

도입은 비파괴적입니다: 기존 루트 파일은 그대로, SCV가 더하는 건 `scv/` 폴더
하나와 `.gitignore` 몇 줄뿐. 이 저장소의 `demo/`는 README GIF 제작용으로,
플러그인 사용자는 필요 없습니다.

</details>

## 아키텍처

공유 동작은 체크섬·버전 고정된
[scv-core](https://github.com/wookiya1364/scv-core) 릴리스를 플러그인 안에
벤더링한 것에서 옵니다 — 런타임에 아무것도 내려받지 않습니다.

이 저장소는 Claude Code 어댑터입니다:

- 슬래시 명령, 훅 등록, 설치/업데이트 UX
- 배경 조사 에이전트
- `prompting/` 아래의 모델 프롬프팅 가이드 — 공식 가이드 원문 그대로; 사본마다
  출처 · 날짜 · 저작권 줄이 있는지 CI가 검사

훅이 하는 일:

- 훅 stdout이 매 턴 라우팅, 프로젝트 진단, 프롬프팅 블록, 쉬운말 알림을
  전달합니다.
- 세션 시작 훅이 재개 요약을 다시 싣습니다.
- 종료 훅이 답 모양과 이번 턴의 등록을 검사합니다.
- 저널 훅은 기록 전에 레댁션을 거쳐 대화를 남깁니다.

조각들이 맞물리는 모양 — Core는 호스트마다의 플러그인에 벤더링되고, 플러그인의
최신 릴리스를 설치하며, 모드는 별도 마켓플레이스에서 옵니다:

```mermaid
%%{init: {'theme':'base', 'themeVariables': {'primaryColor':'#1e1e1e','primaryTextColor':'#fff','primaryBorderColor':'#9096a8','lineColor':'#e7e9f0','secondaryColor':'#2d2d2d','tertiaryColor':'#1e1e1e','background':'#171922','edgeLabelBackground':'#171922'}}}%%
flowchart TB
  Core["SCV Core<br>(scv-core)"]
  Claude["Claude Code 플러그인<br>(scv-claude-code)"]
  Codex["Codex 플러그인<br>(scv-codex)"]
  Core -->|"벤더링, 버전 고정"| Claude
  Core -->|"벤더링, 버전 고정"| Codex
  Claude -->|"최신 릴리스<br>/scv:update"| You["내 Claude Code"]
  Mods["SCV 모드 마켓플레이스 (scv-mods)<br>예: scv-dashboard — SCV 패널"]
  Mods -->|"/scv:mods-install"| You

  classDef key fill:#FFE082,stroke:#F57C00,stroke-width:2px,color:#000
  class Core,Claude key
```

<img src="assets/architecture.gif" width="720" alt="SCV 구조 애니메이션" />

## 기여

PR 전에 `tests/run-dry.sh`. 작업 브랜치는 `main` 으로 바로 합칩니다. 합쳐도
릴리스는 나가지 않습니다 — 릴리스는 Core 싣기와 함께, 또는
`gh workflow run release.yml` 로 나갑니다. [docs/RELEASING.md](docs/RELEASING.md) 참조.
변경 이력은 [releases](https://github.com/wookiya1364/scv-claude-code/releases)에.

---

**License**: [MIT](./LICENSE) © 2026 wookiya1364
