#include "NYCV10Camera.h"
using namespace metal;
struct V15RetailLabelVertex {
    float4 position;
    float4 uv;
};
struct V15RetailLabelOut {
    float4 position [[position]];
    float2 uv;
};
vertex V15RetailLabelOut nycV15RetailLabelVertex(
    uint id [[vertex_id]],const device V15RetailLabelVertex* vertices [[buffer(0)]],
    constant float4& u [[buffer(1)]],constant float4& mode [[buffer(3)]]) {
    const V15RetailLabelVertex v=vertices[id];
    float3 p=v.position.xyz-float3(u.x,0,u.y);
    float3 eye=v10CameraEye(u.w,mode);
    float3 forward=normalize(v10CameraTarget(u.w,mode)-eye);
    float3 right=normalize(cross(forward,float3(0,1,0)));
    float3 up=cross(right,forward);
    float3 rel=p-eye;
    float z=dot(rel,forward),nearZ=v10NearPlane(mode),farZ=1600.0f;
    V15RetailLabelOut o;
    o.position=float4(dot(rel,right)*1.7320508f/max(u.z,.1f),
                      dot(rel,up)*1.7320508f,
                      z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
    o.uv=v.uv.xy;
    return o;
}
fragment float4 nycV15RetailLabelFragment(V15RetailLabelOut in [[stage_in]],
    texture2d<float> atlas [[texture(0)]]) {
    constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::linear);
    return float4(atlas.sample(s,in.uv).rgb*.85f,1);
}
