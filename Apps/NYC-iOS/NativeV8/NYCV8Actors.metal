#include "NYCV9Environment.h"
#include "NYCV10Camera.h"
#include "NYCV9Lamps.h"
#include "NYCV15TrafficSurface.h"
using namespace metal;
inline float3 v14Paint(float4 state){
    const float3 paints[12]={float3(.80,.77,.72),float3(.12,.19,.25),float3(.47,.13,.10),float3(.24,.28,.30),float3(.75,.65,.19),float3(.17,.37,.69),float3(.17,.34,.25),float3(.91,.90,.85),float3(.58,.31,.19),float3(.35,.20,.38),float3(.35,.45,.53),float3(.055,.065,.075)};
    return state.w<.5f && state.z>.5f ? float3(1.0,190.0/255.0,20.0/255.0):paints[min(uint(max(0.0f,state.x)),11u)];
}
struct ActorOut {float4 position [[position]];float3 color;float3 normal;float3 localPosition;float3 viewVector;float legacy [[flat]];uint part [[flat]];float4 state [[flat]];float3 modelPosition;float2 uv;float3 modelNormal;};
vertex ActorOut nycV8ActorVertex(uint vid [[vertex_id]],uint iid [[instance_id]],
    const device float4 *mesh [[buffer(0)]],constant float4 &u [[buffer(1)]],
    constant float4 *poses [[buffer(2)]],constant float4 &mode [[buffer(3)]],constant float4 &suspension [[buffer(4)]]) {
    float4 v=mesh[vid*3],normal=mesh[vid*3+1],pose=poses[iid*3],state=poses[iid*3+1];
    float2 surface=poses[iid*3+2].xy;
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
    // Only the active player sedan uses the simulation-owned body state.
    if(state.w>1.1f&&state.w<1.5f){
        const uint part=uint(v.w);
        if(part==2u||part==3u){
            const float pivot=model.z<0?-1.38f:1.38f;
            float2 q=float2(model.y-.35f,model.z-pivot);
            float cw=cos(suspension.w),sw=sin(suspension.w);
            model.y=.35f+q.x*cw-q.y*sw;model.z=pivot+q.x*sw+q.y*cw;
            mn.y=normal.y*cw-normal.z*sw;mn.z=normal.y*sw+normal.z*cw;
            if(pivot>0){
                // Model forward is +Z; pose is pi-heading. Convert the
                // simulation's clockwise steering to model-local yaw.
                const float center=mn.x; // preserve normal below
                float x0=model.x<0?-.83f:.83f;
                float steer=-state.z;
                float a=atan2(2.76f*sin(steer),2.76f*cos(steer)-x0*sin(steer));
                float cs=cos(a),sn=sin(a),x=model.x-x0,z=model.z-pivot;
                model.x=x0+x*cs+z*sn;model.z=pivot-x*sn+z*cs;
                mn.x=center*cs+mn.z*sn;mn.z=-center*sn+mn.z*cs;
            }
        }else{
            float cp=cos(suspension.x),sp=sin(suspension.x);
            float cr=cos(suspension.y),sr=sin(suspension.y);
            float y=model.y-.5f;
            model.y=y*cp+model.z*sp;model.z=model.z*cp-y*sp;
            y=model.y;
            model.y=.5f+y*cr+model.x*sr+suspension.z;model.x=model.x*cr-y*sr;
            float ny=mn.y;mn.y=ny*cp+mn.z*sp;mn.z=mn.z*cp-ny*sp;
            ny=mn.y;mn.y=ny*cr+mn.x*sr;mn.x=mn.x*cr-ny*sr;
        }
    }
    model=v15TrafficSurfaceRotate(model,surface);
    mn=v15TrafficSurfaceRotate(mn,surface);
    float c=cos(pose.w),s=sin(pose.w);
    float3 p=float3(model.x*c+model.z*s,model.y,-model.x*s+model.z*c)+pose.xyz-float3(u.x,0,u.y);
    float3 n=float3(mn.x*c+mn.z*s,mn.y,-mn.x*s+mn.z*c);
    float3 camera=v10CameraEye(u.w,mode);
    float3 target=v10CameraTarget(u.w,mode);
    float3 forward=normalize(target-camera),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward);
    float3 rel=p-camera;
    float z=dot(rel,forward),f=1.7320508,nearZ=v10NearPlane(mode),farZ=1600;
    ActorOut out;
    out.position=float4(dot(rel,right)*f/max(u.z,.1f),dot(rel,up)*f,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
    const float3 parts[9]={float3(.7,.7,.7),float3(.11,.20,.25),float3(.035,.035,.035),float3(.62,.65,.68),float3(.09,.09,.09),float3(.45,.48,.5),float3(.8,.72,.3),float3(.93,.93,.8),float3(.8,.05,.03)};
    uint part=min(uint(v.w),8u);
    float3 color=part==0?v14Paint(state):parts[part];
    out.color=mode.w>.5 ? color*(.42+.58*max(0.0f,dot(n,normalize(float3(-.4,.8,.55))))) : color;
    out.normal=n;out.localPosition=p;out.viewVector=camera-p;out.legacy=mode.w;out.part=part;out.state=state;out.modelPosition=v.xyz;out.uv=mesh[vid*3+2].xy;out.modelNormal=normal.xyz;
    return out;
}
// Port of actor-models.js roundedRect TSL SDF. Explicit ascending smoothstep
// edges retain the original inverse mask without undefined reversed edges.
inline float v13BusRect(float2 p,float2 halfSize,float radius){
    float2 q=abs(p)-halfSize+radius;
    float d=length(max(q,float2(0)))+min(max(q.x,q.y),0.0f)-radius;
    float edge=max(fwidth(d),.001f);
    return 1-smoothstep(-edge,edge,d);
}
// Generated from original BODY_SPECS/carLayout/polygonPlanes (sedan/taxi and SUV).
// Source polygon smooth maximum rounds convex corners before coverage.
inline float v13GlassDistance(float2 p,bool suv,uint start,uint count,float k){
    const float3 sedan[26]={
        float3(0.43872218f,0.89862275f,1.16314072f),
        float3(0.03996804f,0.99920096f,1.31892129f),
        float3(-0.06982913f,0.99755897f,1.37157035f),
        float3(-0.47522323f,0.87986526f,1.58484336f),
        float3(-0.01479828f,-0.99989050f,-0.96275874f),
        float3(0.43872218f,0.89862275f,1.17914072f),
        float3(0.03996804f,0.99920096f,1.33292129f),
        float3(-0.06982913f,0.99755897f,1.38557035f),
        float3(-0.47522323f,0.87986526f,1.59984336f),
        float3(-0.01479828f,-0.99989050f,-0.94675874f),
        float3(-1.00000000f,0.00000000f,1.00000000f),
        float3(0.00000000f,-1.00000000f,-0.04500000f),
        float3(0.98261545f,-0.18565255f,0.57378697f),
        float3(0.00000000f,1.00000000f,0.81000000f),
        float3(-1.00000000f,0.00000000f,1.00000000f),
        float3(0.00000000f,-1.00000000f,-0.03000000f),
        float3(0.98261545f,-0.18565255f,0.58878697f),
        float3(0.00000000f,1.00000000f,0.82500000f),
        float3(-1.00000000f,0.00000000f,1.00000000f),
        float3(0.00000000f,-1.00000000f,1.63500000f),
        float3(0.96205587f,0.27285254f,0.26343238f),
        float3(0.00000000f,1.00000000f,-1.05000000f),
        float3(-1.00000000f,0.00000000f,1.00000000f),
        float3(0.00000000f,-1.00000000f,1.65000000f),
        float3(0.96205587f,0.27285254f,0.27843238f),
        float3(0.00000000f,1.00000000f,-1.03500000f)
    };
    const float3 utility[26]={
        float3(0.60672602f,0.79491103f,1.31014128f),
        float3(0.02446139f,0.99970078f,1.62146319f),
        float3(-0.01466321f,0.99989249f,1.65856143f),
        float3(-0.89647954f,0.44308514f,2.42762122f),
        float3(-0.02464756f,-0.99969620f,-1.13983452f),
        float3(0.60672602f,0.79491103f,1.32614128f),
        float3(0.02446139f,0.99970078f,1.63546319f),
        float3(-0.01466321f,0.99989249f,1.67256143f),
        float3(-0.89647954f,0.44308514f,2.44262122f),
        float3(-0.02464756f,-0.99969620f,-1.12383452f),
        float3(-1.00000000f,0.00000000f,1.00000000f),
        float3(0.00000000f,-1.00000000f,-0.12500000f),
        float3(0.97985224f,-0.19972378f,0.61971719f),
        float3(0.00000000f,1.00000000f,0.75000000f),
        float3(-1.00000000f,0.00000000f,1.00000000f),
        float3(0.00000000f,-1.00000000f,-0.11000000f),
        float3(0.97985224f,-0.19972378f,0.63471719f),
        float3(0.00000000f,1.00000000f,0.76500000f),
        float3(-1.00000000f,0.00000000f,1.00000000f),
        float3(0.00000000f,-1.00000000f,2.15500000f),
        float3(0.88487592f,0.46582680f,-0.35860739f),
        float3(0.00000000f,1.00000000f,-2.01000000f),
        float3(-1.00000000f,0.00000000f,1.00000000f),
        float3(0.00000000f,-1.00000000f,2.17000000f),
        float3(0.88487592f,0.46582680f,-0.34360739f),
        float3(0.00000000f,1.00000000f,-1.99500000f)
    };
    float d=-1000.0f;
    for(uint i=0;i<count;i++){
        float3 plane=suv?utility[start+i]:sedan[start+i];
        float e=dot(p,plane.xy)-plane.z;
        if(i==0u)d=e;
        else{float h=max(k-abs(d-e),0.0f)/k;d=max(d,e)+h*h*k*.25f;}
    }
    return d;
}
inline float v13GlassCoverage(float d){
    float w=max(fwidth(d),.0008f);return 1-smoothstep(-w,w,d);
}
struct V13BusGlazing {float cabin,door,glass;};
inline V13BusGlazing v13BusGlazing(float3 p,float3 normal){
            const float3 mn=normal;
            float doorCenter=p.z>2.0f?4.86f:-1.01f;
            float ax=abs(p.x);
            float front=smoothstep(.1f,.35f,mn.z)*step(4.88f,p.z);
            float rear=smoothstep(.1f,.35f,-mn.z)*step(p.z,-4.88f);
            float side=smoothstep(.5f,.75f,abs(mn.x));
            float curb=step(p.x,0.0f);
            float frontGlass=v13BusRect(float2(p.x,p.y-1.82f),float2(1.2f,.58f),.14f)*smoothstep(.012f,.024f,ax)*front;
            float frontSeal=v13BusRect(float2(p.x,p.y-1.82f),float2(1.24f,.62f),.16f)*front;
            float signBand=v13BusRect(float2(p.x,p.y-2.55f),float2(1.02f,.16f),.04f)*front;
            float rearGlass=v13BusRect(float2(p.x,p.y-2.06f),float2(.92f,.36f),.08f)*rear;
            float rearSeal=v13BusRect(float2(p.x,p.y-2.06f),float2(.96f,.40f),.10f)*rear;
            float louvre=v13BusRect(float2(p.x,p.y-.98f),float2(.78f,.34f),.05f)*rear;
            float sideBand=v13BusRect(float2(p.z+.5f,p.y-1.84f),float2(4.82f,.60f),.08f)*side;
            float mullion=smoothstep(.03f,.045f,abs((fract(p.z*.8f+.35f)-.5f)*1.25f));
            float sideSeal=v13BusRect(float2(p.z+.5f,p.y-1.84f),float2(4.86f,.64f),.1f)*side;
            float driverWin=v13BusRect(float2(p.z-4.86f,p.y-1.88f),float2(.5f,.64f),.10f)*side*(1-curb);
            float doorWidth=p.z>2.0f?.50f:.51f;
            float doorFrame=v13BusRect(float2(p.z-doorCenter,p.y-1.44f),float2(doorWidth,1.0f),.05f)*side*curb;
            float doorGlass=v13BusRect(float2(abs(p.z-doorCenter)-doorWidth*.5f,p.y-1.50f),float2(doorWidth*.4f,.84f),.035f)*side*curb;
            float glass=saturate(max(max(frontGlass,rearGlass),max(max(sideBand*mullion,driverWin),doorGlass)));
            float seal=saturate(max(max(frontSeal,rearSeal),max(max(sideSeal,signBand),doorFrame)));

    return {max(max(frontGlass,rearGlass),max(sideBand*mullion,driverWin))*(1-doorFrame),doorFrame,glass};
}
inline float v13BusLeafGlass(float3 p){
    float c=p.z>2.0f?4.86f:-1.01f,hw=p.z>2.0f?.50f:.51f;
    return v13BusRect(float2(abs(p.z-c)-hw*.5f,p.y-1.50f),float2(hw*.4f,.84f),.035f);
}
fragment float4 nycV8ActorFragment(ActorOut in [[stage_in]],depth2d<float> shadow [[texture(0)]],constant V9Environment &e [[buffer(6)]],constant V9LampSet &lamps [[buffer(7)]],texture2d<float> busSign [[texture(2)]],texture2d_array<float> plates [[texture(4)]]) {
    if(in.state.w>1.5f){
        float3 p=in.modelPosition,n=normalize(in.normal);
        uint part=in.part;
        if(part==6){constexpr sampler signSampler(filter::linear,address::clamp_to_edge);return float4(v9Fog(busSign.sample(signSampler,float2(in.uv.x,1-in.uv.y)).rgb,in.viewVector,e),1);}
        float3 base=part==0?v9EnvRGB(0xf0f4f8):part==5?v9EnvRGB(0xc9ced3):(part==3||part==8)?v9EnvRGB(0x9b9fa4):v9EnvRGB(0x1b1f24);
        float3 emission=0;float rough=.45f,metal=.15f;
        if(part==1){
            float leaf=v13BusLeafGlass(p);
            if(in.state.w>2.5f&&leaf>.72f)discard_fragment();
            base=mix(v9EnvRGB(0x15191e),v9EnvRGB(0x213C50),leaf);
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
            // Source authored bus material masks, dimensions and palette.
            const float3 mn=in.modelNormal;
            float ax=abs(p.x);
            float front=smoothstep(.1f,.35f,mn.z)*step(4.88f,p.z);
            float rear=smoothstep(.1f,.35f,-mn.z)*step(p.z,-4.88f);
            float side=smoothstep(.5f,.75f,abs(mn.x));
            float curb=step(p.x,0.0f);
            float frontGlass=v13BusRect(float2(p.x,p.y-1.82f),float2(1.2f,.58f),.14f)*smoothstep(.012f,.024f,ax)*front;
            float frontSeal=v13BusRect(float2(p.x,p.y-1.82f),float2(1.24f,.62f),.16f)*front;
            float signBand=v13BusRect(float2(p.x,p.y-2.55f),float2(1.02f,.16f),.04f)*front;
            float rearGlass=v13BusRect(float2(p.x,p.y-2.06f),float2(.92f,.36f),.08f)*rear;
            float rearSeal=v13BusRect(float2(p.x,p.y-2.06f),float2(.96f,.40f),.10f)*rear;
            float louvre=v13BusRect(float2(p.x,p.y-.98f),float2(.78f,.34f),.05f)*rear;
            float sideBand=v13BusRect(float2(p.z+.5f,p.y-1.84f),float2(4.82f,.60f),.08f)*side;
            float mullion=smoothstep(.03f,.045f,abs((fract(p.z*.8f+.35f)-.5f)*1.25f));
            float sideSeal=v13BusRect(float2(p.z+.5f,p.y-1.84f),float2(4.86f,.64f),.1f)*side;
            float driverWin=v13BusRect(float2(p.z-4.86f,p.y-1.88f),float2(.5f,.64f),.10f)*side*(1-curb);
            float doorWidth=p.z>2.0f?.50f:.51f;
            float doorFrame=v13BusRect(float2(p.z-doorCenter,p.y-1.44f),float2(doorWidth,1.0f),.05f)*side*curb;
            float doorGlass=v13BusRect(float2(abs(p.z-doorCenter)-doorWidth*.5f,p.y-1.50f),float2(doorWidth*.4f,.84f),.035f)*side*curb;
            float glass=saturate(max(max(frontGlass,rearGlass),max(max(sideBand*mullion,driverWin),doorGlass)));
            float seal=saturate(max(max(frontSeal,rearSeal),max(max(sideSeal,signBand),doorFrame)));
            // Preserve opaque depth-correct near-cabin cutouts. Door leaves
            // are independent geometry, so exclude body door glass here.
            float cabinGlass=max(max(frontGlass,rearGlass),max(sideBand*mullion,driverWin))*(1-doorFrame);
            if(in.state.w>2.5f&&(cabinGlass>.72f||doorFrame>.72f))discard_fragment();
            float band=smoothstep(.90f,.93f,p.y)*(1-smoothstep(1.17f,1.20f,p.y));
            float cyan=smoothstep(.84f,.86f,p.y)*(1-smoothstep(.865f,.885f,p.y));
            base=mix(mix(v9EnvRGB(0xf0f4f8),v9EnvRGB(0x0058b8),band),v9EnvRGB(0x00a8e8),cyan);
            base=mix(base,v9EnvRGB(0x1c2026),1-smoothstep(.50f,.53f,p.y))*(.8f+.2f*smoothstep(.34f,1.2f,p.y));
            float pod=v13BusRect(float2(ax-.86f,p.y-.8f),float2(.27f,.085f),.06f)*front;
            float head=max(1-smoothstep(.04f,.05f,length(float2(ax-.72f,p.y-.8f))),1-smoothstep(.04f,.05f,length(float2(ax-.86f,p.y-.8f))))*pod;
            float turnFront=(1-smoothstep(.035f,.045f,length(float2(ax-1.02f,p.y-.8f))))*pod;
            float tailCol=v13BusRect(float2(ax-1.04f,p.y-.92f),float2(.075f,.27f),.05f)*rear;
            float tail=tailCol*smoothstep(.93f,.95f,p.y);
            float turnRear=tailCol*(1-smoothstep(.90f,.92f,p.y))*smoothstep(.76f,.78f,p.y);
            float reverseLamp=tailCol*(1-smoothstep(.73f,.75f,p.y));
            float plate=v13BusRect(float2(p.x,p.y-.77f),float2(.16f,.06f),.008f)*max(front*step(ax,.3f),rear);
            base=mix(base,v9EnvRGB(0x15191e),seal);
            base=mix(base,v9EnvRGB(0x1a1e23)*(.4f+.45f*step(.5f,fract(p.y*16))),louvre);
            base=mix(base,v9EnvRGB(0x111418),pod);
            base=mix(base,mix(v9EnvRGB(0xdcefff),v9EnvRGB(0xffa21a),turnFront),max(head,turnFront));
            base=mix(base,v9EnvRGB(0x9a0d14),tail);
            base=mix(base,v9EnvRGB(0xc8641a),turnRear);
            base=mix(base,v9EnvRGB(0xe8eef2),reverseLamp);
            base=mix(base,v9EnvRGB(0xf2b718),plate);
            base=mix(base,mix(v9EnvRGB(0x0e1a26),v9EnvRGB(0x1b3046),saturate((p.y-1.3f)*.8f)),glass);
            rough=mix(mix(.30f,.16f,max(glass,max(head,tailCol))),.70f,seal*(1-glass));
            metal=mix(.22f,.70f,glass);
            emission+=v9EnvRGB(0xff0a12)*tail*(.75f+1.5f*in.state.y);
            emission+=v9EnvRGB(0xd9efff)*(.45f*pod+1.35f*head)*smoothstep(.60f,1.15f,e.state.x);
            // Fractional variant bits are the simulation-owned blink snapshot.
            uint blink=uint(round(fract(in.state.w)*8.0f));
            float on=(blink==1u&&p.x>=0)||(blink==2u&&p.x<0)?1.0f:0.0f;
            emission+=v9EnvRGB(0xff9a14)*max(turnFront,turnRear)*on*2.0f;
        }else if(part==7){base=v9EnvRGB(0x202020);rough=.9f;metal=0;}else if(part==8){rough=.24f;metal=.75f;float2 q=float2(p.z-(p.z<0?-3.6f:3.6f),p.y-.48f);float angle=atan2(q.y,q.x);float lug=(1-smoothstep(.009f,.024f,abs(length(q)-.205f)))*(1-smoothstep(.08f,.22f,abs(sin(angle*5.0f))));base=mix(base,v9EnvRGB(0x53595f),lug*.7f);}
        float vis=v9ShadowVisibility(shadow,in.localPosition,n,e);
        float3 color=base*(v9Lighting(n,in.localPosition.y,vis,e)+v9LocalLights(in.localPosition,n,lamps))+v9Specular(n,in.viewVector,base,rough,metal,vis,e)+emission;
        return float4(v9Fog(color,in.viewVector,e),1);
    }
    if(in.legacy>.5)return float4(in.color,1);
    float vis=v9ShadowVisibility(shadow,in.localPosition,in.normal,e);
    float3 base=v9Decode(in.color);
    // Sedan/taxi and SUV use the dimensions in original BODY_SPECS.
    // Variant .25 is reserved for SUV; player/parked and bus variants retain their ABI.
    bool suv=in.state.w>.20f&&in.state.w<.30f;
    float3 model=in.modelPosition,mn=normalize(in.modelNormal);
    float front=smoothstep(.10f,.45f,mn.z)*smoothstep(1.75f,suv?2.30f:2.25f,model.z);
    float rear=smoothstep(.10f,.45f,-mn.z)*smoothstep(1.75f,suv?2.30f:2.25f,-model.z);
    float side=smoothstep(.55f,.80f,abs(mn.x));
    float nearDetail=1-smoothstep(18.0f,60.0f,length(in.viewVector));
    // Original source material families.
    const float rough[9]={.11,.12,.90,.24,.82,.43,.34,.30,.35};
    const float metal[9]={.56,.0,.0,.75,.0,.50,.25,.0,.0};
    uint part=min(in.part,8u);
    float3 color=base*(v9Lighting(in.normal,in.localPosition.y,vis,e)+v9LocalLights(in.localPosition,in.normal,lamps));
    color+=v9Specular(in.normal,in.viewVector,base,rough[part],metal[part],vis,e);
    if(part==0u && in.state.w<1.5f){
        // Clear-coat highlight over the paint substrate, bounded and near-detail only.
        color+=v9Specular(in.normal,in.viewVector,float3(.04),.19f,0.0f,vis,e)*.24f*nearDetail;
    }
    if(part==0){
        float3 n=normalize(in.normal),view=normalize(in.viewVector),reflected=reflect(-view,n);
        float fresnel=pow(saturate(1-abs(dot(n,view))),2.2);
        float3 env=mix(e.horizon.xyz,e.top.xyz,saturate(reflected.y*.55+.5));
        color=mix(color,env,fresnel*.48);
        color+=e.sunColor.xyz*pow(max(dot(reflected,v9Sun(e)),0.0f),36.0f)*.55*vis;
        // Original model's rear lamp center/extent; procedural fascia mask
        // on the existing body, since the original material encodes its lamps.
        float3 p=model;float ax=abs(p.x);
        float4 hl=suv?float4(.64f,.86f,.235f,.065f):float4(.59f,.69f,.23f,.055f);
        float4 tl=suv?float4(.745f,.985f,.105f,.13f):float4(.575f,.795f,.255f,.064f);
        float3 gr=suv?float3(.83f,.36f,.095f):float3(.68f,.31f,.06f);
        float3 intake=suv?float3(.465f,.44f,.04f):float3(.37f,.46f,.045f);
        float head=v13BusRect(float2(ax-hl.x,p.y-hl.y),hl.zw,.035f)*front;
        float tail=v13BusRect(float2(ax-tl.x,p.y-tl.y),tl.zw,.035f)*rear;
        float grille=v13BusRect(float2(p.x,p.y-gr.x),gr.yz,.022f)*front;
        float lower=v13BusRect(float2(p.x,p.y-intake.x),intake.yz,.022f)*front;
        float plateF=v13BusRect(float2(p.x,p.y-(suv?.66f:.555f)),float2(.145f,.052f),.009f)*front;
        float plateR=v13BusRect(float2(p.x,p.y-(suv?.82f:.68f)),float2(.145f,.052f),.009f)*rear;
        float bars=.35f+.40f*smoothstep(.25f,.60f,fract(p.y*85.0f));
        color=mix(color,v9EnvRGB(0x15191e)*bars,max(grille,lower)*nearDetail);
        // Source lamp subdivision: separate lens, DRL, amber outer section,
        // red brake section and clear reverse section. Amber/clear are lens
        // colors only; no fabricated turn or reverse signal state.
        float2 hlUV=float2(ax-hl.x,p.y-hl.y),tlUV=float2(ax-tl.x,p.y-tl.y);
        float frontZone=smoothstep(.02f,.25f,mn.z)*step((suv?2.30f:2.25f)-.55f,p.z);
        float rearZone=smoothstep(.02f,.25f,-mn.z)*step(p.z,-(suv?2.30f:2.25f)+.55f);
        head=v13BusRect(hlUV,hl.zw,.01f)*frontZone;
        tail=v13BusRect(tlUV,tl.zw,.022f)*rearZone;
        float amber=smoothstep(hl.x+hl.z*.65f,hl.x+hl.z*.72f,ax)*head;
        float divider=1-smoothstep(.002f,max(fwidth(ax),.007f),abs(hlUV.x+hl.z*.1f));
        float lens=v13BusRect(hlUV,hl.zw-.012f,.006f)*head*(1-max(divider,amber));
        float drl=(1-smoothstep(0.0f,max(fwidth(hlUV.y),.006f),abs(hlUV.y+hl.w*.6f)))*head*(1-amber);
        float axis=suv?tlUV.y/tl.w:tlUV.x/tl.z;
        float split=1-smoothstep(.015f,.035f,min(abs(axis-.52f),abs(axis+.55f)));
        float tailLens=v13BusRect(tlUV,tl.zw-.006f,.017f)*tail*(1-split);
        float rearAmber=smoothstep(.50f,.54f,axis)*tailLens;
        float clear=(1-smoothstep(-.57f,-.53f,axis))*tailLens;
        float red=max(0.0f,tailLens-rearAmber-clear);
        float night=smoothstep(.35f,1.15f,e.state.x);
        color=mix(color,v9EnvRGB(0x1b2026)*(.65f+.35f*vis),max(head,tail));
        color=mix(color,v9EnvRGB(0xdce7ee)*(.55f+2.8f*night),max(lens,drl));
        color=mix(color,v9EnvRGB(0xc87a1b)*(.70f+.30f*vis),max(amber,rearAmber));
        color=mix(color,v9EnvRGB(0xe3e7e9)*(.55f+.30f*vis),clear);
        color=mix(color,v9EnvRGB(0x860e0b)*(.65f+night*.6f+in.state.y*5),red);
        color=mix(color,v9EnvRGB(0xe2c35c)*(.55f+.25f*vis),max(plateF,plateR)*nearDetail);
        // Source rear plate atlas: four original labels, one isolated mip chain each.
        float3 platePaint=v9Decode(v14Paint(in.state));
        uint variant=min(3u,uint(floor(fract(dot(platePaint,float3(7,13,17)))*4.0f)));
        float2 plateUV=float2(.5f-p.x/.31f,.5f-(p.y-(suv?.82f:.68f))/.12f);
        constexpr sampler plateSampler(coord::normalized,address::clamp_to_edge,filter::linear,mip_filter::linear);
        float3 plateColor=plates.sample(plateSampler,plateUV,3u-variant).rgb;
        float sourceRear=v13BusRect(float2(p.x,p.y-(suv?.82f:.68f)),float2(.155f,.06f),.008f)*rearZone;
        color=mix(color,plateColor*(.55f+.45f*vis),sourceRear);
        float seamZ=min(abs(p.z-(suv?.78f:.84f)),min(abs(p.z+.30f),abs(p.z+(suv?1.18f:1.02f))));
        float seam=(1-smoothstep(.004f,.012f,seamZ))*smoothstep(.31f,.45f,p.y)*side;
        float handle=max(v13BusRect(float2(p.z+.13f,p.y-(suv?1.02f:.87f)),float2(.082f,.017f),.009f),
                         v13BusRect(float2(p.z+(suv?1.0f:.86f),p.y-(suv?1.02f:.87f)),float2(.082f,.017f),.009f))*side;
        color*=1-.40f*seam*nearDetail;
        color=mix(color,v9EnvRGB(0xa9b3b9)*(.40f+.35f*vis),handle*nearDetail);
        if(suv)color=mix(color,v9EnvRGB(0x25282c)*(.5f+.5f*vis),(1-smoothstep(.49f,.52f,p.y))*side);
        float bumper=(1-smoothstep(.008f,.018f,abs(p.y-(suv?.965f:.775f))))*front+
                     (1-smoothstep(.008f,.018f,abs(p.y-(suv?.655f:.565f))))*rear;
        color*=1-.24f*saturate(bumper)*nearDetail;
    }
    if(part==1){
        float3 n=normalize(in.normal),view=normalize(in.viewVector);
        float2 sideP=model.zy,topP=float2(abs(model.x),model.z);
        float sideD=v13GlassDistance(sideP,suv,0u,5u,.07f);
        sideD=max(sideD,.036f-abs(model.z+.30f));
        if(suv)sideD=max(sideD,.036f-abs(model.z+1.18f));
        float rearGlass=v13GlassCoverage(v13GlassDistance(topP,suv,18u,4u,.09f));
        float glass=max(max(v13GlassCoverage(sideD),v13GlassCoverage(v13GlassDistance(topP,suv,10u,4u,.09f))),rearGlass);
        float seal=max(v13GlassCoverage(v13GlassDistance(sideP,suv,5u,5u,.07f)),max(v13GlassCoverage(v13GlassDistance(topP,suv,14u,4u,.09f)),v13GlassCoverage(v13GlassDistance(topP,suv,22u,4u,.09f))));
        float belt=mix(.96772582f,.93013408f,saturate((model.z+1.68f)/2.54f));
        float chrome=suv?0.0f:smoothstep(.003f,.006f,model.y-belt)*(1-smoothstep(.012f,.016f,model.y-belt))*smoothstep(.5f,.7f,abs(mn.x))*step(-1.63f,model.z)*step(model.z,.78f);
        float brakeStrip=v13BusRect(float2(model.x,model.z-(suv?-2.035f:-1.075f)),float2(.14f,.012f),.005f)*rearGlass*step(mn.z,-.1f);
        float wiper=suv?v13BusRect(float2(model.x+.15f,model.z+2.125f),float2(.22f,.006f),.003f)*rearGlass:0.0f;
        float3 paint=v9Decode(v14Paint(in.state));
        float3 window=mix(mix(paint,v9EnvRGB(0x111315),seal),mix(v9EnvRGB(0x0a1016),v9EnvRGB(0x1a2632),smoothstep(.2f,.9f,mn.y)),glass);
        window=mix(mix(mix(window,v9EnvRGB(0xc9ced3),chrome),v9EnvRGB(0x6a0a0e),brakeStrip),v9EnvRGB(0x15181b),wiper);
        float glossy=max(glass,chrome)*(1-wiper),matte=max(seal*(1-glossy),wiper);
        float r=mix(mix(.20f,.07f,glossy),.82f,matte);
        float m=mix(mix(.45f,.04f,glass),.95f,chrome);
        color=window*(v9Lighting(n,in.localPosition.y,vis,e)+v9LocalLights(in.localPosition,n,lamps))+v9Specular(n,in.viewVector,window,r,m,vis,e);
        float fresnel=pow(1-saturate(abs(dot(n,view))),5.0f);
        color=mix(color,v9Sky(reflect(-view,n).y,e),glass*(fresnel*.55f+.06f));
        color+=v9EnvRGB(0xff0a12)*brakeStrip*in.state.y*2.1f;
    }
    if(part==2||part==3){
        // Source five-ray alloy SDF, hub/rim/valve and tyre shoulder pattern.
        // All coordinates stay on the unanimated wheel's model-rest surface.
        float radius=suv?.39f:.35f;
        float2 wheel=float2(abs(model.z)-(suv?1.4f:1.38f),model.y-radius);
        float r=length(wheel),spokes=0;
        for(uint k=0;k<5;k++){
            float ang=float(k)*6.2831853f/5.0f;
            float2 dir=float2(cos(ang),sin(ang));
            float perpendicular=abs(wheel.x*dir.y-wheel.y*dir.x);
            spokes=max(spokes,(1-smoothstep(.018f,.034f,perpendicular))*step(0.0f,dot(wheel,dir)));
        }
        float ring=smoothstep(radius*.56f,radius*.60f,r);
        float hub=1-smoothstep(.042f,.068f,r),cap=1-smoothstep(.018f,.03f,r);
        float valve=1-smoothstep(.014f,.028f,length(wheel-float2(0,-radius*.48f)));
        float alloy=saturate(max(max(spokes,valve),max(ring,hub))-.85f*cap);
        float3 wheelBase=part==3?mix(v9EnvRGB(0x0b0e12),v9EnvRGB(0xd8e0e8),alloy):
            v9EnvRGB(0x16181b)*(.78f+.22f*smoothstep(radius*.85f,radius*.94f,r)+.24f*spokes*smoothstep(radius*.74f,radius*.83f,r));
        float3 wn=normalize(in.normal);
        float3 detailed=wheelBase*(v9Lighting(wn,in.localPosition.y,vis,e)+v9LocalLights(in.localPosition,wn,lamps));
        detailed+=v9Specular(wn,in.viewVector,wheelBase,part==3?mix(.72f,.24f,alloy):.9f,part==3?alloy*.75f:0,vis,e);
        color=mix(color,detailed,nearDetail);
    }
    if(part==7)color+=v9EnvRGB(0xffefd1)*smoothstep(.35f,1.3f,e.state.x)*3.2f;
    if(part==8)color+=v9EnvRGB(0xff170c)*(.10+e.state.w*.6+in.state.y*2.5);
    if(part==6 && in.state.z>.5)color+=v9EnvRGB(0xffd658)*(.15+e.state.w*.85);
    return float4(v9Fog(color,in.viewVector,e),1);
}

