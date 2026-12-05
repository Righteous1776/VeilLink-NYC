#include "NYCV9Environment.h"
using namespace metal;
struct ActorOut {float4 position [[position]];float3 color;float3 normal;float3 localPosition;float3 viewVector;float legacy [[flat]];uint part [[flat]];};
vertex ActorOut nycV8ActorVertex(uint vid [[vertex_id]],uint iid [[instance_id]],
    const device float4 *mesh [[buffer(0)]],constant float4 &u [[buffer(1)]],
    constant float4 *poses [[buffer(2)]],constant float4 &mode [[buffer(3)]],constant uint &player [[buffer(4)]]) {
    float4 v=mesh[vid*3],normal=mesh[vid*3+1],pose=poses[iid];
    float c=cos(pose.w),s=sin(pose.w);
    float3 p=float3(v.x*c+v.z*s,v.y,-v.x*s+v.z*c)+pose.xyz-float3(u.x,0,u.y);
    float3 n=float3(normal.x*c+normal.z*s,normal.y,-normal.x*s+normal.z*c);
    bool driving=mode.x>.5;
    float dist=driving?max(2.5f,mode.z):110.0f;
    float3 camera=driving?float3(sin(u.w)*dist,mode.y+max(2.8f,dist*.5f),cos(u.w)*dist):float3(sin(u.w)*110,75,cos(u.w)*110);
    float3 target=driving?float3(-sin(u.w)*4,mode.y+1.2,-cos(u.w)*4):float3(0,10,0);
    float3 forward=normalize(target-camera),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward);
    float3 rel=p-camera;
    float z=dot(rel,forward),f=1.7320508,nearZ=.5,farZ=1000;
    ActorOut out;
    out.position=float4(dot(rel,right)*f/max(u.z,.1f),dot(rel,up)*f,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
    const float3 paints[5]={float3(.8,.77,.72),float3(.12,.19,.25),float3(.47,.13,.10),float3(.24,.28,.30),float3(.75,.65,.19)};
    const float3 parts[9]={float3(.7,.7,.7),float3(.11,.20,.25),float3(.035,.035,.035),float3(.62,.65,.68),float3(.09,.09,.09),float3(.45,.48,.5),float3(.8,.72,.3),float3(.93,.93,.8),float3(.8,.05,.03)};
    uint part=min(uint(v.w),8u);
    float3 color=part==0?(iid==player?float3(.17,.37,.69):paints[iid%5]):parts[part];
    out.color=mode.w>.5 ? color*(.42+.58*max(0.0f,dot(n,normalize(float3(-.4,.8,.55))))) : color;
    out.normal=n;out.localPosition=p;out.viewVector=camera-p;out.legacy=mode.w;out.part=part;
    return out;
}
fragment float4 nycV8ActorFragment(ActorOut in [[stage_in]],depth2d<float> shadow [[texture(0)]]) {
    if(in.legacy>.5)return float4(in.color,1);
    float vis=v9ShadowVisibility(shadow,in.localPosition,in.normal);
    float3 base=v9Decode(in.color);
    // Provisional paint/glass/rubber/metal parameters by original part ID.
    const float rough[9]={.22,.12,.90,.24,.82,.43,.34,.30,.35};
    const float metal[9]={.45,.0,.0,.75,.0,.50,.25,.0,.0};
    uint part=min(in.part,8u);
    float3 color=base*v9Lighting(in.normal,in.localPosition.y,vis);
    color+=v9Specular(in.normal,in.viewVector,base,rough[part],metal[part],vis);
    if(part==0||part==1){
        float3 n=normalize(in.normal),view=normalize(in.viewVector);
        float fresnel=pow(1-saturate(abs(dot(n,view))),5.0f);
        color=mix(color,v9Sky(saturate(reflect(-view,n).y)),fresnel*.55+.06);
    }
    return float4(v9Fog(color,in.viewVector),1);
}
