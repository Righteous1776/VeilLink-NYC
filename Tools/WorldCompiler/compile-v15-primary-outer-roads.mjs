// Project only the 29 new cells on the exact expanded surveyed terrain.
// Reuse the existing projection kernel and source attribute ABI. No
// legacy flat preview strip is admitted as a substitute for missing roads.
import {readFile,mkdir,writeFile,rename,mkdtemp,rm} from 'node:fs/promises';
import {resolve,dirname} from 'node:path';
import {createHash} from 'node:crypto';
import {families,parseAdaptive,projectFragment,TRIANGLE_LIMIT} from './v15_curve_road_projection.mjs';
import {writeVertexAttributes} from './geometry-attributes.mjs';
import {area} from './v15-adaptive-surface.mjs';
const sha=b=>createHash('sha256').update(b).digest('hex');
const args=process.argv.slice(2);
if(args.length!==3)throw Error('WORLD EXTENSION OUT');
const [world,adaptive,out]=args.map(p=>resolve(p));
if(new Set([world,adaptive,out]).size!==3)throw Error('distinct paths required');
const read=(r,n)=>readFile(resolve(r,n));
const json=async(r,n)=>JSON.parse(await read(r,n));
const [extension,si,sb,mb,ab]=await Promise.all([
    read(adaptive,'extension.json'),json(world,'world-static.index.json'),read(world,'world-static.bin'),
    read(world,'world-static.materials.bin'),read(world,'world-static.attributes.bin')
]);
const ad=JSON.parse(extension);
const STATIC='9e250ad9df8f09d21c7c22cbdb5fc83332cd85ff83a4140b9b8491c34c2218b6';
const EXTENSION='0774e3621fe6394a3843462fffd9e11aa784e764bb6c3b2989724a0cae83760b';
if(sha(extension)!==EXTENSION||ad.schema!=='nyc-v15-primary-terrain-extension.v1'||ad.status!=='candidate-not-active'||
   ad.cells!==110||ad.reusedCells!==81||ad.newCells!==29||ad.exactSeams!==199)throw Error('extension identity');
if(si.schema!=='nyc-native-static.v1'||si.cellMeters!==64||si.recordBytes!==48||
   si.bytes!==sb.length||si.binarySHA256!==STATIC||sha(sb)!==STATIC||
   sha(mb)!==si.materialProtocol.sha256||sha(ab)!==si.attributeProtocol.sha256||
   mb.length!==si.fragments*2||ab.length!==si.fragments*36)throw Error('original source identity');
const mats=si.materialProtocol.materials,visualLimit=262144;
const rows=new Map(si.chunks.map(r=>[r.x+','+r.z,r]));
if(rows.size!==si.chunks.length)throw Error('duplicate original static cells');
const report={schema:'nyc-v15-primary-outer-roads.v1',status:'candidate-not-active',
    sourceExtensionSHA256:EXTENSION,sourceStaticSHA256:STATIC,
    sourceMaterialSHA256:sha(mb),sourceAttributesSHA256:sha(ab),
    cellMeters:64,triangleLimit:TRIANGLE_LIMIT,visualTriangleLimit:visualLimit,
    cells:[],families:{},reviewReasons:{},triangles:0,admittedCells:0,reviewCells:0,
    sourceProjectedArea:0,outputProjectedArea:0,selectedSourceFragments:0,
    limitations:['outer road projection only, not composed contact','foundation and unresolved ownership clipping pending','no default activation or IPA']};
const inc=(dict,k,n=1)=>dict[k]=(dict[k]??0)+n;
await mkdir(dirname(out),{recursive:true});
const stage=await mkdtemp(resolve(dirname(out),'.outer-roads-'));
try{
    await writeFile(resolve(stage,'materials.json'),JSON.stringify(mats));
    const selected=ad.rows.filter(m=>m.expansion==='survey-extension');
    if(selected.length!==29||new Set(selected.map(r=>r.x+','+r.z)).size!==29)throw Error('outer terrain selection');
    for(const mesh of selected){
        const key=mesh.x+','+mesh.z,r=rows.get(key);
        const receipt={x:mesh.x,z:mesh.z,sourceMeshSHA256:mesh.sha256};
        if(!r){report.cells.push({...receipt,status:'review',reason:'source-cell-missing'});report.reviewCells++;inc(report.reviewReasons,'source-cell-missing');continue;}
        if(mesh.continuousSourceDisplacementBound>.12||!mesh.file)throw Error('outer terrain bound');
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
            if(records.length+q.output.length>visualLimit){held='visual-triangle-budget';break}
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
        
        report.triangles+=n;report.admittedCells++;report.selectedSourceFragments+=selected;report.sourceProjectedArea+=sourceArea;report.outputProjectedArea+=outputArea;
        for(const [k,v] of Object.entries(counts))inc(report.families,k,v);
    }

    if(report.cells.length!==29||report.admittedCells+report.reviewCells!==29)throw Error('outer road coverage');
    const raw=Buffer.from(JSON.stringify(report));
    await writeFile(resolve(stage,'outer-roads.json'),raw);
    await writeFile(resolve(stage,'outer-roads.sha256'),sha(raw)+'\n');
    await rename(stage,out);
    console.log(JSON.stringify({...report,cells:report.cells.length}));
    console.log('PRIMARY OUTER ROADS SHA256 '+sha(raw));
}catch(e){await rm(stage,{recursive:true,force:true});throw e}
