/**
 * Exact-source importer for the user's "纽约城市.zip" upload (69 files).
 * Every line in source-manifest.tsv is a Git blob SHA-1 calculated from the
 * uploaded archive bytes; content is fetched by immutable blob identity.
 * Only runs during DEVELOPMENT/CI. Offline game never requests a network URL.
 */
import fs from 'node:fs/promises';
import path from 'node:path';
import crypto from 'node:crypto';
const lines=(await fs.readFile(new URL('./source-manifest.tsv',import.meta.url),'utf8')).trim().split('\n');
const root=path.resolve('Engine/Scene');
const token=process.env.GITHUB_TOKEN||'';
async function fetchBlob(sha){
  const u='https://api.github.com/repos/mrdoob/slop-newyork/git/blobs/'+sha;
  for(let attempt=0;attempt<4;attempt++){
    const r=await fetch(u,{headers:{Accept:'application/vnd.github+json','X-GitHub-Api-Version':'2022-11-28','User-Agent':'VeilLink-NYC-Exact-Source-Importer',...(token?{Authorization:'Bearer '+token}:{})}});
    if(!r.ok){if(attempt<3 && [429,500,502,503,504].includes(r.status)){await new Promise(r=>setTimeout(r,1000*(attempt+1)));continue;}throw new Error('Blob fetch '+sha+' failed: '+r.status);}
    const j=await r.json();
    if(j.encoding!=='base64'||typeof j.content!=='string')throw new Error('Unsupported blob encoding '+sha);
    return Buffer.from(j.content.replace(/\s+/g,''),'base64');
  }
}
let imported=0,skipped=0,bytes=0;
for(const line of lines){
  const [relative,sha,sizeStr]=line.split('|');
  if(!relative||!(/^[0-9a-f]{40}$/.test(sha))||!(/^\d+$/.test(sizeStr))||relative.includes('..')||path.isAbsolute(relative))throw new Error('Invalid manifest entry '+line);
  const destination=path.resolve(root,relative);
  if(!destination.startsWith(root+path.sep))throw new Error('Unsafe target '+relative);
  let existing;
  try{existing=await fs.readFile(destination)}catch(e){if(e.code!=='ENOENT')throw e;}
  if(existing){
    const sum=crypto.createHash('sha1').update('blob '+existing.length+'\0').update(existing).digest('hex');
    if(sum!==sha)throw new Error('Refusing to overwrite user edits: '+relative);
    skipped++;continue;
  }
  const data=await fetchBlob(sha);
  if(data.length!==Number(sizeStr))throw new Error('Source size mismatch '+relative);
  const actual=crypto.createHash('sha1').update('blob '+data.length+'\0').update(data).digest('hex');
  if(actual!==sha)throw new Error('Source hash mismatch '+relative);
  await fs.mkdir(path.dirname(destination),{recursive:true});
  await fs.writeFile(destination,data);
  imported++;bytes+=data.length;
  console.log('Imported '+relative);
}
console.log(JSON.stringify({expected:lines.length,imported,skipped,bytes,exactSource:true}));