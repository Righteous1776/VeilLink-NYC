// Regional ground projection from the immutable, independently verified
// terrain pack. Keep the inner 110 cells out of this producer: they have
// a distinct road/foundation/ownership ancestry. No runtime lease is emitted.
import {readFile,open,mkdir,writeFile,rename,mkdtemp,rm,stat} from 'node:fs/promises';
import {resolve,dirname} from 'node:path';
import {createHash} from 'node:crypto';
import {pathToFileURL} from 'node:url';
import {families,parseAdaptive,projectFragment,TRIANGLE_LIMIT} from './v15_curve_road_projection.mjs';
import {regionalCoordinate,REGIONAL_COORDINATE_STEP} from './v15-coordinate-parity.mjs';
import {writeVertexAttributes} from './geometry-attributes.mjs';
import {area} from './v15-adaptive-surface.mjs';

export const TERRAIN_PIN='b57adcaf4f0280e29428e6ae911870b04a5cfd17df6d23ef6fe4439265cfb93d';
export const TERRAIN_VERIFICATION='9f6f1ff343c2cae5cb1c4a7ae10b3ec54433c43c9d21d003bbe05c4611fd9199';
export const STATIC_PIN='9e250ad9df8f09d21c7c22cbdb5fc83332cd85ff83a4140b9b8491c34c2218b6';
export const SCHEMA='nyc-v15-regional-classified-roads.v1';
export const PAGE_LIMIT=16000;
export const VISUAL_LIMIT=262144;
const MAX_MESH_BYTES=8*1024*1024;
const MAX_SOURCE_BYTES=512*1024*1024;
const MAX_SIDECAR_BYTES=512*1024*1024;
const sha=b=>createHash('sha256').update(b).digest('hex');
const require=(ok,label)=>{if(!ok)throw Error(label)};
const increment=(dict,k,n=1)=>dict[k]=(dict[k]??0)+n;
const key=(x,z)=>x+','+z;
const inRegion=(x,z)=>Number.isInteger(x)&&Number.isInteger(z)&&x>=-24&&x<24&&z>=-24&&z<24;
const inherited=(x,z)=>x>=-5&&x<=5&&z>=-5&&z<=4;
const hashOK=v=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);

