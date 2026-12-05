#ifndef NYC_V10_CAMERA_H
#define NYC_V10_CAMERA_H
#include <metal_stdlib>
using namespace metal;
// mode.z < 0 encodes first-person eye height, otherwise chase distance.
// Shared by geometry, visibility, sky and screen-space reconstruction.
inline float3 v10CameraEye(float yaw,float4 mode){
    if(mode.x<.5f)return float3(sin(yaw)*110,75,cos(yaw)*110);
    if(mode.z<0)return float3(0,mode.y-mode.z,0);
    float d=max(mode.x>1.5f?1.5f:2.5f,mode.z);
    return float3(sin(yaw)*d,mode.y+(mode.x>1.5f?max(1.8f,d*.4f):max(2.8f,d*.5f)),cos(yaw)*d);
}
inline float3 v10CameraTarget(float yaw,float4 mode){
    if(mode.x<.5f)return float3(0,10,0);
    if(mode.z<0)return float3(-sin(yaw)*10,mode.y-mode.z,-cos(yaw)*10);
    float d=mode.x>1.5f?.5f:4.0f;
    return float3(-sin(yaw)*d,mode.y+1.2f,-cos(yaw)*d);
}
#endif
