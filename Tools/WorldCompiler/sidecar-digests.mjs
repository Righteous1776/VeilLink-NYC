const validHash=s=>typeof s==='string'&&/^[0-9a-f]{64}$/.test(s);
export function compactSidecarDigests(index){
 const values=[],map=new Map();
 const intern=hash=>{
  if(!validHash(hash))throw Error('invalid sidecar digest');
  if(!map.has(hash)){map.set(hash,values.length);values.push(hash);}
  return map.get(hash);
 };
 for(const c of index.chunks){
  c.sidecarRefs=[intern(c.materialSHA256),intern(c.attributeSHA256)];
  delete c.materialSHA256;delete c.attributeSHA256;
 }
 index.sidecarDigests=values;
}
export function validateSidecarDigestCatalog(index){
 const a=index.sidecarDigests;
 if(a===undefined)return;
 if(!Array.isArray(a)||a.length<1||a.length>index.chunks.length*2||a.some(x=>!validHash(x))||new Set(a).size!==a.length)throw Error('invalid sidecar digest catalog');
}
export function sidecarDigest(index,c,kind){
 const field=kind==='material'?'materialSHA256':'attributeSHA256',slot=kind==='material'?0:1;
 if(index.sidecarDigests!==undefined){
  const refs=c.sidecarRefs;
  if(c.materialSHA256!==undefined||c.attributeSHA256!==undefined||!Array.isArray(refs)||refs.length!==2||refs.some(x=>!Number.isSafeInteger(x)||x<0||x>=index.sidecarDigests.length))throw Error('bad sidecar digest reference');
  return index.sidecarDigests[refs[slot]];
 }
 if(c.sidecarRefs!==undefined||!validHash(c[field]))throw Error('missing inline sidecar digest');
 return c[field];
}
