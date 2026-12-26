#!/usr/bin/env bash
# openspec-e2e-kit セルフテスト。npm test から呼ばれる。
# 破壊的操作はサンドボックス(/tmp 配下)に限定する。
set -uo pipefail

KIT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SANDBOX="${SANDBOX:-/tmp/kit-sandbox}"
REPORT_WORK="/tmp/kit-report-work"

# openspec init は 2.1 以降、既定で ~/.agents/skills にスキルを書き、~/.local/share/openspec に
# プロジェクトを登録する。開発者の環境に触れず、その設定にも左右されないよう HOME ごと隔離する。
ISOLATED_HOME="$(mktemp -d /tmp/kit-home.XXXXXX)"
trap 'rm -rf "$ISOLATED_HOME"' EXIT
export HOME="$ISOLATED_HOME"
unset CLAUDE_CONFIG_DIR CODEX_HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME
export OPENSPEC_TELEMETRY=0 OPENSPEC_NO_UPDATE_CHECK=1

pass_count=0
fail_count=0

ok()   { printf '  \033[32mPASS\033[0m %s\n' "$1"; pass_count=$((pass_count + 1)); }
ng()   { printf '  \033[31mFAIL\033[0m %s\n' "$1"; fail_count=$((fail_count + 1)); }
skip() { printf '  \033[33mSKIP\033[0m %s\n' "$1"; }
warn() { printf '  \033[33mWARN\033[0m %s\n' "$1"; }
step() { printf '\n\033[1m%s\033[0m\n' "$1"; }

assert_file() {
  if [ -f "$1" ]; then ok "$2"; else ng "$2 (missing: $1)"; fi
}
assert_grep() {
  # assert_grep <pattern> <file> <label>
  if grep -qF -- "$1" "$2" 2>/dev/null; then ok "$3"; else ng "$3 (pattern not found: $1)"; fi
}
assert_contains() {
  # assert_contains <pattern> <text> <label>
  if printf '%s' "$2" | grep -qF -- "$1"; then ok "$3"; else ng "$3 (missing: $1)"; fi
}

# HOME を隔離すると起動しない openspec(バージョン管理ツールの shim など)を、原因の分からない
# 失敗の山にせず、ここで理由を示して止める。CLI 自体が無い環境は従来どおり skip する。
openspec_version=""
if command -v openspec >/dev/null 2>&1; then
  if ! openspec_version="$(openspec --version 2>&1)"; then
    echo "openspec が隔離した HOME では起動しません: $(command -v openspec)" >&2
    printf '%s\n' "$openspec_version" | sed 's/^/    | /' >&2
    echo "HOME に依存する shim の場合は、openspec の実体があるディレクトリを PATH の先頭に置いて実行してください。" >&2
    exit 1
  fi
fi