fragment float4 nycV13BusGlassFragment(ActorOut in [[stage_in]],constant V9Environment &e [[buffer(6)]]){
    if(in.state.w<2.5f||in.legacy>.5f)discard_fragment();
    float3 n=normalize(in.normal),v=normalize(in.viewVector);
    if(dot(n,v)<=0)discard_fragment();
    float glass=0;
    if(in.part==0)glass=v13BusGlazing(in.modelPosition,in.modelNormal).cabin;
    else if(in.part==1)glass=v13BusLeafGlass(in.modelPosition);
    if(glass<=.72f)discard_fragment();
    float fresnel=.04f+.96f*pow(1-saturate(dot(n,v)),5.0f);
    float3 tint=mix(v9EnvRGB(0x0e1a26),v9EnvRGB(0x1b3046),saturate((in.modelPosition.y-1.3f)*.8f));
    return float4(v9Fog(mix(tint,v9Sky(reflect(-v,n).y,e),fresnel),in.viewVector,e),mix(.24f,.78f,fresnel));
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
     float4 signal=signals[iid*2];
     float ground=signals[iid*2+1].x;
     bool transit=uint(signal.w)==4u;
     // Slim roadside signpost with cyan, double-sided sign and white bus glyph.
     // Same 180-vertex bounded instance ABI as signal heads, not a new asset.
     const float3 stopCenters[5]={float3(0,1.35,0),float3(0,2.40,0),float3(0,2.43,.061),float3(0,2.43,-.061),float3(0,2.18,0)};
     const float3 stopSizes[5]={float3(.038,1.35,.038),float3(.24,.32,.045),float3(.14,.095,.018),float3(.14,.095,.018),float3(.19,.035,.052)};
     float3 v=transit?stopCenters[part]+corners[indices[vid%36]]*stopSizes[part]:centers[part]+corners[indices[vid%36]]*halfSizes[part];
     float c=cos(signal.z),s=sin(signal.z);
     float3 p=float3(v.x*c+v.z*s,v.y,-v.x*s+v.z*c)+float3(signal.x-u.x,ground+.03,signal.y-u.y);
     float3 camera=v10CameraEye(u.w,mode),target=v10CameraTarget(u.w,mode);
     float3 forward=normalize(target-camera),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward);
     float3 rel=p-camera;
     float z=dot(rel,forward),f=1.7320508,nearZ=v10NearPlane(mode),farZ=1600;
     SignalOut out;
     out.position=float4(dot(rel,right)*f/max(u.z,.1f),dot(rel,up)*f,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
     out.viewVector=camera-p;
     uint state=uint(signal.w);
     bool lit=(part==2&&state==1)||(part==3&&state==3)||(part==4&&state==2);
     out.color=part==0?float3(.18,.2,.22):part==1?float3(.12,.11,.06):lit?(part==2?float3(1,.035,.015):part==3?float3(1,.57,.035):float3(.025,1,.2)):float3(.025,.028,.025);
     out.glow=lit?1:0;
     if(transit){out.color=part==0?float3(.32,.34,.36):part==1?float3(.04,.46,.62):float3(.92,.95,.96);out.glow=0;}
     return out;
 }
 fragment float4 nycV13SignalFragment(SignalOut in [[stage_in]],constant V9Environment &e [[buffer(6)]]) {
     float3 color=v9Decode(in.color)*(in.glow>0?3.5f:0.65f);
     return float4(v9Fog(color,in.viewVector,e),1);
 }

