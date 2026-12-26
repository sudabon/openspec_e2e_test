// セルフテスト用。シンボリックリンクを作れない環境(権限のない Windows など)を再現する。
// 使い方: node --import ./test/fixtures/deny-symlink.mjs install.mjs ...
import fs from 'node:fs';
import { syncBuiltinESMExports } from 'node:module';

fs.symlinkSync = () => {
  throw Object.assign(new Error('EPERM: operation not permitted, symlink'), { code: 'EPERM' });
};
syncBuiltinESMExports();
