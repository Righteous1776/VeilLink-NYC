#ifndef NYC_V9_ROAD_H
#define NYC_V9_ROAD_H
#include "NYCV9Environment.h"
// Source: tsl-materials.js hash2D, noise2D, roadPuddleField,
// roadWetMasks and createRoadSurfaceMaterial. World-anchored coordinates.
inline float roadHash(float2 p){return fract(sin(dot(p,float2(127.1,311.7)))*43758.5453);}
inline float roadNoise(float2 p){
    float2 i=floor(p),f=fract(p),u=f*f*(3-2*f);
    return mix(mix(roadHash(i),roadHash(i+float2(1,0)),u.x),
               mix(roadHash(i+float2(0,1)),roadHash(i+float2(1,1)),u.x),u.y);
}
inline float roadField(float2 p){
    return roadNoise(p*float2(.095,.075))*.52+
           roadNoise(p*float2(.25,.22)+float2(19.4,11.8))*.34+
           roadNoise(p*.68+float2(-7.3,29.1))*.14+
           (1-smoothstep(1.4,4.2,length(p-float2(1.6,122.8))))*.10;
}
inline float3 roadMasks(float field,float w){
    float level=mix(.86,.56,saturate((w-.1)/.55));
    return float3(smoothstep(level-.09,level-.015,field),
                  smoothstep(level,level+.022,field)*smoothstep(.1,.22,w),
                  smoothstep(.2,.8,w));
}
struct V14SurfaceSample {float3 color,normal,arm;float weight;};
inline V14SurfaceSample v14SurfaceSample(float2 p,float3 view,float enabled,texture2d<float> color,texture2d<float> normal,texture2d<float> arm,float metres){
    V14SurfaceSample s={float3(0),float3(0,0,1),float3(1,1,0),0};
    if(enabled<.5f||length(view)>=85.0f)return s;
    constexpr sampler sam(address::repeat,filter::linear,mip_filter::linear);
    float2 uv=p/metres;
    s.color=color.sample(sam,uv).rgb;
    s.normal=normal.sample(sam,uv).xyz*2-1;
    s.arm=arm.sample(sam,uv).rgb;
    s.weight=.55f*(1-smoothstep(22.0f,85.0f,length(view)));
    return s;
}
// Smooth world-space variation, shared by coarse and full road geometry.
// No screen-space noise or abrupt material boundaries during cell streaming.
inline V14SurfaceSample v14RoadSurface(float2 p,float3 view,float enabled,
    texture2d<float> patchedColor,texture2d<float> patchedNormal,texture2d<float> patchedARM,
    texture2d<float> asphaltColor,texture2d<float> asphaltNormal,texture2d<float> asphaltARM){
    V14SurfaceSample s=v14SurfaceSample(p,view,enabled,patchedColor,patchedNormal,patchedARM,4.0f);
    if(s.weight<=0.0f)return s;
    float region=smoothstep(.25f,.75f,roadNoise(p*.028f));
    if(region<=.001f)return s;
    V14SurfaceSample a=v14SurfaceSample(p,view,enabled,asphaltColor,asphaltNormal,asphaltARM,4.0f);
    s.color=mix(s.color,a.color,region);
    s.normal=normalize(mix(s.normal,a.normal,region)+float3(0,0,1e-5f));
    s.arm=mix(s.arm,a.arm,region);
    return s;
}
inline float3 v14SurfaceNormal(float3 n,V14SurfaceSample s,float amount){
    return normalize(n+float3(s.normal.x,0,-s.normal.y)*s.weight*amount);
}
inline float3 roadRadiance(float2 p,float3 n,float3 viewVector,float vis,float wetness,thread float &reflectionWeight,constant V9Environment &e,float time,float rain,V14SurfaceSample surface){
    float coverage=v13SpatialCoverage(p,time);
    if(rain>.002f){rain*=coverage;}
    float3 wet=roadMasks(roadField(p),wetness);
    float damp=wet.x,puddle=wet.y,film=wet.z;
    float pixelSize=length(fwidth(p)),dist=length(viewVector);
    float detail=1-smoothstep(22.0,240.0,dist);
    float grain=mix(.5,roadNoise(p*16),1-smoothstep(.02,.06,pixelSize));
    float fine=mix(.5,roadNoise(p*3.2),1-smoothstep(.12,.4,pixelSize));
    float patch=roadNoise(p*.18);
    float stain=smoothstep(.52,.84,roadNoise(p*.42))*detail;
    float seam=(1-smoothstep(0.0,.04,abs(patch-.52)))*.42*detail;
    float3 base=mix(v9EnvRGB(0x2b2e33),v9EnvRGB(0x464a51),fine*.36+grain*.22+patch*.26);
    base*=(1-stain*.32)*(1-seam);
    // Small patch boundaries and fine aggregate variation, faded by pixel
    // footprint. No geometry or collision change and no new texture.
    float fineDetail=(1-smoothstep(.008f,.036f,pixelSize))*detail;
    float aggregate=roadNoise(p*54.0f);
    float repair=roadNoise(p*.72f+float2(31.0f,17.0f));
    float repairEdge=(1-smoothstep(.009f,.026f,abs(repair-.65f)))*smoothstep(.58f,.78f,patch);
    base*=mix(1.0f,.87f+.26f*aggregate,fineDetail)*(1-.16f*repairEdge*detail);
    base=mix(base,v9EnvRGB(0x35383d),smoothstep(.65f,.71f,repair)*smoothstep(.58f,.78f,patch)*.16f*detail);
    float2 cell=floor(p/14),center=(cell+float2(roadHash(cell+13.7),roadHash(cell+29.1))*.6+.2)*14;
    float md=length(p-center),mh=(1-smoothstep(.52,.60,md))*step(.66,roadHash(cell))*detail;
    base=mix(base,v9EnvRGB(0x4a433c)*(sin(md*36)*.15+.85),mh);
    base=mix(base,surface.color,surface.weight)*mix(1.0f,surface.arm.r,surface.weight*.5f);
    base*=mix(mix(1.0,.72,damp),.60,puddle)*mix(1.0,.8,film);
    float dryRough=mix(.94f,clamp(surface.arm.g,.25f,1.0f),surface.weight);
    float rough=mix(mix(dryRough,.38,max(film*.9,damp*.8)),.1,puddle);
    n=v14SurfaceNormal(n,surface,.7f*(1-puddle)*(1-film*.6f));
    float3 view=normalize(viewVector);
    float fresnel=pow(1-saturate(view.y),5.0f)*.98+.02;
    float metal=clamp(fresnel*1.6,0.0,.85)*max(puddle,film*.6);
    // Derivative-filtered height gradient approximation to the original
    // 3.2 mm and 1.6 mm aggregate bump. Standing water flattens the relief.
    float h=((roadNoise(p*8.5)-.5)*.0032*(1-smoothstep(.025,.08,pixelSize))+
             (roadNoise(p*36)-.5)*.0016*(1-smoothstep(.006,.02,pixelSize))*(1-film*.6))*(1-puddle);
    float2 dx=dfdx(p),dy=dfdy(p);
    float det=dx.x*dy.y-dx.y*dy.x;
    if(abs(det)>1e-8){
        float2 grad=float2(dfdx(h)*dy.y-dfdy(h)*dx.y,dx.x*dfdy(h)-dy.x*dfdx(h))/det;
        n=normalize(n-float3(clamp(grad.x,-.3,.3),0,clamp(grad.y,-.3,.3)));
    }
    // Rain perturbs the existing wet surface only; dry source parity is unchanged.
    if(rain>.002f){
        float2 ripple=v13RippleSlope(p,time,rain,pixelSize)*max(puddle,film*.35f);
        n=normalize(n+float3(ripple.x,0,ripple.y));
    }
    float3 color=base*v9Lighting(n,0,vis,e);
    color+=v9Specular(n,view,base,rough,metal,vis,e);
    // Analytic sky reflection only: no screen-space scene reflections yet.
    float3 reflected=reflect(-view,n);
    float3 sky=v9Sky(saturate(reflected.y),e);
    float reflectWeight=fresnel*max(puddle*.9,film*.28);
    reflectionWeight=reflectWeight;
    return mix(color,sky,reflectWeight);
}
#endif
