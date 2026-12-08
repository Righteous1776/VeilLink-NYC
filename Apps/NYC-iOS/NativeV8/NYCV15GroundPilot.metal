#include <metal_stdlib>
using namespace metal;
struct V15PilotUniform {
    float4x4 viewProjection;
    float4 origin;
};
struct V15PilotOut {
    float4 position [[position]];
    float3 local;
    float3 color;
};
vertex V15PilotOut nycV15GroundPilotVertex(uint id [[vertex_id]],
    const device float4 *vertices [[buffer(0)]],
    constant V15PilotUniform &u [[buffer(1)]]) {
    float4 v=vertices[id];
    float3 p=v.xyz+u.origin.xyz;
    uint rgb=uint(v.w);
    V15PilotOut out;
    out.position=u.viewProjection*float4(p,1);
    out.local=p;
    out.color=float3((rgb>>16)&255,(rgb>>8)&255,rgb&255)/255.0;
    return out;
}
fragment half4 nycV15GroundPilotFragment(V15PilotOut in [[stage_in]]) {
    float3 n=normalize(cross(dfdx(in.local),dfdy(in.local)));
    if(n.y<0)n=-n;
    float light=0.48+0.52*max(0.0,dot(n,normalize(float3(-0.5,0.8,0.3))));
    float fog=smoothstep(100.0,225.0,length(in.local.xz));
    float3 color=mix(in.color*light,float3(.55,.66,.73),fog);
    return half4(half3(color),1);
}
