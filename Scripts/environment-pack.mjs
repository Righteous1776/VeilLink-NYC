import fs from 'node:fs/promises';
import path from 'node:path';
import crypto from 'node:crypto';
const sha=data=>crypto.createHash('sha256').update(data).digest('hex');
export const presets=['golden','midday','twilight','midnight'];
export async function validateEnvironmentPack(dir,root=process.cwd()){
 const m=JSON.parse(await fs.readFile(path.join(dir,'manifest.json'),'utf8'));
 if(m.schema!==1||m.three!=='187'||m.format!=='rgba16f-le'||m.orientation!=='webgl-render-target'||
    m.cubeSize!==256||m.mipLevels!==6||m.ggxSamples!==256||Object.keys(m.files||{}).length!==144)throw Error('Invalid HDR pack header');
 if(m.lightingSHA256!==sha(await fs.readFile(path.join(root,'Engine/Scene/js/lighting.js')))||
    m.lockSHA256!==sha(await fs.readFile(path.join(root,'package-lock.json'))))throw Error('Stale HDR source revision');
 let bytes=0;
 for(const p of presets){
  let nonzero=0;
  for(let lod=0;lod<6;lod++)for(let face=0;face<6;face++){
   const name=p+'-'+lod+'-'+face+'.rgba16f',data=await fs.readFile(path.join(dir,name)),row=m.files[name];
   if(!row||data.length!==(256>>lod)**2*8||row.bytes!==data.length||row.sha256!==sha(data))throw Error('HDR integrity failure: '+name);
   for(let i=0;i<data.length;i+=2){
    const bits=data.readUInt16LE(i);
    if((bits&0x7c00)===0x7c00)throw Error('Nonfinite HDR: '+name);
    if(i%8!==6&&(bits&0x7fff))nonzero++;
   }
   bytes+=data.length;
  }
  if(!nonzero)throw Error('Black HDR preset '+p);
 }
 return {manifest:m,bytes};
}
