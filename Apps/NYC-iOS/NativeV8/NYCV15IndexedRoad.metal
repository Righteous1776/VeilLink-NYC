#include <metal_stdlib>
using namespace metal;
struct V15IndexedRoadUniform { float4x4 matrix; };
struct V15IndexedRoadOut {
    float4 position [[position]];
    float3 color,normal;
    float2 uv;
};
static float decode10(uint bits) {
    int n=int(bits&1023u);
    return float(n>=512?n-1024:n)/511.0f;
}
vertex V15IndexedRoadOut nycV15IndexedRoadVertex(uint id [[vertex_id]],
    const device float4 *p [[buffer(0)]],
    constant V15IndexedRoadUniform &u [[buffer(1)]],
    const device uint *a [[buffer(2)]]){
    float4 v=p[id];
    uint rgb=uint(v.w),q=a[id*3];
    V15IndexedRoadOut o;
    o.position=u.matrix*float4(v.xyz,1.0f);
    o.color=float3((rgb>>16)&255u,(rgb>>8)&255u,rgb&255u)/255.0f;
    float3 n=float3(decode10(q),decode10(q>>10),decode10(q>>20));
    o.normal=dot(n,n)>1e-8f?normalize(n):float3(0,1,0);
    o.uv=float2(as_type<float>(a[id*3+1]),as_type<float>(a[id*3+2]));
    return o;
}
fragment half4 nycV15IndexedRoadFragment(V15IndexedRoadOut in [[stage_in]]){
    float light=.52f+.48f*max(0.0f,dot(normalize(in.normal),normalize(float3(-.5,.8,.3))));
    return half4(half3(in.color*light),1);
}
