#include "NYCV9Environment.h"
vertex float4 nycV9MassShadow(uint vid [[vertex_id]],uint iid [[instance_id]],
    const device float4 *records [[buffer(0)]],constant float4 &u [[buffer(1)]],constant V9Environment &e [[buffer(6)]]) {
    const float3 corners[8]={float3(-1,-1,-1),float3(1,-1,-1),float3(1,-1,1),float3(-1,-1,1),
        float3(-1,1,-1),float3(1,1,-1),float3(1,1,1),float3(-1,1,1)};
    const uint indices[36]={0,2,1,0,3,2,4,5,6,4,6,7,0,1,5,0,5,4,1,2,6,1,6,5,2,3,7,2,7,6,3,0,4,3,4,7};
    float4 center=records[iid*3],dims=records[iid*3+1];
    float3 l=corners[indices[vid]]*dims.xyz*.5;
    float c=cos(dims.w),s=sin(dims.w);
    float3 p=float3(l.x*c+l.z*s,l.y,-l.x*s+l.z*c)+center.xyz-float3(u.x,0,u.y);
    // Road strips are receivers only (material >=6). Clip their whole primitive.
    if(center.w>=6)return float4(2,2,2,1);
    return v9ShadowClip(p,e);
}
vertex float4 nycV9StaticShadow(uint vid [[vertex_id]],const device float4 *vertices [[buffer(0)]],
    constant float4 &u [[buffer(1)]],constant float2 &origin [[buffer(2)]],constant V9Environment &e [[buffer(6)]]){
    return v9ShadowClip(vertices[vid].xyz+float3(origin.x-u.x,0,origin.y-u.y),e);
}

vertex float4 nycV9ShadowProbeVertex(uint i [[vertex_id]]){
    const float2 p[3]={float2(-1,-1),float2(3,-1),float2(-1,3)};
    return float4(p[i],0,1);
}
fragment float4 nycV9ShadowProbeFragment(float4 frag [[position]],depth2d<float> shadow [[texture(0)]],constant V9Environment &e [[buffer(6)]]){
    float3 sun=v9Sun(e),right=normalize(cross(float3(0,1,0),sun));
    float3 p=float3(0,60,0)-sun*20;
    if(frag.x>=1)p+=right*60;
    float visibility=v9ShadowVisibility(shadow,p,sun,e);
    return float4(visibility,visibility,visibility,1);
}

struct V15ShadowRoadVertex{packed_float3 xyz;packed_float2 uv;};
static_assert(sizeof(V15ShadowRoadVertex)==20,"compact shadow vertex stride");
vertex float4 nycV15PrimaryRoadShadow(uint vid [[vertex_id]],
    const device V15ShadowRoadVertex *vertices [[buffer(0)]],
    constant float4 &u [[buffer(1)]],constant float2 &origin [[buffer(2)]],
    const device ushort *indices [[buffer(4)]],constant V9Environment &e [[buffer(6)]]){
    return v9ShadowClip(float3(vertices[indices[vid]].xyz)+float3(origin.x-u.x,0,origin.y-u.y),e);
}
vertex float4 nycV15PrimaryFlat16Shadow(uint vid [[vertex_id]],
    const device float4 *vertices [[buffer(0)]],
    constant float4 &u [[buffer(1)]],constant float2 &origin [[buffer(2)]],
    const device ushort *indices [[buffer(4)]],constant V9Environment &e [[buffer(6)]]){
    return v9ShadowClip(vertices[indices[vid]].xyz+float3(origin.x-u.x,0,origin.y-u.y),e);
}
vertex float4 nycV15PrimaryFlat32Shadow(uint vid [[vertex_id]],
    const device float4 *vertices [[buffer(0)]],
    constant float4 &u [[buffer(1)]],constant float2 &origin [[buffer(2)]],
    const device uint *indices [[buffer(4)]],constant V9Environment &e [[buffer(6)]]){
    return v9ShadowClip(vertices[indices[vid]].xyz+float3(origin.x-u.x,0,origin.y-u.y),e);
}
