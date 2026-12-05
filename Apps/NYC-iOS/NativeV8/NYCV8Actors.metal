#include "NYCV9Environment.h"
#include "NYCV9Lamps.h"
using namespace metal;
struct ActorOut {float4 position [[position]];float3 color;float3 normal;float3 localPosition;float3 viewVector;float legacy [[flat]];uint part [[flat]];float4 state [[flat]];float3 modelPosition;};
vertex ActorOut nycV8ActorVertex(uint vid [[vertex_id]],uint iid [[instance_id]],
    const device float4 *mesh [[buffer(0)]],constant float4 &u [[buffer(1)]],
    constant float4 *poses [[buffer(2)]],constant float4 &mode [[buffer(3)]]) {
    float4 v=mesh[vid*3],normal=mesh[vid*3+1],pose=poses[iid*2],state=poses[iid*2+1];
    float c=cos(pose.w),s=sin(pose.w);
    float3 p=float3(v.x*c+v.z*s,v.y,-v.x*s+v.z*c)+pose.xyz-float3(u.x,0,u.y);
    float3 n=float3(normal.x*c+normal.z*s,normal.y,-normal.x*s+normal.z*c);
    bool driving=mode.x>.5;
    float dist=driving?max(mode.x>1.5f?1.5f:2.5f,mode.z):110.0f;
    float3 camera=driving?float3(sin(u.w)*dist,mode.y+(mode.x>1.5f?max(1.8f,dist*.4f):max(2.8f,dist*.5f)),cos(u.w)*dist):float3(sin(u.w)*110,75,cos(u.w)*110);
    float3 target=driving?float3(-sin(u.w)*(mode.x>1.5f?.5f:4.0f),mode.y+1.2,-cos(u.w)*(mode.x>1.5f?.5f:4.0f)):float3(0,10,0);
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
    out.normal=n;out.localPosition=p;out.viewVector=camera-p;out.legacy=mode.w;out.part=part;out.state=state;out.modelPosition=v.xyz;
    return out;
}
fragment float4 nycV8ActorFragment(ActorOut in [[stage_in]],depth2d<float> shadow [[texture(0)]],constant V9Environment &e [[buffer(6)]],constant V9LampSet &lamps [[buffer(7)]]) {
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
