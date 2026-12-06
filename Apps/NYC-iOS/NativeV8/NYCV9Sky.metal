#include "NYCV9Environment.h"
#include "NYCV10Camera.h"
struct V9SkyOut {float4 position [[position]];float2 ndc;};
vertex V9SkyOut nycV9SkyVertex(uint i [[vertex_id]]){
    const float2 p[3]={float2(-1,-1),float2(3,-1),float2(-1,3)};
    V9SkyOut o;o.position=float4(p[i],.99999,1);o.ndc=p[i];return o;
}
inline float v12CloudHash(float2 p){return fract(sin(dot(p,float2(127.1,311.7)))*43758.5453);}
inline float v12CloudNoise(float2 p){
    float2 i=floor(p),f=fract(p);f=f*f*(3-2*f);
    return mix(mix(v12CloudHash(i),v12CloudHash(i+float2(1,0)),f.x),
        mix(v12CloudHash(i+float2(0,1)),v12CloudHash(i+float2(1,1)),f.x),f.y);
}
fragment float4 nycV9SkyFragment(V9SkyOut in [[stage_in]],
    constant float4 &u [[buffer(1)]],constant float4 &mode [[buffer(3)]],constant V9Environment &e [[buffer(6)]],constant float4 &urban [[buffer(9)]],constant float4 &atmosphere [[buffer(10)]]) {
    float3 eye=v10CameraEye(u.w,mode);
    float3 target=v10CameraTarget(u.w,mode);
    float3 f=normalize(target-eye),r=normalize(cross(f,float3(0,1,0))),up=cross(r,f);
    float3 ray=normalize(f+r*in.ndc.x*max(u.z,.1f)/1.7320508+up*in.ndc.y/1.7320508);
    float3 color=v9Sky(max(0.0f,ray.y),e);
    float sun=max(dot(ray,v9Sun(e)),0.0f);
    float cloud=0;
    if(urban.z>.001f && abs(ray.y)>.001f){
        // Bounded extinction/scattering through a world-anchored height slab.
        float3 origin=eye+float3(u.x,0,u.y);
        float t=urban.x*2*M_PI_F/3600.0f;
        float2 wind=float2(sin(t),cos(t))*3.0f;
        // Sort both slab intersections so an airborne observer looking
        // downward also sees the cloud layer. Negative intersections are behind the eye.
        float a=(680.0f-origin.y)/ray.y,b=(1450.0f-origin.y)/ray.y;
        float nearT=max(0.0f,min(a,b));
        float farT=min(22000.0f,max(a,b));
        if(farT>nearT){
            uint steps=uint(clamp(atmosphere.y,3.0f,8.0f));
            float stride=(farT-nearT)/float(steps);
            float transmittance=1;
            float3 scattering=float3(0);
            for(uint i=0;i<steps;++i){
                float3 p=origin+ray*(nearT+(float(i)+.5f)*stride);
                float height=saturate((p.y-680.0f)/770.0f);
                float shape=smoothstep(0.0f,.20f,height)*(1-smoothstep(.65f,1.0f,height));
                float2 uv=p.xz*.0019f+wind+float2(height*2.8f,-height*1.7f);
                float n=v12CloudNoise(uv)*.72f+v12CloudNoise(uv*2.03f+height*7.0f)*.28f;
                float localCloud=urban.z*(.4f+.6f*v13SpatialCoverage(p.xz,urban.x));
                float density=smoothstep(.78f-localCloud*.48f,.96f-localCloud*.35f,n)*shape*localCloud;
                float opacity=1-exp(-density*stride*.0024f);
                float3 lit=mix(e.horizon.xyz*.56f,e.hemi.xyz*.92f,height)*(.82f+.18f*n);
                lit+=e.sunColor.xyz*pow(sun,6.0f)*.055f*(1-e.state.w);
                scattering+=transmittance*opacity*lit;
                transmittance*=1-opacity;
                if(transmittance<.025f)break;
            }
            float fade=smoothstep(0.015f,.12f,abs(ray.y));
            cloud=(1-transmittance)*fade;
            color=mix(color,color*transmittance+scattering,fade);
        }
    }
    color+=e.sunColor.xyz*(1-e.state.w)*(pow(sun,24.0f)*.22+smoothstep(.99985f,.99997f,sun)*6.0)*(1-max(cloud,urban.z*.85f));
    return float4(color,1);
}
