// Restore actual original building-layout records in the existing shared
// furniture ABI (16-byte vertex / 80-byte placement). Build-time only.
export function extractTowerGeometry(source){
 const start='  const barrelGeo = new THREE.CylinderGeometry(1.65, 1.75, 3.6, 12);';
 const end='  const legsGeo = mergeGeometries(trestleParts, false);';
 if(source.split(start).length!==2||source.split(end).length!==2)throw Error('source tower template anchor');
 const a=source.indexOf(start),b=source.indexOf(end);
 if(b<=a)throw Error('source tower template order');
 return source.slice(a,b+end.length);
}
export function buildBuildingDetailTemplates(THREE,mergeGeometries,blocks,towerSource){
 const keys=['cornices','waterTowers','hvacUnits','awnings','scaffoldSheds'];
 if(!Array.isArray(blocks)||!blocks.length||blocks.length>100000)throw Error('building detail blocks');
 const unit=new THREE.BoxGeometry(1,1,1);
 const {barrelGeo,coneGeo,legsGeo}=new Function('THREE','mergeGeometries',towerSource+';return {barrelGeo,coneGeo,legsGeo};')(THREE,mergeGeometries);
 const palette=[0x9e222e,0x1f593b,0x213d68,0xd9912b,0x2d2d32];
 const templates=new Map(),counts=Object.fromEntries(keys.map(k=>[k,0]));
 const dummy=new THREE.Object3D();
 let awningOrdinal=0;
 function template(name,geo){
  if(templates.has(name))return templates.get(name);
  const p=geo.attributes.position,uv=geo.attributes.uv,index=geo.index;
  if(!p||!uv||p.count!==uv.count)throw Error('source building template UV');
  geo.computeBoundingSphere();
  const sphere=geo.boundingSphere,vertices=[];
  for(let i=0;i<(index?index.count:p.count);i++){
   const j=index?index.getX(i):i;
   const u=Math.round(Math.max(0,Math.min(1,uv.getX(j)))*4095),v=Math.round(Math.max(0,Math.min(1,uv.getY(j)))*4095);
   vertices.push(p.getX(j),p.getY(j),p.getZ(j),u+4096*v);
  }
  const t={name,vertices,placements:[],bounds:[sphere.center.x,sphere.center.y,sphere.center.z,sphere.radius]};
  templates.set(name,t);return t;
 }
 function place(name,geo,row,y,w,h,d,rgb,family,ry){
  if(![row.x,y,row.z,w,h,d,ry].every(Number.isFinite)||Math.max(Math.abs(row.x),Math.abs(y),Math.abs(row.z))>100000||Math.min(w,h,d)<=0||Math.max(w,h,d)>1000)throw Error('source building detail transform '+name);
  dummy.position.set(row.x,y,row.z);dummy.rotation.set(0,ry,0);dummy.scale.set(w,h,d);dummy.updateMatrix();
  template(name,geo).placements.push(...dummy.matrix.elements,rgb,family,0,0);
 }
 for(const b of blocks){
  if(!keys.every(k=>Array.isArray(b[k]))||!Number.isFinite(b.ry))throw Error('source building detail record');
  for(const key of keys){counts[key]+=b[key].length;if(counts[key]>200000)throw Error('source building detail count '+key);}
  for(const c of b.cornices)place('Architecture-Cornice',unit,c,c.y-c.h*.6,c.w,c.h,c.d,0xc8bca6,24,c.ry??b.ry);
  for(const t of b.waterTowers){
   place('Architecture-WaterTowerTrestle',legsGeo,t,t.y+1.3,1,1,1,0x262b30,26,t.ry??b.ry);
   place('Architecture-WaterTowerBarrel',barrelGeo,t,t.y+4.2,1,1,1,0x8e6343,21,t.ry??b.ry);
   place('Architecture-WaterTowerRoof',coneGeo,t,t.y+6.7,1,1,1,0x3b4045,25,t.ry??b.ry);
  }
  for(const u of b.hvacUnits)place('Architecture-HVAC',unit,u,u.y+u.h*.5,u.w,u.h,u.d,0x7c848c,22,u.ry??b.ry);
  for(const a of b.awnings){
   if(!Number.isInteger(a.colorIdx)||a.colorIdx<0||a.colorIdx>=palette.length)throw Error('source awning color');
   place('Architecture-Awning',unit,a,a.y,a.w,.75,a.d,palette[a.colorIdx],23,a.ry??b.ry);
   // Original source selected a theme by transient stream order. Native
   // chooses a stable global ordinal so a sign cannot change while moving.
   const theme=awningOrdinal++%5;
   place('Architecture-StoreFascia',unit,a,4.68,.28,.86,a.d*.92,0xffffff,28+theme,a.ry??b.ry);
  }
  for(const s of b.scaffoldSheds)place('Architecture-ScaffoldShed',unit,s,s.y+3.6,s.w,.85,s.d,0x214f37,27,s.ry??b.ry);
 }
 const result=[...templates.values()];
 const instances=result.reduce((n,t)=>n+t.placements.length/20,0);
 if(instances!==counts.cornices+counts.waterTowers*3+counts.hvacUnits+counts.awnings*2+counts.scaffoldSheds)throw Error('building detail instance conservation');
 return {templates:result,counts,instances};
}
