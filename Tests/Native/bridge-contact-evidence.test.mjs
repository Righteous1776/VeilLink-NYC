import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import * as THREE from 'three';
import {bridgeIDs,injectBridgeContactIdentity,recordBridgeContact} from '../../Tools/WorldCompiler/bridge-contact-source.mjs';
import {buildBridgeContactEvidence,evidenceFromCapture,verifyBridgeContactEvidence} from '../../Tools/WorldCompiler/bridge-contact-evidence.mjs';
import {buildStaticPack} from '../../Tools/WorldCompiler/static-chunks.mjs';
const provenance=Object.fromEntries(['boroughs.js','city-config.js','nyc-geodata.js'].map(n=>[n,'a'.repeat(64)]));

function fixture({steep=false,gap=0}={}){
  const box=new THREE.BoxGeometry(1,1,1),pos=box.attributes.position,idx=box.index;
  const triangles=[],bridgeContacts=[];
  for(const [b,id] of bridgeIDs.entries())for(let segment=0;segment<12;segment++){
    const x=-69+segment*5+(segment>=6?gap:0),z=-33+b*48;
    const slope=steep&&id==='brooklyn'&&segment===11?.8:0;
    const matrix=new THREE.Matrix4().compose(new THREE.Vector3(x,12,z),
      new THREE.Quaternion().setFromAxisAngle(new THREE.Vector3(0,0,1),Math.atan(slope)),
      new THREE.Vector3(5,2.2,26));
    recordBridgeContact(bridgeContacts,{id,segment,segments:12,t0:segment/12,t1:(segment+1)/12,width:26},pos,idx,triangles.length/11);
    for(let i=0;i<idx.count;i+=3){
      for(let j=0;j<3;j++)triangles.push(...new THREE.Vector3().fromBufferAttribute(pos,idx.getX(i+j)).applyMatrix4(matrix).toArray());
      triangles.push(0x45484d,1);
    }
  }
  triangles.push(-70,0,-32,-65,0,-32,-70,0,-37,0x45484d,2);
  return {triangles,bridgeContacts};
}
function evidence(c,pack){return evidenceFromCapture(c,provenance,pack);}
function pack(c){return buildStaticPack(c,provenance,64,10000);}
test('source injection is unique, preserves all original geometry and tags only upper deck emission',()=>{
  const raw=readFileSync(new URL('../../Engine/Scene/js/boroughs.js',import.meta.url),'utf8');
  const patched=injectBridgeContactIdentity(raw);
  assert.match(patched,/B\.beam\(mats\.deck, at\(t0, 0, y0 - 1\.1\), at\(t1, 0, y1 - 1\.1\), 2\.2, W, null, \{id:spec\.id, segment:i, segments:n, t0, t1, width:W\}\);/);
  assert.equal(patched.match(/id:spec\.id, segment:i/g).length,1);
  assert.ok(patched.includes('if (suspended && drop > 0) B.beam(mats.deck,'));
  assert.ok(patched.includes('B.beam(mats.deck, at(ta, 0, lowY(ta) - 1)'));
  assert.throws(()=>injectBridgeContactIdentity(patched),/anchor/);
  assert.throws(()=>injectBridgeContactIdentity(raw.replace('2.2, W);','2.3, W);')),/anchor/);
});
test('top-face ordinal identity follows original box topology, not world elevation',()=>{
  const box=new THREE.BoxGeometry(1,1,1),rows=[];
  recordBridgeContact(rows,{id:'brooklyn'},box.attributes.position,box.index,150);
  const row=rows[0];
  assert.equal(row.ordinals.length,2);
  assert.equal(new Set(row.cornerRefs).size,4);
  for(const ordinal of row.ordinals)
    for(let j=0;j<3;j++)assert.equal(box.attributes.position.getY(box.index.getX((ordinal-150)*3+j)),.5);
  assert.throws(()=>recordBridgeContact([],{},box.attributes.position,null,0),/topology/);
});
test('every source candidate binds to exact resident visual fragments, including negative cells',()=>{
  const c=fixture(),p=pack(c),a=evidence(c,p),b=evidence(c,p);
  assert.deepEqual(a.bytes,b.bytes);
  assert.equal(a.receipt.sourceTriangles,6*12*2);
  assert.equal(a.receipt.bridges.length,6);
  assert.ok(a.receipt.fragments>a.receipt.sourceTriangles);
  assert.equal(a.receipt.visualParity,'exact-fragment-records');
  assert.equal(a.data.admission,'not-runtime-authority');
  assert.ok(a.data.bridges.every(b=>b.parts.length===12&&b.seamsOver2cm===0));
  assert.ok(a.data.bridges.flatMap(b=>b.parts).flatMap(p=>p.cells).some(k=>k.startsWith('-')));
  const sourceOnly=evidence(c);
  assert.equal(sourceOnly.receipt.visualParity,'source-only');
  assert.equal(sourceOnly.receipt.visualSHA256,null);
});
test('retains real steep and disconnected source evidence rather than authorizing traversal',()=>{
  const c=fixture({steep:true,gap:.10}),a=evidence(c,pack(c));
  const brooklyn=a.data.bridges.find(b=>b.id==='brooklyn');
  assert.equal(brooklyn.steepSegments,1);
  assert.ok(brooklyn.maxGrade>.79);
  assert.ok(brooklyn.seamsOver2cm>0);
  assert.equal(brooklyn.admission,'held-unverified-approach-and-continuity');
  assert.ok(brooklyn.parts.some(p=>p.seamAfter?.gap>.02));
});
test('reject missing bridge, missing segment, duplicate ordinal, forged id, width and non-top face',()=>{
  const mutations=[
    c=>{c.bridgeContacts=c.bridgeContacts.filter(r=>r.id!=='gwb');},
    c=>{c.bridgeContacts.pop();},
    c=>{c.bridgeContacts[1].ordinals=c.bridgeContacts[0].ordinals;},
    c=>{c.bridgeContacts[0].id='unknown';},
    c=>{c.bridgeContacts[0].width=27;},
    c=>{c.bridgeContacts[0].ordinals=[0,1];},
    c=>{c.bridgeContacts[0].cornerRefs=[0,0,1,2];},
    c=>{c.bridgeContacts[0].t0=.1;},
    c=>{c.triangles[c.bridgeContacts[0].ordinals[0]*11+10]=2;},
    c=>{c.triangles[c.bridgeContacts[0].ordinals[0]*11]=Infinity;}
  ];
  for(const mutate of mutations){const c=fixture();mutate(c);assert.throws(()=>evidence(c),/bridge contact/);}
});
test('reject forged visual geometry, missing cell, and index extent instead of falling back',()=>{
  const c=fixture(),p=pack(c);
  const damaged={index:p.index,binary:Buffer.alloc(p.binary.length)};
  assert.throws(()=>evidence(c,damaged),/visual digest mismatch/);
  damaged.index={...p.index,binarySHA256:createHash('sha256').update(damaged.binary).digest('hex')};
  assert.throws(()=>evidence(c,damaged),/visible fragment mismatch/);
  assert.throws(()=>evidence(c,{index:{...p.index,chunks:[]},binary:p.binary}),/missing visual cell/);
  assert.throws(()=>evidence(c,{index:{...p.index,chunks:[{...p.index.chunks[0],offset:-1}]},binary:p.binary}),/invalid visual index/);
  assert.throws(()=>buildBridgeContactEvidence({sourceCount:1,rows:c.bridgeContacts,lookup:()=>[],provenance:{}}),/provenance/);
});

test('independent consumer binds exact artifact, summary, per-cell membership and source scope',()=>{
  const c=fixture(),p=pack(c),a=evidence(c,p);
  p.index.bridgeContactEvidence=a.receipt;
  assert.deepEqual(verifyBridgeContactEvidence(a.bytes,p),a.receipt);
  assert.throws(()=>verifyBridgeContactEvidence(Buffer.concat([a.bytes,Buffer.from(' ')]),p),/digest mismatch/);
  const altered=JSON.parse(a.bytes);
  altered.bridges[0].parts[0].cells=[];
  const tampered=Buffer.from(JSON.stringify(altered)+'\n');
  p.index.bridgeContactEvidence={...a.receipt,bytes:tampered.length,sha256:createHash('sha256').update(tampered).digest('hex')};
  assert.throws(()=>verifyBridgeContactEvidence(tampered,p),/deterministic receipt mismatch/);
  p.index.bridgeContactEvidence=a.receipt;
  p.index.sourceCount++;
  assert.throws(()=>verifyBridgeContactEvidence(a.bytes,p),/scope mismatch/);
});
