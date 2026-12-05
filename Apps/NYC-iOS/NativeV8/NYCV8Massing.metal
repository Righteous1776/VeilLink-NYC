#include <metal_stdlib>
using namespace metal;
struct MassOut { float4 position [[position]]; float3 color; };
vertex MassOut nycV8MassVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
    const device float4 *records [[buffer(0)]], constant float4 &u [[buffer(1)]]) {
    const float3 corners[8]={float3(-1,-1,-1),float3(1,-1,-1),float3(1,-1,1),float3(-1,-1,1),
        float3(-1,1,-1),float3(1,1,-1),float3(1,1,1),float3(-1,1,1)};
    const uint indices[36]={0,2,1,0,3,2,4,5,6,4,6,7,0,1,5,0,5,4,1,2,6,1,6,5,2,3,7,2,7,6,3,0,4,3,4,7};
    const float3 normals[6]={float3(0,-1,0),float3(0,1,0),float3(0,0,-1),float3(1,0,0),float3(0,0,1),float3(-1,0,0)};
    const float3 palette[7]={float3(.73,.65,.52),float3(.55,.29,.22),float3(.38,.24,.18),float3(.19,.35,.47),
        float3(.25,.27,.29),float3(.58,.61,.64),float3(.18,.19,.21)};
    float4 center=records[iid*3], dims=records[iid*3+1], info=records[iid*3+2];
    float3 p=corners[indices[vid]]*dims.xyz*.5;
    float cs=cos(dims.w),sn=sin(dims.w);
    p=float3(p.x*cs+p.z*sn,p.y,-p.x*sn+p.z*cs)+center.xyz-float3(u.x,0,u.y);
    float3 n=normals[vid/6]; n=float3(n.x*cs+n.z*sn,n.y,-n.x*sn+n.z*cs);
    float3 camera=float3(sin(u.w)*110,75,cos(u.w)*110);
    float3 forward=normalize(float3(0,10,0)-camera);
    float3 right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward);
    float3 rel=p-camera;
    float z=dot(rel,forward),f=1.7320508,nearZ=.5,farZ=1000;
    MassOut out;
    out.position=float4(dot(rel,right)*f/max(u.z,.1f),dot(rel,up)*f,
        z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
    uint mat=min(uint(center.w),6u);
    float diffuse=.38+.62*max(0.0f,dot(n,normalize(float3(-.4,.8,.55))));
    out.color=palette[mat]*diffuse*(.85+.3*info.y);
    return out;
}
fragment float4 nycV8MassFragment(MassOut in [[stage_in]]) {return float4(in.color,1);}