async function bounded(root,name,limit){
    const path=resolve(root,name),s=await stat(path);
    require(s.isFile()&&s.size>0&&s.size<=limit,'input extent '+name);
    const raw=await readFile(path);
    require(raw.length===s.size,'input changed '+name);
    return raw;
}
async function span(file,offset,size){
    require(Number.isSafeInteger(offset)&&offset>=0&&Number.isInteger(size)&&size>0&&size<=MAX_MESH_BYTES,'mesh span');
    const bytes=Buffer.alloc(size);
    let cursor=0;
    while(cursor<size){
        const r=await file.read(bytes,cursor,size-cursor,offset+cursor);
        require(r.bytesRead>0,'mesh span truncated');
        cursor+=r.bytesRead;
    }
    return bytes;
}
function authenticTerrain(raw,verification){
    require(sha(raw)===TERRAIN_PIN&&sha(verification)===TERRAIN_VERIFICATION,'terrain pins');
    const m=JSON.parse(raw),v=JSON.parse(verification);
    require(m.schema==='nyc-v15-regional-terrain-mesh.v1'&&m.status==='terrain-candidate-not-active'&&
        m.cellMeters===64&&m.sourceSpacingMeters===1&&m.verticalDatum==='NAVD88'&&m.requestedCells===2304&&
        m.geometryCells===2259&&m.inheritedCells===110&&m.indexedSurveyCells===2260&&
        m.runtimeQualifiedCells.length===0&&m.roadQualifiedCells.length===0&&
        v.schema==='nyc-v15-regional-terrain-verification.v1'&&v.status==='terrain-only-verified'&&
        v.sourceMeshSHA256===TERRAIN_PIN&&v.geometryCells===2259&&v.runtimeQualifiedCells.length===0&&
        v.heldCells===1&&v.absentCells===44,'terrain verification receipt');
    require(m.rows.length===m.geometryCells,'terrain row count');
    const rows=new Map();
    let offset=0,old=0,faces=0;
    for(const r of m.rows){
        const id=key(r.x,r.z);
        require(inRegion(r.x,r.z)&&!rows.has(id)&&r.offset===offset&&hashOK(r.sha256)&&
            Number.isInteger(r.vertices)&&r.vertices>0&&r.vertices<=393216&&
            Number.isInteger(r.triangles)&&r.triangles>0&&r.triangles<=TRIANGLE_LIMIT&&
            r.bytes===24+12*(r.vertices+r.triangles)&&r.bytes<=MAX_MESH_BYTES&&
            Number.isInteger(r.sourceQuads)&&r.sourceQuads>0&&r.sourceQuads<=4096&&
            (inherited(r.x,r.z)?r.status==='inherited':r.status==='survey-plane'),'terrain row');
        if(r.status==='inherited')old++;
        offset+=r.bytes;faces+=r.triangles;rows.set(id,r);
    }
    require(offset===m.byteCount&&old===110&&faces===19664746,'terrain span census');
    return {manifest:m,rows};
}
async function original(world){
    const [raw,sb,mb,ab]=await Promise.all([
        bounded(world,'world-static.index.json',64*1024*1024),
        bounded(world,'world-static.bin',MAX_SOURCE_BYTES),
        bounded(world,'world-static.materials.bin',MAX_SIDECAR_BYTES),
        bounded(world,'world-static.attributes.bin',MAX_SIDECAR_BYTES),
    ]);
    const s=JSON.parse(raw);
    require(s.schema==='nyc-native-static.v1'&&s.cellMeters===64&&s.recordBytes===48&&
        s.binarySHA256===STATIC_PIN&&sha(sb)===STATIC_PIN&&s.bytes===sb.length&&s.fragments*48===sb.length&&
        mb.length===s.fragments*2&&ab.length===s.fragments*36&&
        sha(mb)===s.materialProtocol.sha256&&sha(ab)===s.attributeProtocol.sha256,'original pack identity');
    const table=s.materialProtocol.materials;
    require(Array.isArray(table)&&table.length>0&&table.length<=65536&&
        table.every(r=>typeof r.family==='string'&&Number.isInteger(r.legacyRGB)&&r.legacyRGB>=0&&r.legacyRGB<=0xffffff),'original materials');
    const rows=new Map();
    let offset=0;
    for(const row of s.chunks){
        const id=key(row.x,row.z);
        require(Number.isInteger(row.x)&&Number.isInteger(row.z)&&!rows.has(id)&&
            row.offset===offset&&Number.isInteger(row.count)&&row.count>0&&
            row.bytes===row.count*48&&row.offset+row.bytes<=sb.length&&hashOK(row.sha256),'original index span');
        rows.set(id,row);offset+=row.bytes;
    }
    require(offset===sb.length,'original span census');
    return {rows,table,sb,mb,ab,sourceIndexSHA256:sha(raw),materialSHA256:sha(mb),attributeSHA256:sha(ab)};
}
export function classifySource(row,source){
    const {table,sb,mb,ab}=source;
    require(row.offset%48===0&&sha(sb.subarray(row.offset,row.offset+row.bytes))===row.sha256,'original cell digest');
    const first=row.offset/48;
    let cursor=0;
    const selected=[],excluded={};
    for(const run of row.scopeRuns){
        require(Array.isArray(run)&&run.length===2&&typeof run[0]==='string'&&
            Number.isInteger(run[1])&&run[1]>0&&cursor+run[1]<=row.count,'source scope span');
        const [scope,n]=run;
        for(let j=0;j<n;j++,cursor++){
            const id=mb.readUInt16LE((first+cursor)*2),mat=table[id];
            require(mat,'source material id');
            if(scope!=='ground'||!families.has(mat.family)){
                increment(excluded,'scope-or-family');continue;
            }
            const p=[];let uv=true;
            for(let vertex=0;vertex<3;vertex++){
                const o=row.offset+cursor*48+vertex*16;
                const a=(first+cursor)*36+vertex*12;
                const valid=Boolean(ab.readUInt32LE(a)&0x80000000);
                uv=uv&&valid;
                p.push([sb.readFloatLE(o),sb.readFloatLE(o+8),sb.readFloatLE(o+4),
                    valid?ab.readFloatLE(a+4):0,valid?ab.readFloatLE(a+8):0]);
            }
            require(p.every(v=>v.every(Number.isFinite)&&v[0]>=0&&v[0]<=64&&v[1]>=0&&v[1]<=64),'source local vertices');
            if(area(p)<1e-9||p.some(v=>v[2]<-.1||v[2]>.5)){
                increment(excluded,'vertical-raised-or-degenerate');continue;
            }
            if(!uv)for(const v of p){v[3]=0;v[4]=0;}
            selected.push({source:first+cursor,id,uv,points:p,area:area(p),family:mat.family});
        }
    }
    require(cursor===row.count,'source scope coverage');
    return {selected,excluded};
}
export function projectCell(selection,field,x,z){
    const records=[],ledger=[],counts={};
    let contact=0,sourceArea=0,outputArea=0,discarded=0;
    if(!selection.length)return {reason:'no-classified-ground'};
    for(const fragment of selection){
        let p;
        try{p=projectFragment(fragment.points,field,x*64,z*64,regionalCoordinate);}
        catch(e){return {reason:'fragment-coverage',heldSource:fragment.source};}
        const nextContact=contact+(fragment.family==='curb'?0:p.output.length);
        if(nextContact>TRIANGLE_LIMIT)return {reason:'native-triangle-budget',heldSource:fragment.source};
        if(records.length+p.output.length>VISUAL_LIMIT)return {reason:'visual-triangle-budget',heldSource:fragment.source};
        ledger.push({source:fragment.source,first:records.length,count:p.output.length,
            id:fragment.id,uv:fragment.uv,sourceArea:p.sourceArea,outputArea:p.projected});
        for(const tri of p.output)records.push({...tri,id:fragment.id,uv:fragment.uv,source:fragment.source});
        contact=nextContact;sourceArea+=p.sourceArea;outputArea+=p.projected;discarded+=p.discarded;
        increment(counts,fragment.family,p.output.length);
    }
    if(!contact)return {reason:'no-contact-family'};
    if(Math.abs(sourceArea-outputArea)>Math.max(.02,sourceArea*.00002))return {reason:'cell-area-coverage'};
    return {records,ledger,counts,contact,sourceArea,outputArea,discarded};
}

