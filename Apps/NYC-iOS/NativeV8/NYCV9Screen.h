#ifndef NYC_V9_SCREEN_H
#define NYC_V9_SCREEN_H
#include "NYCV9Environment.h"
#include "NYCV10Camera.h"
struct V9ScreenParams {float4 camera;float4 mode;uint4 flags;};
inline float v9ViewDepth(float depth,float n){
    constexpr float f=1600.0f;
    return f*n/max(f-depth*(f-n),.0001f);
}
inline float3 v9ViewPoint(float2 uv,float depth,float aspect,float nearPlane){
    float z=v9ViewDepth(depth,nearPlane);float2 ndc=uv*float2(2,-2)+float2(-1,1);
    return float3(ndc.x*z*aspect/1.7320508,ndc.y*z/1.7320508,z);
}
inline float2 v9Project(float3 p,float aspect){
    return float2(p.x*1.7320508/(p.z*aspect),p.y*1.7320508/p.z)*float2(.5,-.5)+.5;
}
inline bool v9Inside(float2 uv){return all(uv>float2(.002))&&all(uv<float2(.998));}
inline uint2 v9Pixel(float2 uv,uint2 size){return min(uint2(saturate(uv)*float2(size)),size-1);}
// Actual scene depth bounds precipitation, independently of AO/SSR flags.
inline float v13RainVisibility(float sceneZ,float layerZ){
    return smoothstep(layerZ+.15f,layerZ+1.5f,sceneZ);
}
inline float3 v13ViewToWorld(float3 point,V9ScreenParams p){
    float3 eye=v10CameraEye(p.camera.w,p.mode);
    float3 target=v10CameraTarget(p.camera.w,p.mode);
    float3 f=normalize(target-eye),r=normalize(cross(f,float3(0,1,0))),up=cross(r,f);
    return float3(p.camera.x,0,p.camera.y)+eye+r*point.x+up*point.y+f*point.z;
}
inline float3 v13WorldDirectionToView(float3 dir,V9ScreenParams p){
    float3 eye=v10CameraEye(p.camera.w,p.mode);
    float3 target=v10CameraTarget(p.camera.w,p.mode);
    float3 f=normalize(target-eye),r=normalize(cross(f,float3(0,1,0))),up=cross(r,f);
    return float3(dot(dir,r),dot(dir,up),dot(dir,f));
}
inline float3 v9CameraUp(V9ScreenParams p){
    float3 eye=v10CameraEye(p.camera.w,p.mode);
    float3 target=v10CameraTarget(p.camera.w,p.mode);
    float3 f=normalize(target-eye),r=normalize(cross(f,float3(0,1,0))),up=cross(r,f);
    return float3(r.y,up.y,f.y);
}
// Search an actual depth intersection along the reflected ray; sky and
// offscreen misses preserve the material's existing analytic fallback.
inline float3 v9TraceReflection(depth2d<float> depth,float3 start,float3 ray,float aspect,uint steps,float nearPlane){
    constexpr sampler nearestS(filter::nearest,address::clamp_to_edge);
    float prevT=.35f,prevGap=-1e5f;
    bool hadFront=false;
    for(uint i=0;i<steps;i++){
        float t=.55f+float(i)*.46f+float(i*i)*.095f;
        float3 p=start+ray*t;
        if(p.z<=nearPlane)return float3(0);
        float2 uv=v9Project(p,aspect);if(!v9Inside(uv))return float3(0);
        float raw=depth.sample(nearestS,uv);
        if(raw>=.999999f){hadFront=true;prevT=t;prevGap=-1e5f;continue;}
        float gap=p.z-v9ViewDepth(raw,nearPlane);
        if(gap<0){hadFront=true;prevT=t;prevGap=gap;continue;}
        if(hadFront && prevGap<0 && gap<=max(1.5f,t*.18f)){
            float lo=prevT,hi=t;
            for(uint j=0;j<4;j++){
                float mid=(lo+hi)*.5f;float3 q=start+ray*mid;
                float raw2=depth.sample(nearestS,v9Project(q,aspect));
                if(q.z>v9ViewDepth(raw2,nearPlane))hi=mid;else lo=mid;
            }
            float3 q=start+ray*hi;float2 hit=v9Project(q,aspect);
            float raw2=depth.sample(nearestS,hit);
            float error=q.z-v9ViewDepth(raw2,nearPlane);
            if(raw2<.999999f&&error>=-.05f&&error<max(.35f,t*.035f)){
                float edge=smoothstep(0.0f,.10f,min(min(hit.x,hit.y),min(1-hit.x,1-hit.y)));
                return float3(hit,edge*(1-smoothstep(40.0f,90.0f,hi)));
            }
        }
        prevGap=gap;prevT=t;
    }
    return float3(0);
}
inline float v9ContactAO(depth2d<float> depth,float2 uv,float3 center,float aspect,float nearPlane){
    constexpr sampler nearestS(filter::nearest,address::clamp_to_edge);
    float2 pixel=1.0/float2(depth.get_width(),depth.get_height());
    float2 dirs[4]={float2(1,0),float2(0,1),float2(-1,0),float2(0,-1)};
    float sum=0;
    // Short-range screen-space contact darkening, not full hemisphere SSAO.
    float radius=clamp(1.7320508*.55f/max(center.z,.5f)*float(depth.get_height())*.5f,2.0f,20.0f);
    for(uint i=0;i<4;i++){
        float2 q=uv+dirs[i]*pixel*radius;if(!v9Inside(q))continue;
        float raw=depth.sample(nearestS,q);if(raw>=.999999f)continue;
        float3 p=v9ViewPoint(q,raw,aspect,nearPlane);float delta=center.z-p.z;
        float range=length(p-center);
        sum+=smoothstep(.025f,.18f,delta)*(1-smoothstep(.45f,1.4f,range));
    }
    return 1-sum*.065f;
}
#endif
