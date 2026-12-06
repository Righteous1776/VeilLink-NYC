import {createHash} from 'node:crypto';
import {validateMaterials,attachMaterialIndex} from './material-protocol.mjs';
import {addScopeRun} from './landmark-restoration.mjs';
import {validateCaptureAttributes,extendTriangle,writeVertexAttributes,attachAttributeIndex,FRAGMENT_BYTES,VERTEX_BYTES} from './geometry-attributes.mjs';
export const CELL=64, STRIDE=48;
// Match Python capture and V8PackKind.maxSourceCount; only scenery gains
// headroom for measured full-detail fence geometry. Cell/byte caps unchanged.
export const sourceTriangleLimit=kind=>kind==='scenery'?1_500_000:kind==='street'?2_000_000:1_000_000;
const sha=b=>createHash('sha256').update(b).digest('hex');
const MAX_CELL_RECORDS=Math.floor(1_048_576/STRIDE);
// Grow packed cell slabs geometrically instead of allocating one Buffer
// object per fragment/sidecar. Every published byte is explicitly written.
function reserveCellRecord(target,hasMaterials,hasAttributes){
  const i=target.count;
  if(i>=MAX_CELL_RECORDS)throw Error('static cell too large '+target.x+','+target.z);
  if(i===target.capacity){
    const capacity=Math.min(MAX_CELL_RECORDS,Math.max(1,target.capacity*2));
    const grow=(previous,stride)=>{
      const next=Buffer.alloc(capacity*stride);
      previous?.copy(next,0,0,i*stride);
      return next;
    };
    target.geometry=grow(target.geometry,STRIDE);
    if(hasMaterials)target.material=grow(target.material,2);
    if(hasAttributes)target.attribute=grow(target.attribute,FRAGMENT_BYTES);
    target.capacity=capacity;
  }
  target.count++;
  return i;
}
function clip(poly,axis,bound,sign){
  const out=[];
  for(let i=0;i<poly.length;i++){
    const a=poly[i],b=poly[(i+1)%poly.length];
    const da=(a[axis]-bound)*sign,db=(b[axis]-bound)*sign;
    if(da>=0)out.push(a);
    if((da>=0)!==(db>=0)){
      const t=da/(da-db),v=a.map((n,j)=>n+(b[j]-n)*t);v[axis]=bound;out.push(v);
    }
  }
  return out;
}
function area(a,b,c){
  const u=b.map((n,i)=>n-a[i]),v=c.map((n,i)=>n-a[i]);
  return Math.hypot(u[1]*v[2]-u[2]*v[1],u[2]*v[0]-u[0]*v[2],u[0]*v[1]-u[1]*v[0])/2;
}
export function splitTriangle(tri,cell=CELL){
  if(cell!==64&&cell!==256)throw Error('unsupported cell size');
  if(tri.length!==3||tri.some(v=>(v.length!==3&&v.length!==10)||v.some(n=>!Number.isFinite(n)||Math.abs(n)>1e6)||v.length!==tri[0].length))throw Error('invalid triangle');
  const originalArea=area(...tri);
  if(originalArea<1e-10)return [];
  const out=[];
  for(let x=Math.floor(Math.min(...tri.map(p=>p[0]))/cell);x<=Math.floor(Math.max(...tri.map(p=>p[0]))/cell);x++){
    const xp=clip(clip(tri,0,x*cell,1),0,(x+1)*cell,-1);
    if(xp.length<3)continue;
    for(let z=Math.floor(Math.min(...xp.map(p=>p[2]))/cell);z<=Math.floor(Math.max(...xp.map(p=>p[2]))/cell);z++){
      const p=clip(clip(xp,2,z*cell,1),2,(z+1)*cell,-1);
      for(let j=1;j+1<p.length;j++){
        const t=[p[0],p[j],p[j+1]];
        if(area(...t)>1e-10)out.push({x,z,tri:t});
      }
    }
  }
  const covered=out.reduce((s,p)=>s+area(...p.tri),0);
  if(Math.abs(covered-originalArea)>Math.max(1e-7,originalArea*1e-8))throw Error('triangle area not preserved');
  return out;
}
// Diagnostic-only pass: count every clipped fragment, without allocating
// geometry buffers or publishing an incomplete pack. Reuse exact clip path.
export function auditStaticCellDensity(capture,cell=CELL,maxTriangles=1_000_000){
  const flat=capture.triangles,attrs=capture.vertexAttributes;
  if(!Array.isArray(flat)||flat.length%11||flat.length/11>maxTriangles)throw Error('invalid static capture');
  if(attrs!==undefined)validateCaptureAttributes(attrs,flat.length/11);
  const cells=new Map();let fragments=0,degenerate=0;
  for(let i=0;i<flat.length;i+=11){
    const tri=[flat.slice(i,i+3),flat.slice(i+3,i+6),flat.slice(i+6,i+9)];
    const parts=splitTriangle(attrs===undefined?tri:extendTriangle(tri,attrs,i/11),cell);
    if(!parts.length)degenerate++;
    for(const {x,z} of parts){
      const key=x+','+z;let row=cells.get(key);
      if(!row){
        if(cells.size>=500_000)throw Error('density audit cell limit');
        row={x,z,count:0};cells.set(key,row);
      }
      row.count++;fragments++;
    }
  }
  const ranked=[...cells.values()].sort((a,b)=>b.count-a.count||a.x-b.x||a.z-b.z);
  const oversized=ranked.filter(r=>r.count>MAX_CELL_RECORDS);
  const top=ranked.slice(0,16).map(r=>({...r,geometryBytes:r.count*STRIDE,
    minimumPages:Math.ceil(r.count/MAX_CELL_RECORDS),
    decodedBytes:r.count*(STRIDE+(capture.triangleMaterialIDs===undefined?0:2)+(attrs===undefined?0:FRAGMENT_BYTES))}));
  return {cellMeters:cell,recordBytes:STRIDE,maxCellRecords:MAX_CELL_RECORDS,sourceCount:flat.length/11,
    fragments,degenerate,cells:cells.size,oversizedCells:oversized.length,
    minimumExtraPages:oversized.reduce((s,r)=>s+Math.ceil(r.count/MAX_CELL_RECORDS)-1,0),top};
}
export function buildStaticPack(capture,provenance,cell=CELL,maxTriangles=1_000_000,allowGroundOnly=false,maxPages=1){
  if(maxPages!==1&&maxPages!==2)throw Error('invalid static page policy');
  const flat=capture.triangles;
  if(!Array.isArray(flat)||flat.length%11||flat.length/11>maxTriangles)throw Error('invalid static capture');
  const ids=capture.triangleMaterialIDs,materials=capture.materials,hasMaterials=ids!==undefined||materials!==undefined;
  if(hasMaterials){
    validateMaterials(materials);
    if(!Array.isArray(ids)||ids.length!==flat.length/11||ids.some(id=>!Number.isInteger(id)||id<0||id>=materials.length))throw Error('invalid source material IDs');
  }
  const attrs=capture.vertexAttributes,hasAttributes=attrs!==undefined;
  if(hasAttributes)validateCaptureAttributes(attrs,flat.length/11);
  const scopes=capture.triangleScopes,hasScopes=scopes!==undefined,scopeSource={};
  if(hasScopes&&(!Array.isArray(scopes)||scopes.length!==flat.length/11||scopes.some(s=>typeof s!=='string'||!/^[-a-z0-9]+$/.test(s))))throw Error('invalid source scopes');
  const cells=new Map();let fragments=0,degenerate=0;
  const counts={landmark:0,ground:0};
  for(let i=0;i<flat.length;i+=11){
    const tri=[flat.slice(i,i+3),flat.slice(i+3,i+6),flat.slice(i+6,i+9)];
    const rgb=flat[i+9],category=flat[i+10];
    if(!Number.isInteger(rgb)||rgb<0||rgb>0xffffff||![1,2].includes(category))throw Error('invalid static material');
    const materialID=hasMaterials?ids[i/11]:0;
    if(hasMaterials&&materials[materialID].legacyRGB!==rgb)throw Error('source material RGB mismatch');
    const scope=hasScopes?scopes[i/11]:null;
    const row=hasScopes?(scopeSource[scope]??(scopeSource[scope]={sourceTriangles:0,degenerate:0,nonDegenerate:0,fragments:0})):null;
    if(row)row.sourceTriangles++;
    const parts=splitTriangle(hasAttributes?extendTriangle(tri,attrs,i/11):tri,cell);
    if(!parts.length){degenerate++;if(row)row.degenerate++;continue;}
    if(row){row.nonDegenerate++;row.fragments+=parts.length;}
    counts[category===1?'landmark':'ground']++;
    for(const part of parts){
      const key=part.x+','+part.z;
      if(!cells.has(key))cells.set(key,[]);
      const pages=cells.get(key);
      if(!pages.length||pages[pages.length-1].count===MAX_CELL_RECORDS){
        if(pages.length>=maxPages)throw Error('static cell too large '+part.x+','+part.z);
        pages.push({x:part.x,z:part.z,page:pages.length,count:0,capacity:0,scopeRuns:[]});
      }
      const target=pages[pages.length-1],record=reserveCellRecord(target,hasMaterials,hasAttributes),base=record*STRIDE;
      part.tri.forEach((v,j)=>{
        const local=[Math.max(0,Math.min(cell,v[0]-part.x*cell)),v[1],Math.max(0,Math.min(cell,v[2]-part.z*cell))];
        local.forEach((n,k)=>target.geometry.writeFloatLE(n,base+j*16+k*4));
        target.geometry.writeFloatLE(rgb,base+j*16+12);
      });
      if(hasScopes)addScopeRun(target.scopeRuns,scope);
      if(hasMaterials)target.material.writeUInt16LE(materialID,record*2);
      if(hasAttributes){
        part.tri.forEach((v,j)=>writeVertexAttributes(target.attribute,record*FRAGMENT_BYTES+j*VERTEX_BYTES,v));
      }
      fragments++;
    }
  }
  if((!allowGroundOnly&&!counts.landmark)||!counts.ground)throw Error('missing static geometry category');
  const chunks=[],buffers=[],materialBuffers=[],attributeBuffers=[];let offset=0;
  for(const cell of [...cells.values()].flat().sort((a,b)=>a.x-b.x||a.z-b.z||a.page-b.page)){
    const buf=cell.geometry.subarray(0,cell.count*STRIDE);
    if(buf.length>1_048_576)throw Error('static cell too large '+cell.x+','+cell.z);
    const entry={x:cell.x,z:cell.z,offset,bytes:buf.length,count:cell.count,sha256:sha(buf)};
    if(maxPages===2)entry.page=cell.page;
    if(hasMaterials){
      const m=cell.material.subarray(0,cell.count*2);
      entry.materialSHA256=sha(m);materialBuffers.push(m);
    }
    if(hasAttributes){
      const a=cell.attribute.subarray(0,cell.count*FRAGMENT_BYTES);entry.attributeSHA256=sha(a);attributeBuffers.push(a);
    }
    if(hasScopes)entry.scopeRuns=cell.scopeRuns;
    chunks.push(entry);
    buffers.push(buf);offset+=buf.length;
  }
  const binary=Buffer.concat(buffers);
  const index={schema:'nyc-native-static.v1',cellMeters:cell,recordBytes:STRIDE,
    sourceCount:flat.length/11,counts,degenerate,fragments,bytes:binary.length,binarySHA256:sha(binary),sourceProvenance:provenance,chunks};
  const materialBinary=hasMaterials?Buffer.concat(materialBuffers):null;
  if(hasMaterials)attachMaterialIndex(index,materials,materialBinary);
  const attributeBinary=hasAttributes?Buffer.concat(attributeBuffers):null;
  if(hasAttributes)attachAttributeIndex(index,attributeBinary);
  if(hasScopes)index.landmarkCoverage={schema:'nyc-landmark-coverage.v1',source:scopeSource};
  return {binary,index,materialBinary,attributeBinary};
}