// Pack one cell in the existing native projection page ABI. Each page is
// independently hashed. Emit the original world contact stream as a
// candidate only; the ownership compiler must clip building footprints.
async function emit(stage,row,result,table){
    const {records,ledger,counts,contact,sourceArea,outputArea,discarded}=result;
    const n=records.length,ox=row.x*64,oz=row.z*64,stem=row.x+'_'+row.z;
    const g=Buffer.alloc(n*36),sourceIDs=Buffer.alloc(n*4),relative=Buffer.alloc(n*12);
    const pages=[];
    for(let start=0;start<n;start+=PAGE_LIMIT){
        const count=Math.min(PAGE_LIMIT,n-start),page=pages.length;
        const pageStem=stem+'_p'+page;
        const metal=Buffer.alloc(count*48),material=Buffer.alloc(count*2),attrs=Buffer.alloc(count*36);
        for(let i=0;i<count;i++){
            const q=records[start+i],mat=table[q.id];
            material.writeUInt16LE(q.id,i*2);
            sourceIDs.writeUInt32LE(q.source,(start+i)*4);
            for(let j=0;j<3;j++){
                const [x,y,z,u,v,rel]=q.vertices[j],at=(start+i)*36+j*12,mo=i*48+j*16;
                require([x,y,z,u,v,rel].every(Number.isFinite),'projected finite');
                g.writeFloatLE(x,at);g.writeFloatLE(y,at+4);g.writeFloatLE(z,at+8);
                metal.writeFloatLE(x-ox,mo);metal.writeFloatLE(y,mo+4);metal.writeFloatLE(z-oz,mo+8);
                metal.writeFloatLE(mat.legacyRGB,mo+12);
                relative.writeFloatLE(rel,(start+i)*12+j*4);
                require(Math.fround(metal.readFloatLE(mo)+ox)===x&&
                    Math.fround(metal.readFloatLE(mo+8)+oz)===z,'regional local/world parity');
                writeVertexAttributes(attrs,i*36+j*12,[0,0,0,...q.normal,u,v,1,q.uv?1:0]);
            }
        }
        for(const [ext,b] of [['metal',metal],['mat',material],['uvn',attrs]])await writeFile(resolve(stage,pageStem+'.'+ext),b);
        pages.push({page,stem:pageStem,firstTriangle:start,triangles:count,
            geometrySHA256:sha(metal),materialSHA256:sha(material),attributeSHA256:sha(attrs)});
    }
    const l=Buffer.from(JSON.stringify(ledger));
    for(const [ext,b] of [['tri',g],['source',sourceIDs],['relative',relative],['json',l]])
        await writeFile(resolve(stage,stem+'.'+ext),b);
    return {status:'classified-candidate',triangles:n,sourceTriangles:ledger.length,geometrySHA256:sha(g),pages,
        sourceIDsSHA256:sha(sourceIDs),relativeSHA256:sha(relative),ledgerSHA256:sha(l),
        contactTriangles:contact,sourceProjectedArea:sourceArea,outputProjectedArea:outputArea,
        quantizedSlivers:discarded,families:counts};
}

