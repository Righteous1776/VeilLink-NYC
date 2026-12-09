#include "NYCV10Camera.h"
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
vertex V15WalkerOut nycV15WalkerVertex(uint vid [[vertex_id]],uint iid [[instance_id]],
    const device V15WalkerVertex* vertices [[buffer(0)]],constant float4& u [[buffer(1)]],
    const device float4x4* bones [[buffer(2)]],constant float4& mode [[buffer(3)]],
    constant float4* instances [[buffer(4)]],constant float4& config [[buffer(5)]]){
    V15WalkerVertex v=vertices[vid];
    float4 origin=instances[iid*3],a=instances[iid*3+1],b=instances[iid*3+2];
    uint count=uint(config.x);
    float4 point=float4(v.positionU.xyz,1),normal=float4(v.normalV.xyz,0);
    float3 p=v15WalkerPair(bones,count,b,v,point).xyz;
    float3 n=v15WalkerPair(bones,count,b,v,normal).xyz;
    if(a.w<0.9999f){
        p=mix(v15WalkerPair(bones,count,a,v,point).xyz,p,a.w);
        n=mix(v15WalkerPair(bones,count,a,v,normal).xyz,n,a.w);
    }
    p.y-=b.w;
    float c=cos(origin.w),s=sin(origin.w);
    p=float3(p.x*c+p.z*s,p.y,-p.x*s+p.z*c)+origin.xyz-float3(u.x,0,u.y);
    n=normalize(float3(n.x*c+n.z*s,n.y,-n.x*s+n.z*c));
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
    constant float4& factor [[buffer(0)]],constant float4& surface [[buffer(1)]]){
    constexpr sampler s(coord::normalized,address::repeat,filter::linear,mip_filter::linear);
    float3 albedo=base.sample(s,in.uv).rgb*factor.rgb;
    float3 n=normalize(in.normal);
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
            n=normalize(tangent*map.x+bitangent*map.y+n*map.z);
        }
    }
    float roughness=surface.x,metallic=surface.y;
    if(surface.w>0.5f){
        float3 packed=material.sample(s,in.uv).rgb;
        roughness*=packed.g;metallic*=packed.b;
    }
    roughness=clamp(roughness,0.08f,1.0f);metallic=clamp(metallic,0.0f,1.0f);
    float3 l=normalize(float3(.42,.85,.31)),v=normalize(in.view),h=normalize(l+v);
    float nl=max(0.0f,dot(n,l)),nh=max(0.0f,dot(n,h)),vh=max(0.0f,dot(v,h));
    float3 f0=mix(float3(.04f),albedo,metallic);
    float3 f=f0+(1.0f-f0)*pow(1.0f-vh,5.0f);
    float a=roughness*roughness,a2=a*a,d=nh*nh*(a2-1.0f)+1.0f;
    float distribution=a2/max(0.01f,3.14159265f*d*d);
    float3 diffuse=albedo*(1.0f-metallic)*(.42f+.58f*nl);
    float3 specular=f*min(distribution*nl*.12f,.7f);
    return float4(diffuse+specular,1);
}
