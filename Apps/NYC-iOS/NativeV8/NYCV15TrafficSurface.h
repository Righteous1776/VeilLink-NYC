#ifndef NYC_V15_TRAFFIC_SURFACE_H
#define NYC_V15_TRAFFIC_SURFACE_H
#include <metal_stdlib>

using namespace metal;
inline float3 v15TrafficSurfaceRotate(float3 p, float2 angle) {
    float cp=cos(angle.x),sp=sin(angle.x);
    float cr=cos(angle.y),sr=sin(angle.y);
    float y=p.y*cp+p.z*sp;
    float z=p.z*cp-p.y*sp;
    return float3(p.x*cr-y*sr,y*cr+p.x*sr,z);
}
#endif
