#ifndef NYC_V9_ENVIRONMENT_H
#define NYC_V9_ENVIRONMENT_H
#include <metal_stdlib>
using namespace metal;
// Golden-hour source defaults: Engine/Scene/js/tsl-materials.js cityUniforms.
// Display-space approximation until a common HDR/linear render target is added.
inline float3 v9EnvRGB(uint c){return float3((c>>16)&255u,(c>>8)&255u,c&255u)/255.0;}
inline float3 v9Sun(){return normalize(float3(-.66,.34,-.67));}
inline float3 v9Sky(float elevation){
    return mix(v9EnvRGB(0xebd1b5),v9EnvRGB(0x2c568c),saturate(elevation*1.4));
}
inline float3 v9Lighting(float3 normal,float y){
    float3 n=normalize(normal);
    float canyon=mix(.72,1.0,smoothstep(0.0,65.0,y));
    float skyWeight=.55+.45*saturate(n.y*.5+.5);
    float3 ambient=float3(.67,.73,.82)*canyon*skyWeight;
    float3 sunlight=v9EnvRGB(0xffca92)*max(dot(n,v9Sun()),0.0f)*.68;
    float bounce=smoothstep(0.0,14.0,y)*(1-smoothstep(22.0,75.0,y));
    return ambient+sunlight+v9EnvRGB(0xe89c68)*bounce*.52*.16;
}
inline float3 v9Fog(float3 color,float3 viewVector){
    // Mild distance haze, not a substitute for missing geometry.
    float fog=1-exp(-max(0.0f,length(viewVector)-45.0f)*.00038);
    return mix(color,v9Sky(.10),fog);
}
#endif
