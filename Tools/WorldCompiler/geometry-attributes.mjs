import {createHash} from 'node:crypto';
import {validateSidecarDigestCatalog,sidecarDigest} from './sidecar-digests.mjs';
const digest=b=>createHash('sha256').update(b).digest('hex');
export const ATTRIBUTE_SCHEMA='nyc-native-static-attributes.v1',VERTEX_BYTES=12,FRAGMENT_BYTES=36;
// Capture transformed vertex attributes. Missing normals/UVs are explicit;
// source UV values are not clamped into [0,1].
export function createAttributeCapture(THREE){
 const values=[],normalMatrix=new THREE.Matrix3(),normal=new THREE.Vector3();
 return {values,begin(world){normalMatrix.getNormalMatrix(world);},
  vertex(g,index){
   const n=g.attributes.normal,uv=g.attributes.uv;
   let nx=0,ny=0,nz=0,u=0,v=0,flags=0;
   if(n){
    normal.fromBufferAttribute(n,index).applyNormalMatrix(normalMatrix);
    if([normal.x,normal.y,normal.z].every(Number.isFinite)&&normal.lengthSq()>1e-8){
     nx=normal.x;ny=normal.y;nz=normal.z;flags|=1;
    }
   }
   if(uv){
    const a=uv.getX(index),b=uv.getY(index);
    if(Number.isFinite(a)&&Number.isFinite(b)&&Math.abs(a)<=1e6&&Math.abs(b)<=1e6){u=a;v=b;flags|=2;}
   }
   values.push(nx,ny,nz,u,v,flags);
  }
 };
}
// Keep UVs through the original borough collector's build-only merge. Its
// normal generation and geometry remain intact; use a finite sentinel for
// absent UVs so merged attributes have a uniform format.
export function injectBoroughUV(source){
 const anchor="    for (const key of Object.keys(g.attributes)) if (key !== 'position' && key !== 'normal') g.deleteAttribute(key);";
 if(source.split(anchor).length!==2)throw Error('borough UV hook anchor');
 return source.replace(anchor,`    for (const key of Object.keys(g.attributes)) if (key !== 'position' && key !== 'normal' && key !== 'uv') g.deleteAttribute(key);
    const nativeUV = g.attributes.uv;
    const nativeUVValues = new Float32Array(g.attributes.position.count*2);
    for (let j=0;j<g.attributes.position.count;j++) {
      nativeUVValues[j*2]=nativeUV?nativeUV.getX(j):-1e20;
      nativeUVValues[j*2+1]=nativeUV?nativeUV.getY(j):-1e20;
    }
    g.setAttribute('uv', new THREE.Float32BufferAttribute(nativeUVValues,2));`);
}
export function validateCaptureAttributes(attrs,count){
 if(!Array.isArray(attrs)||attrs.length!==count*18)throw Error('invalid source vertex attribute count');
 for(let i=0;i<attrs.length;i+=6){
  const [x,y,z,u,v,flags]=attrs.slice(i,i+6);
  if(![x,y,z,u,v].every(Number.isFinite)||![0,1,2,3].includes(flags)||
    Math.max(Math.abs(x),Math.abs(y),Math.abs(z))>1.00001||
    Math.max(Math.abs(u),Math.abs(v))>1e6||
    (!(flags&1)&&(x!==0||y!==0||z!==0))||(!(flags&2)&&(u!==0||v!==0)))throw Error('invalid captured attributes');
 }
}
// Interpolate raw normal vectors, not normalized directions, at clipped edges.
// Attribute flags are represented as independent 0/1 scalars during clipping.
export function extendTriangle(tri,attrs,triangleIndex){
 const start=triangleIndex*18;
 return tri.map((p,j)=>{
  const [nx,ny,nz,u,v,flags]=attrs.slice(start+j*6,start+j*6+6);
  return [...p,nx,ny,nz,u,v,flags&1,(flags>>1)&1];
 });
}
export function writeVertexAttributes(buffer,offset,v){
 const snorm=x=>(Math.round(Math.max(-1,Math.min(1,x))*511)&1023);
 const normalBits=(snorm(v[3])|(snorm(v[4])<<10)|(snorm(v[5])<<20))>>>0;
 const nValid=v[8]>=.999999&&normalBits!==0,uvValid=v[9]>=.999999;
 const packed=(((nValid?normalBits:0)>>>0) | (nValid?0x40000000:0) | (uvValid?0x80000000:0))>>>0;
 buffer.writeUInt32LE(packed,offset);
 buffer.writeFloatLE(uvValid?v[6]:0,offset+4);buffer.writeFloatLE(uvValid?v[7]:0,offset+8);
}
export function attachAttributeIndex(index,binary){
 if(binary.length!==index.fragments*FRAGMENT_BYTES)throw Error('attribute fragment count');
 index.attributeProtocol={schema:ATTRIBUTE_SCHEMA,vertexBytes:VERTEX_BYTES,recordBytes:FRAGMENT_BYTES,bytes:binary.length,sha256:digest(binary)};
}
export function verifyAttributePack(index,binary){
 const p=index.attributeProtocol;
 if(!p||p.schema!==ATTRIBUTE_SCHEMA||p.vertexBytes!==VERTEX_BYTES||p.recordBytes!==FRAGMENT_BYTES||p.bytes!==binary.length||p.bytes!==index.fragments*FRAGMENT_BYTES||digest(binary)!==p.sha256)throw Error('attribute sidecar mismatch');
 validateSidecarDigestCatalog(index);
 let normals=0,uvs=0;
 for(const c of index.chunks){
  const start=c.offset/48*FRAGMENT_BYTES,end=start+c.count*FRAGMENT_BYTES;
  if(digest(binary.subarray(start,end))!==sidecarDigest(index,c,'attribute'))throw Error('attribute cell checksum');
  for(let o=start;o<end;o+=VERTEX_BYTES){
   const n=binary.readUInt32LE(o),u=binary.readFloatLE(o+4),v=binary.readFloatLE(o+8);
   const hasNormal=Boolean(n&0x40000000),hasUV=Boolean(n&0x80000000);
   const q=[n&1023,(n>>>10)&1023,(n>>>20)&1023];
   if(!Number.isFinite(u)||!Number.isFinite(v)||Math.abs(u)>1e6||Math.abs(v)>1e6||
      q.includes(512)||(!hasNormal&&q.some(Boolean))||(hasNormal&&!q.some(Boolean))||(!hasUV&&(u!==0||v!==0)))throw Error('invalid vertex attribute');
   normals+=Number(hasNormal);uvs+=Number(hasUV);
  }
 }
 if(normals===0||uvs===0)throw Error('empty original normals or UV coverage');
 return {normals,uvs,vertices:index.fragments*3,bytes:binary.length};
}
