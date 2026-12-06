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
export function extractEscapeGeometry(source){
 const a='function floorGeometry() {',b='// Six masked planes';
 if(source.split(a).length!==2||source.split(b).length!==2)throw Error('source escape geometry anchor');
 return source.slice(source.indexOf(a),source.indexOf(b));
}
export function extractEscapeProxy(source){
 const a='function proxyGeometry() {',b='function flagRange(attribute, count) {';
 if(source.split(a).length!==2||source.split(b).length!==2||source.indexOf(a)>=source.indexOf(b))throw Error('source escape proxy anchor');
 return source.slice(source.indexOf(a),source.indexOf(b));
}
export function buildBuildingDetailTemplates(THREE,mergeGeometries,blocks,towerSource,escapeSource,proxySource){
 const keys=['cornices','waterTowers','hvacUnits','awnings','scaffoldSheds','yards','fireEscapes'];
 if(!Array.isArray(blocks)||!blocks.length||blocks.length>100000)throw Error('building detail blocks');
 const unit=new THREE.BoxGeometry(1,1,1);
 const {barrelGeo,coneGeo,legsGeo}=new Function('THREE','mergeGeometries',towerSource+';return {barrelGeo,coneGeo,legsGeo};')(THREE,mergeGeometries);
 const palette=[0x9e222e,0x1f593b,0x213d68,0xd9912b,0x2d2d32];
 const templates=new Map(),counts=Object.fromEntries(keys.map(k=>[k,0]));
 const dummy=new THREE.Object3D();
 let awningOrdinal=0,escapeFloors=0;
 const storeLights=[];
 const floor=new Function('THREE','const STOREY=3.5;'+escapeSource+';return floorGeometry();')(THREE);
 const floorVariants=new Map();
 const proxy=new Function('THREE','mergeGeometries',proxySource+';return proxyGeometry();')(THREE,mergeGeometries);
 // Extract only the source triangles visible for each original flag/parity.
 function escapeVariant(parity,flight,ladder){
  const key=parity+'-'+Number(flight)+'-'+Number(ladder);
  if(floorVariants.has(key))return floorVariants.get(key);
  const p=floor.attributes.position,uv=floor.attributes.uv,part=floor.attributes.escapePart;
  const pos=[],tex=[],parts=[];
  for(let i=0;i<floor.index.count;i+=3){
   const indices=[0,1,2].map(k=>floor.index.getX(i+k)),id=part.getX(indices[0]);
   if(id===4&&!ladder||id>=2&&id<=3&&!flight)continue;
   if(parity)[indices[1],indices[2]]=[indices[2],indices[1]];
   for(const j of indices){pos.push(p.getX(j)*(parity?-1:1),p.getY(j),p.getZ(j));tex.push(uv.getX(j),uv.getY(j));parts.push(id);}
  }
  const g=new THREE.BufferGeometry();
  g.setAttribute('position',new THREE.Float32BufferAttribute(pos,3));
  g.setAttribute('uv',new THREE.Float32BufferAttribute(tex,2));
  g.setAttribute('escapePart',new THREE.Float32BufferAttribute(parts,1));
  floorVariants.set(key,g);return g;
 }
 function template(name,geo){
  if(templates.has(name))return templates.get(name);
  const p=geo.attributes.position,uv=geo.attributes.uv,index=geo.index;
  if(!p||!uv||p.count!==uv.count)throw Error('source building template UV');
  geo.computeBoundingSphere();
  const sphere=geo.boundingSphere,vertices=[];
  for(let i=0;i<(index?index.count:p.count);i++){
   const j=index?index.getX(i):i;
   const part=geo.attributes.escapePart;
   let packed;
   if(part){
    // 11 bits U over [0,20], 10 bits V and 3 bits source part.
    const u=uv.getX(j),v=uv.getY(j),id=part.getX(j);
    if(u<0||u>20||v<0||v>1||!Number.isInteger(id)||id<0||id>4)throw Error('escape source attributes');
    packed=Math.round(u*2047/20)+2048*Math.round(v*1023)+2097152*id;
   }else{
    const u=Math.round(Math.max(0,Math.min(1,uv.getX(j)))*4095),v=Math.round(Math.max(0,Math.min(1,uv.getY(j)))*4095);
    packed=u+4096*v;
   }
   vertices.push(p.getX(j),p.getY(j),p.getZ(j),packed);
  }
  const t={name,vertices,placements:[],bounds:[sphere.center.x,sphere.center.y,sphere.center.z,sphere.radius]};
  templates.set(name,t);return t;
 }
 function place(name,geo,row,y,w,h,d,rgb,family,ry,storey=0,nominalHeight=0){
  if(![row.x,y,row.z,w,h,d,ry].every(Number.isFinite)||Math.max(Math.abs(row.x),Math.abs(y),Math.abs(row.z))>100000||Math.min(w,h,d)<=0||Math.max(w,h,d)>1000)throw Error('source building detail transform '+name);
  dummy.position.set(row.x,y,row.z);dummy.rotation.set(0,ry,0);dummy.scale.set(w,h,d);dummy.updateMatrix();
  template(name,geo).placements.push(...dummy.matrix.elements,rgb,family,storey,nominalHeight);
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
   const ry=a.ry??b.ry;
   place('Architecture-StoreFascia',unit,a,4.68,.28,.86,a.d*.92,0xffffff,28+theme,ry);
   if(a.sideDir!==-1&&a.sideDir!==1)throw Error('source storefront direction');
   const ox=Math.cos(ry)*a.sideDir,oz=-Math.sin(ry)*a.sideDir;
   storeLights.push({x:a.x+ox*.45,y:4.35,z:a.z+oz*.45,tx:a.x+ox*1.85,tz:a.z+oz*1.85,color:[0xffd896,0xd8eeff,0xffe4ad,0xffbe88,0xfff2d6][theme],intensity:46*(.85-.15)/.90,range:12,spot:true,store:true});
  }
  for(const s of b.scaffoldSheds)place('Architecture-ScaffoldShed',unit,s,s.y+3.6,s.w,.85,s.d,0x214f37,27,s.ry??b.ry);
  for(const y of b.yards)place('Architecture-Yard',unit,{x:(y.x0+y.x1)*.5,z:(y.z0+y.z1)*.5},.225,y.x1-y.x0,.05,y.z1-y.z0,0x6b8545,33,y.ry??0);
  for(const fe of b.fireEscapes){
   if(!Number.isInteger(fe.landings)||fe.landings<2||fe.landings>7||!Number.isFinite(fe.storey)||fe.storey<=0||fe.storey>10||!Number.isFinite(fe.facing)||!Number.isFinite(fe.h)||Math.abs(fe.h-((fe.landings-1)*fe.storey+1))>1e-6)throw Error('source escape record');
   const scale=fe.storey/3.5;
   place('Architecture-EscapeProxy',proxy,fe,fe.y-scale*2.2,1,fe.h-1+scale*3.2,1,0x25292c,35,(fe.ry??b.ry)+fe.facing,fe.storey,fe.h);
   for(let i=0;i<fe.landings;i++){
    const parity=i%2,flight=i<fe.landings-1,ladder=i===0;
    const name='Architecture-Escape-'+parity+'-'+Number(flight)+'-'+Number(ladder);
    place(name,escapeVariant(parity,flight,ladder),fe,fe.y+i*fe.storey,1,fe.storey/3.5,1,0x25292c,34,(fe.ry??b.ry)+fe.facing);
    escapeFloors++;
   }
  }
 }
 const result=[...templates.values()];
 const instances=result.reduce((n,t)=>n+t.placements.length/20,0);
 if(instances!==counts.cornices+counts.waterTowers*3+counts.hvacUnits+counts.awnings*2+counts.scaffoldSheds+counts.yards+escapeFloors+counts.fireEscapes)throw Error('building detail instance conservation');
 counts.escapeFloors=escapeFloors;
 return {templates:result,counts,instances,storeLights};
}
