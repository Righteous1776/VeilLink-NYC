#include "NYCV9Environment.h"
struct V9PostOut {float4 position [[position]];float2 uv;};
vertex V9PostOut nycV9PostVertex(uint i [[vertex_id]]){
    const float2 p[3]={float2(-1,-1),float2(3,-1),float2(-1,3)};
    V9PostOut o;o.position=float4(p[i],0,1);o.uv=p[i]*float2(.5,-.5)+.5;return o;
}
inline float3 v9Tone(float3 x){
    // ACES fitted curve, display-referred SDR output, not EDR/HDR display.
    x=max(x,0.0f);return saturate((x*(2.51*x+.03))/(x*(2.43*x+.59)+.14));
}
fragment float4 nycV9PostFragment(V9PostOut in [[stage_in]],texture2d<float> scene [[texture(0)]],
    constant uint &legacy [[buffer(0)]]){
    constexpr sampler linearSampler(filter::linear,address::clamp_to_edge);
    float3 c=scene.sample(linearSampler,in.uv).rgb;
    if(legacy!=0)return float4(saturate(c),1);
    return float4(saturate(v9Encode(v9Tone(c*1.05))),1);
}
