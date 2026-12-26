# openspec-e2e-kit 構築指示書(Claude Code 向け)

あなた(Claude Code)への作業依頼書。このリポジトリ `openspec_e2e_test` を、
**openspec プロジェクトに E2E テスト統合一式を配布する bootstrap kit** として構築する。
この文書は自己完結しており、必要な仕様・ファイル内容はすべて本文と付録にある。

> **本書の位置づけ**: 初期構築(T1〜T9)の指示書として書かれ、その後の変更
> (E2E ルートの自動判別、`--language` と init 前導入、config.yaml の context マージ修正、
> `e2e-report.mjs` の `--max-age` と終了コード、CI ゲートの `working-directory`、OpenSpec V2 への対応)を反映して
> 現行仕様(v0.3.2)に揃えてある。構築後はファイル内容の原本は `payload/` と各実ファイルを正とし、
> 付録は参照用とする。

---

## 1. 背景と目的

開発プロセスは「openspec で propose(change 起票)→ apply(実装)→ pr-review-codex-fix
スキルでレビューと修正を2周」という流れである。ここに以下を統合したい:

- propose 時に、specs のシナリオ(受け入れ基準)から **test-plan.md(E2Eテスト観点書)** を自動生成
- apply 時に、test-plan に基づく **Playwright E2E テスト**をタグ付きで実装
- pr-review-codex-fix の各周で **E2E を選択実行し、結果表とカバレッジ欠落をレポート**

この統合をプロジェクトごとに手作業で仕込むのは負担なので、本リポジトリを
「1コマンドで導入・更新できる kit」にする。設計方針:

- **openspec のカスタムスキーマ機構を使う**(OpenSpec が生成するスキル `openspec-*` は
  `openspec update` で上書きされるため、絶対にカスタマイズ対象にしない)
- 配布物は `payload/` に原本を置き、`install.mjs` が対象リポジトリへ冪等コピーする
- CI ゲートは reusable workflow として本リポジトリに置き、対象リポジトリは呼び出すだけ

## 2. 作業ルール(必読)

1. タスクは §4 の順に進め、各タスク完了時に**タスク単位でコミット**する(コミットメッセージは `T<番号>: <内容>`)。
2. **git push はしない。** push が必要な場面ではユーザーに確認を求める。
3. `/Users/y-suda/workspace/tribeck/pr_review_automation`(pr-review-codex-fix スキル)は
   **T9 の承認が下りるまで読み取り専用**。それまで一切変更しないこと。
4. openspec CLI のコマンド体系はバージョンで変わる可能性がある。本書のコマンド例が
   実際と異なる場合は `openspec --help` / `openspec schema --help` で確認し、
   **本書の意図(何を達成するか)を優先して**コマンドを読み替えること。読み替えた場合は
   最終レポートに明記する。
5. 不明点・設計判断が必要な点は、勝手に進めずユーザーに質問する。
6. 破壊的操作(rm -rf 等)はサンドボックス(`/tmp` 配下)でのみ行う。

## 3. 最終成果物(ディレクトリ構造)

```
openspec_e2e_test/
├── INSTRUCTIONS.md                  # 本書(既存)
├── README.md                        # T8 で作成(導入・更新手順)
├── LICENSE                          # MIT
├── package.json                     # bin: openspec-e2e-kit → install.mjs
├── install.mjs                      # インストーラ(Node 標準ライブラリのみ)
├── payload/                         # 配布物の原本
│   ├── openspec/
│   │   └── schemas/spec-driven-e2e/ # カスタムスキーマ(schema.yaml + templates/)
│   ├── .agents/
│   │   └── skills/e2e-conventions/SKILL.md  # 導入時に .claude/skills からリンクする(T6)
│   ├── scripts/
│   │   ├── e2e-report.mjs
│   │   └── check-test-plan.sh
│   ├── playwright.config.example.ts
│   └── tests/e2e/fixtures/README.md # tests/e2e はリテラル。導入時に実際の E2E ルートへ置換される(T6)
├── .github/workflows/
│   └── openspec-e2e-gate.yml        # reusable workflow (workflow_call)
└── test/
    ├── fixtures/sample-results.json # e2e-report.mjs のセルフテスト用
    ├── fixtures/deny-symlink.mjs    # リンクを作れない環境の再現用
    └── selftest.sh                  # npm test から呼ぶ
```

T9 の設計書 `docs/pr-review-codex-fix-e2e-design.md` は本リポジトリで作成したのち、
レビューと v1 実装を対象側で行うため `pr_review_automation/docs/` へ移した(本リポジトリには無い)。

## 4. タスク一覧

### T1: 環境確認とリポジトリ初期化

1. `node --version`(20 以上)を確認。
2. openspec CLI を確認: `openspec --version`。未導入なら `npm i -g @fission-ai/openspec`
   (現行のセルフテストは 2.4.2 と 1.17.0 で検証。`openspec init --tools <tool> --no-animation` と
   `--language` の挙動に依存する)。
3. `openspec schema --help` を実行し、fork / validate / which 相当のサブコマンドが
   存在することを確認(なければ §2-4 に従い読み替え方針を決めてから進む)。
4. `package.json` を作成:
   - `"name": "openspec-e2e-kit"`, `"version": "0.3.2"`, `"type": "module"`
   - `"bin": { "openspec-e2e-kit": "./install.mjs" }`
   - `"scripts": { "test": "bash test/selftest.sh" }`
   - dependencies は**空**にすること(インストーラは Node 標準ライブラリのみで書く)

**完了条件**: 上記コマンドが通り、package.json がコミットされている。

