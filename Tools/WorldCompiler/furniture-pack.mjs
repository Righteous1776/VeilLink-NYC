import {createHash} from 'node:crypto';
const sha=b=>createHash('sha256').update(b).digest('hex');
export function buildFurniture(templates){
 const meshes=[],instances=[],types=[],groups=[];
 let meshOffset=0,poseOffset=0,instanceCount=0,expandedTriangles=0;
 if(!Array.isArray(templates)||!templates.length||templates.length>512)throw Error('furniture templates');
 for(const [type,t] of templates.entries()){
  const {vertices:v,placements:p,bounds:b}=t;
  if(!v.length||v.length%12||!p.length||p.length%20||b.length!==4||b[3]<0||!b.every(Number.isFinite))throw Error('furniture template shape');
  const architecture=t.name.startsWith('Architecture-');
  if(architecture&&v.some((x,i)=>i%4===3&&(!Number.isInteger(x)||x<0||x>0xffffff)))throw Error('architecture UV encoding');
  const mesh=Buffer.alloc(v.length*4);
  for(let i=0;i<v.length;i++){
   // XYZ are coordinates. Architectural W is an exact unsigned 24-bit
   // numeric payload, not a coordinate. Keep the original limit for XYZ
   // and non-architectural records.
   const payload=architecture&&i%4===3;
   if(!Number.isFinite(v[i])||(payload?(!Number.isInteger(v[i])||v[i]<0||v[i]>0xffffff):Math.abs(v[i])>1e6))throw Error('furniture vertex');
   mesh.writeFloatLE(v[i],i*4);
  }
  const n=v.length/4;
  types.push({name:t.name,offset:meshOffset,vertices:n});
  meshes.push(mesh);meshOffset+=mesh.length;
  const cells=new Map();
  for(let i=0;i<p.length;i+=20){
   const m=p.slice(i,i+20);
   if(!m.every(Number.isFinite)||m.some(x=>Math.abs(x)>16777215)||!Number.isInteger(m[16])||m[16]<0||m[16]>0xffffff||m[3]!==0||m[7]!==0||m[11]!==0||m[15]!==1)throw Error('furniture matrix');
   if(architecture&&(!Number.isInteger(m[17])||m[17]<21||m[17]>35))throw Error('architecture material encoding');
   if(architecture){
    if(t.name==='Architecture-EscapeProxy'){
     const floors=(m[19]-1)/m[18]+1,n=Math.round(floors);
     if(m[17]!==35||m[18]<=0||m[18]>10||!Number.isFinite(floors)||Math.abs(floors-n)>1e-6||n<2||n>7||Math.abs(m[5]-(m[19]-1+m[18]/3.5*3.2))>1e-6)throw Error('escape proxy dimensions');
    }else if(m[17]===35||m[18]!==0||m[19]!==0)throw Error('architecture reserved lanes');
   }
   const x=m[0]*b[0]+m[4]*b[1]+m[8]*b[2]+m[12],z=m[2]*b[0]+m[6]*b[1]+m[10]*b[2]+m[14];
   const radius=b[3]*Math.hypot(...m.slice(0,3),...m.slice(4,7),...m.slice(8,11));
   const cx=Math.floor(x/128),cz=Math.floor(z/128),key=cx+','+cz;
   let cell=cells.get(key);if(!cell){cell={x:cx,z:cz,records:[],minX:Infinity,minZ:Infinity,maxX:-Infinity,maxZ:-Infinity};cells.set(key,cell);}
   cell.minX=Math.min(cell.minX,x-radius);cell.maxX=Math.max(cell.maxX,x+radius);
   cell.minZ=Math.min(cell.minZ,z-radius);cell.maxZ=Math.max(cell.maxZ,z+radius);
   const record=Buffer.alloc(80);m.forEach((x,j)=>record.writeFloatLE(x,j*4));cell.records.push(record);
  }
  for(const cell of [...cells.values()].sort((a,b)=>a.x-b.x||a.z-b.z)){
   const buffer=Buffer.concat(cell.records);
   groups.push({type,offset:poseOffset,count:cell.records.length,x:cell.x,z:cell.z,minX:cell.minX,minZ:cell.minZ,maxX:cell.maxX,maxZ:cell.maxZ});
   instances.push(buffer);poseOffset+=buffer.length;instanceCount+=cell.records.length;
   expandedTriangles+=cell.records.length*n/3;
  }
 }
 const mesh=Buffer.concat(meshes),poses=Buffer.concat(instances);
 if(mesh.length>64*1024*1024||poses.length>128*1024*1024)throw Error('furniture binary budget');
 return {mesh,poses,index:{schema:'nyc-native-furniture.v1',types,groups,instanceCount,expandedTriangles,meshBytes:mesh.length,poseBytes:poses.length,meshSHA256:sha(mesh),poseSHA256:sha(poses)}};
}
