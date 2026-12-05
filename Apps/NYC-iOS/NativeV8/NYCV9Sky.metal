#include "NYCV9Environment.h"
struct V9SkyOut {float4 position [[position]];float2 ndc;};
vertex V9SkyOut nycV9SkyVertex(uint i [[vertex_id]]){
    const float2 p[3]={float2(-1,-1),float2(3,-1),float2(-1,3)};
    V9SkyOut o;o.position=float4(p[i],.99999,1);o.ndc=p[i];return o;
}
fragment float4 nycV9SkyFragment(V9SkyOut in [[stage_in]],
    constant float4 &u [[buffer(1)]],constant float4 &mode [[buffer(3)]],constant V9Environment &e [[buffer(6)]]) {
    bool drive=mode.x>.5;float dist=drive?max(mode.x>1.5f?1.5f:2.5f,mode.z):110.0f;
    float3 eye=drive?float3(sin(u.w)*dist,mode.y+(mode.x>1.5f?max(1.8f,dist*.4f):max(2.8f,dist*.5f)),cos(u.w)*dist):float3(sin(u.w)*110,75,cos(u.w)*110);
    float3 target=drive?float3(-sin(u.w)*(mode.x>1.5f?.5f:4.0f),mode.y+1.2,-cos(u.w)*(mode.x>1.5f?.5f:4.0f)):float3(0,10,0);
    float3 f=normalize(target-eye),r=normalize(cross(f,float3(0,1,0))),up=cross(r,f);
    float3 ray=normalize(f+r*in.ndc.x*max(u.z,.1f)/1.7320508+up*in.ndc.y/1.7320508);
    float3 color=v9Sky(max(0.0f,ray.y),e);
    float sun=max(dot(ray,v9Sun(e)),0.0f);
    color+=e.sunColor.xyz*(1-e.state.w)*(pow(sun,24.0f)*.22+smoothstep(.99985f,.99997f,sun)*6.0);
    return float4(color,1);
}
