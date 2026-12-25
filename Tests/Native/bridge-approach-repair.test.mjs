import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {EAST_RIVER_BRIDGES,OUTER_BRIDGES} from '../../Engine/Scene/js/city-config.js';
import {injectBridgeContactIdentity} from '../../Tools/WorldCompiler/bridge-contact-source.mjs';
import {makeApproachPlan,planAllRepairs,bridgeFrameMeters,evaluateRepairProfile,sampleProfile,
  stationTables,canonicalizeBridgeVertex,injectBridgeApproachRepair} from '../../Tools/WorldCompiler/bridge-approach-repair.mjs';
const specs=[...EAST_RIVER_BRIDGES,...OUTER_BRIDGES],get=id=>specs.find(s=>s.id===id);
const plans=planAllRepairs();
const near=(a,b,t=1e-7)=>assert.ok(Math.abs(a-b)<=t,`${a} != ${b}`);
test('original two approach defects reproduced, extension is bounded and uses source-land ribbon',()=>{
  const [bk,vz]=plans;
  assert.ok(bk.oldApproach[1]<0&&bk.extensionStart===0&&bk.extensionEnd>230&&bk.extensionEnd<235);
  assert.ok(vz.oldApproach.every(v=>Math.abs(v-80)<1));
  assert.ok(vz.extensionStart>275&&vz.extensionEnd>275&&vz.extensionEnd<285);
  for(const p of plans){
    assert.ok(p.land.every(l=>l.samples>=6&&l.outside===0));
    assert.equal(p.worldAuthorization,'held-pending-surveyed-road-and-building-clearance');
    assert.ok(p.candidateLength>p.originalLength);
    assert.equal(p.candidate.width,get(p.id).width);
    assert.equal(p.candidate.deckY,get(p.id).deckY);
    assert.equal(p.candidate.towerH,get(p.id).towerH);
    assert.deepEqual(p.candidate.anchorage,get(p.id).anchorage);
    assert.deepEqual(p.candidate.sideSpan,get(p.id).sideSpan);
  }
});
test('anchors, towers and entire principal suspension crown stay in the original world frame',()=>{
  for(const p of plans){
    const old=bridgeFrameMeters(get(p.id)),candidate=bridgeFrameMeters(p.candidate);
    for(let i=0;i<2;i++){
      const a=old.at(old.anchors[i]),b=candidate.at(candidate.anchors[i]);
      near(a.x,b.x);near(a.z,b.z);
      const c=old.at(old.towerMeters[i]),d=candidate.at(candidate.towerMeters[i]);
      near(c.x,d.x);near(c.z,d.z);
    }
    for(let i=0;i<=100;i++){
      const t=i/100,s=candidate.anchors[0]+(candidate.anchors[1]-candidate.anchors[0])*t;
      near(evaluateRepairProfile(p.candidate,s),p.candidate.deckY*(.84+.16*Math.sin(Math.PI*t)));
    }
  }
});
test('continuous sampled grade with exact endpoint and original deck height',()=>{
  for(const p of plans){
    const q=sampleProfile(p);
    assert.ok(q.maxGrade<.20&&p.peakGrade<.20);
    assert.ok(q.points.every((v,i)=>!i||Math.hypot(v.x-q.points[i-1].x,v.z-q.points[i-1].z)<=5.0000001));
    near(q.points[0].y,0);near(q.points.at(-1).y,0);
    const f=bridgeFrameMeters(p.candidate);
    near(evaluateRepairProfile(p.candidate,(f.anchors[0]+f.anchors[1])/2),p.candidate.deckY);
    assert.throws(()=>evaluateRepairProfile(p.candidate,-1),/profile interval/);
  }
});
test('land and inputs remain fail-closed; no arbitrary bridge or unbounded extensions',()=>{
  const domains={start:[[{x:0,z:0},{x:1,z:0},{x:1,z:1}]],end:[[{x:0,z:0},{x:1,z:0},{x:1,z:1}]]};
  const withheld=makeApproachPlan(get('brooklyn'),domains);
  assert.ok(withheld.land.some(l=>l.outside>0));
  assert.throws(()=>injectBridgeApproachRepair('irrelevant',[withheld,plans[1]]),/land proof/);
  assert.throws(()=>makeApproachPlan(get('gwb')),/unknown authored/);
  assert.throws(()=>makeApproachPlan({...get('brooklyn'),deckY:2000}),/extension budget/);
  assert.throws(()=>makeApproachPlan({...get('brooklyn'),towers:[.9,.1]}),/frame geometry/);
});
test('candidate injection is restricted to the tagged upper slab and exactly two bridge constructors',()=>{
  const source=readFileSync(new URL('../../Engine/Scene/js/boroughs.js',import.meta.url),'utf8');
  const tagged=injectBridgeContactIdentity(source);
  const candidate=injectBridgeApproachRepair(tagged,plans);
  assert.ok(candidate.includes('if(nativeContact && (nativeContact.id==="brooklyn" || nativeContact.id==="verrazzano"))'));
  assert.ok(candidate.includes('m.makeBasis(delta,new THREE.Vector3(0,a,0),across);'));
  assert.ok(candidate.includes('if(spec.id==="verrazzano")spec = '));
  assert.ok(candidate.includes('if (suspended && drop > 0) B.beam(mats.deck,'));
  assert.ok(candidate.includes('B.beam(mats.deck, at(ta, 0, lowY(ta) - 1)'));
  assert.throws(()=>injectBridgeApproachRepair(tagged.replace('function buildBrooklynBridge','function renamed')),/source anchor/);
});
test('canonical cross sections share exactly equal render vertices and reject unrelated drift',()=>{
  const tables=stationTables(plans);
  for(const p of plans){
    const tbl=tables[p.id],s=tbl.points[1],tag={id:p.id,segment:0,segments:tbl.segments,width:tbl.width};
    for(const y of [-.5,.5])for(const z of [-.5,.5]){
      const expected=[s[0]+tbl.across[0]*tbl.width*z,s[1]+(y>0?0:-2.2),s[2]+tbl.across[1]*tbl.width*z];
      const pos=x=>({getX:()=>x,getY:()=>y,getZ:()=>z});
      const fake=()=>({x:expected[0]+.0003,y:expected[1],z:expected[2]-.0004,
        set(x,y,z){this.x=x;this.y=y;this.z=z;}});
      const a=fake(),b=fake();
      assert.ok(canonicalizeBridgeVertex(tag,pos(.5),0,a,tables));
      assert.ok(canonicalizeBridgeVertex({...tag,segment:1},pos(-.5),0,b,tables));
      assert.deepEqual([a.x,a.y,a.z],[b.x,b.y,b.z]);
      const altered=fake();altered.x+=.02;
      assert.throws(()=>canonicalizeBridgeVertex(tag,pos(.5),0,altered,tables),/mismatch/);
      assert.throws(()=>canonicalizeBridgeVertex({...tag,width:99},pos(.5),0,a,tables),/identity/);
      assert.equal(canonicalizeBridgeVertex({id:'gwb'},pos(.5),0,a,tables),false);
    }
  }
});
