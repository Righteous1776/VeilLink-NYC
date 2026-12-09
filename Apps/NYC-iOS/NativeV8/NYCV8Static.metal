#include "NYCV9Environment.h"
#include "NYCV10Camera.h"
#include "NYCV9Lamps.h"
#include "NYCV9Road.h"
using namespace metal;
struct StaticOut {float4 position [[position]];float3 color;float3 normal;float3 localPosition;float3 viewVector;float legacy [[flat]];uint rgb [[flat]];float2 uv;float uvValid;float3 worldPosition;uint materialID [[flat]];};
// Shared projection, face-normal and color computation: both expanded
// geometry and the frozen indexed representation use this exact function.
inline StaticOut staticVertexFromCorners(float4 v,float3 a,float3 b,float3 c,
    constant float4 &u,constant float2 &origin,constant float4 &mode) {
    float3 raw=cross(b-a,c-a);
    float3 n=raw/max(length(raw),1e-8f);
    float3 p=v.xyz+float3(origin.x-u.x,0,origin.y-u.y);
    float3 camera=v10CameraEye(u.w,mode);
    float3 target=v10CameraTarget(u.w,mode);
    float3 forward=normalize(target-camera);
    float3 right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward);
    float3 rel=p-camera;
    float z=dot(rel,forward),f=1.7320508,nearZ=v10NearPlane(mode),farZ=1600;
    StaticOut out;
    out.position=float4(dot(rel,right)*f/max(u.z,.1f),dot(rel,up)*f,
        z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
    uint rgb=uint(v.w);
    float3 color=float3((rgb>>16)&255u,(rgb>>8)&255u,rgb&255u)/255.0;
    float diffuse=.42+.58*max(0.0f,dot(n,normalize(float3(-.4,.8,.55))));
    out.rgb=rgb;out.color=mode.w>.5 ? color*diffuse : color;
    out.normal=n;out.localPosition=p;out.viewVector=camera-p;out.legacy=mode.w;out.uv=float2(0);out.uvValid=0;out.worldPosition=v.xyz+float3(origin.x,0,origin.y);out.materialID=0;
    return out;
}
inline StaticOut staticVertexBase(uint vid,const device float4 *vertices,
    constant float4 &u,constant float2 &origin,constant float4 &mode) {
    const uint first=(vid/3)*3;
    return staticVertexFromCorners(vertices[vid],vertices[first].xyz,
        vertices[first+1].xyz,vertices[first+2].xyz,u,origin,mode);
}
vertex StaticOut nycV8StaticVertex(uint vid [[vertex_id]],const device float4 *vertices [[buffer(0)]],
    constant float4 &u [[buffer(1)]],constant float2 &origin [[buffer(2)]],constant float4 &mode [[buffer(3)]]) {
    return staticVertexBase(vid,vertices,u,origin,mode);
}
inline float v11SNorm10(uint x){int v=int(x&1023u);return float(v>=512?v-1024:v)/511.0f;}
inline StaticOut staticApplyAttributes(StaticOut o,uint n,float2 uv,constant float4 &mode) {
    if((n&0x40000000u)!=0u&&mode.w<.5f){
        float3 source=float3(v11SNorm10(n),v11SNorm10(n>>10),v11SNorm10(n>>20));
        if(length(source)>1e-5f)o.normal=source;
    }
    if((n&0x80000000u)!=0u){o.uv=uv;o.uvValid=1;}
    return o;
}
inline StaticOut attributeVertexBase(uint vid,const device float4 *vertices,
    constant float4 &u,constant float2 &origin,constant float4 &mode,const device uint *attributes) {
    StaticOut o=staticVertexBase(vid,vertices,u,origin,mode);
    return staticApplyAttributes(o,attributes[vid*3],
        float2(as_type<float>(attributes[vid*3+1]),as_type<float>(attributes[vid*3+2])),mode);
}
vertex StaticOut nycV11AttributeVertex(uint vid [[vertex_id]],const device float4 *vertices [[buffer(0)]],
    constant float4 &u [[buffer(1)]],constant float2 &origin [[buffer(2)]],constant float4 &mode [[buffer(3)]],
    const device uint *attributes [[buffer(4)]]) {
    return attributeVertexBase(vid,vertices,u,origin,mode,attributes);
}
vertex StaticOut nycV11MaterialVertex(uint vid [[vertex_id]],const device float4 *vertices [[buffer(0)]],
    constant float4 &u [[buffer(1)]],constant float2 &origin [[buffer(2)]],constant float4 &mode [[buffer(3)]],
    const device uint *attributes [[buffer(4)]],const device ushort *ids [[buffer(5)]]) {
    StaticOut o=attributeVertexBase(vid,vertices,u,origin,mode,attributes);
    o.materialID=ids[vid/3];return o;
}
// The primary material pipeline receives its original StaticOut. Compact
// face-road input is manually gathered so per-face colors, fallback
// normals, UV validity and material indices are identical to expanded ABI.
struct V15PrimaryRoadVertex{packed_float3 xyz;packed_float2 uv;};
static_assert(sizeof(V15PrimaryRoadVertex)==20,"primary compact road vertex stride");
vertex StaticOut nycV15PrimaryRoadVertex(uint vid [[vertex_id]],
    const device V15PrimaryRoadVertex *vertices [[buffer(0)]],
    constant float4 &u [[buffer(1)]],constant float2 &origin [[buffer(2)]],constant float4 &mode [[buffer(3)]],
    const device ushort *indices [[buffer(4)]],const device ushort *materials [[buffer(5)]],
    const device uint2 *faces [[buffer(6)]]){
    const uint first=(vid/3u)*3u;
    const V15PrimaryRoadVertex v=vertices[indices[vid]];
    const uint2 face=faces[vid/3u];
    StaticOut o=staticVertexFromCorners(float4(float3(v.xyz),as_type<float>(face.x)),
        float3(vertices[indices[first]].xyz),float3(vertices[indices[first+1u]].xyz),
        float3(vertices[indices[first+2u]].xyz),u,origin,mode);
    o=staticApplyAttributes(o,face.y,float2(v.uv),mode);
    o.materialID=materials[vid/3u];return o;
}
vertex StaticOut nycV15PrimaryFlat16Vertex(uint vid [[vertex_id]],const device float4 *vertices [[buffer(0)]],
    constant float4 &u [[buffer(1)]],constant float2 &origin [[buffer(2)]],constant float4 &mode [[buffer(3)]],
    const device ushort *indices [[buffer(4)]]){
    const uint first=(vid/3u)*3u;
    return staticVertexFromCorners(vertices[indices[vid]],vertices[indices[first]].xyz,
        vertices[indices[first+1u]].xyz,vertices[indices[first+2u]].xyz,u,origin,mode);
}
vertex StaticOut nycV15PrimaryFlat32Vertex(uint vid [[vertex_id]],const device float4 *vertices [[buffer(0)]],
    constant float4 &u [[buffer(1)]],constant float2 &origin [[buffer(2)]],constant float4 &mode [[buffer(3)]],
    const device uint *indices [[buffer(4)]]){
    const uint first=(vid/3u)*3u;
    return staticVertexFromCorners(vertices[indices[vid]],vertices[indices[first]].xyz,
        vertices[indices[first+1u]].xyz,vertices[indices[first+2u]].xyz,u,origin,mode);
}
fragment float4 nycV8StaticFragment(StaticOut in [[stage_in]],depth2d<float> shadow [[texture(0)]],constant V9Environment &e [[buffer(6)]],constant V9LampSet &lamps [[buffer(7)]]) {
    bool lens=in.rgb>=0xfefdf1&&in.rgb<=0xfefdf3;
    if(in.legacy>.5)return float4(lens?float3(.83,.82,.78):in.color,1);
    if(lens){
        float night=smoothstep(.4f,1.1f,e.state.x);
        float3 day=v9EnvRGB(in.rgb==0xfefdf1?0x8f918c:0xd4d2c8);
        float3 glow=v9EnvRGB(in.rgb==0xfefdf1?0xfff1d6:0xffe4b0)*(in.rgb==0xfefdf1?2.1f:1.95f);
        return float4(v9Fog(mix(day,glow,night),in.viewVector,e),1);
    }
    float3 n=in.normal/max(length(in.normal),1e-8f);
    float vis=v9ShadowVisibility(shadow,in.localPosition,n,e);
    return float4(v9Fog(v9Decode(in.color)*(v9Lighting(n,in.localPosition.y,vis,e)+v9LocalLights(in.localPosition,n,lamps)),in.viewVector,e),1);
}

