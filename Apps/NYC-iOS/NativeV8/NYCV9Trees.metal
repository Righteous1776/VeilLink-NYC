#include "NYCV9Environment.h"
#include "NYCV10Camera.h"
#include "NYCV9Lamps.h"
struct TreeOut {
 float4 position [[position]];float3 normal,local,view,tint,rest;float2 uv;
 float4 attr;float species [[flat]];float legacy [[flat]];
};
vertex TreeOut nycV9TreeVertex(uint vid [[vertex_id]],uint iid [[instance_id]],
 const device float4 *mesh [[buffer(0)]],constant float4 &u [[buffer(1)]],
 const device float4 *instances [[buffer(2)]],constant float4 &mode [[buffer(3)]],constant float &time [[buffer(4)]]){
 float4 g=mesh[vid*3],n=mesh[vid*3+1],uv=mesh[vid*3+2];
 const device float4 *i=instances+iid*5;
 float3x3 mat=float3x3(i[0].xyz,i[1].xyz,i[2].xyz);
 float3 world=mat*g.xyz+i[3].xyz;
 float3 normal=normalize(mat[0]*n.x/max(dot(mat[0],mat[0]),1e-6f)+mat[1]*n.y/max(dot(mat[1],mat[1]),1e-6f)+mat[2]*n.z/max(dot(mat[2],mat[2]),1e-6f));
 float phase=fract(i[4].w)*6.2832;
 float2 wind=float2(.86,.51);
 float gust=sin(time*.5-dot(world.xz,wind)*.045)*.5+.5,strength=gust*gust*.7+.3;
 float h=g.y/11,lean=(sin(time*.85+phase)*.45+.55)*strength*.2,rock=sin(time*.67+phase*1.7)*.06*strength;
 world+=float3(wind.x*lean-wind.y*rock,0,wind.y*lean+wind.x*rock)*h*h;
 world.y+=sin(time*2.1+g.x*.9+g.z*.7+phase)*.05*uv.z*strength;
 world+=normal*sin(time*8+uv.w*37+g.y*2)*.03*g.w*uv.z*(strength+.25);
 float3 p=world-float3(u.x,0,u.y);
 float3 camera=v10CameraEye(u.w,mode);
 float3 target=v10CameraTarget(u.w,mode);
 float3 forward=normalize(target-camera),right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward),rel=p-camera;
 float z=dot(rel,forward),f=1.7320508,nearZ=v10NearPlane(mode),farZ=1600;
 TreeOut o;o.position=float4(dot(rel,right)*f/max(u.z,.1f),dot(rel,up)*f,z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
 o.normal=normal;o.local=p;o.view=-rel;o.tint=i[4].xyz;o.species=floor(i[4].w);
 o.rest=g.xyz;o.uv=uv.xy;o.attr=float4(g.w,n.w,uv.z,uv.w);o.legacy=mode.w;return o;
}
fragment float4 nycV9TreeFragment(TreeOut in [[stage_in]],bool front [[front_facing]],
 depth2d<float> shadow [[texture(0)]],texture2d<float> atlas [[texture(1)]],constant V9Environment &e [[buffer(6)]],constant V9LampSet &lamps [[buffer(7)]]){
 constexpr sampler leafSampler(filter::linear,mip_filter::linear,address::clamp_to_edge,max_anisotropy(4));
 float4 leaf=atlas.sample(leafSampler,in.uv);
 bool foliage=in.attr.x>.5;
 if(foliage?leaf.a<.5:!front)discard_fragment();
 float detail=1-smoothstep(12.0f,50.0f,length(in.view));
 float3 base;
 float rough=.80f;
 float3 n=normalize(in.normal);
 if(foliage){
  base=in.tint*leaf.r*1.4;
  base=mix(base,base*float3(1.25,1.08,.5),smoothstep(.62,1.0,leaf.g)*.55);
  base=mix(base,base*float3(.8,.92,1.05),(1-smoothstep(0.0,.38,leaf.g))*.45);
  base=mix(base,v9EnvRGB(0x4a3b2c),leaf.b)*(in.attr.y*.45+.55);
  // Existing offline atlas stores leaf shading; retain mip-filtered coverage.
  float leafVariation=.5f+.5f*sin(in.rest.x*2.4f+in.rest.z*3.1f+in.attr.w*17.0f);
  base*=mix(1.0f,.88f+.24f*leafVariation,detail);
  n=front?n:-n;
  rough=.58f;
 }else{
  // Species-specific bark: mottled London plane, furrowed locust, coarse elm.
  float2 p=in.uv;
  float phase=p.x*31.0f+sin(p.y*8.0f)*1.8f;
  float ridge=sin(phase)*.5f+.5f;
  float finePhase=p.x*127.0f+sin(p.y*23.0f)*2.5f;
  float fine=(.5f+.5f*sin(finePhase))-.5f;
  float filtered=(1-smoothstep(.35f,1.6f,fwidth(finePhase)))*detail;
  base=mix(v9EnvRGB(0x2e261f),v9EnvRGB(0x5c5043),ridge);
  if(in.species<.5f){
      float patch=smoothstep(.20f,.72f,sin(p.x*21.0f+sin(p.y*13.0f))*cos(p.y*19.0f));
      base=mix(v9EnvRGB(0x645e4b),v9EnvRGB(0x948c73),ridge);
      base=mix(base,v9EnvRGB(0xb3aa8b),patch*.45f*detail);
  }else if(in.species<1.5f){
      base*=.72f+.28f*ridge;
  }else{
      base=mix(base,v9EnvRGB(0x777064),smoothstep(.6f,.93f,ridge)*.34f);
  }
  base*= (in.attr.y*.4f+.6f)*(1+.26f*fine*filtered);
  rough=.9f;
 }
 float vis=in.legacy>.5?1:v9ShadowVisibility(shadow,in.local,n,e);
 float3 color=base*(v9Lighting(n,in.local.y,vis,e)+v9LocalLights(in.local,n,lamps));
 if(foliage){
     // Thin-sheet transmission and modest waxy reflection.
     float back=max(dot(-n,v9Sun(e)),0.0f);
     color+=in.tint*float3(1,1.2,.45)*leaf.r*.35f*back*vis*(e.sun.w/5.8f);
     color+=v9Specular(n,in.view,base,rough,0,vis,e)*.35f;
 }else color+=v9Specular(n,in.view,base,rough,0,vis,e)*.12f;
 color=v9Fog(color,in.view,e);
 return float4(in.legacy>.5?saturate(v9Encode(color)):color,1);
}
