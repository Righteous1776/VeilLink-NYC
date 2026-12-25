// Native candidate only: preserve authored tower/anchorage world coordinates,
// deck elevation, road width and detail. Extend deficient land approaches
// instead of forcing an impossible drop at an arbitrary model endpoint.
// These are candidate engineering constraints, not surveyed highway data.
import {EAST_RIVER_BRIDGES,OUTER_BRIDGES,MANHATTAN_COASTLINE,BROOKLYN_POLYGONS,STATEN_ISLAND_POLYGON} from '../../Engine/Scene/js/city-config.js';
export const repairIDs=Object.freeze(['brooklyn','verrazzano']);
export const maxApproachGrade=.20;
const MAX_EXTENSION=600,MAX_STEP=5,MAX_SAMPLES=1000,THICKNESS=2.2;
const easePeak=1.225; // derivative max of .55*x+.45*smoothstep(x)
const close=(a,b,epsilon=1e-7)=>Math.abs(a-b)<=epsilon;
const smooth=x=>x*x*(3-2*x);
const ease=x=>.55*x+.45*smooth(x);
function ensure(ok,message){if(!ok)throw Error('bridge repair '+message);}
function pointInPolygon(polygon,x,z){
  let inside=false;
  for(let i=0,j=polygon.length-1;i<polygon.length;j=i++){
    const a=polygon[i],b=polygon[j];
    if((a.z>z)!==(b.z>z)&&x<(b.x-a.x)*(z-a.z)/(b.z-a.z)+a.x)inside=!inside;
  }
  return inside;
}
const landDomains={
  brooklyn:{start:[MANHATTAN_COASTLINE],end:BROOKLYN_POLYGONS},
  verrazzano:{start:[STATEN_ISLAND_POLYGON],end:BROOKLYN_POLYGONS}
};
export function bridgeFrameMeters(spec){
  ensure(spec&&repairIDs.includes(spec.id)&&Number.isFinite(spec.deckY)&&spec.deckY>0&&
    Number.isFinite(spec.width)&&spec.width>=10&&spec.width<=80,'unknown authored bridge');
  const dx=spec.b.x-spec.a.x,dz=spec.b.z-spec.a.z,L=Math.hypot(dx,dz);
  ensure(Number.isFinite(L)&&L>100&&L<10000&&Array.isArray(spec.towers)&&spec.towers.length===2&&
    spec.towers.every(t=>Number.isFinite(t)&&t>0&&t<1)&&spec.towers[0]<spec.towers[1],'frame geometry');
  const side=Array.isArray(spec.sideSpan)?spec.sideSpan:[spec.sideSpan,spec.sideSpan];
  ensure(side.length===2&&side.every(n=>Number.isFinite(n)&&n>0&&n<L),'span geometry');
  const ux=dx/L,uz=dz/L,at=(s,offset=0)=>({x:spec.a.x+ux*s-uz*offset,z:spec.a.z+uz*s+ux*offset});
  const anchors=[spec.towers[0]*L-side[0],spec.towers[1]*L+side[1]];
  ensure(anchors[0]<anchors[1]&&anchors[0]>-MAX_EXTENSION&&anchors[1]<L+MAX_EXTENSION,'anchor range');
  return {L,ux,uz,anchors,at,towerMeters:spec.towers.map(t=>t*L)};
}
function checkLandRibbon(at,from,to,width,polygons,side){
  const length=Math.abs(to-from),count=Math.max(1,Math.ceil(length/MAX_STEP));
  ensure(count<=MAX_SAMPLES&&Array.isArray(polygons)&&polygons.length,'land ribbon input');
  let samples=0,outside=0,firstOutside=null;
  for(let i=0;i<=count;i++){
    const s=from+(to-from)*i/count;
    for(const offset of [-width/2,0,width/2]){
      const p=at(s,offset);samples++;
      if(!polygons.some(poly=>pointInPolygon(poly,p.x,p.z))){
        outside++;firstOutside??={s,offset,...p};
      }
    }
  }
  return {side,samples,outside,firstOutside,coverage:outside===0?'source-land-ribbon':'held-outside-source-land'};
}
export function makeApproachPlan(spec,domains=landDomains[spec?.id]){
  const f=bridgeFrameMeters(spec),[a,b]=f.anchors,yR=spec.deckY*.84;
  // Exact mathematical derivative bound, with 5 m station padding to
  // leave room for float32 world transforms and source segmentation.
  const required=yR*easePeak/maxApproachGrade+5;
  const start=Math.min(0,a-required),end=Math.max(f.L,b+required);
  ensure(-start<=MAX_EXTENSION&&end-f.L<=MAX_EXTENSION,'approach extension budget');
  const candidate={...spec,a:f.at(start),b:f.at(end),
    towers:f.towerMeters.map(m=>(m-start)/(end-start))};
  const after=bridgeFrameMeters(candidate);
  const anchorDrift=Math.max(...after.anchors.map((s,i)=>Math.hypot(after.at(s).x-f.at(f.anchors[i]).x,after.at(s).z-f.at(f.anchors[i]).z)));
  const towerDrift=Math.max(...after.towerMeters.map((s,i)=>Math.hypot(after.at(s).x-f.at(f.towerMeters[i]).x,after.at(s).z-f.at(f.towerMeters[i]).z)));
  ensure(anchorDrift<1e-7&&towerDrift<1e-7,'moved fixed structure');
  const land=[
    checkLandRibbon(f.at,start,0,spec.width,domains?.start,'start'),
    checkLandRibbon(f.at,f.L,end,spec.width,domains?.end,'end')
  ];
  const peak=Math.max(yR*easePeak/(a-start),yR*easePeak/(end-b),Math.PI*(spec.deckY-yR)/(b-a));
  ensure(peak<=maxApproachGrade+1e-9,'profile grade budget');
  return {id:spec.id,originalLength:f.L,candidateLength:after.L,
    extensionStart:-start,extensionEnd:end-f.L,oldApproach:[a,f.L-b],newApproach:[a-start,end-b],
    requiredApproach:required,peakGrade:peak,anchorDrift,towerDrift,land,candidate,
    worldAuthorization:'held-pending-surveyed-road-and-building-clearance'};
}
export function planAllRepairs(){
  const specs=[...EAST_RIVER_BRIDGES,...OUTER_BRIDGES];
  const plans=repairIDs.map(id=>makeApproachPlan(specs.find(s=>s.id===id)));
  ensure(plans.every(p=>p.land.every(l=>l.outside===0)),'extension leaves authored land; no geometry generation');
  return plans;
}
// Exact original center profile, expressed in metres so changing the
// model endpoint never moves the suspension span/towers or alters its height.
export function evaluateRepairProfile(spec,s){
  const f=bridgeFrameMeters(spec),[a,b]=f.anchors,yR=spec.deckY*.84;
  ensure(a>0&&b<f.L&&Number.isFinite(s)&&s>=-1e-7&&s<=f.L+1e-7,'profile interval');
  const d=Math.max(0,Math.min(s,f.L));
  if(d<a)return yR*ease(d/a);
  if(d>b)return yR*ease((f.L-d)/(f.L-b));
  return yR+(spec.deckY-yR)*Math.sin(Math.PI*(d-a)/(b-a));
}
export function sampleProfile(plan){
  const f=bridgeFrameMeters(plan.candidate),n=Math.max(12,Math.ceil(f.L/MAX_STEP)),points=[];
  for(let i=0;i<=n;i++){
    const s=f.L*i/n,center=f.at(s);
    points.push({s,...center,y:evaluateRepairProfile(plan.candidate,s)});
  }
  let maxGrade=0;
  for(let i=1;i<points.length;i++)maxGrade=Math.max(maxGrade,Math.abs(points[i].y-points[i-1].y)/(points[i].s-points[i-1].s));
  ensure(maxGrade<=maxApproachGrade+1e-7&&close(points[0].y,0)&&close(points.at(-1).y,0),'sampled approach profile');
  return {points,maxGrade,segments:n,thickness:THICKNESS};
}
// Input is the already R94-tagged source, not the original imported bytes.
// Replace only two build function entries and their tagged upper-roadway
// matrices. Lower decks, cables, towers, materials, lights and supports
// continue through the original constructors. The vertical basis means each
// slab has exactly the same station edge as the adjacent slab; unlike a
// normal-offset rotated box it cannot create a geometric wedge between spans.
export function injectBridgeApproachRepair(source,plans=planAllRepairs()){
  const candidates=Object.fromEntries(plans.map(p=>[p.id,p.candidate]));
  ensure(repairIDs.every(id=>candidates[id])&&plans.length===repairIDs.length&&
    plans.every(p=>p.land.every(l=>l.outside===0)),'candidate land proof');
  const replace=(from,to)=>{
    ensure(source.split(from).length===2,'source anchor '+from);
    source=source.replace(from,to);
  };
  const brooklyn='function buildBrooklynBridge(group, parts, spec, mats) {';
  const outer='function buildOuterBridge(group, parts, spec, mats) {';
  replace(brooklyn,brooklyn+'\n  spec = '+JSON.stringify(candidates.brooklyn)+';');
  replace(outer,outer+'\n  if(spec.id==="verrazzano")spec = '+JSON.stringify(candidates.verrazzano)+';');
  const anchor='      mid.addVectors(p0, p1).multiplyScalar(0.5);';
  replace(anchor,[
    '      if(nativeContact && (nativeContact.id==="brooklyn" || nativeContact.id==="verrazzano")){',
    '        const delta=p1.clone().sub(p0);',
    '        const horizontal=Math.hypot(delta.x,delta.z);',
    '        if(horizontal<=0||Math.abs(delta.y)/horizontal>.200001)throw Error("bridge repair grade");',
    '        const across=new THREE.Vector3(-delta.z/horizontal*b,0,delta.x/horizontal*b);',
    '        m.makeBasis(delta,new THREE.Vector3(0,a,0),across);',
    '      }',anchor].join('\n'));
  return source;
}