// V11 procedural material evaluation. Source parameters are retained; the
// complex TSL interiors, box-local face metadata and texture graphs are not
// yet equivalent. Stable world coordinates avoid patterns moving with camera.
inline float v11Hash(float2 p){return fract(sin(dot(p,float2(127.1,311.7)))*43758.5453f);}
inline float v11Noise(float2 p){
    float2 i=floor(p),f=fract(p);f=f*f*(3-2*f);
    return mix(mix(v11Hash(i),v11Hash(i+float2(1,0)),f.x),
               mix(v11Hash(i+float2(0,1)),v11Hash(i+1),f.x),f.y);
}
inline float v11Pulse(float x,float lo,float hi){
    float fw=max(fwidth(x),.001f);
    return smoothstep(lo-fw,lo+fw,x)*(1-smoothstep(hi-fw,hi+fw,x));
}
inline float v11FilteredNoise(float2 p,float scale){
    float fade=1-smoothstep(.15f,.8f,length(fwidth(p*scale)));
    return mix(.5f,v11Noise(p*scale),fade);
}
// Four original wave scales share the deterministic offline FFT texture.
// Filter the first and second slope moments before evaluating GGX roughness.
// Original analytic night skyline: the reflected ray enters the nearest
// source Manhattan slab or opposite shoreline. Filter by LEAN variance.
inline float v13WaterBox(float x,float a,float b,float s){
    s=max(.001f,s);return saturate((min(x+s,b)-max(x-s,a))/(2*s));
}
inline float v13WaterPulse(float x,float a,float b,float s){
    // Periodic interval integral: handles footprints crossing a cell seam.
    s=max(.001f,s);
    float lo=x-s,hi=x+s;
    float A=floor(lo)*(b-a)+clamp(fract(lo)-a,0.0f,b-a);
    float B=floor(hi)*(b-a)+clamp(fract(hi)-a,0.0f,b-a);
    return saturate((B-A)/(2*s));
}
inline float2 v13WaterShore(constant float4 *g,float z){
    uint count=uint(g[0].y);
    float2 shore=g[20].yz;
    for(uint i=1;i<count;i++){
        float4 a=g[19+i],b=g[20+i];
        shore=mix(shore,mix(a.yz,b.yz,saturate((z-a.x)/(b.x-a.x))),step(a.x,z));
    }
    return shore;
}
inline float3 v13WaterCity(float3 p,float3 v,float3 n,float variance,float pond,float fresnel,constant V9Environment &e,constant float4 *g){
    float night=smoothstep(.55f,1.35f,e.state.x);
    // Environment state is uniform across the draw; skip daytime analytic work.
    if(night<=0.0f)return float3(0);
    float region=smoothstep(g[0].z-400,g[0].z-100,p.z)*(1-smoothstep(g[0].w+200,g[0].w+600,p.z));
    // Do not put derivative expressions in a nonuniform early-return branch.
    float3 R=reflect(-v,n);float horiz=max(length(R.xz),.001f);
    float2 dir=R.xz/horiz,P=p.xz;
    float tanEl=R.y/horiz;
    float2 inv=select(float2(-1),float2(1),dir>=0.0f)/max(abs(dir),float2(.0001f));
    float tIsland=1e5f;
    for(uint i=0;i<uint(g[0].x);i++){
        float4 box=g[4+i];float2 a=(box.xy-P)*inv,b=(box.zw-P)*inv;
        float2 near=min(a,b),far=max(a,b);
        float tn=max(near.x,near.y),tf=min(far.x,far.y);
        if(tn>=0&&tn<=tf)tIsland=min(tIsland,tn);
    }
    float2 shore=v13WaterShore(g,P.y);
    float tRaw=(mix(shore.x,shore.y,step(0.0f,dir.x))-P.x)*inv.x;
    float tShore=mix(8000.0f,clamp(tRaw,60.0f,8000.0f),step(0.0f,tRaw));
    float onIsland=step(tIsland,tShore),lake=step(.5f,pond);
    float2 ca=(g[1].xy-P)*inv,cb=(g[1].zw-P)*inv;
    float2 far=max(ca,cb);
    float tPark=clamp(min(far.x,far.y),60.0f,4200.0f);
    float tHit=mix(min(tIsland,tShore),tPark,lake);
    float2 hit=P+dir*tHit;
    float h=tHit*tanEl,u=hit.x+hit.y;
    float4 st=g[2],st2=g[3];
    float mid=smoothstep(st.x,st.y,hit.y)*(1-smoothstep(st.z,st.w,hit.y));
    float manhattan=mix(70.0f,215.0f,max(mid,smoothstep(4400.0f,4950.0f,hit.y)));
    float jc=smoothstep(3300.0f,3900.0f,hit.y)*(1-smoothstep(6100.0f,6500.0f,hit.y))*step(hit.x,0.0f);
    float lic=smoothstep(st2.x,st2.y,hit.y)*(1-smoothstep(st2.z,st2.w,hit.y))*step(0.0f,hit.x);
    float skyline=mix(mix(mix(30.0f,120.0f,max(jc,lic)),manhattan,onIsland),120.0f,lake);
    float brightness=mix(mix(.6f,1.0f,onIsland),.8f,lake);
    float sigma2=2*sqrt(max(variance,0.0f));
    float sV=tHit*sigma2+fwidth(h)+.5f,sU=tHit*sigma2*max(v.y,.05f)+fwidth(u)+.3f;
    float lot=floor(u/24.0f),r1=v11Hash(float2(lot,5.1f)),r2=v11Hash(float2(lot,9.7f)),r3=v11Hash(float2(lot,13.3f));
    float lotMix=smoothstep(5.0f,20.0f,sU);
    float upper=mix(v13WaterBox(h,4.5f,skyline*(r1*r1+.3f),sV),v13WaterBox(h,4.5f,skyline*.63f,sV),lotMix);
    float ground=v13WaterBox(h,0,4.5f,sV),dens=mix(.2f,.6f,r2);
    float2 bay=float2(u/3.2f,h/3.6f);
    float litWin=step(v11Hash(floor(bay)+lot*.731f),dens);
    float pane=v13WaterPulse(fract(bay.x),.16f,.84f,sU/3.2f)*v13WaterPulse(fract(bay.y),.3f,.88f,sV/3.6f);
    float winDetail=1-smoothstep(.7f,1.8f,max(sU/3.2f,sV/3.6f));
    float windows=mix(mix(dens*.394f,litWin*pane,winDetail),.4f*.394f,lotMix);
    float3 tint=mix(mix(v9EnvRGB(0xffc58a),v9EnvRGB(0xdde6ff),step(.62f,r3)),v9EnvRGB(0xf6d3aa),lotMix);
    float shopLit=mix(mix(.1f,1.0f,step(.35f,r3)),.7f,lotMix);
    float lampDist=abs(fract(u/30.0f)-.5f)*30.0f;
    float lampU=mix(v13WaterBox(lampDist,-.45f,.45f,sU),.9f/30.0f,smoothstep(5.0f,14.0f,sU));
    float lamps=lampU*v13WaterBox(h,8.2f,8.8f,sV)*70.0f;
    float3 city=tint*(windows*upper*.95f)+v9EnvRGB(0xffcf9a)*(ground*shopLit*.4f)+v9EnvRGB(0xffd9b0)*lamps;
    float treeline=mix(1.0f,smoothstep(.2f,.42f,tanEl),lake);
    return city*brightness*treeline*fresnel*night*region;
}
inline float3 v11Water(StaticOut in,constant V9Environment &e,float time,texture2d<float> wave,constant float4 *reflectionGeo){
    float3 p=in.worldPosition,v=normalize(in.viewVector);
    float pond=smoothstep(-1.2f,-.2f,p.y);
    const float4 scales=float4(61,23.3,8.7,3.3),angles=float4(0,1.93,4.07,2.71),sigma=float4(.052,.06,.064,.064);
    float gust=smoothstep(.18f,.82f,v11Noise(p.xz*.0047f+float2(time*.011f,-time*.007f))*.62f+v11Noise(p.xz*.0135f+float2(-time*.009f,time*.013f)+31.7f)*.38f);
    float energy=mix(.45f,1.3f,gust)*mix(1.0f,.42f,pond);
    float2 q=p.xz*mix(1.0f,2.6f,pond),slope=float2(0);float variance=energy*energy*.0022f,crest=0;
    // Original LEAN moments: footprint-filtered mean and mean square.
    constexpr sampler waveSampler(coord::normalized,address::repeat,filter::linear,mip_filter::linear,max_anisotropy(8));
    for(uint i=0;i<4;i++){
        float c=cos(angles[i]),s=sin(angles[i]),L=scales[i];
        float speed=.8f*sqrt(L/9.0f)/L;
        float2 uv=float2(q.x*c-q.y*s,q.x*s+q.y*c)/L+float2(cos(.3f),sin(.3f))*speed*time;
        float4 smp=wave.sample(waveSampler,uv,gradient2d(dfdx(uv),dfdy(uv)));
        float amp=energy*sigma[i];
        slope+=float2(smp.x*c+smp.y*s,smp.y*c-smp.x*s)*amp;
        variance+=max(smp.z-dot(smp.xy,smp.xy),0.0f)*amp*amp;
        crest+=smp.w*sigma[i];
    }
    float3 n=normalize(mix(normalize(in.normal),normalize(float3(-slope.x,1,-slope.y)),smoothstep(.5f,.9f,in.normal.y)));
    float fresnel=.02f+.98f*pow(1-saturate(dot(n,v)),5.0f);
    float silt=v11Noise(p.xz*.0031f+7.3f);
    float3 body=mix(v9EnvRGB(0x162d2c),v9EnvRGB(0x2e3f36),smoothstep(.25f,.85f,silt));
    body=mix(body,mix(v9EnvRGB(0x24321f),v9EnvRGB(0x33402a),silt),pond)*(1+.35f*smoothstep(.6f,2.4f,crest*4.0f));
    float rough=clamp(pow(variance,.25f)+pond*.05f,.08f,.65f);
    float3 reflection=v9Sky(reflect(-v,n).y,e);
    float3 color=mix(body*v9Lighting(n,p.y,1,e),reflection,fresnel)+v9Specular(n,v,body,rough,clamp(fresnel*1.6f,0.0f,.9f),1,e);
    color+=v13WaterCity(p,v,n,variance,pond,fresnel,e,reflectionGeo);
    return v9Fog(color,in.viewVector,e);
}
fragment float4 nycV11HarborFragment(StaticOut in [[stage_in]],texture2d<float> wave [[texture(6)]],constant V9Environment &e [[buffer(6)]],constant float4 &urban [[buffer(9)]],constant float4 *reflectionGeo [[buffer(12)]]){
    if(in.legacy>.5f)return float4(in.color,1);
    return float4(v11Water(in,e,urban.x,wave,reflectionGeo),1);
}
// Source bumpNormal derivative formulation in camera-relative world space.
inline float3 v13SurfaceNormal(float3 position,float3 normal,float height){
    float3 dx=dfdx(position),dy=dfdy(position);
    float3 r1=cross(dy,normal),r2=cross(normal,dx);
    float det=dot(dx,r1);
    if(abs(det)<1e-9f)return normal;
    float3 grad=sign(det)*(dfdx(height)*r1+dfdy(height)*r2);
    float3 result=abs(det)*normal-grad;
    return dot(result,result)>1e-18f?normalize(result):normal;
}
fragment float4 nycV11MaterialFragment(StaticOut in [[stage_in]],depth2d<float> shadow [[texture(0)]],texture2d<float> landUse [[texture(1)]],texture2d_array<float> posters [[texture(3)]],texture2d<float> wave [[texture(6)]],
    constant V9Environment &e [[buffer(6)]],constant V9LampSet &lamps [[buffer(7)]],
    const device float4 *materials [[buffer(8)]],constant float4 &urban [[buffer(9)]],constant float4 &atmosphere [[buffer(10)]],constant float *surfaceWater [[buffer(11)]],constant float4 *reflectionGeo [[buffer(12)]],constant float4 *roadLights [[buffer(13)]],constant float4 &surfaceState [[buffer(14)]],texture2d<float> roadColor [[texture(7)]],texture2d<float> roadNormal [[texture(8)]],texture2d<float> roadARM [[texture(9)]],texture2d<float> sidewalkColor [[texture(10)]],texture2d<float> sidewalkNormal [[texture(11)]],texture2d<float> sidewalkARM [[texture(12)]],texture2d<float> asphaltColor [[texture(16)]],texture2d<float> asphaltNormal [[texture(17)]],texture2d<float> asphaltARM [[texture(18)]]) {
    bool lens=in.rgb>=0xfefdf1&&in.rgb<=0xfefdf3;
    if(in.legacy>.5f)return float4(lens?float3(.83,.82,.78):in.color,1);
    if(lens){
        float night=smoothstep(.4f,1.1f,e.state.x);
        float3 day=v9EnvRGB(in.rgb==0xfefdf1?0x8f918c:0xd4d2c8);
        float3 glow=v9EnvRGB(in.rgb==0xfefdf1?0xfff1d6:0xffe4b0)*(in.rgb==0xfefdf1?2.1f:1.95f);
        return float4(v9Fog(mix(day,glow,night),in.viewVector,e),1);
    }
    const device float4 *m=materials+in.materialID*8;
    uint family=uint(m[0].x);float3 n=normalize(in.normal);
    float3 p=in.worldPosition;
    if(family==10u)return float4(v11Water(in,e,urban.x,wave,reflectionGeo),1);
    if(family==19u&&in.uvValid>.999f){
        // Original CanvasTexture pixels, LED sweep and ticker in linear HDR.
        constexpr sampler artwork(coord::normalized,address::clamp_to_edge,filter::linear,mip_filter::linear);
        float2 uv=clamp(in.uv,0.0f,1.0f);
        uint theme=min(5u,uint(m[2].x));
        float3 poster=posters.sample(artwork,float2(uv.x,1-uv.y),theme).rgb;
        float2 phase=uv*float2(360.0f,200.0f);
        float2 resolved=1-smoothstep(float2(.6f),float2(3.14159265f),fwidth(phase));
        float scanX=.965f+sin(phase.x)*.035f*resolved.x;
        float scanY=.955f+sin(phase.y)*.045f*resolved.y;
        float border=smoothstep(0.0f,.018f,uv.x)*smoothstep(0.0f,.018f,uv.y)*(1-smoothstep(.982f,1.0f,uv.x))*(1-smoothstep(.982f,1.0f,uv.y));
        float t=urban.x,sweepPos=sin(t*(1.15f+float(theme)*.18f))*.38f+.5f;
        float sweep=pow(saturate(1-abs(uv.x-sweepPos)*2.4f),3.0f)*.28f;
        float ticker=smoothstep(.2f,.8f,sin(uv.x*42.0f+t*5.2f))*(1-step(.20f,uv.y))*.22f;
        return float4(v9Fog(poster*(1.18f+sweep+ticker)*scanX*scanY*border,in.viewVector,e),1);
    }
    float vis=v9ShadowVisibility(shadow,in.localPosition,n,e)*v13CloudVisibility(p,e,urban,atmosphere);
    float3 light=v9Lighting(n,p.y,vis,e)+v9LocalLights(in.localPosition,n,lamps);
    if(family==0u)return float4(v9Fog(v9Decode(in.color)*light,in.viewVector,e),1);
    float3 base=v9EnvRGB(uint(m[0].y)),emission=v9EnvRGB(uint(m[1].x))*m[1].y;
    float rough=m[0].z,metal=m[0].w,night=smoothstep(.05f,1.0f,e.state.x);
    float relief=0;
    float4 a=m[2],b=m[3],c=m[4];
    float along=abs(n.x)>abs(n.z)?p.z:p.x;
    if(family==2u){
        float noise=v11Noise(p.xz*.35f+p.y*.21f),streak=v11Noise(float2((p.x+p.z)*1.3f,p.y*.06f));
        base*= (1-a.x+noise*a.x*1.2f)*mix(.9f,1.06f,streak);
        if(a.y>0){
            float cv=p.y/a.y,cu=along/(a.y*2.3f)+floor(cv)*.5f;
            float joint=v11Pulse(fract(cv),0,.92f)*v11Pulse(fract(cu),0,.965f);
            float detail=1-smoothstep(.10f,.5f,max(fwidth(cv),fwidth(cu)));
            base*=mix(1.0f,mix(.7f,1.0f,joint)*(.92f+.16f*v11Hash(float2(floor(cu),floor(cv)))),detail);
        }
        emission+=base*float3(1,.86,.68)*night*a.z;
    }else if(family==3u){emission+=base*(a.x+night*a.y);}
    else if(family==4u){base=mix(base,v9EnvRGB(uint(a.x)),step(.5f,fract(p.y/a.y)));}
    else if(family==5u){emission+=float3(.3,.6,1)*night*a.x;}
    else if(family==6u){emission+=v9EnvRGB(uint(m[1].x))*night*a.x;}
    else if(family==7u||family==8u){
        float2 grid=float2(along/a.x,p.y/a.y);
        float wall=1-smoothstep(.65f,.9f,abs(n.y)),solid=0,coping=0;
        float4 boxCenter=m[6],boxSize=m[7];
        if(boxSize.x>0&&boxSize.y>0&&boxSize.z>0){
            bool alongZ=abs(n.x)>=abs(n.z);
            float width=alongZ?boxSize.z:boxSize.x;
            float start=(alongZ?boxCenter.z:boxCenter.x)-width*.5f;
            float s=along-start;
            float pier=min(boxCenter.w,width*.2f);
            float inner=max(.01f,width-2*pier);
            float bays=max(1.0f,floor(inner/a.x+.5f));
            float wallSeed=floor(boxSize.w+dot(n,float3(17,0,37)));
            grid.x=(s-pier)/(inner/bays)+wallSeed;
            float edge=1-step(pier,s)*step(s,width-pier);
            float bottom=boxCenter.y-boxSize.y*.5f,top=boxCenter.y+boxSize.y*.5f;
            float floorBase=floor(grid.y)*a.y;
            float whole=step(bottom-.05f,floorBase)*step(floorBase+a.y,top+.05f);
            solid=max(edge*(1-step(grid.y,1.0f)),1-whole);
            coping=(1-step(.32f,top-p.y))*wall;
        }
        float2 q=fract(grid);
        float detail=1-smoothstep(.18f,.7f,max(fwidth(grid.x),fwidth(grid.y)));
        float window;
        if(family==7u){
            window=v11Pulse(q.x,(1-b.z)*.5f,(1+b.z)*.5f)*v11Pulse(q.y,(1-b.w)*.5f,(1+b.w)*.5f);
            float sash=max(v11Pulse(q.y,.508f,.532f),v11Pulse(q.x,.491f,.509f)*.55f);
            float cornice=v11Pulse(fract(grid.y/6),.86f,1);
            base=mix(base,v9EnvRGB(uint(b.x)),cornice*wall*detail);
            window*= (1-sash)*(1-cornice);
        }else{
            window=v11Pulse(q.x,c.y,1-c.y)*v11Pulse(q.y,c.z,1-c.y);
            base=v9EnvRGB(uint(b.x));
        }
        window*=wall*detail*(1-solid)*(1-coping);
        // Close-range reveal and glazing response on original source bays.
        // Derivative-filtered masks use the same openings, not new façade
        // geometry, and never modify the existing solid pier/coping coverage.
        float2 extent=family==7u?float2(b.z,b.w)*.5f:float2(.5f-c.y,.5f-c.z);
        float2 edge=abs(q-.5f)-extent;
        float border=(1-smoothstep(.008f,.045f,abs(max(edge.x,edge.y))))*wall*detail*(1-solid)*(1-coping);
        float verticalReveal=v11Pulse(q.x,.5f-extent.x-.035f,.5f-extent.x+.012f)*v11Pulse(q.y,.5f-extent.y,.5f+extent.y);
        float sill=v11Pulse(q.x,.5f-extent.x-.045f,.5f+extent.x+.045f)*v11Pulse(q.y,.5f-extent.y-.055f,.5f-extent.y-.012f);
        float trim=(verticalReveal*.14f+sill*.20f)*wall*detail*(1-solid)*(1-coping);
        float nearDetail=1-smoothstep(30.0f,120.0f,length(in.viewVector));
        base*=1-trim*nearDetail;
        base=mix(base,v9EnvRGB(uint(b.y)),window);
        float3 glassSky=v9Sky(reflect(-normalize(in.viewVector),n).y,e);
        float grazing=pow(1-saturate(abs(dot(n,normalize(in.viewVector)))),5.0f);
        base=mix(base,glassSky,window*nearDetail*(.08f+.20f*grazing));
        base*=1-border*.13f*nearDetail;
        rough=mix(rough,.19f,window*nearDetail);
        metal=mix(metal,.24f,window*nearDetail);
        base=mix(base,v9EnvRGB(uint(b.x)),coping*detail);
        float lit=step(1-a.z,v11Hash(floor(grid)+float2(c.x,19.4f)));
        float3 warm=mix(v9EnvRGB(0xcfe2ff),v9EnvRGB(0xffcf86),step(1-a.w,v11Hash(floor(grid)+83.1f)));
        emission+=warm*lit*window*night*1.8f;
        if(family==7u)emission+=v9EnvRGB(uint(m[1].z))*night*smoothstep(m[1].w,m[1].w+2,p.y)*.35f;
        if(family==8u){
            float3 r=reflect(-normalize(in.viewVector),n);
            base=mix(base,v9Sky(r.y,e),window*c.w*.35f);
        }
    }else if(family==9u&&in.uvValid>.999f){
        float2 uv=in.uv;float bay=uv.x*7,bayCenter=((floor(bay)+.5f)/7-.5f)*2;
        float arch=1-bayCenter*bayCenter*.72f,vBase=.14f+arch*.10f,vApex=vBase+arch*.56f;
        float t=saturate((uv.y-vBase)/max(.04f,vApex-vBase));
        float side=(1-step(.70f,abs(n.y)))*step(abs(bayCenter),.78f);
        float outer=v11Pulse(uv.y,vBase,vApex)*v11Pulse(fract(bay),.5f-.36f*(1-t),.5f+.36f*(1-t))*side;
        float inner=v11Pulse(uv.y,vBase+.035f,vApex-.035f)*v11Pulse(fract(bay),.5f-.28f*(1-t),.5f+.28f*(1-t))*side;
        float seam=v11Pulse(fract(uv.x*14),.455f,.545f)*side;
        base=mix(base,v9EnvRGB(uint(a.x)),seam*.65f);
        base=mix(base,v9EnvRGB(uint(a.y)),outer);
        base=mix(base,v9EnvRGB(uint(a.z)),inner);
        emission+=v9EnvRGB(uint(a.w))*inner*night*1.4f;
    }
    if(family==11u){
        float macro=v11FilteredNoise(p.xz,.06f),mid=v11FilteredNoise(p.xz,.35f),micro=v11FilteredNoise(p.xz,3.8f);
        float mow=sin(p.x*.55f+p.z*.25f)*.5f+.5f;
        base=mix(mix(base,v9EnvRGB(uint(a.x)),macro*.45f+mid*.35f+mow*.20f),v9EnvRGB(uint(a.y)),micro*.38f);
        // Near-field blade clusters and scattered dry soil, filtered in world units.
        float fine=v11FilteredNoise(p.xz,48.0f);
        float nearDetail=1-smoothstep(8.0f,35.0f,length(in.viewVector));
        float dry=smoothstep(.66f,.86f,v11FilteredNoise(p.xz,2.4f));
        base*=mix(1.0f,.79f+.42f*fine,nearDetail);
        base=mix(base,v9EnvRGB(0x6f6043),dry*.16f*nearDetail);
        rough=.92f;
        relief=(v11FilteredNoise(p.xz,7.5f)-.5f)*.008f*(1-smoothstep(10.0f,85.0f,length(in.viewVector)));
    }else if(family==12u){
        // The full-resolution Manhattan road deck is material family 12.
        // It previously omitted the wet-road BRDF and reflection weight,
        // while the coarse road strips had both. Use the same path.
        if(n.y>.85f){
            float reflectionWeight=0;
            float wetness=v14RoadWetness(p.xz,surfaceWater,e,atmosphere.z>.5f);
            V14SurfaceSample surface=v14RoadSurface(p.xz,in.viewVector,surfaceState.x,roadColor,roadNormal,roadARM,asphaltColor,asphaltNormal,asphaltARM);
            float3 road=roadRadiance(p.xz,n,in.viewVector,vis,wetness,reflectionWeight,e,urban.x,urban.w,surface);
            road+=base*(v9LocalLights(in.localPosition,n,lamps)+v14RoadHeadlights(in.localPosition,n,roadLights,e));
            return float4(v9Fog(road,in.viewVector,e),1-reflectionWeight);
        }
        float patch=v11FilteredNoise(p.xz,.18f),fine=v11FilteredNoise(p.xz,3.2f),grit=v11FilteredNoise(p.xz,16);
        float stain=smoothstep(.52f,.84f,v11FilteredNoise(p.xz,.42f));
        base=mix(base,v9EnvRGB(uint(a.x)),fine*.36f+grit*.22f+patch*.26f)*(1-stain*.32f);
    }else if(family==13u||family==14u){
        float2 grid=p.xz/a.y;
        float joints=1-v11Pulse(fract(grid.x),.028f,.972f)*v11Pulse(fract(grid.y),.028f,.972f);
        float detail=1-smoothstep(.15f,.6f,max(fwidth(grid.x),fwidth(grid.y)));
        base=mix(base,v9EnvRGB(uint(a.x)),v11FilteredNoise(p.xz,.48f))*(1-joints*.42f*detail);
        // Source createSidewalkMaterial/createCurbMaterial: use the retained
        // regional water field already bound by the road renderer.
        float wet=v14RoadWetness(p.xz,surfaceWater,e,atmosphere.z>.5f);
        float film=smoothstep(.2f,.8f,wet);
        if(family==13u){
            float field=v11Noise(p.xz*.14f+float2(7.4f,-13.1f))*.65f+v11Noise(p.xz*.38f)*.35f;
            float level=mix(.86f,.56f,saturate((wet-.1f)/.55f))+.06f;
            float damp=smoothstep(level-.09f,level-.015f,field);
            float pool=smoothstep(level,level+.022f,field)*smoothstep(.1f,.22f,wet)*smoothstep(.5f,.9f,n.y);
            float panel=v11Hash(floor(grid));
            base*= (.92f+.16f*panel)*mix(1.0f,.72f,max(damp,pool))*mix(1.0f,.8f,film);
            rough=mix(mix(.90f-panel*.06f,.55f,max(film,damp*.7f)),.2f,pool);
            float fresnel=pow(1-saturate(normalize(in.viewVector).y),5.0f)*.98f+.02f;
            metal=clamp(fresnel*1.6f,0.0f,.85f)*max(pool,film*.3f);
            relief=((v11FilteredNoise(p.xz,4.5f)-.5f)*.003f-joints*.012f*detail)*(1-smoothstep(14.0f,140.0f,length(in.viewVector)))*(1-pool);
        }else{
            base*=mix(1.0f,.78f,film);
            rough=mix(.72f,.5f,film);
            relief=(v11FilteredNoise(p.xz,5.5f)-.5f)*.0022f*(1-smoothstep(12.0f,120.0f,length(in.viewVector)));
        }
        // Concrete aggregate and slab-edge weathering remain fixed to world space.
        float nearDetail=1-smoothstep(8.0f,32.0f,length(in.viewVector));
        float aggregate=v11FilteredNoise(p.xz,72.0f);
        float edgeWeather=v11FilteredNoise(p.xz,8.0f);
        base*=mix(1.0f,.87f+.26f*aggregate,nearDetail);
        base*=1-.15f*joints*detail*edgeWeather;
        rough=mix(rough,.94f,nearDetail*.6f*(1-film));
        if(family==14u)base*=mix(.68f,1.0f,smoothstep(.5f,.85f,n.y));
        if(family==13u && n.y>.85f){
            V14SurfaceSample s=v14SurfaceSample(p.xz,in.viewVector,surfaceState.x,sidewalkColor,sidewalkNormal,sidewalkARM,2.0f);
            base=mix(base,s.color*mix(1.0f,.65f,film),s.weight)*mix(1.0f,s.arm.r,s.weight*.5f);
            rough=mix(rough,clamp(s.arm.g,.25f,1.0f),s.weight*(1-film));
            n=v14SurfaceNormal(n,s,.5f*(1-film));
        }
    }else if(family==15u){
        // Direct native translation of source hexCell/pavingJoints.
        float style=in.uvValid>.999f?in.uv.x:1;
        float detail=1-smoothstep(12.0f,170.0f,length(in.viewVector));
        float2 w=p.xz;
        float joints=0,h=.5f;
        if(style<.5f){
            float2 q=w/.21f,r=float2(1,1.7320508f),halfR=r*.5f;
            float2 ca=q-r*floor(q/r)-halfR;
            float2 cb=q-halfR-r*floor((q-halfR)/r)-halfR;
            float2 g=dot(ca,ca)<=dot(cb,cb)?ca:cb;
            float2 ab=abs(g);
            float edge=.5f-max(dot(ab,float2(.5f,.8660254f)),ab.x);
            float aa=max(fwidth(edge),.0001f);
            joints=(1-smoothstep(.035f-aa,.035f+aa,edge))*detail;
            float fade=1-smoothstep(.15f,.65f,length(fwidth(q)));
            h=mix(.5f,v11Hash(q-g),fade);
            base=mix(v9EnvRGB(0x41413e),v9EnvRGB(0x5c5b57),h);rough=.9f;
        }else{
            float row=floor(w.y/.45f);
            float offset=(row-2*floor(row*.5f))*.45f;
            float2 grid=style<1.5f?float2((w.x+offset)/.9f,w.y/.45f):w/.6f;
            float fade=1-smoothstep(.15f,.65f,length(fwidth(grid)));
            float2 edge=min(fract(grid),1-fract(grid));
            float2 width=style<1.5f?float2(.01f/.9f,.01f/.45f):float2(.012f/.6f);
            float2 aa=max(fwidth(grid),float2(.0001f));
            joints=max(1-smoothstep(width.x-aa.x,width.x+aa.x,edge.x),1-smoothstep(width.y-aa.y,width.y+aa.y,edge.y))*detail;
            float2 id=floor(grid);
            h=mix(.5f,v11Hash(id),fade);
            if(style<1.5f){
                base=mix(v9EnvRGB(0x9d9c95),v9EnvRGB(0xbab9b1),h);
                base=mix(base,v9EnvRGB(0x6a6964),step(.85f,v11Hash(id+float2(17.3f,5.1f)))*fade);
                rough=.72f;
            }else{base=mix(v9EnvRGB(0x62686d),v9EnvRGB(0x878b8c),h);rough=.78f;}
        }
        float grime=v11FilteredNoise(w,.35f),grit=(v11FilteredNoise(w,13.0f)-.5f)*.06f*detail;
        base=max(float3(0),base*(.91f+.18f*grime)+grit)*(1-.42f*joints);
        relief=((v11FilteredNoise(w,5.0f)-.5f)*.0025f-joints*.006f)*(1-smoothstep(10.0f,110.0f,length(in.viewVector)));
    }else if(family==16u&&urban.y>.5f){
        constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::linear);
        float4 lu=landUse.sample(s,(p.xz-float2(-14000,-24000))/float2(32000,52000));
        float tree=v11FilteredNoise(p.xz,.11f),woods=smoothstep(.35f,.7f,v11FilteredNoise(p.xz,.045f)+tree*.35f);
        float3 green=mix(v9EnvRGB(0x304221),v9EnvRGB(0x4d5e30),tree);
        float3 park=mix(v9EnvRGB(0x5c7333),green,woods);
        float3 urbanGround=mix(v9EnvRGB(0x4c4d4f),v9EnvRGB(0x6e6963),v11FilteredNoise(p.xz,.07f));
        urbanGround=mix(urbanGround,green,lu.b*.35f);
        float3 industry=mix(v9EnvRGB(0x807d78),v9EnvRGB(0xb3b0ab),v11FilteredNoise(p.xz,1.0f/26));
        float marshNoise=v11FilteredNoise(p.xz,.02f);
        float3 marsh=mix(mix(v9EnvRGB(0x78804f),v9EnvRGB(0x5c6e3d),tree),v9EnvRGB(0x384247),smoothstep(.47f,.5f,marshNoise)*(1-smoothstep(.5f,.53f,marshNoise)));
        base=mix(mix(mix(urbanGround,industry,lu.g*(1-lu.b*.6f)),marsh,lu.a),park,lu.r);
        if(a.x>.5f){
            float steep=smoothstep(.22f,.70f,1-n.y),g=(p.z+p.x*.35f)/3.4f;
            float joint=(1-v11Pulse(fract(g),.07f,.93f))*(1-smoothstep(.3f,1.0f,fwidth(g)));
            float3 rock=mix(v9EnvRGB(0x403c38),v9EnvRGB(0x665e54),v11FilteredNoise(float2(p.x+p.z*.12f,p.y),.05f));
            base=mix(base,rock*(1-.45f*joint),steep);
        }
    }else if(family==17u){
        float course=v11Pulse(fract(p.y/a.x),0,.92f),wet=1-smoothstep(a.y,a.z,p.y);
        base=mix(v9EnvRGB(0x6b6963),v9EnvRGB(0x8c8780),v11FilteredNoise(float2(p.x+p.z*.09f,p.y),.6f))*mix(.8f,1.0f,course);
        base=mix(base,v9EnvRGB(0x33382e),wet*.85f);rough=mix(.9f,.45f,wet);
    }else if(family==18u){
        // Original createParkWallMaterial: staggered schist/gneiss ashlar
        // with row-specific block widths, mortar and bluestone top coping.
        float u=p.x*abs(n.z)+p.z*abs(n.x);
        float row=floor(p.y/.31f),off=v11Hash(float2(row,3.7f))*1.3f;
        float blockL=v11Hash(float2(row,9.1f))*.35f+.62f;
        float2 cell=float2((u+off)/blockL,p.y/.31f);
        float id=v11Hash(float2(floor(cell.x),row));
        float2 edge=min(fract(cell),1-fract(cell));
        float2 fw=max(fwidth(cell),float2(.0001f));
        float2 jointWidth=float2(.018f/blockL,.016f/.31f);
        float mortar=max(1-smoothstep(jointWidth.x-fw.x,jointWidth.x+fw.x,edge.x),1-smoothstep(jointWidth.y-fw.y,jointWidth.y+fw.y,edge.y));
        float detail=1-smoothstep(12.0f,160.0f,length(in.viewVector));
        float stoneRough=v11FilteredNoise(float2(u,p.y),5.0f);
        float3 stone=mix(v9EnvRGB(0x55524d),v9EnvRGB(0x8a8378),id)*(.86f+.24f*stoneRough);
        float3 wall=mix(stone,v9EnvRGB(0x3a3833),mortar*detail*.75f);
        float3 coping=mix(v9EnvRGB(0x8f8e88),v9EnvRGB(0x75746d),v11FilteredNoise(p.xz,.7f));
        base=mix(wall,coping,smoothstep(.6f,.9f,n.y));
        rough=mix(.9f,.72f,smoothstep(.6f,.9f,n.y));metal=0;
        relief=(v11FilteredNoise(float2(u,p.y),3.0f)*.012f-mortar*.012f)*(1-smoothstep(8.0f,90.0f,length(in.viewVector)))*(1-smoothstep(.6f,.9f,n.y));
    }
    // Keep the geometric normal for shadow-map bias; use the perturbed
    // normal for direct/ambient illumination and specular response only.
    if(family==11u||family==13u||family==14u||family==15u||family==18u){
        n=v13SurfaceNormal(in.localPosition,n,relief);
        light=v9Lighting(n,p.y,vis,e)+v9LocalLights(in.localPosition,n,lamps);
    }
    float3 reflected=v9Sky(reflect(-normalize(in.viewVector),n).y,e)*mix(.025f,.32f,metal)*(1-rough);
    if(family==11u)reflected*=.3f;
    float3 color=base*light*(1-metal*.45f)+v9Specular(n,in.viewVector,base,rough,metal,vis,e)+reflected+emission;
    return float4(v9Fog(color,in.viewVector,e),1);
}