### T2: カスタムスキーマの作成(payload/openspec/schemas/)

ビルトインスキーマ `spec-driven` を fork して `spec-driven-e2e` を作り、
test-plan アーティファクトを追加する。fork はプロジェクト文脈で動くため、
一時ディレクトリに openspec プロジェクトを作って作業する。

1. `/tmp/schema-work` を作成し、その中で `openspec init --tools none --no-animation .` を実行する。
2. `openspec schema fork spec-driven spec-driven-e2e` を実行し、
   `openspec/schemas/spec-driven-e2e/`(schema.yaml + templates/)が生成されることを確認。
3. 生成された schema.yaml に、次の4点**だけ**を加える。上流の指示文は書き換えない
   (書き換えると、上流が変わったときに追従漏れを機械的に見つけられなくなる):
   - 先頭の `description` を
     `Spec-driven workflow with E2E test planning - proposal → specs → design → test-plan → tasks` にする
   - `tasks` の直前にアーティファクト `test-plan` を追加する(生成物 `test-plan.md`、依存 `specs`)。
     再 fork のときは payload の現行の定義をそのまま使う
   - `tasks` の `instruction` の末尾に **付録B** の指示文を追記する
   - `tasks` の `requires` の末尾に `test-plan` を追加する
4. `templates/test-plan.md` を新規作成 → 内容は **付録A**。
5. `templates/tasks.md` を **付録B** のテンプレートに置き換える。ほかのテンプレートは変更しない。
6. `openspec schema validate spec-driven-e2e` が通ることを確認。
7. 完成した `openspec/schemas/spec-driven-e2e/` 一式を本リポジトリの
   `payload/openspec/schemas/spec-driven-e2e/` へコピーし、`test/selftest.sh` の
   `OPENSPEC_BASE_VERSION` を fork 元の CLI のバージョンに合わせる。

**完了条件**: validate が通ったスキーマ一式が payload に入っている。
schema.yaml の diff(fork 直後 → 変更後)を最終レポートに含めること。

### T3: e2e-conventions スキル(payload/.agents/skills/)

`payload/.agents/skills/e2e-conventions/SKILL.md` を **付録C** の内容で作成する。
一字一句このままでよい(改善提案があれば実施せず、最終レポートで提案すること)。
ファイル内の `tests/e2e/` は導入時に実際の E2E ルートへ置換される(T6)。

### T4: scripts(payload/scripts/)

1. `payload/scripts/e2e-report.mjs` を **付録D** をベースに作成。現行の仕様:
   - CLI: `e2e-report.mjs <change-id> [results.json] [--max-age <seconds>]`
   - 出力の1行目に `実行開始: <ISO8601> (N分前) / 所要 Ns` を常に出す
     (周回ごとに呼ぶ運用で、前の周の JSON を二重転記したことが目で見てわかるようにする)
   - `--max-age`: results.json の `stats.startTime` がその秒数より古ければ結果表を出さずに exit 2。
     `stats.startTime` が無い場合も検証不能として exit 2(fail closed)。未指定時の挙動は変えない
   - 終了コード: 0=問題なし / 1=カバレッジ欠落 / 2=引数・入力エラー・`--max-age` 超過 /
     3=失敗テストあり(欠落の有無は問わない。両方あるときも 3)
2. `payload/scripts/check-test-plan.sh` を **付録E** の内容で作成し、実行権限を付与。
   検索対象の `tests/e2e/` は導入時に実際の E2E ルートへ置換される(T6)。

### T5: Playwright 設定と fixtures README(payload/)

1. `payload/playwright.config.example.ts` を **付録F** の内容で作成。
   ファイル名を `.example.ts` にしている理由: 既存プロジェクトの設定を上書きしないため。
   install.mjs は**リポジトリ内のどこにも** `playwright.config.*` が無い場合のみ `.example` を外して配置する
   (ルートだけを見ると `frontend/` に設定がある構成でルートに2つ目の設定を作ってしまう)。
2. `payload/tests/e2e/fixtures/README.md` を作成。内容: 「fixture 名 → 作られる状態」の
   対応表テンプレート(空の表 + 記入例1行)と、シードAPI方式/fixture直接方式の説明2〜3行。
   配置先の `tests/e2e/` は導入時に実際の E2E ルートへ置き換わる(T6)。

### T6: install.mjs(インストーラ本体)

Node 標準ライブラリのみで実装する。仕様:

**CLI**: `openspec-e2e-kit [install|update] [--force] [--dry-run] [--target <dir>] [--e2e-root <path>] [--language <lang>]`
- サブコマンド省略時は `install`。`--target` 省略時はカレントディレクトリ。
- `update` は `install` と同処理でよいが、出力の文言を「更新」にする。
- `--e2e-root <path>`: E2E テストの置き場所(target 相対)。省略時は下記 2 の優先順で自動判別する。
  `--e2e-root=<path>` 形式も受け付ける。target の外を指す指定は拒否する。
- `--language <lang>`: config.yaml を**新規作成するとき**だけ、artifact の言語を context に書く
  (`openspec init --language` と同じ3行)。`--language=<lang>` 形式も受け付け、空値は引数エラー。

