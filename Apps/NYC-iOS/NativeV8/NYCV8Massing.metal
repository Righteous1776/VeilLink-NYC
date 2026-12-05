#include <metal_stdlib>
using namespace metal;
// Native facade preview. Exact original box dimensions and wall classifications;
// this is an initial material approximation, not the full TSL shader port.
struct MassOut {
    float4 position [[position]];
    float3 color;
    float2 wallUV;
    float wallHeight;
    uint material [[flat]];
    uint wallKind [[flat]];
    float seed [[flat]];
    uint face [[flat]];
};
vertex MassOut nycV8MassVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
    const device float4 *records [[buffer(0)]], constant float4 &u [[buffer(1)]], constant float4 &mode [[buffer(3)]]) {
    const float3 corners[8]={float3(-1,-1,-1),float3(1,-1,-1),float3(1,-1,1),float3(-1,-1,1),
        float3(-1,1,-1),float3(1,1,-1),float3(1,1,1),float3(-1,1,1)};
    const uint indices[36]={0,2,1,0,3,2,4,5,6,4,6,7,0,1,5,0,5,4,1,2,6,1,6,5,2,3,7,2,7,6,3,0,4,3,4,7};
    const float3 normals[6]={float3(0,-1,0),float3(0,1,0),float3(0,0,-1),float3(1,0,0),float3(0,0,1),float3(-1,0,0)};
    const float3 palette[8]={float3(.73,.65,.52),float3(.55,.29,.22),float3(.38,.24,.18),float3(.19,.35,.47),
        float3(.25,.27,.29),float3(.58,.61,.64),float3(.18,.19,.21),float3(.95,.58,.14)};
    float4 center=records[iid*3],dims=records[iid*3+1],info=records[iid*3+2];
    uint face=vid/6;
    float3 local=corners[indices[vid]]*dims.xyz*.5;
    float cs=cos(dims.w),sn=sin(dims.w);
    float3 p=float3(local.x*cs+local.z*sn,local.y,-local.x*sn+local.z*cs)+center.xyz-float3(u.x,0,u.y);
    float3 n=normals[face]; n=float3(n.x*cs+n.z*sn,n.y,-n.x*sn+n.z*cs);
    const bool driving=mode.x>.5;
    float dist=driving?max(2.5f,mode.z):110.0f;
    float3 camera=driving ? float3(sin(u.w)*dist,mode.y+max(2.8f,dist*.5f),cos(u.w)*dist) : float3(sin(u.w)*110,75,cos(u.w)*110);
    float3 target=driving ? float3(-sin(u.w)*4,mode.y+1.2,-cos(u.w)*4) : float3(0,10,0);
    float3 forward=normalize(target-camera);
    float3 right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward);
    float3 rel=p-camera;
    float z=dot(rel,forward),f=1.7320508,nearZ=.5,farZ=1000;
    MassOut out;
    out.position=float4(dot(rel,right)*f/max(u.z,.1f),dot(rel,up)*f,
        z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
    uint mat=min(uint(center.w),7u);
    float diffuse=.38+.62*max(0.0f,dot(n,normalize(float3(-.4,.8,.55))));
    out.color=palette[mat]*diffuse*(.85+.3*info.y);
    uint wallIndex=face==2?2u:face==3?1u:face==4?3u:0u;
    out.wallKind=(uint(info.z)>>(wallIndex*3u))&7u;
    out.wallUV=float2((face==2||face==4)?local.x+dims.x*.5:local.z+dims.z*.5,local.y+dims.y*.5);
    out.wallHeight=dims.y; out.material=mat; out.seed=info.w; out.face=face;
    return out;
}
fragment float4 nycV8MassFragment(MassOut in [[stage_in]]) {
    if(in.face<2||in.material>=6||in.wallKind>=3)return float4(in.color,1);
    const float widths[6]={2.6,2.4,2.2,2.7,2.5,2.9};
    const float floors[6]={3.7,3.5,3.4,3.9,3.8,4.1};
    float2 grid=in.wallUV/float2(widths[in.material],floors[in.material]);
    float2 q=fract(grid);
    float2 fw=max(fwidth(grid),float2(.001));
    float2 edge=abs(q-.5);
    float2 limits=in.material>=3?float2(.43,.40):float2(.31,.34);
    float2 mask=1.0-smoothstep(limits-fw,limits+fw,edge);
    float window=mask.x*mask.y;
    // Analytic low-detail average avoids shimmer in distant facade windows.
    float fade=1.0-smoothstep(.15,.7,max(fw.x,fw.y));
    window=mix(4.0*limits.x*limits.y,window,fade);
    float hash=fract(sin(dot(floor(grid),float2(12.9898,78.233))+in.seed)*43758.5453);
    float3 glass=mix(float3(.08,.14,.19),float3(.28,.38,.45),hash*.65);
    if(in.wallKind==2)glass*=.8;
    if(in.wallKind==0 && in.wallUV.y<3.2)glass=mix(glass,float3(.35,.27,.16),.40);
    return float4(mix(in.color,glass,window*.82),1);
}
