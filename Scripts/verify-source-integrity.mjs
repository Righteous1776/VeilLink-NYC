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
  'index.html': '9210feecd7b154455ccce9df242487d217e2437f',
  'js/main.js': '8cd00fc47737df524bfa9882f742e74d6711f83b',
  'js/touch-controls.js': 'efc93381a65569f1ee408e749d85cc78428a91eb',
  'tests/touch-controls.test.cjs': '1cb1a49d23db963714a08a41139ec7eab914d951'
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
if(original+approvedUpdates!==69 || approvedUpdates!==4)
  throw Error('Unexpected provenance counts '+JSON.stringify({original,approvedUpdates}));
console.log('NYC source integrity PASS: '+original+' original, '+approvedUpdates+' reviewed iOS15 edits');
