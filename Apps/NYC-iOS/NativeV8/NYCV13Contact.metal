#include "NYCV9Environment.h"
#include "NYCV10Camera.h"
#include "NYCV15TrafficSurface.h"
using namespace metal;
struct V13ContactOut {float4 position [[position]];float2 uv;};
vertex V13ContactOut nycV13ContactVertex(uint vid [[vertex_id]],uint iid [[instance_id]],
    constant float4 &u [[buffer(1)]],constant float4 *instances [[buffer(2)]],constant float4 &mode [[buffer(3)]]){
    const float2 corners[6]={float2(-.5,-.5),float2(.5,-.5),float2(-.5,.5),float2(-.5,.5),float2(.5,-.5),float2(.5,.5)};
    float4 pose=instances[iid*2],size=instances[iid*2+1];
    float2 q=corners[vid],local=q*size.xy;
    float c=cos(pose.w),s=sin(pose.w);
    // Source offset above the authoritative vehicle ground pose.
    float3 surface=v15TrafficSurfaceRotate(float3(local.x,0,local.y),size.zw);
    float3 p=float3(surface.x*c+surface.z*s+pose.x-u.x,pose.y+surface.y+.018f,-surface.x*s+surface.z*c+pose.z-u.y);
    float3 eye=v10CameraEye(u.w,mode),target=v10CameraTarget(u.w,mode);
    float3 forward=normalize(target-eye),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward);
    float3 rel=p-eye;
    float z=dot(rel,forward),f=1.7320508f,nearZ=v10NearPlane(mode),farZ=1600.0f;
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

struct V13FlareOut {float4 position [[position]];float2 uv;float3 radiance [[flat]];};
vertex V13FlareOut nycV13FlareVertex(uint vid [[vertex_id]],uint iid [[instance_id]],
    constant float4 &u [[buffer(1)]],constant float4 *instances [[buffer(2)]],
    constant float4 &mode [[buffer(3)]],constant float &pixelScale [[buffer(4)]]){
    const float2 corners[6]={float2(-.5,-.5),float2(.5,-.5),float2(-.5,.5),float2(-.5,.5),float2(.5,-.5),float2(.5,.5)};
    float4 pose=instances[iid*2],variant=instances[iid*2+1];
    bool suv=variant.x>.5f,front=vid<12u;
    float side=(vid/6u)%2u==0u?-1.0f:1.0f;
    // Original BODY_SPECS lamp positions and traffic.js flare offset.
    float lx=side*(front?(suv?.64f:.59f):(suv?.745f:.575f));
    float ly=front?(suv?.86f:.69f):(suv?.985f:.795f);
    float lz=(suv?2.3f:2.25f)+.3f;lz=front?lz:-lz;
    float c=cos(pose.w),s=sin(pose.w);
    float3 origin=pose.xyz-float3(u.x,0,u.y);
    float3 eye=v10CameraEye(u.w,mode),target=v10CameraTarget(u.w,mode);
    float3 forward=normalize(target-eye),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward);
    float3 delta=origin-eye;
    float distance=max(length(delta),.001f);
    float facing=-dot(delta.xz,float2(s,c))/distance;
    float vis=.3f+.7f*smoothstep(-.3f,.6f,front?facing:-facing);
    float fade=saturate((distance-40.0f)/80.0f)/(1+pow(distance/2000.0f,2.0f));
    float size=max(.6f,distance*pixelScale*3.0f)*step(.000001f,fade);
    float2 q=corners[vid%6u];
    float3 lamp=v15TrafficSurfaceRotate(float3(lx,ly,lz),variant.yz);
    float3 center=origin+float3(lamp.x*c+lamp.z*s,lamp.y,-lamp.x*s+lamp.z*c);
    float3 rel=center-eye+(right*q.x+up*q.y)*size;
    float z=dot(rel,forward),f=1.7320508f,nearZ=v10NearPlane(mode),farZ=1600.0f;
    V13FlareOut o;
    o.position=float4(dot(rel,right)*f/max(u.z,.1f),dot(rel,up)*f,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
    o.uv=q+.5f;
    o.radiance=(front?float3(4.4f,4.1f,3.6f):float3(3.4f,.16f,.1f))*fade*vis;
    return o;
}
fragment float4 nycV13FlareFragment(V13FlareOut in [[stage_in]],constant V9Environment &e [[buffer(6)]]){
    float r=length((in.uv-.5f)*2.0f);
    float halo=pow(1-smoothstep(0.0f,1.0f,r),1.5f);
    float core=1-smoothstep(0.0f,.5f,r);
    float night=smoothstep(.35f,1.3f,e.state.x);
    return float4(in.radiance*(halo+core*2.0f)*night,0);
}