**動作**:
1. `--target` が git リポジトリでない場合は警告して確認を求める(`--force` でスキップ)。
2. E2E ルートの決定。優先順:
   1. `--e2e-root` の明示指定
   2. `.openspec-e2e-kit.json` に記録された `e2eRoot`(update 時に配置が動かないようにする)
   3. Playwright 設定の `testDir` — 深さ 3 まで `playwright.config.{js,cjs,mjs,ts,cts,mts}` を探し、
      設定ファイルの位置を基準に解決する(例: `frontend/playwright.config.ts` + `testDir: './e2e'` → `frontend/e2e`)。
      複数見つかった場合は最も浅いものを採用し、採用/対象外を表示して `--e2e-root` を案内する
   4. 既存ディレクトリ(`e2e/`、`tests/e2e/`、`playwright/` など)
   5. 既定値 `tests/e2e`

   判別したルートは、**配置先**(payload の `tests/e2e/` 配下)と、内容にパスを含む 4 ファイル
   (`e2e-conventions/SKILL.md`、`schema.yaml` の instruction、`check-test-plan.sh`、
   `playwright.config.example.ts`)の**中身**の両方に反映する。payload 側はプレースホルダを使わず
   `tests/e2e` のリテラルのまま置く(payload 単体で読める・テストできる状態を保つ)。
   前回のスタンプと異なるルートになった場合、**古い場所のファイルは自動削除せず警告のみ**出す。
3. `payload/` 配下の全ファイルを target へ再帰コピー。ただし:
   - 比較は E2E ルート置換**後**の内容で行う(生の payload と比較すると2回目の install で毎回 diff が出る)
   - target に同一内容のファイルがある → skip(サイレント)
   - target に**異なる内容**のファイルがある → unified diff を表示して skip。
     `--force` 時のみ上書き。skip したファイルは最後に一覧表示。
     上書きするファイルがリンクなら、リンク先には書き込まず、リンクを通常のファイルに置き換える。
   - `playwright.config.example.ts` は特別扱い: リポジトリ内のどこにも `playwright.config.*` が
     無ければ `playwright.config.ts` として配置、あれば `.example.ts` のまま配置。
   - `.sh` は payload 側の実行ビットを引き継いで配置する。
   - `e2e-conventions` スキルは実体を `.agents/skills/` に置き、`.claude/skills/e2e-conventions` をそこへの
     相対リンクにする。コピーの前後で `.claude` 側の状態を調べ、次のように扱う:

     | `.claude/skills/e2e-conventions` の状態 | 動作 |
     |---|---|
     | 存在しない | リンクを作る |
     | 実体のパスが `.agents` 側と同じ(`.claude/skills` 自体がリンクの場合を含む) | 何もしない |
     | 実体があり、`.agents` 側にはない(v0.2.0 までの配置) | 内容を変えずに `.agents` 側へ移し、リンクを作る |
     | 両方に実体があり、ファイル構成と内容が同じ | リンクに置き換える |
     | 両方に実体があり、異なる | 両方に diff と skip(`--force` で上書き)を適用し、それでも異なれば警告する |
     | 別の場所を指すリンク、またはディレクトリでない | 触らずに警告する |

     リンクを作れない環境ではコピーを置き、kit が `.agents` 側を更新したときはコピーも合わせて更新する。
     リンクは一意な作業ディレクトリに作ってから移し、利用者のファイルを消さない。kit が配布していないファイルは `--force` でも削除しない。
     旧配置から移すとき、スキルの外を指す相対リンクは参照先が変わるので、移した後も同じ場所を指すように書き換える。
     リンクを作れない環境では移さず、両方に異なる実体がある場合と同じ扱いにして理由を警告する。
     dry-run では、書き込む予定の内容を反映した状態で判定し、リンクの作成と警告の予告を実行結果に合わせる。
4. `openspec/config.yaml` のマージ(冪等):
   - `schema:` キーが無ければ `schema: spec-driven-e2e` を先頭に追加。
     値が `spec-driven`(`openspec init` の既定値)なら `spec-driven-e2e` に書き換え、
     「schema: spec-driven → spec-driven-e2e(進行中の change は各自の .openspec.yaml のスキーマのまま)」と出す
     (`openspec new change` は `.openspec.yaml` に `schema:` を記録し、スキーマ解決でプロジェクト設定より
     優先されるため、既定値を変えても進行中の change は影響を受けない)。
     それ以外の値(例: `quality-driven`)は変更せず警告し、change 単位の指定方法
     `openspec new change <name> --schema spec-driven-e2e` を添える。
   - トップレベルの `presets:` に要素があれば、新しい change がプリセットのスキーマを使うことと、
     `--schema spec-driven-e2e` の指定方法を警告する。プリセットの中身は読まず、`presets:` は変更しない。
   - kit の context 行(付録Gの2行)は、マーカー `# --- openspec-e2e-kit ---` 〜 `# --- /openspec-e2e-kit ---`
     で囲んで `context: |` の**内側**に置く(マーカー行も context のインデントに揃える)。
     update ではマーカー間だけを kit の行に揃え、マーカー外の行(`Language:` や他ツールの行)には触らない。
     マーカー間に kit 以外の行が紛れていたら、消さずにマーカーの直前へ退避する。
     過去の版が書いた kit の行は `RETIRED_CONTEXT_LINES` に持ち、退避せずに捨てる
     (付録Gの行を変えるときは、変更前の行をここへ加える。加えないと新旧の行が並ぶ)。
   - 既存 config に `context:` が無ければ、末尾に `context: |` + マーカーブロックを追加する。
     `context: |` があれば、その literal block の末尾に同じインデントで追記する。
     `context:` が literal block 以外の形なら変更せず警告する。
   - **旧形式**(v0.1.0: インデントなしのマーカーが `context: |` ごと囲む形)を見つけたら新形式へ移行する。
     マーカー内の `context: |` 以降で kit の2行と一致しない非空行は「kit 以外の行」として保持し、
     kit のマーカーブロックの前に置く。「旧形式のマーカーブロックを context の内側へ移行(kit 以外の N 行を保持)」と出す。
     (旧形式では context に後から追記した行がマーカー内に入り、update のたびに消えていた)
     マーカー内のインデントのない行から後ろは context に属さない独立した設定(OpenSpec 2.x が書く
     `skillsScope:` など)なので、空行も含めてそのまま context の後ろに置く。
   - v0.2.0〜v0.3.0 はその設定を `context: |` とマーカーの間に押し込み、YAML として読めない config を作っていた。
     この形を見つけたら context の後ろへ出し、「context に入り込んでいた設定を外へ移動(N 行)」と出す。
   - config.yaml 自体が無ければ新規作成する。形は次のとおり(`--language` 指定時は context の先頭に3行を足す):

     ```yaml
     schema: spec-driven-e2e

     context: |
       Language: <lang>
       All artifacts must be written in <lang>.
       Keep OpenSpec structural headings and SHALL/MUST keywords in English.
       # --- openspec-e2e-kit ---
       E2Eテスト: Playwright。実装規約は .agents/skills/e2e-conventions/SKILL.md に従う。
       テストには必ず @<change-id> と @TP-NNN タグを付ける。
       # --- /openspec-e2e-kit ---
     ```

   - config.yaml が既にあり、context に `Language:` 行が無いまま `--language` を指定された場合は、
     変更せず警告だけ出す(`openspec init --language` と同じ扱い)。
