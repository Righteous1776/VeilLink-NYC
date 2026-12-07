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
struct V9Environment {float4 sun,sunColor,top,horizon,hemi,ground,state;};
inline float3 v9Sun(constant V9Environment &e){return e.sun.xyz;}
inline float3 v9Sky(float elevation,constant V9Environment &e){
    return mix(e.horizon.xyz,e.top.xyz,saturate(elevation*1.4));
}
inline float3 v9Lighting(float3 normal,float y,float visibility,constant V9Environment &e){
    float3 n=normalize(normal);
    float canyon=mix(.72,1.0,smoothstep(0.0,65.0,y));
    float skyWeight=.55+.45*saturate(n.y*.5+.5);
    float3 ambient=e.hemi.xyz*e.hemi.w*.65*canyon*skyWeight;
    float3 sunlight=e.sunColor.xyz*max(dot(n,v9Sun(e)),0.0f)*(e.sun.w*.2845f)*visibility;
    // Warm reflected street light reaches vertical canyon walls near ground;
    // do not inject the same warm bounce into upward-facing asphalt.
    float bounce=(1-smoothstep(14.0f,75.0f,max(0.0f,y)))*(.25f+.75f*(1-saturate(n.y)));
    return ambient+sunlight+e.ground.xyz*bounce*e.ground.w*.16;
}
inline float3 v9Fog(float3 color,float3 viewVector,constant V9Environment &e){
    // Mild distance haze, not a substitute for missing geometry.
    float tau=max(0.0f,length(viewVector)-45.0f)*e.state.z;
    float fog=1-exp(-tau*tau);
    return mix(color,v9Sky(.10,e),fog);
}
// World-anchored rain ripple slope, one deterministic event per 0.8 m cell.
// Bounded footprint filtering removes high frequency rings in distant pixels.
// Time uses an integer-period animation so the 3600 s weather clock wraps.
inline float v13WeatherHash(float2 p){return fract(sin(dot(p,float2(127.1,311.7)))*43758.5453);}
inline float v13SpatialCoverage(float2 p,float time){
    float t=fmod(time,3600.0f)*2*M_PI_F/3600.0f;
    float n=.5f+.28f*sin(p.x*.0007f+p.y*.00031f+t)+.18f*cos(p.y*.00091f-p.x*.00023f-t*2);
    return .18f+.82f*smoothstep(.18f,.82f,n);
}
// Direct-light correction relative to the CPU observer-local sun intensity.
// The sun ray is projected to the cloud slab midpoint. This is a coarse
// procedural transmittance field, not a ray-traced or texture shadow map.
inline float v13CloudVisibility(float3 world,constant V9Environment&e,constant float4&urban,constant float4&atmosphere){
    if(atmosphere.z<.5f||urban.z<.001f)return 1;
    float h=max(0.0f,1065.0f-world.y);
    float2 projected=world.xz+e.sun.xz*(h/max(.15f,e.sun.y));
    float local=v13SpatialCoverage(projected,urban.x);
    float reference=1-.76f*urban.z*(.4f+.6f*atmosphere.w);
    return (1-.76f*urban.z*(.4f+.6f*local))/max(.24f,reference);
}
inline float v13WaterSample(float2 p,constant float*water,float fallback){
    if(any(p<float2(-14000,-24000))||any(p>=float2(18000,28000)))return fallback;
    float2 q=clamp((p-float2(-14000,-24000))/2000.0f-.5f,float2(0),float2(15,25));
    uint2 a=uint2(floor(q)),b=min(a+1u,uint2(15,25));float2 t=fract(q);
    return mix(mix(water[a.y*16+a.x],water[a.y*16+b.x],t.x),
               mix(water[b.y*16+a.x],water[b.y*16+b.x],t.x),t.y);
}
inline float v14RoadWetness(float2 p,constant float*water,constant V9Environment&e,bool enabled){
    return enabled?max(saturate(e.sunColor.w),v13WaterSample(p,water,e.state.y)):e.state.y;
}
// Fade precipitation out above the procedural cloud ceiling; inside the
// layer the same attenuation is used for near and distant rain.
inline float v14RainAltitude(float y){return 1-smoothstep(680.0f,1450.0f,y);}
inline float2 v13RippleSlope(float2 world,float time,float rain,float footprint){
    float detail=1-smoothstep(.018f,.13f,footprint);
    if(rain<=.002f||detail<=.001f)return float2(0);
    float2 cell=floor(world/0.8f);
    float seed=v13WeatherHash(cell);
    float2 center=(cell+float2(.2f+.6f*v13WeatherHash(cell+17),.2f+.6f*v13WeatherHash(cell+43)))*.8f;
    float2 delta=world-center;
    float distance=length(delta);
    float age=fract(time*.5f+seed);
    float radius=.02f+.38f*age;
    float ring=distance-radius;
    float envelope=(1-smoothstep(.025f,.085f,abs(ring)))*(1-smoothstep(.65f,1.0f,age));
    float slope=sin(ring*62.0f)*envelope*detail*rain*.065f;
    return delta/max(distance,.004f)*slope;
}
// Bounded analytic low-beam footprint on actual upward road receivers.
 // Each descriptor is observer-relative centre X/Z, yaw, front bumper offset.
 // No beam shadow map: occlusion and physical photometry are future work.
