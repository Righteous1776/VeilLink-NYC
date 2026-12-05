#include "NYCV9Environment.h"
#include "NYCV9Screen.h"
struct V9PostOut {float4 position [[position]];float2 uv;};
vertex V9PostOut nycV9PostVertex(uint i [[vertex_id]]){
    const float2 p[3]={float2(-1,-1),float2(3,-1),float2(-1,3)};
    V9PostOut o;o.position=float4(p[i],0,1);o.uv=p[i]*float2(.5,-.5)+.5;return o;
}
inline float3 v9Tone(float3 x){
    // ACES fitted curve, display-referred SDR output, not EDR/HDR display.
    x=max(x,0.0f);return saturate((x*(2.51*x+.03))/(x*(2.43*x+.59)+.14));
}
// Bounded analytic screen-space precipitation. Stable per-cell seed and
// simulation-driven animation; no particles, textures or per-drop CPU work.
inline float v12RainHash(float2 p){return fract(sin(dot(p,float2(127.1,311.7)))*43758.5453);}
inline float v12RainLayer(float2 uv,float time,float aspect,float scale,float speed,float density){
    float2 p=float2(uv.x*aspect,uv.y);
    p.x+=p.y*.15;
    p=float2(p.x*scale,p.y*scale*.28)-float2(time*.36,time*speed);
    float2 cell=floor(p),f=fract(p);
    float h=v12RainHash(cell),offset=v12RainHash(cell+19.7);
    float width=mix(.018f,.043f,h);
    float streak=1-smoothstep(width,width+.035f,abs(f.x-offset));
    float tail=smoothstep(.08f,.25f,f.y)*(1-smoothstep(.45f,.92f,f.y));
    return streak*tail*step(1-density,h);
}
fragment float4 nycV9PostFragment(V9PostOut in [[stage_in]],texture2d<float> scene [[texture(0)]],
    constant uint &legacy [[buffer(0)]],depth2d<float> depth [[texture(1)]],constant V9ScreenParams &screen [[buffer(1)]],constant float4 &weather [[buffer(2)]]){
    constexpr sampler linearSampler(filter::linear,address::clamp_to_edge);
    float3 c=scene.sample(linearSampler,in.uv).rgb;
    if(legacy!=0)return float4(saturate(c),1);
    if(screen.flags.x!=0){
        constexpr sampler nearestS(filter::nearest,address::clamp_to_edge);
        float raw=depth.sample(nearestS,in.uv);
        if(raw<.999999f){
            float aspect=max(screen.camera.z,.1f);
            float3 point=v9ViewPoint(in.uv,raw,aspect);
            c*=v9ContactAO(depth,in.uv,point,aspect);
            float weight=1-scene.sample(nearestS,in.uv).a;
            if(weight>.004f && screen.flags.y!=0){
                float3 normal=normalize(v9CameraUp(screen));
                float3 ray=reflect(normalize(point),normal);
                float3 hit=v9TraceReflection(depth,point+normal*.08f,ray,aspect,screen.flags.y);
                if(hit.z>0){
                    float3 reflected=scene.sample(linearSampler,hit.xy).rgb;
                    c=mix(c,reflected,saturate(weight*hit.z*.85f));
                }
            }
        }
    }
    // Local highlight diffusion, no extra full-resolution allocation.
    // A bounded 8-neighbor gather is not a multi-scale bloom pyramid.
    float2 texel=1.0/float2(scene.get_width(),scene.get_height());
    const float2 offsets[8]={float2(-1,0),float2(1,0),float2(0,-1),float2(0,1),
        float2(-1,-1),float2(1,-1),float2(-1,1),float2(1,1)};
    float3 bloom=0;
    for(uint i=0;i<8;i++){
        float3 q=scene.sample(linearSampler,in.uv+offsets[i]*texel*3).rgb;
        bloom+=max(q-float3(1.0),0.0f);
    }
    // Clear and diagnostic paths preserve the existing composite exactly.
    if(weather.y>.002f){
        float aspect=max(screen.camera.z,.1f);
        float rain=v12RainLayer(in.uv,weather.x,aspect,73.0f,15.0f,weather.y*.58f);
        rain+=v12RainLayer(in.uv,weather.x+17,aspect,118.0f,23.0f,weather.y*.46f)*.58f;
        c+=float3(.36,.43,.52)*rain*weather.y*.32f;
    }
    return float4(saturate(v9Encode(v9Tone((c+bloom*.018)*1.05))),1);
}

fragment float4 nycV9HDRFixture(float4 pos [[position]]){
    // Distinct scene radiance beyond 1.0 must survive the intermediate.
    float value=pos.x<1?0.18:pos.x<2?1.0:4.0;
    return float4(value,value,value,1);
}

fragment float4 nycV9ScreenFixture(float4 pixel [[position]],depth2d<float> depth [[texture(0)]]){
    // Real depth target cleared to a plane at camera-space z=10.
    // Central ray hits; lateral ray leaves the viewport and must miss.
    float3 ray=pixel.x<1?float3(0,0,1):float3(1,0,0);
    float3 hit=v9TraceReflection(depth,float3(0,0,2),ray,1.0f,24u);
    constexpr sampler ns(filter::nearest,address::clamp_to_edge);
    float z=v9ViewDepth(depth.sample(ns,float2(.5)));
    float3 point=v9ViewPoint(float2(.25,.75),depth.sample(ns,float2(.5)),1.0f);
    bool projection=abs(z-10)<.01f&&length(v9Project(point,1)-float2(.25,.75))<.0001f;
    bool valid=pixel.x<1?hit.z>.9f&&length(hit.xy-float2(.5))<.01f:hit.z==0;
    return float4(valid?1:0,projection?1:0,0,1);
}