# ------------------------------------------------------------------ (a)
step "(a) サンドボックスに最小の openspec プロジェクトを用意する"
case "$SANDBOX" in
  /tmp/*|/private/tmp/*) ;;
  *) echo "SANDBOX は /tmp 配下でなければなりません: $SANDBOX" >&2; exit 1 ;;
esac
rm -rf "$SANDBOX" "$REPORT_WORK"
mkdir -p "$SANDBOX/openspec/specs" "$SANDBOX/openspec/changes/archive"
touch "$SANDBOX/openspec/specs/.gitkeep" "$SANDBOX/openspec/changes/archive/.gitkeep"
cat > "$SANDBOX/openspec/config.yaml" <<'EOF'
schema: spec-driven

# Project context (optional)
# Example:
#   context: |
#     Tech stack: TypeScript
EOF
git -C "$SANDBOX" init -q
ok "sandbox 作成: $SANDBOX (openspec/config.yaml は schema: spec-driven)"

# ------------------------------------------------------------------ (b)
step "(b) install を実行する"
install_out="$(node "$KIT_ROOT/install.mjs" install --target "$SANDBOX" 2>&1)"
install_rc=$?
printf '%s\n' "$install_out" | sed 's/^/    | /'
if [ "$install_rc" -eq 0 ]; then ok "install が exit 0 で終了"; else ng "install が exit $install_rc で終了"; fi

# ------------------------------------------------------------------ (c)
step "(c) 配置とマージを検証する"
assert_file "$SANDBOX/openspec/schemas/spec-driven-e2e/schema.yaml" "スキーマ schema.yaml が配置された"
assert_file "$SANDBOX/openspec/schemas/spec-driven-e2e/templates/test-plan.md" "テンプレート test-plan.md が配置された"
assert_grep "E2E: test-plan.md の TP-ID" "$SANDBOX/openspec/schemas/spec-driven-e2e/templates/tasks.md" "tasks.md に E2E 実装タスクの記入例が入っている"
assert_grep "id: test-plan" "$SANDBOX/openspec/schemas/spec-driven-e2e/schema.yaml" "schema.yaml に test-plan アーティファクトがある"
assert_file "$SANDBOX/.agents/skills/e2e-conventions/SKILL.md" "スキル SKILL.md が配置された"
assert_file "$SANDBOX/scripts/e2e-report.mjs" "scripts/e2e-report.mjs が配置された"
assert_file "$SANDBOX/scripts/check-test-plan.sh" "scripts/check-test-plan.sh が配置された"
if [ -x "$SANDBOX/scripts/check-test-plan.sh" ]; then ok "check-test-plan.sh に実行権限がある"; else ng "check-test-plan.sh に実行権限がない"; fi
assert_file "$SANDBOX/tests/e2e/fixtures/README.md" "tests/e2e/fixtures/README.md が配置された"
assert_file "$SANDBOX/playwright.config.ts" "playwright.config.ts として設置された (.example が外れた)"
if [ -f "$SANDBOX/playwright.config.example.ts" ]; then
  ng "playwright.config.example.ts が残っている"
else
  ok "playwright.config.example.ts は設置されていない"
fi
assert_grep "# --- openspec-e2e-kit ---" "$SANDBOX/openspec/config.yaml" "config.yaml にマーカーブロックが追記された"
assert_grep ".agents/skills/e2e-conventions/SKILL.md" "$SANDBOX/openspec/config.yaml" "config.yaml に context 追記内容が入っている"
assert_grep "schema: spec-driven-e2e" "$SANDBOX/openspec/config.yaml" "openspec init 既定の schema: spec-driven を spec-driven-e2e へ切り替えた"
assert_contains "schema: spec-driven → spec-driven-e2e" "$install_out" "schema の切り替えを報告した"
assert_file "$SANDBOX/.openspec-e2e-kit.json" ".openspec-e2e-kit.json が書かれた"
if node -e "const j=require('$SANDBOX/.openspec-e2e-kit.json'); process.exit(j.version && j.installedAt ? 0 : 1)"; then
  ok ".openspec-e2e-kit.json に version と installedAt がある"
else
  ng ".openspec-e2e-kit.json の内容が不正"
fi

# ------------------------------------------------------------------ (d)
step "(d) 2回目の install が冪等であることを検証する"
before_hash="$(find "$SANDBOX" -type f -not -path '*/.git/*' -not -name '.openspec-e2e-kit.json' -exec shasum {} \; | sort | shasum)"
second_out="$(node "$KIT_ROOT/install.mjs" install --target "$SANDBOX" 2>&1)"
second_rc=$?
printf '%s\n' "$second_out" | sed 's/^/    | /'
after_hash="$(find "$SANDBOX" -type f -not -path '*/.git/*' -not -name '.openspec-e2e-kit.json' -exec shasum {} \; | sort | shasum)"
if [ "$second_rc" -eq 0 ]; then ok "2回目の install が exit 0"; else ng "2回目の install が exit $second_rc"; fi
if [ "$before_hash" = "$after_hash" ]; then
  ok "2回目の install でファイル内容が一切変化しない(冪等)"
else
  ng "2回目の install でファイルが変化した(冪等でない)"
fi
assert_contains "変更はありません" "$second_out" "2回目は「変更はありません」と報告する"

# ------------------------------------------------------------------ (e)
step "(e) sandbox 内でスキーマを validate する"
if command -v openspec >/dev/null 2>&1; then
  validate_out="$(cd "$SANDBOX" && openspec schema validate spec-driven-e2e 2>&1)"
  validate_rc=$?
  printf '%s\n' "$validate_out" | sed 's/^/    | /'
  if [ "$validate_rc" -eq 0 ]; then
    ok "openspec schema validate spec-driven-e2e が通る"
  else
    ng "openspec schema validate spec-driven-e2e が失敗 (exit $validate_rc)"
  fi
else
  skip "openspec CLI が無いため schema validate を省略"
fi

# ------------------------------------------------------------------ (f)
step "(f) e2e-report.mjs をフィクスチャで検証する"
mkdir -p "$REPORT_WORK/openspec/changes/demo-change"
cat > "$REPORT_WORK/openspec/changes/demo-change/test-plan.md" <<'EOF'
# Test Plan
| TP-ID | 対応シナリオ |
|-------|-------------|
| TP-001 | 注文できる |
| TP-002 | 在庫切れは注文できない |
| TP-003 | カート件数が増える |
| TP-004 | 未実装の観点(欠落検知用) |
EOF
report_out="$(cd "$REPORT_WORK" && node "$KIT_ROOT/payload/scripts/e2e-report.mjs" demo-change "$KIT_ROOT/test/fixtures/sample-results.json" 2>&1)"
report_rc=$?
printf '%s\n' "$report_out" | sed 's/^/    | /'
assert_contains "| TP-001 |" "$report_out" "TP-001 の行が出力される"
assert_contains "| pass |" "$report_out" "pass のテストが結果表に出る"
assert_contains "| fail |" "$report_out" "fail のテストが結果表に出る"
assert_contains "⚠ |" "$report_out" "フレークがマークされる"
assert_contains "TP-004" "$report_out" "欠落 TP-ID が警告に出る"
assert_contains "カバレッジ欠落" "$report_out" "カバレッジ欠落の警告文が出る"
if [ "$report_rc" -eq 3 ]; then ok "失敗テストがあるとき exit 3 ($report_rc)"; else ng "失敗テストがあるのに exit $report_rc (期待: 3)"; fi

# 終了コードの3系統を検証する。フィクスチャから失敗 spec を落としたものを派生させる。
node -e "
  const fs = require('fs');
  const r = JSON.parse(fs.readFileSync(process.argv[1], 'utf8'));
  const strip = s => ({
    ...s,
    specs: (s.specs ?? []).filter(sp => sp.ok),
    ...(s.suites ? { suites: s.suites.map(strip) } : {}),
  });
  r.suites = r.suites.map(strip);
  fs.writeFileSync(process.argv[2], JSON.stringify(r));
" "$KIT_ROOT/test/fixtures/sample-results.json" "$REPORT_WORK/pass-only.json"

# 全 pass + 欠落あり(TP-002/TP-004 が未実行) → 1
(cd "$REPORT_WORK" && node "$KIT_ROOT/payload/scripts/e2e-report.mjs" demo-change pass-only.json >/dev/null 2>&1)
rc_gap=$?
if [ "$rc_gap" -eq 1 ]; then ok "全 pass でカバレッジ欠落のみのとき exit 1"; else ng "カバレッジ欠落のみで exit $rc_gap (期待: 1)"; fi

# 全 pass + 欠落なし → 0
mkdir -p "$REPORT_WORK/openspec/changes/clean-change"
printf '| TP-001 | a |\n| TP-003 | c |\n' > "$REPORT_WORK/openspec/changes/clean-change/test-plan.md"
(cd "$REPORT_WORK" && node "$KIT_ROOT/payload/scripts/e2e-report.mjs" clean-change pass-only.json >/dev/null 2>&1)
rc_clean=$?
if [ "$rc_clean" -eq 0 ]; then ok "全 pass かつ欠落なしのとき exit 0"; else ng "問題なしなのに exit $rc_clean (期待: 0)"; fi

# 読めないファイル → 2
(cd "$REPORT_WORK" && node "$KIT_ROOT/payload/scripts/e2e-report.mjs" clean-change no-such-file.json >/dev/null 2>&1)
rc_err=$?
if [ "$rc_err" -eq 2 ]; then ok "results.json が読めないとき exit 2"; else ng "入力エラーで exit $rc_err (期待: 2)"; fi

# 鮮度検出: 周回ごとの実行で前の周の JSON を読んでしまう事故を防ぐ
assert_contains "実行開始:" "$report_out" "レポートに実行開始時刻が出力される"

# startTime を実行時に書き換えて、fresh / stale / stats なし の3系統を作る
node -e "
  const fs = require('fs');
  const base = JSON.parse(fs.readFileSync(process.argv[1], 'utf8'));
  const write = (name, mutate) => {
    const r = JSON.parse(JSON.stringify(base));
    mutate(r);
    fs.writeFileSync(process.argv[2] + '/' + name, JSON.stringify(r));
  };
  write('fresh.json', r => { r.stats.startTime = new Date().toISOString(); });
  write('stale.json', r => { r.stats.startTime = new Date(Date.now() - 3600e3).toISOString(); });
  write('nostats.json', r => { delete r.stats; });
" "$KIT_ROOT/test/fixtures/sample-results.json" "$REPORT_WORK"

(cd "$REPORT_WORK" && node "$KIT_ROOT/payload/scripts/e2e-report.mjs" demo-change fresh.json --max-age 300 >/dev/null 2>&1)
rc_fresh=$?
if [ "$rc_fresh" -eq 3 ]; then ok "--max-age 内なら鮮度チェックを通過し通常の終了コードになる ($rc_fresh)"; else ng "新鮮な JSON で exit $rc_fresh (期待: 3)"; fi

stale_out="$(cd "$REPORT_WORK" && node "$KIT_ROOT/payload/scripts/e2e-report.mjs" demo-change stale.json --max-age 300 2>&1)"
rc_stale=$?
if [ "$rc_stale" -eq 2 ]; then ok "--max-age を超えた古い JSON は exit 2 で中断する ($rc_stale)"; else ng "古い JSON で exit $rc_stale (期待: 2)"; fi
assert_contains "前の周の結果を読んでいる可能性" "$stale_out" "古い JSON のとき原因の説明が出る"
if printf '%s' "$stale_out" | grep -qF '| TP-'; then
  ng "古い JSON なのに結果表を出力した(誤報告の温床)"
else
  ok "古い JSON では結果表を出さずに中断する"
fi

(cd "$REPORT_WORK" && node "$KIT_ROOT/payload/scripts/e2e-report.mjs" demo-change nostats.json --max-age 300 >/dev/null 2>&1)
rc_nostats=$?
if [ "$rc_nostats" -eq 2 ]; then ok "実行時刻が無い JSON は検証不能として exit 2 (fail closed)"; else ng "stats 無しで exit $rc_nostats (期待: 2)"; fi

# --max-age 未指定なら鮮度で落とさない(既定の挙動は変えない)
(cd "$REPORT_WORK" && node "$KIT_ROOT/payload/scripts/e2e-report.mjs" demo-change stale.json >/dev/null 2>&1)
rc_noflag=$?
if [ "$rc_noflag" -eq 3 ]; then ok "--max-age 未指定なら古い JSON でも従来どおり動く ($rc_noflag)"; else ng "--max-age 未指定で exit $rc_noflag (期待: 3)"; fi

# 真の失敗(retries により results が2件ある)をフレーク扱いしないこと
flaky_marks="$(printf '%s' "$report_out" | grep -c '⚠ |')"
if [ "$flaky_marks" -eq 1 ]; then
  ok "フレークは1件だけ(失敗テストをフレーク扱いしない)"
else
  ng "フレークマークが $flaky_marks 件ある(期待: 1件)"
fi

# npx github: は git の内容を配るため、payload が .gitignore に掛かると配布物から黙って抜ける
if git -C "$KIT_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  ignored="$(cd "$KIT_ROOT" && find payload -type f ! -name .DS_Store | git check-ignore --no-index --stdin)"
  if [ -z "$ignored" ]; then ok "payload のファイルが .gitignore に掛かっていない"; else ng "payload のファイルが .gitignore に掛かっている: $ignored"; fi
else
  skip "git リポジトリではないため、payload と .gitignore の照合を省略"
fi

# ------------------------------------------------------------------ dry-run
step "(g) --dry-run が書き込みゼロで動作一覧を出す"
dry_target="/tmp/kit-dryrun-target"
rm -rf "$dry_target"
dry_out="$(node "$KIT_ROOT/install.mjs" --dry-run --target "$dry_target" 2>&1)"
dry_rc=$?
assert_contains "create  scripts/e2e-report.mjs" "$dry_out" "dry-run が作成予定を一覧表示する"
if [ ! -e "$dry_target" ]; then ok "dry-run で対象に一切書き込まない"; else ng "dry-run が $dry_target に書き込んだ"; fi
if [ "$dry_rc" -eq 0 ]; then ok "dry-run が exit 0"; else ng "dry-run が exit $dry_rc"; fi

# ------------------------------------------------------------------ (h)
step "(h) 既存ファイルがある対象での差分ハンドリング"
alt="/tmp/kit-alt-target"
rm -rf "$alt"
mkdir -p "$alt/openspec"
git -C "$alt" init -q 2>/dev/null || mkdir -p "$alt/.git"
printf 'export default { testDir: "./e2e" };\n' > "$alt/playwright.config.ts"
node "$KIT_ROOT/install.mjs" install --target "$alt" >/dev/null 2>&1
assert_file "$alt/playwright.config.example.ts" "既存 playwright.config.ts があると .example.ts で配置される"
assert_grep 'testDir: "./e2e"' "$alt/playwright.config.ts" "既存 playwright.config.ts は上書きされない"

# payload と異なる内容へ書き換えて、diff 表示 + skip になることを確認
printf '# locally modified\n' >> "$alt/scripts/e2e-report.mjs"
diff_out="$(node "$KIT_ROOT/install.mjs" install --target "$alt" 2>&1)"
assert_contains "差分あり" "$diff_out" "差分のあるファイルで diff を表示する"
assert_contains "-# locally modified" "$diff_out" "unified diff に削除行が出る"
assert_contains "skip しました" "$diff_out" "skip したファイルを一覧表示する"
assert_grep "# locally modified" "$alt/scripts/e2e-report.mjs" "skip なので対象ファイルは変更されない"

force_out="$(node "$KIT_ROOT/install.mjs" update --target "$alt" --force 2>&1)"
assert_contains "更新" "$force_out" "update サブコマンドは「更新」と表示する"
if grep -qF "# locally modified" "$alt/scripts/e2e-report.mjs"; then
  ng "--force でも上書きされていない"
else
  ok "--force で差分ファイルを上書きする"
fi

# ------------------------------------------------------------------ (i)
step "(i) スキーマが実際の change フローで機能することを検証する"
# schema validate は構造しか見ないため、openspec 本体のアップグレードで
# アーティファクトのパイプラインや context の受け渡しが壊れても検出できない。
# config.yaml が無い対象へ導入し、実際に change を作って確認する。
if ! command -v openspec >/dev/null 2>&1; then
  skip "openspec CLI が無いため change フローの検証を省略"
else
  pipe="/tmp/kit-pipeline-target"
  rm -rf "$pipe"
  mkdir -p "$pipe"
  git -C "$pipe" init -q
  node "$KIT_ROOT/install.mjs" install --target "$pipe" >/dev/null 2>&1

  # config.yaml が無い対象では新規作成され、schema が spec-driven-e2e になる
  assert_grep "schema: spec-driven-e2e" "$pipe/openspec/config.yaml" "config.yaml が無い対象では schema: spec-driven-e2e で新規作成される"

  new_out="$(cd "$pipe" && openspec new change demo-change 2>&1)"
  status_out="$(cd "$pipe" && openspec status --change demo-change 2>&1)"
  printf '%s\n' "$status_out" | sed 's/^/    | /'

  assert_contains "Schema: spec-driven-e2e" "$status_out" "config.yaml から spec-driven-e2e が自動検出される"
  assert_contains "test-plan (blocked by: specs)" "$status_out" "test-plan が specs に依存してパイプラインに現れる"
  assert_contains "tasks (blocked by: specs, design, test-plan)" "$status_out" "tasks の依存に test-plan が入っている"

  instr_out="$(cd "$pipe" && openspec instructions test-plan --change demo-change 2>&1)"
  assert_contains "<project_context>" "$instr_out" "test-plan の instructions に project_context が含まれる"
  assert_contains ".agents/skills/e2e-conventions/SKILL.md" "$instr_out" "config.yaml の context 追記が instructions に届いている"
  assert_contains "TP-NNN" "$instr_out" "タグ規約が instructions に届いている"
fi

# ------------------------------------------------------------------ (j)
step "(j) E2E ルートを Playwright 設定から自動判別する"
# PostAll のような frontend/ 配下に Playwright がある構成では、payload の
# tests/e2e/ をそのまま配置すると毎回手作業の付け替えが必要になる。
mono="/tmp/kit-monorepo"
rm -rf "$mono"
mkdir -p "$mono/openspec" "$mono/frontend/e2e"
git -C "$mono" init -q
cat > "$mono/frontend/playwright.config.ts" <<'EOF'
import { defineConfig } from '@playwright/test'
export default defineConfig({
  testDir: './e2e',
  retries: 1,
})
EOF

mono_out="$(node "$KIT_ROOT/install.mjs" install --target "$mono" 2>&1)"
mono_rc=$?
printf '%s\n' "$mono_out" | sed 's/^/    | /'
if [ "$mono_rc" -eq 0 ]; then ok "monorepo 構成で install が exit 0"; else ng "install が exit $mono_rc"; fi
assert_contains "E2E ルート: frontend/e2e" "$mono_out" "frontend/playwright.config.ts の testDir から frontend/e2e を検出する"

# 配置先が検出したルートに読み替わる
assert_file "$mono/frontend/e2e/fixtures/README.md" "fixtures README が frontend/e2e/ に配置される"
if [ -e "$mono/tests" ]; then ng "既定パス tests/ が作られてしまった"; else ok "既定パス tests/ は作られない"; fi

# 内容の E2E ルートも置換される
assert_grep "frontend/e2e/pages/" "$mono/.agents/skills/e2e-conventions/SKILL.md" "SKILL.md の POM パスが置換される"
assert_grep "frontend/e2e/fixtures/" "$mono/.agents/skills/e2e-conventions/SKILL.md" "SKILL.md の fixtures パスが置換される"
assert_grep "frontend/e2e/mocks/" "$mono/.agents/skills/e2e-conventions/SKILL.md" "SKILL.md の mocks パスが置換される"
assert_grep "frontend/e2e/" "$mono/scripts/check-test-plan.sh" "check-test-plan.sh の grep 対象が置換される"
assert_grep "frontend/e2e/fixtures/README.md" "$mono/openspec/schemas/spec-driven-e2e/schema.yaml" "schema.yaml の instruction のパスが置換される"
if grep -q 'tests/e2e' "$mono/.agents/skills/e2e-conventions/SKILL.md" "$mono/scripts/check-test-plan.sh"; then
  ng "置換漏れの tests/e2e が残っている"
else
  ok "置換対象ファイルに tests/e2e が残っていない"
fi

# 既存の Playwright 設定がルート以外にある場合、ルートに2つ目を作らない
if [ -f "$mono/playwright.config.ts" ]; then
  ng "ルートに2つ目の playwright.config.ts が作られた"
else
  ok "ルートに2つ目の playwright.config.ts を作らない"
fi
assert_file "$mono/playwright.config.example.ts" "参考用に playwright.config.example.ts を配置する"
assert_grep "frontend/e2e" "$mono/playwright.config.example.ts" "example の testDir も置換される"

# スタンプに e2eRoot が記録される
if node -e "const j=require('$mono/.openspec-e2e-kit.json'); process.exit(j.e2eRoot === 'frontend/e2e' ? 0 : 1)"; then
  ok ".openspec-e2e-kit.json に e2eRoot が記録される"
else
  ng ".openspec-e2e-kit.json の e2eRoot が不正"
fi

# 冪等性: 置換後の内容と比較していないと2回目で毎回 diff が出る
mono_before="$(find "$mono" -type f -not -path '*/.git/*' -not -name '.openspec-e2e-kit.json' -exec shasum {} \; | sort | shasum)"
mono_second="$(node "$KIT_ROOT/install.mjs" install --target "$mono" 2>&1)"
mono_after="$(find "$mono" -type f -not -path '*/.git/*' -not -name '.openspec-e2e-kit.json' -exec shasum {} \; | sort | shasum)"
if [ "$mono_before" = "$mono_after" ]; then
  ok "置換込みでも2回目の install が無変更(冪等)"
else
  ng "2回目の install でファイルが変化した(置換後の内容と比較していない)"
fi
assert_contains "変更はありません" "$mono_second" "2回目は「変更はありません」と報告する"

# ------------------------------------------------------------------ (k)
step "(k) E2E ルートの明示指定と複数設定の扱い"
expl="/tmp/kit-explicit"
rm -rf "$expl"
mkdir -p "$expl/openspec"
git -C "$expl" init -q
expl_out="$(node "$KIT_ROOT/install.mjs" install --target "$expl" --e2e-root playwright/specs 2>&1)"
assert_contains "E2E ルート: playwright/specs" "$expl_out" "--e2e-root の指定が優先される"
assert_file "$expl/playwright/specs/fixtures/README.md" "指定したルートに配置される"
assert_grep "playwright/specs/pages/" "$expl/.agents/skills/e2e-conventions/SKILL.md" "指定したルートで内容が置換される"

# target の外を指す指定は拒否する
node "$KIT_ROOT/install.mjs" install --target "$expl" --e2e-root ../outside >/dev/null 2>&1
rc_escape=$?
if [ "$rc_escape" -eq 2 ]; then ok "'..' を含む --e2e-root を引数エラーで拒否する"; else ng "'..' 指定で exit $rc_escape (期待: 2)"; fi
node "$KIT_ROOT/install.mjs" install --target "$expl" --e2e-root /abs/path >/dev/null 2>&1
rc_abs=$?
if [ "$rc_abs" -eq 2 ]; then ok "絶対パスの --e2e-root を引数エラーで拒否する"; else ng "絶対パス指定で exit $rc_abs (期待: 2)"; fi

# 複数の Playwright 設定: 最も浅いものを採用し、対象外を警告表示する
multi="/tmp/kit-multi"
rm -rf "$multi"
mkdir -p "$multi/openspec" "$multi/packages/web" "$multi/packages/admin"
git -C "$multi" init -q
printf "export default { testDir: './e2e' }\n" > "$multi/packages/web/playwright.config.ts"
printf "export default { testDir: './e2e' }\n" > "$multi/packages/admin/playwright.config.ts"
multi_out="$(node "$KIT_ROOT/install.mjs" install --target "$multi" 2>&1)"
assert_contains "Playwright 設定が 2 件" "$multi_out" "複数設定を検出したことを報告する"
assert_contains "採用: packages/admin/playwright.config.ts" "$multi_out" "最も浅い(同深さなら名前順)設定を採用する"
assert_contains "対象外: packages/web/playwright.config.ts" "$multi_out" "対象外にした設定を列挙する"
assert_contains "--e2e-root" "$multi_out" "指定で上書きできることを案内する"
assert_file "$multi/packages/admin/e2e/fixtures/README.md" "採用した設定のルートに配置される"

# ------------------------------------------------------------------ (l)
step "(l) 旧形式のマーカーブロック(context: | ごと囲む形)を移行する"
legacy="/tmp/kit-legacy-sandbox"
rm -rf "$legacy"; mkdir -p "$legacy/openspec/specs"; git -C "$legacy" init -q
cat > "$legacy/openspec/config.yaml" <<'EOF'
schema: spec-driven-e2e

# --- openspec-e2e-kit ---
context: |
  E2Eテスト: Playwright。実装規約は .claude/skills/e2e-conventions/SKILL.md に従う。
  テストには必ず @<change-id> と @TP-NNN タグを付ける。
  Language: Japanese
# --- /openspec-e2e-kit ---
EOF
legacy_out="$(node "$KIT_ROOT/install.mjs" update --target "$legacy" 2>&1)"
assert_contains "旧形式のマーカーブロックを context の内側へ移行" "$legacy_out" "旧形式を検出して移行を報告する"
if grep -q '^context: |' "$legacy/openspec/config.yaml" && grep -q '^  # --- openspec-e2e-kit ---' "$legacy/openspec/config.yaml"; then
  ok "context: | がトップレベル、マーカーが context の内側になる"
else
  ng "移行後の形が不正"; sed 's/^/    | /' "$legacy/openspec/config.yaml"
fi
assert_grep "  Language: Japanese" "$legacy/openspec/config.yaml" "マーカー内にあった kit 以外の行(Language)を保持する"
if [ "$(grep -c 'E2Eテスト: Playwright' "$legacy/openspec/config.yaml")" = "1" ]; then ok "kit の行が重複しない"; else ng "kit の行が重複した"; fi
printf '  他ツールが追記した行\n' >> "$legacy/openspec/config.yaml"
legacy_hash="$(shasum "$legacy/openspec/config.yaml")"
node "$KIT_ROOT/install.mjs" update --target "$legacy" >/dev/null 2>&1
if [ "$legacy_hash" = "$(shasum "$legacy/openspec/config.yaml")" ]; then
  ok "移行後の update は冪等で、マーカー外に追記された行を消さない"
else
  ng "移行後の update で config.yaml が変化した"; sed 's/^/    | /' "$legacy/openspec/config.yaml"
fi
if command -v openspec >/dev/null 2>&1; then
  (cd "$legacy" && openspec new change legacy-check >/dev/null 2>&1)
  legacy_instr="$(cd "$legacy" && openspec instructions test-plan --change legacy-check 2>&1)"
  assert_contains "Language: Japanese" "$legacy_instr" "移行後の context が YAML として読める(Language が届く)"
  assert_contains "他ツールが追記した行" "$legacy_instr" "マーカー外の追記行も context として届く"
  assert_contains ".agents/skills/e2e-conventions/SKILL.md" "$legacy_instr" "kit の context 行も届く"
else
  skip "openspec CLI が無いため移行後の instructions 検証を省略"
fi

# OpenSpec 2.x の init --scope project は skillsScope: を最後のキーの直後、つまり旧形式のマーカーの中に書く
keys="/tmp/kit-legacy-keys"
# assert_config <expected-file> <label>  config.yaml の全文が期待と一致すること
assert_config() {
  local d
  if d="$(diff "$1" "$keys/openspec/config.yaml")"; then ok "$2"; else ng "$2"; printf '%s\n' "$d" | sed 's/^/    | /'; fi
}
rm -rf "$keys"; mkdir -p "$keys/openspec/specs"; git -C "$keys" init -q
cat > "$keys/openspec/config.yaml" <<'EOF'
schema: spec-driven-e2e

# --- openspec-e2e-kit ---
context: |
  E2Eテスト: Playwright。実装規約は .claude/skills/e2e-conventions/SKILL.md に従う。
  テストには必ず @<change-id> と @TP-NNN タグを付ける。
  Language: Japanese
skillsScope: project
rules:
  proposal:
    - |
      1行目

      3行目

# --- /openspec-e2e-kit ---
# 末尾のコメント
EOF
cat > "$keys/expected.yaml" <<'EOF'
schema: spec-driven-e2e

context: |
  Language: Japanese
  # --- openspec-e2e-kit ---
  E2Eテスト: Playwright。実装規約は .agents/skills/e2e-conventions/SKILL.md に従う。
  テストには必ず @<change-id> と @TP-NNN タグを付ける。
  # --- /openspec-e2e-kit ---
skillsScope: project
rules:
  proposal:
    - |
      1行目

      3行目

# 末尾のコメント
EOF
node "$KIT_ROOT/install.mjs" update --target "$keys" >/dev/null 2>&1
assert_config "$keys/expected.yaml" "旧形式のマーカー内にある独立した設定(skillsScope / rules)を context の外に保持する"
keys_out="$(node "$KIT_ROOT/install.mjs" update --target "$keys" 2>&1)"
assert_contains "変更はありません" "$keys_out" "独立した設定を外へ出した後の update は変更なし"

# 0.2.0〜0.3.0 の移行が、独立した設定を context: | の直後に押し込んで壊した config
cat > "$keys/openspec/config.yaml" <<'EOF'
schema: spec-driven-e2e

context: |
  Language: Japanese
skillsScope: project
  # --- openspec-e2e-kit ---
  E2Eテスト: Playwright。実装規約は .agents/skills/e2e-conventions/SKILL.md に従う。
  テストには必ず @<change-id> と @TP-NNN タグを付ける。
  # --- /openspec-e2e-kit ---
  他ツールが追記した行

# 末尾のコメント
EOF
cat > "$keys/expected.yaml" <<'EOF'
schema: spec-driven-e2e

context: |
  Language: Japanese
  # --- openspec-e2e-kit ---
  E2Eテスト: Playwright。実装規約は .agents/skills/e2e-conventions/SKILL.md に従う。
  テストには必ず @<change-id> と @TP-NNN タグを付ける。
  # --- /openspec-e2e-kit ---
  他ツールが追記した行
skillsScope: project

# 末尾のコメント
EOF
keys_out="$(node "$KIT_ROOT/install.mjs" update --target "$keys" 2>&1)"
assert_config "$keys/expected.yaml" "以前の移行で壊れた config.yaml を update で直す"
assert_contains "context に入り込んでいた設定を外へ移動" "$keys_out" "壊れた config.yaml を直したことを報告する"
keys_out="$(node "$KIT_ROOT/install.mjs" update --target "$keys" 2>&1)"
assert_contains "変更はありません" "$keys_out" "直した後の update は変更なし"

if [ -z "$openspec_version" ]; then
  skip "openspec CLI が無いため、OpenSpec が書いた skillsScope との共存の検証を省略"
elif ! openspec init --help 2>&1 | grep -q -- '--scope'; then
  skip "この openspec ($openspec_version) に --scope が無いため、OpenSpec が書いた skillsScope との共存の検証を省略"
else
  cat > "$keys/openspec/config.yaml" <<'EOF'
schema: spec-driven-e2e

# --- openspec-e2e-kit ---
context: |
  E2Eテスト: Playwright。実装規約は .claude/skills/e2e-conventions/SKILL.md に従う。
  テストには必ず @<change-id> と @TP-NNN タグを付ける。
# --- /openspec-e2e-kit ---
EOF
  (cd "$keys" && openspec init --tools claude --scope project --force --no-animation . >/dev/null 2>&1)
  assert_grep "skillsScope: project" "$keys/openspec/config.yaml" "openspec init --scope project が skillsScope を書く"
  node "$KIT_ROOT/install.mjs" update --target "$keys" >/dev/null 2>&1
  (cd "$keys" && openspec new change keys-check >/dev/null 2>&1)
  assert_grep "schema: spec-driven-e2e" "$keys/openspec/changes/keys-check/.openspec.yaml" "skillsScope があっても、移行後の change が spec-driven-e2e で作られる"
  keys_out="$(cd "$keys" && openspec instructions test-plan --change keys-check 2>&1)"
  assert_contains ".agents/skills/e2e-conventions/SKILL.md" "$keys_out" "skillsScope があっても、kit の context が届く"
fi

# ------------------------------------------------------------------ (m)
step "(m) openspec init より前に --language 付きで導入する"
preinit="/tmp/kit-preinit-sandbox"
rm -rf "$preinit"; mkdir -p "$preinit"; git -C "$preinit" init -q
preinit_out="$(node "$KIT_ROOT/install.mjs" --target "$preinit" --language Japanese 2>&1)"
assert_grep "  Language: Japanese" "$preinit/openspec/config.yaml" "--language の context を書き込む"
assert_contains "openspec init --tools" "$preinit_out" "未初期化を検出し、--language なしの init を案内する"
if command -v openspec >/dev/null 2>&1; then
  if (cd "$preinit" && openspec init --tools claude --no-animation . >/dev/null 2>&1); then
    ok "導入後の openspec init(--language なし)が成功する"
  else
    ng "導入後の openspec init が失敗した"
  fi
  # 2.1 以降の init は既定で HOME にスキルを書く。1.x はプロジェクト内に書く
  if [ -n "$(find "$ISOLATED_HOME" "$preinit" -path '*skills/openspec-propose/SKILL.md' 2>/dev/null)" ]; then
    ok "openspec init の書き込み先が隔離した HOME かサンドボックスの中にある"
  else
    ng "openspec init が隔離した HOME とサンドボックスの外に書き込んだ (HOME=$HOME)"
  fi
  assert_grep "schema: spec-driven-e2e" "$preinit/openspec/config.yaml" "init 後も schema が保持される"
  assert_grep "  Language: Japanese" "$preinit/openspec/config.yaml" "init 後も Language が保持される"
  (cd "$preinit" && openspec new change pre-check >/dev/null 2>&1)
  pre_instr="$(cd "$preinit" && openspec instructions test-plan --change pre-check 2>&1)"
  assert_contains "Language: Japanese" "$pre_instr" "Language が instructions に届く"
  assert_contains ".agents/skills/e2e-conventions/SKILL.md" "$pre_instr" "kit の context も instructions に届く"
  post_lang_out="$(node "$KIT_ROOT/install.mjs" update --target "$preinit" 2>&1)"
  assert_contains "変更はありません" "$post_lang_out" "init 後の update は変更なし"
else
  skip "openspec CLI が無いため init 連携の検証を省略"
fi
lang_warn_out="$(node "$KIT_ROOT/install.mjs" update --target "$SANDBOX" --language Japanese 2>&1)"
assert_contains "--language は反映しません" "$lang_warn_out" "既存 config.yaml に --language を指定すると警告のみ"

# ------------------------------------------------------------------ (n)
step "(n) no-op の update でスタンプを書き換えない"
stamp_before="$(shasum "$SANDBOX/.openspec-e2e-kit.json")"
sleep 1
node "$KIT_ROOT/install.mjs" update --target "$SANDBOX" >/dev/null 2>&1
if [ "$stamp_before" = "$(shasum "$SANDBOX/.openspec-e2e-kit.json")" ]; then
  ok ".openspec-e2e-kit.json が変化しない(git 差分を作らない)"
else
  ng ".openspec-e2e-kit.json が書き換わった"
fi

# ------------------------------------------------------------------ (o)
# payload のスキーマの fork 元。再 fork したらここも更新する。
OPENSPEC_BASE_VERSION="2.4.2"
step "(o) 上流の spec-driven から受け継いだ指示が古くなっていないことを検証する"
# schema.yaml を直接比べると YAML パーサーが要るため、AI に実際に届く instructions を比べる。
# proposal / specs / design は上流と完全一致、tasks は上流の指示文の後ろに kit の追記が続く。
if ! command -v openspec >/dev/null 2>&1; then
  skip "openspec CLI が無いため上流との比較を省略"
else
  parity="/tmp/kit-parity-sandbox"
  rm -rf "$parity"; mkdir -p "$parity"; git -C "$parity" init -q
  node "$KIT_ROOT/install.mjs" install --target "$parity" >/dev/null 2>&1
  (cd "$parity" && openspec new change upstream-check --schema spec-driven >/dev/null 2>&1)
  (cd "$parity" && openspec new change kit-check --schema spec-driven-e2e >/dev/null 2>&1)
  for artifact in proposal specs design tasks; do
    for side in upstream kit; do
      (cd "$parity" && openspec instructions "$artifact" --change "$side-check" --json 2>/dev/null) > "$parity/$side-$artifact.json"
    done
    mismatch="$(node -e '
      const [artifact, upstreamPath, kitPath] = process.argv.slice(1);
      const read = p => JSON.parse(require("fs").readFileSync(p, "utf8"));
      const upstream = read(upstreamPath), kit = read(kitPath);
      if (!upstream.instruction || !upstream.template) throw new Error("upstream instructions are empty");
      const bad = [];
      if (artifact === "tasks") {
        if (!kit.instruction.startsWith(upstream.instruction.trimEnd())) bad.push("instruction");
      } else {
        if (kit.instruction !== upstream.instruction) bad.push("instruction");
        if (kit.template !== upstream.template) bad.push("template");
      }
      console.log(bad.join(", "));
    ' "$artifact" "$parity/upstream-$artifact.json" "$parity/kit-$artifact.json" 2>&1)"
    if [ -z "$mismatch" ]; then
      ok "$artifact の指示が上流の spec-driven と一致する"
    else
      stale_msg="$artifact の指示が上流の spec-driven (openspec $openspec_version) と一致しない: $mismatch"
      if [ "$openspec_version" = "$OPENSPEC_BASE_VERSION" ]; then
        ng "$stale_msg"
      else
        # CLI を上げただけで無関係な開発を止めないよう、fork 元以外のバージョンでは警告にとどめる
        warn "$stale_msg。fork 元は $OPENSPEC_BASE_VERSION。README の「OpenSpec をアップグレードしたとき」に従い再 fork を検討する"
      fi
    fi
  done

  tasks_field() { node -e 'console.log(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"))[process.argv[2]])' "$parity/kit-tasks.json" "$1"; }
  tasks_instruction="$(tasks_field instruction)"
  tasks_template="$(tasks_field template)"
  assert_contains "exactly one E2E implementation task" "$tasks_instruction" "tasks の指示が TP-ID と E2E タスクの 1:1 対応を求める"
  assert_contains "inside the task group that implements the behavior" "$tasks_instruction" "tasks の指示が E2E タスクを実装グループの中に置くよう求める"
  assert_contains "the last group that completes the behavior" "$tasks_instruction" "複数グループにまたがる TP-ID の置き場所を示す"
  assert_contains "before it in the same group" "$tasks_instruction" "シード fixture のタスクを同じグループの前に置くよう求める"
  assert_contains "@TP-NNN" "$tasks_template" "tasks のテンプレートに E2E タスクの記入例がある"
  if printf '%s' "$tasks_template" | grep -qE '^## .*E2E'; then
    ng "tasks のテンプレートに E2E だけの独立セクションが残っている"
  else
    ok "tasks のテンプレートに E2E だけの独立セクションがない"
  fi

  specs_instruction="$(node -e 'console.log(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")).instruction)' "$parity/kit-specs.json")"
  assert_contains "to 500 characters or fewer" "$specs_instruction" "specs の指示に要件の 500 字制限が含まれる"
  assert_contains "MUST have a WHEN/GIVEN step (its trigger) and a THEN step" "$specs_instruction" "specs の指示に WHEN/GIVEN と THEN の必須条件が含まれる"
fi

# ------------------------------------------------------------------ (p)
step "(p) check-test-plan.sh が検証対象の change を正しく選ぶ"
gate="/tmp/kit-gate-sandbox"
rm -rf "$gate"; mkdir -p "$gate"
gate_git() { git -C "$gate" -c user.name=kit -c user.email=kit@example.invalid -c commit.gpgsign=false "$@"; }
gate_commit() { gate_git add -A && gate_git commit -qm "$1"; }
gate_branch() { gate_git checkout -q main && gate_git checkout -qb "$1"; }
gate_archive() {
  mkdir -p "$gate/openspec/changes/archive"
  gate_git mv openspec/changes/done-one openspec/changes/archive/2026-01-01-done-one
}
gate_add_change() { mkdir -p "$gate/openspec/changes/$1"; echo "# Proposal" > "$gate/openspec/changes/$1/proposal.md"; }
gate_add_plan() { echo "| TP-001 | a |" > "$gate/openspec/changes/$1/test-plan.md"; }
# gate_run <branch> [base]  → gate_out と gate_rc を設定する
gate_run() {
  gate_git checkout -q "$1"
  gate_out="$(cd "$gate" && bash "$KIT_ROOT/payload/scripts/check-test-plan.sh" "${2:-main}" 2>&1)"
  gate_rc=$?
}
gate_expect_ok() { if [ "$gate_rc" -eq 0 ]; then ok "$1"; else ng "$1 (exit $gate_rc: $gate_out)"; fi; }
gate_expect_fail() { if [ "$gate_rc" -ne 0 ]; then ok "$1"; else ng "$1 (exit 0: $gate_out)"; fi; }

git -C "$gate" init -q
git -C "$gate" symbolic-ref HEAD refs/heads/main
gate_add_change done-one
seq 1 40 > "$gate/openspec/changes/done-one/tasks.md"
mkdir -p "$gate/tests/e2e"; echo "// no tags" > "$gate/tests/e2e/base.spec.ts"
gate_commit base

gate_branch code-only; echo x > "$gate/app.txt"; gate_commit code-only
gate_run code-only
gate_expect_ok "openspec の差分がない PR は成功する"
assert_contains "openspec change の差分なし" "$gate_out" "対象がないことを表示する"

gate_branch archive-only; gate_archive; gate_commit archive-only
gate_run archive-only
gate_expect_ok "change をアーカイブするだけの PR は成功する"

gate_branch archive-rewrite; gate_archive
seq 1000 1400 > "$gate/openspec/changes/archive/2026-01-01-done-one/tasks.md"
gate_commit archive-rewrite
gate_run archive-rewrite
assert_contains "openspec/changes/done-one/" "$(gate_git diff --name-only main...HEAD)" "(前提) 大きく書き換えると git は移動前のパスも差分に出す"
gate_expect_ok "アーカイブと同時に内容を書き換えた PR は成功する"

gate_branch mixed; gate_archive; gate_add_change new-one; gate_commit mixed
gate_run mixed
gate_expect_fail "アーカイブと進行中の change が混在する PR では進行中の change を検証する"
assert_contains "new-one に test-plan.md がありません" "$gate_out" "混在時のエラーが進行中の change を示す"
if printf '%s' "$gate_out" | grep -qF "done-one"; then ng "混在時にアーカイブした change まで検証した"; else ok "混在時にアーカイブした change は検証しない"; fi

gate_branch no-plan; gate_add_change needs-plan; gate_commit no-plan
gate_run no-plan
gate_expect_fail "test-plan.md がない change は失敗する"
assert_contains "needs-plan に test-plan.md がありません" "$gate_out" "test-plan.md がない change の名前を表示する"

gate_branch no-tag; gate_add_change needs-tag; gate_add_plan needs-tag; gate_commit no-tag
gate_run no-tag
gate_expect_fail "タグ付きテストがない change は失敗する"
assert_contains "@needs-tag タグ付きの E2E テスト" "$gate_out" "足りないタグを表示する"

gate_branch complete; gate_add_change all-set; gate_add_plan all-set
echo "test('x', { tag: ['@all-set', '@TP-001'] }, async () => {});" > "$gate/tests/e2e/all-set.spec.ts"
gate_commit complete
gate_run complete
gate_expect_ok "test-plan.md とタグ付きテストがそろった change は成功する"

gate_run code-only no-such-ref
gate_expect_fail "比較元の ref が存在しないときは対象なしとして成功しない"
assert_contains "no-such-ref" "$gate_out" "比較元の ref が原因だとわかる git のエラーを表示する"

# ------------------------------------------------------------------ (q)
step "(q) スキルの実体を .agents/skills に置き、.claude/skills からリンクする"
SKILL=".agents/skills/e2e-conventions"
SKILL_LINK=".claude/skills/e2e-conventions"
KIT_SKILL="$KIT_ROOT/payload/$SKILL/SKILL.md"

skill_target() { rm -rf "$1"; mkdir -p "$1/openspec"; git -C "$1" init -q; }
# v0.2.0 までの配置(.claude/skills に実体、config.yaml も旧パス)を作る
skill_legacy() {
  skill_target "$1"
  node "$KIT_ROOT/install.mjs" --target "$1" >/dev/null 2>&1
  if [ -d "$1/$SKILL" ] && [ -L "$1/$SKILL_LINK" ]; then rm "$1/$SKILL_LINK"; mv "$1/$SKILL" "$1/$SKILL_LINK"; rmdir "$1/.agents/skills" "$1/.agents"; fi
  sed "s#\.agents/skills/e2e-conventions#$SKILL_LINK#" "$1/openspec/config.yaml" > "$1/config.tmp" && mv "$1/config.tmp" "$1/openspec/config.yaml"
}
# ファイルの内容とリンク先をまとめたハッシュ。無変更の確認に使う
tree_hash() {
  (cd "$1" && find . -path ./.git -prune -o \( -type f -o -type l \) -print | sort | while read -r f; do
    if [ -L "$f" ]; then echo "$f -> $(readlink "$f")"; else shasum "$f"; fi
  done | shasum)
}
assert_linked() {
  if [ -d "$1/$SKILL" ] && [ ! -L "$1/$SKILL" ] && [ "$(readlink "$1/$SKILL_LINK")" = "../../$SKILL" ] && [ -f "$1/$SKILL_LINK/SKILL.md" ]; then
    ok "$2"
  else
    ng "$2 ($(ls -ld "$1/$SKILL" "$1/$SKILL_LINK" 2>&1 | tr '\n' ' '))"
  fi
}

sk="/tmp/kit-skill-new"; skill_target "$sk"
node "$KIT_ROOT/install.mjs" --target "$sk" >/dev/null 2>&1
assert_linked "$sk" "新規導入で実体が .agents に置かれ、.claude は相対リンクになる"
sk_before="$(tree_hash "$sk")"
sk_out="$(node "$KIT_ROOT/install.mjs" update --target "$sk" 2>&1)"
if [ "$sk_before" = "$(tree_hash "$sk")" ]; then ok "リンク形式の2回目はファイルもリンクも変化しない"; else ng "リンク形式の2回目で変化した"; fi
assert_contains "変更はありません" "$sk_out" "リンク形式の2回目は「変更はありません」と報告する"

sk="/tmp/kit-skill-nolink"; skill_target "$sk"
node --import "$KIT_ROOT/test/fixtures/deny-symlink.mjs" "$KIT_ROOT/install.mjs" --target "$sk" >/dev/null 2>&1
sk_rc=$?
if [ "$sk_rc" -eq 0 ]; then ok "リンクを作れない環境でも exit 0"; else ng "リンクを作れない環境で exit $sk_rc"; fi
if [ ! -L "$sk/$SKILL_LINK" ] && cmp -s "$sk/$SKILL_LINK/SKILL.md" "$sk/$SKILL/SKILL.md"; then
  ok "リンクを作れない環境では同じ内容の通常ファイルを置く"
else
  ng "リンクを作れない環境で .claude 側にスキルが無い"
fi
sk_out="$(node --import "$KIT_ROOT/test/fixtures/deny-symlink.mjs" "$KIT_ROOT/install.mjs" update --target "$sk" 2>&1)"
assert_contains "変更はありません" "$sk_out" "リンクを作れない環境でも2回目は「変更はありません」と報告する"

# assert_copy_synced <e2eRoot> <label>  両方が同じ内容で、指定した E2E ルートに書き換わっていること
assert_copy_synced() {
  if cmp -s "$sk/$SKILL_LINK/SKILL.md" "$sk/$SKILL/SKILL.md" && grep -qF "$1/pages/" "$sk/$SKILL_LINK/SKILL.md" \
    && ! grep -qF "tests/e2e" "$sk/$SKILL_LINK/SKILL.md"; then ok "$2"; else ng "$2"; fi
}
sk_out="$(node --import "$KIT_ROOT/test/fixtures/deny-symlink.mjs" "$KIT_ROOT/install.mjs" update --force --e2e-root qa/e2e --target "$sk" 2>&1)"
assert_copy_synced qa/e2e "リンクを作れない環境で E2E ルートを変えても、コピーと実体の内容が揃う"
if printf '%s' "$sk_out" | grep -qF "内容が異なる"; then ng "kit 自身が更新したコピーを食い違いとして警告した"; else ok "kit 自身が更新したコピーを食い違いとして警告しない"; fi

sk_out="$(node "$KIT_ROOT/install.mjs" update --dry-run --target "$sk" 2>&1)"
assert_contains "link    $SKILL_LINK → $SKILL" "$sk_out" "コピーをリンクに置き換える予定を dry-run が表示する"
node "$KIT_ROOT/install.mjs" update --target "$sk" >/dev/null 2>&1
assert_linked "$sk" "リンクを作れるようになったら、同じ内容のコピーをリンクに置き換える"

sk="/tmp/kit-skill-relink"; skill_target "$sk"
node --import "$KIT_ROOT/test/fixtures/deny-symlink.mjs" "$KIT_ROOT/install.mjs" --target "$sk" >/dev/null 2>&1
node "$KIT_ROOT/install.mjs" update --force --e2e-root qa/e2e --target "$sk" >/dev/null 2>&1
assert_linked "$sk" "コピーの更新とリンクへの置き換えが同時に起きてもリンクになる"
assert_copy_synced qa/e2e "置き換えたリンクから更新後の内容を読める"

sk="/tmp/kit-skill-tmpname"; skill_target "$sk"
mkdir -p "$sk/.claude/skills"; echo mine > "$sk/$SKILL_LINK.kit-tmp"
node "$KIT_ROOT/install.mjs" --target "$sk" >/dev/null 2>&1
assert_linked "$sk" "一時ファイルに似た名前のファイルがあってもリンクを作る"
if [ "$(cat "$sk/$SKILL_LINK.kit-tmp" 2>/dev/null)" = "mine" ]; then ok "利用者が置いた e2e-conventions.kit-tmp を消さない"; else ng "利用者が置いた e2e-conventions.kit-tmp を消した"; fi
if [ "$(ls -A "$sk/.claude/skills" | tr '\n' ' ')" = "e2e-conventions e2e-conventions.kit-tmp " ]; then ok "作業用の一時ファイルを残さない"; else ng "作業用の一時ファイルが残った: $(ls -A "$sk/.claude/skills" | tr '\n' ' ')"; fi

sk="/tmp/kit-skill-shared"; skill_target "$sk"
mkdir -p "$sk/.agents/skills" "$sk/.claude"; ln -s ../.agents/skills "$sk/.claude/skills"
node "$KIT_ROOT/install.mjs" --target "$sk" >/dev/null 2>&1
if [ ! -L "$sk/$SKILL" ] && cmp -s "$sk/$SKILL/SKILL.md" "$KIT_SKILL" && [ "$(ls "$sk/.agents/skills")" = "e2e-conventions" ]; then
  ok ".claude/skills 自体が .agents/skills へのリンクなら、実体を1つだけ置く"
else
  ng ".claude/skills が共有リンクのとき配置が不正 ($(ls -l "$sk/.agents/skills" 2>&1 | tr '\n' ' '))"
fi

sk="/tmp/kit-skill-legacy"; skill_legacy "$sk"
printf '  利用者が書いた行\n' >> "$sk/openspec/config.yaml"
sk_before="$(tree_hash "$sk")"
sk_out="$(node "$KIT_ROOT/install.mjs" update --dry-run --target "$sk" 2>&1)"
if [ "$sk_before" = "$(tree_hash "$sk")" ]; then ok "移行の dry-run は何も変更しない"; else ng "移行の dry-run でファイルが変化した"; fi
assert_contains "move    $SKILL_LINK → $SKILL" "$sk_out" "dry-run が移行の予定を表示する"
if printf '%s' "$sk_out" | grep -qF "create  $SKILL/"; then ng "dry-run が移行するだけのファイルを create と表示した"; else ok "dry-run は移行するだけのファイルを create と表示しない"; fi
sk_out="$(node "$KIT_ROOT/install.mjs" update --target "$sk" 2>&1)"
assert_linked "$sk" "旧配置のスキルを .agents へ移し、.claude をリンクにする"
assert_contains "$SKILL へ移行" "$sk_out" "移行したことを表示する"
if [ "$(grep -c '実装規約は' "$sk/openspec/config.yaml")" = "1" ] && grep -qF "$SKILL/SKILL.md" "$sk/openspec/config.yaml"; then
  ok "config.yaml の kit 行が新しいパスの1行だけになる"
else
  ng "config.yaml に旧い kit 行が残った"; sed 's/^/    | /' "$sk/openspec/config.yaml"
fi
assert_grep "  利用者が書いた行" "$sk/openspec/config.yaml" "config.yaml の利用者の行は残る"
sk_out="$(node "$KIT_ROOT/install.mjs" update --target "$sk" 2>&1)"
assert_contains "変更はありません" "$sk_out" "移行後の update は変更なし"

sk="/tmp/kit-skill-edited"; skill_legacy "$sk"
printf '# チーム独自の規約\n' >> "$sk/$SKILL_LINK/SKILL.md"
mkdir -p "$sk/$SKILL_LINK/references"; echo team > "$sk/$SKILL_LINK/references/team.md"
sk_out="$(node "$KIT_ROOT/install.mjs" update --target "$sk" 2>&1)"
assert_linked "$sk" "編集済みのスキルも .agents へ移してリンクにする"
assert_grep "# チーム独自の規約" "$sk/$SKILL/SKILL.md" "編集した内容が移行後も残る"
assert_file "$sk/$SKILL/references/team.md" "利用者が足したファイルも一緒に移る"
assert_contains "-# チーム独自の規約" "$sk_out" "kit の内容との差分を表示する"
assert_contains "- $SKILL/SKILL.md" "$sk_out" "編集済みのスキルが skip の一覧に載る"

sk="/tmp/kit-skill-both"; skill_legacy "$sk"
mkdir -p "$sk/.agents/skills"; cp -R "$sk/$SKILL_LINK" "$sk/$SKILL"
printf '# claude 側の編集\n' >> "$sk/$SKILL_LINK/SKILL.md"
printf '# agents 側の編集\n' >> "$sk/$SKILL/SKILL.md"
sk_before="$(shasum "$sk/$SKILL_LINK/SKILL.md" "$sk/$SKILL/SKILL.md")"
sk_out="$(node "$KIT_ROOT/install.mjs" update --target "$sk" 2>&1)"
if [ "$sk_before" = "$(shasum "$sk/$SKILL_LINK/SKILL.md" "$sk/$SKILL/SKILL.md")" ] && [ ! -L "$sk/$SKILL_LINK" ]; then
  ok "両方に異なる実体があるときはどちらも変更しない"
else
  ng "両方に異なる実体があるのに変更した"
fi
assert_contains "$SKILL_LINK と $SKILL の内容が異なる" "$sk_out" "2つの実体の食い違いを表示する"
node "$KIT_ROOT/install.mjs" update --force --target "$sk" >/dev/null 2>&1
assert_linked "$sk" "--force なら両方を kit の内容に揃えてリンクにする"
if cmp -s "$sk/$SKILL/SKILL.md" "$KIT_SKILL"; then ok "--force 後の実体は kit の内容になる"; else ng "--force 後の実体が kit の内容と異なる"; fi

sk="/tmp/kit-skill-extra"; skill_legacy "$sk"
mkdir -p "$sk/.agents/skills"; cp -R "$sk/$SKILL_LINK" "$sk/$SKILL"
echo mine > "$sk/$SKILL_LINK/mine.md"
sk_out="$(node "$KIT_ROOT/install.mjs" update --force --target "$sk" 2>&1)"
if [ -f "$sk/$SKILL_LINK/mine.md" ] && [ ! -L "$sk/$SKILL_LINK" ]; then
  ok "kit が配布していないファイルがあれば --force でも削除しない"
else
  ng "kit が配布していないファイルを失った"
fi

sk="/tmp/kit-skill-foreign"; skill_target "$sk"
mkdir -p "$sk/.claude/skills" "$sk/my-skill"; echo mine > "$sk/my-skill/SKILL.md"
ln -s ../../my-skill "$sk/$SKILL_LINK"
sk_out="$(node "$KIT_ROOT/install.mjs" --force --target "$sk" 2>&1)"
sk_rc=$?
if [ "$sk_rc" -eq 0 ] && [ "$(readlink "$sk/$SKILL_LINK")" = "../../my-skill" ] && [ "$(cat "$sk/my-skill/SKILL.md")" = "mine" ]; then
  ok "別の場所を指すリンクには触らない"
else
  ng "別の場所を指すリンクを変更した (exit $sk_rc)"
fi
assert_contains "$SKILL_LINK は $SKILL へのリンクではない" "$sk_out" "別の場所を指すリンクを警告する"

if ! command -v openspec >/dev/null 2>&1; then
  skip "openspec CLI が無いため、OpenSpec の更新とスキルの共存の検証を省略"
elif ! openspec init --help 2>&1 | grep -q -- '--scope'; then
  skip "この openspec ($openspec_version) に --scope が無いため、OpenSpec の更新とスキルの共存の検証を省略"
else
  sk="/tmp/kit-skill-openspec"; skill_target "$sk"
  node "$KIT_ROOT/install.mjs" --target "$sk" >/dev/null 2>&1
  (cd "$sk" && openspec init --tools claude,codex --scope project --no-animation . >/dev/null 2>&1)
  assert_file "$sk/.agents/skills/openspec-propose/SKILL.md" "(前提) openspec init --scope project が .agents/skills に書く"
  assert_linked "$sk" "openspec init --scope project の後もスキルとリンクが残る"
  (cd "$sk" && openspec update --force >/dev/null 2>&1)
  assert_linked "$sk" "openspec update --force の後もスキルとリンクが残る"
  (cd "$sk" && openspec init --tools claude --scope global --no-animation . >/dev/null 2>&1)
  if [ ! -e "$sk/.agents/skills/openspec-propose" ]; then ok "(前提) グローバル切り替えで OpenSpec のスキルが消える"; else ng "(前提) グローバル切り替えで OpenSpec のスキルが残った"; fi
  assert_linked "$sk" "グローバルへ切り替えた後もスキルとリンクが残る"
fi

# スキルの外を指す相対リンク: 移すと参照先が変わるので、同じ場所を指すように書き換える
skill_with_links() {
  skill_legacy "$1"
  mkdir -p "$1/docs" "$1/$SKILL_LINK/refs"
  echo CUSTOM > "$1/.claude/skills/custom.md"; echo DOC > "$1/docs/rule.md"; echo IN > "$1/$SKILL_LINK/refs/in.md"
  rm "$1/$SKILL_LINK/SKILL.md"
  ln -s ../custom.md "$1/$SKILL_LINK/SKILL.md"
  ln -s ../../custom.md "$1/$SKILL_LINK/refs/custom.md"
  ln -s ../missing.md "$1/$SKILL_LINK/missing.md"
  ln -s ../../../docs "$1/$SKILL_LINK/docs"
  ln -s refs/in.md "$1/$SKILL_LINK/in.md"
}
# assert_entries <dir> <expected> <label>  ディレクトリ直下の名前(空白区切り)が期待と一致すること
assert_entries() {
  local names
  names="$(ls -A "$1" | tr '\n' ' ')"
  if [ "$names" = "$2 " ]; then ok "$3"; else ng "$3 ($names)"; fi
}
sk="/tmp/kit-skill-rellink"; skill_with_links "$sk"
sk_before="$(tree_hash "$sk")"
sk_out="$(node "$KIT_ROOT/install.mjs" update --dry-run --target "$sk" 2>&1)"
if [ "$sk_before" = "$(tree_hash "$sk")" ]; then ok "相対リンクを含む移行の dry-run は何も変更しない"; else ng "相対リンクを含む移行の dry-run で変化した"; fi
assert_contains "relink  $SKILL_LINK/SKILL.md" "$sk_out" "dry-run がリンクの書き換え予定を表示する"
sk_out="$(node "$KIT_ROOT/install.mjs" update --target "$sk" 2>&1)"
assert_linked "$sk" "相対リンクを含むスキルも新しい配置になる"
if [ "$(cat "$sk/$SKILL/SKILL.md" "$sk/$SKILL/refs/custom.md" "$sk/.claude/skills/custom.md" | tr '\n' ' ')" = "CUSTOM CUSTOM CUSTOM " ]; then
  ok "スキルの外を指す相対リンクが、移行後も元のファイルを指す"
else
  ng "移行で相対リンクの参照先が変わった ($(readlink "$sk/$SKILL/SKILL.md") / $(readlink "$sk/$SKILL/refs/custom.md"))"
fi
if [ "$(readlink "$sk/$SKILL/missing.md")" = "../../../.claude/skills/missing.md" ]; then ok "参照先の無い相対リンクも、指す場所を保つ"; else ng "参照先の無いリンクの指す場所が変わった ($(readlink "$sk/$SKILL/missing.md"))"; fi
if [ "$(readlink "$sk/$SKILL/docs") $(readlink "$sk/$SKILL/in.md")" = "../../../docs refs/in.md" ]; then ok "移しても参照先が変わらないリンクは書き換えない"; else ng "書き換え不要のリンクを変えた"; fi
assert_entries "$sk/.agents/skills" "e2e-conventions" "移行で .agents/skills に余分なファイルを作らない"
assert_entries "$sk/.claude/skills" "custom.md e2e-conventions" "移行で .claude/skills に作業用のファイルを残さない"
assert_contains "- $SKILL/SKILL.md" "$sk_out" "リンク先でカスタマイズしたスキルが skip の一覧に載る"
sk_out="$(node "$KIT_ROOT/install.mjs" update --target "$sk" 2>&1)"
assert_contains "変更はありません" "$sk_out" "相対リンクを含む移行後の update は変更なし"

# --force は、リンクになっているファイルを通常のファイルに置き換え、リンク先の利用者のファイルには書き込まない
# assert_replaced <link> <kit file> <user file> <label>
assert_replaced() {
  if [ -f "$1" ] && [ ! -L "$1" ] && cmp -s "$1" "$2" && [ "$(cat "$3")" = "CUSTOM" ]; then ok "$4"; else ng "$4 ($(ls -ld "$1") / $(head -1 "$3"))"; fi
}
sk_out="$(node "$KIT_ROOT/install.mjs" update --force --dry-run --target "$sk" 2>&1)"
assert_contains "overwrite $SKILL/SKILL.md(リンクを通常のファイルに置き換え)" "$sk_out" "--force の dry-run が、リンクを置き換える予定を表示する"
mv "$sk/scripts/check-test-plan.sh" "$sk/kit-gate.sh"; echo CUSTOM > "$sk/docs/gate.sh"; ln -s ../docs/gate.sh "$sk/scripts/check-test-plan.sh"
node "$KIT_ROOT/install.mjs" update --force --target "$sk" >/dev/null 2>&1
assert_replaced "$sk/$SKILL/SKILL.md" "$KIT_SKILL" "$sk/.claude/skills/custom.md" "移行後の --force がリンク先のファイルを上書きしない"
assert_replaced "$sk/scripts/check-test-plan.sh" "$sk/kit-gate.sh" "$sk/docs/gate.sh" "スキル以外のファイルでも、--force がリンク先を上書きしない"
if [ -x "$sk/scripts/check-test-plan.sh" ]; then ok "リンクから置き換えたスクリプトに実行権限が付く"; else ng "リンクから置き換えたスクリプトに実行権限が無い"; fi
sk="/tmp/kit-skill-rellink-force"; skill_with_links "$sk"
node "$KIT_ROOT/install.mjs" update --force --target "$sk" >/dev/null 2>&1
assert_replaced "$sk/$SKILL/SKILL.md" "$KIT_SKILL" "$sk/.claude/skills/custom.md" "移行と同時の --force がリンク先のファイルを上書きしない"

# 書き換えるリンクを作れない環境では、参照先を変えてしまうので移行しない
sk="/tmp/kit-skill-rellink-deny"; skill_with_links "$sk"
sk_before="$(tree_hash "$sk/.claude")"
sk_out="$(node --import "$KIT_ROOT/test/fixtures/deny-symlink.mjs" "$KIT_ROOT/install.mjs" update --target "$sk" 2>&1)"
sk_rc=$?
if [ "$sk_rc" -eq 0 ] && [ "$sk_before" = "$(tree_hash "$sk/.claude")" ] && [ ! -e "$sk/.agents/skills/custom.md" ]; then
  ok "リンクを書き換えられない環境では、元のスキルを動かさない"
else
  ng "リンクを書き換えられない環境で元のスキルが変わった (exit $sk_rc)"
fi
assert_contains "$SKILL_LINK には、移すと参照先が変わるリンクがあり" "$sk_out" "移行しなかった理由を警告する"

# dry-run の予告(リンクの作成と、食い違いの警告)が実行結果と一致すること
skill_result() {
  sed -n -e 's/^  link    .*/link/p' -e 's/^  スキル: .* へのリンクとして作成$/link/p' -e 's/^⚠ .* の内容が異なるため.*/conflict/p'
}
# assert_dry_run_matches <期待: link / conflict> <label> [オプション...]
assert_dry_run_matches() {
  local expected="$1" label="$2" before dry real; shift 2
  before="$(tree_hash "$sk")"
  dry="$(node "$KIT_ROOT/install.mjs" update --dry-run "$@" --target "$sk" 2>&1 | skill_result)"
  if [ "$before" != "$(tree_hash "$sk")" ]; then ng "$label: dry-run でファイルが変化した"; fi
  real="$(node "$KIT_ROOT/install.mjs" update "$@" --target "$sk" 2>&1 | skill_result)"
  if [ "$dry" = "$expected" ] && [ "$real" = "$expected" ]; then ok "$label"; else ng "$label (dry-run: $dry / 実行: $real / 期待: $expected)"; fi
}
# 両方に同じ内容の実体がある状態
skill_both() { skill_legacy "$1"; mkdir -p "$1/.agents/skills"; cp -R "$1/$SKILL_LINK" "$1/$SKILL"; }
for sk in /tmp/kit-skill-dry-force /tmp/kit-skill-dry-noforce; do
  skill_both "$sk"; echo a >> "$sk/$SKILL_LINK/SKILL.md"; echo b >> "$sk/$SKILL/SKILL.md"
