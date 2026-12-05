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
    constant float4 &u [[buffer(1)]],constant float4 &mode [[buffer(3)]],constant V9Environment &e [[buffer(6)]],constant float4 &urban [[buffer(9)]]) {
    float3 eye=v10CameraEye(u.w,mode);
    float3 target=v10CameraTarget(u.w,mode);
    float3 f=normalize(target-eye),r=normalize(cross(f,float3(0,1,0))),up=cross(r,f);
    float3 ray=normalize(f+r*in.ndc.x*max(u.z,.1f)/1.7320508+up*in.ndc.y/1.7320508);
    float3 color=v9Sky(max(0.0f,ray.y),e);
    float sun=max(dot(ray,v9Sun(e)),0.0f);
    float cloud=0;
    if(urban.z>.001f && ray.y>0){
        // Two cloud decks in world coordinates. A camera pan or travel no
        // longer drags the cloud texture with the player.
        float2 origin=u.xy+eye.xz;
        float t=urban.x;
        float2 p=(origin+ray.xz*max(0.0f,750.0f-eye.y)/max(ray.y,.12f))*.0032f+
                 float2(t*.012f,t*.006f);
        float2 upper=(origin+ray.xz*max(0.0f,1400.0f-eye.y)/max(ray.y,.12f))*.0016f+
                     float2(t*.004f,-t*.009f);
        float n=v12CloudNoise(p)*.57f+v12CloudNoise(p*2.07f+13)*.28f+v12CloudNoise(upper)*.15f;
        cloud=smoothstep(.72f-urban.z*.43f,.94f-urban.z*.36f,n)*urban.z*smoothstep(0.0f,.16f,ray.y);
        color=mix(color,e.horizon.xyz*(.65f+.23f*n),cloud*.83f);
    }
    color+=e.sunColor.xyz*(1-e.state.w)*(pow(sun,24.0f)*.22+smoothstep(.99985f,.99997f,sun)*6.0)*(1-max(cloud,urban.z*.85f));
    return float4(color,1);
}
