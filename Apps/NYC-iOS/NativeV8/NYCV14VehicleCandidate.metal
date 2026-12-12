#include "NYCV9Environment.h"
#include "NYCV10Camera.h"
#include "NYCV15TrafficSurface.h"
using namespace metal;
// Isolated candidate pipeline. Same camera and environment convention as V8.
// UV derivatives produce a tangent basis without discarding quantized normals.
struct V14DrawUniform {
    float4x4 model;
    float4x4 normalMatrix;
    float4 cameraParams,mode;
    float4 baseColor,emissive,brdf,coat,glass,flags;
    float4 sheen;
    float4 uvBase0,uvBase1,uvMR0,uvMR1,uvNormal0,uvNormal1,uvAO0,uvAO1,uvEmissive0,uvEmissive1;
};
struct V14DrawOut {
    float4 position [[position]];
    float3 world,normal,view;
    float2 uv,uv1;
    float4 traffic [[flat]];
};
vertex V14DrawOut nycV14VehicleVertex(uint id [[vertex_id]],
    const device packed_float3 *positions [[buffer(0)]],
    const device packed_float3 *normals [[buffer(1)]],
    const device packed_float2 *uv [[buffer(2)]],
    const device packed_float2 *uv1 [[buffer(3)]],
    constant V14DrawUniform& d [[buffer(5)]]) {
    V14DrawOut out;
    float3 p=(d.model*float4(float3(positions[id]),1)).xyz;
    float3 n=normalize((d.normalMatrix*float4(float3(normals[id]),0)).xyz);
    float3 camera=v10CameraEye(d.cameraParams.w,d.mode);
    float3 target=v10CameraTarget(d.cameraParams.w,d.mode);
    float3 forward=normalize(target-camera),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward);
    float3 rel=p-camera;float z=dot(rel,forward),f=1.7320508f,nearZ=v10NearPlane(d.mode),farZ=1600.0f;
    out.position=float4(dot(rel,right)*f/max(d.cameraParams.z,.1f),dot(rel,up)*f,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
    out.world=p;out.normal=n;out.view=camera-p;
    uint uvMask=uint(d.flags.x);
    out.uv=(uvMask&1u)?float2(uv[id]):float2(0);
    out.uv1=(uvMask&2u)?float2(uv1[id]):float2(0);out.traffic=float4(0);
    return out;
}
// One immutable indexed primitive per draw; observer-relative transforms
// are supplied as a bounded float4 array (position, heading).
inline float3 v14TrafficRotateX(float3 p,float phase){
    float c=cos(phase),s=sin(phase);return float3(p.x,p.y*c-p.z*s,p.y*s+p.z*c);
}
inline float3 v14TrafficWorld(float3 p,float4 a){
    float c=cos(a.w),s=sin(a.w);return float3(p.x*c+p.z*s,p.y,-p.x*s+p.z*c)+a.xyz;
}
vertex V14DrawOut nycV14TrafficVertex(uint id [[vertex_id]],uint iid [[instance_id]],
    const device packed_float3 *positions [[buffer(0)]],
    const device packed_float3 *normals [[buffer(1)]],
    const device packed_float2 *uv [[buffer(2)]],
    const device packed_float2 *uv1 [[buffer(3)]],
    constant V14DrawUniform& d [[buffer(5)]],
    constant float4 *instances [[buffer(8)]],constant float *phases [[buffer(9)]],constant float4 &pivot [[buffer(10)]],constant float4 *states [[buffer(11)]],constant float2 *surface [[buffer(12)]]){
    V14DrawOut out;
    float3 local=(d.model*float4(float3(positions[id]),1)).xyz;
    float3 normal=normalize((d.normalMatrix*float4(float3(normals[id]),0)).xyz);
    if(pivot.w>.5f){local=v14TrafficRotateX(local-pivot.xyz,phases[iid])+pivot.xyz;normal=v14TrafficRotateX(normal,phases[iid]);}
    local=v15TrafficSurfaceRotate(local,surface[iid]);
    normal=v15TrafficSurfaceRotate(normal,surface[iid]);
    float4 a=instances[iid];float c=cos(a.w),s=sin(a.w);
    float3 p=v14TrafficWorld(local,a);
    float3 n=float3(normal.x*c+normal.z*s,normal.y,-normal.x*s+normal.z*c);
    float3 camera=v10CameraEye(d.cameraParams.w,d.mode),target=v10CameraTarget(d.cameraParams.w,d.mode);
    float3 forward=normalize(target-camera),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward);
    float3 rel=p-camera;float z=dot(rel,forward),f=1.7320508f,nearZ=v10NearPlane(d.mode),farZ=1600.0f;
    out.position=float4(dot(rel,right)*f/max(d.cameraParams.z,.1f),dot(rel,up)*f,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
    out.world=p;out.normal=n;out.view=camera-p;
    uint uvMask=uint(d.flags.x);
    out.uv=(uvMask&1u)?float2(uv[id]):float2(0);
    out.uv1=(uvMask&2u)?float2(uv1[id]):float2(0);out.traffic=states[iid];
    return out;
}
vertex float4 nycV14TrafficShadowVertex(uint id [[vertex_id]],uint iid [[instance_id]],
    const device packed_float3 *positions [[buffer(0)]],constant float4x4 &model [[buffer(5)]],
    constant V9Environment &e [[buffer(6)]],constant float4 *instances [[buffer(8)]],
    constant float *phases [[buffer(9)]],constant float4 &pivot [[buffer(10)]],constant float2 *surface [[buffer(12)]]){
    float3 p=(model*float4(float3(positions[id]),1)).xyz;
    if(pivot.w>.5f)p=v14TrafficRotateX(p-pivot.xyz,phases[iid])+pivot.xyz;
    return v9ShadowClip(v14TrafficWorld(v15TrafficSurfaceRotate(p,surface[iid]),instances[iid]),e);
}
vertex float4 nycV14VehicleShadowVertex(uint id [[vertex_id]],
    const device packed_float3 *positions [[buffer(0)]],
    constant float4x4 &model [[buffer(5)]],constant V9Environment &e [[buffer(6)]]){
    return v9ShadowClip((model*float4(float3(positions[id]),1)).xyz,e);
}
inline float2 v15VehicleUV(V14DrawOut in,float4 row0,float4 row1){
    float2 uv=row0.w>.5f?in.uv1:in.uv;
    return float2(dot(row0.xy,uv)+row0.z,dot(row1.xy,uv)+row1.z);
}
fragment float4 nycV14VehicleFragment(V14DrawOut in [[stage_in]],bool front [[front_facing]],
    constant V14DrawUniform& d [[buffer(5)]],constant V9Environment& e [[buffer(6)]],
    depth2d<float> shadow [[texture(0)]],texture2d<float> baseMap [[texture(1)]],texture2d<float> mrMap [[texture(2)]],
    texture2d<float> normalMap [[texture(3)]],texture2d<float> aoMap [[texture(4)]],
    texture2d<float> emissiveMap [[texture(5)]]) {
    constexpr sampler smp(address::repeat,filter::linear,mip_filter::linear);
    uint flags=uint(d.flags.y);
    float4 base=d.baseColor;
    if(d.coat.w>.5f)base.rgb=in.traffic.rgb;
    if(flags&1u)base*=baseMap.sample(smp,v15VehicleUV(in,d.uvBase0,d.uvBase1));
    if(d.flags.z>.5f && base.a<d.glass.w)discard_fragment();
    float rough=d.brdf.y,metalness=d.brdf.x;
    if(flags&2u){float4 mr=mrMap.sample(smp,v15VehicleUV(in,d.uvMR0,d.uvMR1));rough*=mr.g;metalness*=mr.b;}
    float3 n=normalize(in.normal)*(front?1.0f:-1.0f);
    if(flags&4u){
        float2 normalUV=v15VehicleUV(in,d.uvNormal0,d.uvNormal1);
        float3 dx=dfdx(in.world),dy=dfdy(in.world);float2 ux=dfdx(normalUV),uy=dfdy(normalUV);
        float det=ux.x*uy.y-ux.y*uy.x;
        if(abs(det)>1e-8f){
            float3 t=(dx*uy.y-dy*ux.y)/det;t-=n*dot(t,n);
            if(length(t)>1e-5f){
                t=normalize(t);
                float3 b=normalize(cross(n,t))*sign(det);
                float3 nm=normalMap.sample(smp,normalUV).xyz*2-1;nm.xy*=d.brdf.z;
                n=normalize(t*nm.x+b*nm.y+n*nm.z);
            }
        }
    }
    float ao=(flags&8u)?mix(1.0f,aoMap.sample(smp,v15VehicleUV(in,d.uvAO0,d.uvAO1)).r,d.brdf.w):1.0f;
    float3 emission=d.emissive.xyz*d.emissive.w;
    float darkness=smoothstep(.35f,1.15f,e.state.x);
    if(d.coat.z==1)emission*=.035f+.165f*darkness;
    else if(d.coat.z==2)emission*=.025f+.075f*darkness+.30f*clamp(in.traffic.w,0.0f,1.0f);
    else if(d.coat.z==3)emission*=.04f+.20f*darkness;
    else if(d.coat.z==4)emission*=.025f+.135f*darkness;
    if(flags&16u)emission*=emissiveMap.sample(smp,v15VehicleUV(in,d.uvEmissive0,d.uvEmissive1)).rgb;
    float3 v=normalize(in.view),refl=reflect(-v,n);
    float nv=saturate(dot(n,v));
    float3 sky=v9Sky(saturate(refl.y),e);
    float visibility=v9ShadowVisibility(shadow,in.world,n,e);
    float3 radiance=base.rgb*v9Lighting(n,in.world.y,visibility,e)*ao*(1-metalness*.65f);
    radiance+=v9Specular(n,v,base.rgb,rough,metalness,visibility,e);
    float3 fresnel=mix(float3(.04f),base.rgb,metalness);
    radiance+=sky*(fresnel+(1-fresnel)*pow(1-nv,5.0f))*(1-rough*.7f)*ao*.48f;
    radiance+=v9Specular(n,v,float3(.04f),max(.09f,d.coat.y),0,visibility,e)*d.coat.x;
    // Factor-only glTF sheen: bounded grazing-angle fabric lobe,
    // energy attenuation of the underlying layer. Not a full Charlie LUT.
    float sheenPeak=max(d.sheen.r,max(d.sheen.g,d.sheen.b));
    if(sheenPeak>0.0f && d.glass.x==0.0f){
        float sr=clamp(d.sheen.w,.07f,1.0f);
        float grazing=pow(saturate(1.0f-nv),mix(5.0f,1.4f,sr));
        float weight=clamp(sheenPeak*grazing*.45f,0.0f,.45f);
        float3 cloth=d.sheen.rgb*v9Lighting(n,in.world.y,visibility,e)*ao;
        radiance=radiance*(1.0f-weight)+cloth*(grazing*.45f);
    }
    radiance+=emission;
    float alpha=d.flags.w>.5f?base.a:1.0f;
    if(d.glass.x>0){
        float f0=pow((d.glass.y-1)/(d.glass.y+1),2.0f);
        float f=f0+(1-f0)*pow(1-nv,5.0f);
        // Approximate tinted transmission, not screen-space refraction.
        radiance=mix(base.rgb*.24f,sky,f);
        alpha=clamp((1-d.glass.x)+d.glass.x*(.13f+.67f*f),.08f,1.0f);
    }
    return float4(v9Fog(radiance,in.view,e),alpha);
}
