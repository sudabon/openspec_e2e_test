# Tasks

## 1. セルフテストの隔離

- [x] 1.1 `test/selftest.sh` の冒頭で `HOME` を一時ディレクトリにし、`CLAUDE_CONFIG_DIR`、`CODEX_HOME`、`XDG_*` を外して、テレメトリと更新確認を止める。`npm test` の前後で、実際の `~/.agents/skills` と `~/.local/share/openspec/projects.json` のハッシュが変わらないことを確認する
- [x] 1.2 隔離後に `openspec --version` が動かないときは、skip にせず理由を表示して失敗させる。起動に失敗するダミーの `openspec` を PATH に置き、`npm test` が 0 以外で終わることを確認する
- [x] 1.3 (m) に、`openspec init` の書き込み先が隔離した `HOME` かサンドボックスの中だけであることの assert を加え、`npm test` が通ることを確認する
- [x] 1.4 INSTRUCTIONS.md の T7 に隔離の方針を書き、実装した環境変数の一覧と一致することを確認する

## 2. CI ゲートの修正

- [x] 2.1 `test/selftest.sh` にゲートのテストを加える。openspec の差分なし、アーカイブのみ、アーカイブと同時の書き換え、アーカイブと進行中の混在、`test-plan.md` なし、タグなし、両方あり、存在しない ref の8通りを、一時 git リポジトリで検証する。修正前のスクリプトでは最初の3つが失敗し、残りの5つが通ることを確認する
- [x] 2.2 `payload/scripts/check-test-plan.sh` の `grep -v` を `sed` に置き換え、作業ツリーにない change を飛ばすようにする。2.1 の8通りがすべて通ることを確認する
- [x] 2.3 README の「CI ゲート」と INSTRUCTIONS.md の付録E を更新し、付録E のコードが payload のスクリプトと一致することを diff で確認する

## 3. スキーマの再 fork

- [x] 3.1 `test/selftest.sh` に、`spec-driven` と `spec-driven-e2e` の `openspec instructions --json` を比べるテストと、基準バージョンの定数(2.4.2)を加える。現在のスキーマで proposal、specs、design、tasks の不一致が検出されることを確認する
- [x] 3.2 OpenSpec 2.4.2 の `openspec schema fork spec-driven spec-driven-e2e` の出力で payload のスキーマを置き換え、`test-plan` アーティファクト、tasks の依存、description を当て直す。`openspec schema validate spec-driven-e2e` と、3.1 の proposal、specs、design の比較が通ることを確認する
- [x] 3.3 tasks の指示文の末尾に E2E タスクの配置規則を追記し、`templates/tasks.md` の独立セクションをグループ内の記入例に置き換える。3.1 の tasks の比較と、`openspec instructions tasks` に配置規則が含まれることの assert が通ることを確認する
- [x] 3.4 CLI が基準と異なるバージョンのとき、不一致を失敗ではなく警告にする。基準の定数を一時的に変えて `npm test` が警告付きで通ることを確認する
- [x] 3.5 README の「OpenSpec をアップグレードしたとき」と、INSTRUCTIONS.md の T1、T2、付録B を更新し、書いた再 fork の手順を一時ディレクトリで実行して payload と同じスキーマになることを確認する

## 4. スキル配置の移行

- [x] 4.1 `payload/.claude/skills/e2e-conventions/` を `payload/.agents/skills/e2e-conventions/` へ移し、`install.mjs` の `E2E_PATH_FILES`、`templates/tasks.md`、`payload/tests/e2e/fixtures/README.md` の参照パスを直す。payload 内に `.claude/skills` の参照が残っていないことを grep で確認する
- [x] 4.2 `install.mjs` に `.claude/skills/e2e-conventions` のリンク作成と、作れない環境でのコピーを実装する。新規導入、2回目の無変更、リンク作成の失敗、`.claude/skills` 自体がリンクの4通りのテストが通ることを確認する
- [x] 4.3 旧配置からの移行を、design の状態表どおりにファイル配置の前段として実装する。未編集、編集済み、両方に異なる実体、kit 以外のファイルがある場合、別の場所を指すリンク、`--dry-run` のテストが通ることを確認する
- [x] 4.4 `CONTEXT_LINES` を新しいパスにし、過去に配布した行の一覧を加えて、旧い行を捨てるようにする。v0.2.0 形式の config を更新して kit の行が重複しないこと、利用者の行が残ること、旧形式(v0.1.0)の移行テスト (l) が引き続き通ることを確認する
- [x] 4.5 導入後に `openspec init --scope project`、`openspec update --force`、`openspec init --scope global` を順に実行しても、スキルの実体とリンクが残ることをテストで確認する。`--scope` のない 1.x では skip と表示する
- [x] 4.6 README の配置表、context の例、Windows での注意と、INSTRUCTIONS.md の §3、T3、T6、付録C、付録G を新しい配置に合わせる。両文書に旧パスが残るのが移行の説明だけであることを grep で確認する

## 5. プリセット併用時の警告

- [x] 5.1 `install.mjs` でトップレベルの `presets:` を検出し、`--schema spec-driven-e2e` の指定方法を含む警告を出す。プリセットあり、`presets:` なし、空の `presets: []` のテストが通り、`presets:` の内容が変わらないことを確認する
- [x] 5.2 README にプリセットとの併用の節を加え、書いたコマンドをプリセット付きのサンドボックスで実行して `test-plan` が現れることを確認する

## 6. 0.3.0 の仕上げ

- [x] 6.1 README と INSTRUCTIONS.md から `/opsx` コマンドを前提とした記述を除き、`openspec init` の `--scope` の説明を加える。README の導入手順を、kit が先の場合と init が先の場合の両方で実行し、書いたとおりに完了することを確認する
- [x] 6.2 README に既存の導入先の更新手順(design の Migration Plan)を加える。v0.2.0 を導入して `fixtures/README.md` に記入したサンドボックスで実行し、記入内容が残り、新しいスキーマとゲートが入ることを確認する
- [x] 6.3 `package.json` と INSTRUCTIONS.md のバージョンを 0.3.0 にし、導入後の `.openspec-e2e-kit.json` に 0.3.0 が記録されることを確認する
- [x] 6.4 OpenSpec 2.4.2 と 1.17.0 のそれぞれで `npm test` を実行し、どちらも失敗 0 件であることを確認する
