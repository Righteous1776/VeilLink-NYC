#include "NYCV9Environment.h"
using namespace metal;
struct BoroughOut {float4 position [[position]];float3 color;float2 uv;uint style [[flat]];uint face [[flat]];float seed [[flat]];float legacy [[flat]];};
vertex BoroughOut nycV8BoroughVertex(uint vid [[vertex_id]],uint iid [[instance_id]],
    const device float4 *records [[buffer(0)]],constant float4 &u [[buffer(1)]],const device uint *visible [[buffer(2)]],constant float4 &mode [[buffer(3)]],constant V9Environment &e [[buffer(6)]]){
    const float3 corners[8]={float3(-1,0,-1),float3(1,0,-1),float3(1,0,1),float3(-1,0,1),float3(-1,1,-1),float3(1,1,-1),float3(1,1,1),float3(-1,1,1)};
    const uint indices[30]={4,5,6,4,6,7,0,1,5,0,5,4,1,2,6,1,6,5,2,3,7,2,7,6,3,0,4,3,4,7};
    const float3 normals[5]={float3(0,1,0),float3(0,0,-1),float3(1,0,0),float3(0,0,1),float3(-1,0,0)};
    iid=visible[iid];
    float4 a=records[iid*4],b=records[iid*4+1],c=records[iid*4+2],d=records[iid*4+3];
    float3 local=corners[indices[vid]]*float3(b.x*.5,b.y,b.z*.5);
    float cs=cos(b.w),sn=sin(b.w);
    float3 p=float3(local.x*cs+local.z*sn,local.y,-local.x*sn+local.z*cs)+a.xyz-float3(u.x,0,u.y);
    uint face=vid/6;float3 n=normals[face];n=float3(n.x*cs+n.z*sn,n.y,-n.x*sn+n.z*cs);
    bool driving=mode.x>.5;float dist=driving?max(mode.x>1.5f?1.5f:2.5f,mode.z):110.0f;
    float3 camera=driving?float3(sin(u.w)*dist,mode.y+(mode.x>1.5f?max(1.8f,dist*.4f):max(2.8f,dist*.5f)),cos(u.w)*dist):float3(sin(u.w)*110,75,cos(u.w)*110);
    float3 target=driving?float3(-sin(u.w)*(mode.x>1.5f?.5f:4.0f),mode.y+1.2,-cos(u.w)*(mode.x>1.5f?.5f:4.0f)):float3(0,10,0);
    float3 forward=normalize(target-camera),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward),rel=p-camera;
    float z=dot(rel,forward),f=1.7320508,nearZ=.5,farZ=1600;
    BoroughOut o;o.position=float4(dot(rel,right)*f/max(u.z,.1f),dot(rel,up)*f,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
    float3 base=float3(c.z,c.w,d.x);
    o.color=mode.w>.5 ? base*(.42+.58*max(0.0f,dot(n,normalize(float3(-.4,.8,.55))))) : v9Fog(v9Decode(base)*v9Lighting(n,p.y,1,e),camera-p,e);
    o.uv=float2(face==1||face==3?local.x+b.x*.5:local.z+b.z*.5,local.y);
    o.legacy=mode.w;o.style=uint(a.w);o.face=face;o.seed=c.y;return o;
}
fragment float4 nycV8BoroughFragment(BoroughOut in [[stage_in]],constant V9Environment &e [[buffer(6)]]){
    if(in.face==0)return float4(in.color,1);
    float2 grid=in.uv/float2(in.style==1?2.8:2.4,in.style==2?4.8:3.5);
    float2 width=max(fwidth(grid),float2(.001));float2 limits=in.style==1?float2(.42,.4):float2(.28,.33);
    float fade=1-smoothstep(.15,.65,max(width.x,width.y));
    // Large screen footprints use explicit windows. Distant windows average
    // analytically instead of introducing aliasing or discarding buildings.
    float coverage=4*limits.x*limits.y;
    if(fade>.001){float2 mask=1-smoothstep(limits-width,limits+width,abs(fract(grid)-.5));coverage=mix(coverage,mask.x*mask.y,fade);}
    float3 pane=in.legacy>.5?float3(.13,.22,.28):v9Sky(.25,e)*.25;
    if(in.legacy<.5){float lit=step(.72,fract(sin(dot(floor(grid)+in.seed,float2(127.1,311.7)))*43758.5453));pane+=v9EnvRGB(0xffcf86)*lit*e.state.x*.38;}
    return float4(mix(in.color,pane,coverage*.65),1);
}

// The four uints match MTLDrawPrimitivesIndirectArguments. The CPU initializes
// all words before submission. Only instanceCount is atomically incremented.
struct BoroughArgs {uint vertexCount;atomic_uint instanceCount;uint vertexStart;uint baseInstance;};
kernel void nycV8CullBoroughs(const device float4 *records [[buffer(0)]],
    device uint *visible [[buffer(1)]],device BoroughArgs &args [[buffer(2)]],
    constant uint &count [[buffer(3)]],constant float4 &u [[buffer(4)]],constant float4 &mode [[buffer(5)]],
    uint tid [[thread_position_in_grid]]) {
    if(tid>=count)return;
    float4 a=records[tid*4],b=records[tid*4+1];
    bool driving=mode.x>.5;float dist=driving?max(mode.x>1.5f?1.5f:2.5f,mode.z):110.0f;
    float3 camera=driving?float3(sin(u.w)*dist,mode.y+(mode.x>1.5f?max(1.8f,dist*.4f):max(2.8f,dist*.5f)),cos(u.w)*dist):float3(sin(u.w)*110,75,cos(u.w)*110);
    float3 target=driving?float3(-sin(u.w)*(mode.x>1.5f?.5f:4.0f),mode.y+1.2,-cos(u.w)*(mode.x>1.5f?.5f:4.0f)):float3(0,10,0);
    float3 f=normalize(target-camera),r=normalize(cross(f,float3(0,1,0))),up=cross(r,f);
    float3 rel=a.xyz+float3(0,b.y*.5,0)-float3(u.x,0,u.y)-camera;
    float radius=length(b.xyz)*.5+0.01;
    float z=dot(rel,f),x=dot(rel,r),y=dot(rel,up),h=max(u.z,.1f)/1.7320508,v=1/1.7320508;
    if(z+radius<.5||z-radius>1600||abs(x)-z*h>radius*sqrt(1+h*h)||abs(y)-z*v>radius*sqrt(1+v*v))return;
    uint slot=atomic_fetch_add_explicit(&args.instanceCount,1,memory_order_relaxed);
    if(slot<count)visible[slot]=tid;
}
