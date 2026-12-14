#include "NYCV10Camera.h"
#include "NYCV9Environment.h"
using namespace metal;
struct V15WalkerVertex {
    float4 positionU,normalV,joints,weights;
};
struct V15WalkerOut {
    float4 position [[position]];
    float3 normal;
    float2 uv;
    float3 world;
    float3 view;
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
// Shared by the production vertex function and the simulator skinning
// reference readback. No alternative diagnostic skinning implementation.
inline float4 v15WalkerBlend(const device float4x4* bones,uint count,float4 a,float4 b,V15WalkerVertex v,float4 point){
    float4 p=v15WalkerPair(bones,count,b,v,point);
    return a.w<0.9999f?mix(v15WalkerPair(bones,count,a,v,point),p,a.w):p;
}
struct V15WalkerProbeOut{float4 position,normal;};
kernel void nycV15WalkerProbe(const device V15WalkerVertex* vertices [[buffer(0)]],
    const device float4x4* bones [[buffer(2)]],
    constant float4* sample [[buffer(4)]],constant uint2& shape [[buffer(5)]],
    device V15WalkerProbeOut* output [[buffer(8)]],uint id [[thread_position_in_grid]]){
    if(id>=shape.y)return;
    V15WalkerVertex v=vertices[id];
    output[id].position=v15WalkerBlend(bones,shape.x,sample[0],sample[1],v,float4(v.positionU.xyz,1));
    output[id].normal=v15WalkerBlend(bones,shape.x,sample[0],sample[1],v,float4(v.normalV.xyz,0));
}
vertex V15WalkerOut nycV15WalkerVertex(uint vid [[vertex_id]],uint iid [[instance_id]],
    const device V15WalkerVertex* vertices [[buffer(0)]],constant float4& u [[buffer(1)]],
    const device float4x4* bones [[buffer(2)]],constant float4& mode [[buffer(3)]],
    constant float4* instances [[buffer(4)]],constant float4& config [[buffer(5)]]){
    V15WalkerVertex v=vertices[vid];
    float4 origin=instances[iid*3],a=instances[iid*3+1],b=instances[iid*3+2];
    uint count=uint(config.x);
    float4 point=float4(v.positionU.xyz,1),normal=float4(v.normalV.xyz,0);
    float3 p=v15WalkerBlend(bones,count,a,b,v,point).xyz;
    float3 n=v15WalkerBlend(bones,count,a,b,v,normal).xyz;
    p.y-=b.w;
    float c=cos(origin.w),s=sin(origin.w);
    p=float3(p.x*c+p.z*s,p.y,-p.x*s+p.z*c)+origin.xyz-float3(u.x,0,u.y);
    n=float3(n.x*c+n.z*s,n.y,-n.x*s+n.z*c);
    n=length(n)>1e-7f?normalize(n):float3(0,1,0);
    float3 eye=v10CameraEye(u.w,mode),forward=normalize(v10CameraTarget(u.w,mode)-eye);
    float3 right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward),rel=p-eye;
    float z=dot(rel,forward),nearZ=v10NearPlane(mode),farZ=1600;
    V15WalkerOut out;
    out.position=float4(dot(rel,right)*1.7320508/max(u.z,.1f),dot(rel,up)*1.7320508,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
    out.normal=n;out.uv=float2(v.positionU.w,v.normalV.w);out.world=p;out.view=eye-p;
    return out;
}
fragment float4 nycV15WalkerFragment(V15WalkerOut in [[stage_in]],texture2d<float> base [[texture(0)]],
    texture2d<float> normals [[texture(1)]],texture2d<float> material [[texture(2)]],
    depth2d<float> shadow [[texture(3)]],constant V9Environment& e [[buffer(6)]],
    constant float4& factor [[buffer(0)]],constant float4& surface [[buffer(1)]]){
    constexpr sampler s(coord::normalized,address::repeat,filter::linear,mip_filter::linear);
    float3 albedo=base.sample(s,in.uv).rgb*factor.rgb;
    float3 n=length(in.normal)>1e-7f?normalize(in.normal):float3(0,1,0);
    float3 dx=dfdx(in.world),dy=dfdy(in.world);
    float2 tx=dfdx(in.uv),ty=dfdy(in.uv);
    float det=tx.x*ty.y-tx.y*ty.x;
    if(surface.z>0.0f && abs(det)>1e-7f){
        float3 tangent=(dx*ty.y-dy*tx.y)/det;
        tangent-=n*dot(n,tangent);
        float tangentLength=length(tangent);
        if(tangentLength>1e-5f){
            tangent/=tangentLength;
            float3 bitangent=normalize(cross(n,tangent));
            float3 other=(dy*tx.x-dx*ty.x)/det;
            if(dot(bitangent,other)<0.0f)bitangent=-bitangent;
            float3 map=normals.sample(s,in.uv).xyz*2.0f-1.0f;
            map.xy*=surface.z;
            float3 mapped=tangent*map.x+bitangent*map.y+n*map.z;
            if(length(mapped)>1e-7f)n=normalize(mapped);
        }
    }
    float roughness=surface.x,metallic=surface.y;
    if(surface.w>0.5f){
        float3 packed=material.sample(s,in.uv).rgb;
        roughness*=packed.g;metallic*=packed.b;
    }
    roughness=clamp(roughness,0.08f,1.0f);metallic=clamp(metallic,0.0f,1.0f);
    float visibility=v9ShadowVisibility(shadow,in.world,n,e);
    float3 view=length(in.view)>1e-7f?normalize(in.view):float3(0,0,1);
    float3 diffuse=albedo*(1.0f-metallic)*v9Lighting(n,in.world.y,visibility,e);
    float3 specular=v9Specular(n,view,albedo,roughness,metallic,visibility,e);
    // Use the existing city environment in scene-linear HDR. Preserve
    // original maps and the common fog response at every admitted LOD.
    return float4(v9Fog(max(0.0f,diffuse+specular),in.view,e),1);
}
