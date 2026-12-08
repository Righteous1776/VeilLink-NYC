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
const [base,world,adaptive,out]=process.argv.slice(2).map(p=>resolve(p));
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
if(!['nyc-v15-adaptive-smooth.v2','nyc-v15-adaptive-smooth.v3','nyc-v15-adaptive-smooth.v4'].includes(ad.schema)||ad.status!=='candidate-not-active'||ad.sourcePilotSHA256!==sha(pilot)||ad.sourceElevationIndexSHA256!==pi.elevationIndexSHA256||ad.sourceElevationBinarySHA256!==pi.elevationBinarySHA256||ad.cells.length!==81||ui.sourceStaticSHA256!==STATIC)throw Error('curve parent identity');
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
await mkdir(dirname(out),{recursive:true});
const stage=await mkdtemp(resolve(dirname(out),'.curve-roads-'));
try{
    await writeFile(resolve(stage,'materials.json'),JSON.stringify(mats));
    for(const mesh of ad.cells){
        const key=mesh.x+','+mesh.z,r=rows.get(key),parent=old.get(key);
        if(!r||!parent)throw Error('curve source cell missing');
        const receipt={x:mesh.x,z:mesh.z,sourceUrbanCellSHA256:parent.sha256,sourceMeshSHA256:mesh.sha256??null};
        if(mesh.status!=='within-analytic-mesh-bound'||!mesh.file){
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
        let held=null,selected=0,sourceArea=0,outputArea=0,discarded=0;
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
            if(records.length+q.output.length>TRIANGLE_LIMIT){held='native-triangle-budget';break}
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
            sourceIDsSHA256:sha(sourceIDs),relativeSHA256:sha(relative),ledgerSHA256:sha(ledger),
            sourceProjectedArea:sourceArea,outputProjectedArea:outputArea,quantizedSlivers:discarded,excluded,families:counts});
        report.triangles+=n;report.admittedCells++;report.selectedSourceFragments+=selected;report.sourceProjectedArea+=sourceArea;report.outputProjectedArea+=outputArea;
        for(const [k,v] of Object.entries(counts))inc(report.families,k,v);
    }
    if(report.cells.length!==81||!report.admittedCells||report.admittedCells+report.reviewCells!==81)throw Error('curve road coverage');
    await writeFile(resolve(stage,'curve-roads.json'),JSON.stringify(report));
    await rename(stage,out);
    console.log(JSON.stringify({...report,cells:report.cells.length}));
}catch(e){await rm(stage,{recursive:true,force:true});throw e}