5. `.openspec-e2e-kit.json` を target 直下に書く:
   `{ "version": <package.jsonのversion>, "installedAt": <ISO8601>, "e2eRoot": <判別したルート> }`。
   ただし既存スタンプと `version`・`e2eRoot` が同じなら**書かない**(no-op の update で git 差分を作らない)。
   dry-run の実行予定一覧にも、書く場合だけ `stamp` 行を出す。
6. `openspec/specs` が無い(= `openspec init` 前の)対象では、最後に次を案内する:
   「次のステップ: `openspec init --tools <tool>`。config.yaml が既にあるため `--language` を付けるとエラーになる。
   言語は kit の `--language` で指定する」
   (OpenSpec 1.13.1: 既存の config.yaml とカスタムスキーマは保持したまま init されるが、
   `--language` は既存 config を上書きしないためエラーで中断する)
7. `--dry-run` 時は一切書き込まず、実行予定の操作を一覧表示する。
8. 終了コード: 正常 0(skip があっても 0)、引数エラー・例外時のみ非 0。

**完了条件**: T7 のセルフテストで検証されること。

### T7: セルフテスト(test/)

1. `test/fixtures/sample-results.json` を作成: Playwright JSON レポーターの出力を模した
   最小フィクスチャ(suites がネストし、pass 1件・fail 1件・retry で pass した flaky 1件、
   タグに TP-001〜TP-003 を含む)。**可能なら実際に最小の Playwright プロジェクトを
   `/tmp` に作って本物の JSON 出力を採取し、それを整形して使うこと**(構造の正確性が目的)。
   採取した場合、e2e-report.mjs のパース処理(付録D)を実構造に合わせて修正してよい。
