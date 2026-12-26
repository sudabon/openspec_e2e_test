#!/usr/bin/env node
// openspec-e2e-kit installer.
// Node 標準ライブラリのみで実装する(外部依存を持たせない)。
import {
  readFileSync, writeFileSync, mkdirSync, readdirSync, statSync, lstatSync, existsSync, chmodSync,
  symlinkSync, readlinkSync, realpathSync, renameSync, rmSync, cpSync, mkdtempSync,
} from 'node:fs';
import { basename, dirname, isAbsolute, join, relative, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createInterface } from 'node:readline/promises';

const HERE = dirname(fileURLToPath(import.meta.url));
const PAYLOAD = join(HERE, 'payload');
const STAMP_FILE = '.openspec-e2e-kit.json';
const MARKER_START = '# --- openspec-e2e-kit ---';
const MARKER_END = '# --- /openspec-e2e-kit ---';

// 実装規約スキル。OpenSpec 2.0 と同じく実体は .agents/skills に置き、
// .agents/skills を読まないツール(Claude Code など)のために .claude/skills からリンクする。
const SKILL_DIR = '.agents/skills/e2e-conventions';
const SKILL_LINK = '.claude/skills/e2e-conventions';

const CONTEXT_LINES = [
  `E2Eテスト: Playwright。実装規約は ${SKILL_DIR}/SKILL.md に従う。`,
  'テストには必ず @<change-id> と @TP-NNN タグを付ける。',
];
// 過去の版が CONTEXT_LINES として書いた行。利用者の行と取り違えて残さないために持つ。
// CONTEXT_LINES を変えるときは、変更前の行をここへ加える。
const RETIRED_CONTEXT_LINES = [
  'E2Eテスト: Playwright。実装規約は .claude/skills/e2e-conventions/SKILL.md に従う。',
];
const SCHEMA_NAME = 'spec-driven-e2e';

// openspec init が書く既定値。これだけは自動で SCHEMA_NAME に切り替える。
// 進行中の change は .openspec.yaml に自分のスキーマを記録しているので影響を受けない。
const REPLACEABLE_SCHEMAS = new Set(['spec-driven']);

// payload 内の E2E ルート。導入先の実際のルートを検出して、配置先とファイル内容の
// 両方をこの文字列から置き換える。payload 側はリテラルのまま置いておくことで、
// プレースホルダを使わずに payload 単体でも読める・テストできる状態を保つ。
const E2E_ROOT_DEFAULT = 'tests/e2e';

// 内容に E2E ルートのパスを含み、置換が必要なファイル(payload 相対)
const E2E_PATH_FILES = new Set([
  `${SKILL_DIR}/SKILL.md`,
  'openspec/schemas/spec-driven-e2e/schema.yaml',
  'scripts/check-test-plan.sh',
  'playwright.config.example.ts',
]);

const PW_CONFIG_RE = /^playwright\.config\.(?:[cm]?[jt]s)$/;
const SCAN_SKIP_DIRS = new Set([
  'node_modules', '.git', 'dist', 'build', 'out', 'coverage', 'vendor',
  '.next', '.nuxt', '.svelte-kit', '.turbo', '.cache', '.venv', 'target', 'tmp',
]);
const SCAN_MAX_DEPTH = 3;

const USAGE = `usage: openspec-e2e-kit [install|update] [--force] [--dry-run] [--target <dir>] [--e2e-root <path>] [--language <lang>]

  install            payload を対象リポジトリへ導入する(既定)
  update             install と同じ処理。出力の文言が「更新」になる
  --target <dir>     対象ディレクトリ(既定: カレントディレクトリ)
  --e2e-root <path>  E2E テストの置き場所(target 相対)。省略時は Playwright 設定の
                     testDir から自動判別し、見つからなければ ${E2E_ROOT_DEFAULT} を使う
  --language <lang>  openspec/config.yaml を新規作成するとき、artifact の言語を指定する
                     (openspec init --language と同じ context を書く。例: Japanese)
  --force            差分のあるファイルを上書きし、git リポジトリ確認をスキップする
  --dry-run          一切書き込まず、実行予定の操作だけを表示する
  -h, --help         このヘルプを表示する`;

// ---------------------------------------------------------------- args

function parseArgs(argv) {
  const opts = { command: null, target: null, force: false, dryRun: false, help: false, e2eRoot: null, language: null };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === 'install' || a === 'update') {
      if (opts.command) throw new UsageError(`サブコマンドが重複しています: ${a}`);
      opts.command = a;
    } else if (a === '--force') {
      opts.force = true;
    } else if (a === '--dry-run') {
      opts.dryRun = true;
    } else if (a === '-h' || a === '--help') {
      opts.help = true;
    } else if (a === '--target') {
      const v = argv[++i];
      if (!v) throw new UsageError('--target には値が必要です');
      opts.target = v;
    } else if (a.startsWith('--target=')) {
      opts.target = a.slice('--target='.length);
      if (!opts.target) throw new UsageError('--target には値が必要です');
    } else if (a === '--e2e-root' || a.startsWith('--e2e-root=')) {
      const v = a.includes('=') ? a.slice('--e2e-root='.length) : argv[++i];
      if (!v) throw new UsageError('--e2e-root には値が必要です');
      opts.e2eRoot = normalizeE2eRoot(v);
    } else if (a === '--language' || a.startsWith('--language=')) {
      const v = a.includes('=') ? a.slice('--language='.length) : argv[++i];
      if (!v || !v.trim()) throw new UsageError('--language には値が必要です');
      opts.language = v.trim();
    } else {
      throw new UsageError(`不明な引数: ${a}`);
    }
  }
  opts.command ??= 'install';
  opts.target = resolve(opts.target ?? process.cwd());
  return opts;
}

