// Evidence only, not a physics install or permission to traverse a bridge.
// The source ordinals identify actual visible upper roadway faces. They are
// not inferred from material, elevation, landmark AABBs or nominal road width.
import {createHash} from 'node:crypto';
import {bridgeIDs} from './bridge-contact-source.mjs';
import {splitTriangle,STRIDE} from './static-chunks.mjs';
const sha=value=>createHash('sha256').update(value).digest('hex');
const MAX_SEGMENTS=6000,MAX_CELL_MEMBERSHIPS=60000,MAX_BYTES=8*1024*1024;
const distance=(a,b)=>Math.hypot(...a.map((v,i)=>v-b[i]));
const sub=(a,b)=>a.map((v,i)=>v-b[i]);
const mid=(a,b)=>a.map((v,i)=>(v+b[i])*.5);
const cross=(a,b)=>[a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]];
const dot=(a,b)=>a.reduce((s,v,i)=>s+v*b[i],0);
const close=(a,b,e=1e-6)=>Math.abs(a-b)<=e;
const round=n=>Math.round(n*1e6)/1e6;
const vectorOK=v=>v.length===3&&v.every(n=>Number.isFinite(n)&&Math.abs(n)<=100000);
function readTriangle(row,ordinal){
  if(!Array.isArray(row)||row.length!==11||row[10]!==1||
     !Number.isInteger(row[9])||row[9]<0||row[9]>0xffffff)throw Error('bridge contact source category '+ordinal);
  const tri=[row.slice(0,3),row.slice(3,6),row.slice(6,9)];
  if(!tri.every(vectorOK))throw Error('bridge contact coordinates');
  const normal=cross(sub(tri[1],tri[0]),sub(tri[2],tri[0])),length=Math.hypot(...normal);
  // Source upper face normal can slope. Do not promote vertical, inverted
  // or degenerate geometry into an independent contact candidate.
  if(length<1e-5||normal[1]/length<=1e-6)throw Error('bridge contact upward plane');
  return {ordinal,tri,rgb:row[9],grade:Math.hypot(normal[0],normal[2])/normal[1]};
}
function cornersOf(a,b,width,refs){
  const vertices=[...a.tri,...b.tri];
  if(!Array.isArray(refs)||refs.length!==4||new Set(refs).size!==4||
     refs.some(i=>!Number.isInteger(i)||i<0||i>=6))throw Error('bridge contact corner identity');
  const corners=refs.map(i=>vertices[i]);
  if(corners.some((p,i)=>corners.slice(0,i).some(q=>distance(p,q)<1e-6))||
     vertices.some(p=>!corners.some(q=>distance(p,q)<1e-6)))throw Error('bridge contact paired quad');
  const [origin,across,along,diagonal]=corners;
  const u=sub(along,origin),v=sub(across,origin);
  if(Math.hypot(...u)<.1||Math.hypot(...u)>150||
     !close(Math.hypot(...v),width,1e-5)||
     Math.abs(dot(u,v))>1e-5||
     distance(diagonal,origin.map((n,i)=>n+u[i]+v[i]))>1e-5||
     !close(a.grade,b.grade,1e-6))throw Error('bridge contact authored rectangle');
  return {corners,length:Math.hypot(...u),grade:a.grade};
}
function orderedEdges(segment,direction,lateral){
  const sideSort=(a,b)=>dot(a,lateral)-dot(b,lateral);
  const start=segment.corners.slice(0,2).sort(sideSort),end=segment.corners.slice(2).sort(sideSort);
  if(dot(sub(mid(...end),mid(...start)),direction)<=0||
     !close(distance(...start),segment.width,1e-5)||!close(distance(...end),segment.width,1e-5))
    throw Error('bridge contact longitudinal order');
  return {start,end};
}
function measureSeam(a,b,direction){
  let gap=0,overlap=0,vertical=0,spatial=0;
  for(let i=0;i<2;i++){
    const delta=sub(b[i],a[i]),along=dot(delta,direction);
    gap=Math.max(gap,along);overlap=Math.max(overlap,-along);
    vertical=Math.max(vertical,Math.abs(delta[1]));spatial=Math.max(spatial,Math.hypot(...delta));
  }
  return {gap:round(gap),overlap:round(overlap),vertical:round(vertical),spatial:round(spatial)};
}
function visualFragment(part,rgb){
  // Exact same positions and RGB packing as the visible scenery compiler.
  // Its material/attribute streams are not copied or changed.
  const buf=Buffer.alloc(STRIDE);
  part.tri.forEach((p,i)=>{
    const local=[Math.max(0,Math.min(64,p[0]-part.x*64)),p[1],Math.max(0,Math.min(64,p[2]-part.z*64))];
    local.forEach((n,k)=>buf.writeFloatLE(n,i*16+k*4));
    buf.writeFloatLE(rgb,i*16+12);
  });
  return buf;
}
function visualMatcher(pack){
  if(!pack)return null;
  if(!Buffer.isBuffer(pack.binary)||pack.index?.binarySHA256!==sha(pack.binary))throw Error('bridge contact visual digest mismatch');
  const cells=new Map(),cache=new Map();
  for(const c of pack.index.chunks){
    if(!Number.isSafeInteger(c.offset)||!Number.isSafeInteger(c.bytes)||
       c.offset<0||c.bytes<=0||c.bytes%STRIDE||c.offset+c.bytes>pack.binary.length)
      throw Error('bridge contact invalid visual index');
    const key=c.x+','+c.z;
    const pages=cells.get(key)??[];pages.push(c);cells.set(key,pages);
  }
  return (key,record)=>{
    // Exact record equality including binary winding and float32 positions.
    // One visible fragment may legitimately occur more than once; candidate
    // provenance still retains its unique original ordinal.
    if(!cache.has(key)){
      const pages=cells.get(key);
      if(!pages)throw Error('bridge contact missing visual cell '+key);
      const records=new Set();
      for(const p of pages)for(let i=p.offset;i<p.offset+p.bytes;i+=STRIDE)
        records.add(pack.binary.subarray(i,i+STRIDE).toString('hex'));
      cache.set(key,records);
    }
    if(!cache.get(key).has(record.toString('hex')))throw Error('bridge contact visible fragment mismatch '+key);
  };
}
export function buildBridgeContactEvidence({sourceCount,rows,lookup,provenance,visualPack}){
  if(!Number.isSafeInteger(sourceCount)||sourceCount<=0||sourceCount>1500000||
     !Array.isArray(rows)||!rows.length||rows.length>MAX_SEGMENTS||
     typeof lookup!=='function')throw Error('bridge contact input budget');
  for(const name of ['boroughs.js','city-config.js','nyc-geodata.js']){
    if(!/^[a-f0-9]{64}$/.test(provenance?.[name]??''))throw Error('bridge contact source provenance '+name);
  }
  const grouped=new Map(bridgeIDs.map(id=>[id,[]])),seen=new Set();
  const matcher=visualMatcher(visualPack),cells=new Map();
  let fragments=0;
  for(const row of rows){
    const {id,segment,segments,t0,t1,width,ordinals,cornerRefs}=row??{};
    if(!grouped.has(id)||!Number.isInteger(segments)||segments<12||segments>2000||
       !Number.isInteger(segment)||segment<0||segment>=segments||
       !close(t0,segment/segments,1e-12)||!close(t1,(segment+1)/segments,1e-12)||
       !Number.isFinite(width)||width<10||width>80||!Array.isArray(ordinals)||ordinals.length!==2)
      throw Error('bridge contact source identity');
    const triangles=ordinals.map(ordinal=>{
      if(!Number.isSafeInteger(ordinal)||ordinal<0||ordinal>=sourceCount||seen.has(ordinal))
        throw Error('bridge contact unique source ordinal');
      seen.add(ordinal);return readTriangle(lookup(ordinal),ordinal);
    });
    const shape=cornersOf(...triangles,width,cornerRefs);
    const members=new Set();
    for(const {tri,rgb} of triangles){
      const parts=splitTriangle(tri,64);
      if(!parts.length)throw Error('bridge contact empty visual fragments');
      for(const part of parts){
        const key=part.x+','+part.z,record=visualFragment(part,rgb);
        matcher?.(key,record);
        const count=(cells.get(key)??0)+1;
        if(count>2048||++fragments>MAX_CELL_MEMBERSHIPS)throw Error('bridge contact cell budget');
        cells.set(key,count);members.add(key);
      }
    }
    grouped.get(id).push({segment,segments,width,cornerRefs,...shape,triangles:triangles.map(({ordinal,tri,rgb})=>({ordinal,tri,rgb})),cells:[...members].sort()});
  }
  const bridges=[];
  for(const [id,parts] of grouped){
    parts.sort((a,b)=>a.segment-b.segment);
    if(!parts.length||parts.length!==parts[0].segments||
       parts.some((s,i)=>s.segment!==i||s.segments!==parts.length||s.width!==parts[0].width))
      throw Error('bridge contact incomplete authored span '+id);
    const center=s=>s.corners.reduce((a,p)=>a.map((n,i)=>n+p[i]/4),[0,0,0]);
    const delta=sub(center(parts.at(-1)),center(parts[0])),length=Math.hypot(delta[0],delta[2]);
    if(length<1)throw Error('bridge contact degenerate centerline');
    const direction=[delta[0]/length,0,delta[2]/length],lateral=[-direction[2],0,direction[0]];
    const edges=parts.map(p=>orderedEdges(p,direction,lateral)),seams=[];
    for(let i=1;i<edges.length;i++)seams.push({after:i-1,...measureSeam(edges[i-1].end,edges[i].start,direction)});
    const maxima=Object.fromEntries(['gap','overlap','vertical','spatial'].map(k=>[k,Math.max(...seams.map(s=>s[k]))]));
    // These limits are audit thresholds only; passing a seam is not a
    // collision admission. Ground/ramp/lane ownership still needs proof.
    bridges.push({id,segments:parts.length,width:parts[0].width,
      sourceTriangles:parts.length*2,steepSegments:parts.filter(p=>p.grade>.25).length,maxGrade:round(Math.max(...parts.map(s=>s.grade))),
      seams:seams.length,seamsOver2cm:seams.filter(s=>s.spatial>.02).length,seamMax: maxima,
      start:mid(...edges[0].start),end:mid(...edges.at(-1).end),
      admission:'held-unverified-approach-and-continuity',
      parts:parts.map(({segment,triangles,cells,grade,length,cornerRefs},i)=>({segment,triangles,cells,cornerRefs,grade:round(grade),length:round(length),
        seamAfter:seams[i]??null}))});
  }
  const data={schema:'nyc-bridge-contact-evidence.v1',sourceCount,provenance,
    visualSHA256:visualPack?.index.binarySHA256??null,
    visualParity:visualPack?'exact-fragment-records':'source-only',
    admission:'not-runtime-authority',sourceTriangles:seen.size,fragments,cells:cells.size,bridges};
  const bytes=Buffer.from(JSON.stringify(data)+'\n');
  if(bytes.length>MAX_BYTES)throw Error('bridge contact evidence byte budget');
  const receipt={schema:data.schema,sha256:sha(bytes),bytes:bytes.length,sourceCount,
    sourceTriangles:data.sourceTriangles,fragments,cells:cells.size,
    visualSHA256:data.visualSHA256,visualParity:data.visualParity,admission:data.admission,
    bridges:bridges.map(({parts,...summary})=>summary)};
  return {bytes,receipt,data};
}
export function evidenceFromCapture(capture,provenance,visualPack){
  const flat=capture.triangles;
  if(!Array.isArray(flat)||flat.length%11)throw Error('bridge contact full capture');
  return buildBridgeContactEvidence({sourceCount:flat.length/11,rows:capture.bridgeContacts,
    lookup:i=>flat.slice(i*11,i*11+11),provenance,visualPack});
}