done
sk="/tmp/kit-skill-dry-force"
assert_dry_run_matches link "--force で食い違いが解消するとき、dry-run がリンクの作成を予告する" --force
sk="/tmp/kit-skill-dry-noforce"
assert_dry_run_matches conflict "--force なしで食い違いが残るとき、dry-run も警告する"
sk="/tmp/kit-skill-dry-extra"; skill_both "$sk"
echo mine > "$sk/$SKILL_LINK/mine.md"
assert_dry_run_matches conflict "kit 以外のファイルがあれば、--force の dry-run も警告する" --force
sk="/tmp/kit-skill-dry-symlink"; skill_both "$sk"
echo CUSTOM > "$sk/.claude/skills/custom.md"; rm "$sk/$SKILL_LINK/SKILL.md"; ln -s ../custom.md "$sk/$SKILL_LINK/SKILL.md"
assert_dry_run_matches conflict "スキルのファイルがリンクなら、--force なしの dry-run も警告する"
assert_dry_run_matches link "--force でリンクが通常のファイルになって揃うとき、dry-run がリンクの作成を予告する" --force
if [ "$(cat "$sk/.claude/skills/custom.md")" = "CUSTOM" ]; then ok "両方に実体があるときの --force もリンク先を上書きしない"; else ng "両方に実体があるときの --force がリンク先を上書きした"; fi
sk="/tmp/kit-skill-dry-dangling"; skill_both "$sk"
rm "$sk/$SKILL_LINK/SKILL.md"; ln -s ../missing.md "$sk/$SKILL_LINK/SKILL.md"
assert_dry_run_matches conflict "参照先の無いリンクがあるとき、dry-run の予告が実行結果と一致する" --force
sk="/tmp/kit-skill-dry-missing"; skill_both "$sk"
rm "$sk/$SKILL/SKILL.md"
assert_dry_run_matches link "欠けたファイルの作成で内容が揃うとき、dry-run がリンクの作成を予告する"
sk="/tmp/kit-skill-dry-root"; skill_both "$sk"
assert_dry_run_matches link "同じ内容のコピーを更新するとき、dry-run がリンクの作成を予告する" --force --e2e-root qa/e2e

