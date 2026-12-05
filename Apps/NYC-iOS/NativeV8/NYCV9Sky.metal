#include "NYCV9Environment.h"
#include "NYCV10Camera.h"
struct V9SkyOut {float4 position [[position]];float2 ndc;};
vertex V9SkyOut nycV9SkyVertex(uint i [[vertex_id]]){
    const float2 p[3]={float2(-1,-1),float2(3,-1),float2(-1,3)};
    V9SkyOut o;o.position=float4(p[i],.99999,1);o.ndc=p[i];return o;
}
fragment float4 nycV9SkyFragment(V9SkyOut in [[stage_in]],
    constant float4 &u [[buffer(1)]],constant float4 &mode [[buffer(3)]],constant V9Environment &e [[buffer(6)]]) {
    float3 eye=v10CameraEye(u.w,mode);
    float3 target=v10CameraTarget(u.w,mode);
    float3 f=normalize(target-eye),r=normalize(cross(f,float3(0,1,0))),up=cross(r,f);
    float3 ray=normalize(f+r*in.ndc.x*max(u.z,.1f)/1.7320508+up*in.ndc.y/1.7320508);
    float3 color=v9Sky(max(0.0f,ray.y),e);
    float sun=max(dot(ray,v9Sun(e)),0.0f);
    color+=e.sunColor.xyz*(1-e.state.w)*(pow(sun,24.0f)*.22+smoothstep(.99985f,.99997f,sun)*6.0);
    return float4(color,1);
}
