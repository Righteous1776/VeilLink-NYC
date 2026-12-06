import {build} from 'esbuild';
import {mkdir,readFile,writeFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {resolve} from 'node:path';
const root=resolve('Engine/Scene/js'),out=resolve('Build/V8Capture');
await mkdir(out,{recursive:true});
const trafficSource=await readFile(resolve(root,'traffic.js'),'utf8');
const signStart=trafficSource.indexOf('function createBusDestinationTexture() {');
const signEnd=trafficSource.indexOf('\nconst clamp =',signStart);
if(signStart<0||signEnd<=signStart)throw Error('original bus destination function changed');
const originalBusSign=trafficSource.slice(signStart,signEnd).trim();
await build({stdin:{resolveDir:root,sourcefile:'native-actors-entry.js',contents:`
import * as THREE from 'three/webgpu';
import {ThirdPersonControllerManager} from './controllers.js';
import {buildPersonGeometry,PersonRig} from './pedestrians.js';
import {BODY_SPECS,BUS_SPEC,buildCarGeometry,buildLoftedBusBodyGeometry,buildBusWheelGeo,buildBusSignGeometry,buildHelicopterBodyGeometry,buildHelicopterMainRotorGeometry,buildHelicopterTailRotorGeometry} from './actor-models.js';
import {buildCityGrid} from './city-grid.js';
import {buildLandmarks} from './landmarks.js';
import {buildRoadNetwork} from './road-network.js';
import {createPedestrianRoutes} from './pedestrian-routes.js';
import {blockAt} from './city-config.js';
globalThis.nycCaptureActors=()=>{
  ${originalBusSign}
  const sign=createBusDestinationTexture(),canvas=sign.image;
  if(canvas.width!==256||canvas.height!==64)throw Error('original bus sign dimensions');
  const busSign=Array.from(canvas.getContext('2d').getImageData(0,0,256,64).data);
  sign.dispose();
  function capture(spec){
  const g=buildCarGeometry(spec,true);
  const p=g.attributes.position,n=g.attributes.normal,part=g.attributes.partId,uv=g.attributes.uv;
  if(!p||!n||!part||!uv)throw Error('missing original sedan attributes');
  const mesh=[];
  for(let i=0;i<(g.index?g.index.count:p.count);i++){
    const j=g.index?g.index.getX(i):i;
    mesh.push(p.getX(j),p.getY(j),p.getZ(j),n.getX(j),n.getY(j),n.getZ(j),uv.getX(j),uv.getY(j),part.getX(j));
  }
  return mesh;
  }
  const mesh=capture(BODY_SPECS.sedan),taxi=capture(BODY_SPECS.taxi),suv=capture(BODY_SPECS.suv);
  // Preserve original loft, mirrors, pods, wheel geometry and sign panels.
  // Remap bus-local part IDs into the native actor vertex ABI.
  const bus=[];
  function busPart(g,partMap){
    const p=g.attributes.position,n=g.attributes.normal,part=g.attributes.partId,uv=g.attributes.uv;
    if(!p||!n||!uv)throw Error('original bus attributes missing');
    for(let i=0;i<(g.index?g.index.count:p.count);i++){
      const j=g.index?g.index.getX(i):i;
      bus.push(p.getX(j),p.getY(j),p.getZ(j),n.getX(j),n.getY(j),n.getZ(j),uv.getX(j),uv.getY(j),partMap(part?part.getX(j):0));
    }
  }
  busPart(buildLoftedBusBodyGeometry(),p=>[0,4,5][p]);
  for(const side of [-1,1])for(const z of [-BUS_SPEC.wheelZ,BUS_SPEC.wheelZ]){
    busPart(buildBusWheelGeo(side).translate(side*BUS_SPEC.wheelX,BUS_SPEC.wheelRadius,z),p=>p===2?7:8);
  }
  busPart(buildBusSignGeometry(),()=>6);
  // New native door geometry based on the original source door spans.
  // Closed leaves overlay the original material; recessed backing is not a full interior.
  for(const [a,b] of [BUS_SPEC.frontDoor,BUS_SPEC.rearDoor]){
    const center=(a+b)/2;
    for(const side of [-1,1]){
      busPart(new THREE.BoxGeometry(.035,1.94,(b-a)*.46).translate(-1.305,1.43,center+side*(b-a)*.24),()=>1);
    }
    // Open aperture leads to actual cabin, not the former dark backing.
  }
  // Authored native low-floor interior, separate from original exterior.
  // Part 2: floor/step, part 3: seats, part 4: grab rails, part 5: ceiling.
  const interiorStart=bus.length;
  const box=(w,h,d,x,y,z,part)=>busPart(new THREE.BoxGeometry(w,h,d).translate(x,y,z),()=>part);
  box(2.26,.12,10.6,0,.56,0,2);
  box(2.10,.06,10.4,0,2.85,0,5);
  box(2.05,.74,.10,0,1.0,-5.2,2);
  box(1.06,.68,.55,.58,.96,4.84,2); // dashboard
  for(const side of [-1,1]){
    for(const z of [-4.55,-3.75,-2.95,-2.15,-1.35,-.55,.25,1.05,1.85,2.65,3.45]){
      if(side<0&&(Math.abs(z+1.01)<.88||z>3.3))continue;
      box(.56,.12,.60,side*.84,1.02,z,3);
      box(.56,.63,.10,side*.84,1.35,z-.25,3);
      box(.07,.40,.07,side*.84,.80,z,4);
    }
    box(.045,.045,9.4,side*.59,2.61,-.15,4);
    for(const z of [-4.1,-2.45,.35,2.8]){
      box(.045,2.00,.045,side*.57,1.62,z,4);
    }
  }
  for(const z of [4.86,-1.01])box(.25,.12,.92,-1.19,.42,z,2);
  // V13 09B: authored close-range cabin fittings, appended to the existing
  // interior suffix so distant buses and their exterior/collision are unchanged.
  const detailStart=bus.length;
  for(const side of [-1,1]){
    for(const z of [-4.1,-2.45,.35,2.8]){
      // Overhead handgrips, with an open center and separate mounting point.
      box(.035,.20,.035,side*.59,2.48,z-.09,4);
      box(.035,.20,.035,side*.59,2.48,z+.09,4);
      box(.035,.035,.215,side*.59,2.39,z,4);
    }
    // Low wall panels stay clear of the left-side door openings.
    for(const z of [-4.45,-3.1,.6,2.25]){
      box(.045,.18,.62,side*1.10,.83,z,2);
    }
  }
  for(const z of [-4.2,-2.1,0,2.1,4.2]){
    box(.31,.035,1.05,0,2.80,z,5);
  }
  // Two driver console panels and three modest switch faces.
  box(.31,.06,.28,.58,1.33,4.75,3);
  box(.18,.035,.11,.58,1.37,4.75,4);
  for(const x of [.47,.58,.69])box(.035,.025,.035,x,1.37,4.61,3);
  const busDetailVertices=(bus.length-detailStart)/9;
  if(busDetailVertices!==42*36)throw Error('V13 bus detail span mismatch');
  const busInteriorVertices=(bus.length-interiorStart)/9;
  const scene=new THREE.Scene(),grid=buildCityGrid(scene),landmarks=buildLandmarks(scene);
  // Original road graph using original curb, grid footprint and landmark
  // inputs. Later street-detail obstacles/signals are not yet migrated.
  const graph=buildRoadNetwork(grid.sidewalks,[...grid.footprints,...landmarks.colliders]);
  const ids=new Map();let next=0;
  for(const e of graph.edges)ids.set(e,e.lanes.map(()=>next++));
  const lanes=[],curves=[];
  for(const e of graph.edges)e.lanes.forEach((offset,i)=>{
    const x=e.sx+e.rx*offset,z=e.sz+e.rz*offset;
    const links=e.moves.flatMap(m=>m.out[i]>=0&&ids.has(m.to)?[ids.get(m.to)[m.out[i]]]:[]);
    const from=ids.get(e)[i];
    lanes.push({id:from,x,z,dx:e.dx,dz:e.dz,length:e.len,links});
    for(const m of e.moves)if(m.out[i]>=0&&ids.has(m.to)){
      const to=ids.get(m.to)[m.out[i]],c=graph.connector(e,i,m.to,m.out[i]);
      curves.push({from,to,x0:c.x0,z0:c.z0,x1:c.x1,z1:c.z1,x2:c.x2,z2:c.z2,x3:c.x3,z3:c.z3});
    }
  });
  // Same curb and obstacle queries as the original walking graph. Capture
  // validated sidewalks, corner links and original signalized crossing tracks.
  // Original traffic.js initializes these fields before constructing routes.
  for(const n of graph.nodes)n.road=new Array(n.sideCount).fill(null);
  for(const e of graph.edges){e.to.road[e.inSide]=e;e.from.road[e.outSide]=e;}
  const routes=createPedestrianRoutes(graph,blockAt);
  // Derive fictional service locations from the original curb paths.
  // One curb-side lane per sampled road edge, no crossing or off-road stops.
  const transitStops=[];
  for(let ei=0;ei<graph.edges.length;ei++){
    const e=graph.edges[ei];
    if(e.len<70||ei%3!==0)continue;
    let best=null;
    for(const lane of ids.get(e)){
      const l=lanes[lane];
      for(const fraction of [.55,.35,.75]){
        const s=l.length*fraction;
        if(s<12||s>l.length-12)continue;
        // Native actor rotation aligns local +Z forward and -X curbward.
        const x=l.x+l.dx*(s+4.86)-1.45*l.dz,z=l.z+l.dz*(s+4.86)+1.45*l.dx;
        for(const t of routes.along(e)){
          const q=Math.max(0,Math.min(t.len,(x-t.ax)*t.ux+(z-t.az)*t.uz));
          const d=Math.hypot(x-t.ax-q*t.ux,z-t.az-q*t.uz);
          if(d<=2.5&&(!best||d<best.d))best={lane,s,d};
        }
      }
    }
    if(best)transitStops.push({lane:best.lane,s:best.s});
  }
  transitStops.sort((a,b)=>a.lane-b.lane);
  if(!transitStops.length)throw Error('no curb-matched transit stops');
  const tracks=[],idsByTrack=new Map(),segments=[];
  for(const e of graph.edges)for(const t of routes.along(e)){
    if(idsByTrack.has(t))continue;
    idsByTrack.set(t,segments.length);tracks.push(t);
    segments.push([t.ax,t.az,t.ax+t.ux*t.len,t.az+t.uz*t.len,1],
                  [t.ax+t.ux*t.len,t.az+t.uz*t.len,t.ax,t.az,1]);
  }
  const originalCount=segments.length;
  for(const n of graph.nodes)for(const t of routes.across(n)){
    if(idsByTrack.has(t)||t.len>64)continue;
    idsByTrack.set(t,segments.length);tracks.push(t);
    segments.push([t.ax,t.az,t.ax+t.ux*t.len,t.az+t.uz*t.len,2],
                  [t.ax+t.ux*t.len,t.az+t.uz*t.len,t.ax,t.az,2]);
  }
  for(const t of tracks)for(const dir of [1,-1]){
    const id=idsByTrack.get(t)+(dir<0?1:0),links=[];
    for(const path of routes.nativeLinks(t,dir)){
      const last=path[path.length-1];
      if(!idsByTrack.has(last.track))continue;
      let next=idsByTrack.get(last.track)+(last.dir<0?1:0);
      for(let k=path.length-2;k>=0;k--){
        const p=path[k],q=p.track;
        const a=p.dir>0?0:1,b=1-a;
        const idx=segments.length;
        segments.push([q.ax+q.ux*q.len*a,q.az+q.uz*q.len*a,q.ax+q.ux*q.len*b,q.az+q.uz*q.len*b,0,next]);
        next=idx;
      }
      links.push(next);
    }
    segments[id].push(...new Set(links.length?links:[id^1]));
  }
  if(originalCount===0||segments.length>500000)throw Error('pedestrian route count');
  const g=buildPersonGeometry(1),pos=g.attributes.position,n=g.attributes.normal,skin=g.attributes.skin,hair=g.attributes.hairDelta,extra=g.attributes.extra;
  if(!hair||!extra||hair.count!==pos.count||extra.count!==pos.count)throw Error('V13 source morph attributes');
  // Two formerly unused float lanes store exact unsigned 24-bit integers.
  // Signed quantization: 8-bit hair deltas at 6 mm, 12-bit girth at 1/4096 m.
  // No vertex stride, bone layout or asset filename change.
  const quant=(v,scale,bits)=>{
    const q=Math.round(v*scale),max=2**(bits-1);
    if(!Number.isFinite(v)||q< -max||q>=max)throw Error('V13 person morph out of bounds');
    return q<0?q+2*max:q;
  };
  const person=[];
  for(let i=0;i<(g.index?g.index.count:pos.count);i++){
    const j=g.index?g.index.getX(i):i,amount=skin.getW(j)>=7?0:.4;
    const hd=quant(hair.getX(j),1/.006,8)+256*quant(hair.getY(j),1/.006,8)+65536*quant(hair.getZ(j),1/.006,8);
    const gd=quant(extra.getX(j),4096,12)+4096*quant(extra.getY(j),4096,12);
    person.push(pos.getX(j)+hair.getX(j)*amount,pos.getY(j)+hair.getY(j)*amount,pos.getZ(j)+hair.getZ(j)*amount,skin.getW(j),
      n.getX(j),n.getY(j),n.getZ(j),hd,skin.getX(j),skin.getY(j),skin.getZ(j),gd);
  }
  const flat=()=>0,rig=new PersonRig({seed:0.42,scale:1,female:false,girth:1,hair:.2});
  rig.reset(0,0,0,flat);
  const idle=Array.from(rig.pose.slice(0,120));
  function clip(speed){
    const rig=new PersonRig({seed:.42,scale:1,female:false,girth:1,hair:.2});
    rig.reset(0,0,0,flat);
    let z=0,prev=rig.phase,started=false,frames=[];
    for(let i=0;i<900;i++){
      z+=speed/60;rig.update(1/60,0,z,0,flat);
      const wrapped=rig.phase<prev;prev=rig.phase;
      if(i>240&&wrapped){if(started)break;started=true;}
      if(started){
        const frame=Array.from(rig.pose.slice(0,120));
        for(let b=0;b<15;b++)frame[b*8+6]-=z;
        frames.push(...frame);
      }
    }
    if(frames.length<120*10||frames.length>120*180)throw Error('invalid person gait capture');
    return {speed,frames};
  }
  // Call the original factory without instantiating browser input/controller state.
  const bike=ThirdPersonControllerManager.prototype.createCyclistEntity.call({scene:new THREE.Scene()});
  function flatten(root,groups){
    root.updateMatrixWorld(true);
    const out=[],normalMatrix=new THREE.Matrix3(),v=new THREE.Vector3(),n=new THREE.Vector3();
    root.traverse(obj=>{
      if(!obj.isMesh||obj.geometry.type==='PlaneGeometry')return;
      const g=obj.geometry,p=g.attributes.position,norm=g.attributes.normal;
      if(!p||!norm)return;
      let group=0;
      for(let a=obj;a&&a!==root;a=a.parent){if(groups.has(a)){group=groups.get(a);break;}}
      const rgb=obj.material===bike.leanPivot.children[3]?.material?0x0078e8:(obj.material.color?.getHex()??0x0078e8);
      normalMatrix.getNormalMatrix(obj.matrixWorld);
      for(let i=0;i<(g.index?g.index.count:p.count);i++){
        const j=g.index?g.index.getX(i):i;
        v.fromBufferAttribute(p,j).applyMatrix4(obj.matrixWorld);n.fromBufferAttribute(norm,j).applyMatrix3(normalMatrix).normalize();
        out.push(v.x,v.y,v.z,rgb,n.x,n.y,n.z,group,0,0,0,0);
      }
    });
    return out;
  }
  const bikeGroups=new Map([[bike.frontWheel,1],[bike.rearWheel,2],[bike.crankPivot,3]]);
  const bikeBaseVertices=flatten(bike.mesh,bikeGroups).length/12;
  const bikeMetal=new THREE.MeshStandardMaterial({color:0xe0e8f0});
  const bikeRubber=new THREE.MeshStandardMaterial({color:0x181a1e});
  const bikeTrim=new THREE.MeshStandardMaterial({color:0x3e4852});
  const bikeAdd=(root,g,m,x,y,z,rx=0,rz=0)=>{
    const o=new THREE.Mesh(g,m);o.position.set(x,y,z);o.rotation.set(rx,0,rz);root.add(o);
  };
  // Spokes and hubs belong to the existing animated wheel groups.
  for(const wheel of [bike.frontWheel,bike.rearWheel]){
    bikeAdd(wheel,new THREE.CylinderGeometry(.035,.035,.115,16),bikeMetal,0,0,0,0,Math.PI/2);
    for(let i=0;i<12;i++){
      const a=i*Math.PI*2/12;
      bikeAdd(wheel,new THREE.CylinderGeometry(.004,.004,.285,6),bikeMetal,0,Math.cos(a)*.145,Math.sin(a)*.145,a);
    }
  }
  for(const side of [-1,1]){
    bikeAdd(bike.leanPivot,new THREE.CylinderGeometry(.025,.025,.095,12),bikeRubber,side*.195,.98,.40,0,Math.PI/2);
    bikeAdd(bike.leanPivot,new THREE.BoxGeometry(.028,.025,.10),bikeTrim,side*.18,.975,.45);
    bikeAdd(bike.leanPivot,new THREE.BoxGeometry(.024,.025,.55),bikeTrim,side*.05,.39,-.31,-.15);
  }
  bikeAdd(bike.leanPivot,new THREE.CylinderGeometry(.045,.045,.18,12),bikeTrim,0,.37,-.145,0,Math.PI/2);
  bikeAdd(bike.leanPivot,new THREE.BoxGeometry(.075,.06,.065),bikeRubber,0,.96,.48);
  // V14: actual three-dimensional drivetrain and frame accessories.
  // Ring/cassette follow the existing crank/rear wheel animation groups.
  const ring=new THREE.TorusGeometry(.11,.009,8,32);ring.rotateY(Math.PI/2);
  bikeAdd(bike.crankPivot,ring,bikeMetal,.045,0,0);
  for(let i=0;i<3;i++){
    const cog=new THREE.TorusGeometry(.047+i*.012,.006,6,24);cog.rotateY(Math.PI/2);
    bikeAdd(bike.rearWheel,cog,bikeMetal,.048+i*.009,0,0);
  }
  for(const y of [.425,.345]){
    bikeAdd(bike.leanPivot,new THREE.BoxGeometry(.014,.014,.43),bikeTrim,.065,y,-.36);
  }
  bikeAdd(bike.leanPivot,new THREE.CylinderGeometry(.031,.031,.19,12),bikeMetal,0,.72,-.15,-.22);
  bikeAdd(bike.leanPivot,new THREE.BoxGeometry(.075,.038,.10),bikeTrim,0,1.005,.46);
  const bikeMesh=flatten(bike.mesh,bikeGroups);
  const bikeDetailVertices=bikeMesh.length/12-bikeBaseVertices;
  if(bikeDetailVertices<=0||bikeDetailVertices%3)throw Error('V13 bicycle detail geometry');
  const motor=new THREE.Group(),mat=(color)=>new THREE.MeshStandardMaterial({color});
  const paint=mat(0x355766),metal=mat(0xaab6bd),rubber=mat(0x202126),seat=mat(0x353238);
  const front=new THREE.Group(),rear=new THREE.Group();
  function add(parent,g,m,x,y,z,sx=1,sy=1,sz=1,rx=0,rz=0){
    const o=new THREE.Mesh(g,m);o.position.set(x,y,z);o.scale.set(sx,sy,sz);o.rotation.set(rx,0,rz);parent.add(o);return o;
  }
  for(const [group,z] of [[front,.76],[rear,-.76]]){
    group.position.set(0,.34,z);motor.add(group);
    const tire=new THREE.TorusGeometry(.265,.075,16,40);tire.rotateY(Math.PI/2);
    const rim=new THREE.TorusGeometry(.24,.023,12,40);rim.rotateY(Math.PI/2);
    add(group,tire,rubber,0,0,0,1.5,1,1);add(group,rim,metal,0,0,0);
    for(let i=0;i<5;i++){
      const a=i*Math.PI/5;
      add(group,new THREE.BoxGeometry(.035,.48,.035),metal,0,0,0,1,1,1,a);
    }
  }
  add(motor,new THREE.SphereGeometry(1,32,20),paint,0,.84,.13,.24,.22,.46);
  add(motor,new THREE.CapsuleGeometry(.13,.40,8,16),seat,0,.78,-.42,1.35,1,.62,Math.PI/2);
  add(motor,new THREE.BoxGeometry(.33,.35,.37),metal,0,.48,-.05);
  for(let i=0;i<5;i++)add(motor,new THREE.BoxGeometry(.37,.025,.4),rubber,0,.36+i*.06,-.05);
  for(const side of [-1,1]){
    add(motor,new THREE.CylinderGeometry(.035,.035,.78,14),metal,side*.11,.70,.62,1,1,1,-.28);
    add(motor,new THREE.CylinderGeometry(.04,.04,.76,14),paint,side*.12,.54,-.25,1,1,1,1.1);
    add(motor,new THREE.CylinderGeometry(.065,.065,.68,16),metal,side*.18,.33,-.42,1,1,1,Math.PI/2);
  }
  add(motor,new THREE.CylinderGeometry(.025,.025,.55,12),metal,0,1.02,.53,1,1,1,0,Math.PI/2);
  add(motor,new THREE.SphereGeometry(1,20,12),mat(0xffedc1),0,.96,.78,.13,.11,.065);
  add(motor,new THREE.SphereGeometry(1,16,12),mat(0xe63c32),0,.76,-.86,.12,.05,.04);
  add(motor,new THREE.SphereGeometry(1,20,12),paint,0,.65,-.73,.20,.09,.25);
  const motorGroups=new Map([[front,1],[rear,2]]);
  const motorBaseVertices=flatten(motor,motorGroups).length/12;
  // V13 09D: close-inspection fittings on the existing fictional motorcycle.
  // Append only root/body geometry; preserve wheel groups and rider anchors.
  const mirror=mat(0x91a6b1),trim=mat(0x58666e);
  for(const side of [-1,1]){
    add(motor,new THREE.BoxGeometry(.025,.16,.025),metal,side*.26,1.10,.53,1,1,1,0,-side*.22);
    add(motor,new THREE.BoxGeometry(.12,.065,.028),mirror,side*.28,1.18,.53);
    add(motor,new THREE.BoxGeometry(.11,.036,.055),rubber,side*.24,1.02,.53);
    add(motor,new THREE.BoxGeometry(.13,.035,.055),trim,side*.22,.44,-.22);
    add(motor,new THREE.BoxGeometry(.028,.12,.19),trim,side*.18,.48,-.05);
  }
  add(motor,new THREE.BoxGeometry(.12,.022,.12),metal,0,1.055,.13);
  add(motor,new THREE.BoxGeometry(.16,.065,.08),rubber,0,1.07,.55);
  add(motor,new THREE.BoxGeometry(.135,.015,.065),mirror,0,1.11,.55);
  add(motor,new THREE.BoxGeometry(.23,.035,.16),trim,0,.79,-.87);
  // V14: fixed body fittings, retain the two animated wheel groups.
  for(const side of [-1,1]){
    add(motor,new THREE.BoxGeometry(.026,.15,.23),trim,side*.20,.55,.12);
    add(motor,new THREE.BoxGeometry(.023,.03,.20),metal,side*.19,.48,.12);
    add(motor,new THREE.BoxGeometry(.025,.038,.15),rubber,side*.22,.41,-.34);
    add(motor,new THREE.BoxGeometry(.055,.07,.12),trim,side*.17,.75,-.63);
    add(motor,new THREE.BoxGeometry(.05,.055,.025),mirror,side*.17,.80,.70);
  }
  add(motor,new THREE.BoxGeometry(.105,.018,.075),metal,0,1.072,.15);
  add(motor,new THREE.BoxGeometry(.12,.025,.04),trim,0,.80,-.80);
  const motorMesh=flatten(motor,motorGroups);
  const motorDetailVertices=motorMesh.length/12-motorBaseVertices;
  if(motorDetailVertices!==26*36)throw Error('V13 motorcycle detail span mismatch');
  const rider=new PersonRig({seed:12.8,scale:1,girth:1,hair:.2});
  const bikePose=[],motorPose=[];
  for(let i=0;i<48;i++){
    rider.ride(new THREE.Group(),i*Math.PI*2/48,bike.bikeFrame);
    bikePose.push(...rider.pose.slice(0,120));
  }
  rider.ride(new THREE.Group(),0,{seat:new THREE.Vector3(0,.78,-.35),bars:new THREE.Vector3(0,1.02,.53),gripHalf:.25,bracket:new THREE.Vector3(0,.44,-.25),crankLength:0});
  motorPose.push(...rider.pose.slice(0,120));
  const heli=[];
  for(const [group,g,offset] of [[0,buildHelicopterBodyGeometry(),[0,0,0]],[1,buildHelicopterMainRotorGeometry(),[0,2.66,-.35]],[2,buildHelicopterTailRotorGeometry(),[.18,2.02,-5.62]]]){
    const p=g.attributes.position,n=g.attributes.normal,part=g.attributes.partId;
    if(!p||!n||!part)throw Error('original helicopter attributes');
    for(let i=0;i<(g.index?g.index.count:p.count);i++){
      const j=g.index?g.index.getX(i):i;
      heli.push(p.getX(j)+offset[0],p.getY(j)+offset[1],p.getZ(j)+offset[2],part.getX(j),n.getX(j),n.getY(j),n.getZ(j),group,0,0,0,0);
    }
  }
  const heliBaseVertices=heli.length/12;
  function heliFitting(g,part){
    const p=g.attributes.position,n=g.attributes.normal;
    for(let i=0;i<(g.index?g.index.count:p.count);i++){
      const j=g.index?g.index.getX(i):i;
      heli.push(p.getX(j),p.getY(j),p.getZ(j),part,n.getX(j),n.getY(j),n.getZ(j),0,0,0,0,0);
    }
  }
  // Civilian sightseeing model only: boarding handles, cabin exterior trim,
  // skids and roof fairing surface details, all attached to the static body.
  for(const side of [-1,1]){
    for(const z of [-.65,.55]){
      heliFitting(new THREE.BoxGeometry(.055,.055,.24).translate(side*1.10,1.05,z),3);
    }
    for(const z of [-.7,.55]){
      heliFitting(new THREE.BoxGeometry(.145,.045,.24).translate(side*1.02,.30,z),3);
    }
    for(const z of [-.95,-.73,-.51,-.29]){
      heliFitting(new THREE.BoxGeometry(.055,.12,.06).translate(side*.55,2.18,z),5);
    }
  }
  // V14 civilian exterior fittings: recessed door trim, access steps,
  // skid bracing covers and position-light housings. Static group only.
  for(const side of [-1,1]){
    for(const z of [-.78,.67]){
      heliFitting(new THREE.BoxGeometry(.035,.20,.045).translate(side*1.08,1.04,z),3);
      heliFitting(new THREE.BoxGeometry(.16,.035,.13).translate(side*1.03,.37,z),3);
    }
    heliFitting(new THREE.BoxGeometry(.075,.055,.14).translate(side*1.05,.31,-.22),3);
    heliFitting(new THREE.BoxGeometry(.065,.055,.085).translate(side*1.12,1.22,-.40),3);
  }
  const heliDetailVertices=heli.length/12-heliBaseVertices;
  if(heliDetailVertices!==28*36)throw Error('V13 helicopter detail span');
  return {mesh,taxi,suv,bus,busSign,busInteriorVertices,busDetailVertices,lanes,curves,transitStops,heli,heliBaseVertices,heliDetailVertices,pedestrianRoutes:segments,person:{mesh:person,idle,walk:clip(1.55),run:clip(4.2)},ride:{bikeMesh,motorMesh,bikePose,motorPose,bikeBaseVertices,bikeDetailVertices,motorBaseVertices,motorDetailVertices}};

};
 `},bundle:true,format:'iife',platform:'browser',target:'es2022',plugins:[{name:'native-pedestrian-route-export',setup(build){
  build.onLoad({filter:/pedestrian-routes\.js$/},async args=>{
    const source=await readFile(args.path,'utf8'),needle='return { along, across, next };';
    if(source.split(needle).length!==2)throw Error('original pedestrian route export changed');
    return {contents:source.replace(needle,'return { along, across, next, nativeLinks: links };'),loader:'js'};
  });
}}],outfile:resolve(out,'actors.js')});
const provenance={};
for(const name of ['actor-models.js','traffic.js','pedestrians.js','pedestrian-routes.js','controllers.js','road-network.js','city-grid.js','city-config.js','landmarks.js','nyc-geodata.js']){
  provenance[name]=createHash('sha256').update(await readFile(resolve(root,name))).digest('hex');
}
await writeFile(resolve(out,'actors-provenance.json'),JSON.stringify(provenance));
