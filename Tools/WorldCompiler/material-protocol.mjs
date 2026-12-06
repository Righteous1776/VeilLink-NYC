import {createHash} from 'node:crypto';
import {validateSidecarDigestCatalog,sidecarDigest} from './sidecar-digests.mjs';
const digest=b=>createHash('sha256').update(b).digest('hex');
export const MATERIAL_SCHEMA='nyc-native-materials.v1';
// Browser capture. No scene or source mutation apart from capture metadata.
export function createMaterialRegistry(){
 const materials=[],triangleMaterialIDs=[],keys=new Map();
 const rgbFromSwatch=a=>a.reduce((v,c)=>(v<<8)|Math.round(c*255),0);
 function register(m,legacyRGB,instanceParameters){
  const tag=m.userData?.nativeMaterial;
  const family=tag?.family??(m.colorNode?'unresolved-node':m.map?'texture':'standard');
  const descriptor={
   family,baseRGB:tag?.baseRGB??(m.userData?.nativeBaseSRGB?rgbFromSwatch(m.userData.nativeBaseSRGB):legacyRGB),legacyRGB,
   roughness:m.roughness??1,metalness:m.metalness??0,opacity:m.opacity??1,alphaTest:m.alphaTest??0,
   emissiveRGB:m.emissive?.getHex?.()??0,emissiveIntensity:m.emissiveIntensity??0,
   side:m.side??0,transparent:Boolean(m.transparent),nodeColor:Boolean(m.colorNode),
   nodeEmission:Boolean(m.emissiveNode),textureReferenced:Boolean(tag?.textureReferenced||m.map||m.alphaMap||m.normalMap||m.roughnessMap||m.metalnessMap||m.emissiveMap),
   parameters:{...(tag?.parameters??{}),...(instanceParameters??{})}
  };
  const key=JSON.stringify(descriptor);
  if(!keys.has(key)){
   if(materials.length>=65535)throw Error('too many static materials');
   keys.set(key,materials.length);materials.push(descriptor);
  }
  return keys.get(key);
 }
 return {materials,triangleMaterialIDs,register};
}
// Hook exact authored values, including resolved defaults, rather than guessing
// them from a rendered RGB swatch or serializing a Three.js node graph.
export function injectTSLMaterialParameters(source){
 const apply=(fn,anchor,line)=>{
  const i=source.indexOf('function '+fn+'(');
  if(i<0)throw Error('missing material factory '+fn);
  const j=source.indexOf('\nfunction ',i+1);
  const end=j<0?source.length:j;
  const body=source.slice(i,end);
  if(body.split(anchor).length!==2)throw Error('material factory anchor '+fn);
  source=source.slice(0,i)+body.replace(anchor,line+'\n'+anchor)+source.slice(end);
 };
 apply('createPreWarBuildingMaterial','  const cStone = uniform(new THREE.Color(stoneColor));',
  '  mat.userData.nativeMaterial={family:"prewar",baseRGB:stoneColor,parameters:{stoneColor,trimColor,windowGlassColor,windowWidth,floorHeight,windowRatioX,windowRatioY,litProbability,warmth,crownGlowHeight,crownGlowColor,seed,boxLocal:Number(boxLocal),cornerPier}};');
 apply('createCurtainWallMaterial','  const cGlass = uniform(new THREE.Color(glassTint));',
  '  mat.userData.nativeMaterial={family:"curtain-wall",baseRGB:glassTint,parameters:{glassTint,frameTint,windowWidth,floorHeight,mullionThickness,spandrelRatio,litProbability,warmth,reflectivity,seed,boxLocal:Number(boxLocal)}};');
 apply('createChryslerCrownMaterial','  const cSteel = color(0xe4edf5);',
  '  mat.userData.nativeMaterial={family:"chrysler-crown",baseRGB:0xe4edf5,parameters:{steelRGB:0xe4edf5,seamRGB:0x8e9ba8,frameRGB:0x28323c,glassRGB:0x162432,glowRGB:0xffe094}};');
 apply('createBillboardMaterial','  const canvasTex = createBillboardCanvasTexture(key);',
  '  mat.userData.nativeMaterial={family:"billboard",textureReferenced:true,parameters:{themeIndex:key}};');
 return source;
}
export function injectBoroughMaterialParameters(source){
 const replace=(a,b)=>{if(source.split(a).length!==2)throw Error('borough material anchor '+a);source=source.replace(a,b+'\n'+a);};
 replace('  const base = srgbUniform(rgb[0], rgb[1], rgb[2]);','  mat.userData.nativeMaterial={family:"landmark-weathered",parameters:{flood,noise,courses}};');
 replace('  const c = srgbUniform(rgb[0], rgb[1], rgb[2]);','  mat.userData.nativeMaterial={family:"emissive-trim",parameters:{dayGlow,nightGlow}};');
 replace('  stack.colorNode = mix(srgb(0.86, 0.85, 0.83), srgb(0.66, 0.2, 0.16), step(0.5, fract(positionWorld.y.div(30.0))));',
 '  stack.userData.nativeMaterial={family:"striped-stack",baseRGB:0xdbd9d4,parameters:{stripeRGB:0xa83329,period:30}};');
 replace('  glassBand.colorNode = srgb(0.3, 0.45, 0.6);',
 '  glassBand.userData.nativeMaterial={family:"glass-band",parameters:{nightGlow:0.6}};');
 replace('  lamp.colorNode = srgb(0.62, 0.61, 0.58);',
 '  lamp.userData.nativeMaterial={family:"bridge-lamp",baseRGB:0x9e9c94,parameters:{nightGlow:9,emissiveRGB:0xffe0a8}};');
 replace('  necklace.colorNode = srgb(0.7, 0.7, 0.68);',
 '  necklace.userData.nativeMaterial={family:"bridge-lamp",baseRGB:0xb3b3ad,parameters:{nightGlow:12,emissiveRGB:0xfff2d9}};');
 replace('  const t = texture(tex);','  mat.userData.nativeMaterial={family:"sign",textureReferenced:true,parameters:{nightGlow}};');
 return source;
}
export function validateMaterials(materials){
 if(!Array.isArray(materials)||!materials.length||materials.length>65535)throw Error('invalid material table');
 const families=new Set(['standard','texture','unresolved-node','prewar','curtain-wall','chrysler-crown','billboard','landmark-weathered','emissive-trim','striped-stack','glass-band','bridge-lamp','sign','urban-water','park-lawn','road-surface','sidewalk','curb','park-paving','borough-land','bulkhead','park-wall']);
 for(const m of materials){
  if(!families.has(m.family)||![m.baseRGB,m.legacyRGB,m.emissiveRGB].every(x=>Number.isInteger(x)&&x>=0&&x<=0xffffff)||
   ![m.roughness,m.metalness,m.opacity,m.alphaTest].every(x=>Number.isFinite(x)&&x>=0&&x<=1)||
   !Number.isFinite(m.emissiveIntensity)||m.emissiveIntensity<0||m.emissiveIntensity>10000||![0,1,2].includes(m.side)||
   ![m.transparent,m.nodeColor,m.nodeEmission,m.textureReferenced].every(x=>typeof x==='boolean')||
   !m.parameters||Array.isArray(m.parameters)||Object.entries(m.parameters).length>64||Object.entries(m.parameters).some(([k,v])=>!/^\w{1,64}$/.test(k)||!Number.isFinite(v)||Math.abs(v)>0xffffff))throw Error('invalid material descriptor');
  if(m.family==='billboard'&&(!m.textureReferenced||m.transparent||m.alphaTest!==0||!Number.isInteger(m.parameters.themeIndex)||m.parameters.themeIndex<0||m.parameters.themeIndex>5))throw Error('invalid original billboard theme');
 }
}
export function attachMaterialIndex(index,materials,materialBinary){
 validateMaterials(materials);
 if(materialBinary.length!==index.fragments*2)throw Error('material fragment count');
 index.materialProtocol={schema:MATERIAL_SCHEMA,recordBytes:2,bytes:materialBinary.length,sha256:digest(materialBinary),materials};
}
export function verifyMaterialPack(index,binary,materialBinary){
 const p=index.materialProtocol;
 if(!p||p.schema!==MATERIAL_SCHEMA||p.recordBytes!==2||p.bytes!==index.fragments*2||p.bytes!==materialBinary.length||digest(materialBinary)!==p.sha256)throw Error('material sidecar mismatch');
 validateMaterials(p.materials);
 validateSidecarDigestCatalog(index);
 for(const c of index.chunks){
  const start=c.offset/48*2,end=start+c.count*2;
  if(digest(materialBinary.subarray(start,end))!==sidecarDigest(index,c,'material'))throw Error('material cell checksum');
  for(let i=0;i<c.count;i++){
   const id=materialBinary.readUInt16LE(start+i*2),m=p.materials[id];
   if(!m||m.legacyRGB!==binary.readFloatLE(c.offset+i*48+12))throw Error('material ID/RGB mismatch');
  }
 }
 return p;
}
