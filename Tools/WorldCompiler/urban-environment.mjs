import {createHash} from 'node:crypto';
const sha=b=>createHash('sha256').update(b).digest('hex');
export const landUseBounds={minX:-14000,maxX:18000,minZ:-24000,maxZ:28000,width:1024,height:1664};
export function injectUrbanTSL(source){
 const insert=(fn,anchor,line)=>{
  const i=source.indexOf('function '+fn+'(');
  if(i<0)throw Error('missing urban material '+fn);
  const j=source.indexOf('\nfunction ',i+1),end=j<0?source.length:j;
  const body=source.slice(i,end);
  if(body.split(anchor).length!==2)throw Error('urban material anchor '+fn);
  source=source.slice(0,i)+body.replace(anchor,line+'\n'+anchor)+source.slice(end);
 };
 insert('createWaterMaterial','  const waveTex = getWaterWaveTexture();','  mat.userData.nativeMaterial={family:"urban-water",baseRGB:0x162d2c,parameters:{}};');
 insert('createParkLawnMaterial','  const cGrassDeep = color(isMeadow ? 0x2c5c28 : 0x224c20);','  mat.userData.nativeMaterial={family:"park-lawn",baseRGB:isMeadow?0x2c5c28:0x224c20,parameters:{midRGB:isMeadow?0x457d36:0x36682c,sunRGB:0x6b9c3e}};');
 insert('createRoadSurfaceMaterial','  const cAsphaltDark = color(0x2b2e33);','  mat.userData.nativeMaterial={family:"road-surface",baseRGB:0x2b2e33,parameters:{lightRGB:0x464a51}};');
 insert('createSidewalkMaterial','  const cConcreteA = color(0x8e8d85);','  mat.userData.nativeMaterial={family:"sidewalk",baseRGB:0x73726b,parameters:{lightRGB:0x8e8d85,panel:1.5}};');
 insert('createCurbMaterial','  mat.aoNode = canyonSkyAONode();','  mat.userData.nativeMaterial={family:"curb",baseRGB:0x4c4c45,parameters:{lightRGB:0x63635a,panel:1.5}};');
 insert('createParkPavingMaterial','  mat.aoNode = canyonSkyAONode();','  mat.userData.nativeMaterial={family:"park-paving",baseRGB:0x9d9c95,parameters:{}};');
 insert('createParkWallMaterial','  mat.aoNode = canyonSkyAONode();','  mat.userData.nativeMaterial={family:"park-wall",baseRGB:0x55524d,parameters:{}};');
 return source;
}
export function injectUrbanBorough(source){
 const replace=(a,b)=>{if(source.split(a).length!==2)throw Error('urban borough anchor '+a);source=source.replace(a,b);};
 replace('  const mat = new THREE.MeshStandardNodeMaterial({ roughness: 0.92, metalness: 0.0 });','  const mat = new THREE.MeshStandardNodeMaterial({ roughness: 0.92, metalness: 0.0 });\n  mat.userData.nativeMaterial={family:"borough-land",baseRGB:0x687b59,textureReferenced:true,parameters:{}};');
 replace('  const mat = new THREE.MeshStandardNodeMaterial({ roughness: 0.86, metalness: 0.0 });','  const mat = new THREE.MeshStandardNodeMaterial({ roughness: 0.86, metalness: 0.0 });\n  mat.userData.nativeMaterial={family:"bulkhead",baseRGB:0x77766e,parameters:{course:0.85,wetLow:-1.95,wetHigh:-1.0}};');
 replace('const landUseTexture = new THREE.DataTexture(luData, LU.w, LU.h, THREE.RGBAFormat);',`const landUseTexture = new THREE.DataTexture(luData, LU.w, LU.h, THREE.RGBAFormat);
 globalThis.nycCaptureLandUse=()=>{
  let binary='';
  for(let i=0;i<luData.length;i+=16384)binary+=String.fromCharCode(...luData.subarray(i,i+16384));
  return {minX:LU.minX,maxX:LU.maxX,minZ:LU.minZ,maxZ:LU.maxZ,width:LU.w,height:LU.h,rgbaBase64:btoa(binary)};
 };`);
 return source;
}
export function buildLandUse(capture){
 for(const [k,v] of Object.entries(landUseBounds))if(capture[k]!==v)throw Error('land use bounds '+k);
 const binary=Buffer.from(capture.rgbaBase64,'base64');
 if(binary.length!==landUseBounds.width*landUseBounds.height*4)throw Error('land use byte count');
 const coverage=[0,0,0,0];
 for(let i=0;i<binary.length;i++)if(binary[i]>0)coverage[i%4]++;
 if(coverage.some(v=>v===0))throw Error('empty land use channel');
 return {binary,index:{schema:'nyc-land-use.v1',...landUseBounds,bytes:binary.length,sha256:sha(binary),coverage}};
}
export function verifyLandUse(index,binary){
 if(index.schema!=='nyc-land-use.v1'||index.bytes!==binary.length||index.sha256!==sha(binary))throw Error('land use digest');
 const rebuilt=buildLandUse({...index,rgbaBase64:binary.toString('base64')});
 if(JSON.stringify(index.coverage)!==JSON.stringify(rebuilt.index.coverage))throw Error('land use coverage');
}
