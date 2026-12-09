#include <metal_stdlib>
using namespace metal;
struct GalleryVertex {
    float4 position;
    float4 color;
};
struct GalleryUniform {
    float4 eye;
    float4 right;
    float4 up;
    float4 forward;
    float4 projection;
    float4 translation;
    float4 rotation;
};
struct GalleryVarying {
    float4 position [[position]];
    float4 color;
    float distance;
};
vertex GalleryVarying v15_gallery_vertex(
    uint id [[vertex_id]],
    constant GalleryVertex *vertices [[buffer(0)]],
    constant GalleryUniform &u [[buffer(1)]]) {
    float3 p = vertices[id].position.xyz;
    float c = u.rotation.x, s = u.rotation.y;
    p = float3(c*p.x-s*p.z,p.y,s*p.x+c*p.z) + u.translation.xyz;
    float3 relative = p-u.eye.xyz;
    float z = dot(relative,u.forward.xyz);
    float x = dot(relative,u.right.xyz);
    float y = dot(relative,u.up.xyz);
    float near = u.projection.z, far = u.projection.w;
    GalleryVarying out;
    out.position = float4(x*u.projection.x,y*u.projection.y,
                          (far*z-far*near)/(far-near),z);
    out.color = vertices[id].color;
    out.distance = length(relative);
    return out;
}
fragment float4 v15_gallery_fragment(GalleryVarying in [[stage_in]]) {
    float fog = smoothstep(20.0,70.0,in.distance)*0.48;
    return float4(mix(in.color.rgb,float3(0.035,0.055,0.10),fog),1);
}
