import assert from 'node:assert/strict';
import {CurveIndex,parseAdaptive,projectFragment} from './v15_curve_road_projection.mjs';
import {pilotCoordinate,regionalCoordinate,REGIONAL_COORDINATE_STEP} from './v15-coordinate-parity.mjs';
import {projectCell,classifySource} from './compile-v15-regional-roads.mjs';
import {createHash} from 'node:crypto';
const sha=b=>createHash('sha256').update(b).digest('hex');

assert.equal(REGIONAL_COORDINATE_STEP,8192);
assert.throws(()=>regionalCoordinate(1537));
assert.throws(()=>regionalCoordinate(NaN));
assert.throws(()=>pilotCoordinate(1024));
assert.equal(regionalCoordinate(-1536),-1536);
assert.equal(regionalCoordinate(1536),1536);
let samples=0;
for(let cell=-24;cell<24;cell++){
    for(let i=0;i<=8192;i+=7){
        const x=cell*64+i/128;
        const result=regionalCoordinate(x+.000032);
        assert.equal(Math.fround(result),result);
        assert.equal(Math.fround(Math.fround(result-cell*64)+cell*64),result);
        samples++;
    }
}
const f=new CurveIndex([[[0,0,10],[0,64,16.4],[64,64,29.2]],[[0,0,10],[64,64,29.2],[64,0,22.8]]]);
const tri=[[1,1,.1,0,0],[1,3,.1,0,1],[3,1,.1,1,0]];
for(const [x,z] of [[-24,-24],[23,23],[-15,10],[0,0]]){
    const r=projectFragment(tri,f,x*64,z*64,regionalCoordinate);
    assert.ok(Math.abs(r.projected-r.sourceArea)<1e-7);
    for(const t of r.output)for(const p of t.vertices){
        assert.ok(Math.abs(p[1]-(10+.2*(p[0]-x*64)+.1*(p[2]-z*64)+.1))<1e-5);
    }
}
const items=[{source:0,id:0,uv:true,points:tri,area:2,family:'road-surface'},
    {source:1,id:1,uv:true,points:tri.map(p=>[p[0],p[1],.2,p[3],p[4]]),area:2,family:'curb'}];
const result=projectCell(items,f,23,-24);
assert.equal(result.ledger.length,2);
assert.equal(result.contact,result.counts['road-surface']);
assert.equal(result.records.length,result.contact+result.counts.curb);
assert.equal(projectCell(items.slice(1),f,23,-24).reason,'no-contact-family');
assert.equal(projectCell([],f,23,-24).reason,'no-classified-ground');

// Exact partial mesh geometry, with no invented coverage in the other half.
const v=[[0,0,0],[0,0,1],[1,0,1]],b=Buffer.alloc(24+3*12+12);
b.write('NYCADP01');b.writeInt32LE(-24,8);b.writeInt32LE(0,12);
b.writeUInt32LE(3,16);b.writeUInt32LE(1,20);
for(let i=0;i<3;i++)for(let j=0;j<3;j++)b.writeFloatLE(v[i][j],24+i*12+j*4);
for(let i=0;i<3;i++)b.writeUInt32LE(i,60+i*4);
const row={x:-24,z:0,bytes:b.length,vertices:3,triangles:1};
assert.throws(()=>parseAdaptive(b,row));
const partial=parseAdaptive(b,row,.5);
assert.equal(partial.height(.1,.8),0);
assert.throws(()=>partial.height(.8,.1));
assert.equal(projectCell(items,partial,-24,0).reason,'fragment-coverage');

// Verify classification retains the original IDs and scope; elevated,
// protected and invalid-UV fragments cannot silently become ground.
const sb=Buffer.alloc(4*48),mb=Buffer.alloc(4*2),ab=Buffer.alloc(4*36);
for(let i=0;i<4;i++){
    for(let j=0;j<3;j++){
        const p=tri[j],at=i*48+j*16,aa=i*36+j*12;
        sb.writeFloatLE(p[0],at);sb.writeFloatLE(i===2?2:p[2],at+4);
        sb.writeFloatLE(p[1],at+8);sb.writeFloatLE(0x112233,at+12);
        ab.writeUInt32LE(i===3&&j===2?0:0x80000000,aa);
        ab.writeFloatLE(p[3],aa+4);ab.writeFloatLE(p[4],aa+8);
    }
}
const classified=classifySource({offset:0,count:4,bytes:sb.length,sha256:sha(sb),
    scopeRuns:[['ground',1],['landmark',1],['ground',2]]},
    {table:[{family:'road-surface',legacyRGB:0x112233}],sb,mb,ab});
assert.deepEqual(classified.selected.map(p=>p.source),[0,3]);
assert.equal(classified.selected[1].uv,false);
assert.ok(classified.selected[1].points.every(p=>p[3]===0&&p[4]===0));
assert.deepEqual(classified.excluded,{'scope-or-family':1,'vertical-raised-or-degenerate':1});
assert.throws(()=>classifySource({offset:0,count:4,bytes:sb.length,sha256:sha(sb),
    scopeRuns:[['ground',5]]},{table:[],sb,mb,ab}));
console.log('V15 REGIONAL ROAD projection PASS: '+samples+' exact signed-coordinate samples, four outer sectors, partial source, scope and UV rejection');
