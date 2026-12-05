#include "NYCV9Environment.h"
using namespace metal;
struct StaticOut {float4 position [[position]];float3 color;float3 normal;float3 localPosition;float3 viewVector;float legacy [[flat]];};
vertex StaticOut nycV8StaticVertex(uint vid [[vertex_id]],const device float4 *vertices [[buffer(0)]],
    constant float4 &u [[buffer(1)]],constant float2 &origin [[buffer(2)]],constant float4 &mode [[buffer(3)]]) {
    const float4 v=vertices[vid];
    const uint first=(vid/3)*3;
    float3 a=vertices[first].xyz,b=vertices[first+1].xyz,c=vertices[first+2].xyz;
    float3 raw=cross(b-a,c-a);
    float3 n=raw/max(length(raw),1e-8f);
    float3 p=v.xyz+float3(origin.x-u.x,0,origin.y-u.y);
    const bool driving=mode.x>.5;
    float dist=driving?max(2.5f,mode.z):110.0f;
    float3 camera=driving ? float3(sin(u.w)*dist,mode.y+max(2.8f,dist*.5f),cos(u.w)*dist) : float3(sin(u.w)*110,75,cos(u.w)*110);
    float3 target=driving ? float3(-sin(u.w)*4,mode.y+1.2,-cos(u.w)*4) : float3(0,10,0);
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
    out.color=mode.w>.5 ? color*diffuse : color;
    out.normal=n;out.localPosition=p;out.viewVector=camera-p;out.legacy=mode.w;
    return out;
}
fragment float4 nycV8StaticFragment(StaticOut in [[stage_in]],depth2d<float> shadow [[texture(0)]],constant V9Environment &e [[buffer(6)]]) {
    if(in.legacy>.5)return float4(in.color,1);
    float vis=v9ShadowVisibility(shadow,in.localPosition,in.normal,e);
    return float4(v9Fog(v9Decode(in.color)*v9Lighting(in.normal,in.localPosition.y,vis,e),in.viewVector,e),1);
}
