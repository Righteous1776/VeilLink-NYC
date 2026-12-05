import {build} from 'esbuild';
import {mkdir,readFile,writeFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {resolve} from 'node:path';
const root=resolve('Engine/Scene/js'),out=resolve('Build/V8Capture');
await mkdir(out,{recursive:true});
await build({stdin:{resolveDir:root,sourcefile:'native-actors-entry.js',contents:`
import * as THREE from 'three/webgpu';
import {BODY_SPECS,buildCarGeometry} from './actor-models.js';
import {buildCityGrid} from './city-grid.js';
import {buildLandmarks} from './landmarks.js';
import {buildRoadNetwork} from './road-network.js';
globalThis.nycCaptureActors=()=>{
  const g=buildCarGeometry(BODY_SPECS.sedan,true);
  const p=g.attributes.position,n=g.attributes.normal,part=g.attributes.partId,uv=g.attributes.uv;
  if(!p||!n||!part||!uv)throw Error('missing original sedan attributes');
  const mesh=[];
  for(let i=0;i<(g.index?g.index.count:p.count);i++){
    const j=g.index?g.index.getX(i):i;
    mesh.push(p.getX(j),p.getY(j),p.getZ(j),n.getX(j),n.getY(j),n.getZ(j),uv.getX(j),uv.getY(j),part.getX(j));
  }
  const scene=new THREE.Scene(),grid=buildCityGrid(scene),landmarks=buildLandmarks(scene);
  // Original road graph using original curb, grid footprint and landmark
  // inputs. Later street-detail obstacles/signals are not yet migrated.
  const graph=buildRoadNetwork(grid.sidewalks,[...grid.footprints,...landmarks.colliders]);
  const ids=new Map();let next=0;
  for(const e of graph.edges)ids.set(e,e.lanes.map(()=>next++));
  const lanes=[];
  for(const e of graph.edges)e.lanes.forEach((offset,i)=>{
    const x=e.sx+e.rx*offset,z=e.sz+e.rz*offset;
    const links=e.moves.flatMap(m=>m.out[i]>=0&&ids.has(m.to)?[ids.get(m.to)[m.out[i]]]:[]);
    lanes.push({id:ids.get(e)[i],x,z,dx:e.dx,dz:e.dz,length:e.len,links});
  });
  return {mesh,lanes};
};
`},bundle:true,format:'iife',platform:'browser',target:'es2022',outfile:resolve(out,'actors.js')});
const provenance={};
for(const name of ['actor-models.js','road-network.js','city-grid.js','city-config.js','landmarks.js','nyc-geodata.js']){
  provenance[name]=createHash('sha256').update(await readFile(resolve(root,name))).digest('hex');
}
await writeFile(resolve(out,'actors-provenance.json'),JSON.stringify(provenance));