// First-person sedan cabin: generated bounded solid geometry in the same
// scene/depth pass. Local forward is +Z, dimensions match source sedan.
struct V13CockpitOut {
    float4 position [[position]];
    float3 color;
    float3 normal;
    float glow [[flat]];
    float3 viewVector;
};
vertex V13CockpitOut nycV13CockpitVertex(uint vid [[vertex_id]],
    constant float4& u [[buffer(1)]],constant float4& car [[buffer(2)]],
    constant float4& mode [[buffer(3)]],constant float4& spring [[buffer(4)]]) {
    const float3 corners[8]={float3(-1,-1,-1),float3(1,-1,-1),float3(1,1,-1),float3(-1,1,-1),float3(-1,-1,1),float3(1,-1,1),float3(1,1,1),float3(-1,1,1)};
    const uint indices[36]={0,3,2,0,2,1,4,5,6,4,6,7,0,4,7,0,7,3,1,2,6,1,6,5,0,1,5,0,5,4,3,7,6,3,6,2};
    const float3 normals[6]={float3(0,0,-1),float3(0,0,1),float3(-1,0,0),float3(1,0,0),float3(0,-1,0),float3(0,1,0)};
    const float3 centers[16]={
        float3(0,.77,1.10),float3(0,.90,1.31),float3(0,.91,1.85), // dash and hood
        float3(-.81,1.19,1.05),float3(.81,1.19,1.05), // A pillars
        float3(-.80,.77,.50),float3(.80,.77,.50), // door shoulders
        float3(.38,1.01,1.20),float3(.38,1.03,1.09), // instrument housing and face
        float3(.38,1.03,1.064), // speed needle
        float3(-.04,.86,.98),float3(-.04,.89,.925), // infotainment
        float3(.38,.96,.79),float3(.38,.96,.79), // rotating steering spokes
        float3(.38,.96,.785),float3(0,.60,.43) // wheel hub and centre console
    };
    const float3 sizes[16]={
        float3(.83,.13,.25),float3(.83,.045,.13),float3(.86,.035,.65),
        float3(.042,.24,.055),float3(.042,.24,.055),
        float3(.065,.09,.70),float3(.065,.09,.70),
        float3(.21,.14,.13),float3(.185,.115,.018),
        float3(.008,.075,.006),float3(.19,.10,.065),float3(.165,.074,.009),
        float3(.155,.019,.026),float3(.019,.155,.026),
        float3(.064,.056,.04),float3(.13,.13,.35)
    };
    const float3 colors[16]={
        float3(.16,.17,.18),float3(.11,.12,.13),float3(.17,.37,.69),
        float3(.20,.21,.23),float3(.20,.21,.23),
        float3(.14,.15,.16),float3(.14,.15,.16),
        float3(.10,.11,.12),float3(.035,.055,.075),float3(.90,.61,.22),
        float3(.20,.21,.23),float3(.08,.18,.22),
        float3(.22,.23,.25),float3(.22,.23,.25),float3(.12,.13,.15),float3(.15,.16,.18)
    };
    float3 p,n,color;float glow=0;
    const float wheelAngle=clamp(car.w/.32f,-1.0f,1.0f)*1.4f;
    if(vid<16u*36u){
        uint part=vid/36u,k=vid%36u;
        p=corners[indices[k]]*sizes[part];n=normals[k/6u];color=colors[part];
        if(part==9u){
            float a=mix(-2.2f,2.2f,saturate(car.z/32.0f));
            p.y+=.065f;
            p.xy=float2(p.x*cos(a)-p.y*sin(a),p.x*sin(a)+p.y*cos(a));
            n.xy=float2(n.x*cos(a)-n.y*sin(a),n.x*sin(a)+n.y*cos(a));
            glow=1;
        }else if(part==12u||part==13u){
            float a=wheelAngle;
            p.xy=float2(p.x*cos(a)-p.y*sin(a),p.x*sin(a)+p.y*cos(a));
            n.xy=float2(n.x*cos(a)-n.y*sin(a),n.x*sin(a)+n.y*cos(a));
        }else if(part==11u)glow=.35f;
        p+=centers[part];
    }else if(vid<16u*36u+32u*8u*6u){
        uint k=vid-16u*36u,quad=k/6u,corner=k%6u;
        const uint qx[6]={0,1,1,0,1,0},qy[6]={0,0,1,0,1,1};
        float a=float(quad/8u+qx[corner])*6.2831853f/32.0f+wheelAngle;
        float b=float(quad%8u+qy[corner])*6.2831853f/8.0f;
        float r=.17f+.025f*cos(b);
        p=float3(r*cos(a),r*sin(a),.025f*sin(b))+float3(.38,.96,.79);
        n=float3(cos(a)*cos(b),sin(a)*cos(b),sin(b));color=float3(.085,.09,.10);
    }else if(vid<2580u){
        // 13 solid dial marks follow the same speed angle as the needle.
        uint k=vid-(16u*36u+32u*8u*6u),mark=k/36u,j=k%36u;
        float a=mix(-2.2f,2.2f,float(mark)/12.0f);
        float3 q=corners[indices[j]]*float3(.0035f,mark%3u==0?.013f:.007f,.002f);
        q.y+=.089f;
        p=float3(q.x*cos(a)-q.y*sin(a),q.x*sin(a)+q.y*cos(a),q.z)+float3(.38,1.03,1.068);
        float3 m=normals[j/6u];
        n=float3(m.x*cos(a)-m.y*sin(a),m.x*sin(a)+m.y*cos(a),m.z);
        color=float3(.60,.75,.82);glow=.35f;
    }else if(vid<2580u+36u*32u){
        // V13 09A: bounded driver-visible detail, entirely local to the
        // player's existing cabin. Dimensions remain inside its envelope.
        const uint k=vid-2580u,part=k/36u,j=k%36u;
        float3 center,halfSize;
        if(part<16u){
            // Four independent louvres in each of four recessed air vents.
            uint vent=part/4u,slat=part%4u;
            const float vx[4]={-.65f,-.25f,.16f,.65f};
            center=float3(vx[vent],.912f+float(slat)*.017f,1.045f);
            halfSize=float3(.062f,.0035f,.008f);color=float3(.24f,.25f,.26f);
        }else if(part<24u){
            // Physical buttons under the display, with restrained backlighting.
            uint button=part-16u;
            center=float3(-.19f+float(button%4u)*.09f,.795f-float(button/4u)*.036f,.907f);
            halfSize=float3(.028f,.011f,.007f);color=float3(.26f,.29f,.30f);glow=.10f;
        }else if(part<28u){
            // Screen bezel and upper/lower trim, no invented UI overlays.
            uint side=part-24u;
            center=side<2u ? float3(-.04f+ (side==0u ? -.171f:.171f),.89f,.913f):
                float3(-.04f,.89f+(side==2u ? -.081f:.081f),.913f);
            halfSize=side<2u ? float3(.004f,.084f,.006f):float3(.175f,.004f,.006f);
            color=float3(.34f,.35f,.36f);
        }else{
            // Driver/passenger armrests and metallic door release handles.
            uint side=(part-28u)/2u,detail=(part-28u)%2u;
            float x=side==0u ? -.76f:.76f;
            center=detail==0u ? float3(x,.73f,.45f):float3(x,.86f,.67f);
            halfSize=detail==0u ? float3(.045f,.024f,.21f):float3(.012f,.018f,.065f);
            color=detail==0u ? float3(.10f,.11f,.12f):float3(.48f,.50f,.52f);
        }
        p=corners[indices[j]]*halfSize+center;n=normals[j/6u];
    }else if(vid<2580u+36u*35u){
        // Full roof liner, front header and rear header. Opaque surfaces
        // remain depth-tested against the same scene as the windshield.
        uint k=vid-(2580u+36u*32u),part=k/36u,j=k%36u;
        const float3 centers[3]={float3(0,1.49f,-.28f),float3(0,1.445f,.87f),float3(0,1.43f,-1.23f)};
        const float3 sizes[3]={float3(.72f,.035f,1.15f),float3(.74f,.038f,.12f),float3(.72f,.045f,.12f)};
        p=centers[part]+corners[indices[j]]*sizes[part];
        n=normals[j/6u];color=float3(.23f,.24f,.25f);
    }else if(vid<2580u+36u*47u){
        // Twelve new solid cabin fittings: rearview mirror housing/glass,
        // visors, pillars, door speaker panels, console trim and seatbacks.
        uint k=vid-(2580u+36u*35u),part=k/36u,j=k%36u;
        const float3 centers[12]={float3(0,1.365f,.99f),float3(0,1.365f,.952f),
            float3(-.38f,1.425f,.81f),float3(.38f,1.425f,.81f),
            float3(-.76f,1.13f,-.49f),float3(.76f,1.13f,-.49f),
            float3(-.79f,.66f,.45f),float3(.79f,.66f,.45f),
            float3(-.145f,.735f,.35f),float3(.145f,.735f,.35f),
            float3(-.38f,.85f,-.57f),float3(.38f,.85f,-.57f)};
        const float3 sizes[12]={float3(.12f,.045f,.028f),float3(.105f,.033f,.003f),
            float3(.27f,.018f,.095f),float3(.27f,.018f,.095f),
            float3(.044f,.30f,.085f),float3(.044f,.30f,.085f),
            float3(.009f,.085f,.12f),float3(.009f,.085f,.12f),
            float3(.007f,.016f,.27f),float3(.007f,.016f,.27f),
            float3(.235f,.27f,.085f),float3(.235f,.27f,.085f)};
        p=centers[part]+corners[indices[j]]*sizes[part];n=normals[j/6u];
        color=part==1u?float3(.39,.47,.52):part==8u||part==9u?float3(.39,.40,.42):part==6u||part==7u?float3(.075,.08,.09):float3(.18,.19,.20);
    }else{
        // Separate transparent pass follows the complete opaque span.
        const float3 glass[4]={float3(-.79f,.94f,1.43f),float3(.79f,.94f,1.43f),float3(.71f,1.42f,.91f),float3(-.71f,1.42f,.91f)};
        const uint ix[6]={0,1,2,0,2,3};
        p=glass[ix[vid-(2580u+36u*47u)]];n=normalize(float3(0,.52f,.48f));color=float3(.75,.84,.90);
    }
    float cp=cos(spring.x),sp=sin(spring.x),cr=cos(spring.y),sr=sin(spring.y);
    float y=p.y-.5f;p.y=y*cp+p.z*sp;p.z=p.z*cp-y*sp;
    y=p.y;p.y=.5f+y*cr+p.x*sr+spring.z;p.x=p.x*cr-y*sr;
    float ny=n.y;n.y=ny*cp+n.z*sp;n.z=n.z*cp-ny*sp;
    ny=n.y;n.y=ny*cr+n.x*sr;n.x=n.x*cr-ny*sr;
    float c=cos(car.x),s=sin(car.x);
    p=float3(p.x*c+p.z*s,p.y+car.y,-p.x*s+p.z*c);
    n=float3(n.x*c+n.z*s,n.y,-n.x*s+n.z*c);
    float3 eye=v10CameraEye(u.w,mode),forward=normalize(v10CameraTarget(u.w,mode)-eye);
    float3 right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward);
    float3 rel=p-eye;float z=dot(rel,forward),f=1.7320508f,nearZ=v10NearPlane(mode),farZ=1600.0f;
    V13CockpitOut out;
    out.position=float4(dot(rel,right)*f/max(u.z,.1f),dot(rel,up)*f,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
    out.color=color;out.normal=n;out.glow=glow;out.viewVector=eye-p;return out;
}
fragment float4 nycV13CockpitFragment(V13CockpitOut in [[stage_in]],constant V9Environment& e [[buffer(6)]]){
    float3 base=v9Decode(in.color);
    float3 light=v9Lighting(normalize(in.normal),1.0f,1.0f,e);
    return float4(base*(.30f+light*.60f)+base*in.glow*1.6f,1);
}