2. `test/selftest.sh` を作成。破壊的操作は `/tmp` 配下のサンドボックスに限定し、`HOME` も隔離する。
   OpenSpec 2.1 以降の `openspec init` は既定で `~/.agents/skills` にスキルを書き、
   `~/.local/share/openspec` にプロジェクトを登録するため、隔離しないと開発者の環境を書き換える。
   - `HOME` を `/tmp/kit-home.XXXXXX` にし、終了時に削除する
   - `CLAUDE_CONFIG_DIR`、`CODEX_HOME`、`XDG_CONFIG_HOME`、`XDG_DATA_HOME`、`XDG_STATE_HOME` を外す
   - `OPENSPEC_TELEMETRY=0`、`OPENSPEC_NO_UPDATE_CHECK=1` を設定する
   - 隔離した `HOME` で `openspec --version` が動かなければ、skip にせず理由を示して失敗させる

   内容:
   - (a) `/tmp/kit-sandbox` を作り直し、最小の openspec プロジェクト構造
     (`schema: spec-driven` の config.yaml を含む)を用意
   - (b) `node install.mjs install --target /tmp/kit-sandbox` を実行
   - (c) スキーマ・スキル・scripts が配置されたこと、config.yaml がマージされたこと
     (`schema: spec-driven` が `spec-driven-e2e` へ切り替わり、切り替えを報告したこと)を assert
   - (d) もう一度 install を実行し、**2回目が無変更で終わる(冪等)** ことを assert
   - (e) sandbox 内で `openspec schema validate spec-driven-e2e` が通ることを assert
     (CLI が無い CI 環境を考慮し、openspec が無ければ skip と表示)
   - (f) `test/fixtures/sample-results.json` と架空の test-plan.md を使って
     `e2e-report.mjs` を実行し、結果表に pass/fail/フレークが出ること、
     欠落 TP-ID の警告が出ること、終了コード(0/1/2/3)の分離、
     `--max-age` の fresh / stale / `stats` なし / 未指定 の4系統を assert。
     あわせて、payload のファイルが `.gitignore` に掛かっていないことを assert
     (`npx github:` は git の内容を配るため、掛かると配布物から黙って抜ける)
   - (g) `--dry-run` が書き込みゼロで実行予定一覧を出し exit 0 で終わること
   - (h) 既存ファイルがある対象での差分ハンドリング(diff 表示と skip、skip 一覧、
     `--force` での上書き、既存 `playwright.config.ts` を上書きせず `.example.ts` で配置)
   - (i) 実際の change フロー(`openspec new change` → `status` → `instructions test-plan`)で
     test-plan が specs に依存してパイプラインに現れ、config.yaml の context が
     `<project_context>` に届くこと(openspec が無ければ skip)
   - (j) monorepo 構成(`frontend/playwright.config.ts` + `testDir: './e2e'`)で E2E ルートを
     `frontend/e2e` と判別し、配置先と 4 ファイルの中身が置換され、ルートに2つ目の
     `playwright.config.ts` を作らず、スタンプに `e2eRoot` が記録され、置換込みでも2回目が冪等であること
   - (k) `--e2e-root` の明示指定が優先されること、`..` や絶対パスを引数エラー(exit 2)で拒否すること、
     複数の Playwright 設定で最も浅いものを採用して採用/対象外を報告し `--e2e-root` を案内すること
   - (l) 旧形式(トップレベルのマーカーが `context: |` ごと囲む形)の config.yaml を新形式へ移行し、
     マーカー内にあった kit 以外の行(`Language:`)を保持し、kit の行が重複しないこと。
     移行後にマーカー外へ追記してから update しても config.yaml が変化しないこと。
     `openspec instructions test-plan` に kit の行と保持した行の両方が届くこと(openspec が無ければ skip)。
     マーカー内にある独立した設定(`skillsScope:`、入れ子や空行を含む `rules:`)を context の外に保つこと、
     以前の移行で壊れた config を直すことを、config.yaml の全文比較で確かめる。
     実際の `openspec init --scope project` を挟んでも change が `spec-driven-e2e` で作られること
     (`--scope` の無い openspec では skip)
   - (m) `openspec init` より前に `--language Japanese` で導入すると Language の3行が context に書かれ、
     未初期化を検出して `--language` なしの init を案内すること。その後の
     `openspec init --tools claude --no-animation` が成功し、schema と Language が保持され、
     instructions に両方届き、init 後の update が「変更はありません」になること(openspec が無ければ skip)。
     init の書き込み先が隔離した `HOME` かサンドボックスの中にあること。
     既存 config.yaml に `--language` を指定すると警告のみであること
   - (n) no-op の update で `.openspec-e2e-kit.json` のハッシュが変化しないこと
   - (o) `openspec instructions --json` で `spec-driven` と `spec-driven-e2e` を比べ、proposal / specs / design が
     完全一致し、tasks の指示文が上流の文面で始まること。CLI が `OPENSPEC_BASE_VERSION` と同じなら不一致を失敗、
     それ以外なら警告にする。tasks の指示とテンプレートに E2E タスクの配置規則が含まれること
     (openspec が無ければ skip)
   - (p) 一時 git リポジトリで `check-test-plan.sh` を実行し、openspec の差分なし・アーカイブのみ・
     アーカイブと同時の書き換え・進行中の change との混在・test-plan.md なし・タグなし・両方あり・
     存在しない ref の8通りで、終了コードと表示が正しいこと
   - (q) スキルの配置と移行が T6-3 の表どおりに動くこと。リンクを作れない環境は
     `test/fixtures/deny-symlink.mjs` をプリロードして再現する。旧配置からの移行で config.yaml の kit 行が
     1行だけになること。`openspec init --scope project` → `update --force` → `init --scope global` の後も
     実体とリンクが残ること(openspec が無い、または `--scope` が無い 1.x では skip)。
     スキルの外を指す相対リンクが、移行後も同じ場所を指すこと。`--force` がリンク先のファイルを上書きしないこと。`--dry-run` が予告するリンクの作成と警告が、
     同じオプションで実行した結果と一致すること
   - (r) `presets:` に要素があるときだけ警告し、`presets:` の内容を変えないこと。プリセットをリンクした
     プロジェクトで `--schema spec-driven-e2e` の change に test-plan が現れること
     (openspec が無い、または `preset` が無いバージョンでは skip)
3. `npm test` が通ること。

**完了条件**: `npm test` が exit 0 で、(a)〜(r) の各 assert 結果が出力に表示される
(現行: OpenSpec 2.4.2 で PASS 220 / FAIL 0。openspec CLI が無い環境や 1.x では、対応しない部分が skip になる)。

### T8: reusable workflow と README

1. `.github/workflows/openspec-e2e-gate.yml` を **付録H** の内容で作成。
   - 入力 `working-directory`(既定 `.`): npm / Playwright を実行するディレクトリ。
     `package.json` と `playwright.config.*` がルートに無い構成(例: `frontend/`)で指定する
   - change-id の検出は `working-directory` に関係なく `GITHUB_WORKSPACE`(リポジトリルート)基準で行う
   - 依存インストールは `npm ci` なので、`working-directory` に `package-lock.json` があることが前提。
     lockfile が無い / pnpm・yarn のリポジトリでは失敗するため、その場合は reusable workflow を使わず
     呼び出し側で同等のジョブを組む(README に明記)
