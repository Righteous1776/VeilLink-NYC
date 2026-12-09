// Use the verified adaptive C1 terrain artifact and original static source
// bytes. Recompile only classified ground in eligible cells; the existing
// game and all previous artifacts remain immutable.
import {readFile,mkdir,writeFile,rename,mkdtemp,rm} from 'node:fs/promises';
import {resolve,dirname} from 'node:path';
import {createHash} from 'node:crypto';
import {families,parseAdaptive,projectFragment,TRIANGLE_LIMIT} from './v15_curve_road_projection.mjs';
import {writeVertexAttributes} from './geometry-attributes.mjs';
import {area} from './v15-adaptive-surface.mjs';
const sha=b=>createHash('sha256').update(b).digest('hex');
const args=process.argv.slice(2);
const [base,world,adaptive,out]=args.slice(0,4).map(p=>resolve(p));
const sourceBounded=args.length===6&&args[4]==='--source-bounded';
const priorRoot=args.length===6&&(args[4]==='--recover'||sourceBounded)?resolve(args[5]):null;
if(args.length!==4&&!priorRoot)throw Error('invalid recovery arguments');
const visualLimit=priorRoot?262144:TRIANGLE_LIMIT;
if(!base||!world||!adaptive||!out||new Set([base,world,adaptive,out]).size!==4)throw Error('BASE WORLD ADAPTIVE OUT');
const read=(r,n)=>readFile(resolve(r,n));
const json=async(r,n)=>JSON.parse(await read(r,n));
const [pilot,urban,ad,si,sb,mb,ab]=await Promise.all([
    read(base,'pilot.json'),read(base,'Urban/urban.json'),json(adaptive,'adaptive.json'),
    json(world,'world-static.index.json'),read(world,'world-static.bin'),
    read(world,'world-static.materials.bin'),read(world,'world-static.attributes.bin')
]);
const pi=JSON.parse(pilot),ui=JSON.parse(urban);
const STATIC='9e250ad9df8f09d21c7c22cbdb5fc83332cd85ff83a4140b9b8491c34c2218b6';
const expectedSchema=sourceBounded?['nyc-v15-road-ground-authority.v1']:['nyc-v15-adaptive-smooth.v2','nyc-v15-adaptive-smooth.v3','nyc-v15-adaptive-smooth.v4'];
if(sourceBounded&&(ad.sourceDisplacementLimit!==.12||ad.exactSeams!==144||!(ad.maximumContinuousDisplacement<=.12)))throw Error('source-bounded terrain certificate');
if(!expectedSchema.includes(ad.schema)||ad.status!=='candidate-not-active'||ad.sourcePilotSHA256!==sha(pilot)||ad.sourceElevationIndexSHA256!==pi.elevationIndexSHA256||ad.sourceElevationBinarySHA256!==pi.elevationBinarySHA256||ad.cells.length!==81||ui.sourceStaticSHA256!==STATIC)throw Error('curve parent identity');
if(si.schema!=='nyc-native-static.v1'||si.cellMeters!==64||si.recordBytes!==48||si.bytes!==sb.length||si.binarySHA256!==STATIC||sha(sb)!==STATIC||sha(mb)!==si.materialProtocol.sha256||sha(ab)!==si.attributeProtocol.sha256||mb.length!==si.fragments*2||ab.length!==si.fragments*36)throw Error('curve original source');
const mats=si.materialProtocol.materials;
const rows=new Map(si.chunks.map(r=>[r.x+','+r.z,r]));
const old=new Map(ui.cells.map(r=>[r.x+','+r.z,r]));
const report={schema:'nyc-v15-curve-roads.v1',status:'candidate-not-active',sourcePilotSHA256:sha(pilot),
    sourceUrbanSHA256:sha(urban),sourceAdaptiveSHA256:sha(await read(adaptive,'adaptive.json')),
    sourceStaticSHA256:STATIC,sourceMaterialSHA256:sha(mb),sourceAttributesSHA256:sha(ab),
    cellMeters:64,triangleLimit:TRIANGLE_LIMIT,cells:[],families:{},reviewReasons:{},triangles:0,admittedCells:0,reviewCells:0,
    sourceProjectedArea:0,outputProjectedArea:0,selectedSourceFragments:0,limitations:[
        'classified at-grade source surfaces only; not complete urban world',
        'original hard relative height offsets retained; vertical curbs, stairs, foundations, bridges and tunnels require separate validation',
        'no ground collision swap, marking/fixture/actor re-admission or production activation'
    ]};
