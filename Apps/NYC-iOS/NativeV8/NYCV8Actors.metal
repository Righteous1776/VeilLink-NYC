#include "NYCV9Environment.h"
#include "NYCV10Camera.h"
#include "NYCV9Lamps.h"
using namespace metal;
struct ActorOut {float4 position [[position]];float3 color;float3 normal;float3 localPosition;float3 viewVector;float legacy [[flat]];uint part [[flat]];float4 state [[flat]];float3 modelPosition;float2 uv;float3 modelNormal;};
vertex ActorOut nycV8ActorVertex(uint vid [[vertex_id]],uint iid [[instance_id]],
    const device float4 *mesh [[buffer(0)]],constant float4 &u [[buffer(1)]],
    constant float4 *poses [[buffer(2)]],constant float4 &mode [[buffer(3)]]) {
    float4 v=mesh[vid*3],normal=mesh[vid*3+1],pose=poses[iid*2],state=poses[iid*2+1];
    float3 model=v.xyz,mn=normal.xyz;
    if(state.w>1.5f&&(uint(v.w)==7u||uint(v.w)==8u)){
        float z0=model.z<0?-3.6f:3.6f;
        float2 offset=float2(model.y-.48f,model.z-z0);
        float cw=cos(state.x),sw=sin(state.x);
        model.y=.48f+offset.x*cw-offset.y*sw;
        model.z=z0+offset.x*sw+offset.y*cw;
        mn.y=normal.y*cw-normal.z*sw;mn.z=normal.y*sw+normal.z*cw;
    }
    // Part 1: two physical sliding door leaves per authored doorway.
    if(state.w>1.5f&&uint(v.w)==1u){
        float center=model.z>2.0f?4.86f:-1.01f;
        model.z+=(model.z<center?-1.0f:1.0f)*state.z*.48f;
    }
    float c=cos(pose.w),s=sin(pose.w);
    float3 p=float3(model.x*c+model.z*s,model.y,-model.x*s+model.z*c)+pose.xyz-float3(u.x,0,u.y);
    float3 n=float3(mn.x*c+mn.z*s,mn.y,-mn.x*s+mn.z*c);
    float3 camera=v10CameraEye(u.w,mode);
    float3 target=v10CameraTarget(u.w,mode);
    float3 forward=normalize(target-camera),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward);
    float3 rel=p-camera;
    float z=dot(rel,forward),f=1.7320508,nearZ=.5,farZ=1600;
    ActorOut out;
    out.position=float4(dot(rel,right)*f/max(u.z,.1f),dot(rel,up)*f,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
    const float3 paints[5]={float3(.8,.77,.72),float3(.12,.19,.25),float3(.47,.13,.10),float3(.24,.28,.30),float3(.75,.65,.19)};
    const float3 parts[9]={float3(.7,.7,.7),float3(.11,.20,.25),float3(.035,.035,.035),float3(.62,.65,.68),float3(.09,.09,.09),float3(.45,.48,.5),float3(.8,.72,.3),float3(.93,.93,.8),float3(.8,.05,.03)};
    uint part=min(uint(v.w),8u);
    float3 color=part==0?(state.w>.5?float3(.17,.37,.69):state.z>.5?float3(1.0,190.0/255.0,20.0/255.0):paints[min(uint(state.x),4u)]):parts[part];
    out.color=mode.w>.5 ? color*(.42+.58*max(0.0f,dot(n,normalize(float3(-.4,.8,.55))))) : color;
    out.normal=n;out.localPosition=p;out.viewVector=camera-p;out.legacy=mode.w;out.part=part;out.state=state;out.modelPosition=v.xyz;out.uv=mesh[vid*3+2].xy;out.modelNormal=normal.xyz;
    return out;
}
fragment float4 nycV8ActorFragment(ActorOut in [[stage_in]],depth2d<float> shadow [[texture(0)]],constant V9Environment &e [[buffer(6)]],constant V9LampSet &lamps [[buffer(7)]],texture2d<float> busSign [[texture(2)]]) {
    if(in.state.w>1.5f){
        float3 p=in.modelPosition,n=normalize(in.normal);
        uint part=in.part;
        if(part==6){constexpr sampler signSampler(filter::linear,address::clamp_to_edge);return float4(v9Fog(busSign.sample(signSampler,float2(in.uv.x,1-in.uv.y)).rgb,in.viewVector,e),1);}
        float3 base=part==0?v9EnvRGB(0xf0f4f8):part==5?v9EnvRGB(0xc9ced3):(part==3||part==8)?v9EnvRGB(0x9b9fa4):v9EnvRGB(0x1b1f24);
        float3 emission=0;float rough=.45f,metal=.15f;
        if(part==1){
            base=mix(v9EnvRGB(0x15191e),v9EnvRGB(0x213C50),smoothstep(.66f,.72f,p.y)*(1-smoothstep(2.30f,2.34f,p.y)));
            rough=.22f;metal=.4f;
        }else if(part==3){
            base=in.state.w>2.5f?v9EnvRGB(0x396B91):v9EnvRGB(0x11161b);rough=.8f;metal=0;
        }else if(part==2&&in.state.w>2.5f){
            base=v9EnvRGB(0x4B5259);rough=.85f;metal=0;
        }else if(part==4&&in.state.w>2.5f&&abs(p.x)<.65f&&p.y>.6f){
            base=v9EnvRGB(0xD6B044);rough=.36f;metal=.4f;
        }else if(part==5&&in.state.w>2.5f&&p.y<2.9f){
            base=v9EnvRGB(0xBAC2C6);emission=base*.08f;
        }
        if(part==0){
            float doorCenter=p.z>2.0f?4.86f:-1.01f;
            // Cut a curb-side aperture behind the separately drawn leaves.
            // No depth write through the aperture; the recessed backing is visible.
            if(in.state.z>.001f&&p.x< -1.0f&&abs(in.modelNormal.x)>.5f&&abs(p.z-doorCenter)<.46f&&p.y>.46f&&p.y<2.40f)discard_fragment();
            float side=(1-smoothstep(4.98f,5.52f,abs(p.z)))*smoothstep(.5f,.75f,abs(in.modelNormal.x));
            float band=smoothstep(.90f,.93f,p.y)*(1-smoothstep(1.17f,1.20f,p.y));
            float cyan=smoothstep(.84f,.86f,p.y)*(1-smoothstep(.865f,.885f,p.y));
            base=mix(mix(base,v9EnvRGB(0x0058b8),band),v9EnvRGB(0x00a8e8),cyan);
            base=mix(base,v9EnvRGB(0x1c2026),1-smoothstep(.50f,.53f,p.y));
            float sideGlass=side*smoothstep(1.24f,1.28f,p.y)*(1-smoothstep(2.40f,2.44f,p.y));
            sideGlass*=smoothstep(.025f,.045f,abs(fract(p.z*.8f+.35f)-.5f));
            float frontGlass=smoothstep(4.95f,5.58f,p.z)*smoothstep(1.24f,1.29f,p.y)*(1-smoothstep(2.35f,2.42f,p.y))*(1-smoothstep(1.12f,1.25f,abs(p.x)));
            float rearGlass=smoothstep(5.0f,5.65f,-p.z)*smoothstep(1.72f,1.76f,p.y)*(1-smoothstep(2.38f,2.44f,p.y))*(1-smoothstep(.91f,.98f,abs(p.x)));
            float glass=max(sideGlass,max(frontGlass,rearGlass));
            // Near cabin visibility via opaque depth-correct apertures.
            // The far shell keeps its existing glass shading. No alpha-sort
            // regression; optical transparent glazing remains a separate task.
            if(in.state.w>2.5f&&length(in.viewVector)<55.0f&&glass>.72f)discard_fragment();
            float rearMask=smoothstep(5.05f,5.65f,-p.z)*smoothstep(.1f,.35f,-in.modelNormal.z);
            float louvre=(1-smoothstep(.74f,.80f,abs(p.x)))*(1-smoothstep(.30f,.34f,abs(p.y-.98f)))*rearMask;
            base=mix(base,v9EnvRGB(0x1a1e23)*(.4f+.45f*step(.5f,fract(p.y*16))),louvre);
            float plate=(1-smoothstep(.14f,.16f,abs(p.x)))*(1-smoothstep(.05f,.06f,abs(p.y-.77f)))*max(rearMask,smoothstep(5.3f,5.7f,p.z));
            base=mix(base,v9EnvRGB(0xf2b718),plate);
            if(p.x<0){
                float door=max(1-smoothstep(.46f,.50f,abs(p.z-4.86f)),1-smoothstep(.47f,.51f,abs(p.z+1.01f)))*smoothstep(.5f,.75f,abs(in.modelNormal.x));
                float frame=door*smoothstep(.42f,.46f,p.y)*(1-smoothstep(2.40f,2.44f,p.y));
                base=mix(base,v9EnvRGB(0x15191e),frame);
                glass=max(glass,door*smoothstep(.66f,.72f,p.y)*(1-smoothstep(2.30f,2.34f,p.y)));
            }
            base=mix(base,v9EnvRGB(0x142737),glass);rough=mix(.30f,.16f,glass);metal=mix(.22f,.7f,glass);
            float tail=smoothstep(5.3f,5.7f,-p.z)*(1-smoothstep(.07f,.10f,abs(abs(p.x)-1.04f)))*smoothstep(.94f,.97f,p.y)*(1-smoothstep(1.15f,1.20f,p.y));
            float head=smoothstep(5.25f,5.7f,p.z)*(1-smoothstep(.045f,.08f,min(length(float2(abs(p.x)-.72f,p.y-.8f)),length(float2(abs(p.x)-.86f,p.y-.8f)))));
            emission+=v9EnvRGB(0xff0a12)*tail*(.75f+1.5f*in.state.y)+v9EnvRGB(0xd9efff)*head*smoothstep(.6f,1.15f,e.state.x)*2;
        }else if(part==7){base=v9EnvRGB(0x202020);rough=.9f;metal=0;}else if(part==8){rough=.24f;metal=.75f;float2 q=float2(p.z-(p.z<0?-3.6f:3.6f),p.y-.48f);float angle=atan2(q.y,q.x);float lug=(1-smoothstep(.009f,.024f,abs(length(q)-.205f)))*(1-smoothstep(.08f,.22f,abs(sin(angle*5.0f))));base=mix(base,v9EnvRGB(0x53595f),lug*.7f);}
        float vis=v9ShadowVisibility(shadow,in.localPosition,n,e);
        float3 color=base*(v9Lighting(n,in.localPosition.y,vis,e)+v9LocalLights(in.localPosition,n,lamps))+v9Specular(n,in.viewVector,base,rough,metal,vis,e)+emission;
        return float4(v9Fog(color,in.viewVector,e),1);
    }
    if(in.legacy>.5)return float4(in.color,1);
    float vis=v9ShadowVisibility(shadow,in.localPosition,in.normal,e);
    float3 base=v9Decode(in.color);
    // Provisional paint/glass/rubber/metal parameters by original part ID.
    const float rough[9]={.11,.12,.90,.24,.82,.43,.34,.30,.35};
    const float metal[9]={.56,.0,.0,.75,.0,.50,.25,.0,.0};
    uint part=min(in.part,8u);
    float3 color=base*(v9Lighting(in.normal,in.localPosition.y,vis,e)+v9LocalLights(in.localPosition,in.normal,lamps));
    color+=v9Specular(in.normal,in.viewVector,base,rough[part],metal[part],vis,e);
    if(part==0){
        float3 n=normalize(in.normal),view=normalize(in.viewVector),reflected=reflect(-view,n);
        float fresnel=pow(saturate(1-abs(dot(n,view))),2.2);
        float3 env=mix(e.horizon.xyz,e.top.xyz,saturate(reflected.y*.55+.5));
        color=mix(color,env,fresnel*.48);
        color+=e.sunColor.xyz*pow(max(dot(reflected,v9Sun(e)),0.0f),36.0f)*.55*vis;
        // Original model's rear lamp center/extent; procedural fascia mask
        // on the existing body, since the original material encodes its lamps.
        float3 p=in.modelPosition;
        float rear=step(.7,-p.z)*smoothstep(1.85,2.18,-p.z);
        float lamp=(1-smoothstep(.235,.265,abs(abs(p.x)-.575)))*(1-smoothstep(.054,.074,abs(p.y-.795)))*rear;
        color=mix(color,v9EnvRGB(0x860e0b)*(.65+in.state.y*5),lamp);
    }
    if(part==1){
        float3 n=normalize(in.normal),view=normalize(in.viewVector);
        float fresnel=pow(1-saturate(abs(dot(n,view))),5.0f);
        color=mix(color,v9Sky(saturate(reflect(-view,n).y),e),fresnel*.55+.06);
    }
    if(part==7)color+=v9EnvRGB(0xffefd1)*smoothstep(.35f,1.3f,e.state.x)*3.2f;
    if(part==8)color+=v9EnvRGB(0xff170c)*(.10+e.state.w*.6+in.state.y*2.5);
    if(part==6 && in.state.z>.5)color+=v9EnvRGB(0xffd658)*(.15+e.state.w*.85);
    return float4(v9Fog(color,in.viewVector,e),1);
}

 // V13 synthetic roadside signal head. Five procedural boxes per instance:
 // pole, housing and three independently colored emissive lenses.
 struct SignalOut {float4 position [[position]];float3 color;float3 viewVector;float glow [[flat]];};
 vertex SignalOut nycV13SignalVertex(uint vid [[vertex_id]],uint iid [[instance_id]],
     constant float4 &u [[buffer(1)]],constant float4 *signals [[buffer(2)]],
     constant float4 &mode [[buffer(3)]]) {
     const float3 corners[8]={float3(-1,-1,-1),float3(1,-1,-1),float3(1,1,-1),float3(-1,1,-1),float3(-1,-1,1),float3(1,-1,1),float3(1,1,1),float3(-1,1,1)};
     const uint indices[36]={0,3,2,0,2,1,4,5,6,4,6,7,0,4,7,0,7,3,1,2,6,1,6,5,0,1,5,0,5,4,3,7,6,3,6,2};
     uint part=vid/36;
     const float3 centers[5]={float3(0,1.55,0),float3(0,3.05,0),float3(0,3.27,.18),float3(0,3.05,.18),float3(0,2.83,.18)};
     const float3 halfSizes[5]={float3(.055,1.55,.055),float3(.18,.36,.16),float3(.115,.085,.035),float3(.115,.085,.035),float3(.115,.085,.035)};
     float4 signal=signals[iid];float3 v=centers[part]+corners[indices[vid%36]]*halfSizes[part];
     float c=cos(signal.z),s=sin(signal.z);
     float3 p=float3(v.x*c+v.z*s,v.y,-v.x*s+v.z*c)+float3(signal.x-u.x,.03,signal.y-u.y);
     float3 camera=v10CameraEye(u.w,mode),target=v10CameraTarget(u.w,mode);
     float3 forward=normalize(target-camera),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward);
     float3 rel=p-camera;
     float z=dot(rel,forward),f=1.7320508,nearZ=.5,farZ=1600;
     SignalOut out;
     out.position=float4(dot(rel,right)*f/max(u.z,.1f),dot(rel,up)*f,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
     out.viewVector=camera-p;
     uint state=uint(signal.w);
     bool lit=(part==2&&state==1)||(part==3&&state==3)||(part==4&&state==2);
     out.color=part==0?float3(.18,.2,.22):part==1?float3(.12,.11,.06):lit?(part==2?float3(1,.035,.015):part==3?float3(1,.57,.035):float3(.025,1,.2)):float3(.025,.028,.025);
     out.glow=lit?1:0;
     return out;
 }
 fragment float4 nycV13SignalFragment(SignalOut in [[stage_in]],constant V9Environment &e [[buffer(6)]]) {
     float3 color=v9Decode(in.color)*(in.glow>0?3.5f:0.65f);
     return float4(v9Fog(color,in.viewVector,e),1);
 }
