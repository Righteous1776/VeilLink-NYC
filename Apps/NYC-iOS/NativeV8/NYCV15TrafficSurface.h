#ifndef NYC_V15_TRAFFIC_SURFACE_H
#define NYC_V15_TRAFFIC_SURFACE_H
#include <metal_stdlib>

inline metal::float3 v15TrafficSurfaceRotate(metal::float3 p, metal::float2 angle) {
    float cp=metal::cos(angle.x),sp=metal::sin(angle.x);
    float cr=metal::cos(angle.y),sr=metal::sin(angle.y);
    float y=p.y*cp+p.z*sp;
    float z=p.z*cp-p.y*sp;
    return metal::float3(p.x*cr-y*sr,y*cr+p.x*sr,z);
}
#endif
