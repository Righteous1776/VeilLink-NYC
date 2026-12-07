#include "NYCV9Environment.h"
#include "NYCV10Camera.h"
using namespace metal;
struct V13SteamOut {
    float4 position [[position]];
    float2 uv;
    float3 viewVector;
    float life [[flat]];
    float fade [[flat]];
};
vertex V13SteamOut nycV13SteamVertex(uint vid [[vertex_id]],uint iid [[instance_id]],
    const device float4 *puffs [[buffer(0)]],constant float4 &u [[buffer(1)]],constant float4 &mode [[buffer(3)]]){
    const float2 corners[6]={float2(-.5,-.5),float2(.5,-.5),float2(-.5,.5),float2(-.5,.5),float2(.5,-.5),float2(.5,.5)};
    float4 a=puffs[iid*2],b=puffs[iid*2+1];
    float3 camera=v10CameraEye(u.w,mode),target=v10CameraTarget(u.w,mode);
    float3 forward=normalize(target-camera),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward);
    float2 q=corners[vid];
    float3 p=a.xyz+(right*q.x+up*q.y)*a.w,rel=p-camera;
    float z=dot(rel,forward),f=1.7320508f,nearZ=v10NearPlane(mode),farZ=1600.0f;
    V13SteamOut o;
    o.position=float4(dot(rel,right)*f/max(u.z,.1f),dot(rel,up)*f,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
    float c=cos(b.y),s=sin(b.y);
    float2 rotated=float2(q.x*c-q.y*s,q.x*s+q.y*c);
    o.uv=float2(rotated.x+.5f,.5f-rotated.y);o.viewVector=camera-p;o.life=b.x;o.fade=b.z;
    return o;
}
fragment float4 nycV13SteamFragment(V13SteamOut in [[stage_in]],texture2d<float> cloud [[texture(7)]],constant V9Environment &e [[buffer(6)]]){
    constexpr sampler smp(coord::normalized,address::clamp_to_edge,filter::linear,mip_filter::linear);
    float4 tex=cloud.sample(smp,in.uv);
    float l=in.life;
    float nozzle=(1-smoothstep(0.0f,.32f,l))*.32f;
    float shade=saturate(tex.g*.52f+tex.r*.48f+nozzle);
    float3 shadow=mix(v9EnvRGB(0x8e9baa),e.top.xyz,.22f);
    float3 mid=mix(v9EnvRGB(0xdbe2ea),e.horizon.xyz,.18f);
    float3 lit=mix(float3(1),e.sunColor.xyz,.22f);
    float3 base=mix(mix(shadow,mid,smoothstep(0.0f,.55f,shade)),lit,smoothstep(.42f,.96f,shade));
    float alpha=clamp(tex.a*smoothstep(0.0f,.08f,l)*pow(saturate(1-l),1.45f)*(1+.22f*(1-smoothstep(.02f,.30f,l)))*.44f,0.0f,.72f)*in.fade;
    if(alpha<.001f)discard_fragment();
    return float4(v9Fog(base,in.viewVector,e),alpha);
}

// Source PlaneGeometry(54,92) and Euler XYZ (.12, rotY, rotZ).
struct V13ShaftOut {
    float4 position [[position]];
    float2 uv;
    float3 normal;
    float3 viewVector;
};
inline float3 v13ShaftRotate(float3 p,float3 a){
    float3 c=cos(a),s=sin(a);
    p=float3(c.z*p.x-s.z*p.y,s.z*p.x+c.z*p.y,p.z);
    p=float3(c.y*p.x+s.y*p.z,p.y,-s.y*p.x+c.y*p.z);
    return float3(p.x,c.x*p.y-s.x*p.z,s.x*p.y+c.x*p.z);
}
vertex V13ShaftOut nycV13ShaftVertex(uint vid [[vertex_id]],uint iid [[instance_id]],
    constant float4 *rows [[buffer(0)]],constant float4 &u [[buffer(1)]],constant float4 &mode [[buffer(3)]]){
    const float2 corners[6]={float2(-.5,-.5),float2(.5,-.5),float2(-.5,.5),float2(-.5,.5),float2(.5,-.5),float2(.5,.5)};
    float4 origin=rows[iid*2],angles=rows[iid*2+1];
    float2 q=corners[vid];
    float3 p=origin.xyz+v13ShaftRotate(float3(q*float2(54,92),0),angles.xyz)-float3(u.x,0,u.y);
    float3 eye=v10CameraEye(u.w,mode),target=v10CameraTarget(u.w,mode);
    float3 forward=normalize(target-eye),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward);
    float3 rel=p-eye;
    float z=dot(rel,forward),f=1.7320508f,nearZ=v10NearPlane(mode),farZ=1600.0f;
    V13ShaftOut o;
    o.position=float4(dot(rel,right)*f/max(u.z,.1f),dot(rel,up)*f,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
    o.uv=q+.5f;o.normal=v13ShaftRotate(float3(0,0,1),angles.xyz);o.viewVector=eye-p;return o;
}
inline float v13ShaftNoise(float2 p){
    float2 i=floor(p),f=fract(p);f=f*f*(3-2*f);
    float a=v13WeatherHash(i),b=v13WeatherHash(i+float2(1,0)),c=v13WeatherHash(i+float2(0,1)),d=v13WeatherHash(i+1);
    return mix(mix(a,b,f.x),mix(c,d,f.x),f.y)*2-1;
}
fragment float4 nycV13ShaftFragment(V13ShaftOut in [[stage_in]],constant V9Environment &e [[buffer(6)]],constant float &time [[buffer(9)]]){
    float radial=1-smoothstep(.18f,.96f,length((in.uv-.5f)*2));
    float rays=v13ShaftNoise(float2(in.uv.x*7.5f+time*.06f,in.uv.y*1.8f))*.45f+.55f;
    float angle=smoothstep(.15f,.65f,abs(dot(normalize(in.viewVector),normalize(in.normal))));
    float sunActive=clamp(1.45f-e.state.x*.95f,.08f,1.0f);
    float a=radial*rays*angle*sunActive*.065f;
    return float4(mix(e.sunColor.xyz,e.horizon.xyz,.35f),a);
}
