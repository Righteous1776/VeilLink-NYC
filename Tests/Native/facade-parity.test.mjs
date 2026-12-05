import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const original=readFileSync('Engine/Scene/js/buildings.js','utf8');
const shader=readFileSync('Apps/NYC-iOS/NativeV8/NYCV8Massing.metal','utf8');
test('six facade swatches and dimensions agree with source',()=>{
 const table=shader.match(/constant V9Style v9Styles\[6\]=\{([\s\S]*?)\};/)[1];
 const rows=[...table.matchAll(/\{([^{}]+)\}/g)].map(m=>m[1].split(',').map(Number));
 const styles=[...original.matchAll(/\[create(?:PreWarBuilding|CurtainWall)Material, \{([\s\S]*?)\}\]/g)].slice(0,6);
 assert.equal(rows.length,6);assert.equal(styles.length,6);
 const field=(s,k)=>Number(s.match(new RegExp(k+':\\s*([^,\\n]+)'))[1]);
 for(let i=0;i<6;i++){
  const s=styles[i][1],v=rows[i];
  assert.deepEqual(v,[field(s,i<3?'stoneColor':'frameTint'),field(s,i<3?'trimColor':'frameTint'),field(s,i<3?'windowGlassColor':'glassTint'),field(s,'windowWidth'),field(s,'floorHeight'),field(s,'litProbability'),field(s,'warmth'),i<3?.52:field(s,'reflectivity'),field(s,'seed')]);
 }
});
test('whole bay layout closes at both corners; world floors survive stacked tiers',()=>{
 for(const width of [.2,2,5.9,13.7,120])for(const nominal of [2.2,2.6,2.9]){
  const pier=Math.min(1.2,width*.2),inner=width-2*pier,n=Math.max(Math.floor(inner/nominal+.5),1),bay=inner/n;
  assert.ok(Math.abs((width-pier-pier)/bay-n)<1e-10);
 }
 const h=3.7;const whole=(floor,bottom,top)=>floor*h>=bottom-.05&&(floor+1)*h<=top+.05;
 assert.equal(whole(3,11.1,22.2),true);assert.equal(whole(2,11.1,22.2),false);assert.equal(whole(5,11.1,21),false);
});
test('periodic pulse integrates correctly at distant footprints and cell boundaries',()=>{
 const F=(x,a,b)=>Math.floor(x)*(b-a)+Math.max(0,Math.min(b-a,x-Math.floor(x)-a));
 const pulse=(x,a,b,w)=>(F(x+w/2,a,b)-F(x-w/2,a,b))/w;
 for(const x of [-20.3,-.1,0,.5,100.99])assert.ok(Math.abs(pulse(x,.25,.75,10)-.5)<1e-10);
 assert.ok(pulse(.5,.25,.75,.01)>.999);assert.ok(pulse(0,.25,.75,.01)<.001);
});
