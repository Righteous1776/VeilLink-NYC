import {createHash} from 'node:crypto';
const digest=b=>createHash('sha256').update(b).digest('hex');
const keys=['minX','maxX','minY','maxY','minZ','maxZ'];
export function buildLandmarkCollision(rows,scope){
 if(!['manhattan','outer'].includes(scope)||!Array.isArray(rows)||rows.length<(scope==='manhattan'?11:20)||rows.length>40000)throw Error('landmark collision count '+scope);
 const clean=rows.map(r=>Object.fromEntries([...keys.map(k=>[k,Math.fround(r[k])]),...(r.scope?[['scope',r.scope]]:[])]));
 const cells=new Map();let memberships=0;
 for(const row of clean){
  if(keys.some(k=>!Number.isFinite(row[k])||Math.abs(row[k])>100000))throw Error('landmark nonfinite bounds');
  for(const k of ['X','Y','Z'])if(row['max'+k]<=row['min'+k]||row['max'+k]-row['min'+k]>1000)throw Error('landmark extent');
  for(let x=Math.floor(row.minX/64);x<=Math.floor(row.maxX/64);x++)for(let z=Math.floor(row.minZ/64);z<=Math.floor(row.maxZ/64);z++){
   const key=x+','+z,n=(cells.get(key)??0)+1;cells.set(key,n);memberships++;
   if(n>8000||memberships>200000)throw Error('landmark collision cell budget');
  }
 }
 const binary=Buffer.from(JSON.stringify({schema:'nyc-landmark-collision.v1',rows:clean})+'\n');
 if(binary.length>8*1024*1024)throw Error('landmark collision pack budget');
 return {binary,index:{file:'landmark-collision-'+scope+'.json',sha256:digest(binary),bytes:binary.length,rows:clean.length,cells:cells.size,memberships}};
}
export function verifyLandmarkCollision(data,index,scope){
 const json=JSON.parse(data);
 if(json.schema!=='nyc-landmark-collision.v1')throw Error('landmark collision schema');
 const rebuilt=buildLandmarkCollision(json.rows,scope);
 if(!data.equals(rebuilt.binary)||index.file!==rebuilt.index.file||index.sha256!==digest(data)||index.bytes!==data.length||index.rows!==rebuilt.index.rows||index.cells!==rebuilt.index.cells||index.memberships!==rebuilt.index.memberships)throw Error('landmark collision provenance');
 return rebuilt.index;
}
