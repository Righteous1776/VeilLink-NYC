// Offline meshopt decode smoke; original GLBs are retained unchanged.
import {readFile,writeFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {fileURLToPath} from 'node:url';
import path from 'node:path';
import {MeshoptDecoder} from 'three/addons/libs/meshopt_decoder.module.js';
const root=path.join(path.dirname(fileURLToPath(import.meta.url)),'tevy-v1');
const manifest=JSON.parse(await readFile(path.join(root,'INTAKE_MANIFEST.json'),'utf8'));
await MeshoptDecoder.ready;
let total=0,views=0;
const MAX=256*1024*1024;
const evidence=[];
for(const file of manifest.files){
 const raw=await readFile(path.join(root,file.path));
 if(createHash('sha256').update(raw).digest('hex')!==file.sha256)throw Error('input hash mismatch');
 const jlen=raw.readUInt32LE(12);
 const g=JSON.parse(raw.subarray(20,20+jlen).toString('utf8'));
 const binary=raw.subarray(28+jlen);
 let decoded=0,viewCount=0;
 const hash=createHash('sha256');
 for(const view of g.bufferViews??[]){
  const e=view.extensions?.EXT_meshopt_compression;
  if(!e)continue;
  const off=e.byteOffset??0,n=e.byteLength,size=e.count*e.byteStride;
  if(![off,n,size,e.count,e.byteStride].every(Number.isSafeInteger)||e.buffer!==0||off<0||n<=0||off+n>binary.length||size<=0||size!==view.byteLength||size>MAX||total+size>MAX)throw Error('invalid meshopt extent '+file.path);
  const output=new Uint8Array(size);
  MeshoptDecoder.decodeGltfBuffer(output,e.count,e.byteStride,binary.subarray(off,off+n),e.mode,e.filter??'NONE');
  hash.update(output);decoded+=size;total+=size;viewCount++;views++;
 }
 let ktx2=[];
 for(const image of g.images??[]){
  if(image.mimeType!=='image/ktx2')continue;
  const v=g.bufferViews[image.bufferView],off=v.byteOffset??0,n=v.byteLength;
  if(v.buffer!==0||off<0||n<80||off+n>binary.length)throw Error('invalid KTX2 extent');
  const b=binary.subarray(off,off+n);
  if(b.subarray(0,12).toString('hex')!=='ab4b5458203230bb0d0a1a0a')throw Error('invalid KTX2 signature');
  const width=b.readUInt32LE(20),height=b.readUInt32LE(24),levels=b.readUInt32LE(40);
  if(width<1||height<1||width>4096||height>4096||levels<1||levels>16)throw Error('texture dimensions out of budget');
  ktx2.push({width,height,levels,vkFormat:b.readUInt32LE(12),supercompression:b.readUInt32LE(44)});
 }
 evidence.push({path:file.path,decodedMeshoptViews:viewCount,decodedGeometryBytes:decoded,decodedSHA256:hash.digest('hex'),ktx2,unknownRequiredExtensions:file.unknownRequiredExtensions,triangleCountAgrees:file.triangleCountAgrees});
}
await writeFile(path.join(root,'OFFLINE_DECODE_REPORT.json'),JSON.stringify({status:'meshopt_decode_verified_ktx2_headers_inspected',nativePackIntegrated:false,textureTranscodeVerified:false,totalDecodedBytes:total,decodedViews:views,files:evidence},null,2)+'\n');
console.log('V14_OFFLINE_MESHOPT_DECODE',views,'views',total,'bytes');
