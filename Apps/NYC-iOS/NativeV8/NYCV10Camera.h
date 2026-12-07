#ifndef NYC_V10_CAMERA_H
#define NYC_V10_CAMERA_H
#include <metal_stdlib>
using namespace metal;
// mode.z < 0 encodes first-person eye height, otherwise chase distance.
// Shared by geometry, visibility, sky and screen-space reconstruction.
// First-person sedan mode.x = 1 + authoritative heading / 8.
// Model +X is the driver's left; offset is independent of look yaw.
inline float2 v13SedanSeat(float encoded){
    float a=M_PI_F-(encoded-1.0f)*8.0f;
    return float2(.38f*cos(a)-.12f*sin(a),-.38f*sin(a)-.12f*cos(a));
}
// Distinct opt-in V14 seat height code; legacy projection stays unchanged.
inline float v10NearPlane(float4 mode){
    return mode.x>.5f && mode.x<1.5f && abs(mode.z+1.20f)<.0001f && mode.w<.5f ? .08f:.5f;
}
inline float3 v10CameraEye(float yaw,float4 mode){
    if(mode.x<.5f)return float3(sin(yaw)*110,75,cos(yaw)*110);
    if(mode.z<0){
        float2 seat=mode.x<1.5f?v13SedanSeat(mode.x):float2(0);
        return float3(seat.x,mode.y-mode.z,seat.y);
    }
    float d=max(mode.x>1.5f?1.5f:2.5f,mode.z);
    return float3(sin(yaw)*d,mode.y+(mode.x>1.5f?max(1.8f,d*.4f):max(2.8f,d*.5f)),cos(yaw)*d);
}
inline float3 v10CameraTarget(float yaw,float4 mode){
    float3 eye=v10CameraEye(yaw,mode);
    float d=mode.x>1.5f?.5f:4.0f;
    float3 target=mode.x<.5f?float3(0,10,0):mode.z<0?eye+float3(-sin(yaw)*10,0,-cos(yaw)*10):float3(-sin(yaw)*d,mode.y+1.2f,-cos(yaw)*d);
    // Exact counterpart of V14CameraPitch.elevation on CPU.
    float pitch=clamp((mode.w-(mode.w>.5f?1.0f:0.0f))*4.0f,-.70f,.70f);
    if(pitch!=0.0f){
        float horizontal=length(target.xz-eye.xz);
        if(horizontal>.0001f)target.y=eye.y+horizontal*tan(clamp(atan2(target.y-eye.y,horizontal)+pitch,-1.20f,1.20f));
    }
    return target;
}
#endif
