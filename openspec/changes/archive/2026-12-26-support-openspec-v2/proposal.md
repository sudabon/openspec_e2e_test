# Proposal

## Why

kit は OpenSpec 2.4.2 でも動作するが、V2 の前提とずれた箇所が残っている。fork したスキーマは 1.10〜1.12 相当のまま古くなり、`npm test` は開発者のホームへ書き込み、プリセットを使うプロジェクトでは `test-plan` が警告なしに消える。

あわせて、openspec の差分がない PR で CI ゲートが必ず失敗するバグも、導入先の CI を止めるためここで直す。

## What Changes

- `spec-driven-e2e` を OpenSpec 2.4.2 の `spec-driven` から fork し直し、`test-plan` を当て直す。
- E2E 実装タスクの置き場所を、`tasks.md` 末尾の独立セクションから、振る舞いを実装する各グループの中へ移す。上流の「テストを最後のグループにまとめない」という指示と矛盾するため。
- 実装規約スキルの実体を V2 共通の `.agents/skills/e2e-conventions/` に置き、`.claude/skills/e2e-conventions` はそこへのリンクにする。旧配置は、編集内容を保ったまま自動で移行する。
- `openspec/config.yaml` にプリセットがリンクされているとき、`spec-driven-e2e` が使われないことをインストーラが警告する。
- `check-test-plan.sh` が、openspec の差分がない PR と、change をアーカイブするだけの PR で失敗しないようにする。
- `npm test` を隔離した `HOME` で実行し、開発者のグローバルスキルや OpenSpec の設定に触れないようにする。
- README と INSTRUCTIONS.md を V2 に合わせる(廃止された `/opsx` コマンド、`--scope`、既存導入先の更新手順)。
- kit のバージョンを 0.3.0 に上げる。

## Capabilities

### New Capabilities

- `kit-install`: インストーラが対象リポジトリへ配置するもの、`config.yaml` のマージ、旧配置からの移行、利用者への警告
- `e2e-schema`: `spec-driven-e2e` スキーマが作るアーティファクトと、AI に渡す指示の内容
- `test-plan-gate`: PR の差分から対象の change を選び、`test-plan.md` とタグ付きテストの有無を検証する CI チェック

### Modified Capabilities

なし(`openspec/specs/` に既存の spec はない)。

## Impact

- **コード**: `install.mjs`、`payload/scripts/check-test-plan.sh`、`payload/openspec/schemas/spec-driven-e2e/`、`payload/.claude/skills/`(`payload/.agents/skills/` へ移動)、`payload/tests/e2e/fixtures/README.md`、`test/selftest.sh`、`package.json`
- **ドキュメント**: `README.md`、`INSTRUCTIONS.md`
- **既存の導入先**: `update` は内容の異なるファイルを上書きしないので、新しいスキーマとゲートの修正を受け取るには `update --force` が要る。`--force` は利用者が記入した `fixtures/README.md` も上書きするため、手順を README に書く。
- **進行中の change**: スキーマはプロジェクト内のファイルを参照するので、更新後は進行中の change にも新しい指示が適用される。作成済みのアーティファクトは変わらない。
- **仕様に含めないもの**: `npm test` の隔離と上流との差分検出は kit 開発者向けの仕組みなので、design と tasks だけで扱う。