# ------------------------------------------------------------------ (r)
step "(r) プリセットがリンクされていれば、kit のスキーマが使われないことを警告する"
PRESET_WARNING="プリセットがリンクされています"
# preset_case <名前> <config.yaml の presets 部分>  → preset_out と preset_rc を設定する
preset_case() {
  pr="/tmp/kit-preset-$1"; rm -rf "$pr"; mkdir -p "$pr/openspec"; git -C "$pr" init -q
  printf 'schema: spec-driven\n%s' "$2" > "$pr/openspec/config.yaml"
  preset_out="$(node "$KIT_ROOT/install.mjs" --target "$pr" 2>&1)"
  preset_rc=$?
}
PRESET_BLOCK='presets:
  - repo: https://example.invalid/presets
    sha: 3f9c2e1a7b5d4c0e9f8a1b2c3d4e5f6a7b8c9d0e
    use: [strict-tdd]
'
preset_case linked "$PRESET_BLOCK"
assert_contains "$PRESET_WARNING" "$preset_out" "プリセットがあれば警告する"
assert_contains "openspec new change <name> --schema spec-driven-e2e" "$preset_out" "警告が --schema の指定方法を示す"
if [ "$preset_rc" -eq 0 ]; then ok "警告があっても導入は exit 0 で完了する"; else ng "プリセットがあると exit $preset_rc"; fi
if [ "$(sed -n '/^presets:/,/use:/p' "$pr/openspec/config.yaml")" = "$(printf '%s' "$PRESET_BLOCK")" ]; then
  ok "presets: の内容は変更しない"
