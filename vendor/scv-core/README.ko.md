# SCV Core

[English](README.md) · [日本語](README.ja.md)

SCV Core는 Claude Code용 SCV와 Codex용 SCV가 함께 사용하는 호스트 중립
원본입니다. 워크플로 프로토콜, 실행 스크립트, 프로젝트 템플릿, DeckUI,
에셋, 공통 회귀 테스트를 이 저장소에서 관리합니다. 각 래퍼는 변경 불가능한
Core 릴리스를 고정하고, 검증된 호스트 프로필을 반영한 뒤 런타임별 어댑터만
추가합니다.

버전은 파일에 있으므로 이 문서는 낡지 않습니다.

| 계약 | 파일 | 의미 |
|---|---|---|
| SCV Core | [`VERSION`](VERSION) | 공통 동작과 릴리스 페이로드 |
| Core API | [`CORE_API`](CORE_API) | 래퍼와 코어의 통합 계약 |
| Template | [`TEMPLATE_VERSION`](TEMPLATE_VERSION) | hydrate되는 프로젝트 템플릿 스키마 |

가장 최근에 게시된 Core는
[릴리스 페이지](https://github.com/wookiya1364/scv-core/releases/latest)에 있습니다.
설치 가능한 플러그인은 다음 저장소에 있습니다.

- [Claude Code용 SCV](https://github.com/wookiya1364/scv-claude-code)
- [Codex용 SCV](https://github.com/wookiya1364/scv-codex)

## 구조

```mermaid
%%{init: {'theme':'base', 'themeVariables': {'primaryColor':'#1e1e1e','primaryTextColor':'#fff','primaryBorderColor':'#9096a8','lineColor':'#e7e9f0','secondaryColor':'#2d2d2d','tertiaryColor':'#1e1e1e','background':'#171922','edgeLabelBackground':'#171922'}}}%%
flowchart LR
  Core["SCV Core<br>규약 · 스크립트 · 훅 · 템플릿"]
  CC["Claude Code 래퍼<br>(/scv:…)"]
  CX["Codex 래퍼<br>($scv:…)"]
  Mods["SCV 모드 마켓<br>scv-dashboard 칸"]
  Proj["내 프로젝트<br>scv/ 계획 · 테스트 · 기록"]
  Core -->|"릴리스 tarball<br>+ SHA-256"| CC
  Core -->|"릴리스 tarball<br>+ SHA-256"| CX
  CC -->|"action:mods"| Mods
  CC -->|"로컬 실행, 런타임 네트워크 요청 없음"| Proj
  CX -->|"로컬 실행, 런타임 네트워크 요청 없음"| Proj
  classDef key fill:#FFE082,stroke:#F57C00,stroke-width:2px,color:#000
  class Core key
```

23개 SCV 액션 중 18개는 Core가 소유합니다. 설치 방식, 모델 선택, 플러그인
명령은 호스트에 종속되므로 `update`, `set-models`, `mods`,
`mods-install`, `mods-remove`는 어댑터가 소유합니다.

정규 프로토콜은
`action:<name>`과 `{{SCV_ARGS}}`를 사용하며, 실제 명령 문법과 인자 전달
방식은 검증된 호스트 프로필로만 주입됩니다. `scv/SCV.md`는 최상위 규칙과,
규칙끼리 부딪힐 때 무엇이 이기는지의 순서로 시작하며 모든 프로토콜이 이를
따릅니다.


### 액션 한눈에

| 액션 | 하는 일 | 소유 |
|---|---|---|
| `action:help` | 요청을 답하는 모델에 맞게 다시 쓰기 · 짧은 안내 | Core |
| `action:status` | 진행 중인 것: raw 변경, 계획, 에픽, 핸드오프 | Core |
| `action:promote` | 자료 → 계획 폴더(`PLAN.md` + `TESTS.md` + 그림) | Core |
| `action:work` | 구현 · 테스트 실행 · 보관 · 증적 붙은 PR | Core |
| `action:codegen` | 테스트가 먼저인 변형: Red → Green | Core |
| `action:deck` | 계획 → 번호식 화면설계서, 아무 마크다운 → 문서/슬라이드 | Core |
| `action:update` | 플러그인 업데이트 안내 | 래퍼 |
| `action:regression` | 보관된 모든 계획의 테스트를 한 묶음으로 실행 | Core |
| `action:report` | 단계 결과를 산출물과 함께 Slack/Discord 로 | Core |
| `action:sync` | SCV 템플릿 갱신 + 코드↔계획 어긋남 찾기 | Core |
| `action:install-deps` | SCV 가 쓰는 CLI 의 OS별 설치 명령 | Core |
| `action:workspace` | 여러 저장소 상위 폴더 설정 | Core |
| `action:handoff` | 다른 저장소가 해야 할 일 선언 | Core |
| `action:set-models` | 액션별 모델 정책 고르기 | 래퍼 |
| `action:routine` | 파일 하나짜리 정비 루틴 실행 | Core |
| `action:mods` | 설치된 SCV 모드 업데이트 + 목록 | 래퍼 |
| `action:mods-install` | SCV 모드 하나 설치 | 래퍼 |
| `action:mods-remove` | SCV 모드 하나 삭제 | 래퍼 |
| `action:ask-mode` | 처음과 끝에만 묻기 ↔ 매번 묻기 | Core |
| `action:catalog-source` | 코드 주석 없이 순수 함수 사전이 원본 | Core |
| `action:gear` | 기어 실행 · 만들기 — `scv/gears/` 의 재사용 작업 단위 | Core |
| `action:words` | 낱말 사전 — 피할 말과 그 활용을 정한 말로 바꿔 말하기 | Core |
| `action:install` | 첫 설치 — 프로젝트 파일 · 설정 · 언어 · 도구 점검 | Core |

### 루프

대화 뒤에서는 루프 하나가 모든 것을 돌립니다. 계획을 보관하면 그 테스트가 회귀
묶음에 들어가, 이후의 모든 변경이 지금까지의 테스트 전부로 확인됩니다.

```mermaid
%%{init: {'theme':'base', 'themeVariables': {'primaryColor':'#1e1e1e','primaryTextColor':'#fff','primaryBorderColor':'#9096a8','lineColor':'#e7e9f0','secondaryColor':'#2d2d2d','tertiaryColor':'#1e1e1e','background':'#171922','edgeLabelBackground':'#171922'}}}%%
flowchart LR
  Talk["대화<br>(그냥 말하기 — 매 턴 다시 쓰고 기록)"]
  Promote["계획 + 테스트<br>action:promote"]
  Work["구현 + 테스트 실행<br>action:work"]
  Archive["scv/archive/"]
  Regression["회귀<br>보관된 테스트 전부"]
  Talk -->|"계획 준비됨"| Promote
  Promote --> Work
  Work -->|"테스트 통과 + 승인"| Archive
  Archive --> Regression
  Regression -.->|"다음 변경의 안전망"| Promote
  classDef key fill:#FFE082,stroke:#F57C00,stroke-width:2px,color:#000
  class Promote,Regression key
```

### 매 턴

명령만이 입구가 아닙니다. 매 턴 훅이 일반 대화를 준비시킵니다(`SCV_ALWAYS_ON`,
기본 켬): 모델에게 요청을 다시 써 등록하게 하고 짧은 프로젝트 진단을 함께 실어,
모델이 상태를 다시 묻지 않고 실제 상태에서 출발하게 합니다. 그 등록이 턴의 준비
전부입니다 — help 액션은 매 턴 불리지 않고(직접 칠 때 요청을 다시 써 줍니다),
대화 기록은 턴 끝 훅이 씁니다. 규칙 글은 맥락마다 한 번 싣고, 답이 답 모양을
벗어나면 다시 싣습니다.

- **쉬운 말** — 답은 굵은 주제 줄 다음 결과가 먼저 오는 짧은 불릿으로 쓰고, 코드 값은
  물어볼 때만 보입니다(`SCV_PLAIN_LANGUAGE`).
  종료 훅이 답의 모양을 검사합니다(`SCV_ANSWER_LINT`).
- **모델별 프롬프팅** — 래퍼가 어떤 모델의 공식 프롬프팅 가이드(원문 그대로의
  오프라인 사본)를 싣고 있으면, 모델은 컨텍스트마다 한 번 그 원문을 읽고 요청을
  그 모델에 가장 알맞은 프롬프트로 다시 씁니다 — 다시 쓰는 법은 그 가이드만
  정합니다(자기 가이드가 없는 모델은 공통 가이드를 읽습니다). 매 턴 다시 쓴 요청과
  그 턴의 범위를 등록합니다. 이번 턴이 등록되기 전의 파일 쓰기는 거절되고,
  등록이나 다시 쓴 요청 인용 없이 끝나는 턴은 한 번 막힙니다
  (`SCV_MODEL_PROMPTING`).
- **재개 요약** — 압축, `/clear`, 재개 뒤에 세션 시작 훅이 진행 중인 계획,
  최근 결정, 미결 항목, 진행 중인 대화를 다시 실어 줍니다(`SCV_RESUME_RECAP`).
  기록 하나는 이름으로 펼칩니다: `core/scripts/record-read.sh --key <name>`.
  호스트의 세션 시작 훅이 필요합니다.
- **실체 보여 주기** — 결과물이 바뀌는 턴이면, 처음 돌아가는 순간 가장 작은
  것을 실제로 실행해 그 출력(명령 출력 · 화면 · 함수 호출 결과)을 그대로 보이고,
  호스트의 선택 창으로 계속할지 · 고칠 점이 있는지 묻습니다. 바뀌는 것이 없는
  턴은 그렇다고 적고 묻지 않습니다(`SCV_SHOW_REAL`,
  [규약](core/contracts/show-real.md)).
- **배경 조사** — `SCV_DELEGATE_EFFORT=on`(기본 끔)이면 깊은 질문을 배경
  조사 담당에게 넘기고, 보고서는 `scv/raw/`에 남습니다. 세션의 모델과 사고량은
  바꾸지 않습니다. 호스트의 에이전트가 필요합니다.

프로젝트 설정은 `scv/scv_settings.json`(+ git 무시되는 비밀 파일)에 있으며,
모든 키가 설명과 함께 자동 생성됩니다. 프로젝트의 `.env` 는 읽지 않습니다.
모든 키와 기본값:
[`core/template/scv/scv_settings.example.json`](core/template/scv/scv_settings.example.json).

### 계획 · 증적 · 기록

- **그림으로 보는 계획** — 모든 계획서에는 순수함수 파이프라인 절이 있고, deck
  액션은 계획의 그림 문서(`FEATURE_ARCHITECTURE.md`)를 번호식 화면설계서로
  그립니다. 큰 그림 하나에 번호를 달고, 번호마다 설명을 옆에 두고, 검증 문구
  표를 붙이며, `PLAN.md`와 `TESTS.md`는 원문 탭으로 따라옵니다.
- **순수함수 사전** — `@pure`나 `@deterministic` 표식이 달린 함수마다 역할,
  종류, 예시를 코드 옆에 적고, `core/scripts/pure-catalog.sh build`가 이를
  사전(차례 한 장과 종류별 파일)으로 만듭니다. `check`는 빈 칸, 적힌 대로
  돌지 않는 예시, 같은 입력에 같은 출력을 내는 두 함수, 낡은 사전을 거부합니다.
- **사전 재사용** — work와 codegen은 새 순수함수를 쓰기 전에 사전을 읽어, 이미 있는 함수를 다시
  만들지 않고 가져다 씁니다. `build --project`는 주석 앞머리 모양만 알고 어느
  프로젝트, 어느 언어에서든 같은 일을 합니다([순수성 계약](core/contracts/purity.md)).
- **합성 설계 체크리스트** — 순수함수가 바탕이고, 그것을 엮는 법이 속도와 메모리를
  가릅니다. 모든 계획이 합성 물음에 근거를 붙여 답하고, 보관하기 전에 쓴 코드로 다시
  답합니다. `deck`은 표가 없거나 근거가 빈 답을 경고합니다
  ([합성 계약](core/contracts/composition.md)).
- **순수함수 재기** — `core/scripts/pure-bench.sh`가 함수 하나(또는 셸 명령 하나)의
  시간 · 메모리 · GPU · 다른 프로그램을 부른 횟수와, 입력을 4배로 늘렸을 때 시간이
  몇 배가 되는지를 잽니다. 고친 함수가 일을 시작하기 전의 코드보다 느려지면 턴을
  멈추고, 실제 숫자를 보고 직접 정합니다.
- **엮음 고르기** — `core/scripts/pipe-arrange.sh`가 줄을 흘려보내는 단계 목록과
  예시 입력을 받아, 단계마다 한 번씩만 재서 더 빠른 순서를 계산합니다(순서를 전부
  돌려 보지 않습니다). 고른 순서를 한 번 돌려 답이 같은지 확인하고 표로 보여 주며,
  고를지는 직접 정합니다.
- **SCV 자체 그래프** — 문서 링크, 보관된 계획과 파일, 결정 참조, 함께 바뀌는
  파일을 promote 와 work 가 bash 와 jq 만으로 자동으로 다시 만듭니다. 설치할
  것이 없습니다(`SCV_GRAPH`). Graft 는 선택입니다. 설치돼 있으면 계획 · 구현
  머리말에 관련 코드 후보와 변경 영향 범위가 붙고(`SCV_GRAFT`), SCV 가 직접
  설치하지는 않습니다.
- **지난 작업 찾기** — 모델이 보관된 계획(`scv/archive/`)과 진행 중인 계획,
  결정 로그를 직접 봅니다. 맥락마다 한 번 싣는 규칙 글이 그렇게 시킵니다.
  찾기 명령은 없습니다.
- **결정** — `scv/DECISIONS.md`는 덧붙이기만 하는 기록이며, 계획 승인 · 보관 ·
  폐기 때와 도중에 얻은 교훈을 적습니다.
- **과정 계기판** — `core/scripts/metrics.sh`는 프로젝트의 기록(보관 색인,
  계획서, 대화, 결정)을 읽어 과정을 숫자로 보여 줍니다. 아무 파일도 쓰지
  않습니다. `--signals`는 세 줄을 냅니다 — 뒤에 다시 손본 계획의 비율(오르는지
  내리는지), 답을 기다린 시간, 열린 계획의 수. `action:status`의 끝에도 나옵니다.
- **시안 여러 개** — `SCV_VARIANTS=on`이면 `action:work`가 계획을 시안 여러
  개로 나란히 만듭니다(`SCV_VARIANT_COUNT`, 기본 3). `core/scripts/fan-out.sh`가
  시안마다 계획의 확인을 돌려 통과한 것을 한 장에 모으고, 하나를 고르면 나머지를
  버린 까닭을 결정 기록에 적습니다.
  토큰이 시안 수만큼 늘어 기본은 꺼짐입니다.
- **지휘 세션** — 뒤에서 도는 에이전트가 있는 호스트에서는 `action:work`가 계획의
  단계도, 계획이 없는 작은 일도 첫 말부터 에이전트에게 맡깁니다. 대화하는 세션은 한 줄로
  답하고 바로 풀려나, 일하는 중에 보낸 말이 일을 끊지 않습니다. 에이전트의 "끝났다"는 증거로 판정해 먼저
  보여 주고, PR · 푸시 · 릴리스 · 지우기는 사람의 허가를 기다립니다. 기본은
  켜짐이고(`SCV_LEAD=off`로 끔), 에이전트 하나에 토큰 약 7만이 듭니다.
- **증적** — PR 첨부는 파일 이름이 아니라 기록된 테스트 실행을 따르고, 브랜치당
  PR 은 하나이며, 같은 증적을 팀 채널로도 보낼 수 있습니다.

### 상태 인덱스와 DeckUI 캐시

공통 상태 인덱스는 항상 `scv/SCV.md`입니다. 이전 래퍼에서 전환하는 동안에는
`SCV.md`가 없을 때만 `CLAUDE.md` 또는 `CODEX.md`를 읽습니다. 서로 독립적인
상태 파일이 다르면 변경 작업인 sync는 아무 파일도 건드리지 않고 중단합니다.
두 래퍼는 Core가 소유하는 단일 resolver와 pointer finalizer를 사용하며,
호환 pointer는 정확한 `SCV:HOST-POINTER target=SCV.md` marker로만 판별합니다.

설치된 래퍼의 DeckUI 원본은 변경하지 않습니다. 의존성, 생성된 deck, 빌드 결과는
Core 페이로드 해시별 외부 캐시에 저장되므로 Claude Code와 Codex가 같은 런타임을
재사용하면서 어느 플러그인에도 쓰지 않습니다. 기본 사용자 캐시는
`SCV_DECK_CACHE_DIR`로 바꿀 수 있습니다.

캐시 초기화와 기존 런타임 마이그레이션은 동시에 생긴 목적지를 덮어쓰지 않고,
목적지 조상의 링크를 따라가지 않으며, 캐시와 기존 런타임 경로가 겹치면 쓰기
전에 중단합니다.
캐시 base, 페이로드 namespace, 런타임 target, lock, staging, install,
cleanup은 모두 검증된 열린 디렉터리 descriptor에 고정됩니다. 따라서 작업 중
경로나 조상이 바뀌어도 외부 경로로 쓰기·삭제가 전환되지 않고 안전하게
중단됩니다.

기존 런타임 migration은 기본적으로 strict합니다. source와 다른 cache 값이
이미 있으면 collision으로 중단합니다.

지속해서 보존되는 legacy source만
`migrate --from PATH --reuse-existing`을 명시할 수 있습니다. 모든 대상의
preflight에서 기존 destination 하나라도 source와 다르면 현재 cache 전체를
authoritative로 선택하고 legacy source 전체를 건너뜁니다. 따라서 같거나 아직
없는 항목도 복사하지 않습니다.

차이가 없으면 기존처럼 additive하게
migration하며, preflight 뒤 생긴 collision은 여전히 fail-closed입니다.
wrapper swap 뒤 제거될 수 있는 기존 vendor 복구는 반드시 strict 모드를
유지해야 합니다.

### guard와 병합 시점 게이트

Core는 이 워크플로가 지켜지는지 확인하는 장치도 함께 배포합니다. workspace
guard는 `PreToolUse` 훅으로 동작하며 두 가지를 거부합니다. 계획 파일을 새로
만드는 것과, 워크플로 디렉터리 밖에 쓰는 것입니다. 이번 세션에서 호스트가 SCV
액션이 실행 중이라고 알린 적이 있으면 예외입니다. 그 호스트 이벤트는 모델이
위조할 수 없는 유일한 신호이므로 guard는 여기에만 의존합니다.

세 번째 규칙은
이번 턴의 다시 쓴 요청이 등록되기 전까지 파일 쓰기를 거절합니다
(위의 모델별 프롬프팅). guard는 빈 payload와 JSON 리더가 없는 기계, 이 둘에서만
fail-open 해서 모든 프로젝트의 쓰기를 막는 사태를 피합니다. 반대로 영수증
저장소를 쓸 수 없을 때는 닫히는 쪽으로 실패합니다. SCV를 도입하지 않은
프로젝트에서는 아무 일도 하지 않습니다.

등록은 래퍼의 몫입니다. 래퍼가 훅
항목마다 `SCV_GUARD_MODE`를 전달하므로 스크립트 자체는 호스트를 언급하지
않습니다. 규칙은 [guard 계약](core/contracts/guard.md)에 있습니다.

훅이 볼 수 없는 부분은 병합 시점의 게이트 두 개가 담당합니다.
`core/scripts/check-provenance.sh`는 코드를 바꾸면서
`scv/archive/<slug>/PLAN.md`에 보관된 계획을 추가하지 않은 PR을 거부합니다.
문서와 워크플로 디렉터리만 바뀐 diff는 코드 변경으로 보지 않습니다.

`core/scripts/check-vendor-provenance.sh`는 sync 봇이 아닌 브랜치에서 래퍼의
`vendor/scv-core/`를 다시 쓴 PR을 거부합니다. 봇은 게시된 릴리스 아티팩트를
받아 원본 해시와 구체화된 해시를 함께 기록하지만, 손으로 복사하면 그때 작업
트리에 있던 내용이 그대로 기록됩니다.

두 게이트 모두 봇의 `chore/core-*` 브랜치는 예외로 두고, PR 제목에
`[no-plan: <이유>]`와 `[manual-vendor: <이유>]`로 예외를 선언할 수 있습니다.
이유는 필수이며, 이유 없는 marker는 거부합니다.
대상 브랜치에 따른 예외는 없습니다 — `main`으로 가는 PR도 똑같이 검사합니다.

Core 자체 CI는 provenance
게이트를 실행하고, vendor 게이트는 vendor된 Core를 가진 래퍼 저장소를 위해
배포됩니다.

세 번째 게이트는 개인정보를 지킵니다. `core/scripts/check-privacy.sh`는 커밋
메시지나 더해진 줄에 로컬 홈 경로, 세션 id나 세션 링크, 저장소 밖에 둔 비밀
목록의 낱말(`SCV_PRIVACY_TERMS`)이 있는 PR을 거부합니다. 작성자 이름과 메일은
`SCV_PRIVACY_EMAILS=on`일 때만 봅니다. Core CI는 모든 PR에서 이를 실행하고,
`tools/privacy-audit.sh`는 저장소 전체를 훑습니다.

자세한 경계는 [아키텍처](docs/architecture.md)와
[래퍼 통합](docs/wrapper-integration.md)을 참고하세요. 실제 변경을 어느
저장소에서 해야 하는지는
[Core와 Wrapper 소유권 가이드](docs/core-wrapper-ownership.ko.md)에 정리되어
있습니다.

## 검증과 테스트

```bash
bash tests/run.sh
bash core/tests/run-dry.sh
for test_file in core/tests/test-*.sh; do bash "$test_file"; done
```

`tests/run.sh`는 `tools/check-readme.sh`로 이 문서도 저장소와 대조합니다. 적힌
설정 · 액션 · 링크는 모두 실제로 있어야 하고, 세 언어판은 같아야 합니다.

DeckUI 원본 체크아웃 개발에는 Node.js와 pnpm이 추가로 필요합니다.

```bash
pnpm -C core/DeckUI install --frozen-lockfile
pnpm -C core/DeckUI typecheck
pnpm -C core/DeckUI build:deck
```

## 내보내기와 벤더링

검증된 호스트 중립 내보내기를 만듭니다.

```bash
tools/export-core.sh --output /tmp/scv-core-export
```

로컬 체크아웃에서 래퍼 전용 페이로드를 구체화합니다.

```bash
tools/vendor-core.sh \
  --source /path/to/scv-core \
  --target /path/to/wrapper/vendor/scv-core \
  --profile /path/to/wrapper/adapter/host-profile.env
```

벤더링 결과의 `core.lock.json`에는 원본과 구체화된 결과의 해시가 함께
기록됩니다. 개발 의존성, 빌드 결과, 캐시, 디렉터리 심볼릭 링크는 내보내기에서
제외됩니다.

## 릴리스

```bash
tools/release-artifact.sh --output-dir dist
```

버전이 `X.Y.Z`이면 다음 파일을 생성합니다.

- `scv-core-vX.Y.Z.tar.gz`
- `scv-core-vX.Y.Z.tar.gz.sha256`

`main`에 병합하는 것만으로는 릴리스가 나가지 않습니다. 사람이 릴리스
워크플로를 실행하면(`gh workflow run release.yml` 또는 Actions 탭) `main`의
`VERSION`을 읽고, 그 버전의 태그가 아직 없을 때만 검사를 돌린 뒤 `vX.Y.Z`
태그를 만들고 두 파일을 릴리스한 다음 두 래퍼에 Core 동기화 이벤트를 보냅니다.

교차 저장소 토큰은 필수이며, 알림에 실패한 릴리스 run 은 실패로 표시됩니다
(이미 게시된 릴리스 자산은 영향받지 않습니다). 두 래퍼 모두 매일 폴링하므로
알림 실패는 전파를 잃는 것이 아니라 늦추는 것입니다.

래퍼 자동화는 체크섬 검증,
호스트별 재생성, 회귀 테스트를 거쳐 `main` 대상 PR을 엽니다.
검사가 통과하면 래퍼가 그 PR을 병합하고 래퍼 릴리스까지 냅니다.
자세한 내용은 [릴리스와 무결성](docs/release.md)을 참고하세요.

## 기여

영구 브랜치는 `main` 하나입니다. 작업 브랜치는 PR로 `main`에 바로
병합하고, 릴리스는 릴리스 워크플로를 실행했을 때만 나갑니다.
[브랜치 정책](.github/BRANCHING.md)을 참고하세요.
