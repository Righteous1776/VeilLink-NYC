#include "NYCV9Environment.h"
#include "NYCV10Camera.h"
#include "NYCV9Lamps.h"
using namespace metal;
struct StaticOut {float4 position [[position]];float3 color;float3 normal;float3 localPosition;float3 viewVector;float legacy [[flat]];uint rgb [[flat]];float2 uv;float uvValid;float3 worldPosition;uint materialID [[flat]];};
inline StaticOut staticVertexBase(uint vid,const device float4 *vertices,
    constant float4 &u,constant float2 &origin,constant float4 &mode) {
    const float4 v=vertices[vid];
    const uint first=(vid/3)*3;
    float3 a=vertices[first].xyz,b=vertices[first+1].xyz,c=vertices[first+2].xyz;
    float3 raw=cross(b-a,c-a);
    float3 n=raw/max(length(raw),1e-8f);
    float3 p=v.xyz+float3(origin.x-u.x,0,origin.y-u.y);
    float3 camera=v10CameraEye(u.w,mode);
    float3 target=v10CameraTarget(u.w,mode);
    float3 forward=normalize(target-camera);
    float3 right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward);
    float3 rel=p-camera;
    float z=dot(rel,forward),f=1.7320508,nearZ=.5,farZ=1600;
    StaticOut out;
    out.position=float4(dot(rel,right)*f/max(u.z,.1f),dot(rel,up)*f,
        z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
    uint rgb=uint(v.w);
    float3 color=float3((rgb>>16)&255u,(rgb>>8)&255u,rgb&255u)/255.0;
    float diffuse=.42+.58*max(0.0f,dot(n,normalize(float3(-.4,.8,.55))));
    out.rgb=rgb;out.color=mode.w>.5 ? color*diffuse : color;
    out.normal=n;out.localPosition=p;out.viewVector=camera-p;out.legacy=mode.w;out.uv=float2(0);out.uvValid=0;out.worldPosition=v.xyz+float3(origin.x,0,origin.y);out.materialID=0;
    return out;
}
vertex StaticOut nycV8StaticVertex(uint vid [[vertex_id]],const device float4 *vertices [[buffer(0)]],
    constant float4 &u [[buffer(1)]],constant float2 &origin [[buffer(2)]],constant float4 &mode [[buffer(3)]]) {
    return staticVertexBase(vid,vertices,u,origin,mode);
}
inline float v11SNorm10(uint x){int v=int(x&1023u);return float(v>=512?v-1024:v)/511.0f;}
inline StaticOut attributeVertexBase(uint vid,const device float4 *vertices,
    constant float4 &u,constant float2 &origin,constant float4 &mode,const device uint *attributes) {
    StaticOut o=staticVertexBase(vid,vertices,u,origin,mode);
    uint n=attributes[vid*3];
    if((n&0x40000000u)!=0u&&mode.w<.5f){
        float3 source=float3(v11SNorm10(n),v11SNorm10(n>>10),v11SNorm10(n>>20));
        if(length(source)>1e-5f)o.normal=source;
    }
    if((n&0x80000000u)!=0u){o.uv=float2(as_type<float>(attributes[vid*3+1]),as_type<float>(attributes[vid*3+2]));o.uvValid=1;}
    return o;
}
vertex StaticOut nycV11AttributeVertex(uint vid [[vertex_id]],const device float4 *vertices [[buffer(0)]],
    constant float4 &u [[buffer(1)]],constant float2 &origin [[buffer(2)]],constant float4 &mode [[buffer(3)]],
    const device uint *attributes [[buffer(4)]]) {
    return attributeVertexBase(vid,vertices,u,origin,mode,attributes);
}
vertex StaticOut nycV11MaterialVertex(uint vid [[vertex_id]],const device float4 *vertices [[buffer(0)]],
    constant float4 &u [[buffer(1)]],constant float2 &origin [[buffer(2)]],constant float4 &mode [[buffer(3)]],
    const device uint *attributes [[buffer(4)]],const device ushort *ids [[buffer(5)]]) {
    StaticOut o=attributeVertexBase(vid,vertices,u,origin,mode,attributes);
    o.materialID=ids[vid/3];return o;
}
fragment float4 nycV8StaticFragment(StaticOut in [[stage_in]],depth2d<float> shadow [[texture(0)]],constant V9Environment &e [[buffer(6)]],constant V9LampSet &lamps [[buffer(7)]]) {
    bool lens=in.rgb>=0xfefdf1&&in.rgb<=0xfefdf3;
    if(in.legacy>.5)return float4(lens?float3(.83,.82,.78):in.color,1);
    if(lens){
        float night=smoothstep(.4f,1.1f,e.state.x);
        float3 day=v9EnvRGB(in.rgb==0xfefdf1?0x8f918c:0xd4d2c8);
        float3 glow=v9EnvRGB(in.rgb==0xfefdf1?0xfff1d6:0xffe4b0)*(in.rgb==0xfefdf1?2.1f:1.95f);
        return float4(v9Fog(mix(day,glow,night),in.viewVector,e),1);
    }
    float3 n=in.normal/max(length(in.normal),1e-8f);
    float vis=v9ShadowVisibility(shadow,in.localPosition,n,e);
    return float4(v9Fog(v9Decode(in.color)*(v9Lighting(n,in.localPosition.y,vis,e)+v9LocalLights(in.localPosition,n,lamps)),in.viewVector,e),1);
}