else
  ng "presets: の内容が変わった"; sed 's/^/    | /' "$pr/openspec/config.yaml"
fi
preset_out="$(node "$KIT_ROOT/install.mjs" update --target "$pr" 2>&1)"
assert_contains "$PRESET_WARNING" "$preset_out" "update でも警告する"

preset_case unindented $'presets:\n# コメント\n- path: ../presets\n  use: [strict-tdd]\n'
assert_contains "$PRESET_WARNING" "$preset_out" "字下げのないリスト形式のプリセットも検出する"

for none in $'none|' $'empty|presets: []\n' $'blank|presets:\ncontext: |\n  - これは context の行\n' $'comment|# presets:\n#   - path: ../presets\n'; do
  preset_case "${none%%|*}" "${none#*|}"
  if printf '%s' "$preset_out" | grep -qF "$PRESET_WARNING"; then
    ng "プリセットがないのに警告した (${none%%|*})"
  else
    ok "プリセットがなければ警告しない (${none%%|*})"
  fi
done

if ! command -v openspec >/dev/null 2>&1; then
  skip "openspec CLI が無いため、プリセットと --schema の併用の検証を省略"
elif ! openspec preset add --help 2>&1 | grep -q 'openspec preset add'; then
  skip "この openspec ($openspec_version) に preset が無いため、プリセットと --schema の併用の検証を省略"