2. `README.md` を作成。含めるもの:
   - このリポジトリが何か(3行程度)
   - 導入: `npx github:<org>/openspec_e2e_test`(org 名は git remote から取得。
     remote 未設定ならプレースホルダのままにし、最終レポートで指摘)。
     `openspec init` の前後どちらでも導入できること。前に入れる場合は `--language` を kit 側で指定し、
     init には付けないこと(config.yaml が既にあると `init --language` はエラーになる)。
     OpenSpec 2.1 以降の init は既定でスキルをホームに入れること、リポジトリに含めるなら `--scope project`
   - v0.2.0 以前からの更新手順(`update` でスキルを移行してコミット → `update --force` → 記入・編集した
     ファイルを `git checkout` で戻す)
   - 更新: `npx github:<org>/openspec_e2e_test update`。usage 行(`--e2e-root` / `--language` を含む)
   - E2E ルートの自動判別(優先順、配置先と中身の両方に反映されること、複数設定時の扱い、
     ルートが変わったとき古い場所は自動削除しないこと)
   - 「導入されるもの」の表(config.yaml 行は「schema の設定と、context 内へのマーカー付きブロックの追記」)
   - schema の扱い(`spec-driven` は自動で `spec-driven-e2e` に切り替え、それ以外は警告のみ。
     change 単位なら `--schema spec-driven-e2e`)
   - 小節「config.yaml の context」: 新形式(マーカーが `context: |` の内側)の例と、
     旧形式(v0.1.0)からの移行の説明
   - `scripts/e2e-report.mjs` の終了コード表と、周回運用で `--max-age` を付ける理由
   - 呼び出し側リポジトリに置く workflow スタブの例(付録H末尾)と、ゲートの前提2つ
     (kit 導入済み / `package-lock.json` あり)、`working-directory` の指定
   - 導入後の開発フロー(propose → test-plan レビュー → apply → pr-review-codex-fix)の要約
   - openspec アップグレード時の注意(`openspec schema validate spec-driven-e2e` を回す)

### T9: pr-review-codex-fix への E2E 統合【設計のみ → 承認後に実装】

1. `/Users/y-suda/workspace/tribeck/pr_review_automation` を**読み取り専用で**調査し、
   スキルの構造(エントリポイント、2周ループの実装箇所、レポート生成箇所)を把握する。
2. `docs/pr-review-codex-fix-e2e-design.md` を本リポジトリに作成(作成後、レビューと v1 実装を
   対象側で行うため `pr_review_automation/docs/` へ移動済み。§3 参照)。内容:
   - 現状のスキル構造の要約
   - v1(E2E 実行 + 結果表をレポートに追加)の変更箇所と具体的な差分案
   - v2(失敗分類 → codex 修正タスク接続)の変更方針(実装はしない)
   - v1 の仕様は以下に従うこと:
     - change-id 特定: PR 差分(`git diff <base> --name-only`)から
       `openspec/changes/<id>/` を検出。不可ならブランチ名から推定。それも不可なら
       E2E をスキップし「change-id 特定不可」とレポートに明記(黙って省略しない)
     - 実行: `npx playwright test --grep "@<change-id>|@smoke"`(失敗しても続行)
     - 集計: `scripts/e2e-report.mjs <change-id>` の出力をレポートに転記
     - レポート形式: 「TP-ID | テスト | 1周目 | 2周目 | 対応」の表 + カバレッジ欠落警告
     - 禁止: テストのアサーション緩和・削除。期待値の食い違いは修正せず
       エスカレーション項目としてレポートに載せる
3. **ここで作業を止め、設計書のレビューをユーザーに依頼する。**
4. 承認後: pr_review_automation にブランチ `feat/e2e-report` を作成して v1 を実装。
   コミットまで(push しない)。

## 5. 受け入れ基準(最終チェックリスト)

- [ ] `npm test` が通る(冪等性・スキーマ validate・レポーター・E2E ルート判別・
      config.yaml マージ(旧形式移行 / `--language`)・スタンプ不変 のセルフテスト含む)
- [ ] `node install.mjs --dry-run --target /tmp/any` が書き込みゼロで動作一覧を出す
- [ ] payload のスキーマが `openspec schema validate` を通過している
- [ ] `.agents/skills/openspec-*` や `.claude/skills/openspec-*` など **openspec 生成物を一切含まない**
- [ ] package.json に外部 dependencies がない
- [ ] README だけ読めば第三者が導入できる
- [ ] 導入済みの対象で `update` を2回実行しても `git status --porcelain` が空(config.yaml・スタンプとも差分なし)
- [ ] docs/pr-review-codex-fix-e2e-design.md が作成され、レビュー待ちになっている
      (→ `pr_review_automation/docs/` へ移動済み)
- [ ] 最終レポート(下記)を出力した

## 6. 最終レポートの形式

作業完了時(T9-3 の停止時点)に、以下をまとめて報告すること:
タスクごとの結果 / schema.yaml の変更 diff / コマンドを読み替えた箇所(§2-4)/
セルフテストの出力要約 / 未解決事項・ユーザーへの質問 / 改善提案(あれば)。

---
---

# 付録(ファイル内容の原本)

## 付録A: payload/openspec/schemas/spec-driven-e2e/templates/test-plan.md

````markdown
# Test Plan

このアーティファクトは specs/ 配下の各 Requirement のシナリオ(受け入れ基準)を
E2E で検証可能な観点に翻訳したものである。受け入れ基準の原本は specs のシナリオで
あり、本ファイルで新しい仕様を定義してはならない。

## 作成ルール
- specs/ のすべてのシナリオを列挙し、E2E で検証するもの・しないもの(unit/integration に委譲)を明示する
- E2E 観点には TP-001 から連番の ID を振る
- 各観点に: 対応シナリオ、前提状態(シード fixture 名)、操作の意図、期待結果、リスク(高/中/低)を記載する
- セレクタ・URL・実装詳細は書かない(実装は apply フェーズの責務)
- 異常系・権限境界・多重送信・空データを必ず検討し、E2E 対象外とした場合は理由を書く

## E2E観点一覧

| TP-ID | 対応シナリオ | 前提(fixture) | 操作の意図 | 期待結果 | リスク |
|-------|-------------|---------------|-----------|---------|--------|
| TP-001 | ... | ... | ... | ... | 高 |

## E2E対象外(委譲先と理由)

