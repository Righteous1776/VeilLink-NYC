#include "NYCV10Camera.h"
using namespace metal;
struct V15WalkerVertex {
    float4 positionU,normalV,joints,weights;
};
struct V15WalkerOut {
    float4 position [[position]];
    float3 normal;
    float2 uv;
    float distance;
};
inline float4 v15WalkerSkin(const device float4x4* bones,uint joints,uint frame,V15WalkerVertex v,float4 point){
    float4 result=0;
    for(uint i=0;i<4;i++){
        if(v.weights[i]>0)result+=(bones[frame*joints+uint(v.joints[i])]*point)*v.weights[i];
    }
    return result;
}
inline float4 v15WalkerPair(const device float4x4* bones,uint joints,float4 frame,V15WalkerVertex v,float4 point){
    return mix(v15WalkerSkin(bones,joints,uint(frame.x),v,point),v15WalkerSkin(bones,joints,uint(frame.y),v,point),frame.z);
}
vertex V15WalkerOut nycV15WalkerVertex(uint vid [[vertex_id]],uint iid [[instance_id]],
    const device V15WalkerVertex* vertices [[buffer(0)]],constant float4& u [[buffer(1)]],
    const device float4x4* bones [[buffer(2)]],constant float4& mode [[buffer(3)]],
    constant float4* instances [[buffer(4)]],constant float4& config [[buffer(5)]]){
    V15WalkerVertex v=vertices[vid];
    float4 origin=instances[iid*3],a=instances[iid*3+1],b=instances[iid*3+2];
    uint count=uint(config.x);
    float4 point=float4(v.positionU.xyz,1),normal=float4(v.normalV.xyz,0);
    float3 p=mix(v15WalkerPair(bones,count,a,v,point),v15WalkerPair(bones,count,b,v,point),a.w).xyz;
    float3 n=mix(v15WalkerPair(bones,count,a,v,normal),v15WalkerPair(bones,count,b,v,normal),a.w).xyz;
    p.y-=config.y;
    float c=cos(origin.w),s=sin(origin.w);
    p=float3(p.x*c+p.z*s,p.y,-p.x*s+p.z*c)+origin.xyz-float3(u.x,0,u.y);
    n=normalize(float3(n.x*c+n.z*s,n.y,-n.x*s+n.z*c));
    float3 eye=v10CameraEye(u.w,mode),forward=normalize(v10CameraTarget(u.w,mode)-eye);
    float3 right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward),rel=p-eye;
    float z=dot(rel,forward),nearZ=v10NearPlane(mode),farZ=1600;
    V15WalkerOut out;
    out.position=float4(dot(rel,right)*1.7320508/max(u.z,.1f),dot(rel,up)*1.7320508,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
    out.normal=n;out.uv=float2(v.positionU.w,v.normalV.w);out.distance=length(rel);
    return out;
}
fragment float4 nycV15WalkerFragment(V15WalkerOut in [[stage_in]],texture2d<float> base [[texture(0)]],constant float4& factor [[buffer(0)]]){
    constexpr sampler s(coord::normalized,address::repeat,filter::linear,mip_filter::linear);
    float4 albedo=base.sample(s,in.uv)*factor;
    float light=.48f+.52f*max(0.0f,dot(normalize(in.normal),normalize(float3(.42,.85,.31))));
    return float4(albedo.rgb*light,1);
}
