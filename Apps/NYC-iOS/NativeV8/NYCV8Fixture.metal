#include <metal_stdlib>
using namespace metal;
struct V8Out { float4 position [[position]]; float3 color; };
vertex V8Out nycV8Vertex(uint vertexID [[vertex_id]], uint instanceID [[instance_id]],
    constant float4 *instances [[buffer(0)]], constant float4 &uniform [[buffer(1)]]) {
    const float3 corners[8] = {float3(-1,0,-1),float3(1,0,-1),float3(1,0,1),float3(-1,0,1),
        float3(-1,1,-1),float3(1,1,-1),float3(1,1,1),float3(-1,1,1)};
    const uint indices[36] = {0,2,1,0,3,2,4,5,6,4,6,7,0,1,5,0,5,4,1,2,6,1,6,5,2,3,7,2,7,6,3,0,4,3,4,7};
    float4 inst = instances[instanceID];
    bool player = inst.w > 0.5;
    float3 p = corners[indices[vertexID]];
    float width = player ? 0.13 : 0.46;
    float h = player ? 0.7 : 0.08 + 0.11*(5.0-inst.z);
    p = float3(inst.x+p.x*width, p.y*h, inst.y+p.z*width);
    float2 projected = float2(p.x-p.z,(p.x+p.z)*0.43+p.y*0.95);
    float scale = 0.15;
    float aspect = max(uniform.x,0.1f);
    float3 color = player ? float3(1,0.98,0.76) :
        inst.z < 1.5 ? float3(0.2,0.75,0.6) : inst.z < 2.5 ? float3(0.12,0.40,0.36) :
        inst.z < 3.5 ? float3(0.73,0.51,0.20) : float3(0.21,0.32,0.51);
    float shade = vertexID/6 == 1 ? 1.0 : (vertexID/6 % 2 ? 0.74 : 0.53);
    V8Out out;
    out.position = float4(projected.x*scale/aspect, projected.y*scale,clamp(0.5+(p.x+p.z)*0.025-p.y*0.02,0.01,0.99),1);
    out.color = color*shade;
    return out;
}
fragment float4 nycV8Fragment(V8Out in [[stage_in]]) { return float4(in.color,1); }
