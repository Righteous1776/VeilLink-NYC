// Classified virtual ground projection. A single shared terrain mesh is
// authoritative for road, sidewalk, curb-top and park elevations. Original
// relative Y, UV and material are interpolated through source clipping.
// Never interpret unclassified structures as at-grade roads.
import {area,cross,clip,affine,bounds} from './v15-adaptive-surface.mjs';
import {pilotCoordinate} from './v15-coordinate-parity.mjs';
export const families=new Set(['road-surface','sidewalk','curb','park-paving','park-lawn']);
export const TRIANGLE_LIMIT=131072;
export class CurveIndex{
    constructor(faces){
        this.faces=faces;
        this.bins=Array.from({length:4096},()=>[]);
        for(let i=0;i<faces.length;i++){
            const f=faces[i], [a,b,c,d]=bounds(f);
            if(cross(...f)>=0||a<0||b<0||c>64||d>64)throw Error('curve face');
            for(let z=Math.max(0,Math.floor(b));z<=Math.min(63,Math.floor(d));z++){
                for(let x=Math.max(0,Math.floor(a));x<=Math.min(63,Math.floor(c));x++)this.bins[z*64+x].push(i);
            }
        }
        this.cache=new Map();
    }
    query(p){
        const [a,b,c,d]=bounds(p),ids=new Set();
        for(let z=Math.max(0,Math.floor(b));z<=Math.min(63,Math.floor(d));z++){
            for(let x=Math.max(0,Math.floor(a));x<=Math.min(63,Math.floor(c));x++){
                for(const i of this.bins[z*64+x])ids.add(i);
            }
        }
        return Array.from(ids).sort((a,b)=>a-b);
    }
    height(x,z){
        if(x<0||x>64||z<0||z>64)throw Error('curve query extent');
        const key=Math.round(z*16384)*1048577+Math.round(x*16384);
        if(this.cache.has(key))return this.cache.get(key);
        const b=this.bins[Math.min(63,Math.floor(z))*64+Math.min(63,Math.floor(x))];
        for(const i of b){
            const f=this.faces[i];
            if(f.every((a,j)=>cross(a,f[(j+1)%3],[x,z])<=1e-9)){
                const y=affine(f,x,z);
                if(this.cache.size<500000)this.cache.set(key,y);
                return y;
            }
        }
        throw Error('curve query uncovered');
    }
}
export function projectFragment(source,field,ox,oz,coordinate=pilotCoordinate){
    const sourceArea=area(source);
    if(sourceArea<1e-9)throw Error('source degenerate');
    const output=[];
    let projected=0,discarded=0;
    for(const i of field.query(source)){
        const poly=clip(source,field.faces[i]);
        for(let j=1;j+1<poly.length;j++){
            const q=[poly[0],poly[j],poly[j+1]];
            if(area(q)<1e-10)continue;
            const v=q.map(a=>{
                const x=coordinate(a[0]+ox),z=coordinate(a[1]+oz);
                return [x,Math.fround(field.height(x-ox,z-oz)+a[2]),z,a[3],a[4],a[2]];
            });
            const [a,b,c]=v,u=[b[0]-a[0],b[1]-a[1],b[2]-a[2]],w=[c[0]-a[0],c[1]-a[1],c[2]-a[2]];
            let n=[u[1]*w[2]-u[2]*w[1],u[2]*w[0]-u[0]*w[2],u[0]*w[1]-u[1]*w[0]];
            if(Math.abs(n[1])<=1e-9){discarded++;continue}
            if(n[1]<0){[v[1],v[2]]=[v[2],v[1]];n=n.map(x=>-x)}
            projected+=n[1]/2;
            const len=Math.hypot(...n);
            output.push({vertices:v,normal:n.map(x=>x/len)});
        }
    }
    if(!output.length||Math.abs(sourceArea-projected)>Math.max(.002,sourceArea*.0001)){
        throw Error('curve source coverage');
    }
    return {output,sourceArea,projected,discarded};
}
export function parseAdaptive(data,row,expectedArea=4096){
    if(data.length!==row.bytes||data.toString('ascii',0,8)!=='NYCADP01'||data.readInt32LE(8)!==row.x||data.readInt32LE(12)!==row.z)throw Error('curve payload header');
    const n=data.readUInt32LE(16),m=data.readUInt32LE(20);
    if(n!==row.vertices||m!==row.triangles||!n||!m||m>TRIANGLE_LIMIT||n>393216||data.length!==24+12*n+12*m)throw Error('curve payload extent');
    const v=Array.from({length:n},(_,i)=>[data.readFloatLE(24+i*12),data.readFloatLE(32+i*12),data.readFloatLE(28+i*12)]);
    if(v.some(p=>!p.every(Number.isFinite)||p[0]<0||p[0]>64||p[1]<0||p[1]>64||Math.abs(p[2])>10000))throw Error('curve payload vertex');
    const faces=[];
    for(let i=0;i<m;i++){
        const a=24+12*n+12*i;
        const ids=[data.readUInt32LE(a),data.readUInt32LE(a+4),data.readUInt32LE(a+8)];
        if(ids.some(k=>k>=n))throw Error('curve payload index');
        faces.push(ids.map(k=>v[k]));
    }
    if(!Number.isFinite(expectedArea)||expectedArea<=0||expectedArea>4096||
       Math.abs(faces.reduce((s,t)=>s+area(t),0)-expectedArea)>1e-8)throw Error('curve payload area');
    return new CurveIndex(faces);
}
