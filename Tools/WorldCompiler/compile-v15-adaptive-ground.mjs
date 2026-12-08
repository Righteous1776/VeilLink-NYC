// Reuse the verified pilot and original static pack; preserve original
// material, relative elevation and UV. Emit the existing paired renderer ABI.
import {readFile,mkdir,writeFile} from 'node:fs/promises';
import {resolve} from 'node:path';
import {createHash} from 'node:crypto';
import {adaptive,FaceIndex,area,clip,sourceHeight} from './v15-adaptive-surface.mjs';
import {writeVertexAttributes} from './geometry-attributes.mjs';
import {pilotCoordinate} from './v15-coordinate-parity.mjs';
const sha=b=>createHash('sha256').update(b).digest('hex');
const [dem,world,dense,out]=process.argv.slice(2).map(p=>resolve(p));
if(!dem||!world||!dense||!out||new Set([dem,world,dense,out]).size!==4)throw Error('DEM WORLD DENSE OUT required');
const read=(r,n)=>readFile(resolve(r,n));
const json=async(r,n)=>JSON.parse(await read(r,n));
const [di,db,receipt,si,sb,mb,ab,baseline]=await Promise.all([
    json(dem,'index.json'),read(dem,'height.bin'),json(dem,'source-receipt.json'),
    json(world,'world-static.index.json'),read(world,'world-static.bin'),
    read(world,'world-static.materials.bin'),read(world,'world-static.attributes.bin'),
    json(dense,'alignment-index.json')
]);
const STATIC='9e250ad9df8f09d21c7c22cbdb5fc83332cd85ff83a4140b9b8491c34c2218b6';
const LATTICE='ecab5f8625b793b8dbb7d695bd2d11b3d30ff03a49ee9d4704e6357f572a6386';
if(di.format!=='NYCELEV-PACK1'||di.verticalDatum!=='NAVD88'||di.spacing!==1||di.tiles.length!==256||di.byteCount!==db.length||receipt.mosaicSamplesSHA256!==LATTICE)throw Error('wrong elevation');
if(si.schema!=='nyc-native-static.v1'||si.cellMeters!==64||si.recordBytes!==48||si.bytes!==sb.length||si.binarySHA256!==STATIC||sha(sb)!==STATIC||sha(mb)!==si.materialProtocol.sha256||sha(ab)!==si.attributeProtocol.sha256||mb.length!==si.fragments*2||ab.length!==si.fragments*36)throw Error('wrong static');
if(baseline.sourceStaticSHA256!==STATIC||baseline.sourceLatticeSHA256!==LATTICE||baseline.triangles!==9769093)throw Error('wrong dense reference');
const heights=new Map();
let offset=0;
for(const r of di.tiles){
    const b=db.subarray(r.offset,r.offset+r.length),key=r.x+','+r.z;
    if(r.offset!==offset||r.length!==16924||sha(b)!==r.sha256||b.toString('ascii',0,8)!=='NYCELEV1'||b.readInt32LE(8)!==r.x||b.readInt32LE(12)!==r.z||b.readUInt32LE(16)!==1||b.readUInt32LE(20)!==65||heights.has(key))throw Error('elevation record');
    const h=Float64Array.from({length:4225},(_,i)=>b.readInt32LE(24+i*4)/100);
    if(h.some(v=>Math.abs(v)>10000))throw Error('missing pilot');
    heights.set(key,h);
    offset+=r.length;
}
if(offset!==db.length)throw Error('elevation span');
const mats=si.materialProtocol.materials,allowed=new Set(['road-surface','sidewalk','curb','park-paving','park-lawn']);
const baselineCells=new Map(baseline.tiles.map(r=>[r.x+','+r.z,r])),tolerance=.04;
const report={
    schema:'nyc-v15-draped-ground-candidate.v1',status:'candidate-not-active',
    verticalDatum:'NAVD88',spacingMeters:1,geometryRecordBytes:36,
    metalRecordBytes:48,metalAttributeRecordBytes:36,pageTriangleLimit:16000,
    physicsCellLimit:131072,sourceWorldArtifact:16063494903,sourceElevationArtifact:16132741457,
    sourceStaticSHA256:STATIC,sourceLatticeSHA256:LATTICE,sourceMassingSHA256:baseline.sourceMassingSHA256,
    adaptiveToleranceMeters:tolerance,denseTriangles:baseline.triangles,
    tiles:[],families:{},unresolved:{nonGround:0,verticalOrDegenerate:0,quantizedSlivers:0},
    sourceProjectedArea:0,outputProjectedArea:0,triangles:0,terrainFaces:0,maximumCertifiedError:0
};
await mkdir(out,{recursive:false});
for(const row of si.chunks){
    const key=row.x+','+row.z,h=heights.get(key);
    if(!h)continue;
    const reference=baselineCells.get(key);
    if(!reference)throw Error('missing dense reference');
    if(row.offset%48||row.bytes!==row.count*48||sha(sb.subarray(row.offset,row.offset+row.bytes))!==row.sha256)throw Error('source cell checksum');
    const mesh=adaptive(h,{tolerance,maxLeaf:16}),spatial=new FaceIndex(mesh.faces);
    const ox=row.x*64,oz=row.z*64,first=row.offset/48;
    let sourceCount=0,areaIn=0,areaOut=0,maxSampleError=0;
    const records=[];
    for(let i=0;i<row.count;i++){
        const id=mb.readUInt16LE((first+i)*2),mat=mats[id];
        if(!mat||!allowed.has(mat.family)){report.unresolved.nonGround++;continue}
        const p=[];let uv=true;
        for(let j=0;j<3;j++){
            const o=row.offset+i*48+j*16,a=(first+i)*36+j*12,valid=Boolean(ab.readUInt32LE(a)&0x80000000);
            uv=uv&&valid;
            p.push([sb.readFloatLE(o),sb.readFloatLE(o+8),sb.readFloatLE(o+4),valid?ab.readFloatLE(a+4):0,valid?ab.readFloatLE(a+8):0]);
        }
        if(p.some(v=>!v.every(Number.isFinite)))throw Error('source geometry');
        const sourceArea=area(p);
        if(sourceArea<1e-9||p.some(v=>v[2]<-.1||v[2]>.5)){report.unresolved.verticalOrDegenerate++;continue}
        sourceCount++;areaIn+=sourceArea;
        let fragmentArea=0;
        for(const faceID of spatial.query(p)){
            const poly=clip(p,mesh.faces[faceID]);
            for(let j=1;j+1<poly.length;j++){
                const q=[poly[0],poly[j],poly[j+1]];
                if(area(q)<1e-10)continue;
                const v=q.map(a=>{
                    const X=pilotCoordinate(a[0]+ox),Z=pilotCoordinate(a[1]+oz),x=X-ox,z=Z-oz;
                    const ground=spatial.height(x,z),exact=sourceHeight(h,x,z);
                    maxSampleError=Math.max(maxSampleError,Math.abs(ground-exact));
                    return [X,Math.fround(ground+a[2]),Z,uv?a[3]:0,uv?a[4]:0];
                });
                const a=v[0],b=v[1],c=v[2];
                const u=[b[0]-a[0],b[1]-a[1],b[2]-a[2]],w=[c[0]-a[0],c[1]-a[1],c[2]-a[2]];
                let normal=[u[1]*w[2]-u[2]*w[1],u[2]*w[0]-u[0]*w[2],u[0]*w[1]-u[1]*w[0]];
                if(Math.abs(normal[1])<=1e-9){report.unresolved.quantizedSlivers++;continue}
                if(normal[1]<0){[v[1],v[2]]=[v[2],v[1]];normal=normal.map(n=>-n)}
                fragmentArea+=normal[1]/2;
                const len=Math.hypot(...normal);
                normal=normal.map(n=>n/len);
                records.push({v,normal,id,uv});
                report.families[mat.family]=(report.families[mat.family]??0)+1;
                if(records.length>131072)throw Error('adaptive cell budget');
            }
        }
        if(Math.abs(fragmentArea-sourceArea)>Math.max(.002,sourceArea*.0001))throw Error('source coverage '+key+' '+i);
        areaOut+=fragmentArea;
    }
    if(sourceCount!==reference.sourceTriangles||Math.abs(areaIn-areaOut)>Math.max(.02,areaIn*.00001)||maxSampleError>tolerance+1e-7)throw Error('adaptive cell certificate '+key);
    const count=records.length;
    if(!count)throw Error('empty cell');
    const g=Buffer.alloc(count*36),pages=[];
    for(let start=0;start<count;start+=16000){
        const n=Math.min(16000,count-start),page=pages.length,stem=row.x+'_'+row.z+'_p'+page;
        const metal=Buffer.alloc(n*48),material=Buffer.alloc(n*2),attrs=Buffer.alloc(n*36);
        for(let i=0;i<n;i++){
            const r=records[start+i];
            material.writeUInt16LE(r.id,i*2);
            for(let j=0;j<3;j++){
                const [x,y,z,u,v]=r.v[j],at=(start+i)*36+j*12,mo=i*48+j*16;
                g.writeFloatLE(x,at);g.writeFloatLE(y,at+4);g.writeFloatLE(z,at+8);
                metal.writeFloatLE(x-ox,mo);metal.writeFloatLE(y,mo+4);metal.writeFloatLE(z-oz,mo+8);metal.writeFloatLE(mats[r.id].legacyRGB,mo+12);
                if(Math.fround(metal.readFloatLE(mo)+ox)!==x||Math.fround(metal.readFloatLE(mo+8)+oz)!==z)throw Error('Float32 parity');
                writeVertexAttributes(attrs,i*36+j*12,[0,0,0,...r.normal,u,v,1,r.uv?1:0]);
            }
        }
        await writeFile(resolve(out,stem+'.metal'),metal);
        await writeFile(resolve(out,stem+'.mat'),material);
        await writeFile(resolve(out,stem+'.uvn'),attrs);
        pages.push({page,stem,firstTriangle:start,triangles:n,geometrySHA256:sha(metal),materialSHA256:sha(material),attributeSHA256:sha(attrs)});
    }
    await writeFile(resolve(out,row.x+'_'+row.z+'.tri'),g);
    report.tiles.push({x:row.x,z:row.z,triangles:count,sourceTriangles:sourceCount,geometrySHA256:sha(g),pages,terrainFaces:mesh.faces.length,leaves:mesh.leaves,certifiedError:mesh.maximumError,vertexError:maxSampleError,projectedAreaLoss:areaIn-areaOut});
    report.triangles+=count;report.sourceProjectedArea+=areaIn;report.outputProjectedArea+=areaOut;
    report.terrainFaces+=mesh.faces.length;
    report.maximumCertifiedError=Math.max(report.maximumCertifiedError,mesh.maximumError,maxSampleError);
}
if(report.tiles.length!==256||Math.abs(report.sourceProjectedArea-baseline.sourceProjectedArea)>.01||report.triangles>=baseline.triangles)throw Error('regional result does not reduce verified baseline');
await writeFile(resolve(out,'materials.json'),JSON.stringify(mats));
await writeFile(resolve(out,'alignment-index.json'),JSON.stringify(report));
console.log(JSON.stringify({...report,tiles:report.tiles.length,reduction:1-report.triangles/report.denseTriangles}));
