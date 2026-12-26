# e2e-schema Specification

## Purpose

OpenSpec 標準のワークフローに E2E のテスト観点を加えた `spec-driven-e2e` スキーマについて、作られるアーティファクトと AI に渡す指示を定める。

## Requirements

### Requirement: 上流スキーマの指示の維持
`spec-driven-e2e` の proposal、specs、design は、基準とする OpenSpec 2.4.2 の `spec-driven` と同じ指示とテンプレートを AI に渡さなければならない(MUST)。

#### Scenario: 標準スキーマと同じ指示を受け取る
- **GIVEN** OpenSpec 2.4.2 と、kit を導入したプロジェクト
- **WHEN** `spec-driven` の change と `spec-driven-e2e` の change で、proposal、specs、design の指示をそれぞれ取得する
- **THEN** 指示とテンプレートは両者で一致する

#### Scenario: strict 検証の規則が伝わる
- **WHEN** `spec-driven-e2e` の change で specs の指示を取得する
- **THEN** 要件の説明は 500 字以内にすること、シナリオには WHEN または GIVEN と THEN が必要なことが含まれる

### Requirement: test-plan アーティファクト
`spec-driven-e2e` は、specs のシナリオを E2E の観点へ翻訳した `test-plan.md` を、specs の後かつ tasks の前に作らせなければならない(MUST)。

#### Scenario: specs が未作成のとき
- **WHEN** specs がまだない change の状態を表示する
- **THEN** `test-plan` は specs を待っている状態で表示される
- **AND** `tasks` は `test-plan` も待っている状態で表示される

#### Scenario: test-plan の指示を取得する
- **WHEN** `test-plan` の指示を取得する
- **THEN** すべてのシナリオを E2E の対象か対象外かに振り分けること、E2E の観点に TP-001 からの連番を付けることが含まれる

### Requirement: E2E 実装タスクの配置
`spec-driven-e2e` の tasks の指示は、各 TP-ID の E2E 実装タスクを、その振る舞いを実装するタスクグループの中に置くよう求めなければならない(MUST)。

#### Scenario: tasks の指示を取得する
- **WHEN** `tasks` の指示を取得する
- **THEN** 1つの TP-ID につき E2E 実装タスクを1つ、チェックボックス形式で書くことが含まれる
- **AND** 必要なシード fixture のタスクを、同じグループ内で E2E 実装タスクより前に置くことが含まれる

#### Scenario: 複数のグループにまたがる TP-ID
- **WHEN** `tasks` の指示を取得する
- **THEN** 複数のグループにまたがる TP-ID は、振る舞いが完成する最後のグループに置くことが含まれる

#### Scenario: tasks のテンプレートを取得する
- **WHEN** `tasks` のテンプレートを取得する
- **THEN** E2E 実装タスクだけを集めた独立セクションは含まれない
