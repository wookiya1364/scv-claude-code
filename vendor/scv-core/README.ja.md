# SCV Core

[English](README.md) · [한국어](README.ko.md)

SCV Core は、Claude Code 版 SCV と Codex 版 SCV が共有するホスト中立の
正本です。ワークフロープロトコル、実行スクリプト、プロジェクトテンプレート、
DeckUI、アセット、共通回帰テストをこのリポジトリで管理します。各ラッパーは
変更不能な Core リリースを固定し、検証済みホストプロファイルを反映してから、
ランタイム固有のアダプターだけを追加します。

バージョンはファイルにあるため、このページは古くなりません。

| 契約 | ファイル | 意味 |
|---|---|---|
| SCV Core | [`VERSION`](VERSION) | 共通動作とリリースペイロード |
| Core API | [`CORE_API`](CORE_API) | ラッパーと Core の統合契約 |
| Template | [`TEMPLATE_VERSION`](TEMPLATE_VERSION) | hydrate されるプロジェクトテンプレートのスキーマ |

最新の公開 Core は
[リリースページ](https://github.com/wookiya1364/scv-core/releases/latest)にあります。
インストール可能なプラグイン:

- [SCV for Claude Code](https://github.com/wookiya1364/scv-claude-code)
- [SCV for Codex](https://github.com/wookiya1364/scv-codex)

## 構造

```mermaid
%%{init: {'theme':'base', 'themeVariables': {'primaryColor':'#1e1e1e','primaryTextColor':'#fff','primaryBorderColor':'#9096a8','lineColor':'#e7e9f0','secondaryColor':'#2d2d2d','tertiaryColor':'#1e1e1e','background':'#171922','edgeLabelBackground':'#171922'}}}%%
flowchart LR
  Core["SCV Core<br>プロトコル · スクリプト · フック · テンプレート"]
  CC["Claude Code ラッパー<br>(/scv:…)"]
  CX["Codex ラッパー<br>($scv:…)"]
  Mods["SCV mods マーケット<br>scv-dashboard ペイン"]
  Proj["あなたのプロジェクト<br>scv/ 計画 · テスト · 記録"]
  Core -->|"リリース tarball<br>+ SHA-256"| CC
  Core -->|"リリース tarball<br>+ SHA-256"| CX
  CC -->|"action:mods"| Mods
  CC -->|"ローカル実行、実行時の取得なし"| Proj
  CX -->|"ローカル実行、実行時の取得なし"| Proj
  classDef key fill:#FFE082,stroke:#F57C00,stroke-width:2px,color:#000
  class Core key
```

23 個の SCV アクションのうち 18 個を Core が所有します。インストール方法、
モデル選択、プラグインのコマンドはホスト依存のため、`update`、`set-models`、
`mods`、`mods-install`、`mods-remove` はアダプター所有です。

正規プロトコルは `action:<name>` と `{{SCV_ARGS}}` を使い、実際のコマンド構文
と引数形式は検証済みホストプロファイルからのみ注入されます。`scv/SCV.md` は
最上位の規則と、規則どうしが衝突したときの優先順位から始まり、すべての
プロトコルがそれに従います。


### アクション一覧

| アクション | すること | 所有 |
|---|---|---|
| `action:help` | 依頼を答えるモデル向けに書き直す · 短い案内 | Core |
| `action:status` | 進行中のもの: raw の変更、計画、エピック、ハンドオフ | Core |
| `action:promote` | 資料 → 計画フォルダ(`PLAN.md` + `TESTS.md` + 図) | Core |
| `action:work` | 実装 · テスト実行 · アーカイブ · 証跡付き PR | Core |
| `action:codegen` | テスト先行の変種: Red → Green | Core |
| `action:deck` | 計画 → 番号付き画面設計書、任意の Markdown → 文書/スライド | Core |
| `action:update` | プラグイン更新の案内 | ラッパー |
| `action:regression` | アーカイブ済み全計画のテストを一つのスイートで実行 | Core |
| `action:report` | フェーズの結果を成果物付きで Slack/Discord へ | Core |
| `action:sync` | SCV テンプレート更新 + コード↔計画のずれ検出 | Core |
| `action:install-deps` | SCV が使う CLI の OS 別インストールコマンド | Core |
| `action:workspace` | 複数リポジトリの上位フォルダ設定 | Core |
| `action:handoff` | 別リポジトリがすべき作業を宣言 | Core |
| `action:set-models` | アクションごとのモデル方針を選ぶ | ラッパー |
| `action:routine` | ファイル一つの保守ルーチンを実行 | Core |
| `action:mods` | インストール済み SCV mod の更新 + 一覧 | ラッパー |
| `action:mods-install` | SCV mod を一つインストール | ラッパー |
| `action:mods-remove` | SCV mod を一つ削除 | ラッパー |
| `action:ask-mode` | 最初と最後だけ尋ねる ↔ 毎回尋ねる | Core |
| `action:catalog-source` | コードにコメントを置かず純粋関数辞書を原本に | Core |
| `action:gear` | ギアの実行・作成 — `scv/gears/` の再利用できる作業単位 | Core |
| `action:words` | 用語辞書 — 避けたい語とその活用形を決めた語に言い換える | Core |
| `action:install` | 初回セットアップ — プロジェクトファイル・設定・言語・ツール確認 | Core |

### ループ

会話の裏では一つのループがすべてを回します。計画をアーカイブするとそのテストが
回帰スイートに入り、以後のすべての変更がこれまでのテスト全部で確かめられます。

```mermaid
%%{init: {'theme':'base', 'themeVariables': {'primaryColor':'#1e1e1e','primaryTextColor':'#fff','primaryBorderColor':'#9096a8','lineColor':'#e7e9f0','secondaryColor':'#2d2d2d','tertiaryColor':'#1e1e1e','background':'#171922','edgeLabelBackground':'#171922'}}}%%
flowchart LR
  Talk["会話<br>(話すだけ — 毎ターン書き直して記録)"]
  Promote["計画 + テスト<br>action:promote"]
  Work["実装 + テスト実行<br>action:work"]
  Archive["scv/archive/"]
  Regression["回帰<br>アーカイブ済みテストすべて"]
  Talk -->|"計画できた"| Promote
  Promote --> Work
  Work -->|"テスト合格 + 承認"| Archive
  Archive --> Regression
  Regression -.->|"次の変更の安全網"| Promote
  classDef key fill:#FFE082,stroke:#F57C00,stroke-width:2px,color:#000
  class Promote,Regression key
```

### 毎ターン

コマンドだけが入口ではありません。毎ターンのフックが自由会話を準備します
（`SCV_ALWAYS_ON`、既定はオン）：モデルに依頼を書き直して登録させ、短い
プロジェクト診断を添えるので、モデルは状態を聞き直さず実際の状態から始められます。
その登録がターンの準備のすべてです — help アクションは毎ターン呼ばれず（自分で
打ったときに依頼を書き直します）、会話の記録はターン終了フックが書きます。
ルール文はコンテキストごとに一度載せ、答えが答えの形から外れたときに載せ直します。

- **やさしい言葉** — 答えは太字の主題行のあと、結果を先に置く短い箇条書きで書き、コードの値は
  聞かれたときだけ見せます（`SCV_PLAIN_LANGUAGE`）。
  終了フックが答えの形を検査します（`SCV_ANSWER_LINT`）。
- **モデル別プロンプティング** — ラッパーがあるモデルの公式プロンプティングガイド
  （原文そのままのオフライン写し）を同梱していれば、モデルはコンテキストごとに
  一度その原文を読み、依頼をそのモデルに最適なプロンプトへ書き直します。毎ターン、
  依頼をそのモデルの要求項目リストと一つずつ照合して登録します — 各項目はガイドを
  一字一句引用し、ラッパーの CI が引用を検査します。そのターンの登録前のファイル
  書き込みは拒否され、登録か書き直した依頼の引用がないまま終わるターンは一度
  止められます（`SCV_MODEL_PROMPTING`）。
- **再開サマリー** — 圧縮、`/clear`、再開のあと、セッション開始フックが進行中の
  計画、最近の決定、未決事項、進行中の会話を載せ直します（`SCV_RESUME_RECAP`）。
  記録一つは名前で展開します: `core/scripts/record-read.sh --key <name>`。
  ホストのセッション開始フックが必要です。
- **実物を見せる** — 成果物が変わるターンでは、最初に動く時点で最小のものを実際に
  実行し、その出力(コマンド出力 · 画面 · 関数の結果)をそのまま見せて、ホストの
  選択ツールで続けるか直すかを尋ねます。何も変わらないターンはそう書いて何も
  尋ねません(`SCV_SHOW_REAL`、[規約](core/contracts/show-real.md))。
- **バックグラウンド調査** — `SCV_DELEGATE_EFFORT=on`（既定はオフ）のとき、深い
  質問はバックグラウンドの調査担当へ渡り、報告は `scv/raw/` に残ります。セッション
  のモデルと思考量は変えません。ホストのエージェントが必要です。

プロジェクト設定は `scv/scv_settings.json` (+ git-ignore される secret ファイル)
にあり、全キーが説明つきで自動生成されます。プロジェクトの `.env` は読みません。
全キーと既定値:
[`core/template/scv/scv_settings.example.json`](core/template/scv/scv_settings.example.json)。

### 計画・証跡・記録

- **絵で見る計画** — すべての計画書には純粋関数パイプラインの節があり、deck
  アクションは計画の図の文書（`FEATURE_ARCHITECTURE.md`）を番号付き画面設計書
  として描きます。大きな図一枚に番号を振り、番号ごとの説明を横に置き、検証
  メッセージの表を添え、`PLAN.md` と `TESTS.md` は原文タブとして付きます。
- **純粋関数の辞書** — `@pure` または `@deterministic` の印が付いた関数ごとに、
  役割・種類・例をコードの横に書き、`core/scripts/pure-catalog.sh build` が
  それを辞書（目次一枚と種類ごとのファイル）にします。`check` は空欄、書いた
  とおりに動かない例、同じ入力に同じ出力を返す二つの関数、古い辞書を拒否します。
- **辞書の再利用** — work と codegen は新しい純粋関数を書く前に辞書を読み、既存の関数を作り直さず
  に再利用します。`build --project` はコメントの先頭記号だけを知り、どの
  プロジェクト・どの言語でも同じことをします（[純粋性の契約](core/contracts/purity.md)）。
- **合成設計チェックリスト** — 純粋関数が土台で、そのつなぎ方が速度とメモリを
  決めます。すべての計画が合成の問いに根拠を付けて答え、アーカイブの前に書いた
  コードでもう一度答えます。`deck` は表がない計画や根拠のない答えを警告します
  （[合成の契約](core/contracts/composition.md)）。
- **純粋関数の計測** — `core/scripts/pure-bench.sh` が関数ひとつ（またはシェルの
  コマンドひとつ）の時間・メモリ・GPU・呼び出した他のプログラムの数と、入力を
  4倍にしたとき時間が何倍になるかを測ります。変更した関数が作業前のコードより
  遅くなるとターンを止め、実際の数値を見てあなたが決めます。
- **つなぎ方を選ぶ** — `core/scripts/pipe-arrange.sh` が行を流すステップの一覧と
  サンプル入力を受け取り、各ステップを一度だけ測って、より速い順序を計算します
  （すべての順序を試しません）。選んだ順序を一度実行して答えが同じか確かめ、
  表で示します。採用するかはあなたが決めます。
- **SCV 独自のグラフ** — 文書リンク、保管された計画とファイル、決定の参照、一緒に
  変わるファイルを、promote と work が bash と jq だけで自動的に作り直します。
  インストールは不要です（`SCV_GRAPH`）。Graft は任意です。入っていれば計画・
  実装のヘッダーに関連コードの候補と変更の影響範囲が付き（`SCV_GRAFT`）、SCV が
  自らインストールすることはありません。
- **過去の作業の検索** — モデルが保管済みの計画（`scv/archive/`）と進行中の計画、
  決定ログを直接見ます。コンテキストごとに一度載せるルール文がそう指示します。
  検索コマンドはありません。
- **決定** — `scv/DECISIONS.md` は追記専用の記録で、計画の承認・保管・廃止の
  ときと、途中で得た教訓を書きます。
- **プロセス計器盤** — `core/scripts/metrics.sh` はプロジェクトの記録（保管
  インデックス、計画書、会話、決定）を読み、プロセスを数字で示します。ファイルは
  何も書きません。`--signals` は 3 行を出します — やり直した計画の割合（上がって
  いるか下がっているか）、返事を待った時間、開いている計画の数。`action:status`
  の最後にも出ます。
- **いくつかの案** — `SCV_VARIANTS=on` なら `action:work` が計画をいくつかの案で
  並べて作ります（`SCV_VARIANT_COUNT`、既定 3）。`core/scripts/fan-out.sh` が案ごとに
  計画の確認を回し、通ったものを 1 枚にまとめ、一つを選ぶと残りを捨てた理由を決定記録に
  書きます。トークンが
  案の数だけ増えるので既定はオフです。
- **指揮セッション** — 裏で動くエージェントのあるホストでは、`action:work` が計画の
  ステップを裏で動く作業役に任せ、会話しているセッションは言葉を受けて回すだけに
  なります。作業中に送った言葉が作業を止めません。作業役の「終わった」は証跡で判定して
  先に見せ、PR・プッシュ・リリース・削除は人の許可を待ちます。既定はオン
  （`SCV_LEAD=off` でオフ）、作業役ひとつにトークン約 7 万かかります。
- **証跡** — PR の添付はファイル名ではなく記録されたテスト実行に従い、ブランチ
  ごとに PR は一つで、同じ証跡をチームのチャンネルにも送れます。

### 状態インデックスと DeckUI キャッシュ

共有状態インデックスは常に `scv/SCV.md` です。旧ラッパーからの移行中は、
`SCV.md` がない場合に限り `CLAUDE.md` または `CODEX.md` を読みます。独立した
状態ファイルが異なる場合、変更を伴う sync は何も変更せず停止します。両方の
ラッパーは Core 所有の単一 resolver と pointer finalizer を使用し、互換
pointer は正確な `SCV:HOST-POINTER target=SCV.md` marker だけで判定します。

インストール済みラッパーの DeckUI 原本は変更しません。依存関係、生成 deck、
ビルド出力は Core ペイロードハッシュ別の外部キャッシュに保存されるため、
Claude Code と Codex は同じランタイムを再利用しながら、どちらのプラグインにも
書き込みません。既定のユーザーキャッシュは `SCV_DECK_CACHE_DIR` で変更できます。

キャッシュ初期化と旧ランタイム移行は、並行して現れた宛先を置換せず、宛先の
祖先リンクをたどらず、キャッシュと旧ランタイムが重なる場合は書き込み前に
停止します。
キャッシュ base、ペイロード namespace、ランタイム target、lock、staging、
install、cleanup は、すべて検証済みのオープン済みディレクトリ descriptor に
固定されます。処理中にパスや祖先が置換されても、外部パスへ書き込みや削除を
転送せず、安全側で停止します。

旧ランタイムの移行は既定で strict です。source と異なる cache 値が既に
あれば collision として停止します。

永続的に残る legacy source に限り、
`migrate --from PATH --reuse-existing` を明示できます。全対象の preflight
で既存 destination が一つでも source と異なる場合、現在の cache 全体を
authoritative とし、legacy source 全体を skip します。同一または未作成の
項目もコピーしません。

相違がなければ従来どおり additive に移行し、
preflight 後に発生した collision は引き続き fail-closed です。wrapper
swap 後に削除され得る既存 vendor の recovery は、必ず strict mode の
まま実行します。

### guard とマージ時のゲート

Core は、このワークフローが守られているかを確かめる仕組みも同梱します。
workspace guard は `PreToolUse` フックとして動き、二つを拒否します。計画
ファイルの新規作成と、ワークフローディレクトリ外への書き込みです。このセッション
中にホストが「SCV アクションが実行中」と報告していれば例外です。そのホスト
イベントはモデルが偽造できない唯一の信号なので、guard はそれだけを根拠にします。

三つ目の規則は、そのターンの依頼がモデルの要求項目リストに登録されるまで
ファイルの書き込みを拒否します（上のモデル別プロンプティング）。guard が
fail-open するのは、payload が空のときと JSON リーダーが無い機械の二つだけで、
すべてのプロジェクトの書き込みを止める事態を避けます。逆にレシート置き場が
書けないときは閉じる側に倒れます。SCV を導入していないプロジェクトでは何も
しません。

登録はラッパーの仕事です。ラッパーがフック項目ごとに `SCV_GUARD_MODE`
を渡すため、スクリプト自体はホストを名指ししません。規則は
[guard 契約](core/contracts/guard.md) にあります。

フックからは見えない部分は、マージ時の二つのゲートが受け持ちます。
`core/scripts/check-provenance.sh` は、コードを変更しながら
`scv/archive/<slug>/PLAN.md` に保管された計画を追加していない PR を拒否します。
文書とワークフローディレクトリだけの diff はコード変更とみなしません。

`core/scripts/check-vendor-provenance.sh` は、sync bot 以外のブランチで
ラッパーの `vendor/scv-core/` を書き換えた PR を拒否します。bot は公開済みの
リリース成果物を解決して正本ハッシュと具体化後ハッシュの両方を記録しますが、
手作業のコピーはそのときの作業ツリーの内容をそのまま記録します。

どちらのゲート
も bot の `chore/core-*` ブランチを除外
し、PR タイトルで `[no-plan: <理由>]`、`[manual-vendor: <理由>]` として例外を
宣言できます。理由は必須で、理由のない marker は拒否します。
対象ブランチによる例外はありません — `main` 向けの PR も同じように検査します。

Core 自身の CI は
provenance ゲートを実行し、vendor ゲートは vendor された Core を持つラッパーの
リポジトリ向けに同梱されます。

三つ目のゲートはプライバシーを守ります。`core/scripts/check-privacy.sh` は、
コミットメッセージや追加された行にローカルのホームパス、セッション id や
セッションリンク、リポジトリの外に置いた秘密リストの語（`SCV_PRIVACY_TERMS`）
がある PR を拒否します。作成者の名前とメールは `SCV_PRIVACY_EMAILS=on` の
ときだけ確認します。Core の CI はすべての PR でこれを実行し、
`tools/privacy-audit.sh` はリポジトリ全体を走査します。

詳細は [Architecture](docs/architecture.md)、
[Wrapper integration](docs/wrapper-integration.md)、そして
[Core とラッパーの所有権ガイド](docs/core-wrapper-ownership.ko.md)（韓国語）を
参照してください。

## 検証とテスト

```bash
bash tests/run.sh
bash core/tests/run-dry.sh
for test_file in core/tests/test-*.sh; do bash "$test_file"; done
```

`tests/run.sh` は `tools/check-readme.sh` でこのページもリポジトリと照合します。
書かれた設定・アクション・リンクはすべて実在し、三つの言語版は一致して
いなければなりません。

DeckUI のソースチェックアウト開発には Node.js と pnpm も必要です。

```bash
pnpm -C core/DeckUI install --frozen-lockfile
pnpm -C core/DeckUI typecheck
pnpm -C core/DeckUI build:deck
```

## エクスポートとベンダリング

検証済みのホスト中立エクスポートを作成します。

```bash
tools/export-core.sh --output /tmp/scv-core-export
```

ローカルチェックアウトからラッパー用ペイロードを具体化します。

```bash
tools/vendor-core.sh \
  --source /path/to/scv-core \
  --target /path/to/wrapper/vendor/scv-core \
  --profile /path/to/wrapper/adapter/host-profile.env
```

`core.lock.json` には原本と具体化後のハッシュが記録されます。開発依存、
ビルド出力、キャッシュ、ディレクトリシンボリックリンクはエクスポートされません。

## リリース

```bash
tools/release-artifact.sh --output-dir dist
```

バージョン `X.Y.Z` では次のファイルを生成します。

- `scv-core-vX.Y.Z.tar.gz`
- `scv-core-vX.Y.Z.tar.gz.sha256`

`main` へマージするだけではリリースは出ません。人がリリースワークフローを
実行すると（`gh workflow run release.yml`、または Actions タブ）、`main` の
`VERSION` を読み、そのバージョンのタグがまだ無いときだけ、検査を実行してから
`vX.Y.Z` タグを作成し、両ファイルを公開し、続いて両ラッパーへ Core 同期イベントを
送信します。

リポジトリ間トークンは必須で、通知に失敗したリリース run は失敗と
して扱われます（公開済みのリリース資産には影響しません）。両ラッパーとも毎日
ポーリングするため、通知の失敗は伝播を失うのではなく遅らせるだけです。

ラッパー自動化はチェックサム検証、ホスト別の再生成、回帰テストを行い、`main` 向け
PR を作成します。検査が通ると、ラッパーはその PR をマージし、ラッパー自身の
リリースまで進めます。詳細は [Release and integrity](docs/release.md)
を参照してください。

## コントリビューション

常設ブランチは `main` だけです。作業ブランチは PR で `main` へ直接
マージし、リリースはリリースワークフローを実行したときだけ出ます。
[Branch policy](.github/BRANCHING.md) を参照してください。