else
  pr="/tmp/kit-preset-real"; rm -rf "$pr" "$pr-collection"; mkdir -p "$pr" "$pr-collection/presets"; git -C "$pr" init -q
  printf 'schema: spec-driven\n' > "$pr-collection/presets/strict-tdd.yaml"
  node "$KIT_ROOT/install.mjs" --target "$pr" >/dev/null 2>&1
  (cd "$pr" && openspec preset add strict-tdd "$pr-collection" >/dev/null 2>&1)
  preset_out="$(node "$KIT_ROOT/install.mjs" update --target "$pr" 2>&1)"
  assert_contains "$PRESET_WARNING" "$preset_out" "openspec preset add が書いた形を検出する"
  (cd "$pr" && openspec new change by-preset >/dev/null 2>&1; openspec new change by-schema --schema spec-driven-e2e >/dev/null 2>&1)
  assert_contains "Preset: strict-tdd" "$(cd "$pr" && openspec status --change by-preset 2>&1)" "(前提) 指定なしの change はプリセットを使う"
  assert_contains "test-plan (blocked by: specs)" "$(cd "$pr" && openspec status --change by-schema 2>&1)" "--schema を指定した change では test-plan が現れる"
fi

# ------------------------------------------------------------------ 結果
step "結果"
printf '  PASS %d / FAIL %d\n' "$pass_count" "$fail_count"
if [ "$fail_count" -gt 0 ]; then
  printf '\n\033[31mセルフテスト失敗\033[0m\n'
  exit 1
fi
printf '\n\033[32mセルフテスト成功\033[0m\n'