// V11 procedural material evaluation. Source parameters are retained; the
// complex TSL interiors, box-local face metadata and texture graphs are not
// yet equivalent. Stable world coordinates avoid patterns moving with camera.
inline float v11Hash(float2 p){return fract(sin(dot(p,float2(127.1,311.7)))*43758.5453f);}
inline float v11Noise(float2 p){
    float2 i=floor(p),f=fract(p);f=f*f*(3-2*f);
    return mix(mix(v11Hash(i),v11Hash(i+float2(1,0)),f.x),
               mix(v11Hash(i+float2(0,1)),v11Hash(i+1),f.x),f.y);
}
inline float v11Pulse(float x,float lo,float hi){
    float fw=max(fwidth(x),.001f);
    return smoothstep(lo-fw,lo+fw,x)*(1-smoothstep(hi-fw,hi+fw,x));
}
fragment float4 nycV11MaterialFragment(StaticOut in [[stage_in]],depth2d<float> shadow [[texture(0)]],
    constant V9Environment &e [[buffer(6)]],constant V9LampSet &lamps [[buffer(7)]],
    const device float4 *materials [[buffer(8)]]) {
    bool lens=in.rgb>=0xfefdf1&&in.rgb<=0xfefdf3;
    if(in.legacy>.5f)return float4(lens?float3(.83,.82,.78):in.color,1);
    if(lens){
        float night=smoothstep(.4f,1.1f,e.state.x);
        float3 day=v9EnvRGB(in.rgb==0xfefdf1?0x8f918c:0xd4d2c8);
        float3 glow=v9EnvRGB(in.rgb==0xfefdf1?0xfff1d6:0xffe4b0)*(in.rgb==0xfefdf1?2.1f:1.95f);
        return float4(v9Fog(mix(day,glow,night),in.viewVector,e),1);
    }
    const device float4 *m=materials+in.materialID*8;
    uint family=uint(m[0].x);float3 n=normalize(in.normal);
    float3 p=in.worldPosition;
    float vis=v9ShadowVisibility(shadow,in.localPosition,n,e);
    float3 light=v9Lighting(n,p.y,vis,e)+v9LocalLights(in.localPosition,n,lamps);
    if(family==0u)return float4(v9Fog(v9Decode(in.color)*light,in.viewVector,e),1);
    float3 base=v9EnvRGB(uint(m[0].y)),emission=v9EnvRGB(uint(m[1].x))*m[1].y;
    float rough=m[0].z,metal=m[0].w,night=smoothstep(.05f,1.0f,e.state.x);
    float4 a=m[2],b=m[3],c=m[4];
    float along=abs(n.x)>abs(n.z)?p.z:p.x;
    if(family==2u){
        float noise=v11Noise(p.xz*.35f+p.y*.21f),streak=v11Noise(float2((p.x+p.z)*1.3f,p.y*.06f));
        base*= (1-a.x+noise*a.x*1.2f)*mix(.9f,1.06f,streak);
        if(a.y>0){
            float cv=p.y/a.y,cu=along/(a.y*2.3f)+floor(cv)*.5f;
            float joint=v11Pulse(fract(cv),0,.92f)*v11Pulse(fract(cu),0,.965f);
            float detail=1-smoothstep(.10f,.5f,max(fwidth(cv),fwidth(cu)));
            base*=mix(1.0f,mix(.7f,1.0f,joint)*(.92f+.16f*v11Hash(float2(floor(cu),floor(cv)))),detail);
        }
        emission+=base*float3(1,.86,.68)*night*a.z;
    }else if(family==3u){emission+=base*(a.x+night*a.y);}
    else if(family==4u){base=mix(base,v9EnvRGB(uint(a.x)),step(.5f,fract(p.y/a.y)));}
    else if(family==5u){emission+=float3(.3,.6,1)*night*a.x;}
    else if(family==6u){emission+=v9EnvRGB(uint(m[1].x))*night*a.x;}
    else if(family==7u||family==8u){
        float2 grid=float2(along/a.x,p.y/a.y);
        float wall=1-smoothstep(.65f,.9f,abs(n.y)),solid=0,coping=0;
        float4 boxCenter=m[6],boxSize=m[7];
        if(boxSize.x>0&&boxSize.y>0&&boxSize.z>0){
            bool alongZ=abs(n.x)>=abs(n.z);
            float width=alongZ?boxSize.z:boxSize.x;
            float start=(alongZ?boxCenter.z:boxCenter.x)-width*.5f;
            float s=along-start;
            float pier=min(boxCenter.w,width*.2f);
            float inner=max(.01f,width-2*pier);
            float bays=max(1.0f,floor(inner/a.x+.5f));
            float wallSeed=floor(boxSize.w+dot(n,float3(17,0,37)));
            grid.x=(s-pier)/(inner/bays)+wallSeed;
            float edge=1-step(pier,s)*step(s,width-pier);
            float bottom=boxCenter.y-boxSize.y*.5f,top=boxCenter.y+boxSize.y*.5f;
            float floorBase=floor(grid.y)*a.y;
            float whole=step(bottom-.05f,floorBase)*step(floorBase+a.y,top+.05f);
            solid=max(edge*(1-step(grid.y,1.0f)),1-whole);
            coping=(1-step(.32f,top-p.y))*wall;
        }
        float2 q=fract(grid);
        float detail=1-smoothstep(.18f,.7f,max(fwidth(grid.x),fwidth(grid.y)));
        float window;
        if(family==7u){
            window=v11Pulse(q.x,(1-b.z)*.5f,(1+b.z)*.5f)*v11Pulse(q.y,(1-b.w)*.5f,(1+b.w)*.5f);
            float sash=max(v11Pulse(q.y,.508f,.532f),v11Pulse(q.x,.491f,.509f)*.55f);
            float cornice=v11Pulse(fract(grid.y/6),.86f,1);
            base=mix(base,v9EnvRGB(uint(b.x)),cornice*wall*detail);
            window*= (1-sash)*(1-cornice);
        }else{
            window=v11Pulse(q.x,c.y,1-c.y)*v11Pulse(q.y,c.z,1-c.y);
            base=v9EnvRGB(uint(b.x));
        }
        window*=wall*detail*(1-solid)*(1-coping);
        base=mix(base,v9EnvRGB(uint(b.y)),window);
        base=mix(base,v9EnvRGB(uint(b.x)),coping*detail);
        float lit=step(1-a.z,v11Hash(floor(grid)+float2(c.x,19.4f)));
        float3 warm=mix(v9EnvRGB(0xcfe2ff),v9EnvRGB(0xffcf86),step(1-a.w,v11Hash(floor(grid)+83.1f)));
        emission+=warm*lit*window*night*1.8f;
        if(family==7u)emission+=v9EnvRGB(uint(m[1].z))*night*smoothstep(m[1].w,m[1].w+2,p.y)*.35f;
        if(family==8u){
            float3 r=reflect(-normalize(in.viewVector),n);
            base=mix(base,v9Sky(r.y,e),window*c.w*.35f);
        }
    }else if(family==9u&&in.uvValid>.999f){
        float2 uv=in.uv;float bay=uv.x*7,bayCenter=((floor(bay)+.5f)/7-.5f)*2;
        float arch=1-bayCenter*bayCenter*.72f,vBase=.14f+arch*.10f,vApex=vBase+arch*.56f;
        float t=saturate((uv.y-vBase)/max(.04f,vApex-vBase));
        float side=(1-step(.70f,abs(n.y)))*step(abs(bayCenter),.78f);
        float outer=v11Pulse(uv.y,vBase,vApex)*v11Pulse(fract(bay),.5f-.36f*(1-t),.5f+.36f*(1-t))*side;
        float inner=v11Pulse(uv.y,vBase+.035f,vApex-.035f)*v11Pulse(fract(bay),.5f-.28f*(1-t),.5f+.28f*(1-t))*side;
        float seam=v11Pulse(fract(uv.x*14),.455f,.545f)*side;
        base=mix(base,v9EnvRGB(uint(a.x)),seam*.65f);
        base=mix(base,v9EnvRGB(uint(a.y)),outer);
        base=mix(base,v9EnvRGB(uint(a.z)),inner);
        emission+=v9EnvRGB(uint(a.w))*inner*night*1.4f;
    }
    float3 reflected=v9Sky(reflect(-normalize(in.viewVector),n).y,e)*mix(.025f,.32f,metal)*(1-rough);
    float3 color=base*light*(1-metal*.45f)+v9Specular(n,in.viewVector,base,rough,metal,vis,e)+reflected+emission;
    return float4(v9Fog(color,in.viewVector,e),1);
}

