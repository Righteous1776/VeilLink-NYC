#include "NYCV9Environment.h"
#include "NYCV10Camera.h"
using namespace metal;
struct V13ContactOut {float4 position [[position]];float2 uv;};
vertex V13ContactOut nycV13ContactVertex(uint vid [[vertex_id]],uint iid [[instance_id]],
    constant float4 &u [[buffer(1)]],constant float4 *instances [[buffer(2)]],constant float4 &mode [[buffer(3)]]){
    const float2 corners[6]={float2(-.5,-.5),float2(.5,-.5),float2(-.5,.5),float2(-.5,.5),float2(.5,-.5),float2(.5,.5)};
    float4 pose=instances[iid*2],size=instances[iid*2+1];
    float2 q=corners[vid],local=q*size.xy;
    float c=cos(pose.w),s=sin(pose.w);
    // Source offset above the authoritative vehicle ground pose.
    float3 p=float3(local.x*c+local.y*s+pose.x-u.x,pose.y+.018f,-local.x*s+local.y*c+pose.z-u.y);
    float3 eye=v10CameraEye(u.w,mode),target=v10CameraTarget(u.w,mode);
    float3 forward=normalize(target-eye),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward);
    float3 rel=p-eye;
    float z=dot(rel,forward),f=1.7320508f,nearZ=.5f,farZ=1600.0f;
    V13ContactOut o;
    o.position=float4(dot(rel,right)*f/max(u.z,.1f),dot(rel,up)*f,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
    o.uv=q+.5f;return o;
}
fragment float4 nycV13ContactFragment(V13ContactOut in [[stage_in]]){
    // Original createContactShadowMaterial rounded-box mask.
    float2 p=abs((in.uv-.5f)*2.0f),q=p-float2(.64f,.70f);
    float d=length(max(q,float2(0)))+min(max(q.x,q.y),0.0f);
    float chassis=1-smoothstep(-.14f,.30f,d);
    float core=(1-smoothstep(.12f,.76f,p.x))*(1-smoothstep(.16f,.82f,p.y));
    float wheel=1-smoothstep(0.0f,.22f,length((p-float2(.68f,.56f))*float2(1.4f,1.0f)));
    float a=clamp(chassis*.72f+core*.18f+wheel*.18f,0.0f,.88f);
    if(a<.001f)discard_fragment();
    return float4(v9EnvRGB(0x020305),a);
}