// Independent consumer for the separately published evidence artifact. Rebuild
// the full deterministic receipt from exact candidate source records, then
// require byte equality, including all cell membership and seam diagnostics.
// This does not re-create missing render geometry or grant runtime admission.
export function verifyBridgeContactEvidence(bytes,visualPack){
  const receipt=visualPack?.index?.bridgeContactEvidence;
  if(!Buffer.isBuffer(bytes)||bytes.length>MAX_BYTES||
     receipt?.schema!=='nyc-bridge-contact-evidence.v1'||receipt.sha256!==sha(bytes)||
     receipt.bytes!==bytes.length)throw Error('bridge contact evidence digest mismatch');
  const data=JSON.parse(bytes);
  if(data.schema!==receipt.schema||data.visualParity!=='exact-fragment-records'||
     data.sourceCount!==visualPack.index.sourceCount||!Array.isArray(data.bridges)||
     data.bridges.length!==bridgeIDs.length)throw Error('bridge contact evidence scope mismatch');
  const rows=[],triangles=new Map();
  for(const bridge of data.bridges){
    if(!Array.isArray(bridge.parts)||bridge.parts.length!==bridge.segments||
       rows.length+bridge.parts.length>MAX_SEGMENTS)throw Error('bridge contact evidence span budget');
    for(const part of bridge.parts){
      if(!Array.isArray(part.triangles)||part.triangles.length!==2)throw Error('bridge contact evidence triangle count');
      const ordinals=part.triangles.map(({ordinal,tri,rgb})=>{
        if(triangles.has(ordinal)||!Array.isArray(tri)||tri.length!==3||!tri.every(vectorOK))
          throw Error('bridge contact evidence source record');
        triangles.set(ordinal,[...tri.flat(),rgb,1]);return ordinal;
      });
      rows.push({id:bridge.id,segment:part.segment,segments:bridge.segments,width:bridge.width,
        t0:part.segment/bridge.segments,t1:(part.segment+1)/bridge.segments,ordinals,cornerRefs:part.cornerRefs});
    }
  }
  const rebuilt=buildBridgeContactEvidence({sourceCount:data.sourceCount,rows,lookup:i=>triangles.get(i),
    provenance:data.provenance,visualPack});
  if(!bytes.equals(rebuilt.bytes)||JSON.stringify(receipt)!==JSON.stringify(rebuilt.receipt))
    throw Error('bridge contact evidence deterministic receipt mismatch');
  return rebuilt.receipt;
}
