/**
 * Verify immutable original NYC source, with an explicit allowlist for
 * intentional iOS 15 compatibility edits. Never overwrite local source.
 *
 * The source manifest represents the user's original ZIP.
 */
import fs from 'node:fs/promises';
import path from 'node:path';
import crypto from 'node:crypto';
const root=process.cwd();
const lines=(await fs.readFile('Scripts/source-manifest.tsv','utf8')).trim().split('\n');
const approved = {
  'index.html': '209080c43fbc2e8c578a3dc5226562ca88ef1a17',
  'js/main.js': '56d08d89059d449f4a901c344035d68570f0d51c',
  'js/lighting.js': '20ee2584b69bc788888369bb195ad5650c50dc06',
  'js/touch-controls.js': 'efc93381a65569f1ee408e749d85cc78428a91eb',
  'tests/touch-controls.test.cjs': '1cb1a49d23db963714a08a41139ec7eab914d951',
  'tests/boot.test.cjs': '4aac40d5c2a0f820b9092490b23e67535fd9afc3',
  'tests/teleports.test.cjs': 'e5046485da9fe83b50e42cb1ce0749dcaa120035'
};
const actualBlob = bytes => crypto.createHash('sha1').update('blob '+bytes.length+'\0').update(bytes).digest('hex');
let original=0, approvedUpdates=0;
for(const line of lines) {
  const [relative, originalSHA]=line.split('|');
  if(!(/^[0-9a-f]{40}$/.test(originalSHA)) || relative.includes('..') || path.isAbsolute(relative))
    throw Error('Invalid source manifest entry: '+line);
  const content=await fs.readFile(path.join(root,'Engine','Scene',relative));
  const digest=actualBlob(content);
  if(digest===originalSHA) {original++; continue;}
  if(digest===approved[relative]) {approvedUpdates++;continue;}
  throw Error('Unreviewed scene difference at '+relative+': '+digest+'; expected original '+originalSHA+' or reviewed '+(approved[relative]||'NONE'));
}
if(original+approvedUpdates!==69 || approvedUpdates!==Object.keys(approved).length)
  throw Error('Unexpected provenance counts '+JSON.stringify({original,approvedUpdates}));
console.log('NYC source integrity PASS: '+original+' original, '+approvedUpdates+' reviewed iOS15 edits');
