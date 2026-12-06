// Build-time only. Transcode KTX2 Basis textures into Metal-native block formats.
import {readFile,writeFile,mkdir,rm} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {createRequire} from 'node:module';
import {fileURLToPath} from 'node:url';
import path from 'node:path';
const require=createRequire(import.meta.url),root=path.dirname(fileURLToPath(import.meta.url));
const input=path.join(root,'converted-v14-vehicles'),out=path.join(root,'converted-v14-textures');
const hash=b=>createHash('sha256').update(b).digest('hex');
const check=(b,msg)=>{if(!b)throw Error(msg)};
const manifest=JSON.parse(await readFile(path.join(input,'CONVERSION_MANIFEST.json'),'utf8'));
const jsPath=require.resolve('three/addons/libs/basis/basis_transcoder.js');
const wasmPath=path.join(path.dirname(jsPath),'basis_transcoder.wasm');
const js=await readFile(jsPath,'utf8'),wasm=await readFile(wasmPath);
const mod={exports:{}};
const factory=new Function('require','module','exports','__filename','__dirname',js+'\nreturn BASIS;')(require,mod,mod.exports,jsPath,path.dirname(jsPath));
const basis=await factory({wasmBinary:new Uint8Array(wasm)});
basis.initializeBasis();
await rm(out,{recursive:true,force:true});await mkdir(out,{recursive:true});
const results=[];
let total=0;
for(const t of manifest.textures){
 check(t.mimeType==='image/ktx2'&&/^textures\/[a-f0-9]{64}\.ktx2$/.test(t.path),'unexpected texture');
 const raw=await readFile(path.join(input,t.path));
 check(raw.length===t.bytes&&hash(raw)===t.sha256,'source hash');
 check(raw.subarray(0,12).toString('hex')==='ab4b5458203230bb0d0a1a0a','KTX2 signature');
 const dfdOffset=raw.readUInt32LE(48),dfdLength=raw.readUInt32LE(52);
 check(dfdLength>=24&&dfdOffset+dfdLength<=raw.length,'DFD extent');
 const transfer=raw[dfdOffset+14];
 check(transfer===1||transfer===2,'unsupported transfer '+transfer);
 const file=new basis.KTX2File(new Uint8Array(raw));
 try{
  check(file.isValid()&&(file.isUASTC()||file.isETC1S()),'unsupported basis type');
  const width=file.getWidth(),height=file.getHeight(),levels=file.getLevels();
  check(width>=1&&height>=1&&width<=4096&&height<=4096&&levels>=1&&levels<=1+Math.floor(Math.log2(Math.max(width,height)))&&(file.getLayers()||1)===1&&file.getFaces()===1,'texture dimensions');
  // Same enum values as the pinned three.js KTX2Loader. ETC1S -> ETC2 RGBA;
  // UASTC -> ASTC 4x4. Both consume 16 bytes per 4x4 block.
  const target=file.isUASTC()?10:1,format=target===10?'astc4x4':'etc2rgba8';
  check(file.startTranscoding(),'basis start');
  const mips=[],chunks=[];let offset=0;
  for(let level=0;level<levels;level++){
   const w=Math.max(1,width>>level),h=Math.max(1,height>>level);
   const info=file.getImageLevelInfo(level,0,0);
   check(info.origWidth===w&&info.origHeight===h,'mip dimensions');
   const row=Math.ceil(w/4)*16,n=row*Math.ceil(h/4);
   check(file.getImageTranscodedSizeInBytes(level,0,0,target)===n,'block size');
   const dst=new Uint8Array(n);
   check(file.transcodeImage(dst,level,0,0,target,0,-1,-1),'transcode failed '+t.path+' mip '+level);
   chunks.push(Buffer.from(dst));mips.push({level,width:w,height:h,offset,bytes:n,bytesPerRow:row});offset+=n;
  }
  const data=Buffer.concat(chunks,offset);
  check(data.length===offset&&data.length<=32*1024*1024&&total+data.length<=128*1024*1024,'texture byte budget');
  const filename=t.sha256+'.gpu';
  await writeFile(path.join(out,filename),data);
  results.push({sourceSHA256:t.sha256,sourceBytes:raw.length,path:filename,sha256:hash(data),bytes:data.length,format,transfer:transfer===2?'sRGB':'linear',width,height,hasAlpha:!!file.getHasAlpha(),mips});
  total+=data.length;
 }finally{file.close();file.delete()}
}
check(results.length===37,'texture count');
const report={schema:'nyc-gpu-textures.v1',status:'offline_transcoded_not_device_uploaded',source:'converted-v14-vehicles/CONVERSION_MANIFEST.json',toolchain:{three:'0.187.0',wasmSHA256:hash(wasm),jsSHA256:hash(Buffer.from(js))},textures:results,totals:{sourceBytes:results.reduce((s,x)=>s+x.sourceBytes,0),gpuBlockBytes:total,astc:results.filter(x=>x.format==='astc4x4').length,etc2:results.filter(x=>x.format==='etc2rgba8').length}};
await writeFile(path.join(out,'GPU_TEXTURE_MANIFEST.json'),JSON.stringify(report,null,2)+'\n');
console.log('V14_GPU_TEXTURES',JSON.stringify(report.totals));
