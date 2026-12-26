# test-plan-gate Specification

## Purpose

PR に含まれる OpenSpec の change について、E2E のテスト計画とタグ付きテストがそろっていることを CI で確かめ、計画のない変更がマージされるのを防ぐ。

## Requirements

### Requirement: 検証対象の change の選択
ゲートは、PR に差分があり、かつ PR の先頭コミットの `openspec/changes/` 直下に残っている change だけを検証しなければならない(MUST)。アーカイブ済みの change は対象に含めない。

#### Scenario: openspec の差分がない PR
- **GIVEN** `openspec/changes/` に差分がない PR
- **WHEN** ゲートを実行する
- **THEN** 対象がないことを表示し、終了コード 0 で終わる

#### Scenario: change をアーカイブするだけの PR
- **GIVEN** change のディレクトリを `openspec/changes/archive/` へ移しただけの PR
- **WHEN** ゲートを実行する
- **THEN** 終了コード 0 で終わる

#### Scenario: アーカイブと同時に内容を書き換えた PR
- **GIVEN** change をアーカイブへ移すと同時に、git が移動と判定できないほどファイルを書き換えた PR
- **WHEN** ゲートを実行する
- **THEN** 移動前の change を検証せず、終了コード 0 で終わる

#### Scenario: アーカイブと進行中の change が混在する PR
- **GIVEN** ある change をアーカイブし、別の change を追加した PR
- **WHEN** ゲートを実行する
- **THEN** 追加した change だけが検証される

### Requirement: test-plan とタグ付きテストの検証
ゲートは、対象の change に `test-plan.md` または `@<change-id>` タグ付きの E2E テストがないとき、その change を示すエラーを出して失敗しなければならない(MUST)。

#### Scenario: test-plan.md がない
- **GIVEN** 対象の change に `test-plan.md` がない PR
- **WHEN** ゲートを実行する
- **THEN** change の名前を含むエラーを表示し、0 以外の終了コードで終わる

#### Scenario: タグ付きテストがない
- **GIVEN** `test-plan.md` はあるが、`@<change-id>` を含む E2E テストがない PR
- **WHEN** ゲートを実行する
- **THEN** 足りないタグを含むエラーを表示し、0 以外の終了コードで終わる

#### Scenario: 両方そろっている
- **GIVEN** 対象のすべての change に `test-plan.md` とタグ付きの E2E テストがある PR
- **WHEN** ゲートを実行する
- **THEN** 終了コード 0 で終わる

### Requirement: 差分を取得できないときの失敗
ゲートは、比較元との差分を取得できないとき、対象なしとして成功してはならない(MUST NOT)。

#### Scenario: 比較元の ref が存在しない
- **GIVEN** 存在しない ref を比較元に指定した
- **WHEN** ゲートを実行する
- **THEN** git のエラーが表示され、0 以外の終了コードで終わる
