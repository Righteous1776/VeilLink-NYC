import {readFile,writeFile,mkdir,mkdtemp,copyFile,rm} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {createRequire} from 'node:module';
import {tmpdir} from 'node:os';
import path from 'node:path';
const [root]=process.argv.slice(2);
const check=(ok,msg)=>{if(!ok)throw Error(msg)};
const digest=b=>createHash('sha256').update(b).digest('hex');
const require=createRequire(import.meta.url);
const basisRoot=path.resolve('node_modules/three/examples/jsm/libs/basis');
const temp=await mkdtemp(path.join(tmpdir(),'nyc-basis-'));
try{
 const loader=path.join(temp,'basis.cjs');
 await copyFile(path.join(basisRoot,'basis_transcoder.js'),loader);
 const factory=require(loader);
 check(typeof factory==='function','Basis factory');
 const wasmBinary=await readFile(path.join(basisRoot,'basis_transcoder.wasm'));
 const basis=await new Promise((resolve,reject)=>{
  const settings={wasmBinary,onRuntimeInitialized(){resolve(settings);},onAbort:reject};
  try{const result=factory(settings);if(result&&typeof result.then==='function')result.then(resolve,reject);}catch(e){reject(e);}
 });
 basis.initializeBasis();
 const catalog=JSON.parse(await readFile(path.join(root,'CATALOG.json'),'utf8'));
 const target=path.join(root,'GPU');await mkdir(target);
 const entries=new Map();
 for(const model of catalog.models){
  const folder=path.join(root,model.key),manifest=JSON.parse(await readFile(path.join(folder,'MODEL.json'),'utf8'));
  for(const img of manifest.images){
   if(img.mime!=='image/ktx2'||entries.has(img.sha256))continue;
   const data=await readFile(path.join(folder,img.path));check(digest(data)===img.sha256,'image source digest');
   check(data.length>=80&&data.subarray(0,12).equals(Buffer.from([171,75,84,88,32,50,48,187,13,10,26,10])),'KTX2 header');
   const width=data.readUInt32LE(20),height=data.readUInt32LE(24),levels=data.readUInt32LE(40);
   check(width>0&&height>0&&width<=4096&&height<=4096&&levels>0&&levels<=1+Math.floor(Math.log2(Math.max(width,height)))&&data.readUInt32LE(28)===0&&data.readUInt32LE(32)<=1&&data.readUInt32LE(36)===1,'KTX2 shape');
   const ktx=new basis.KTX2File(new Uint8Array(data));
   try{
    check(ktx.isValid()&&ktx.getWidth()===width&&ktx.getHeight()===height&&ktx.getLevels()===levels,'KTX2 decoded extent');
    check(ktx.startTranscoding(),'Basis start');
    const format=1; // cTFETC2_RGBA: native Metal EAC/ETC2 RGBA8 blocks.
    let offset=0;const mips=[],chunks=[];
    for(let level=0;level<levels;level++){
     const w=Math.max(1,width>>level),h=Math.max(1,height>>level),bytesPerRow=Math.ceil(w/4)*16,bytes=bytesPerRow*Math.ceil(h/4);
     check(ktx.getImageTranscodedSizeInBytes(level,0,0,format)===bytes,'block extent');
     const dst=new Uint8Array(bytes);
     check(ktx.transcodeImage(dst,level,0,0,format,0,-1,-1),'Basis transcode');
     chunks.push(Buffer.from(dst));mips.push({level,width:w,height:h,offset,bytes,bytesPerRow});offset+=bytes;
    }
    const payload=Buffer.concat(chunks),name=img.sha256+'.gpu';
    await writeFile(path.join(target,name),payload);
    const transfer=ktx.getDFDTransferFunc()===2?'sRGB':'linear';
    entries.set(img.sha256,{sourceSHA256:img.sha256,path:name,sha256:digest(payload),format:'etc2rgba8',transfer,bytes:payload.length,width,height,hasAlpha:!!ktx.getHasAlpha(),mips});
   }finally{ktx.close();ktx.delete();}
  }
 }
 check(entries.size===93,'texture count');
 const textures=[...entries.values()].sort((a,b)=>a.sourceSHA256.localeCompare(b.sourceSHA256)),bytes=textures.reduce((a,b)=>a+b.bytes,0);
 check(bytes<=128*1024*1024,'environment GPU catalogue cap');
 await writeFile(path.join(target,'GPU_TEXTURE_MANIFEST.json'),JSON.stringify({schema:'nyc-gpu-textures.v1',status:'offline_transcoded_not_device_uploaded',textures},null,2)+'\n');
 console.log('V14_ENVIRONMENT_GPU PASS',textures.length,bytes);
}finally{await rm(temp,{recursive:true,force:true});}
