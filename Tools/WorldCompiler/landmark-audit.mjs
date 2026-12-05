// Build-only evidence. Source scope counts are pre-batch; packed mesh counts
// are post-batch and do not pretend to identify individual binary triangles.
export const manhattanScopes={
 esb:'empire-state',chrysler:'chrysler',vanderbilt:'one-vanderbilt',gctGroup:'grand-central-metlife',
 bpGroup:'bryant-park-library',tsGroup:'one-times-square',rockGroup:'rockefeller',citiGroup:'citigroup',
 flatironGroup:'flatiron',seagramGroup:'seagram',owtcGroup:'one-world-trade'
};
export const boroughScopes=['statue-of-liberty','ellis-island','governors-island','ravenswood','newtown-creek','pepsi-cola-gantry','domino-sugar','yankee-stadium','hoboken-terminal'];
export function addGeometryAudit(ledger,scope,geometry,material,instances=1){
  if(!geometry?.attributes?.position||!material||Array.isArray(material))throw Error('unsupported audit geometry '+scope);
  const n=(geometry.index?.count??geometry.attributes.position.count)/3*instances;
  if(!Number.isSafeInteger(n)||n<0||!Number.isSafeInteger(instances)||instances<0)throw Error('invalid audit triangles '+scope);
  if(!n)return;
  const row=ledger[scope]??(ledger[scope]={meshRecords:0,instances:0,triangles:0,normalTriangles:0,uvTriangles:0,vertexColorTriangles:0,nodeColorTriangles:0,textureTriangles:0,emissiveTriangles:0,unresolvedNodeColorTriangles:0,materials:{}});
  const node=Boolean(material.colorNode),texture=Boolean(material.map||material.alphaMap||material.normalMap||material.roughnessMap||material.metalnessMap||material.emissiveMap);
  const emissive=Boolean(material.emissiveNode||material.emissiveMap||material.emissive?.getHex?.());
  const swatch=material.userData?.nativeBaseSRGB;
  const rgb=swatch?swatch.reduce((v,c)=>(v<<8)|Math.round(c*255),0):material.color?.getHex?.()??null;
  const descriptor={type:material.type??'unknown',rgb,swatch:swatch??null,nodeColor:node,texture,emissive,roughness:material.roughness??null,metalness:material.metalness??null,transparent:Boolean(material.transparent),side:material.side??null};
  const key=JSON.stringify(descriptor);
  const record=row.materials[key]??(row.materials[key]={...descriptor,triangles:0});
  record.triangles+=n;
  row.meshRecords++;row.instances+=instances;row.triangles+=n;
  if(geometry.attributes.normal)row.normalTriangles+=n;
  if(geometry.attributes.uv)row.uvTriangles+=n;
  if(geometry.attributes.color)row.vertexColorTriangles+=n;
  if(node)row.nodeColorTriangles+=n;
  if(node&&!swatch)row.unresolvedNodeColorTriangles+=n;
  if(texture)row.textureTriangles+=n;
  if(emissive)row.emissiveTriangles+=n;
}
export function auditTree(ledger,scope,object){
  object.traverse(obj=>{
    if(obj.isMesh&&obj.visible)addGeometryAudit(ledger,scope,obj.geometry,obj.material,obj.isInstancedMesh?obj.count:1);
  });
}
export function injectManhattanAudit(source){
  const replace=(a,b)=>{if(source.split(a).length!==2)throw Error('Manhattan audit anchor: '+a);source=source.replace(a,b);};
  replace('function buildLandmarks(scene) {',addGeometryAudit.toString()+'\n'+auditTree.toString()+'\nfunction buildLandmarks(scene) {');
  for(const [name,id] of Object.entries(manhattanScopes)){
    const a='    group.add('+name+');';
    replace(a,'    '+name+'.userData.nativeLandmarkScope='+JSON.stringify(id)+';\n'+a);
  }
  const anchor='  const facadeBoxes = new Map();';
  replace(anchor,'  const nativeSourceAudit={};\n  for(const root of group.children){if(root.userData.nativeLandmarkScope)auditTree(nativeSourceAudit,root.userData.nativeLandmarkScope,root);}\n  group.userData.nativeSourceAudit=nativeSourceAudit;\n'+anchor);
  return source;
}
export function injectBoroughAudit(source){
  const replace=(a,b)=>{if(source.split(a).length!==2)throw Error('borough audit anchor: '+a);source=source.replace(a,b);};
  const anchor='function createPartCollector() {';
  replace(anchor,addGeometryAudit.toString()+'\nlet nativeAuditScope="unscoped";\nconst nativeSourceAudit={};\n'+anchor);
  const add='    if (matrix) g.applyMatrix4(matrix);';
  replace(add,'    addGeometryAudit(nativeSourceAudit,nativeAuditScope,geometry,material);\n'+add);
  for(const [id,a] of [
    ['statue-of-liberty','  buildStatueOfLiberty(parts, lm);'],
    ['ellis-island','  buildEllisIsland(parts, lm, list);'],
    ['governors-island','  buildGovernorsIsland(parts, lm, list, landMat, group);'],
    ['ravenswood','  // --- Ravenswood Generating Station'],
    ['newtown-creek','  // --- Newtown Creek Wastewater'],
    ['pepsi-cola-gantry','  // --- Pepsi-Cola sign'],
    ['domino-sugar','  // --- Domino Sugar refinery'],
    ['yankee-stadium','  // --- Yankee Stadium'],
    ['hoboken-terminal','  // --- Hoboken Terminal'],
    ['roosevelt-tram','  const tram = buildRooseveltTram(group, bridgeParts, lm);']
  ])replace(a,'  nativeAuditScope='+JSON.stringify(id)+';\n'+a);
  replace('  for (const spec of EAST_RIVER_BRIDGES) {','  for (const spec of EAST_RIVER_BRIDGES) {\n    nativeAuditScope=spec.id;');
  replace('  for (const spec of OUTER_BRIDGES) buildOuterBridge(group, bridgeParts, spec, bridgeMats);','  for (const spec of OUTER_BRIDGES) {nativeAuditScope=spec.id;buildOuterBridge(group, bridgeParts, spec, bridgeMats);}');
  return source;
}
export function verifyLandmarkAudit(index,pack){
  const audit=index.landmarkAudit;
  if(!audit||audit.schema!=='nyc-landmark-audit.v1'||audit.pack!==pack)throw Error('missing landmark audit '+pack);
  const expected=pack==='static'?Object.values(manhattanScopes):pack==='terrain'?boroughScopes:[];
  for(const id of expected)if(!(audit.sourceScopes[id]?.triangles>0))throw Error('missing source landmark '+pack+': '+id);
  const validate=row=>{
    if(!Number.isSafeInteger(row.triangles)||row.triangles<=0||row.meshRecords<=0)throw Error('bad landmark geometry audit');
    for(const key of ['normalTriangles','uvTriangles','vertexColorTriangles','nodeColorTriangles','textureTriangles','emissiveTriangles','unresolvedNodeColorTriangles']){
      if(!Number.isSafeInteger(row[key])||row[key]<0||row[key]>row.triangles)throw Error('bad audit attribute '+key);
    }
    if(Object.values(row.materials).reduce((sum,m)=>sum+m.triangles,0)!==row.triangles)throw Error('audit material total');
  };
  for(const row of Object.values(audit.sourceScopes))validate(row);
  for(const row of Object.values(audit.emittedScopes))validate(row);
  const total=Object.values(audit.emittedScopes).reduce((sum,row)=>sum+row.triangles,0);
  if(total!==index.sourceCount)throw Error('capture/pack triangle count mismatch '+pack);
  if(audit.emittedScopes.landmark?.triangles<1||audit.emittedScopes.ground?.triangles<1)throw Error('missing emitted category '+pack);
  if(audit.emittedScopes.landmark.triangles+audit.emittedScopes.ground.triangles!==total)throw Error('unexpected emitted scope '+pack);
  if(index.counts.landmark+index.counts.ground+index.degenerate!==total)throw Error('compiled triangle accounting '+pack);
  return audit;
}
export function attachLandmarkAudit(index,capture,pack){
  index.landmarkAudit={schema:'nyc-landmark-audit.v1',pack,sourceScopes:capture.sourceScopes,emittedScopes:capture.emittedScopes,
    sourceScopeMeaning:pack==='static'?'named groups before facade batching':'collector inputs before material batching; direct meshes and list buildings excluded from named source counts',
    emittedScopeMeaning:'all captured mesh triangles after batching, including instancing; grouped by category, not per-landmark binary identity',
    nativeFormat:index.attributeProtocol?'position + legacy RGB, material IDs and source normal/UV attributes; texture pixels and node graphs not retained':index.materialProtocol?'position + flat RGB plus fragment material IDs and descriptor table; source normals, UV, texture pixels and node graphs not retained':'position + flat RGB only; original normals, texture samples, material parameters and node graphs are not retained'};
  verifyLandmarkAudit(index,pack);
  return index;
}