const inc=(dict,k,n=1)=>dict[k]=(dict[k]??0)+n;
const priorRows=new Map();
if(priorRoot){
    const previous=await json(priorRoot,'curve-roads.json');
    if(previous.schema!==report.schema||previous.status!==report.status||previous.cells.length!==81||previous.triangleLimit!==TRIANGLE_LIMIT)throw Error('recovery previous manifest');
    if(sourceBounded&&(ad.sourcePriorRoadSHA256!==sha(await read(priorRoot,'curve-roads.json'))||ad.sourceGradeSHA256!==previous.sourceAdaptiveSHA256))throw Error('source-bounded prior road identity');
    const identities=['sourcePilotSHA256','sourceUrbanSHA256','sourceStaticSHA256','sourceMaterialSHA256','sourceAttributesSHA256'];
    if(!sourceBounded)identities.push('sourceAdaptiveSHA256');
    for(const k of identities){
        if(previous[k]!==report[k])throw Error('recovery previous identity '+k);
    }
    for(const row of previous.cells){
        const k=row.x+','+row.z;
        if(priorRows.has(k))throw Error('recovery duplicate row');
        priorRows.set(k,row);
    }
    report.sourcePreviousSHA256=sha(await read(priorRoot,'curve-roads.json'));
    report.visualTriangleLimit=visualLimit;
    report.reusedCells=0;
    report.recoveredCells=0;
    if(sourceBounded){
        report.sourceBoundedAuthority=true;
        report.sourceRecoverySHA256=ad.sourceRecoverySHA256;
        report.sourceDisplacementLimit=ad.sourceDisplacementLimit;
    }
}
async function reuseRow(stage,row){
    const stem=row.x+'_'+row.z;
    async function copy(name,bytes,digest){
        const b=await read(priorRoot,name);
        if(b.length!==bytes||sha(b)!==digest)throw Error('recovery reused payload '+name);
        await writeFile(resolve(stage,name),b);
    }
    const n=row.triangles;
    if(!Number.isInteger(n)||n<=0||n>visualLimit)throw Error('recovery reused extent');
    await copy(stem+'.tri',n*36,row.geometrySHA256);
    await copy(stem+'.source',n*4,row.sourceIDsSHA256);
    await copy(stem+'.relative',n*12,row.relativeSHA256);
    const ledger=await read(priorRoot,stem+'.json');
    if(sha(ledger)!==row.ledgerSHA256)throw Error('recovery reused ledger');
    await writeFile(resolve(stage,stem+'.json'),ledger);
    let cursor=0,contact=0;
    for(let i=0;i<row.pages.length;i++){
        const p=row.pages[i],k=p.triangles;
        if(p.page!==i||p.stem!==stem+'_p'+i||p.firstTriangle!==cursor||!Number.isInteger(k)||k<=0||k>16000)throw Error('recovery page extent');
        await copy(p.stem+'.metal',k*48,p.geometrySHA256);
        await copy(p.stem+'.mat',k*2,p.materialSHA256);
        await copy(p.stem+'.uvn',k*36,p.attributeSHA256);
        const mat=await read(priorRoot,p.stem+'.mat');
        for(let j=0;j<k;j++){
            const m=mats[mat.readUInt16LE(j*2)];
            if(!m||!families.has(m.family))throw Error('recovery material');
            if(m.family!=='curb')contact++;
        }
        cursor+=k;
    }
    if(cursor!==n||contact>TRIANGLE_LIMIT||contact===0)throw Error('recovery contact extent');
    report.cells.push({...row,contactTriangles:contact,reused:true});
    report.triangles+=n;report.admittedCells++;report.selectedSourceFragments+=row.sourceTriangles;
    report.sourceProjectedArea+=row.sourceProjectedArea;report.outputProjectedArea+=row.outputProjectedArea;
    for(const [k,v] of Object.entries(row.families))inc(report.families,k,v);
    report.reusedCells++;
}
await mkdir(dirname(out),{recursive:true});
const stage=await mkdtemp(resolve(dirname(out),'.curve-roads-'));
try{
    await writeFile(resolve(stage,'materials.json'),JSON.stringify(mats));
    for(const mesh of ad.cells){
        const key=mesh.x+','+mesh.z,r=rows.get(key),parent=old.get(key);
        if(!r||!parent)throw Error('curve source cell missing');
        const receipt={x:mesh.x,z:mesh.z,sourceUrbanCellSHA256:parent.sha256,sourceMeshSHA256:mesh.sha256??null};
        const previous=priorRows.get(key);
        if(sourceBounded){
            if(!previous||previous.sourceUrbanCellSHA256!==receipt.sourceUrbanCellSHA256)throw Error('source-bounded road row parent');
            if(mesh.status!=='source-bounded-admitted'||!mesh.file||!(mesh.continuousSourceDisplacementBound<=.12))throw Error('source-bounded row certificate');
            const reusable=previous.status==='classified-candidate'&&previous.sourceMeshSHA256===receipt.sourceMeshSHA256;
            if(reusable!==mesh.priorRoadReusable)throw Error('source-bounded reuse receipt');
            if(reusable){
                await reuseRow(stage,previous);
                continue;
            }
            if(previous.status!=='review'&&previous.status!=='classified-candidate')throw Error('source-bounded prior row status');
        }else if(priorRoot){
            if(!previous||previous.sourceUrbanCellSHA256!==receipt.sourceUrbanCellSHA256||previous.sourceMeshSHA256!==receipt.sourceMeshSHA256)throw Error('recovery row parent');
            if(previous.status==='classified-candidate'){
                await reuseRow(stage,previous);
                continue;
            }
            if(previous.status!=='review')throw Error('recovery status');
            if(previous.reason!=='native-triangle-budget'){
                report.reviewCells++;inc(report.reviewReasons,previous.reason);
                report.cells.push(previous);continue;
            }
        }
        if(mesh.status!==(sourceBounded?'source-bounded-admitted':'within-analytic-mesh-bound')||!mesh.file){
            report.reviewCells++;inc(report.reviewReasons,'terrain-review');
            report.cells.push({...receipt,status:'review',reason:'terrain-review'});continue;
        }
        if(r.offset%48||r.bytes!==r.count*48||sha(sb.subarray(r.offset,r.offset+r.bytes))!==r.sha256)throw Error('curve source cell digest');
        const data=await read(adaptive,mesh.file);
        if(sha(data)!==mesh.sha256)throw Error('curve mesh digest');
        const field=parseAdaptive(data,mesh),ox=r.x*64,oz=r.z*64,first=r.offset/48;
        const scopes=[];
        for(const [name,n] of r.scopeRuns){
            if(typeof name!=='string'||!Number.isInteger(n)||n<=0||scopes.length+n>r.count)throw Error('curve scope span');
            for(let i=0;i<n;i++)scopes.push(name);
        }
        if(scopes.length!==r.count)throw Error('curve scope coverage');
        let held=null,selected=0,sourceArea=0,outputArea=0,discarded=0,contact=0;
        const fragments=[],records=[],counts={},excluded={};
        for(let i=0;i<r.count;i++){
            const id=mb.readUInt16LE((first+i)*2),mat=mats[id];
            if(!mat)throw Error('curve material id');
            if(scopes[i]!=='ground'||!families.has(mat.family)){inc(excluded,'scope-or-family');continue}
            const p=[];let uv=true;
            for(let j=0;j<3;j++){
                const o=r.offset+i*48+j*16,a=(first+i)*36+j*12,valid=Boolean(ab.readUInt32LE(a)&0x80000000);
                uv=uv&&valid;p.push([sb.readFloatLE(o),sb.readFloatLE(o+8),sb.readFloatLE(o+4),valid?ab.readFloatLE(a+4):0,valid?ab.readFloatLE(a+8):0]);
            }
            if(p.some(v=>!v.every(Number.isFinite)))throw Error('curve source geometry');
            if(area(p)<1e-9||p.some(v=>v[2]<-.1||v[2]>.5)){inc(excluded,'vertical-raised-or-degenerate');continue}
            selected++;
            let q;
            try{q=projectFragment(p,field,ox,oz)}catch(e){held='fragment-coverage';break}
            const nextContact=contact+(mat.family==='curb'?0:q.output.length);
            if(nextContact>TRIANGLE_LIMIT){held='native-triangle-budget';break}
            if(records.length+q.output.length>visualLimit){held=priorRoot?'visual-triangle-budget':'native-triangle-budget';break}
            contact=nextContact;
            fragments.push({source:first+i,first:records.length,count:q.output.length,id,uv,sourceArea:q.sourceArea,outputArea:q.projected});
            records.push(...q.output.map(t=>({...t,id,uv,source:first+i})));
            sourceArea+=q.sourceArea;outputArea+=q.projected;discarded+=q.discarded;
            inc(counts,mat.family,q.output.length);
        }
        if(!records.length&&!held)held='no-classified-ground';
        if(!held&&Math.abs(sourceArea-outputArea)>Math.max(.02,sourceArea*.00001))held='cell-area-coverage';
        if(held){
            report.reviewCells++;inc(report.reviewReasons,held);
            report.cells.push({...receipt,status:'review',reason:held,selectedBeforeReview:selected});continue;
        }
        if(!contact)throw Error('curve empty contact');
        const n=records.length,g=Buffer.alloc(n*36),pages=[],sourceIDs=Buffer.alloc(n*4),relative=Buffer.alloc(n*12);
        for(let start=0;start<n;start+=16000){
            const count=Math.min(16000,n-start),page=pages.length,stem=r.x+'_'+r.z+'_p'+page;
            const metal=Buffer.alloc(count*48),material=Buffer.alloc(count*2),attrs=Buffer.alloc(count*36);
            for(let i=0;i<count;i++){
                const q=records[start+i];
                material.writeUInt16LE(q.id,i*2);sourceIDs.writeUInt32LE(q.source,(start+i)*4);
                for(let j=0;j<3;j++){
                    const [x,y,z,u,v,rel]=q.vertices[j],at=(start+i)*36+j*12,mo=i*48+j*16;
                    g.writeFloatLE(x,at);g.writeFloatLE(y,at+4);g.writeFloatLE(z,at+8);
                    metal.writeFloatLE(x-ox,mo);metal.writeFloatLE(y,mo+4);metal.writeFloatLE(z-oz,mo+8);metal.writeFloatLE(mats[q.id].legacyRGB,mo+12);
                    relative.writeFloatLE(rel,(start+i)*12+j*4);
                    if(Math.fround(metal.readFloatLE(mo)+ox)!==x||Math.fround(metal.readFloatLE(mo+8)+oz)!==z)throw Error('curve Float32 parity');
                    writeVertexAttributes(attrs,i*36+j*12,[0,0,0,...q.normal,u,v,1,q.uv?1:0]);
                }
            }
            for(const [ext,b] of [['metal',metal],['mat',material],['uvn',attrs]])await writeFile(resolve(stage,stem+'.'+ext),b);
            pages.push({page,stem,firstTriangle:start,triangles:count,geometrySHA256:sha(metal),materialSHA256:sha(material),attributeSHA256:sha(attrs)});
        }
        const stem=r.x+'_'+r.z,ledger=Buffer.from(JSON.stringify(fragments));
        for(const [ext,b] of [['tri',g],['source',sourceIDs],['relative',relative],['json',ledger]])await writeFile(resolve(stage,stem+'.'+ext),b);
        report.cells.push({...receipt,status:'classified-candidate',triangles:n,sourceTriangles:selected,geometrySHA256:sha(g),pages,
            sourceIDsSHA256:sha(sourceIDs),relativeSHA256:sha(relative),ledgerSHA256:sha(ledger),contactTriangles:contact,
            sourceProjectedArea:sourceArea,outputProjectedArea:outputArea,quantizedSlivers:discarded,excluded,families:counts});
        if(priorRoot)report.recoveredCells++;
        report.triangles+=n;report.admittedCells++;report.selectedSourceFragments+=selected;report.sourceProjectedArea+=sourceArea;report.outputProjectedArea+=outputArea;
        for(const [k,v] of Object.entries(counts))inc(report.families,k,v);
    }
    if(report.cells.length!==81||!report.admittedCells||report.admittedCells+report.reviewCells!==81)throw Error('curve road coverage');
    await writeFile(resolve(stage,'curve-roads.json'),JSON.stringify(report));
    await rename(stage,out);
    console.log(JSON.stringify({...report,cells:report.cells.length}));
}catch(e){await rm(stage,{recursive:true,force:true});throw e}