// Shared canonical cross sections, derived from the exact corrected source
// profile. Matrix4 instance storage is float32; independently rounded
// instance translations can leave millimetre holes even with a shared
// mathematical station. Snap ONLY tagged candidate slab vertices back to
// their own canonical station before the native visual compiler emits them.
// This is a render-side correction, not an invisible physical gap filler.
export function stationTables(plans=planAllRepairs()){
  return Object.fromEntries(plans.map(plan=>{
    const f=bridgeFrameMeters(plan.candidate),q=sampleProfile(plan);
    return [plan.id,{width:plan.candidate.width,segments:q.segments,
      across:[-f.uz,f.ux],points:q.points.map(p=>[p.x,p.y,p.z])}];
  }));
}
export function canonicalizeBridgeVertex(tag,positions,index,p,tables){
  const table=tag&&tables[tag.id];
  if(!table)return false;
  const x=positions.getX(index),y=positions.getY(index),z=positions.getZ(index);
  if(Math.abs(x)!==.5||Math.abs(y)!==.5||Math.abs(z)!==.5||
     tag.segments!==table.segments||tag.width!==table.width||
     !Number.isInteger(tag.segment)||tag.segment<0||tag.segment>=table.segments)
    throw Error('bridge repair canonical vertex identity');
  const station=table.points[tag.segment+(x>0?1:0)];
  const px=station[0]+table.across[0]*table.width*z;
  const py=station[1]+(y>0?0:-2.2);
  const pz=station[2]+table.across[1]*table.width*z;
  // A mismatch beyond the measured instance roundoff is a source drift,
  // not permission to substitute a different geometry.
  if(Math.hypot(p.x-px,p.y-py,p.z-pz)>.004)
    throw Error('bridge repair instance-to-station mismatch');
  p.set(px,py,pz);return true;
}
