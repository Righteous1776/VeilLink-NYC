#ifndef NYC_V9_LAMPS_H
#define NYC_V9_LAMPS_H
#include "NYCV9Environment.h"
struct V9LampSet {float4 records[36];};
inline float3 v9LocalLights(float3 p,float3 n,constant V9LampSet &lamps){
    float3 light=0;
    for(uint i=0;i<12;i++){
        float4 a=lamps.records[i*3],b=lamps.records[i*3+1],c=lamps.records[i*3+2];
        if(b.w<=0||a.w<=0)continue;
        float3 delta=a.xyz-p;
        float d2=dot(delta,delta);
        if(d2>=a.w*a.w)continue;
        float distance=max(sqrt(d2),.25f),falloff=1-smoothstep(a.w*.65,a.w,distance);
        float3 l=delta/distance;
        float angle=c.w>1.5f?.84f:.96f,penumbra=c.w>1.5f?.80f:.82f;
        float cone=c.w>.5?smoothstep(cos(angle),cos(angle*(1-penumbra)),dot(-l,c.xyz)):1;
        float diffuse=max(dot(normalize(n),l),0.0f);
        light+=b.xyz*b.w*.17f*falloff*cone*diffuse/max(pow(distance,c.w>1.5f?1.30f:c.w>.5?1.25f:1.35f),1.0f);
    }
    return light;
}
#endif
