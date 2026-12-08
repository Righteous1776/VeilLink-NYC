// Conservative quadtree coarsening of the verified refined curve mesh.
// All source vertices on each leaf perimeter are retained. Every accepted
// fan is certified against the input piecewise affine reference, not
// merely compared at the DEM nodes.
import {area,cross,clip,affine,bounds} from './v15-adaptive-surface.mjs';
export const MAX_DELTA=.01;
export const GRADE_LIMIT=.008;
export const GRADE_HEIGHT_LIMIT=.005;
// Constant horizontal gradient of an affine triangle. Its Euclidean
// difference bounds the error along EVERY unit travel direction.
export function gradient(face){
    const [a,b,c]=face,d=cross(a,b,c);
    if(Math.abs(d)<1e-10)throw Error('degenerate gradient');
    return [((b[2]-a[2])*(c[1]-a[1])-(c[2]-a[2])*(b[1]-a[1]))/d,
        ((b[0]-a[0])*(c[2]-a[2])-(c[0]-a[0])*(b[2]-a[2]))/d];
}

const EPS=1e-10;
const key=(x,z)=>x+','+z;
const edgeKey=(a,b)=>[key(a[0],a[1]),key(b[0],b[1])].sort().join('|');

export class Reference{
    constructor(faces){
        this.faces=faces;
        this.gradients=faces.map(gradient);
        this.bins=Array.from({length:4096},()=>[]);
        this.xLines=Array.from({length:65},()=>new Map());
        this.zLines=Array.from({length:65},()=>new Map());
        this.nodes=new Map();
        for(let id=0;id<faces.length;id++){
            const t=faces[id], [lx,lz,hx,hz]=bounds(t);
            if(cross(...t)>=0||lx<0||lz<0||hx>64||hz>64||t.some(p=>!p.every(Number.isFinite)))throw Error('reference face');
            const x=Math.min(63,Math.floor((t[0][0]+t[1][0]+t[2][0])/3));
            const z=Math.min(63,Math.floor((t[0][1]+t[1][1]+t[2][1])/3));
            if(lx<x||hx>x+1||lz<z||hz>z+1)throw Error('reference metre ownership');
            this.bins[z*64+x].push(id);
            for(const p of t){
                const k=key(p[0],p[1]),old=this.nodes.get(k);
                if(old&&old[2]!==p[2])throw Error('reference height conflict');
                this.nodes.set(k,p);
                if(Number.isInteger(p[0]))this.xLines[p[0]].set(p[1],p);
                if(Number.isInteger(p[1]))this.zLines[p[1]].set(p[0],p);
            }
        }
        for(let z=0;z<64;z++)for(let x=0;x<64;x++){
            const a=this.bins[z*64+x].reduce((s,i)=>s+area(this.faces[i]),0);
            if(Math.abs(a-1)>1e-9)throw Error('reference metre area');
        }
        this.xLines=this.xLines.map(line=>Array.from(line.values()).sort((a,b)=>a[1]-b[1]));
        this.zLines=this.zLines.map(line=>Array.from(line.values()).sort((a,b)=>a[0]-b[0]));
    }
    block(x,z,s){
        const ids=[];
        for(let j=z;j<z+s;j++)for(let i=x;i<x+s;i++)ids.push(...this.bins[j*64+i]);
        return ids;
    }
    fan(x,z,s){
        const side=(line,axis,lo,hi,reverse)=> {
            const p=line.filter(v=>v[axis]>=lo&&v[axis]<=hi);
            if(!p.length||p[0][axis]!==lo||p.at(-1)[axis]!==hi)throw Error('reference edge coverage');
            if(reverse)p.reverse();
            return p.slice(0,-1);
        };
        const ring=[
            ...side(this.xLines[x],1,z,z+s,false),
            ...side(this.zLines[z+s],0,x,x+s,false),
            ...side(this.xLines[x+s],1,z,z+s,true),
            ...side(this.zLines[z],0,x,x+s,true)
        ];
        const center=this.nodes.get(key(x+s/2,z+s/2));
        if(!center)return null;
        return ring.map((p,i)=>[center,p,ring[(i+1)%ring.length]]);
    }
    certify(face,tolerance,gradeLimit=null){
        const [lx,lz,hx,hz]=bounds(face);
        let error=0,covered=0,maximumGrade=0;
        const g=gradient(face);
        for(let z=Math.max(0,Math.floor(lz));z<Math.min(64,Math.ceil(hz));z++){
            for(let x=Math.max(0,Math.floor(lx));x<Math.min(64,Math.ceil(hx));x++){
                for(const id of this.bins[z*64+x]){
                    const old=this.faces[id],q=clip(face,old),a=area(q);
                    if(a<=EPS)continue;
                    covered+=a;
                    const h=this.gradients[id],delta=Math.hypot(g[0]-h[0],g[1]-h[1]);
                    maximumGrade=Math.max(maximumGrade,delta);
                    if(gradeLimit!==null&&delta>gradeLimit+1e-10)return null;
                    for(const p of q){
                        const d=Math.abs(affine(face,p[0],p[1])-affine(old,p[0],p[1]));
                        error=Math.max(error,d);
                        if(error>tolerance+1e-9)return null;
                    }
                }
            }
        }
        if(Math.abs(covered-area(face))>Math.max(1e-8,area(face)*1e-8))throw Error('coarsen certificate coverage');
        return {height:error,grade:maximumGrade};
    }
    certificate(face,tolerance){
        return this.certify(face,tolerance)?.height ?? null;
    }
}
export function topology(faces){
    const edges=new Map(),nodes=new Map();
    let total=0;
    for(const f of faces){
        if(cross(...f)>=0)throw Error('coarsen winding');
        total+=area(f);
        for(let j=0;j<3;j++){
            const a=f[j],b=f[(j+1)%3],k=edgeKey(a,b),v=edges.get(k);
            if(v)v.count++;else edges.set(k,{a,b,count:1});
            const nk=key(a[0],a[1]),old=nodes.get(nk);
            if(old&&old[2]!==a[2])throw Error('coarsen node height');
            nodes.set(nk,a);
        }
    }
    if(Math.abs(total-4096)>1e-8)throw Error('coarsen total area');
    const boundary=[];
    for(const [k,{a,b,count}] of edges){
        const outer=(a[0]===b[0]&&(a[0]===0||a[0]===64))||(a[1]===b[1]&&(a[1]===0||a[1]===64));
        if(count!==(outer?1:2))throw Error('coarsen edge incidence');
        if(outer)boundary.push(k);
    }
    return {boundary:boundary.sort(),nodes};
}
export function coarsen(faces,{tolerance=MAX_DELTA,maxLeaf=16,gradeLimit=null}={}){
    if(!Number.isFinite(tolerance)||tolerance<0||tolerance>MAX_DELTA||![2,4,8,16,32,64].includes(maxLeaf))throw Error('coarsen settings');
    if(gradeLimit!==null&&(!Number.isFinite(gradeLimit)||gradeLimit<=0||gradeLimit>GRADE_LIMIT))throw Error('grade limit');
    const source=new Reference(faces),result=[],leaves={};
    let maximumCertifiedDelta=0,maximumCertifiedGrade=0,certifiedFans=0,retainedFaces=0,rejectedFans=0;
    function visit(x,z,s){
        const ids=source.block(x,z,s);
        const fan=s>=2?source.fan(x,z,s):null;
        if(fan&&fan.length<ids.length){
            let max=0,grade=0,ok=true;
            for(const f of fan){
                const v=source.certify(f,tolerance,gradeLimit);
                if(v===null){ok=false;break}
                max=Math.max(max,v.height);grade=Math.max(grade,v.grade);
            }
            if(!ok)rejectedFans++;
            if(ok){
                result.push(...fan);
                maximumCertifiedDelta=Math.max(maximumCertifiedDelta,max);
                maximumCertifiedGrade=Math.max(maximumCertifiedGrade,grade);
                leaves[s]=(leaves[s]??0)+1;
                certifiedFans++;return;
            }
        }
        if(s===1){
            for(const id of ids)result.push(faces[id]);
            retainedFaces+=ids.length;leaves[1]=(leaves[1]??0)+1;return;
        }
        const k=s/2;
        visit(x,z,k);visit(x+k,z,k);visit(x,z+k,k);visit(x+k,z+k,k);
    }
    for(let z=0;z<64;z+=maxLeaf)for(let x=0;x<64;x+=maxLeaf)visit(x,z,maxLeaf);
    const before=topology(faces),after=topology(result);
    if(JSON.stringify(before.boundary)!==JSON.stringify(after.boundary))throw Error('coarsen tile seam');
    if(result.length>faces.length)throw Error('coarsen face inflation');
    return {faces:result,leaves,maximumCertifiedDelta,maximumCertifiedGrade,certifiedFans,retainedFaces,rejectedFans};
}
export function encode(faces,x,z){
    const vertices=[],ids=new Map(),indices=[];
    for(const f of faces)for(const p of f){
        const k=key(p[0],p[1]);
        if(!ids.has(k)){ids.set(k,vertices.length);vertices.push(p)}
        indices.push(ids.get(k));
    }
    const raw=Buffer.alloc(24+vertices.length*12+indices.length*4);
    raw.write('NYCADP01',0,'ascii');raw.writeInt32LE(x,8);raw.writeInt32LE(z,12);
    raw.writeUInt32LE(vertices.length,16);raw.writeUInt32LE(faces.length,20);
    for(let i=0;i<vertices.length;i++){
        const [x,z,y]=vertices[i],at=24+i*12;
        raw.writeFloatLE(x,at);raw.writeFloatLE(y,at+4);raw.writeFloatLE(z,at+8);
    }
    for(let i=0;i<indices.length;i++)raw.writeUInt32LE(indices[i],24+vertices.length*12+i*4);
    return {raw,vertices:vertices.length,triangles:faces.length};
}
