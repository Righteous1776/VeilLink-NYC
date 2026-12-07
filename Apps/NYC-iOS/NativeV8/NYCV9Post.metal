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
// A fixed number of world-space rain slices, no particle buffer or raymarch.
// Use screen-projected world cells, not screen-position-only seeds.
inline float v13RainSlice(float3 world,float time,float spacing,float density,float footprint){
    float3 p=world;
    // Periodic wind keeps hashed cells stable at the 3600-second shader-clock wrap.
    float phase=time*2*M_PI_F/3600.0f;
    p.x+=p.y*.13f-sin(phase)*9.0f;
    p.z+=p.y*.07f-cos(phase)*6.0f;
    float2 cell=floor(p.xz/spacing),q=fract(p.xz/spacing);
    float h=v13WeatherHash(cell);
    float2 offset=float2(v13WeatherHash(cell+31),v13WeatherHash(cell+79))*.72f+.14f;
    float radius=max(.024f,footprint/spacing*.55f);
    float column=1-smoothstep(radius,radius+.035f,length(q-offset));
    float age=fract(p.y/(spacing*3.0f)+time*7.0f+h);
    float streak=smoothstep(.08f,.22f,age)*(1-smoothstep(.48f,.86f,age));
    return column*streak*step(1-density,h);
}
fragment float4 nycV9PostFragment(V9PostOut in [[stage_in]],texture2d<float> scene [[texture(0)]],
    constant uint &legacy [[buffer(0)]],depth2d<float> depth [[texture(1)]],constant V9ScreenParams &screen [[buffer(1)]],constant float4 &weather [[buffer(2)]]){
    constexpr sampler linearSampler(filter::linear,address::clamp_to_edge);
    float3 c=scene.sample(linearSampler,in.uv).rgb;
    if(legacy!=0)return float4(saturate(c),1);
    constexpr sampler nearestS(filter::nearest,address::clamp_to_edge);
    float nearPlane=v10NearPlane(screen.mode);
    float raw=1;
    if(screen.flags.x!=0||weather.y>.002f)raw=depth.sample(nearestS,in.uv);
    if(screen.flags.x!=0){
        if(raw<.999999f){
            float aspect=max(screen.camera.z,.1f);
            float3 point=v9ViewPoint(in.uv,raw,aspect,nearPlane);
            c*=v9ContactAO(depth,in.uv,point,aspect,nearPlane);
            float weight=1-scene.sample(nearestS,in.uv).a;
            if(weight>.004f && screen.flags.y!=0){
                float3 normal=normalize(v9CameraUp(screen));
                if(weather.y>.002f){
                    float3 world=v13ViewToWorld(point,screen);
                    float footprint=2.0f*point.z/(1.7320508f*float(depth.get_height()));
                    float2 slope=v13RippleSlope(world.xz,weather.x,weather.y*v13SpatialCoverage(world.xz,weather.x),footprint)*saturate(weight*2);
                    normal=normalize(normal+v13WorldDirectionToView(float3(slope.x,0,slope.y),screen));
                }
                float3 ray=reflect(normalize(point),normal);
                float3 hit=v9TraceReflection(depth,point+normal*.08f,ray,aspect,screen.flags.y,nearPlane);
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
        float sceneZ=raw>=.999999f?1600.0f:v9ViewDepth(raw,nearPlane);
        float2 ndc=in.uv*float2(2,-2)+float2(-1,1);
        float3 ray=float3(ndc.x*aspect/1.7320508f,ndc.y/1.7320508f,1);
        const float distances[3]={4.0f,13.0f,35.0f};
        const float spacing[3]={.72f,1.15f,2.1f};
        const float weights[3]={1.0f,.64f,.32f};
        float rain=0;
        for(uint i=0;i<3;i++){
            float visibility=v13RainVisibility(sceneZ,distances[i]);
            if(visibility<=.001f)continue;
            float3 world=v13ViewToWorld(ray*distances[i],screen);
            float footprint=2.0f*distances[i]/(1.7320508f*float(depth.get_height()));
            rain+=v13RainSlice(world,weather.x,spacing[i],weather.y*.66f*v13SpatialCoverage(world.xz,weather.x)*v14RainAltitude(world.y),footprint)*weights[i]*visibility;
        }
        // Retain a subtle near-camera streak layer, also depth occluded.
        if(screen.flags.z==0){
            float eyeY=v10CameraEye(screen.camera.w,screen.mode).y;
            float local=v13SpatialCoverage(screen.camera.xy,weather.x)*v14RainAltitude(eyeY);
            rain+=v12RainLayer(in.uv,weather.x,aspect,73.0f,15.0f,weather.y*.58f*local)*.55f*v13RainVisibility(sceneZ,1.2f);
            rain+=v12RainLayer(in.uv,weather.x+17,aspect,118.0f,23.0f,weather.y*.46f*local)*.30f*v13RainVisibility(sceneZ,2.4f);
        }
        // Density already includes the precipitation intensity. Do not
        // square it and make light rain disappear.
        c+=float3(.36,.43,.52)*rain*.32f;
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
    float3 hit=v9TraceReflection(depth,float3(0,0,2),ray,1.0f,24u,.5f);
    constexpr sampler ns(filter::nearest,address::clamp_to_edge);
    float z=v9ViewDepth(depth.sample(ns,float2(.5)),.5f);
    float3 point=v9ViewPoint(float2(.25,.75),depth.sample(ns,float2(.5)),1.0f,.5f);
    bool projection=abs(z-10)<.01f&&length(v9Project(point,1)-float2(.25,.75))<.0001f;
    bool valid=pixel.x<1?hit.z>.9f&&length(hit.xy-float2(.5))<.01f:hit.z==0;
    bool rainDepth=v13RainVisibility(z,4)>.99f&&v13RainVisibility(z,13)==0&&
        v13RainVisibility(z,35)==0&&v13RainVisibility(1600,35)>.99f&&
        v14RainAltitude(0)>.999f&&v14RainAltitude(1000)>0&&v14RainAltitude(1500)==0;
    return float4(valid?1:0,projection?1:0,rainDepth?1:0,1);
}
