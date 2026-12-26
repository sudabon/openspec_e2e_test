# kit-install Specification

## Purpose

対象リポジトリへ E2E 連携一式を配置し、利用者の編集を失わせずに OpenSpec の設定へ組み込むインストーラの振る舞いを定める。導入と更新の両方を対象とする。

## Requirements

### Requirement: 実装規約スキルの配置
インストーラは、`e2e-conventions` スキルの実体を `.agents/skills/e2e-conventions/` に配置し、`.claude/skills/e2e-conventions` からも同じ内容を読めるようにしなければならない(MUST)。

#### Scenario: 新規に導入する
- **GIVEN** どちらの場所にも `e2e-conventions` がないリポジトリ
- **WHEN** `install` を実行する
- **THEN** `.agents/skills/e2e-conventions/SKILL.md` が作られる
- **AND** `.claude/skills/e2e-conventions` は `.agents/skills/e2e-conventions` への相対リンクになる

#### Scenario: もう一度実行する
- **GIVEN** リンク形式で導入済みのリポジトリ
- **WHEN** `update` を実行する
- **THEN** ファイルもリンクも変化せず、「変更はありません」と表示される

#### Scenario: リンクを作れない環境で導入する
- **GIVEN** シンボリックリンクの作成が拒否される環境
- **WHEN** `install` を実行する
- **THEN** `.claude/skills/e2e-conventions/SKILL.md` は同じ内容の通常ファイルとして作られる
- **AND** 終了コードは 0 になる

#### Scenario: コピーで導入した環境で更新する
- **GIVEN** リンクを作れない環境で、`.claude/skills/e2e-conventions/` に同じ内容のコピーが置かれているリポジトリ
- **WHEN** `update --force` で `.agents/skills/e2e-conventions/` の内容が変わる
- **THEN** `.claude/skills/e2e-conventions/` の内容も同じになる
- **AND** 内容が食い違っているという警告は表示されない

#### Scenario: 似た名前のファイルがある
- **GIVEN** 利用者が `.claude/skills/` に `e2e-conventions` で始まる名前の別のファイルを置いたリポジトリ
- **WHEN** `install` を実行する
- **THEN** そのファイルは変更も削除もされない

#### Scenario: 2つのスキルディレクトリが同じ場所を指している
- **GIVEN** `.claude/skills` 自体が `.agents/skills` へのリンクになっているリポジトリ
- **WHEN** `install` を実行する
- **THEN** スキルは `.agents/skills/e2e-conventions/` に1つだけ置かれる
- **AND** 自分自身を指すリンクは作られない

### Requirement: 旧配置のスキルの移行
`.claude/skills/e2e-conventions/` に実体がある既存の導入先では、インストーラはその内容を失わずに `.agents/skills/e2e-conventions/` へ移し、元の場所をリンクに置き換えなければならない(MUST)。

#### Scenario: 編集されていないスキルを移行する
- **GIVEN** v0.2.0 で導入し、スキルを編集していないリポジトリ
- **WHEN** `update` を実行する
- **THEN** 実体は `.agents/skills/e2e-conventions/` に移り、`.claude/skills/e2e-conventions` はリンクになる
- **AND** 移行したことが表示される

#### Scenario: 編集されたスキルを移行する
- **GIVEN** 利用者が `.claude/skills/e2e-conventions/SKILL.md` を編集したリポジトリ
- **WHEN** `--force` なしで `update` を実行する
- **THEN** 編集後の内容がそのまま `.agents/skills/e2e-conventions/SKILL.md` に残る
- **AND** kit の内容との差分が表示され、skip の一覧に載る

#### Scenario: 両方に内容の異なる実体がある
- **GIVEN** `.claude/skills/` と `.agents/skills/` の両方に、内容の異なる `e2e-conventions` の実体があるリポジトリ
- **WHEN** `--force` なしで `update` を実行する
- **THEN** どちらのファイルも変更されない
- **AND** 内容が食い違っていることが表示される

#### Scenario: 移行を dry-run で確認する
- **GIVEN** 旧配置のリポジトリ
- **WHEN** `update --dry-run` を実行する
- **THEN** 移行の予定が一覧に表示される
- **AND** ファイルは一切変更されない

### Requirement: config.yaml のスキル参照の更新
インストーラは、`openspec/config.yaml` の kit マーカー内にある旧パスの行を `.agents/skills/e2e-conventions/SKILL.md` を指す行へ置き換え、旧い行を残してはならない(MUST NOT)。

#### Scenario: 旧パスの行を含む config を更新する
- **GIVEN** マーカー内の行が `.claude/skills/e2e-conventions/SKILL.md` を指している `config.yaml`
- **WHEN** `update` を実行する
- **THEN** 実装規約を指す行は `.agents/skills/e2e-conventions/SKILL.md` を指す1行だけになる

#### Scenario: 利用者が追記した行を残す
- **GIVEN** 旧パスの kit 行に加えて、利用者が書いた行も context にある `config.yaml`
- **WHEN** `update` を実行する
- **THEN** 利用者が書いた行はそのまま残る

### Requirement: プリセット併用時の警告
`openspec/config.yaml` にプリセットがリンクされているとき、インストーラは、新しい change がプリセットのスキーマを使うため `test-plan` が作られない場合があることを警告しなければならない(MUST)。

#### Scenario: プリセットがリンクされている
- **GIVEN** `presets:` に1つ以上のプリセットがある `config.yaml`
- **WHEN** `install` または `update` を実行する
- **THEN** 警告に、change ごとに `--schema spec-driven-e2e` を指定する方法が示される
- **AND** 導入は完了し、終了コードは 0 になる
- **AND** `presets:` の内容は変更されない

#### Scenario: プリセットがリンクされていない
- **GIVEN** `presets:` がない、または空の `config.yaml`
- **WHEN** `install` を実行する
- **THEN** プリセットに関する警告は表示されない
