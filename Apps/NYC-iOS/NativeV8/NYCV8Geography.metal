#include <metal_stdlib>
using namespace metal;
struct GeoOut { float4 position [[position]]; float3 color; };
// Local cell coordinates in meters, observer-relative origin in meters.
vertex GeoOut nycV8GeoVertex(uint i [[vertex_id]],
    const device float4 *points [[buffer(0)]],
    constant float4 &params [[buffer(1)]]) {
    const float4 v = points[i];
    const float2 p = (v.xy + params.xy) / 64.0;
    const float2 iso = float2(p.x-p.y,(p.x+p.y)*0.43);
    const float3 color = v.z < 1.5 ? float3(0.85,0.86,0.78) :
        v.z < 2.5 ? float3(0.29,0.67,0.60) :
        v.z < 3.5 ? float3(1,0.72,0.27) : float3(0.31,0.58,0.85);
    GeoOut out;
    out.position = float4(iso.x*0.15/max(params.z,0.1f),iso.y*0.15,0.65,1);
    out.color = color; return out;
}
fragment float4 nycV8GeoFragment(GeoOut in [[stage_in]]) { return float4(in.color,1); }
