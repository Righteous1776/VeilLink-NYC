// Convert source alpha-tested iron fence strips to opaque planar geometry.
// The same triangles are used for the native color and depth-only shadow pass.
export function bakeIronFence(THREE,g){
 const p=g.attributes.position,n=g.attributes.normal,uv=g.attributes.uv;
 if(!p||!n||!uv)throw Error('source fence attributes');
 const pos=[],nor=[],tex=[];
 const count=g.index?g.index.count:p.count;
 if(count%3)throw Error('source fence triangle count');
 const clip=(poly,axis,bound,positive)=>{
  const out=[];if(!poly.length)return out;
  for(let i=0;i<poly.length;i++){
   const a=poly[i],b=poly[(i+1)%poly.length],da=(a[axis]-bound)*(positive?1:-1),db=(b[axis]-bound)*(positive?1:-1);
   if(da>=0)out.push(a);
   if((da>=0)!==(db>=0)){
    const t=da/(da-db);out.push(a.map((x,j)=>x+(b[j]-x)*t));
   }
  }
  return out;
 };
 const rect=(tri,lo,hi,v0,v1)=>{
  if(hi-lo<1e-8||v1-v0<1e-8)return;
  const a=clip(clip(clip(clip(tri,6,lo,true),6,hi,false),7,v0,true),7,v1,false);
  for(let j=1;j+1<a.length;j++){
   const x=a[0],y=a[j],z=a[j+1];
   const det=(y[6]-x[6])*(z[7]-x[7])-(z[6]-x[6])*(y[7]-x[7]);
   if(Math.abs(det)<1e-10)continue;
   for(const q of [x,y,z]){pos.push(...q.slice(0,3));nor.push(...q.slice(3,6));tex.push(...q.slice(6));}
   if(pos.length>9_000_000)throw Error('native fence mesh budget exceeded');
  }
 };
 for(let i=0;i<count;i+=3){
  const tri=[0,1,2].map(k=>{
   const j=g.index?g.index.getX(i+k):i+k;
   return [p.getX(j),p.getY(j),p.getZ(j),n.getX(j),n.getY(j),n.getZ(j),uv.getX(j),uv.getY(j)];
  });
  if(!tri.flat().every(Number.isFinite))throw Error('nonfinite source fence');
  const lo=Math.min(...tri.map(v=>v[6])),hi=Math.max(...tri.map(v=>v[6]));
  if(hi-lo>10000)throw Error('source fence UV span');
  // Exact source periods and half widths at full resolution. Merge post
  // and picket intervals so coincident surfaces do not overlap.
  const intervals=(period,phase,hw)=>{
   const a=[];
   for(let k=Math.floor(lo/period-phase)-1;k<=Math.ceil(hi/period-phase)+1;k++){
    const mid=(k+phase)*period,l=Math.max(lo,mid-hw),r=Math.min(hi,mid+hw);
    if(r>l)a.push([l,r]);
   }return a;
  };
  const posts=intervals(2.6,0,.017*2.6);
  const bars=[...posts,...intervals(.13,.5,.1*.13)].sort((a,b)=>a[0]-b[0]);
  const merged=[];for(const v of bars){const last=merged.at(-1);if(last&&v[0]<=last[1])last[1]=Math.max(last[1],v[1]);else merged.push(v.slice());}
  for(const [a,b] of [[.098,.142],[.872,.928]])rect(tri,lo,hi,a,b);
  for(const [l,r] of merged)for(const [a,b] of [[0,.098],[.142,.872],[.928,.985]])rect(tri,l,r,a,b);
  for(const [l,r] of posts)rect(tri,l,r,.985,1);
 }
 const out=new THREE.BufferGeometry();
 out.setAttribute('position',new THREE.Float32BufferAttribute(pos,3));
 out.setAttribute('normal',new THREE.Float32BufferAttribute(nor,3));
 out.setAttribute('uv',new THREE.Float32BufferAttribute(tex,2));
 return out;
}