export async function run(world,terrain,out,sector){
    require(['nw','ne','sw','se'].includes(sector),'sector name');
    const north=sector[0]==='n',west=sector[1]==='w';
    const owns=(x,z)=>(x<0)===west&&(z<0)===north;
    const raw=await bounded(terrain,'regional-mesh.json',16*1024*1024);
    const vr=await bounded(terrain,'verification.json',65536);
    const {manifest,rows}=authenticTerrain(raw,vr);
    const source=await original(world);
    const file=await open(resolve(terrain,'mesh.bin'),'r');
    require((await file.stat()).size===manifest.byteCount,'regional mesh size');
    const report={schema:SCHEMA,status:'candidate-not-active',sector,
        sourceTerrainSHA256:TERRAIN_PIN,sourceTerrainVerificationSHA256:TERRAIN_VERIFICATION,
        sourceStaticSHA256:STATIC_PIN,sourceStaticIndexSHA256:source.sourceIndexSHA256,
        sourceMaterialSHA256:source.materialSHA256,sourceAttributesSHA256:source.attributeSHA256,
        cellMeters:64,coordinateStep:REGIONAL_COORDINATE_STEP,triangleLimit:TRIANGLE_LIMIT,
        visualTriangleLimit:VISUAL_LIMIT,cells:[],families:{},reviewReasons:{},
        triangles:0,admittedCells:0,reviewCells:0,sourceProjectedArea:0,outputProjectedArea:0,selectedSourceFragments:0,
        runtimeQualifiedCells:[],limitations:['regional source ground layers only','foundation/ownership clipping pending','no runtime activation or IPA']};
    await mkdir(dirname(out),{recursive:true});
    const stage=await mkdtemp(resolve(dirname(out),'.regional-roads-'));
    try{
        await writeFile(resolve(stage,'materials.json'),JSON.stringify(source.table));
        for(let z=-24;z<24;z++)for(let x=-24;x<24;x++){
            if(!owns(x,z))continue;
            const id=key(x,z),mesh=rows.get(id),row=source.rows.get(id);
            const receipt={x,z,sourceMeshSHA256:mesh?.sha256??null,
                sourceCellSHA256:row?.sha256??null};
            function hold(reason,extra={}){
                report.reviewCells++;increment(report.reviewReasons,reason);
                report.cells.push({...receipt,status:'review',reason,...extra});
            }
            if(inherited(x,z)){hold('inherited-world-excluded');continue;}
            if(!mesh){hold('terrain-unavailable');continue;}
            if(!row){hold('source-cell-missing');continue;}
            const selection=classifySource(row,source);
            if(!selection.selected.length){hold('no-classified-ground',{excluded:selection.excluded});continue;}
            const bytes=await span(file,mesh.offset,mesh.bytes);
            require(sha(bytes)===mesh.sha256,'regional terrain cell digest');
            const field=parseAdaptive(bytes,mesh,mesh.sourceQuads);
            const result=projectCell(selection.selected,field,x,z);
            if(result.reason){hold(result.reason,{selectedSourceFragments:selection.selected.length,
                heldSource:result.heldSource??null,excluded:selection.excluded});continue;}
            const emitted=await emit(stage,row,result,source.table);
            report.cells.push({...receipt,...emitted,excluded:selection.excluded});
            report.triangles+=emitted.triangles;report.admittedCells++;
            report.selectedSourceFragments+=emitted.sourceTriangles;
            report.sourceProjectedArea+=emitted.sourceProjectedArea;report.outputProjectedArea+=emitted.outputProjectedArea;
            for(const [k,v] of Object.entries(emitted.families))increment(report.families,k,v);
        }
        require(report.cells.length===576&&report.admittedCells+report.reviewCells===576,'sector census');
        const result=Buffer.from(JSON.stringify(report));
        await writeFile(resolve(stage,'regional-roads.json'),result);
        await writeFile(resolve(stage,'regional-roads.sha256'),sha(result)+'\n');
        await rename(stage,out);
        console.log('REGIONAL_ROADS_SHA256 '+sector+' '+sha(result));
        console.log(JSON.stringify({...report,cells:report.cells.length}));
    }catch(e){await rm(stage,{recursive:true,force:true});throw e;}
    finally{await file.close();}
}
if(process.argv[1]&&import.meta.url===pathToFileURL(resolve(process.argv[1])).href){
    const [world,terrain,out,sector]=process.argv.slice(2);
    if(!sector)throw Error('WORLD TERRAIN OUT SECTOR');
    await run(resolve(world),resolve(terrain),resolve(out),sector);
}
