import {build} from 'esbuild';
import {mkdir,readFile,writeFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {resolve} from 'node:path';
const root=resolve('Engine/Scene/js'),out=resolve('Build/V8Capture');
await mkdir(out,{recursive:true});
await build({stdin:{resolveDir:root,sourcefile:'native-actors-entry.js',contents:`
import * as THREE from 'three/webgpu';
import {buildPersonGeometry,PersonRig} from './pedestrians.js';
import {BODY_SPECS,buildCarGeometry} from './actor-models.js';
import {buildCityGrid} from './city-grid.js';
import {buildLandmarks} from './landmarks.js';
import {buildRoadNetwork} from './road-network.js';
globalThis.nycCaptureActors=()=>{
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
  const mesh=capture(BODY_SPECS.sedan),taxi=capture(BODY_SPECS.taxi);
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
  const g=buildPersonGeometry(1),pos=g.attributes.position,n=g.attributes.normal,skin=g.attributes.skin,hair=g.attributes.hairDelta;
  const person=[];
  for(let i=0;i<(g.index?g.index.count:pos.count);i++){
    const j=g.index?g.index.getX(i):i,amount=skin.getW(j)>=7?0:.4;
    person.push(pos.getX(j)+hair.getX(j)*amount,pos.getY(j)+hair.getY(j)*amount,pos.getZ(j)+hair.getZ(j)*amount,skin.getW(j),
      n.getX(j),n.getY(j),n.getZ(j),0,skin.getX(j),skin.getY(j),skin.getZ(j),0);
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
  return {mesh,taxi,lanes,curves,person:{mesh:person,idle,walk:clip(1.55),run:clip(4.2)}};
};
`},bundle:true,format:'iife',platform:'browser',target:'es2022',outfile:resolve(out,'actors.js')});
const provenance={};
for(const name of ['actor-models.js','pedestrians.js','road-network.js','city-grid.js','city-config.js','landmarks.js','nyc-geodata.js']){
  provenance[name]=createHash('sha256').update(await readFile(resolve(root,name))).digest('hex');
}
await writeFile(resolve(out,'actors-provenance.json'),JSON.stringify(provenance));
