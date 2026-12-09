#include <metal_stdlib>
using namespace metal;

// Opt-in diagnostic ABI. Position and UV are the original Float32 words.
// Face color and packed normal are restored per triangle. The gather
// path intentionally does not require fragment primitive_id support.
struct V15FaceRoadVertex {
    packed_float3 xyz;
    packed_float2 uv;
};
struct V15FaceRoadUniform {
    float4x4 matrix;
};
struct V15FaceRoadOut {
    float4 position [[position]];
    float3 color;
    float3 normal;
    float2 uv;
};
static_assert(sizeof(V15FaceRoadVertex)==20, "V15 compact vertex stride");
static float faceDecode10(uint bits) {
    int n=int(bits&1023u);
    return float(n>=512?n-1024:n)/511.0f;
}
vertex V15FaceRoadOut nycV15FaceRoadVertex(uint vertexID [[vertex_id]],
    const device V15FaceRoadVertex *vertices [[buffer(0)]],
    constant V15FaceRoadUniform &u [[buffer(1)]],
    const device ushort *indices [[buffer(2)]],
    const device uint2 *faces [[buffer(3)]]) {
    const uint face=vertexID/3u;
    const V15FaceRoadVertex v=vertices[indices[vertexID]];
    const uint2 packed=faces[face];
    const uint rgb=uint(as_type<float>(packed.x));
    const uint q=packed.y;
    float3 n=float3(faceDecode10(q),faceDecode10(q>>10),faceDecode10(q>>20));
    V15FaceRoadOut o;
    o.position=u.matrix*float4(float3(v.xyz),1.0f);
    o.color=float3((rgb>>16)&255u,(rgb>>8)&255u,rgb&255u)/255.0f;
    o.normal=dot(n,n)>1e-8f?normalize(n):float3(0,1,0);
    o.uv=float2(v.uv);
    return o;
}
fragment half4 nycV15FaceRoadFragment(V15FaceRoadOut in [[stage_in]]) {
    float light=.52f+.48f*max(0.0f,dot(normalize(in.normal),normalize(float3(-.5,.8,.3))));
    return half4(half3(in.color*light),1);
}
