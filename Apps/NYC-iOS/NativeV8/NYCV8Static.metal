#include "NYCV9Environment.h"
#include "NYCV9Lamps.h"
using namespace metal;
struct StaticOut {float4 position [[position]];float3 color;float3 normal;float3 localPosition;float3 viewVector;float legacy [[flat]];uint rgb [[flat]];};
vertex StaticOut nycV8StaticVertex(uint vid [[vertex_id]],const device float4 *vertices [[buffer(0)]],
    constant float4 &u [[buffer(1)]],constant float2 &origin [[buffer(2)]],constant float4 &mode [[buffer(3)]]) {
    const float4 v=vertices[vid];
    const uint first=(vid/3)*3;
    float3 a=vertices[first].xyz,b=vertices[first+1].xyz,c=vertices[first+2].xyz;
    float3 raw=cross(b-a,c-a);
    float3 n=raw/max(length(raw),1e-8f);
    float3 p=v.xyz+float3(origin.x-u.x,0,origin.y-u.y);
    const bool driving=mode.x>.5;
    float dist=driving?max(mode.x>1.5f?1.5f:2.5f,mode.z):110.0f;
    float3 camera=driving ? float3(sin(u.w)*dist,mode.y+(mode.x>1.5f?max(1.8f,dist*.4f):max(2.8f,dist*.5f)),cos(u.w)*dist) : float3(sin(u.w)*110,75,cos(u.w)*110);
    float3 target=driving ? float3(-sin(u.w)*(mode.x>1.5f?.5f:4.0f),mode.y+1.2,-cos(u.w)*(mode.x>1.5f?.5f:4.0f)) : float3(0,10,0);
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
    out.normal=n;out.localPosition=p;out.viewVector=camera-p;out.legacy=mode.w;
    return out;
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
    float vis=v9ShadowVisibility(shadow,in.localPosition,in.normal,e);
    return float4(v9Fog(v9Decode(in.color)*(v9Lighting(in.normal,in.localPosition.y,vis,e)+v9LocalLights(in.localPosition,in.normal,lamps)),in.viewVector,e),1);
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
 bool drive=mode.x>.5;float dist=drive?max(mode.x>1.5f?1.5f:2.5f,mode.z):110.0f;
 float3 camera=drive?float3(sin(u.w)*dist,mode.y+(mode.x>1.5f?max(1.8f,dist*.4f):max(2.8f,dist*.5f)),cos(u.w)*dist):float3(sin(u.w)*110,75,cos(u.w)*110);
 float3 target=drive?float3(-sin(u.w)*(mode.x>1.5f?.5f:4.0f),mode.y+1.2,-cos(u.w)*(mode.x>1.5f?.5f:4.0f)):float3(0,10,0);
 float3 f=normalize(target-camera),r=normalize(cross(f,float3(0,1,0))),up=cross(r,f),rel=p-camera;
 float z=dot(rel,f),nearZ=.5,farZ=1600;
 StaticOut o;o.position=float4(dot(rel,r)*1.7320508/max(u.z,.1f),dot(rel,up)*1.7320508,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
 o.rgb=uint(m[4].x);
 float3 color=float3((o.rgb>>16)&255u,(o.rgb>>8)&255u,o.rgb&255u)/255.0;
 o.color=mode.w>.5?color*(.42+.58*max(0.0f,dot(n,normalize(float3(-.4,.8,.55))))):color;
 o.normal=n;o.localPosition=p;o.viewVector=camera-p;o.legacy=mode.w;return o;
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
 float dist=max(1.5f,mode.z);
 float3 camera=float3(sin(u.w)*dist,mode.y+max(1.8f,dist*.4f),cos(u.w)*dist);
 float3 target=float3(-sin(u.w)*.5f,mode.y+1.2,-cos(u.w)*.5f);
 float3 forward=normalize(target-camera),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward),rel=p-camera;
 float z=dot(rel,forward),nearZ=.5,farZ=1600;
 StaticOut o;o.position=float4(dot(rel,right)*1.7320508/max(u.z,.1f),dot(rel,up)*1.7320508,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
 const uint colors[8]={0x344759,0x29313a,0x252529,0x344759,0xb98568,0xb98568,0x302a26,0x302a26};
 o.rgb=colors[min(uint(a.w),7u)];o.color=float3((o.rgb>>16)&255u,(o.rgb>>8)&255u,o.rgb&255u)/255.0;
 o.normal=n;o.localPosition=p;o.viewVector=camera-p;o.legacy=mode.w;return o;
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
 float dist=max(1.5f,mode.z);
 float3 camera=float3(sin(u.w)*dist,mode.y+max(1.8f,dist*.4f),cos(u.w)*dist);
 float3 target=float3(-sin(u.w)*.5f,mode.y+1.2,-cos(u.w)*.5f);
 float3 forward=normalize(target-camera),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward),rel=p-camera;
 float z=dot(rel,forward),nearZ=.5,farZ=1600;
 StaticOut o;o.position=float4(dot(rel,right)*1.7320508/max(u.z,.1f),dot(rel,up)*1.7320508,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
 o.rgb=uint(a.w);o.color=float3((o.rgb>>16)&255u,(o.rgb>>8)&255u,o.rgb&255u)/255.0;
 o.normal=n;o.localPosition=p;o.viewVector=camera-p;o.legacy=mode.w;return o;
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
 float dist=max(1.5f,mode.z);
 float3 camera=float3(sin(u.w)*dist,mode.y+max(1.8f,dist*.4f),cos(u.w)*dist);
 float3 target=float3(-sin(u.w)*.5f,mode.y+1.2,-cos(u.w)*.5f);
 float3 forward=normalize(target-camera),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward),rel=p-camera;
 float z=dot(rel,forward),nearZ=.5,farZ=1600;
 StaticOut o;o.position=float4(dot(rel,right)*1.7320508/max(u.z,.1f),dot(rel,up)*1.7320508,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
 o.rgb=0xffffff;o.color=color;o.normal=n;o.localPosition=p;o.viewVector=camera-p;o.legacy=mode.w;return o;
}