inline float3 v14RoadHeadlights(float3 p,float3 normal,constant float4*lights,constant V9Environment&e){
    if(normal.y<.85f || e.state.x<=.35f)return float3(0);
    float darkness=smoothstep(.35f,1.15f,e.state.x),sum=0;
    for(uint i=0;i<6;i++){
        float4 a=lights[i];if(a.w<=0)continue;
        float2 f=float2(sin(a.z),cos(a.z)),r=float2(f.y,-f.x);
        float2 delta=p.xz-a.xy;float forward=dot(delta,f)-a.w;
        if(forward<0 || forward>32)continue;
        float side=dot(delta,r);
        float width=.7f+forward*.16f;
        float pair=exp(-pow((side-.68f)/width,2.0f))+exp(-pow((side+.68f)/width,2.0f));
        float envelope=smoothstep(0.0f,2.0f,forward)*(1-smoothstep(18.0f,32.0f,forward));
        sum+=pair*envelope/(1+.035f*forward*forward);
    }
    return float3(1.0f,.91f,.77f)*min(sum*.65f,1.5f)*darkness;
}
// GGX microfacet direct specular term (Schlick Fresnel, Smith masking).
// Existing diffuse/ambient and analytic city reflection are retained; not a
// full energy-conserving BRDF/IBL implementation.
inline float3 v9Specular(float3 n,float3 v,float3 base,float roughness,float metalness,float visibility,constant V9Environment &e){
    n=normalize(n);v=normalize(v);float3 l=v9Sun(e);
    float nv=max(dot(n,v),0.0f),nl=max(dot(n,l),0.0f);
    if(nv<=0||nl<=0||visibility<=0)return float3(0);
    float3 halfV=v+l;
    float3 hv=halfV/max(length(halfV),.0001f);
    float nh=saturate(dot(n,hv)),vh=saturate(dot(v,hv));
    float rough=clamp(roughness,.09f,1.0f),alpha=rough*rough,a2=alpha*alpha;
    float denom=nh*nh*(a2-1)+1;
    float D=a2/(M_PI_F*denom*denom+.00001f);
    float k=(rough+1)*(rough+1)/8;
    float G=(nv/(nv*(1-k)+k))*(nl/(nl*(1-k)+k));
    float3 f0=mix(float3(.04),saturate(base),saturate(metalness));
    float3 F=f0+(1-f0)*pow(1-vh,5.0f);
    float3 sun=e.sunColor.xyz*(e.sun.w*.2845f);
    return min(D*G*F*sun*nl*visibility/max(4*nv*nl,.0001f),float3(12));
}
// Observer-relative directional shadow space. The light points toward the sun.
// Shared transform for caster and receiver; Metal depth runs from 0 to 1.
inline float4 v9ShadowClip(float3 p,constant V9Environment &e){
    float3 sun=v9Sun(e),right=normalize(cross(float3(0,1,0),sun)),up=cross(sun,right);
    float3 rel=p-float3(0,60,0);
    return float4(dot(rel,right)/220.0,dot(rel,up)/220.0,.5-dot(rel,sun)/1000.0,1);
}
inline float v9ShadowVisibility(depth2d<float> map,float3 p,float3 normal,constant V9Environment &e){
    float4 clip=v9ShadowClip(p,e);
    float2 uv=clip.xy*float2(.5,-.5)+.5;
    if(any(uv<=.002)||any(uv>=.998)||clip.z<=0||clip.z>=1)return 1;
    constexpr sampler pc(filter::linear,address::clamp_to_edge,compare_func::less_equal);
    float2 texel=1.0/float2(map.get_width(),map.get_height());
    // Bound slope bias to the actual selected shadow resolution; same
    // nine PCF taps with a separable tent kernel instead of a box kernel.
    float resolutionScale=clamp(float(2048)*texel.x,1.0f,2.0f);
    float bias=(.00025f+.00075f*(1-saturate(dot(normalize(normal),v9Sun(e)))))*resolutionScale;
    float sum=0;
    for(int y=-1;y<=1;++y)for(int x=-1;x<=1;++x){
        float weight=float((2-abs(x))*(2-abs(y)));
        sum+=weight*map.sample_compare(pc,uv+float2(x,y)*texel,clip.z-bias);
    }
    float edge=1-smoothstep(.88,.995,max(abs(clip.x),abs(clip.y)));
    return mix(1.0,sum/16.0,edge);
}
#endif
