// Conforming adaptive survey mesh. Each leaf keeps every integer boundary
// sample, so adjacent leaves and adjacent tiles have identical edge topology.
const EPS=1e-10;
export function cross(a,b,c){
    return (b[0]-a[0])*(c[1]-a[1])-(b[1]-a[1])*(c[0]-a[0]);
}
export function area(poly){
    let s=0;
    for(let i=0;i<poly.length;i++){
        const a=poly[i],b=poly[(i+1)%poly.length];
        s+=a[0]*b[1]-a[1]*b[0];
    }
    return Math.abs(s)*.5;
}
export function bounds(poly){
    return [Math.min(...poly.map(p=>p[0])),Math.min(...poly.map(p=>p[1])),Math.max(...poly.map(p=>p[0])),Math.max(...poly.map(p=>p[1]))];
}
export function clip(poly,face){
    let q=poly;
    const sign=Math.sign(cross(...face));
    if(!sign)throw Error('degenerate clip face');
    for(let e=0;e<3&&q.length;e++){
        const a=face[e],b=face[(e+1)%3],next=[];
        for(let i=0;i<q.length;i++){
            const p=q[i],r=q[(i+1)%q.length];
            const dp=sign*cross(a,b,p),dr=sign*cross(a,b,r);
            const ip=dp>=-EPS,ir=dr>=-EPS;
            if(ip)next.push(p);
            if(ip!==ir){
                const t=Math.max(0,Math.min(1,dp/(dp-dr)));
                next.push(p.map((v,k)=>v+(r[k]-v)*t));
            }
        }
        q=next;
    }
    return q;
}
export function affine(face,x,z){
    const [a,b,c]=face,d=cross(a,b,c);
    if(Math.abs(d)<EPS)throw Error('degenerate plane');
    const u=((x-a[0])*(c[1]-a[1])-(z-a[1])*(c[0]-a[0]))/d;
    const v=((b[0]-a[0])*(z-a[1])-(b[1]-a[1])*(x-a[0]))/d;
    return a[2]+u*(b[2]-a[2])+v*(c[2]-a[2]);
}
export function node(h,x,z){
    if(!Number.isInteger(x)||!Number.isInteger(z)||x<0||x>64||z<0||z>64)throw Error('node bounds');
    const y=h[z*65+x];
    if(!Number.isFinite(y))throw Error('missing survey node');
    return [x,z,y];
}
export function unitFaces(h,x,z){
    const a=node(h,x,z),b=node(h,x+1,z),c=node(h,x,z+1),d=node(h,x+1,z+1);
    return [[a,d,b],[a,c,d]];
}
export function sourceHeight(h,x,z){
    if(x<0||z<0||x>64||z>64)throw Error('height bounds');
    const i=Math.min(63,Math.floor(x)),j=Math.min(63,Math.floor(z));
    return affine(unitFaces(h,i,j)[x-i>=z-j?0:1],x,z);
}
// The extrema of the difference of two affine surfaces occur at vertices
// of their polygon intersection, including crossings of triangle edges.
export function certificate(h,face){
    const [lx,lz,hx,hz]=bounds(face);
    let error=0,covered=0;
    for(let z=Math.max(0,Math.floor(lz));z<Math.min(64,Math.ceil(hz));z++){
        for(let x=Math.max(0,Math.floor(lx));x<Math.min(64,Math.ceil(hx));x++){
            for(const source of unitFaces(h,x,z)){
                const q=clip(face,source),a=area(q);
                if(a<=EPS)continue;
                covered+=a;
                for(const p of q){
                    error=Math.max(error,Math.abs(affine(face,p[0],p[1])-affine(source,p[0],p[1])));
                }
            }
        }
    }
    if(Math.abs(covered-area(face))>1e-6)throw Error('certificate coverage');
    return error;
}
function fan(h,x,z,s){
    const c=node(h,x+s/2,z+s/2),edge=[];
    for(let i=0;i<s;i++)edge.push(node(h,x,z+i));
    for(let i=0;i<s;i++)edge.push(node(h,x+i,z+s));
    for(let i=0;i<s;i++)edge.push(node(h,x+s,z+s-i));
    for(let i=0;i<s;i++)edge.push(node(h,x+s-i,z));
    return edge.map((p,i)=>[c,p,edge[(i+1)%edge.length]]);
}
export function adaptive(h,{tolerance=.04,maxLeaf=16}={}){
    if(h.length!==4225||!Array.from(h).every(Number.isFinite)||!(tolerance>=0&&tolerance<=.25)||![4,8,16,32,64].includes(maxLeaf))throw Error('adaptive inputs');
    const faces=[],leaves={};
    let maximumError=0;
    function visit(x,z,s){
        if(s===1){
            leaves[1]=(leaves[1]??0)+1;
            faces.push(...unitFaces(h,x,z));
            return;
        }
        if(s>=4){
            const f=fan(h,x,z,s);
            let e=0;
            for(const t of f){
                e=Math.max(e,certificate(h,t));
                if(e>tolerance+1e-10)break;
            }
            if(e<=tolerance+1e-10){
                maximumError=Math.max(maximumError,e);
                leaves[s]=(leaves[s]??0)+1;
                faces.push(...f);
                return;
            }
        }
        const k=s/2;
        visit(x,z,k);
        visit(x+k,z,k);
        visit(x,z+k,k);
        visit(x+k,z+k,k);
    }
    for(let z=0;z<64;z+=maxLeaf){
        for(let x=0;x<64;x+=maxLeaf)visit(x,z,maxLeaf);
    }
    const a=faces.reduce((s,f)=>s+area(f),0);
    if(a!==4096||faces.length>8192||faces.some(f=>cross(...f)>=0))throw Error('adaptive mesh topology');
    const edges=new Map();
    for(const f of faces){
        for(let i=0;i<3;i++){
            const p=f[i],q=f[(i+1)%3],key=[p.join(','),q.join(',')].sort().join('|');
            const old=edges.get(key);
            if(old)old.count++;
            else edges.set(key,{p,q,count:1});
        }
    }
    let boundary=0;
    for(const {p,q,count} of edges.values()){
        const outside=(p[0]===q[0]&&(p[0]===0||p[0]===64))||(p[1]===q[1]&&(p[1]===0||p[1]===64));
        if(outside){
            if(count!==1||Math.abs(p[0]-q[0])+Math.abs(p[1]-q[1])!==1)throw Error('boundary seam');
            boundary++;
        }else if(count!==2)throw Error('interior seam');
    }
    if(boundary!==256)throw Error('incomplete boundary');
    return {faces,leaves,maximumError};
}
export class FaceIndex{
    constructor(faces){
        this.faces=faces;
        this.bins=Array.from({length:256},()=>[]);
        faces.forEach((f,id)=>{
            const [a,b,c,d]=bounds(f);
            for(let z=Math.max(0,Math.floor(b/4));z<=Math.min(15,Math.floor(d/4));z++){
                for(let x=Math.max(0,Math.floor(a/4));x<=Math.min(15,Math.floor(c/4));x++){
                    this.bins[z*16+x].push(id);
                }
            }
        });
    }
    query(poly){
        const [a,b,c,d]=bounds(poly),ids=new Set();
        for(let z=Math.max(0,Math.floor(b/4));z<=Math.min(15,Math.floor(d/4));z++){
            for(let x=Math.max(0,Math.floor(a/4));x<=Math.min(15,Math.floor(c/4));x++){
                for(const id of this.bins[z*16+x])ids.add(id);
            }
        }
        return Array.from(ids).sort((a,b)=>a-b);
    }
    height(x,z){
        const ids=this.bins[Math.min(15,Math.max(0,Math.floor(z/4)))*16+Math.min(15,Math.max(0,Math.floor(x/4)))];
        const q=[x,z];
        for(const id of ids){
            const t=this.faces[id];
            if(t.every((p,i)=>cross(p,t[(i+1)%3],q)<=1e-8))return affine(t,x,z);
        }
        throw Error('adaptive surface uncovered');
    }
}