| シナリオ | 委譲先 | 理由 |
|---------|--------|------|

## タグ対応
- すべての実装テストに `@<change-id>` と `@TP-NNN` を付与すること
````

## 付録B: tasks に加える E2E の指示

schema.yaml の `tasks` の `instruction` の末尾に、空行を1つ挟んで追記する指示文:

````text
E2E tasks (from test-plan.md):
- For every TP-ID in test-plan.md, write exactly one E2E implementation task
  as a checkbox. Its description MUST name the TP-ID and the test tags
  (`@<change-id>` and `@TP-NNN`), and state that the tagged test passes.
- Put that task inside the task group that implements the behavior it
  verifies. Do NOT collect E2E tasks into a group of their own.
- When a TP-ID spans several groups, put its task in
  the last group that completes the behavior.
- When the test needs a new seed fixture, put the task that adds the fixture
  before it in the same group.
- Follow .agents/skills/e2e-conventions/SKILL.md for how to write the tests.
````

`templates/tasks.md`:

````markdown
# Tasks

## 1. <!-- Task Group Name -->

- [ ] 1.1 <!-- Task description -->
- [ ] 1.2 <!-- Task description -->

## 2. <!-- Task Group Name -->

- [ ] 2.1 <!-- Task description -->
- [ ] 2.2 <!-- シード fixture の追加(E2E に必要な場合。使う E2E タスクより前に置く) -->
- [ ] 2.3 <!-- E2E: test-plan.md の TP-ID を1つ実装し、@<change-id> @TP-NNN タグ付きテストが通ることを確認する。振る舞いを実装するグループの中に、TP-ID と 1:1 で置く -->
````

## 付録C: payload/.agents/skills/e2e-conventions/SKILL.md

````markdown
---
name: e2e-conventions
description: Playwright E2Eテストの実装規約。openspec change の apply で test-plan.md
  からテストを実装するとき、既存E2Eテストを修正・レビューするとき、E2Eテストの失敗を
  調査するときは必ずこのスキルを参照すること。tests/e2e/ 配下を触る作業すべてが対象。
---

# E2E実装規約

## ロケーター
- getByRole / getByLabel / getByText を最優先。次点 getByTestId
- page.locator() / page.$() / page.$$() と XPath は禁止。CSS のクラス名だけでなく、
  要素名だけの指定も禁止(`locator('article')` ではなく `getByRole('article')` を使う)
- アクセシブルネームに依存するため、UI文言の変更は仕様変更として test-plan に反映してから行う

## 構造
- Page Object Model: セレクタとページ操作は tests/e2e/pages/ に分離
- fixture は tests/e2e/fixtures/ に置き、fixture 名と作られる状態の対応を
  同ディレクトリの README.md に記録する
- 外部依存のモックは tests/e2e/mocks/ に置く。テストファイル内に直接書かない
- セットアップ/テアダウンは fixture で行う。テスト本体でのログイン操作の繰り返しは禁止
- 1テスト = 1検証意図。テスト間の順序依存は禁止(各テストが独立して実行可能であること)

## 安定性
- page.waitForTimeout / sleep は禁止。自動待機ロケーターと expect のリトライに任せる
- 外部SaaS(決済・メール等)はモック(tests/e2e/mocks/)。自社サービス境界内は実物を使う

## タグとトレーサビリティ
- すべてのテストに { tag: ['@<change-id>', '@TP-NNN'] } を付与
- テスト名は test-plan.md の「操作の意図 + 期待結果」を日本語で要約したものにする

```ts
test('在庫切れ商品は注文できない', { tag: ['@add-checkout', '@TP-002'] }, async ({ page }) => {
  // ...
});
```

## 禁止事項
- 失敗を通すためのアサーション緩和・削除は禁止。期待値の変更が必要な場合は
  仕様変更なので、変更せずに人間へエスカレーションする
````

## 付録D: payload/scripts/e2e-report.mjs(骨格 — T7 で実構造に合わせて調整可)

初期構築時の骨格。現行の実装は `--max-age` と終了コードの分離(T4 参照)を含み、
原本は `payload/scripts/e2e-report.mjs` を正とする。

````js
import { readFileSync } from 'node:fs';

const changeId = process.argv[2];
if (!changeId) { console.error('usage: e2e-report.mjs <change-id> [results.json]'); process.exit(2); }
const resultsPath = process.argv[3] ?? 'test-results/e2e-results.json';
const results = JSON.parse(readFileSync(resultsPath, 'utf8'));
const planPath = `openspec/changes/${changeId}/test-plan.md`;

const planned = [...new Set(
  [...readFileSync(planPath, 'utf8').matchAll(/TP-\d{3}/g)].map(m => m[0])
)];

const rows = [];
function walk(suite) {
  for (const s of suite.suites ?? []) walk(s);
  for (const spec of suite.specs ?? []) {
    const attempts = spec.tests?.[0]?.results ?? [];
    const status = attempts.at(-1)?.status ?? 'unknown';
    const retried = attempts.length > 1;
    const tagText = [...(spec.tags ?? []), spec.title].join(' ');
    const tpIds = [...new Set([...tagText.matchAll(/TP-\d{3}/g)].map(m => m[0]))];
    rows.push({ tpIds, title: spec.title, status, retried });
  }
}
for (const suite of results.suites ?? []) walk(suite);

const executed = new Set(rows.flatMap(r => r.tpIds));
const missing = planned.filter(id => !executed.has(id));

