import {readFile,writeFile,mkdir,mkdtemp,copyFile,rm} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {createRequire} from 'node:module';
import {deflateSync} from 'node:zlib';
import {tmpdir} from 'node:os';
import path from 'node:path';

const [source,out,mode,...extra]=process.argv.slice(2);
const assert=(ok,message)=>{if(!ok)throw Error(message)};
const sha=b=>createHash('sha256').update(b).digest('hex');
assert(extra.length===0&&(mode===undefined||mode==='--same-run'),'rail staging mode');
const sameRun=mode==='--same-run';
const producerRun=sameRun?Number(process.env.GITHUB_RUN_ID):48207647807;
const producerCommit=process.env.GITHUB_SHA;
assert(!sameRun||(Number.isSafeInteger(producerRun)&&producerRun>0&&
 /^[a-f0-9]{40}$/.test(producerCommit??'')),'same-run producer identity');
const manifestBytes=await readFile(path.join(source,'CONVERSION_MANIFEST.json'));
const manifest=JSON.parse(manifestBytes);
const lock=JSON.parse(await readFile('Tools/CI/v15-transport-lock.json','utf8'));
const chosen=[['metro-train-car',1],['rail-track-straight',2]];
const require=createRequire(import.meta.url);
const basisRoot=path.resolve('node_modules/three/examples/jsm/libs/basis');
const temp=await mkdtemp(path.join(tmpdir(),'nyc-rail-basis-'));
const rows=[],images=new Map();
let total=0;
function crc(data){
 let c=0xffffffff;
 for(const byte of data){
  c^=byte;
  for(let i=0;i<8;i++)c=(c>>>1)^((c&1)?0xedb88320:0);
 }
 return (c^0xffffffff)>>>0;
}
function chunk(type,data){
 const tag=Buffer.from(type);
 const len=Buffer.alloc(4),sum=Buffer.alloc(4);
 len.writeUInt32BE(data.length);
 sum.writeUInt32BE(crc(Buffer.concat([tag,data])));
 return Buffer.concat([len,tag,data,sum]);
}
function png(width,height,rgba){
 assert(rgba.length===width*height*4,'PNG extent');
 const header=Buffer.alloc(13);
 header.writeUInt32BE(width,0);header.writeUInt32BE(height,4);
 header[8]=8;header[9]=6;
 const scan=Buffer.alloc(height*(width*4+1));
 for(let y=0;y<height;y++)rgba.copy(scan,y*(width*4+1)+1,y*width*4,(y+1)*width*4);
 return Buffer.concat([Buffer.from([137,80,78,71,13,10,26,10]),chunk('IHDR',header),chunk('IDAT',deflateSync(scan)),chunk('IEND',Buffer.alloc(0))]);
}
async function put(relative,bytes){
 assert(!relative.includes('..')&&!relative.startsWith('/'),'unsafe output');
 total+=bytes.length;assert(total<=96*1024*1024,'rail model pack budget');
 const target=path.join(out,relative);
 await mkdir(path.dirname(target),{recursive:true});
 await writeFile(target,bytes);
 return {path:relative,bytes:bytes.length,sha256:sha(bytes)};
}
try{
 await mkdir(out,{recursive:false});
 const loader=path.join(temp,'basis.cjs');
 await copyFile(path.join(basisRoot,'basis_transcoder.js'),loader);
 const factory=require(loader);
 const wasmBinary=await readFile(path.join(basisRoot,'basis_transcoder.wasm'));
 const basis=await new Promise((resolve,reject)=>{
  const settings={wasmBinary,onRuntimeInitialized(){resolve(settings)},onAbort:reject};
  try{const v=factory(settings);if(v&&typeof v.then==='function')v.then(resolve,reject)}catch(e){reject(e)}
 });
 basis.initializeBasis();
 for(const [id,lod] of chosen){
  const record=manifest.records.find(x=>x.id===id&&x.lod===lod);
  const pinned=lock.archives.flatMap(x=>x.assets).find(x=>x.id===id)?.variants.find(x=>x.lod===lod);
  assert(record&&pinned&&record.sourceSHA256===pinned.sha256,'source pin');
  const index=await readFile(path.join(source,record.index));
  const geometry=await readFile(path.join(source,record.geometry));
  assert(sha(index)===record.indexSHA256&&sha(geometry)===record.geometrySHA256,'converted digest');
  const j=JSON.parse(index);
  const indexFile=await put(id+'/lod'+lod+'.json',index);
  const geometryFile=await put(id+'/lod'+lod+'.meshbin',geometry);
  const refs=[];
  for(const img of j.images){
   const old=images.get(img.sha256);
   if(old){refs.push(old);continue}
   const data=await readFile(path.join(source,img.path));
   assert(sha(data)===img.sha256&&data.length===img.bytes,'source image digest');
   let result;
   if(img.mimeType==='image/ktx2'){
    const ktx=new basis.KTX2File(new Uint8Array(data));
    try{
     assert(ktx.isValid()&&ktx.startTranscoding(),'basis image');
     // Select an existing source mip rather than resampling the original.
     let level=0;
     while(level+1<ktx.getLevels()&&Math.max(ktx.getWidth()>>level,ktx.getHeight()>>level)>1024)level++;
     const w=Math.max(1,ktx.getWidth()>>level),h=Math.max(1,ktx.getHeight()>>level);
     assert(w<=2048&&h<=2048,'rail scene texture extent');
     const format=13; // cTFRGBA32
     assert(ktx.getImageTranscodedSizeInBytes(level,0,0,format)===w*h*4,'RGBA extent');
     const rgba=new Uint8Array(w*h*4);
     assert(ktx.transcodeImage(rgba,level,0,0,format,0,-1,-1),'RGBA transcode');
     const file=await put('images/'+img.sha256+'.png',png(w,h,Buffer.from(rgba)));
     result={sourceSHA256:img.sha256,...file,width:w,height:h,sourceMip:level};
    }finally{ktx.close();ktx.delete()}
   }else{
    const ext=img.mimeType==='image/jpeg'?'jpg':img.mimeType==='image/png'?'png':null;
    assert(ext,'unsupported rail scene source image');
    result={sourceSHA256:img.sha256,...await put('images/'+img.sha256+'.'+ext,data),width:null,height:null,sourceMip:0};
   }
   images.set(img.sha256,result);refs.push(result);
  }
  rows.push({id,lod,sourceSHA256:record.sourceSHA256,index:indexFile,geometry:geometryFile,images:refs,triangles:j.triangles});
 }
 const receipt=sameRun
   ?{schema:2,sourceCommit:lock.stagingCommit,convertedRun:producerRun,
     producerCommit,conversionManifestSHA256:sha(manifestBytes),rows}
   :{schema:1,sourceCommit:lock.stagingCommit,convertedRun:producerRun,rows};
 await put('RAIL_MODELS.json',Buffer.from(JSON.stringify(receipt,null,2)+'\n'));
 console.log('V15_RAIL_MODEL_PACK PASS',rows.map(x=>[x.id,x.lod,x.triangles]),images.size,total);
}catch(e){await rm(out,{recursive:true,force:true});throw e}
finally{await rm(temp,{recursive:true,force:true})}