fragment float4 nycV13CockpitGlassFragment(V13CockpitOut in [[stage_in]],constant V9Environment& e [[buffer(6)]]){
    float3 v=normalize(in.viewVector),n=normalize(in.normal);
    if(dot(n,v)<0)n=-n;
    float fresnel=.035f+.965f*pow(1-saturate(dot(n,v)),5.0f);
    float3 sky=v9Sky(reflect(-v,n).y,e);
    float3 tint=mix(v9EnvRGB(0x9bb9c9),sky,fresnel);
    // Keep normal-incidence visibility high; bounded analytic sky reflection.
    return float4(tint,clamp(.025f+fresnel*.22f,.025f,.20f));
}

// V14 first-person helicopter interior. Original exterior is unchanged;
// these bounded physical cabin pieces share the world camera and depth.
vertex V13CockpitOut nycV14FlightCockpitVertex(uint vid [[vertex_id]],
    constant float4& u [[buffer(1)]],constant float4& mode [[buffer(3)]],
    constant float4& state [[buffer(5)]]){
    const float3 corners[8]={float3(-1,-1,-1),float3(1,-1,-1),float3(1,1,-1),float3(-1,1,-1),float3(-1,-1,1),float3(1,-1,1),float3(1,1,1),float3(-1,1,1)};
    const uint indices[36]={0,3,2,0,2,1,4,5,6,4,6,7,0,4,7,0,7,3,1,2,6,1,6,5,0,1,5,0,5,4,3,7,6,3,6,2};
    const float3 normals[6]={float3(0,0,-1),float3(0,0,1),float3(-1,0,0),float3(1,0,0),float3(0,-1,0),float3(0,1,0)};
    const float3 centers[12]={float3(0,.96,1.24),float3(0,1.07,1.21),float3(0,2.10,.72),float3(-.76,1.59,1.36),float3(.76,1.59,1.36),float3(0,1.62,1.64),float3(-.78,1.05,.63),float3(.78,1.05,.63),float3(0,.73,.62),float3(-.26,1.12,1.00),float3(.26,1.12,1.00),float3(0,1.24,.82)};
    const float3 sizes[12]={float3(.73,.14,.31),float3(.68,.045,.27),float3(.78,.055,1.05),float3(.047,.50,.048),float3(.047,.50,.048),float3(.026,.48,.037),float3(.055,.11,.90),float3(.055,.11,.90),float3(.15,.12,.30),float3(.19,.047,.14),float3(.19,.047,.14),float3(.045,.14,.045)};
    // Twelve additional cabin fittings: instrument bezels, lower panel,
    // centre console, pedal housings and door grips. No HUD overlay.
    const float3 extraCenters[12]={float3(-.26,1.16,1.035),float3(.26,1.16,1.035),
        float3(-.26,1.075,1.035),float3(.26,1.075,1.035),
        float3(-.455,1.118,1.035),float3(.455,1.118,1.035),
        float3(0,.85,.93),float3(0,.88,.69),
        float3(-.26,.40,1.24),float3(.26,.40,1.24),
        float3(-.76,1.13,.73),float3(.76,1.13,.73)};
    const float3 extraSizes[12]={float3(.20,.008,.14),float3(.20,.008,.14),
        float3(.20,.008,.14),float3(.20,.008,.14),
        float3(.008,.047,.14),float3(.008,.047,.14),
        float3(.20,.08,.13),float3(.12,.035,.12),
        float3(.095,.025,.075),float3(.095,.025,.075),
        float3(.025,.018,.095),float3(.025,.018,.095)};
    const uint part=vid/36u,k=vid%36u;
    float3 q=(part<12u?centers[part]:extraCenters[part-12u])+corners[indices[k]]*(part<12u?sizes[part]:extraSizes[part-12u]),n=normals[k/6u];
    float c=cos(state.x),s=sin(state.x);
    float3 p=float3(q.x*c+q.z*s,q.y+mode.y,-q.x*s+q.z*c);
    n=float3(n.x*c+n.z*s,n.y,-n.x*s+n.z*c);
    float3 eye=v10CameraEye(u.w,mode),target=v10CameraTarget(u.w,mode);
    float3 forward=normalize(target-eye),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward),rel=p-eye;
    float z=dot(rel,forward),nearZ=v10NearPlane(mode),farZ=1600.f;
    V13CockpitOut out;
    out.position=float4(dot(rel,right)*1.7320508/max(u.z,.1f),dot(rel,up)*1.7320508,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
    out.color=(part==9u||part==10u)?float3(.08,.38,.46):part==2u?float3(.26,.28,.29):part>=12u&&part<18u?float3(.28,.30,.32):part>=22u?float3(.34,.36,.38):float3(.15,.17,.19);
    out.normal=n;out.glow=(part==9u||part==10u)?.35f:0;out.viewVector=eye-p;return out;
}
