// Build-only named source identity. Do not mutate the upstream scene files.
export function sourceScope(obj,instance=0){
 if(obj.userData.nativeInstanceScopes)return obj.userData.nativeInstanceScopes[instance]??'unscoped';
 for(let m=obj;m;m=m.parent)if(m.userData.nativeLandmarkScope)return m.userData.nativeLandmarkScope;
 return 'unscoped';
}
export function injectManhattanRestoration(source){
 const replace=(a,b)=>{if(source.split(a).length!==2)throw Error('landmark restoration anchor '+a);source=source.replace(a,b);};
 replace('d: depth * partScale.z });','d: depth * partScale.z, nativeScope: nativeOwner(m) });');
 replace('  const partPos = new THREE.Vector3();','  const nativeOwner=(m)=>{for(let p=m;p;p=p.parent)if(p.userData.nativeLandmarkScope)return p.userData.nativeLandmarkScope;return "unscoped";};\n  const partPos = new THREE.Vector3();');
 replace('    const inst = createFacadeBoxes(mat, boxes);','    const inst = createFacadeBoxes(mat, boxes);\n    inst.userData.nativeInstanceScopes=boxes.map(b=>b.nativeScope);');
 // Final material batching erases named ownership, but is only an upstream
 // rendering optimization. Native compiler does its own spatial batching.
 replace('  batchStaticGroupMeshes(group, new Set([stainlessSteelMat]));','  // Native capture retains original named mesh ownership before final batching.');
 return source;
}
export function injectTerrainRestoration(source){
 const replace=(a,b)=>{if(source.split(a).length!==2)throw Error('terrain restoration anchor '+a);source=source.replace(a,b);};
 replace('  const buckets = new Map();\n  const unitBox','  const buckets = new Map();\n  const nativeKeys=new Map();\n  const unitBox');
 replace('    let arr = buckets.get(material);\n    if (!arr) buckets.set(material, (arr = []));','    let scopes=nativeKeys.get(material);if(!scopes)nativeKeys.set(material,scopes=new Map());\n    let key=scopes.get(nativeAuditScope);if(!key)scopes.set(nativeAuditScope,key={material,scope:nativeAuditScope});\n    let arr=buckets.get(key);if(!arr)buckets.set(key,arr=[]);');
 replace('      for (const [material, geos] of buckets) {','      for (const [key, geos] of buckets) {\n        const {material,scope}=key;');
 replace('        const mesh = new THREE.Mesh(merged, material);','        const mesh = new THREE.Mesh(merged, material);\n        mesh.userData.nativeLandmarkScope=scope;');
 replace('   group.add(pm);'.trimStart(),'pm.userData.nativeLandmarkScope="pepsi-cola-gantry";group.add(pm);');
 replace('   group.add(dm);'.trimStart(),'dm.userData.nativeLandmarkScope="domino-sugar";group.add(dm);');
 replace('    const mesh = new THREE.Mesh(mound, landMat);','    const mesh = new THREE.Mesh(mound, landMat);\n    mesh.userData.nativeLandmarkScope="governors-island";');
 return source;
}
// Manhattan facade boxes are unrotated in the upstream re-emission path.
// Capture authored instance dimensions and seed, not a guessed AABB.
export function facadeInstanceParameters(obj,inst,world){
 if(obj.material?.userData?.nativeMaterial?.parameters?.boxLocal!==1)return undefined;
 if(!obj.isInstancedMesh||!obj.geometry.attributes.box)throw Error('box-local material without box data');
 const a=obj.geometry.attributes.box,e=world.elements;
 const w=a.getX(inst),h=a.getY(inst),d=a.getZ(inst),seed=a.getW(inst);
 if(Math.max(Math.abs(e[1]),Math.abs(e[2]),Math.abs(e[4]),Math.abs(e[6]),Math.abs(e[8]),Math.abs(e[9]))>1e-4||
    [w,h,d].some(v=>!Number.isFinite(v)||v<=0)||[e[0]-w,e[5]-h,e[10]-d].some(v=>Math.abs(v)>1e-3))throw Error('unsupported facade box transform');
 return {boxX:e[12],boxY:e[13],boxZ:e[14],boxW:w,boxH:h,boxD:d,boxSeed:seed};
}
export function addScopeRun(runs,scope){
 const last=runs[runs.length-1];if(last&&last[0]===scope)last[1]++;else runs.push([scope,1]);
}
export function verifyLandmarkCoverage(index,binary,materialBinary,attributeBinary,pack){
 const cover=index.landmarkCoverage;
 if(!cover||cover.schema!=='nyc-landmark-coverage.v1')throw Error('missing named coverage '+pack);
 const actual={};
 for(const cell of index.chunks){
  let i=0;
  for(const [name,count] of cell.scopeRuns??(cover.defaultScope==='ground'?[['ground',cell.count]]:[])){
   if(typeof name!=='string'||!/^[-a-z0-9]+$/.test(name)||!Number.isSafeInteger(count)||count<=0||i+count>cell.count)throw Error('invalid landmark scope run');
   const r=actual[name]??(actual[name]={fragments:0,min:[Infinity,Infinity,Infinity],max:[-Infinity,-Infinity,-Infinity],families:{},colors:{},boxFragments:0,normalVertices:0,uvVertices:0});
   r.fragments+=count;
   for(let j=0;j<count;j++,i++){
    const offset=cell.offset+i*48,material=index.materialProtocol.materials[materialBinary.readUInt16LE(offset/48*2)];
    if(!material)throw Error('missing scope material');
    r.families[material.family]=(r.families[material.family]??0)+1;
    const rgb=material.baseRGB.toString(16).padStart(6,'0');r.colors[rgb]=(r.colors[rgb]??0)+1;
    if(material.parameters.boxW>0)r.boxFragments++;
    for(let v=0;v<3;v++){
     const o=offset+v*16,coords=[binary.readFloatLE(o)+cell.x*index.cellMeters,binary.readFloatLE(o+4),binary.readFloatLE(o+8)+cell.z*index.cellMeters];
     coords.forEach((x,k)=>{r.min[k]=Math.min(r.min[k],x);r.max[k]=Math.max(r.max[k],x);});
     const n=attributeBinary.readUInt32LE(offset/48*36+v*12);
     r.normalVertices+=Number(Boolean(n&0x40000000));r.uvVertices+=Number(Boolean(n&0x80000000));
    }
   }
  }
  if(i!==cell.count)throw Error('incomplete landmark scope coverage');
 }
 for(const [name,row] of Object.entries(cover.source)){
  if(row.sourceTriangles!==row.degenerate+row.nonDegenerate||row.fragments!==(actual[name]?.fragments??0))throw Error('scope accounting '+name);
 }
 if(Object.keys(actual).some(name=>!cover.source[name]))throw Error('unknown emitted scope');
 const named=index.landmarkAudit?.sourceScopes??{};
 for(const [name,row] of Object.entries(named)){
  if(!cover.source[name]||cover.source[name].sourceTriangles<row.triangles)throw Error('source scope missing triangles '+name);
 }
 if(pack==='static'){
  for(const [name,height] of [['empire-state',443],['chrysler',319]]){
   const r=actual[name];
   if(!r||Math.abs((r.max[1]-r.min[1])-height)>8||r.boxFragments<1||!r.families.prewar||r.normalVertices<1||r.uvVertices<1)throw Error('landmark geometry/material coverage '+name);
  }
  if(!actual.chrysler.families['chrysler-crown'])throw Error('Chrysler crown material absent');
 }
 if(pack==='terrain'){
  const r=actual['statue-of-liberty'];
  if(!r||r.max[1]-r.min[1]<80||r.max[1]-r.min[1]>105||!r.colors['6b9e8c']||!r.colors['9e9482']||!r.families['emissive-trim']||r.normalVertices<1||r.uvVertices<1)throw Error('Liberty geometry/material coverage');
 }
 return actual;
}