vertex StaticOut nycV9FurnitureVertex(uint vid [[vertex_id]],uint iid [[instance_id]],
 const device float4 *vertices [[buffer(0)]],constant float4 &u [[buffer(1)]],
 const device float4 *poses [[buffer(2)]],constant float4 &mode [[buffer(3)]]){
 const device float4 *m=poses+iid*5;
 float3x3 transform=float3x3(m[0].xyz,m[1].xyz,m[2].xyz);
 float3 p=transform*vertices[vid].xyz+m[3].xyz-float3(u.x,0,u.y);
 uint first=vid/3*3;
 float3 raw=cross(transform*(vertices[first+1].xyz-vertices[first].xyz),transform*(vertices[first+2].xyz-vertices[first].xyz));
 float3 n=raw/max(length(raw),1e-8f);
 float3 camera=v10CameraEye(u.w,mode);
 float3 target=v10CameraTarget(u.w,mode);
 float3 f=normalize(target-camera),r=normalize(cross(f,float3(0,1,0))),up=cross(r,f),rel=p-camera;
 float z=dot(rel,f),nearZ=.5,farZ=1600;
 StaticOut o;o.position=float4(dot(rel,r)*1.7320508/max(u.z,.1f),dot(rel,up)*1.7320508,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
 o.rgb=uint(m[4].x);
 float3 color=float3((o.rgb>>16)&255u,(o.rgb>>8)&255u,o.rgb&255u)/255.0;
 o.color=mode.w>.5?color*(.42+.58*max(0.0f,dot(n,normalize(float3(-.4,.8,.55))))):color;
 o.normal=n;o.localPosition=p;o.viewVector=camera-p;o.legacy=mode.w;o.uv=float2(0);o.uvValid=0;o.worldPosition=float3(0);o.materialID=0;return o;
}

inline float3 personRotate(float4 q,float3 p){return p+2*cross(q.xyz,cross(q.xyz,p)+q.w*p);}
inline float3 personBone(const device float4 *poses,uint frame,uint bone,float3 p,bool normal){
    const device float4 *b=poses+frame*30+bone*2;
    return personRotate(b[0],p)*(normal?1:b[1].w)+(normal?float3(0):b[1].xyz);
}
vertex StaticOut nycV10PersonVertex(uint vid [[vertex_id]],const device float4 *mesh [[buffer(0)]],
 constant float4 &u [[buffer(1)]],const device float4 *poses [[buffer(2)]],constant float4 &mode [[buffer(3)]],
 constant float4 &frame [[buffer(4)]],constant float4 &rideState [[buffer(5)]]){
 float4 a=mesh[vid*3],b=mesh[vid*3+1],skin=mesh[vid*3+2];
 uint i=uint(skin.x),j=uint(skin.y),f0=uint(frame.x),f1=uint(frame.y);
 float3 pp[3],nn[3];uint frames[3]={0u,f0,f1};
 for(uint k=0;k<3;k++){
    pp[k]=mix(personBone(poses,frames[k],i,a.xyz,false),personBone(poses,frames[k],j,a.xyz,false),skin.z);
    nn[k]=mix(personBone(poses,frames[k],i,b.xyz,true),personBone(poses,frames[k],j,b.xyz,true),skin.z);
 }
 float3 p=mix(pp[0],mix(pp[1],pp[2],frame.z),frame.w),n=mix(nn[0],mix(nn[1],nn[2],frame.z),frame.w);
 float cl=cos(rideState.y),sl=sin(rideState.y);
 p=float3(p.x*cl-p.y*sl,p.x*sl+p.y*cl,p.z);
 n=float3(n.x*cl-n.y*sl,n.x*sl+n.y*cl,n.z);
 float c=cos(rideState.x),s=sin(rideState.x);
 p=float3(p.x*c+p.z*s,p.y+mode.y,-p.x*s+p.z*c);
 n=normalize(float3(n.x*c+n.z*s,n.y,-n.x*s+n.z*c));
 float3 camera=v10CameraEye(u.w,mode);
 float3 target=v10CameraTarget(u.w,mode);
 float3 forward=normalize(target-camera),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward),rel=p-camera;
 float z=dot(rel,forward),nearZ=.5,farZ=1600;
 StaticOut o;o.position=float4(dot(rel,right)*1.7320508/max(u.z,.1f),dot(rel,up)*1.7320508,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
 const uint colors[8]={0x344759,0x29313a,0x252529,0x344759,0xb98568,0xb98568,0x302a26,0x302a26};
 o.rgb=colors[min(uint(a.w),7u)];o.color=float3((o.rgb>>16)&255u,(o.rgb>>8)&255u,o.rgb&255u)/255.0;
 o.normal=n;o.localPosition=p;o.viewVector=camera-p;o.legacy=mode.w;o.uv=float2(0);o.uvValid=0;o.worldPosition=float3(0);o.materialID=0;return o;
}

inline float3 v10RotateX(float3 p,float a){float c=cos(a),s=sin(a);return float3(p.x,p.y*c-p.z*s,p.y*s+p.z*c);}
vertex StaticOut nycV10RideVertex(uint vid [[vertex_id]],const device float4 *mesh [[buffer(0)]],
 constant float4 &u [[buffer(1)]],constant float4 &mode [[buffer(3)]],
 constant uint &motor [[buffer(4)]],constant float4 &state [[buffer(5)]]){
 float4 a=mesh[vid*3],b=mesh[vid*3+1];
 float3 p=a.xyz,n=b.xyz;uint part=uint(b.w);
 if(part==1||part==2){
    float3 pivot=float3(0,motor?.34f:.38f,(part==1?1.0f:-1.0f)*(motor?.76f:.58f));
    p=v10RotateX(p-pivot,state.z)+pivot;n=v10RotateX(n,state.z);
 }else if(part==3){
    float3 pivot=float3(0,.34f,-.145f);
    p=v10RotateX(p-pivot,state.w)+pivot;n=v10RotateX(n,state.w);
 }
 float cl=cos(state.y),sl=sin(state.y);
 p=float3(p.x*cl-p.y*sl,p.x*sl+p.y*cl,p.z);
 n=float3(n.x*cl-n.y*sl,n.x*sl+n.y*cl,n.z);
 float c=cos(state.x),s=sin(state.x);
 p=float3(p.x*c+p.z*s,p.y+mode.y,-p.x*s+p.z*c);
 n=normalize(float3(n.x*c+n.z*s,n.y,-n.x*s+n.z*c));
 float3 camera=v10CameraEye(u.w,mode);
 float3 target=v10CameraTarget(u.w,mode);
 float3 forward=normalize(target-camera),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward),rel=p-camera;
 float z=dot(rel,forward),nearZ=.5,farZ=1600;
 StaticOut o;o.position=float4(dot(rel,right)*1.7320508/max(u.z,.1f),dot(rel,up)*1.7320508,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
 o.rgb=uint(a.w);o.color=float3((o.rgb>>16)&255u,(o.rgb>>8)&255u,o.rgb&255u)/255.0;
 o.normal=n;o.localPosition=p;o.viewVector=camera-p;o.legacy=mode.w;o.uv=float2(0);o.uvValid=0;o.worldPosition=float3(0);o.materialID=0;return o;
}

inline float3 v10RotateY(float3 p,float a){float c=cos(a),s=sin(a);return float3(p.x*c+p.z*s,p.y,-p.x*s+p.z*c);}
inline float3 v10RotateZ(float3 p,float a){float c=cos(a),s=sin(a);return float3(p.x*c-p.y*s,p.x*s+p.y*c,p.z);}
inline float heliWindow(float2 p,float2 halfSize,float radius){
    float2 q=abs(p)-halfSize+radius;
    return 1-smoothstep(-.012f,.012f,length(max(q,float2(0)))+min(max(q.x,q.y),0.0f)-radius);
}
vertex StaticOut nycV10FlightVertex(uint vid [[vertex_id]],const device float4 *mesh [[buffer(0)]],
 constant float4 &u [[buffer(1)]],constant float4 &mode [[buffer(3)]],constant float4 &state [[buffer(5)]]){
 float4 a=mesh[vid*3],b=mesh[vid*3+1];
 float3 p=a.xyz,n=b.xyz;uint part=uint(a.w),group=uint(b.w);
 // Original surface part IDs, approximate original white/navy/gold livery.
 float3 color=float3(.89,.90,.89);
 if(part==0){
    float curve=1.0f-p.z*.085f;
    color=mix(float3(.10,.16,.25),color,smoothstep(curve-.012f,curve+.012f,p.y));
    color=mix(color,float3(.79,.59,.20),1-smoothstep(.038f,.055f,abs(p.y-curve-.065f)));
    float front=heliWindow(float2(p.z-1.74f,p.y-1.42f),float2(.76f,.42f),.14f)*step(.65f,p.z)*smoothstep(.022f,.036f,abs(p.x));
    float side=heliWindow(float2(p.z-.12f,p.y-1.38f),float2(.88f,.34f),.10f)*step(.45f,abs(n.x));
    color=mix(color,float3(.11,.23,.32),max(front,side));
 }else if(part==3||part==4)color=float3(.23,.25,.28);
 else if(part==5)color=float3(.38,.40,.42);
 if(group==1){float3 pivot=float3(0,2.66f,-.35f);p=v10RotateY(p-pivot,state.w)+pivot;n=v10RotateY(n,state.w);}
 if(group==2){float3 pivot=float3(.18f,2.02f,-5.62f);p=v10RotateX(p-pivot,state.w*4)+pivot;n=v10RotateX(n,state.w*4);}
 p=v10RotateY(v10RotateZ(v10RotateX(p,state.z),state.y),state.x)+float3(0,mode.y,0);
 n=normalize(v10RotateY(v10RotateZ(v10RotateX(n,state.z),state.y),state.x));
 float3 camera=v10CameraEye(u.w,mode);
 float3 target=v10CameraTarget(u.w,mode);
 float3 forward=normalize(target-camera),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward),rel=p-camera;
 float z=dot(rel,forward),nearZ=.5,farZ=1600;
 StaticOut o;o.position=float4(dot(rel,right)*1.7320508/max(u.z,.1f),dot(rel,up)*1.7320508,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
 o.rgb=0xffffff;o.color=color;o.normal=n;o.localPosition=p;o.viewVector=camera-p;o.legacy=mode.w;o.uv=float2(0);o.uvValid=0;o.worldPosition=float3(0);o.materialID=0;return o;
}
