#include "NYCV9Environment.h"
vertex float4 nycV9MassShadow(uint vid [[vertex_id]],uint iid [[instance_id]],
    const device float4 *records [[buffer(0)]],constant float4 &u [[buffer(1)]]) {
    const float3 corners[8]={float3(-1,-1,-1),float3(1,-1,-1),float3(1,-1,1),float3(-1,-1,1),
        float3(-1,1,-1),float3(1,1,-1),float3(1,1,1),float3(-1,1,1)};
    const uint indices[36]={0,2,1,0,3,2,4,5,6,4,6,7,0,1,5,0,5,4,1,2,6,1,6,5,2,3,7,2,7,6,3,0,4,3,4,7};
    float4 center=records[iid*3],dims=records[iid*3+1];
    float3 l=corners[indices[vid]]*dims.xyz*.5;
    float c=cos(dims.w),s=sin(dims.w);
    float3 p=float3(l.x*c+l.z*s,l.y,-l.x*s+l.z*c)+center.xyz-float3(u.x,0,u.y);
    // Road strips are receivers only (material >=6). Clip their whole primitive.
    if(center.w>=6)return float4(2,2,2,1);
    return v9ShadowClip(p);
}
vertex float4 nycV9StaticShadow(uint vid [[vertex_id]],const device float4 *vertices [[buffer(0)]],
    constant float4 &u [[buffer(1)]],constant float2 &origin [[buffer(2)]]){
    return v9ShadowClip(vertices[vid].xyz+float3(origin.x-u.x,0,origin.y-u.y));
}