console.log('| TP-ID | テスト | 結果 | フレーク |');
console.log('|-------|-------|------|---------|');
for (const r of rows) {
  console.log(`| ${r.tpIds.join(',') || '-'} | ${r.title} | ${r.status} | ${r.retried ? '⚠' : ''} |`);
}
if (missing.length) {
  console.log(`\n⚠ カバレッジ欠落: ${missing.join(', ')} に対応するテストが未実装/未実行`);
  process.exitCode = 1;
}
````

## 付録E: payload/scripts/check-test-plan.sh

````bash
#!/usr/bin/env bash
set -euo pipefail
# openspec/changes/ に差分がある PR で test-plan.md とタグ付きテストの存在を検証
base="${1:-origin/main}"
# アーカイブの除外に grep -v を使うと、残る行が無いとき 1 を返して pipefail で落ちるため sed を使う
changed=$(git diff --name-only "$base"...HEAD -- 'openspec/changes/**' \
  | sed '/\/archive\//d' | cut -d/ -f3 | sort -u)

# アーカイブと同時に大きく書き換えると、git は移動ではなく削除と追加として報告する。
# 移動前の ID が残るので、作業ツリーに現存する change だけを対象にする
ids=""
for id in $changed; do
  if [ -d "openspec/changes/$id" ]; then ids="$ids $id"; fi
done
[ -z "$ids" ] && { echo "openspec change の差分なし。skip"; exit 0; }

fail=0
for id in $ids; do
  plan="openspec/changes/$id/test-plan.md"
  if [ ! -f "$plan" ]; then
    echo "::error::$id に test-plan.md がありません"; fail=1; continue
  fi
  if ! grep -rq -- "@$id" tests/e2e/; then
    echo "::error::@$id タグ付きの E2E テストが tests/e2e/ にありません"; fail=1
  fi
done
exit $fail
````

## 付録F: payload/playwright.config.example.ts

````ts
import { defineConfig } from '@playwright/test';

export default defineConfig({
  testDir: './tests/e2e',
  retries: 1, // リトライ成功 = フレークとして記録される
  reporter: [
    ['list'],
    ['json', { outputFile: 'test-results/e2e-results.json' }],
  ],
  use: {
    trace: 'on-first-retry',
    baseURL: process.env.E2E_BASE_URL ?? 'http://localhost:3000',
  },
});
````

## 付録G: config.yaml に追記する context ブロックの中身(マーカー間の2行)

```
E2Eテスト: Playwright。実装規約は .agents/skills/e2e-conventions/SKILL.md に従う。
テストには必ず @<change-id> と @TP-NNN タグを付ける。
```

マーカーごと `context: |` の内側に置く(T6-4)。config.yaml 上の形は次のとおり。

```yaml
context: |
  # --- openspec-e2e-kit ---
  E2Eテスト: Playwright。実装規約は .agents/skills/e2e-conventions/SKILL.md に従う。
  テストには必ず @<change-id> と @TP-NNN タグを付ける。
  # --- /openspec-e2e-kit ---
```

## 付録H: .github/workflows/openspec-e2e-gate.yml

````yaml
name: openspec-e2e-gate
on:
  workflow_call:
    inputs:
      base-ref:
        type: string
        default: origin/main
      e2e-base-url:
        type: string
        default: http://localhost:3000
      # npm / Playwright を実行するディレクトリ。package.json と playwright.config.*
      # がリポジトリルートに無い構成(例: frontend/)ではここを指定する。
      working-directory:
        type: string
        default: .

jobs:
  gate:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with: { fetch-depth: 0 }
      - uses: actions/setup-node@v4
        with: { node-version: 20 }
      - name: test-plan とタグ付きテストの存在チェック
        run: bash scripts/check-test-plan.sh "${{ inputs.base-ref }}"
      # npm ci は working-directory に package-lock.json があることが前提。
      # lockfile が無い / npm 以外のパッケージマネージャを使うリポジトリでは
      # このステップで失敗するため、その場合はこの reusable workflow を使わず
      # 呼び出し側で同等のジョブを組むこと(README の「CI ゲート」を参照)。
      - name: 依存インストール
        working-directory: ${{ inputs.working-directory }}
        run: npm ci && npx playwright install --with-deps chromium
      - name: change スコープの E2E 実行
        working-directory: ${{ inputs.working-directory }}
        env:
          E2E_BASE_URL: ${{ inputs.e2e-base-url }}
        run: |
          # change-id は openspec のあるリポジトリルート基準で拾う
          ids=$(git -C "$GITHUB_WORKSPACE" diff --name-only "${{ inputs.base-ref }}"...HEAD -- 'openspec/changes/**' \
            | grep -v '/archive/' | cut -d/ -f3 | sort -u | paste -sd'|' -)
          if [ -n "$ids" ]; then
            npx playwright test --grep "@($ids)|@smoke"
          else
            npx playwright test --grep "@smoke"
          fi
````

呼び出し側リポジトリに置くスタブ(README に記載するもの):

````yaml
name: e2e-gate
on: [pull_request]
jobs:
  e2e-gate:
    uses: <org>/openspec_e2e_test/.github/workflows/openspec-e2e-gate.yml@main
    with:
      e2e-base-url: http://localhost:3000
      # package.json と playwright.config.* がルートに無い構成では指定する
      # working-directory: frontend
````

注: reusable workflow は呼び出し側のリポジトリ文脈で動くため、前提が2つある。
(1) scripts/check-test-plan.sh が存在する = kit 導入済み(payload 配布済み)であること。
(2) `working-directory` に `package-lock.json` があること(`npm ci` を使うため。
lockfile が無い / pnpm・yarn のリポジトリでは使わず、呼び出し側で同等のジョブを組む)。
README にその旨を明記すること。