class UsageError extends Error {}

// ---------------------------------------------------------------- fs helpers

function walkFiles(root, base = root) {
  const out = [];
  for (const entry of readdirSync(root, { withFileTypes: true })) {
    const abs = join(root, entry.name);
    if (entry.isDirectory()) out.push(...walkFiles(abs, base));
    else if (entry.isFile()) out.push(relative(base, abs).split(sep).join('/'));
  }
  return out.sort();
}

function isInsideGitRepo(dir) {
  let cur = resolve(dir);
  for (;;) {
    if (existsSync(join(cur, '.git'))) return true;
    const parent = dirname(cur);
    if (parent === cur) return false;
    cur = parent;
  }
}

// ---------------------------------------------------------------- E2E root 検出

/** target 相対の正規化。'./e2e/' → 'e2e'。target の外を指す指定は拒否する */
function normalizeE2eRoot(value) {
  const v = String(value).replace(/\\/g, '/').replace(/^\.\//, '').replace(/\/+$/, '').trim();
  if (!v) throw new UsageError('E2E ルートが空です');
  if (v.startsWith('/') || /^[A-Za-z]:/.test(v)) {
    throw new UsageError(`E2E ルートは target 相対で指定してください: ${value}`);
  }
  if (v.split('/').includes('..')) {
    throw new UsageError(`E2E ルートに '..' は使えません: ${value}`);
  }
  return v;
}

/** playwright.config.* を深さ制限付きで探索する(浅い順 → 名前順) */
function findPlaywrightConfigs(root, dir = root, depth = 0) {
  if (!existsSync(dir)) return [];
  const found = [];
  let entries;
  try {
    entries = readdirSync(dir, { withFileTypes: true });
  } catch {
    return [];
  }
  for (const entry of entries) {
    if (entry.isFile() && PW_CONFIG_RE.test(entry.name)) {
      found.push(relative(root, join(dir, entry.name)).split(sep).join('/'));
    }
  }
  if (depth < SCAN_MAX_DEPTH) {
    for (const entry of entries) {
      if (!entry.isDirectory() || entry.name.startsWith('.') && entry.name !== '.') continue;
      if (SCAN_SKIP_DIRS.has(entry.name)) continue;
      found.push(...findPlaywrightConfigs(root, join(dir, entry.name), depth + 1));
    }
  }
  return found.sort((a, b) => {
    const da = a.split('/').length, db = b.split('/').length;
    return da !== db ? da - db : a.localeCompare(b);
  });
}

/** 設定ファイルから testDir を読む。読めなければ null */
function parseTestDir(absPath) {
  let text;
  try {
    text = readFileSync(absPath, 'utf8');
  } catch {
    return null;
  }
  const m = text.match(/testDir\s*:\s*['"`]([^'"`\n]+)['"`]/);
  return m ? m[1] : null;
}

/**
 * E2E ルートを決める。
 * 優先順: --e2e-root > スタンプの記録 > 設定の testDir > 既存ディレクトリ > 既定
 * @returns {{root: string, how: string, detected: string|null, configs: string[]}}
 */
function resolveE2eRoot(target, flagRoot, stampRoot) {
  const configs = findPlaywrightConfigs(target);

  // 設定の testDir から検出する(浅い設定を優先)
  let detected = null;
  let detectedHow = null;
  for (const rel of configs) {
    const testDir = parseTestDir(join(target, rel));
    if (!testDir) continue;
    const abs = resolve(dirname(join(target, rel)), testDir);
    const relRoot = relative(target, abs).split(sep).join('/');
    if (!relRoot || relRoot.startsWith('..')) continue;
    detected = relRoot;
    detectedHow = `${rel} の testDir`;
    break;
  }

  // testDir が読めなかった場合は既存ディレクトリから推定する
  if (!detected) {
    const candidates = [];
    for (const rel of configs) {
      const base = dirname(rel) === '.' ? '' : `${dirname(rel)}/`;
      candidates.push(`${base}e2e`, `${base}tests/e2e`, `${base}playwright`);
    }
    candidates.push(E2E_ROOT_DEFAULT, 'e2e', 'playwright/e2e');
    for (const c of candidates) {
      if (existsSync(join(target, c))) {
        detected = c;
        detectedHow = `既存ディレクトリ ${c}`;
        break;
      }
    }
  }

  if (flagRoot) return { root: flagRoot, how: '--e2e-root の指定', detected, configs };
  if (stampRoot) return { root: stampRoot, how: `${STAMP_FILE} の記録`, detected, configs };
  if (detected) return { root: detected, how: detectedHow, detected, configs };
  return { root: E2E_ROOT_DEFAULT, how: '既定値(検出できず)', detected, configs };
}

/** payload のパスを、検出した E2E ルートに合わせて読み替える */
function mapDestRel(rel, e2eRoot) {
  const prefix = `${E2E_ROOT_DEFAULT}/`;
  if (e2eRoot !== E2E_ROOT_DEFAULT && rel.startsWith(prefix)) {
    return `${e2eRoot}/${rel.slice(prefix.length)}`;
  }
  return rel;
}

/** ファイル内容の E2E ルートを書き換える */
function transformContent(rel, buf, e2eRoot) {
  if (e2eRoot === E2E_ROOT_DEFAULT || !E2E_PATH_FILES.has(rel)) return buf;
  return Buffer.from(buf.toString('utf8').replaceAll(E2E_ROOT_DEFAULT, e2eRoot), 'utf8');
}

// ---------------------------------------------------------------- スキルの配置

function tryRealpath(path) {
  try {
    return realpathSync(path);
  } catch {
    return null;
  }
}

/** まだ無いパスも含めた実際の場所。無い部分は、存在する親の実際の場所に続ける */
function expectedRealpath(path) {
  return tryRealpath(path) ?? join(expectedRealpath(dirname(path)), basename(path));
}

/**
 * dir 以下のファイルの内容。
 * @param {Map<string, Buffer>} pending これから書き込む内容(dry-run 用)。実際のファイルより優先する
 * @returns {Map<string, Buffer|null>|null} 通常ファイルとディレクトリ以外があれば null。空のディレクトリの値は null
 */
function readTree(dir, pending) {
  const tree = new Map();
  for (const [path, content] of pending) {
    if (path.startsWith(dir + sep)) tree.set(relative(dir, path), content);
  }
  const walk = sub => {
    const entries = readdirSync(join(dir, sub), { withFileTypes: true });
    if (sub && entries.length === 0) tree.set(sub, null);
    return entries.every(entry => {
      const rel = join(sub, entry.name);
      if (entry.isDirectory()) return walk(rel);
      // --force で上書きするリンクは通常のファイルになる。参照先の無いリンクは、内容を書いてもリンクのまま
      const replaced = tree.has(rel) && existsSync(join(dir, rel));
      if (!entry.isFile() && !replaced) return false;
      if (!tree.has(rel)) tree.set(rel, readFileSync(join(dir, rel)));
      return true;
    });
  };
  return walk('') ? tree : null;
}

/** 2つのディレクトリのファイル構成と内容が同じか。通常ファイルとディレクトリ以外があれば違うとみなす */
function sameTree(a, b, pending) {
  const [treeA, treeB] = [readTree(a, pending), readTree(b, pending)];
  if (!treeA || !treeB || treeA.size !== treeB.size) return false;
  return [...treeA].every(([rel, content]) => {
    const other = treeB.get(rel);
    return content && other ? content.equals(other) : content === other;
  });
}

/**
 * .claude 側のスキルの状態を調べる。
 *   absent   何もない
 *   linked   .agents 側と同じ場所を指している(.claude/skills 自体がリンクの場合も含む)
 *   legacy   実体があり、.agents 側にはない(v0.2.0 までの配置)
 *   copy     両方に実体があり、内容が同じ
 *   conflict 両方に実体があり、内容が異なる
 *   foreign  別の場所を指すリンク、またはディレクトリではないもの
 * pending には、これから書き込む内容を渡す(dry-run で、書き込んだ後の状態を調べるため)。
 */
function skillState(target, pending = new Map()) {
  const dir = join(target, SKILL_DIR);
  const link = join(target, SKILL_LINK);
  const [parentDir, parentLink] = [tryRealpath(dirname(dir)), tryRealpath(dirname(link))];
  if (parentDir && parentDir === parentLink) return 'linked';
  const stat = lstatSync(link, { throwIfNoEntry: false });
  if (!stat) return 'absent';
  const realDir = tryRealpath(dir);
  if (realDir && realDir === tryRealpath(link)) return 'linked';
  if (stat.isSymbolicLink()) {
    // .agents 側がまだ無いだけの、正しい向きのリンク
    return resolve(dirname(link), readlinkSync(link)) === dir ? 'linked' : 'foreign';
  }
  if (!stat.isDirectory()) return 'foreign';
  if (!realDir) return 'legacy';
  return sameTree(link, dir, pending) ? 'copy' : 'conflict';
}

/**
 * 旧配置のスキルにある相対リンクのうち、.agents 側へ移すと参照先が変わるもの。
 * @returns {{rel: string, text: string, type: string}[]} text は、移した後も元と同じ場所を指すリンクの内容
 */
function linksToRewrite(target) {
  const from = realpathSync(join(target, SKILL_LINK));
  const to = expectedRealpath(join(target, SKILL_DIR));
  const found = [];
  const walk = sub => {
    for (const entry of readdirSync(join(from, sub), { withFileTypes: true })) {
      const rel = join(sub, entry.name);
      if (entry.isDirectory()) walk(rel);
      if (!entry.isSymbolicLink()) continue;
      const path = join(from, rel);
      const text = readlinkSync(path);
      if (isAbsolute(text)) continue;
      const current = resolve(from, sub, text);
      const inside = current === from || current.startsWith(from + sep); // スキルと一緒に移る
      if (inside || resolve(to, sub, text) === current) continue;
      const type = statSync(path, { throwIfNoEntry: false })?.isDirectory() ? 'dir' : 'file';
      found.push({ rel, text: relative(join(to, sub), current), type });
    }
  };
  walk('');
  return found;
}

/**
 * 旧配置のスキルを、内容を変えずに .agents 側へ移す。links は linksToRewrite() の結果。
 * @returns {boolean} 必要なリンクを作れない環境では、何も変えずに false
 */
function moveSkill(target, links) {
  const from = join(target, SKILL_LINK);
  const to = join(target, SKILL_DIR);
  // 途中で失敗して元のリンクを失わないよう、すべて作れることを確かめてから置き換える
  const work = mkdtempSync(join(dirname(from), '.e2e-conventions-'));
  try {
    try {
      links.forEach(({ text, type }, i) => symlinkSync(text, join(work, String(i)), type));
    } catch {
      return false;
    }
    links.forEach(({ rel }, i) => {
      rmSync(join(from, rel), { recursive: true });
      renameSync(join(work, String(i)), join(from, rel));
    });
    mkdirSync(dirname(to), { recursive: true });
    renameSync(from, to);
    return true;
  } finally {
    rmSync(work, { recursive: true, force: true });
  }
}

/**
 * .claude 側を .agents 側へのリンクにする。リンクを作れない環境では内容のコピーを置く。
 * @param {'absent'|'copy'|'stale'} state stale は、kit が .agents 側だけを更新して古くなったコピー
 * @returns {string|null} 行った操作。変更がなければ null
 */
function linkSkill(target, state) {
  const dir = join(target, SKILL_DIR);
  const link = join(target, SKILL_LINK);
  const parent = dirname(link);
  mkdirSync(parent, { recursive: true });
  // 作れることを確かめてから既存のコピーを消せるよう、一意な作業ディレクトリに作って移す
  const work = mkdtempSync(join(parent, '.e2e-conventions-'));
  const temp = join(work, 'link');
  try {
    try {
      // リンク先は、移した後の場所(parent)から見た相対パス
      symlinkSync(relative(realpathSync(parent), realpathSync(dir)), temp, 'dir');
    } catch {
      if (state === 'copy') return null;
      cpSync(dir, link, { recursive: true });
      return state === 'stale'
        ? `${SKILL_LINK} のコピーを ${SKILL_DIR} に合わせて更新`
        : `${SKILL_LINK} に ${SKILL_DIR} のコピーを作成(この環境ではリンクを作れないため)`;
    }
    if (state !== 'absent') rmSync(link, { recursive: true });
    renameSync(temp, link);
    return `${SKILL_LINK} を ${SKILL_DIR} へのリンクとして作成`;
  } finally {
    rmSync(work, { recursive: true, force: true });
  }
}

// ---------------------------------------------------------------- unified diff

function unifiedDiff(oldText, newText, oldLabel, newLabel, context = 3) {
  const a = oldText.split('\n');
  const b = newText.split('\n');
  // LCS テーブル(payload のファイルは小さいので O(n*m) で十分)
  const n = a.length, m = b.length;
  const lcs = Array.from({ length: n + 1 }, () => new Uint32Array(m + 1));
  for (let i = n - 1; i >= 0; i--) {
    for (let j = m - 1; j >= 0; j--) {
      lcs[i][j] = a[i] === b[j] ? lcs[i + 1][j + 1] + 1 : Math.max(lcs[i + 1][j], lcs[i][j + 1]);
    }
  }
  const ops = [];
  let i = 0, j = 0;
  while (i < n && j < m) {
    if (a[i] === b[j]) { ops.push([' ', a[i]]); i++; j++; }
    else if (lcs[i + 1][j] >= lcs[i][j + 1]) { ops.push(['-', a[i++]]); }
    else { ops.push(['+', b[j++]]); }
  }
  while (i < n) ops.push(['-', a[i++]]);
  while (j < m) ops.push(['+', b[j++]]);

  // 変更点の周囲 context 行だけを残す
  const keep = new Array(ops.length).fill(false);
  ops.forEach((op, idx) => {
    if (op[0] === ' ') return;
    for (let k = Math.max(0, idx - context); k <= Math.min(ops.length - 1, idx + context); k++) keep[k] = true;
  });

  const lines = [`--- ${oldLabel}`, `+++ ${newLabel}`];
  let printedGap = false;
  for (let idx = 0; idx < ops.length; idx++) {
    if (!keep[idx]) { if (!printedGap) { lines.push('@@'); printedGap = true; } continue; }
    printedGap = false;
    lines.push(ops[idx][0] + ops[idx][1]);
  }
  return lines.join('\n');
}

// ---------------------------------------------------------------- config.yaml merge

/** 先頭が空白でない(= トップレベル)かつコメントでない `key:` 行を探す */
function findTopLevelKey(lines, key) {
  const re = new RegExp(`^${key}:(\\s*)(.*)$`);
  for (let i = 0; i < lines.length; i++) {
    const m = lines[i].match(re);
    if (m) return { index: i, value: m[2].trim() };
  }
  return null;
}

/** トップレベルの `presets:` に要素があるか。プリセットの中身は見ない(リモートにあり、取得に CLI が要るため) */
function hasLinkedPresets(lines) {
  const key = findTopLevelKey(lines, 'presets');
  if (!key) return false;
  const inline = key.value.replace(/(^|\s+)#.*$/, '');
  if (inline) return !/^(\[\s*\]|null|~)$/.test(inline);
  const next = lines.slice(key.index + 1).find(l => l.trim() !== '' && !l.trim().startsWith('#'));
  return next !== undefined && /^\s*-(\s|$)/.test(next);
}

function findMarkerRange(lines) {
  const start = lines.findIndex(l => l.trim() === MARKER_START);
  if (start === -1) return null;
  const end = lines.findIndex((l, i) => i > start && l.trim() === MARKER_END);
  if (end === -1) return null;
  return { start, end, indent: lines[start].match(/^\s*/)[0] };
}

/** openspec init --language が書くものと同じ context 本文(インデントなし) */
function languageLines(lang) {
  return [
    `Language: ${lang}`,
    `All artifacts must be written in ${lang}.`,
    'Keep OpenSpec structural headings and SHALL/MUST keywords in English.',
  ];
}

/** context ブロック内に置く kit のマーカーブロック */
function markerBlock(indent) {
  return [`${indent}${MARKER_START}`, ...CONTEXT_LINES.map(l => `${indent}${l}`), `${indent}${MARKER_END}`];
}

/**
 * 0.2.0〜0.3.0 の移行は、旧形式のマーカー内にあった独立した設定(OpenSpec が書く skillsScope: など)を
 * `context: |` とマーカーの間に押し込み、YAML として読めない config.yaml を作っていた。
 * その設定を context の後ろへ出す。該当しなければ null を返す。
 */
function liftStrayKeys(lines) {
  const context = findTopLevelKey(lines, 'context');
  const marker = findMarkerRange(lines);
  if (!context || !/^\|[-+]?$/.test(context.value) || !marker || marker.indent === '') return null;
  const from = lines.findIndex((l, i) => i > context.index && i < marker.start && /^\S/.test(l));
  if (from === -1) return null;
  // context の本文は、マーカーの後ろに続くインデントされた行まで
  let end = marker.end + 1;
  while (end < lines.length && !/^\S/.test(lines[end])) end++;
  while (lines[end - 1].trim() === '') end--;
  const stray = lines.slice(from, marker.start);
  return {
    lines: [...lines.slice(0, from), ...lines.slice(marker.start, end), ...stray, ...lines.slice(end)],
    count: stray.filter(l => l.trim() !== '').length,
  };
}

/**
 * config.yaml を冪等にマージする。
 *
 * マーカーは必ず `context: |` の**内側**に置き、マーカー間には kit の行だけを入れる。
 * 以前の版はトップレベルのマーカーで `context: |` ごと囲んでいたため、その context に
 * 後から追記された行(Language 指定や他 kit の行)が update のたびに消えていた。
 * 旧形式を見つけた場合は、kit 以外の行を保持したまま新形式へ移行する。
 *
 * @returns {{text: string|null, notes: string[], warnings: string[]}} text=null は変更なし
 */
function mergeConfig(original, language = null) {
  const notes = [];
  const warnings = [];

  if (original === null) {
    const text = [
      `schema: ${SCHEMA_NAME}`,
      '',
      'context: |',
      ...(language ? languageLines(language).map(l => `  ${l}`) : []),
      ...markerBlock('  '),
      '',
    ].join('\n');
    notes.push(`openspec/config.yaml を新規作成 (schema: ${SCHEMA_NAME}${language ? `, language: ${language}` : ''} + context ブロック)`);
    return { text, notes, warnings };
  }

  let lines = original.split('\n');

  // --- schema: キー ---
  const schemaKey = findTopLevelKey(lines, 'schema');
  const schemaValue = schemaKey?.value.replace(/\s+#.*$/, '').replace(/^["']|["']$/g, '').trim();
  if (!schemaKey) {
    lines.unshift(`schema: ${SCHEMA_NAME}`);
    notes.push(`schema: ${SCHEMA_NAME} を追加`);
  } else if (REPLACEABLE_SCHEMAS.has(schemaValue)) {
    lines[schemaKey.index] = `schema: ${SCHEMA_NAME}`;
    notes.push(`schema: ${schemaValue} → ${SCHEMA_NAME}(進行中の change は各自の .openspec.yaml のスキーマのまま)`);
  } else if (schemaValue !== SCHEMA_NAME) {
    warnings.push(
      `openspec/config.yaml の schema が '${schemaValue}' です。` +
      `'${SCHEMA_NAME}' へは自動変更しません。E2E アーティファクトを使うには手動で変更してください。` +
      `\n  change 単位なら: openspec new change <name> --schema ${SCHEMA_NAME}`
    );
  }

  // --- プリセット(OpenSpec 2.4 以降)---
  if (hasLinkedPresets(lines)) {
    warnings.push(
      'openspec/config.yaml にプリセットがリンクされています。新しい change は schema: の値ではなく' +
      'プリセットのスキーマを使うため、test-plan が作られないことがあります。' +
      `\n  '${SCHEMA_NAME}' を使う change は、スキーマを指定して作成してください:` +
      `\n    openspec new change <name> --schema ${SCHEMA_NAME}`
    );
  }

  // --- context マーカーブロック ---
  const lifted = liftStrayKeys(lines);
  if (lifted) {
    lines = lifted.lines;
    notes.push(`context に入り込んでいた設定を外へ移動(${lifted.count} 行)`);
  }
  const marker = findMarkerRange(lines);
  const kitLineSet = new Set([...CONTEXT_LINES, ...RETIRED_CONTEXT_LINES]);
  if (marker && marker.indent === '' && lines.slice(marker.start + 1, marker.end).some(l => /^context:\s*\|[-+]?\s*$/.test(l))) {
    // 旧形式: トップレベルのマーカーが context: | ごと囲んでいる → 新形式へ移行
    const inner = lines.slice(marker.start + 1, marker.end);
    const ctxIdx = inner.findIndex(l => /^context:\s*\|[-+]?\s*$/.test(l));
    const before = inner.slice(0, ctxIdx);                       // マーカーと context: の間(通常は空)
    // context の本文は、インデントのない行の手前まで。以降は独立した設定なので、手を加えず context の後ろに置く
    const rest = inner.slice(ctxIdx + 1);
    const split = rest.findIndex(l => /^\S/.test(l));
    const body = split === -1 ? rest : rest.slice(0, split);
    const siblings = split === -1 ? [] : rest.slice(split);
    const indent = body.find(l => l.trim() !== '')?.match(/^\s*/)[0] || '  ';
    const foreign = body.filter(l => l.trim() !== '' && !kitLineSet.has(l.trim()));
    lines = [
      ...lines.slice(0, marker.start),
      ...before,
      inner[ctxIdx],
      ...foreign,
      ...markerBlock(indent),
      ...siblings,
      ...lines.slice(marker.end + 1),
    ];
    const kept = foreign.length + siblings.filter(l => l.trim() !== '').length;
    notes.push(
      '旧形式のマーカーブロックを context の内側へ移行' +
      (kept ? `(kit 以外の ${kept} 行を保持)` : '')
    );
  } else if (marker) {
    // 新形式: マーカー間だけを kit の行に揃える。マーカー外の行には触らない
    const desired = CONTEXT_LINES.map(l => `${marker.indent}${l}`);
    const current = lines.slice(marker.start + 1, marker.end);
    if (current.join('\n') !== desired.join('\n')) {
      const foreign = current.filter(l => l.trim() !== '' && !kitLineSet.has(l.trim()));
      lines = [
        ...lines.slice(0, marker.start),
        ...foreign,                                              // マーカー内に紛れた他の行はマーカーの前へ退避
        lines[marker.start],
        ...desired,
        ...lines.slice(marker.end),
      ];
      notes.push('openspec-e2e-kit マーカーブロックを更新' + (foreign.length ? `(kit 以外の ${foreign.length} 行をマーカーの外へ退避)` : ''));
    }
  } else {
    const contextKey = findTopLevelKey(lines, 'context');
    if (!contextKey) {
      while (lines.length && lines.at(-1).trim() === '') lines.pop();
      lines.push('', 'context: |', ...markerBlock('  '), '');
      notes.push('context ブロック(マーカー付き)を追加');
    } else if (/^\|[-+]?$/.test(contextKey.value)) {
      // 既存の literal block scalar の末尾に、同じインデントで追記する
      let end = contextKey.index + 1;
      let indent = null;
      while (end < lines.length) {
        const l = lines[end];
        if (l.trim() === '') { end++; continue; }
        const ind = l.match(/^\s*/)[0];
        if (ind.length === 0) break;
        indent ??= ind;
        end++;
      }
      while (end > contextKey.index + 1 && lines[end - 1].trim() === '') end--;
      lines = [...lines.slice(0, end), ...markerBlock(indent ?? '  '), ...lines.slice(end)];
      notes.push('既存の context ブロック末尾へマーカー付きで追記');
    } else {
      warnings.push(
        'openspec/config.yaml に literal block ではない context: があるため自動追記しません。' +
        `以下2行を手動で context へ追加してください:\n    ${CONTEXT_LINES.join('\n    ')}`
      );
    }
  }

  if (language && !/^\s+Language:/m.test(original)) {
    warnings.push(
      'openspec/config.yaml が既にあるため --language は反映しません(openspec init と同じ扱い)。\n' +
      `  context に以下を手動で追加してください:\n    ${languageLines(language).join('\n    ')}`
    );
  }

  const text = lines.join('\n');
  return { text: text === original ? null : text, notes, warnings };
}

// ---------------------------------------------------------------- main

async function confirm(question) {
  const rl = createInterface({ input: process.stdin, output: process.stdout });
  try {
    const answer = (await rl.question(`${question} [y/N] `)).trim().toLowerCase();
    return answer === 'y' || answer === 'yes';
  } finally {
    rl.close();
  }
}

async function main() {
  const opts = parseArgs(process.argv.slice(2));
  if (opts.help) { console.log(USAGE); return 0; }

  const verb = opts.command === 'update' ? '更新' : '導入';
  const version = JSON.parse(readFileSync(join(HERE, 'package.json'), 'utf8')).version;

  console.log(`openspec-e2e-kit v${version} — ${verb}先: ${opts.target}${opts.dryRun ? ' (dry-run)' : ''}`);

  // 1. git リポジトリ確認
  if (!isInsideGitRepo(opts.target)) {
    console.log(`\n⚠ ${opts.target} は git リポジトリではありません。`);
    if (opts.dryRun) {
      console.log('  (dry-run のため確認をスキップします)');
    } else if (opts.force) {
      console.log('  --force が指定されているため続行します。');
    } else if (process.stdin.isTTY) {
      if (!await confirm(`  このまま${verb}しますか?`)) {
        console.log('中止しました。');
        return 0;
      }
    } else {
      console.error('  対話できない環境です。続行するには --force を指定してください。');
      return 1;
    }
  }

  // E2E ルートの決定
  const stampPath = join(opts.target, STAMP_FILE);
  let stampRoot = null;
  let stampData = null;
  if (existsSync(stampPath)) {
    try {
      stampData = JSON.parse(readFileSync(stampPath, 'utf8'));
      stampRoot = stampData.e2eRoot ?? null;
      if (stampRoot) stampRoot = normalizeE2eRoot(stampRoot);
    } catch {
      stampRoot = null; // 壊れたスタンプは無視して検出に任せる
    }
  }
  const e2e = resolveE2eRoot(opts.target, opts.e2eRoot, stampRoot);
  const e2eRoot = e2e.root;

  console.log(`E2E ルート: ${e2eRoot}  (${e2e.how})`);
  if (e2e.configs.length > 1) {
    console.log(
      `  Playwright 設定が ${e2e.configs.length} 件見つかりました。最も浅いものを採用しています。\n` +
      `  採用: ${e2e.configs[0]}\n` +
      `  対象外: ${e2e.configs.slice(1).join(', ')}\n` +
      `  意図と違う場合は --e2e-root <path> で指定してください。`
    );
  }
  if (stampRoot && e2e.detected && e2e.detected !== stampRoot) {
    console.log(
      `  ⚠ 記録は '${stampRoot}' ですが、検出結果は '${e2e.detected}' です。` +
      `記録を優先しました。切り替えるには --e2e-root ${e2e.detected} を指定してください。`
    );
  }
  if (stampRoot && stampRoot !== e2eRoot) {
    console.log(
      `  ⚠ 前回は '${stampRoot}' に配置していました。'${stampRoot}' 配下の不要になった` +
      `ファイルは自動削除しません。手で確認してください。`
    );
  }

  const planned = [];   // dry-run 用の操作一覧
  const created = [];
  const overwritten = [];
  const skipped = [];   // 内容が異なるため skip したファイル
  const skillNotes = []; // スキルの移行とリンクの報告
  const warnings = [];
  const pending = new Map(); // dry-run で書き込む予定だった内容(配置先のパス → 内容)

  // 2. 旧配置のスキルを .agents 側へ移す。編集済みでも内容を変えずに移し、
  //    差分の扱いは次のコピー処理(通常の diff と skip)に任せる
  let skillBefore = skillState(opts.target);
  if (skillBefore === 'legacy') {
    const links = linksToRewrite(opts.target);
    if (opts.dryRun || moveSkill(opts.target, links)) {
      planned.push(`move    ${SKILL_LINK} → ${SKILL_DIR}`);
      skillNotes.push(`${SKILL_LINK} を ${SKILL_DIR} へ移行`);
      for (const { rel, text } of links) {
        planned.push(`relink  ${SKILL_LINK}/${rel} → ${text}`);
        skillNotes.push(`${SKILL_DIR}/${rel} のリンクを、移行前と同じ場所を指すように書き換え`);
      }
    } else {
      // 両方に実体がある場合と同じ扱いにし、.claude 側を残したまま .agents 側に kit の内容を置く
      skillBefore = 'conflict';
      warnings.push(
        `${SKILL_LINK} には、移すと参照先が変わるリンクがあり、この環境ではリンクを作り直せないため移行しません: ` +
        links.map(l => l.rel).join(', ')
      );
    }
  }
  /** 現在の内容を読むパス。dry-run では、移行するファイルがまだ旧い場所にある */
  const currentPath = rel => join(
    opts.target,
    opts.dryRun && skillBefore === 'legacy' && rel.startsWith(`${SKILL_DIR}/`)
      ? SKILL_LINK + rel.slice(SKILL_DIR.length)
      : rel,
  );

  // 3. payload の再帰コピー
  for (const rel of walkFiles(PAYLOAD)) {
    const src = join(PAYLOAD, rel);
    const content = transformContent(rel, readFileSync(src), e2eRoot);
    let destRel = mapDestRel(rel, e2eRoot);

    if (rel === 'playwright.config.example.ts') {
      // 既存プロジェクトの設定は上書きしない。設定は**リポジトリ全体**を探索して
      // 判定する(ルートだけ見ていると frontend/playwright.config.ts のような
      // 構成で 2 つ目の設定を作ってしまう)。
      const rootConfig = join(opts.target, 'playwright.config.ts');
      const kitPlacedRoot = e2e.configs.length === 1
        && e2e.configs[0] === 'playwright.config.ts'
        && existsSync(rootConfig)
        && readFileSync(rootConfig).equals(content);
      if (e2e.configs.length === 0) {
        destRel = 'playwright.config.ts';
      } else if (kitPlacedRoot) {
        continue; // kit が設置したものなので何もしない(2 回目で .example が増えるのを防ぐ)
      } else {
        destRel = 'playwright.config.example.ts';
      }
    }

    // 両方に異なる実体があるときは、.claude 側も同じ規則(diff と skip、--force で上書き)で扱う
    const destRels = [destRel];
    if (skillBefore === 'conflict' && rel.startsWith(`${SKILL_DIR}/`)) {
      destRels.push(SKILL_LINK + rel.slice(SKILL_DIR.length));
    }
    for (const placeRel of destRels) placeFile(rel, placeRel, content);
  }

  function placeFile(rel, destRel, content) {
    const src = join(PAYLOAD, rel);
    const dest = join(opts.target, destRel);
    const current = currentPath(destRel);

    if (!existsSync(current)) {
      planned.push(`create  ${destRel}`);
      created.push(destRel);
      if (opts.dryRun) {
        pending.set(dest, content);
      } else {
        mkdirSync(dirname(dest), { recursive: true });
        writeFileSync(dest, content);
        if (destRel.endsWith('.sh')) applyExecBit(src, dest);
      }
      return;
    }

    const existing = readFileSync(current);
    if (existing.equals(content)) return; // 同一内容 → サイレント skip

    if (opts.force) {
      // リンク先は利用者のファイルかもしれないので書き込まず、リンクの方を通常のファイルに置き換える
      const isLink = lstatSync(current).isSymbolicLink();
      planned.push(`overwrite ${destRel}${isLink ? '(リンクを通常のファイルに置き換え)' : ''}`);
      overwritten.push(destRel);
      if (opts.dryRun) {
        pending.set(dest, content);
      } else {
        if (isLink) rmSync(dest);
        writeFileSync(dest, content);
        if (destRel.endsWith('.sh')) applyExecBit(src, dest);
      }
    } else {
      planned.push(`skip(差分あり) ${destRel}`);
      skipped.push(destRel);
      console.log(`\n差分あり(上書きしません): ${destRel}`);
      console.log(unifiedDiff(existing.toString('utf8'), content.toString('utf8'), `target/${destRel}`, `payload/${rel}`));
    }
  }

  // 4. .claude 側をリンクにする。コピー処理で状態が変わるため調べ直す(dry-run では、書き込む予定の内容を反映する)
  let skillAfter = skillState(opts.target, pending);
  // 更新前に同じ内容だったコピーとの食い違いは、kit が .agents 側を更新して生じたもの。
  // 利用者の編集は含まれないので、警告せずに追随させる
  if (skillBefore === 'copy' && skillAfter === 'conflict') skillAfter = 'stale';
  if (opts.dryRun) {
    if (['absent', 'legacy', 'copy', 'stale'].includes(skillAfter)) planned.push(`link    ${SKILL_LINK} → ${SKILL_DIR}`);
  } else if (['absent', 'copy', 'stale'].includes(skillAfter)) {
    const note = linkSkill(opts.target, skillAfter);
    if (note) skillNotes.push(note);
  }
  if (skillAfter === 'conflict') {
    warnings.push(
      `${SKILL_LINK} と ${SKILL_DIR} の内容が異なるため、リンクに置き換えません。\n` +
      `  必要な内容を ${SKILL_DIR} にまとめ、${SKILL_LINK} を削除してから update を実行してください。`
    );
  } else if (skillAfter === 'foreign') {
    warnings.push(
      `${SKILL_LINK} は ${SKILL_DIR} へのリンクではないため、変更しません。\n` +
      `  kit のスキルを使うには、${SKILL_LINK} を削除してから update を実行してください。`
    );
  }

  // 5. openspec/config.yaml のマージ
  const configPath = join(opts.target, 'openspec', 'config.yaml');
  const configBefore = existsSync(configPath) ? readFileSync(configPath, 'utf8') : null;
  const merged = mergeConfig(configBefore, opts.language);
  warnings.push(...merged.warnings);
  if (merged.text !== null) {
    for (const n of merged.notes) planned.push(`config  ${n}`);
    if (!opts.dryRun) {
      mkdirSync(dirname(configPath), { recursive: true });
      writeFileSync(configPath, merged.text);
    }
  }

  // 6. インストールスタンプ(version か e2eRoot が変わったときだけ書く。no-op の update で git 差分を作らない)
  const stampChanged = stampData?.version !== version || stampData?.e2eRoot !== e2eRoot;
  if (stampChanged) {
    planned.push(`stamp   ${STAMP_FILE} (version ${version}, e2eRoot ${e2eRoot})`);
    if (!opts.dryRun) {
      writeFileSync(
        stampPath,
        JSON.stringify({ version, installedAt: new Date().toISOString(), e2eRoot }, null, 2) + '\n',
      );
    }
  }

  // 7. 結果表示
  if (opts.dryRun) {
    console.log('\n実行予定の操作(書き込みは行っていません):');
    if (planned.length === 0) console.log('  (なし)');
    for (const p of planned) console.log(`  ${p}`);
  } else {
    console.log('');
    console.log(`作成: ${created.length} 件 / 上書き: ${overwritten.length} 件 / 差分により skip: ${skipped.length} 件`);
    for (const n of skillNotes) console.log(`  スキル: ${n}`);
    for (const n of merged.notes) console.log(`  config.yaml: ${n}`);
    if (created.length === 0 && overwritten.length === 0 && skillNotes.length === 0 && merged.notes.length === 0) {
      console.log('  変更はありません(既に最新です)。');
    }
  }

  if (skipped.length) {
    console.log('\n以下のファイルは対象側の内容が異なるため skip しました(上書きするには --force):');
    for (const f of skipped) console.log(`  - ${f}`);
  }
  for (const w of warnings) console.log(`\n⚠ ${w}`);

  // openspec init 前に導入した場合の案内(config.yaml があると init --language はエラーになる)
  if (!existsSync(join(opts.target, 'openspec', 'specs'))) {
    console.log('\n次のステップ: openspec init --tools <tool>   # 例: --tools claude');
    console.log('  ※ openspec/config.yaml が既にあるため、openspec init に --language を付けるとエラーになります。');
    console.log('    言語はこの kit の --language で指定してください。');
  }

  console.log(opts.dryRun ? `\ndry-run 完了。書き込みは行っていません。` : `\n${verb}が完了しました。`);
  return 0;
}

function applyExecBit(src, dest) {
  try {
    const mode = statSync(src).mode;
    if (mode & 0o111) chmodSync(dest, mode & 0o777);
  } catch {
    /* 実行ビットの引き継ぎに失敗しても致命的ではない */
  }
}

try {
  process.exitCode = await main();
} catch (err) {
  if (err instanceof UsageError) {
    console.error(`エラー: ${err.message}\n\n${USAGE}`);
    process.exitCode = 2;
  } else {
    console.error(`エラー: ${err?.stack ?? err}`);
    process.exitCode = 1;
  }
}
