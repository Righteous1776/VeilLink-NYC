#ifndef NYC_V9_ENVIRONMENT_H
#define NYC_V9_ENVIRONMENT_H
#include <metal_stdlib>
using namespace metal;
// Golden-hour source defaults: Engine/Scene/js/tsl-materials.js cityUniforms.
// Scene-referred linear radiance. Legacy branches bypass this conversion.
inline float3 v9Decode(float3 c){
    c=max(c,0.0f);return select(c/12.92,pow((c+.055)/1.055,float3(2.4)),c>0.04045);
}
inline float3 v9Encode(float3 c){
    c=max(c,0.0f);return select(c*12.92,1.055*pow(c,float3(1.0/2.4))-.055,c>0.0031308);
}
inline float3 v9EnvRGB(uint c){return v9Decode(float3((c>>16)&255u,(c>>8)&255u,c&255u)/255.0);}
inline float3 v9Sun(){return normalize(float3(-.66,.34,-.67));}
inline float3 v9Sky(float elevation){
    return mix(v9EnvRGB(0xebd1b5),v9EnvRGB(0x2c568c),saturate(elevation*1.4));
}
inline float3 v9Lighting(float3 normal,float y,float visibility=1.0f){
    float3 n=normalize(normal);
    float canyon=mix(.72,1.0,smoothstep(0.0,65.0,y));
    float skyWeight=.55+.45*saturate(n.y*.5+.5);
    float3 ambient=float3(.42,.49,.63)*canyon*skyWeight;
    float3 sunlight=v9EnvRGB(0xffca92)*max(dot(n,v9Sun()),0.0f)*1.65*visibility;
    float bounce=smoothstep(0.0,14.0,y)*(1-smoothstep(22.0,75.0,y));
    return ambient+sunlight+v9EnvRGB(0xe89c68)*bounce*.52*.16;
}
inline float3 v9Fog(float3 color,float3 viewVector){
    // Mild distance haze, not a substitute for missing geometry.
    float fog=1-exp(-max(0.0f,length(viewVector)-45.0f)*.00038);
    return mix(color,v9Sky(.10),fog);
}
// Observer-relative directional shadow space. The light points toward the sun.
// Shared transform for caster and receiver; Metal depth runs from 0 to 1.
inline float4 v9ShadowClip(float3 p){
    float3 sun=v9Sun(),right=normalize(cross(float3(0,1,0),sun)),up=cross(sun,right);
    float3 rel=p-float3(0,60,0);
    return float4(dot(rel,right)/220.0,dot(rel,up)/220.0,.5-dot(rel,sun)/1000.0,1);
}
inline float v9ShadowVisibility(depth2d<float> map,float3 p,float3 normal){
    float4 clip=v9ShadowClip(p);
    float2 uv=clip.xy*float2(.5,-.5)+.5;
    if(any(uv<=.002)||any(uv>=.998)||clip.z<=0||clip.z>=1)return 1;
    constexpr sampler pc(filter::linear,address::clamp_to_edge,compare_func::less_equal);
    float bias=.00035+.0010*(1-saturate(dot(normalize(normal),v9Sun())));
    float2 texel=1.0/float2(map.get_width(),map.get_height());
    float sum=0;
    for(int y=-1;y<=1;++y)for(int x=-1;x<=1;++x)
        sum+=map.sample_compare(pc,uv+float2(x,y)*texel,clip.z-bias);
    float edge=1-smoothstep(.88,.995,max(abs(clip.x),abs(clip.y)));
    return mix(1.0,sum/9.0,edge);
}
#endif