// Source railing is fitted only to the pre-existing 3.4m x 1m x 1.1m guard envelope.
inline float3 v14FurnitureLocal(float3 p,uint authored){
    if(authored==2u)return (p-float3(-.004333f,5.123857f,-.091525f))*float3(3.4f/4.711302f,1.0f/.984132f,1.1f/1.386675f);
    if(authored==3u)return (p-float3(-.004333f,4.123857f,-.084561f))*float3(3.4f/4.793094f,.18f/.772419f,1.1f/1.364432f);
    if(authored==6u)return (p-float3(3.8728335f,-2.137506f,.603696f))*float3(.34f/.774973f,2.15f/6.465872f,1.0f)+float3(-1.45f,-2.2f,.56f);
    if(authored==4u||authored==5u){
        float3 q=(p-float3(-.110556f,2.99f,-.080998f))*float3(2.4f/2.994639f,3.28f/3.61f,.69f/1.371558f)+float3(0,3.5f,.175f);
        if(authored==5u)q.x=-q.x;
        return q;
    }
    return p;
}
vertex StaticOut nycV9FurnitureVertex(uint vid [[vertex_id]],uint iid [[instance_id]],
 const device float4 *vertices [[buffer(0)]],constant float4 &u [[buffer(1)]],
 const device float4 *poses [[buffer(2)]],constant float4 &mode [[buffer(3)]],constant uint &authored [[buffer(4)]]){
 const device float4 *m=poses+iid*5;
 float3x3 transform=float3x3(m[0].xyz,m[1].xyz,m[2].xyz);
 float3 p=transform*v14FurnitureLocal(vertices[vid].xyz,authored)+m[3].xyz-float3(u.x,0,u.y);
 uint first=vid/3*3;
 float3 a=v14FurnitureLocal(vertices[first].xyz,authored);
 float3 raw=cross(transform*(v14FurnitureLocal(vertices[first+1].xyz,authored)-a),transform*(v14FurnitureLocal(vertices[first+2].xyz,authored)-a));
 float3 n=raw/max(length(raw),1e-8f);
 if(authored==5u)n=-n;
 float3 camera=v10CameraEye(u.w,mode);
 float3 target=v10CameraTarget(u.w,mode);
 float3 f=normalize(target-camera),r=normalize(cross(f,float3(0,1,0))),up=cross(r,f),rel=p-camera;
 float z=dot(rel,f),nearZ=v10NearPlane(mode),farZ=1600;
 StaticOut o;o.position=float4(dot(rel,r)*1.7320508/max(u.z,.1f),dot(rel,up)*1.7320508,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
 o.rgb=uint(m[4].x);
 // Authored lamp geometry uses one reserved W tag; other ordinary meshes have W=0.
 if(authored==1u && (uint(vertices[vid].w)&4194304u)!=0u)o.rgb=0xfefdf2u;
 if(authored==8u)o.rgb=0x55ff88u;
 if(authored==9u)o.rgb=0xfefdf1u;
 float3 color=float3((o.rgb>>16)&255u,(o.rgb>>8)&255u,o.rgb&255u)/255.0;
 o.color=mode.w>.5?color*(.42+.58*max(0.0f,dot(n,normalize(float3(-.4,.8,.55))))):color;
 o.normal=n;o.localPosition=p;o.viewVector=camera-p;o.legacy=mode.w;uint packed=uint(vertices[vid].w);o.uv=float2(packed&4095u,packed>>12u)/4095.0f;o.materialID=uint(m[4].y);o.uvValid=o.materialID>=21u&&o.materialID<=34u?1.0f:0.0f;o.worldPosition=vertices[vid].xyz;
 if(o.materialID==34u){o.uv=float2(float(packed&2047u)*20.0f/2047.0f,float((packed>>11u)&1023u)/1023.0f);o.uvValid=float(packed>>21u);}
 if(o.materialID==35u){
    float3 localN=cross(vertices[first+1].xyz-vertices[first].xyz,vertices[first+2].xyz-vertices[first].xyz);
    o.uv=m[4].zw;
    o.uvValid=float(packed>>21u)+(abs(localN.z)>abs(localN.x)?.25f:0.0f);
 }
 // CPU selects exactly one LOD per source site before submission.
 if(authored!=0u){o.materialID=authored==3u?37u:authored==8u?38u:authored==9u?39u:authored==10u?40u:authored==11u?41u:36u;o.uv=float2(packed&2047u,(packed>>11u)&2047u)/2047.0f;if(authored==10u)o.uv=o.uv*2.0f-.5f;o.uvValid=1.0f;}
 if(authored==3u)o.worldPosition=v14FurnitureLocal(vertices[vid].xyz,authored);
 if(o.materialID==33u)o.worldPosition=p+float3(u.x,0,u.y);return o;
}


// Instanced street furniture: differentiated surfaces using captured RGB
// swatches, retaining original lamp emission and shared instance transforms.
inline float v13EscapeBar(float d,float w,float footprint){
    return step(d,max(w,footprint*.5f));
}
inline float v13EscapeFlight(float index,float across,float height,float storey,float nominal,float scale,float py){
    float x=mix(across,3.4f-across,fract(index*.5f)*2.0f)-.5f;
    float y=height-index*storey,railY=(y-x*storey/2.4f)/scale;
    float footprint=fwidth(railY),bay=x*(14.0f/2.4f);
    float pickets=v13EscapeBar(abs(fract(bay+.5f)-.5f),.08f,fwidth(bay))*step(0.0f,railY)*step(railY,1.0f);
    float rails=max(v13EscapeBar(abs(railY+.025f),.055f,footprint),max(v13EscapeBar(abs(railY-.97f),.03f,footprint),v13EscapeBar(abs(railY-.48f),.018f,footprint)));
    float treadY=(floor(x*(16.0f/2.4f))+1.0f)*storey/16.0f;
    float treads=v13EscapeBar(abs(y-treadY),.01f,py);
    float visible=step(0.0f,index)*step(index+1.0f,floor(nominal/storey));
    return max(max(pickets,rails),treads)*visible;
}
inline float v13EscapeProxyCoverage(StaticOut in){
    float storey=in.uv.x,nominal=in.uv.y,scale=storey/3.5f;
    float3 p=in.worldPosition;
    float across=p.x+1.7f,height=p.y*(nominal-1.0f+scale*3.2f)-scale*2.2f;
    float level=height/storey,up=fract(level)*storey,py=fwidth(height);
    float front=step(.125f,fract(in.uvValid));
    float along=mix(p.z+.55f,across,front),bay=along*mix(6.0f/1.1f,20.0f/3.4f,front);
    float pickets=v13EscapeBar(abs(fract(bay+.5f)-.5f),.08f,fwidth(bay))*step(up,scale);
    float guards=max(pickets,max(v13EscapeBar(abs(up-scale*.97f),scale*.03f,py),v13EscapeBar(abs(up-scale*.48f),scale*.018f,py)));
    float deck=v13EscapeBar(abs(up-.04f),.05f,py);
    float stairs=max(v13EscapeFlight(floor(level),across,height,storey,nominal,scale,py),v13EscapeFlight(floor(level)-1.0f,across,height,storey,nominal,scale,py));
    float ladderX=(across-.08f)/.34f,ladderY=(height/scale+2.2f)/2.15f;
    float ladder=max(v13EscapeBar(min(ladderX,1.0f-ladderX),.065f,fwidth(ladderX)),v13EscapeBar(abs(fract(ladderY*8.0f+.5f)-.5f),.07f,fwidth(ladderY)*8.0f))*step(0.0f,ladderY)*step(ladderY,1.0f);
    float part=floor(in.uvValid);
    return mix(mix(max(deck,guards)*step(0.0f,height),stairs,step(1.5f,part)),ladder,step(3.5f,part));
}
fragment float4 nycV13FurnitureFragment(StaticOut in [[stage_in]],depth2d<float> shadow [[texture(0)]],texture2d_array<float> stores [[texture(5)]],constant V9Environment &e [[buffer(6)]],constant V9LampSet &lamps [[buffer(7)]],constant uint &signalState [[buffer(15)]],texture2d<float> propColor [[texture(13)]],texture2d<float> propNormal [[texture(14)]],texture2d<float> propARM [[texture(15)]]){
    if(in.materialID==41u){
        constexpr sampler glassSampler(coord::normalized,address::clamp_to_edge,filter::linear,mip_filter::linear);
        float3 atlas=propColor.sample(glassSampler,in.uv).rgb;
        float fresnel=pow(1.0f-abs(dot(normalize(in.normal),normalize(in.viewVector))),3.0f);
        return float4(v9Fog(mix(atlas,v9EnvRGB(0xc9d4d7),fresnel*.5f),in.viewVector,e),mix(.20f,.45f,fresnel));
    }
    if(in.materialID==38u||in.materialID==39u){
        float night=smoothstep(.4f,1.1f,e.state.x);
        float3 day=v9EnvRGB(in.materialID==38u?0x4d9960u:0xcccac2u);
        float3 glow=v9EnvRGB(in.materialID==38u?0x55ff88u:0xfff1d6u)*1.8f;
        return float4(v9Fog(mix(day,glow,night),in.viewVector,e),1);
    }
    if(signalState>=1u && signalState<=3u && in.legacy<.5f){
        uint lens=in.worldPosition.y>.18f?1u:in.worldPosition.y<-.18f?2u:3u;
        float3 lit=lens==1u?float3(1,.035f,.015f):lens==2u?float3(.025f,1,.2f):float3(1,.57f,.035f);
        float3 color=v9Decode(lens==signalState?lit:float3(.025f,.028f,.025f))*(lens==signalState?3.5f:.65f);
        return float4(v9Fog(color,in.viewVector,e),1);
    }
    bool lens=in.rgb>=0xfefdf1u&&in.rgb<=0xfefdf3u;
    if(in.legacy>.5f&&in.materialID!=34u&&in.materialID!=35u)return float4(lens?float3(.83f,.82f,.78f):in.color,1);
    if(lens){
        float night=smoothstep(.4f,1.1f,e.state.x);
        float3 day=v9EnvRGB(in.rgb==0xfefdf1u?0x8f918c:0xd4d2c8);
        float3 glow=v9EnvRGB(in.rgb==0xfefdf1u?0xfff1d6:0xffe4b0)*(in.rgb==0xfefdf1u?2.1f:1.95f);
        return float4(v9Fog(mix(day,glow,night),in.viewVector,e),1);
    }
    if(in.materialID==34u){
        // Original floorGeometry and near maskNode: part flags are resolved
        // offline. Source UV retains unscaled guard bay coordinates.
        uint part=uint(round(in.uvValid));float2 u=in.uv;
        float2 p=in.worldPosition.xz,grid=p*10.0f;
        float2 bars=step(abs(fract(grid+.5f)-.5f),max(float2(.08f),fwidth(grid)*.5f));
        float edge=min(min(abs(abs(p.x)-1.7f),abs(abs(p.x)-1.2f)),min(abs(abs(p.y)-.55f),abs(p.y+.18f)));
        float frame=step(edge,max(.025f,max(fwidth(p.x),fwidth(p.y))*.5f));
        float guard=max(step(abs(fract(u.x+.5f)-.5f),max(.08f,fwidth(u.x)*.5f)),max(step(abs(u.y-.97f),max(.03f,fwidth(u.y)*.5f)),step(abs(u.y-.48f),max(.018f,fwidth(u.y)*.5f))));
        float ladder=max(step(min(u.x,1-u.x),max(.065f,fwidth(u.x)*.5f)),step(abs(fract(u.y*8.0f+.5f)-.5f),max(.07f,fwidth(u.y)*4.0f)));
        float coverage=part==0u?max(max(bars.x,bars.y),frame):part==2u?1.0f:part==4u?ladder:guard;
        if(coverage<.5f)discard_fragment();
        if(in.legacy>.5f)return float4(in.color,1);
    }
    if(in.materialID==35u){
        if(v13EscapeProxyCoverage(in)<.5f)discard_fragment();
        if(in.legacy>.5f)return float4(in.color,1);
    }
    if(in.materialID>=28u&&in.materialID<=32u){
        constexpr sampler fascia(coord::normalized,address::clamp_to_edge,filter::linear,mip_filter::linear);
        float3 art=stores.sample(fascia,float2(in.uv.x,1-in.uv.y),in.materialID-28u).rgb;
        return float4(v9Fog(art,in.viewVector,e),1);
    }
    float3 n=normalize(in.normal),p=in.worldPosition,v=normalize(in.viewVector);
    float3 base=v9Decode(in.color);
    float rough=.76f,metal=0;
    float nearDetail=1-smoothstep(8.0f,26.0f,length(in.viewVector));
    if(in.materialID==37u){
        // Preserve the original open stair well, even when the source deck
        // atlas/mesh contains a continuous plate. Keep the original grating.
        float2 q=in.worldPosition.xz;
        if(abs(q.x)<1.2f && q.y>-.18f)discard_fragment();
        if(abs(n.y)>.8f){
            float2 grid=q*10.0f;
            float2 bars=step(abs(fract(grid+.5f)-.5f),max(float2(.08f),fwidth(grid)*.5f));
            float edge=min(min(abs(abs(q.x)-1.7f),abs(abs(q.x)-1.2f)),min(abs(abs(q.y)-.55f),abs(q.y+.18f)));
            float frame=step(edge,max(.025f,max(fwidth(q.x),fwidth(q.y))*.5f));
            if(max(max(bars.x,bars.y),frame)<.5f)discard_fragment();
        }
    }
    if(in.materialID==36u||in.materialID==37u||in.materialID==40u){
        constexpr sampler atlas(coord::normalized,address::clamp_to_edge,filter::linear,mip_filter::linear);
        constexpr sampler repeated(coord::normalized,address::repeat,filter::linear,mip_filter::linear);
        bool repeatUV=in.materialID==40u;
        base=repeatUV?propColor.sample(repeated,in.uv).rgb:propColor.sample(atlas,in.uv).rgb;
        float3 arm=repeatUV?propARM.sample(repeated,in.uv).rgb:propARM.sample(atlas,in.uv).rgb;
        base*=mix(.55f,1.0f,arm.r);rough=clamp(arm.g,.08f,1.0f);metal=arm.b;
        float3 dx=dfdx(in.localPosition),dy=dfdy(in.localPosition);
        float2 ux=dfdx(in.uv),uy=dfdy(in.uv);
        float det=ux.x*uy.y-ux.y*uy.x;
        if(abs(det)>1e-9f){
            float3 t=(dx*uy.y-dy*ux.y)/det,b=(dy*ux.x-dx*uy.x)/det;
            t=t-n*dot(n,t);b=b-n*dot(n,b);
            if(length(t)>1e-6f&&length(b)>1e-6f){
                float3 nm=(repeatUV?propNormal.sample(repeated,in.uv).xyz:propNormal.sample(atlas,in.uv).xyz)*2-1;
                n=normalize(normalize(t)*nm.x+normalize(b)*nm.y+n*nm.z);
            }
        }
    }else if(in.materialID==21u){
        // Source cedar barrel: 28 stave bands, five steel hoops.
        float2 u=in.uv;
        float seam=1-smoothstep(0.0f,.08f,abs(fract(u.x*28.0f)-.5f));
        float hoop=1-smoothstep(.05f,.11f,abs(fract(u.y*5.0f)-.5f));
        float fade=1-smoothstep(.25f,.8f,length(fwidth(u)*float2(28,5)));
        base=mix(v9EnvRGB(0x8e6343),v9EnvRGB(0x5c3e26),seam*.55f*fade);
        base=mix(base,v9EnvRGB(0x1f2328),mix(.12f,hoop,fade));
        rough=.78f;metal=hoop*.55f*fade;
    }else if(in.materialID==22u){
        // Original rooftop HVAC fan wells, rings, panel seams and louvers.
        float2 u=in.uv;
        float d=min(length(u-float2(.3f,.5f)),length(u-float2(.7f,.5f)));
        float well=1-smoothstep(.17f,.19f,d);
        float ring=(1-smoothstep(.008f,.025f,abs(fract(d*16.0f)-.5f)))*well;
        float3 top=mix(v9EnvRGB(0x889098),v9EnvRGB(0x1b2026),clamp(well*.82f-ring*.45f,0.0f,1.0f));
        float mask=step(.12f,u.x)*step(u.x,.88f)*step(.18f,u.y)*step(u.y,.82f);
        float slat=mix(.55f,step(.45f,fract(u.y*14.0f)),1-smoothstep(.25f,.8f,fwidth(u.y*14.0f)))*mask;
        float seam=1-smoothstep(0.0f,.03f,abs(fract(u.x*3.0f)-.5f));
        float3 side=mix(v9EnvRGB(0x7c848c),v9EnvRGB(0x282e36),max(slat*.72f,seam*.35f));
        base=mix(side,top,step(.7f,n.y));rough=.52f;metal=.45f;
    }else if(in.materialID==33u){
        // Source yard slab material, world-space lawn/patio and crown pattern.
        float2 q=p.xz;
        float px=length(fwidth(q)),fine=1-smoothstep(.12f,.9f,px);
        float crownLOD=1-smoothstep(3.0f,8.0f,px);
        float grain=mix(.5f,v11Noise(q*1.9f),fine);
        float clump=mix(.5f,v11Noise(q*.7f+5.3f),1-smoothstep(.4f,2.0f,px));
        float patch=(v11Noise(q*.21f)*2-1)*(1-smoothstep(4.0f,12.0f,px));
        float3 ground=mix(mix(v9EnvRGB(0x5d7a3a),v9EnvRGB(0x7a944c),grain),mix(v9EnvRGB(0x8c8679),v9EnvRGB(0xa59e90),grain),smoothstep(.15f,.45f,patch));
        float w1=2,w2=2;
        float2 a=q*.085f,b=q*.16f+17.0f;
        // Cellular nearest-point approximation of the original Worley fields.
        for(int y=-1;y<=1;y++)for(int x=-1;x<=1;x++){
            float2 off=float2(x,y),ia=floor(a)+off,ib=floor(b)+off;
            float2 ha=float2(v11Hash(ia),v11Hash(ia+float2(17.1f,3.8f)));
            float2 hb=float2(v11Hash(ib),v11Hash(ib+float2(17.1f,3.8f)));
            w1=min(w1,length(off+ha-fract(a)));w2=min(w2,length(off+hb-fract(b)));
        }
        float crowns=max(1-smoothstep(.3f,.55f,w1),(1-smoothstep(.25f,.45f,w2))*.85f);
        float rim=smoothstep(0.0f,1.0f,min(w1/.55f,w2/.45f));
        float3 leaves=mix(v9EnvRGB(0x3f5e2a),v9EnvRGB(0x5e7f3b),clump*.6f+grain*.4f)*mix(1.08f,.78f,rim);
        float3 mean=mix(v9EnvRGB(0x3f5e2a),v9EnvRGB(0x5e7f3b),.5f)*.93f;
        base=mix(ground,mix(mean,leaves,crownLOD),mix(.5f,crowns,crownLOD));
        rough=.94f;metal=0;
    }else if(in.materialID==34u||in.materialID==35u){rough=.65f;metal=.6f;}
    else if(in.materialID==23u){rough=.65f;metal=0;}
    else if(in.materialID==24u){rough=.78f;metal=.08f;}
    else if(in.materialID==25u){rough=.65f;metal=.3f;}
    else if(in.materialID==26u){rough=.45f;metal=.68f;}
    else if(in.materialID==27u){rough=.6f;metal=.25f;}
    else if(in.rgb==0xb8241eu||in.rgb==0x183c7au||in.rgb==0x0d6b3fu){
        // Painted hydrant/mailbox/sign body; bounded orange-peel approximation.
        float grain=v11FilteredNoise(float2(p.x+p.z,p.y),110.0f);
        base*=mix(1.0f,.94f+.12f*grain,nearDetail);
        rough=.40f;metal=.32f;
    }else if(in.rgb==0x484642u||in.rgb==0x241c14u){
        float grit=v11FilteredNoise(float2(p.x+p.z,p.y),35.0f);
        base*=mix(1.0f,.82f+.36f*grit,nearDetail);
        rough=.94f;
    }else if(max(in.color.r,max(in.color.g,in.color.b))-min(in.color.r,min(in.color.g,in.color.b))<.09f){
        float brush=v11FilteredNoise(float2(p.x*12.0f+p.z*12.0f,p.y*.4f),22.0f);
        base*=mix(1.0f,.94f+.12f*brush,nearDetail);
        rough=.50f;metal=.28f;
    }
    float vis=v9ShadowVisibility(shadow,in.localPosition,n,e);
    float3 color=base*(v9Lighting(n,in.localPosition.y,vis,e)+v9LocalLights(in.localPosition,n,lamps));
    color+=v9Specular(n,in.viewVector,base,rough,metal,vis,e);
    color+=v9Sky(reflect(-v,n).y,e)*metal*(1-rough)*.08f;
    return float4(v9Fog(color,in.viewVector,e),1);
}

inline float3 personRotate(float4 q,float3 p){return p+2*cross(q.xyz,cross(q.xyz,p)+q.w*p);}
inline float3 personBone(const device float4 *poses,uint frame,uint bone,float3 p,bool normal){
    const device float4 *b=poses+frame*30+bone*2;
    return personRotate(b[0],p)*(normal?1:b[1].w)+(normal?float3(0):b[1].xyz);
}
// Original pedestrian material palettes, stable across visibility and draw order.
inline uint v13PersonPalette(uint part,uint identity){
 const uint coats[16]={0x2b3a52,0x33332f,0x8a6a44,0x5a2f2f,0x4f5238,0x6a6a66,0x222024,0x7d3f22,0x7a2630,0xb89a72,0x2e3e5c,0x1f1d22,0xc9c1b2,0x5b6b4a,0x8c5a7a,0x3c3c40};
 const uint legs[8]={0x22242c,0x35485b,0x51473d,0x7c7160,0x252526,0x2f4a6e,0x46413b,0xcfc8bb};
 const uint shoes[4]={0x252b32,0x201e1c,0x4a3524,0xc8c3b8};
 const uint skin[5]={0xc68863,0xa96f4c,0x8a5535,0x6b3d24,0xd9a077};
 const uint hair[7]={0x1a1512,0x3a2a1a,0x584022,0x6e6862,0x2a2624,0x8f6d43,0x5e3020};
 uint h=identity*747796405u+2891336453u;
 h=((h>>((h>>28u)+4u))^h)*277803737u;h=(h>>22u)^h;
 if(part==0u||part==3u)return coats[h%16u];
 if(part==1u)return legs[(h>>5u)%8u];
 if(part==2u)return shoes[(h>>9u)%4u];
 if(part==4u||part==5u)return skin[(h>>13u)%5u];
 return hair[(h>>18u)%7u];
}
vertex StaticOut nycV10PersonVertex(uint vid [[vertex_id]],const device float4 *mesh [[buffer(0)]],
 constant float4 &u [[buffer(1)]],const device float4 *poses [[buffer(2)]],constant float4 &mode [[buffer(3)]],
 constant float4 &frame [[buffer(4)]],constant float4 &rideState [[buffer(5)]],constant float4 &alternate [[buffer(7)]]){
 float4 a=mesh[vid*3],b=mesh[vid*3+1],skin=mesh[vid*3+2];
 uint i=uint(skin.x),j=uint(skin.y),f0=uint(frame.x),f1=uint(frame.y);
 float3 pp[3],nn[3];uint frames[3]={0u,f0,f1};
 for(uint k=0;k<3;k++){
    pp[k]=mix(personBone(poses,frames[k],i,a.xyz,false),personBone(poses,frames[k],j,a.xyz,false),skin.z);
    nn[k]=mix(personBone(poses,frames[k],i,b.xyz,true),personBone(poses,frames[k],j,b.xyz,true),skin.z);
 }
 float3 locomotion=mix(pp[1],pp[2],frame.z),locomotionN=mix(nn[1],nn[2],frame.z);
 if(alternate.w>.001f){
    float3 rp[2],rn[2];uint af[2]={uint(alternate.x),uint(alternate.y)};
    for(uint k=0;k<2;k++){
       rp[k]=mix(personBone(poses,af[k],i,a.xyz,false),personBone(poses,af[k],j,a.xyz,false),skin.z);
       rn[k]=mix(personBone(poses,af[k],i,b.xyz,true),personBone(poses,af[k],j,b.xyz,true),skin.z);
    }
    locomotion=mix(locomotion,mix(rp[0],rp[1],alternate.z),alternate.w);
    locomotionN=mix(locomotionN,mix(rn[0],rn[1],alternate.z),alternate.w);
 }
 float3 p=mix(pp[0],locomotion,frame.w),n=mix(nn[0],locomotionN,frame.w);
 float cl=cos(rideState.y),sl=sin(rideState.y);
 p=float3(p.x*cl-p.y*sl,p.x*sl+p.y*cl,p.z);
 n=float3(n.x*cl-n.y*sl,n.x*sl+n.y*cl,n.z);
 float c=cos(rideState.x),s=sin(rideState.x);
 p=float3(p.x*c+p.z*s,p.y+mode.y,-p.x*s+p.z*c);
 n=normalize(float3(n.x*c+n.z*s,n.y,-n.x*s+n.z*c));
 float3 camera=v10CameraEye(u.w,mode);
 float3 target=v10CameraTarget(u.w,mode);
 float3 forward=normalize(target-camera),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward),rel=p-camera;
 float z=dot(rel,forward),nearZ=v10NearPlane(mode),farZ=1600;
 StaticOut o;o.position=float4(dot(rel,right)*1.7320508/max(u.z,.1f),dot(rel,up)*1.7320508,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
 o.rgb=v13PersonPalette(min(uint(a.w),7u),42u);o.color=float3((o.rgb>>16)&255u,(o.rgb>>8)&255u,o.rgb&255u)/255.0;
 o.normal=n;o.localPosition=p;o.viewVector=camera-p;o.legacy=mode.w;o.uv=float2(0);o.uvValid=0;o.worldPosition=a.xyz;o.materialID=100u+min(uint(a.w),7u);return o;
}

// Decode numeric float lanes exactly; source morphs are applied before
// the existing two-bone skinning. Zero-filled legacy lanes are neutral.
inline float v13SignedField(uint v,uint bits){
 uint sign=1u<<(bits-1u);
 return float(int(v&((sign<<1u)-1u))-((v&sign)!=0u?int(sign<<1u):0));
}
inline float3 v13CrowdRest(float4 a,float4 b,float4 skin,uint identity){
 uint h=identity*747796405u+2891336453u;
 h=((h>>((h>>28u)+4u))^h)*277803737u;h=(h>>22u)^h;
 float hair=float((h>>8u)&255u)/255.0f;
 float girth=.91f+.20f*float((h>>16u)&255u)/255.0f;
 uint hd=uint(b.w),gd=uint(skin.w);
 float3 delta=float3(v13SignedField(hd,8u),v13SignedField(hd>>8u,8u),v13SignedField(hd>>16u,8u))*.006f;
 float3 axis=float3(v13SignedField(gd,12u),0,v13SignedField(gd>>12u,12u))/4096.0f;
 float amount=a.w>=7.0f?max(0.0f,hair*2.0f-1.0f):min(1.0f,hair*2.0f)-.4f;
 return a.xyz+axis*(girth-1.0f)+delta*amount;
}
vertex StaticOut nycV12CrowdVertex(uint vid [[vertex_id]],uint iid [[instance_id]],const device float4 *mesh [[buffer(0)]],
 constant float4 &u [[buffer(1)]],const device float4 *poses [[buffer(2)]],constant float4 &mode [[buffer(3)]],
 constant float4 *instances [[buffer(4)]],constant uint *identities [[buffer(5)]]){
 float4 origin=instances[iid*2],frame=instances[iid*2+1];
 float4 a=mesh[vid*3],b=mesh[vid*3+1],skin=mesh[vid*3+2];
 float3 rest=v13CrowdRest(a,b,skin,identities[iid]);
 uint i=uint(skin.x),j=uint(skin.y),f0=uint(frame.x),f1=uint(frame.y);
 float3 pp[3],nn[3];uint frames[3]={0u,f0,f1};
 for(uint k=0;k<3;k++){
    pp[k]=mix(personBone(poses,frames[k],i,rest,false),personBone(poses,frames[k],j,rest,false),skin.z);
    nn[k]=mix(personBone(poses,frames[k],i,b.xyz,true),personBone(poses,frames[k],j,b.xyz,true),skin.z);
 }
 float3 p=mix(pp[0],mix(pp[1],pp[2],frame.z),frame.w),n=mix(nn[0],mix(nn[1],nn[2],frame.z),frame.w);
 float c=cos(origin.w),s=sin(origin.w);
 p=float3(p.x*c+p.z*s,p.y,-p.x*s+p.z*c)+origin.xyz-float3(u.x,0,u.y);
 n=normalize(float3(n.x*c+n.z*s,n.y,-n.x*s+n.z*c));
 float3 camera=v10CameraEye(u.w,mode);
 float3 target=v10CameraTarget(u.w,mode);
 float3 forward=normalize(target-camera),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward),rel=p-camera;
 float z=dot(rel,forward),nearZ=v10NearPlane(mode),farZ=1600;
 StaticOut o;o.position=float4(dot(rel,right)*1.7320508/max(u.z,.1f),dot(rel,up)*1.7320508,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
 o.rgb=v13PersonPalette(min(uint(a.w),7u),identities[iid]);o.color=float3((o.rgb>>16)&255u,(o.rgb>>8)&255u,o.rgb&255u)/255.0;
 o.normal=n;o.localPosition=p;o.viewVector=camera-p;o.legacy=mode.w;o.uv=float2(0);o.uvValid=0;o.worldPosition=a.xyz;o.materialID=100u+min(uint(a.w),7u);return o;
}

// Near-crowd live poses use the exact same rest morph and palette as
// baked crowd instances. Pose transforms already contain world heading.
vertex StaticOut nycV13CrowdIKVertex(uint vid [[vertex_id]],uint iid [[instance_id]],const device float4 *mesh [[buffer(0)]],
 constant float4 &u [[buffer(1)]],const device float4 *poses [[buffer(2)]],constant float4 &mode [[buffer(3)]],
 constant float4 *origins [[buffer(4)]],constant uint *identities [[buffer(5)]]){
 float4 a=mesh[vid*3],b=mesh[vid*3+1],skin=mesh[vid*3+2];
 float3 rest=v13CrowdRest(a,b,skin,identities[iid]);
 uint i=uint(skin.x),j=uint(skin.y);
 float3 p=mix(personBone(poses,iid,i,rest,false),personBone(poses,iid,j,rest,false),skin.z);
 float3 n=normalize(mix(personBone(poses,iid,i,b.xyz,true),personBone(poses,iid,j,b.xyz,true),skin.z));
 p+=origins[iid].xyz-float3(u.x,0,u.y);
 float3 camera=v10CameraEye(u.w,mode),target=v10CameraTarget(u.w,mode);
 float3 forward=normalize(target-camera),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward),rel=p-camera;
 float z=dot(rel,forward),nearZ=v10NearPlane(mode),farZ=1600;
 StaticOut o;o.position=float4(dot(rel,right)*1.7320508/max(u.z,.1f),dot(rel,up)*1.7320508,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
 o.rgb=v13PersonPalette(min(uint(a.w),7u),identities[iid]);o.color=float3((o.rgb>>16)&255u,(o.rgb>>8)&255u,o.rgb&255u)/255.0;
 o.normal=n;o.localPosition=p;o.viewVector=camera-p;o.legacy=mode.w;o.uv=float2(0);o.uvValid=0;o.worldPosition=a.xyz;o.materialID=100u+min(uint(a.w),7u);return o;
}

inline float3 v14RidePaint(float index){
    const float3 palette[12]={float3(.80,.77,.72),float3(.12,.19,.25),float3(.47,.13,.10),float3(.24,.28,.30),float3(.75,.65,.19),float3(.17,.37,.69),float3(.17,.34,.25),float3(.91,.90,.85),float3(.58,.31,.19),float3(.35,.20,.38),float3(.35,.45,.53),float3(.055,.065,.075)};
    return palette[min(uint(clamp(index,0.0f,11.0f)),11u)];
}
inline float3 v10RotateX(float3 p,float a){float c=cos(a),s=sin(a);return float3(p.x,p.y*c-p.z*s,p.y*s+p.z*c);}
vertex StaticOut nycV10RideVertex(uint vid [[vertex_id]],const device float4 *mesh [[buffer(0)]],
 constant float4 &u [[buffer(1)]],constant float4 &mode [[buffer(3)]],
 constant uint &motor [[buffer(4)]],constant float4 &state [[buffer(5)]],constant float4 &offset [[buffer(6)]]){
 float4 a=mesh[vid*3],b=mesh[vid*3+1];
 float3 p=a.xyz,n=b.xyz;uint part=uint(b.w);
 if(part==1||part==2){
    float3 pivot=float3(0,motor?.34f:.38f,(part==1?1.0f:-1.0f)*(motor?.76f:.58f));
    p=v10RotateX(p-pivot,state.z)+pivot;n=v10RotateX(n,state.z);
 }else if(part==3){
    float3 pivot=float3(0,.34f,-.145f);
    p=v10RotateX(p-pivot,state.w)+pivot;n=v10RotateX(n,state.w);
 }
 float cl=cos(state.y),sl=sin(state.y);
 p=float3(p.x*cl-p.y*sl,p.x*sl+p.y*cl,p.z);
 n=float3(n.x*cl-n.y*sl,n.x*sl+n.y*cl,n.z);
 float c=cos(state.x),s=sin(state.x);
 p=float3(p.x*c+p.z*s,p.y,-p.x*s+p.z*c)+offset.xyz;
 n=normalize(float3(n.x*c+n.z*s,n.y,-n.x*s+n.z*c));
 float3 camera=v10CameraEye(u.w,mode);
 float3 target=v10CameraTarget(u.w,mode);
 float3 forward=normalize(target-camera),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward),rel=p-camera;
 float z=dot(rel,forward),nearZ=v10NearPlane(mode),farZ=1600;
 StaticOut o;o.position=float4(dot(rel,right)*1.7320508/max(u.z,.1f),dot(rel,up)*1.7320508,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
 o.rgb=uint(a.w);o.color=float3((o.rgb>>16)&255u,(o.rgb>>8)&255u,o.rgb&255u)/255.0;
 // Exact authored paint IDs from capture-actors.mjs/controllers.js.
 // Preserve the original tyre, rim, seat, lamp and fittings RGB identifiers.
 if((motor==0u && o.rgb==0x0078e8u)||(motor!=0u && o.rgb==0x355766u))o.color=v14RidePaint(offset.w);
 o.normal=n;o.localPosition=p;o.viewVector=camera-p;o.legacy=mode.w;o.uv=float2(0);o.uvValid=0;o.worldPosition=a.xyz;o.materialID=200u+min(uint(b.w),3u);return o;
}

inline float3 v10RotateY(float3 p,float a){float c=cos(a),s=sin(a);return float3(p.x*c+p.z*s,p.y,-p.x*s+p.z*c);}
inline float3 v10RotateZ(float3 p,float a){float c=cos(a),s=sin(a);return float3(p.x*c-p.y*s,p.x*s+p.y*c,p.z);}
inline float heliWindow(float2 p,float2 halfSize,float radius){
    float2 q=abs(p)-halfSize+radius;
    return 1-smoothstep(-.012f,.012f,length(max(q,float2(0)))+min(max(q.x,q.y),0.0f)-radius);
}
vertex StaticOut nycV10FlightVertex(uint vid [[vertex_id]],const device float4 *mesh [[buffer(0)]],
 constant float4 &u [[buffer(1)]],constant float4 &mode [[buffer(3)]],constant float4 &state [[buffer(5)]],constant float4 &offset [[buffer(6)]]){
 float4 a=mesh[vid*3],b=mesh[vid*3+1];
 float3 p=a.xyz,n=b.xyz;uint part=uint(a.w),group=uint(b.w);
 // Original surface part IDs, approximate original white/navy/gold livery.
 float3 color=float3(.89,.90,.89);
 if(part==0){
    float curve=1.0f-p.z*.085f;
    color=mix(float3(.10,.16,.25),color,smoothstep(curve-.012f,curve+.012f,p.y));
    color=mix(color,float3(.79,.59,.20),1-smoothstep(.038f,.055f,abs(p.y-curve-.065f)));
    float front=heliWindow(float2(p.z-1.74f,p.y-1.42f),float2(.76f,.42f),.14f)*step(.65f,p.z)*smoothstep(.022f,.036f,abs(p.x));
    float side=heliWindow(float2(p.z-.12f,p.y-1.38f),float2(.88f,.34f),.10f)*step(.45f,abs(n.x));
    color=mix(color,float3(.11,.23,.32),max(front,side));
 }else if(part==3||part==4)color=float3(.23,.25,.28);
 else if(part==5)color=float3(.38,.40,.42);
 if(group==1){float3 pivot=float3(0,2.66f,-.35f);p=v10RotateY(p-pivot,state.w)+pivot;n=v10RotateY(n,state.w);}
 if(group==2){float3 pivot=float3(.18f,2.02f,-5.62f);p=v10RotateX(p-pivot,state.w*4)+pivot;n=v10RotateX(n,state.w*4);}
 p=v10RotateY(v10RotateZ(v10RotateX(p,state.z),state.y),state.x)+offset.xyz;
 n=normalize(v10RotateY(v10RotateZ(v10RotateX(n,state.z),state.y),state.x));
 float3 camera=v10CameraEye(u.w,mode);
 float3 target=v10CameraTarget(u.w,mode);
 float3 forward=normalize(target-camera),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward),rel=p-camera;
 float z=dot(rel,forward),nearZ=v10NearPlane(mode),farZ=1600;
 StaticOut o;o.position=float4(dot(rel,right)*1.7320508/max(u.z,.1f),dot(rel,up)*1.7320508,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
 // This field is unused as a source RGB for the helicopter-specific fragment.
 // Carry only the bounded livery selection; keep the original surface IDs.
 o.rgb=min(uint(clamp(offset.w,0.0f,11.0f)),11u);o.color=color;o.normal=n;o.localPosition=p;o.viewVector=camera-p;o.legacy=mode.w;o.uv=b.xy;o.uvValid=b.z;o.worldPosition=a.xyz;o.materialID=300u+min(part,5u);return o;
}


// Independent authored pavilion materials. Geometry is rendered into the
// same HDR/depth targets, with fixed indoor lighting and no outdoor fog.
fragment float4 nycV13InteriorFragment(StaticOut in [[stage_in]]){
    if(in.rgb==0xfefdf1)return float4(v9Decode(in.color)*2.0f,1);
    float3 n=normalize(in.normal),p=in.worldPosition,v=normalize(in.viewVector);
    float3 base=v9Decode(in.color);
    float2 uv=abs(n.y)>.65f?p.xz:abs(n.x)>abs(n.z)?p.zy:p.xy;
    float rough=.75f,metal=0;
    float detail=1-smoothstep(10.0f,24.0f,length(in.viewVector));
    if(in.rgb==0x747c80u){
        float2 grid=uv/.60f;
        float joint=1-v11Pulse(fract(grid.x),.013f,.987f)*v11Pulse(fract(grid.y),.013f,.987f);
        base*=mix(1.0f,.86f+.24f*v11FilteredNoise(uv,6.0f),detail)*(1-.32f*joint*detail);
        rough=.48f;
    }else if(in.rgb==0x806d56u||in.rgb==0xbd9165u||in.rgb==0xc1a989u||in.rgb==0x805739u||in.rgb==0x6e503bu){
        float grain=v11FilteredNoise(float2(uv.x*2.0f,uv.y*.13f),24.0f);
        base*=mix(1.0f,.82f+.36f*grain,detail);
        rough=.48f;
    }else if(in.rgb==0x9daab1u||in.rgb==0xb6b7adu||in.rgb==0x53646bu||in.rgb==0x9b968bu){
        float brush=v11FilteredNoise(float2(uv.x*.16f,uv.y*6.0f),18.0f);
        base*=mix(1.0f,.92f+.16f*brush,detail);rough=.34f;metal=.65f;
    }else if(in.rgb==0x344f62u||in.rgb==0x315c69u){rough=.29f;metal=.20f;}
    else base*=mix(1.0f,.93f+.14f*v11FilteredNoise(uv,9.0f),detail);
    float3 lightDir=normalize(float3(.35f,.88f,.30f));
    float light=.43f+.57f*abs(dot(n,lightDir));
    float spec=pow(max(0.0f,dot(reflect(-lightDir,n),v)),mix(12.0f,72.0f,1-rough))*(.035f+.18f*metal);
    return float4(base*light+mix(float3(.8f,.86f,.91f),base,metal)*spec,1);
}

// Dedicated actor surfaces: model-rest coordinates survive animation and
// camera rebasing. Filter subpixel detail; retain the original mesh and rig.
fragment float4 nycV13DetailedActorFragment(StaticOut in [[stage_in]],depth2d<float> shadow [[texture(0)]],constant V9Environment &e [[buffer(6)]],constant V9LampSet &lamps [[buffer(7)]]){
 if(in.legacy>.5f)return float4(in.color,1);
 float3 n=normalize(in.normal),v=normalize(in.viewVector),p=in.worldPosition;
 float3 base=v9Decode(in.color);
 float rough=.65f,metal=0;
 float detail=1-smoothstep(12.0f,28.0f,length(in.viewVector));
 uint kind=in.materialID;
 if(kind>=100u&&kind<108u){
    uint part=kind-100u;
    if(part<=3u){
       float weave=v11FilteredNoise(float2(p.x+p.z*.73f,p.y),185.0f);
       base*=mix(1.0f,.90f+.20f*weave,detail);
       rough=part==2u?.48f:.86f;
       if(part==0u){
          float front=smoothstep(.035f,.075f,p.z);
          float opening=max(0.0f,(p.y-1.33f)*.42f);
          float shirt=smoothstep(1.33f,1.35f,p.y)*(1-smoothstep(opening,opening+.008f,abs(p.x)))*front;
          float lapel=(1-smoothstep(.009f,.024f,abs(abs(p.x)-opening)))*smoothstep(1.32f,1.37f,p.y)*front*(1-shirt);
          base=mix(base,base*.74f,lapel*detail);
          base=mix(base,v9EnvRGB(0xcfc8b8),shirt*detail*.85f);
       }
       if(part==1u){
          float crease=(1-smoothstep(.004f,.013f,abs(abs(p.x)-.09f)))*smoothstep(0.0f,.04f,p.z);
          base*=1-.12f*crease*detail;
       }
       if(part==2u)base=mix(base,v9EnvRGB(0x28292b),(1-smoothstep(.025f,.045f,p.y))*detail);
    }else if(part>=6u){rough=.72f;base*=mix(1.0f,.90f+.20f*v11FilteredNoise(float2(p.x+p.z,p.y),100.0f),detail);}
    else {
       rough=.55f;
       if(part==5u){
          float front=smoothstep(.06f,.08f,p.z);
          float eyeX=abs(abs(p.x)-.031f);
          float eye=(1-smoothstep(.006f,.011f,eyeX))*(1-smoothstep(.002f,.0055f,abs(p.y-1.627f)))*front;
          float brow=(1-smoothstep(.01f,.016f,eyeX))*(1-smoothstep(.0012f,.0035f,abs(p.y-1.646f)))*front;
          float mouth=(1-smoothstep(.014f,.022f,abs(p.x)))*(1-smoothstep(.0015f,.0045f,abs(p.y-1.549f)))*front;
          float faceDetail=1-smoothstep(3.0f,12.0f,length(in.viewVector));
          base*=1-(.66f*eye+.40f*brow)*faceDetail;
          base=mix(base,base*v9EnvRGB(0xb06a5c)*1.15f,mouth*.55f*faceDetail);
       }
    }
 }else if(kind>=200u&&kind<204u){
    bool tire=in.rgb==0x202126u||in.rgb==0x252525u;
    bool alloy=in.rgb==0xaab6bdu||in.rgb==0x91a6b1u||in.rgb==0x58666eu;
    bool painted=in.rgb==0x0078e8u||in.rgb==0x355766u;
    rough=tire?.90f:alloy?.23f:painted?.19f:.38f;metal=alloy?.70f:tire?0.0f:painted?.52f:.35f;
    if(tire)base*=mix(1.0f,.82f+.30f*v11FilteredNoise(float2(p.y,p.z),85.0f),detail);
 }else if(kind>=300u&&kind<306u){
    // Port source createLoftedHelicopterMaterial in model-rest coordinates.
    // Fragment masks avoid interpolation across the original coarse mesh.
    uint part=kind-300u;
    float3 mn=normalize(float3(in.uv,in.uvValid));
    float3 white=v9EnvRGB(0xf4f7fb),navy=v9Decode(v14RidePaint(float(in.rgb))),gold=v9EnvRGB(0xffbe28);
    rough=.20f;metal=.35f;
    if(part==0u){
       float front=heliWindow(float2(p.z-1.74f,p.y-1.42f),float2(.76f,.42f),.14f)*step(.65f,p.z)*smoothstep(.022f,.036f,abs(p.x));
       float side=heliWindow(float2(p.z-.12f,p.y-1.38f),float2(.88f,.34f),.10f)*step(.45f,abs(mn.x));
       float chin=heliWindow(float2(abs(p.x)-.28f,p.y-.84f),float2(.19f,.11f),.04f)*smoothstep(1.95f,2.15f,p.z)*(1-smoothstep(2.52f,2.68f,p.z));
       float sky=heliWindow(float2(abs(p.x)-.32f,p.z-1.25f),float2(.20f,.38f),.06f)*step(1.72f,p.y);
       float glass=max(max(front,side),max(chin,sky))*smoothstep(.028f,.044f,abs(p.z-1.06f))*smoothstep(.026f,.042f,abs(p.z-.08f));
       float seal=max(heliWindow(float2(p.z-1.74f,p.y-1.42f),float2(.80f,.46f),.15f)*step(.60f,p.z),heliWindow(float2(p.z-.12f,p.y-1.38f),float2(.92f,.38f),.12f)*step(.40f,abs(mn.x)));
       float curve=1.0f-p.z*.085f,edge=max(fwidth(p.y),.008f);
       base=mix(white,navy,1-smoothstep(curve-edge,curve+edge,p.y));
       base=mix(base,gold,1-smoothstep(.038f,.055f,abs(p.y-curve-.065f)));
       base=mix(base,v9EnvRGB(0xd8222b),1-smoothstep(.012f,.022f,abs(p.y-curve-.145f)));
       float seam=min(abs(p.z-1.06f),min(abs(p.z-.08f),abs(p.z+.82f)));
       float lines=max(1-smoothstep(.004f,.012f,seam),heliWindow(float2(p.z-.24f,p.y-.94f),float2(.065f,.014f),.006f))*step(.55f,abs(mn.x))*smoothstep(.55f,.62f,p.y)*(1-smoothstep(1.65f,1.75f,p.y));
       base*=1-.45f*lines*detail;
       base=mix(base,v9EnvRGB(0x14181e),seal);
       base=mix(base,mix(v9EnvRGB(0x102234),v9EnvRGB(0x1e3c58),saturate(mn.y*.5f+.5f)),glass);
       rough=mix(.20f,.05f,glass);metal=mix(.35f,.12f,glass);
    }else if(part==1u){
       float intake=heliWindow(float2(p.z+.45f,p.y-2.18f),float2(.52f,.13f),.04f)*step(.35f,abs(mn.x));
       float slats=.35f+.4f*mix(.5f,step(.45f,fract(p.y*55.0f)),detail);
       base=mix(mix(white,gold,1-smoothstep(1.97f,2.02f,p.y)),v9EnvRGB(0x181c22)*slats,intake);
    }else if(part==2u){base=mix(navy,gold,smoothstep(2.42f,2.45f,p.y)*(1-smoothstep(2.59f,2.62f,p.y)));}
    else if(part==3u){base=v9EnvRGB(0x22272e);rough=.55f;}
    else if(part==4u){base=v9EnvRGB(0x1e232a);rough=.55f;metal=.12f;}
    else{base=mix(v9EnvRGB(0x484f58),v9EnvRGB(0x101318),step(.65f,-mn.z));metal=.70f;}
 }
 float vis=v9ShadowVisibility(shadow,in.localPosition,n,e);
 float3 light=v9Lighting(n,in.localPosition.y,vis,e)+v9LocalLights(in.localPosition,n,lamps);
 float3 color=base*light*(1-metal*.35f)+v9Specular(n,in.viewVector,base,rough,metal,vis,e);
 color+=v9Sky(reflect(-v,n).y,e)*(1-rough)*(.025f+.20f*metal);
 return float4(v9Fog(color,in.viewVector,e),1);
}

 
// 32-byte world-space authored environment vertex ABI.
vertex StaticOut nycV14EnvironmentInteriorVertex(uint vid [[vertex_id]],const device float *vertices [[buffer(0)]],
    constant float4 &u [[buffer(1)]],constant float4 &placement [[buffer(2)]],constant float4 &mode [[buffer(3)]],constant float &yaw [[buffer(4)]]){
    const device float *a=vertices+vid*8;
    float3 world=v10RotateY(float3(a[0],a[1],a[2])*placement.w,yaw)+placement.xyz;
    float3 p=world-float3(u.x,0,u.y),camera=v10CameraEye(u.w,mode),target=v10CameraTarget(u.w,mode);
    float3 f=normalize(target-camera),r=normalize(cross(f,float3(0,1,0))),up=cross(r,f),rel=p-camera;
    float z=dot(rel,f),nearZ=v10NearPlane(mode),farZ=1600;
    StaticOut o;o.position=float4(dot(rel,r)*1.7320508/max(u.z,.1f),dot(rel,up)*1.7320508,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
    o.normal=v10RotateY(float3(a[3],a[4],a[5]),yaw);o.uv=float2(a[6],a[7]);o.localPosition=p;o.worldPosition=world;o.viewVector=camera-p;o.color=float3(1);o.legacy=0;o.rgb=0;o.uvValid=1;o.materialID=0;return o;
}
fragment float4 nycV14EnvironmentInteriorFragment(StaticOut in [[stage_in]],texture2d<float> color [[texture(0)]],texture2d<float> normalMap [[texture(1)]],texture2d<float> armMap [[texture(2)]],constant float4 &factor [[buffer(0)]],constant float4 &surface [[buffer(1)]],constant float4 &emission [[buffer(2)]]){
    constexpr sampler atlas(coord::normalized,address::repeat,filter::linear,mip_filter::linear);
    float3 n=normalize(in.normal),v=normalize(in.viewVector);
    float3 base=factor.rgb,arm=float3(1,surface.x,surface.y);
    if(surface.z>0.5){base*=color.sample(atlas,in.uv).rgb;arm*=armMap.sample(atlas,in.uv).rgb;}
    float3 dx=dfdx(in.localPosition),dy=dfdy(in.localPosition);float2 ux=dfdx(in.uv),uy=dfdy(in.uv);
    float det=ux.x*uy.y-ux.y*uy.x;
    if(surface.z>0.5 && abs(det)>1e-9f){
        float3 t=(dx*uy.y-dy*ux.y)/det,b=(dy*ux.x-dx*uy.x)/det;
        t-=n*dot(n,t);b-=n*dot(n,b);
        if(length(t)>1e-6f&&length(b)>1e-6f){float3 nm=normalMap.sample(atlas,in.uv).xyz*2-1;n=normalize(normalize(t)*nm.x+normalize(b)*nm.y+n*nm.z);}
    }
    float rough=clamp(arm.g,.08f,1.0f),metal=arm.b;
    float3 light=normalize(float3(.35f,.88f,.30f));
    float diffuse=.43f+.57f*abs(dot(n,light));
    float spec=pow(max(0.0f,dot(reflect(-light,n),v)),mix(12.0f,72.0f,1-rough))*(.035f+.18f*metal);
    return float4(base*mix(.55f,1.0f,arm.r)*diffuse+mix(float3(.8f,.86f,.91f),base,metal)*spec+emission.rgb*emission.w,surface.w>0.5 ? .24f:factor.a);
}
