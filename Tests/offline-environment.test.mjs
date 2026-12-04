import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import {validateEnvironmentPack,presets} from '../Scripts/environment-pack.mjs';
const sha=x=>crypto.createHash('sha256').update(x).digest('hex');
test('HDR validation rejects corrupted and stale packs and checks all mip faces',async()=>{
 const d=fs.mkdtempSync(path.join(os.tmpdir(),'nyc-hdr-'));
 try{
  const m={schema:1,three:'187',format:'rgba16f-le',orientation:'webgl-render-target',cubeSize:256,mipLevels:6,ggxSamples:256,
   lightingSHA256:sha(fs.readFileSync('Engine/Scene/js/lighting.js')),lockSHA256:sha(fs.readFileSync('package-lock.json')),files:{}};
  for(const p of presets)for(let l=0;l<6;l++)for(let f=0;f<6;f++){
   const b=Buffer.alloc((256>>l)**2*8);b.writeUInt16LE(0x3c00,0);
   const n=p+'-'+l+'-'+f+'.rgba16f';fs.writeFileSync(path.join(d,n),b);m.files[n]={bytes:b.length,sha256:sha(b)};
  }
  const mp=path.join(d,'manifest.json');fs.writeFileSync(mp,JSON.stringify(m));
  assert.equal((await validateEnvironmentPack(d)).bytes,16773120);
  const n=path.join(d,'golden-0-0.rgba16f'),b=fs.readFileSync(n);b[1]^=1;fs.writeFileSync(n,b);
  await assert.rejects(validateEnvironmentPack(d),/integrity failure/);
  m.lightingSHA256='0'.repeat(64);fs.writeFileSync(mp,JSON.stringify(m));
  await assert.rejects(validateEnvironmentPack(d),/Stale HDR/);
 }finally{fs.rmSync(d,{recursive:true,force:true})}
});
