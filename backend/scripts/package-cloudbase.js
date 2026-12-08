'use strict';
const {cpSync, mkdirSync, mkdtempSync, writeFileSync, rmSync} = require('node:fs');
const {tmpdir} = require('node:os');
const {resolve, join} = require('node:path');
const {execFileSync} = require('node:child_process');

// Explicit allowlist: never package credentials, tests, node_modules or local files.
const backend = resolve(__dirname, '..');
const entries={wardrobeTryOn:'try_on',wardrobePhotoEdit:'photo_edit',wardrobeAgent:'handler',wardrobeRecognition:'recognition',wardrobeRecognitionWorker:'recognition_worker'};
const staging = mkdtempSync(join(tmpdir(), 'closet-agent-package-'));
try {
  cpSync(join(backend, 'src'), join(staging, 'src'), {recursive: true});

  writeFileSync(join(staging, 'package.json'), JSON.stringify({
    name: 'closet-wardrobe-agent', version: '1.0.0', private: true,
    main: 'index.js', engines: {node: '>=20'},
  }, null, 2) + '\n');
  mkdirSync(resolve(backend, '../build'), {recursive: true});
  for(const [name,entry] of Object.entries(entries)) {
    writeFileSync(join(staging,'index.js'),`'use strict';\nmodule.exports = require('./src/adapters/cloudbase/${entry}');\n`);
    const output=resolve(backend,`../build/${name}.zip`);
    const archive=join(staging,`${name}.zip`);
    execFileSync('zip',['-qr',archive,'index.js','package.json','src'],{cwd:staging});
    cpSync(archive,output);console.log(`CloudBase package: ${output}`);
  }
} finally {
  rmSync(staging, {recursive: true, force: true});
}
