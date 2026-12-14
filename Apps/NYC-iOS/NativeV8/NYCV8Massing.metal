#include "NYCV9Environment.h"
#include "NYCV10Camera.h"
#include "NYCV9Lamps.h"
#include "NYCV9Road.h"
using namespace metal;
// V9 facade subset, source: Engine/Scene/js/buildings.js and tsl-materials.js.
// Color swatches and facade dimensions are copied from the six original styles.
// Analytic environment/interior lighting is a bounded approximation, not PBR parity.
struct V9Style {
    uint stone,trim,glass;
    float bay,floorH,lit,warmth,reflectivity,seed;
};
constant V9Style v9Styles[6]={
    {0xd8cdb8,0x9e937f,0x1a2836,2.6,3.7,.54,.80,.52,12.4},
    {0xa45a45,0xcab9a0,0x16222e,2.4,3.5,.56,.86,.52,27.8},
    {0x765443,0x503a2e,0x151e26,2.2,3.4,.60,.90,.52,41.2},
    {0x3b4c5b,0x3b4c5b,0x1a3a52,2.7,3.9,.60,.52,.92,63.5},
    {0x3c3631,0x3c3631,0x242220,2.5,3.8,.64,.72,.88,81.9},
    {0xb0bcc8,0xb0bcc8,0x264664,2.9,4.1,.58,.48,.95,94.3}
};
inline float3 v9RGB(uint c){return v9EnvRGB(c);}
inline float v9Hash(float2 p){
    float3 q=fract(float3(p.x,p.y,p.x)*.1031);
    q+=dot(q,q.yzx+33.33);
    return fract((q.x+q.y)*q.z);
}
// Exact periodic box filter: handles a footprint crossing any number of bays.
inline float v9Integral(float x,float a,float b){
    return floor(x)*(b-a)+clamp(fract(x)-a,0.0f,b-a);
}
inline float v9Pulse(float x,float a,float b,float fw){
    float w=max(fw,.0001f);
    return saturate((v9Integral(x+w*.5,a,b)-v9Integral(x-w*.5,a,b))/w);
}
inline float v9Line(float x,float center,float halfW,float fw){
    return v9Pulse(x,center-halfW,center+halfW,fw);
}
// Native facade preview. Exact original box dimensions and wall classifications;
// this is an initial material approximation, not the full TSL shader port.
struct MassOut {
    float4 position [[position]];
    float3 color;
    float2 wallUV;
    float wallHeight;
    float wallWidth;
    float worldY;
    float grade [[flat]];
    float3 viewVector;
    float3 normal;
    float3 shadowPosition;
    float2 worldXZ;
    float2 buildingXZ [[flat]];
    float tone [[flat]];
    float wallSeed [[flat]];
    float legacy [[flat]];
    uint material [[flat]];
    uint wallKind [[flat]];
    float seed [[flat]];
    uint face [[flat]];
};
inline MassOut v8MassVertexImpl(uint vid,uint iid,const device float4 *records,float4 u,float4 mode) {
    const float3 corners[8]={float3(-1,-1,-1),float3(1,-1,-1),float3(1,-1,1),float3(-1,-1,1),
        float3(-1,1,-1),float3(1,1,-1),float3(1,1,1),float3(-1,1,1)};
    const uint indices[36]={0,2,1,0,3,2,4,5,6,4,6,7,0,1,5,0,5,4,1,2,6,1,6,5,2,3,7,2,7,6,3,0,4,3,4,7};
    const float3 normals[6]={float3(0,-1,0),float3(0,1,0),float3(0,0,-1),float3(1,0,0),float3(0,0,1),float3(-1,0,0)};
    const float3 palette[8]={float3(.73,.65,.52),float3(.55,.29,.22),float3(.38,.24,.18),float3(.19,.35,.47),
        float3(.25,.27,.29),float3(.58,.61,.64),float3(.18,.19,.21),float3(.95,.58,.14)};
    float4 center=records[iid*3],dims=records[iid*3+1],info=records[iid*3+2];
    uint face=vid/6;
    float3 local=corners[indices[vid]]*dims.xyz*.5;
    float cs=cos(dims.w),sn=sin(dims.w);
    float3 p=float3(local.x*cs+local.z*sn,local.y,-local.x*sn+local.z*cs)+center.xyz-float3(u.x,0,u.y);
    float3 n=normals[face]; n=float3(n.x*cs+n.z*sn,n.y,-n.x*sn+n.z*cs);
    float3 camera=v10CameraEye(u.w,mode);
    float3 target=v10CameraTarget(u.w,mode);
    float3 forward=normalize(target-camera);
    float3 right=normalize(cross(forward,float3(0,1,0))),up=cross(right,forward);
    float3 rel=p-camera;
    float z=dot(rel,forward),f=1.7320508,nearZ=v10NearPlane(mode),farZ=1600;
    MassOut out;
    out.position=float4(dot(rel,right)*f/max(u.z,.1f),dot(rel,up)*f,
        z*farZ/(farZ-nearZ)-farZ*nearZ/(farZ-nearZ),z);
    uint mat=min(uint(center.w),7u);
    float diffuse=.38+.62*max(0.0f,dot(n,normalize(float3(-.4,.8,.55))));
    out.color=palette[mat]*diffuse*(.85+.3*info.y);
    uint wallIndex=face==2?2u:face==3?1u:face==4?3u:0u;
    out.wallKind=(uint(info.z)>>(wallIndex*3u))&7u;
    out.wallUV=float2((face==2||face==4)?local.x+dims.x*.5:local.z+dims.z*.5,local.y+dims.y*.5);
    out.wallHeight=dims.y; out.wallWidth=(face==2||face==4)?dims.x:dims.z;
    // Negative upload tags are disjoint from all original unsigned IDs.
    out.grade=info.x<0 ? -2048.0f-info.x : 0.0f;
    out.worldY=center.y+local.y;out.viewVector=camera-p;out.normal=n;out.shadowPosition=p;out.worldXZ=p.xz+u.xy;out.buildingXZ=center.xz;out.tone=info.y;
    out.wallSeed=floor(info.w+(face==2?-37.0f:face==3?17.0f:face==4?37.0f:-17.0f));
    out.legacy=mode.w;out.material=mat; out.seed=info.w; out.face=face;
    return out;
}
vertex MassOut nycV8MassVertex(uint vid [[vertex_id]], uint iid [[instance_id]],
    const device float4 *records [[buffer(0)]], constant float4 &u [[buffer(1)]], constant float4 &mode [[buffer(3)]]) {
    return v8MassVertexImpl(vid,iid,records,u,mode);
}
// Diagnostic matrix entry shares the production original-instance geometry.
// The separate lab fragment below uses the existing legacy facade preview;
// the production material, shadow and environment fragment is unchanged.
struct V15ExpandedFacadeUniform {float4x4 viewProjection;float4 origin;};
vertex MassOut nycV15ExpandedFacadeVertex(uint vid [[vertex_id]],uint iid [[instance_id]],
    const device float4 *records [[buffer(0)]],constant V15ExpandedFacadeUniform &u [[buffer(1)]]){
    MassOut out=v8MassVertexImpl(vid,iid,records,float4(0,0,1,0),float4(0,0,0,1));
    out.position=u.viewProjection*float4(out.shadowPosition+u.origin.xyz,1);
    return out;
}
inline float4 v8LegacyFacade(MassOut in) {
    if(in.face<2||in.material>=6||in.wallKind>=3)return float4(in.color,1);
    const float widths[6]={2.6,2.4,2.2,2.7,2.5,2.9};
    const float floors[6]={3.7,3.5,3.4,3.9,3.8,4.1};
    float2 grid=in.wallUV/float2(widths[in.material],floors[in.material]);
    float2 q=fract(grid);
    float2 fw=max(fwidth(grid),float2(.001));
    float2 edge=abs(q-.5);
    float2 limits=in.material>=3?float2(.43,.40):float2(.31,.34);
    float2 mask=1.0-smoothstep(limits-fw,limits+fw,edge);
    float window=mask.x*mask.y;
    // Analytic low-detail average avoids shimmer in distant facade windows.
    float fade=1.0-smoothstep(.15,.7,max(fw.x,fw.y));
    window=mix(4.0*limits.x*limits.y,window,fade);
    float hash=fract(sin(dot(floor(grid),float2(12.9898,78.233))+in.seed)*43758.5453);
    float3 glass=mix(float3(.08,.14,.19),float3(.28,.38,.45),hash*.65);
    if(in.wallKind==2)glass*=.8;
    if(in.wallKind==0 && in.wallUV.y<3.2)glass=mix(glass,float3(.35,.27,.16),.40);
    return float4(mix(in.color,glass,window*.82),1);
}

fragment float4 nycV15ExpandedFacadeFragment(MassOut in [[stage_in]]){
    return v8LegacyFacade(in);
}
fragment float4 nycV8MassFragment(MassOut in [[stage_in]],depth2d<float> shadow [[texture(0)]],constant V9Environment &e [[buffer(6)]],constant V9LampSet &lamps [[buffer(7)]],constant float4 &urban [[buffer(9)]],texture2d<float> landUse [[texture(1)]],constant float4 &atmosphere [[buffer(10)]],constant float*surfaceWater [[buffer(11)]],constant float4*roadLights [[buffer(13)]],constant float4 &surfaceState [[buffer(14)]],texture2d<float> roadColor [[texture(7)]],texture2d<float> roadNormal [[texture(8)]],texture2d<float> roadARM [[texture(9)]],texture2d<float> asphaltColor [[texture(16)]],texture2d<float> asphaltNormal [[texture(17)]],texture2d<float> asphaltARM [[texture(18)]]) {
    if(in.legacy>.5)return v8LegacyFacade(in);
    if(in.material>=6){
        float3 albedo=v9EnvRGB(in.material==6?0x33383e:0xe6ae39);
        float vis=v9ShadowVisibility(shadow,in.shadowPosition,in.normal,e)*v13CloudVisibility(float3(in.worldXZ.x,in.worldY,in.worldXZ.y),e,urban,atmosphere);
        float3 color=albedo*v9Lighting(in.normal,in.worldY,vis,e);
        float reflectionWeight=0;
        if(in.material==6&&in.face==1){
            // Original golden-hour road wetness, not an arbitrary global gloss.
            float wetness=v14RoadWetness(in.worldXZ,surfaceWater,e,atmosphere.z>.5f);
            V14SurfaceSample surface=v14RoadSurface(in.worldXZ,in.viewVector,surfaceState.x,roadColor,roadNormal,roadARM,asphaltColor,asphaltNormal,asphaltARM);
            color=roadRadiance(in.worldXZ,in.normal,in.viewVector,vis,wetness,reflectionWeight,e,urban.x,urban.w,surface);
            color+=v9EnvRGB(0x53565a)*v14RoadHeadlights(in.shadowPosition,in.normal,roadLights,e);
        }
        // Alpha stores inverse reflection weight (1 = non-reflective).
        color+=albedo*v9LocalLights(in.shadowPosition,in.normal,lamps);
        return float4(v9Fog(color,in.viewVector,e),1-reflectionWeight);
    }
    V9Style s=v9Styles[in.material];
    bool masonry=in.material<3, rear=in.wallKind==2||in.wallKind==3;
    bool blank=in.wallKind>=3,front=in.wallKind<=1;
    float3 base=v9RGB(s.stone),trim=v9RGB(s.trim),glass=v9RGB(s.glass);
    float3 normal=normalize(in.normal),view=normalize(in.viewVector);
    // Provisional golden-hour illumination in display space. Full scene
    // linear HDR, shadows, AO and common lighting are a separate migration.
    float visibility=v9ShadowVisibility(shadow,in.shadowPosition,normal,e)*v13CloudVisibility(float3(in.worldXZ.x,in.worldY,in.worldXZ.y),e,urban,atmosphere);
    float3 light=v9Lighting(normal,in.worldY,visibility,e)+v9LocalLights(in.shadowPosition,normal,lamps);
    if(in.face<2){
        float grain=v9Hash(floor(in.wallUV*2));
        return float4(v9Fog(mix(trim*.42,trim*.62,grain)*light,in.viewVector,e),1);
    }
    float width=max(in.wallWidth,.001f),pier=masonry?min(1.2f,width*.2f):0.0f;
    float inner=max(width-2*pier,.001f);
    float bays=max(floor(inner/s.bay+.5),1.0f),bayWidth=inner/bays;
    float bay=(in.wallUV.x-pier)/bayWidth;
    float facadeY=in.worldY-in.grade;
    float2 grid=float2(bay+in.wallSeed,facadeY/s.floorH);
    float2 fw=max(fwidth(grid),float2(.0001));
    float2 q=fract(grid),id=floor(grid);
    float floorBase=id.y*s.floorH;
    float bottom=facadeY-in.wallUV.y,top=bottom+in.wallHeight;
    bool partial=floorBase<bottom-.05||floorBase+s.floorH>top+.05;
    bool shop=in.wallKind==0&&id.y==0;
    bool door=in.wallKind==1&&id.y==0&&floor(bay)==min(floor(saturate(in.tone)*bays),bays-1);
    bool solid=blank||partial||(in.wallUV.x<pier||in.wallUV.x>width-pier);
    float coping=1-smoothstep(.29,.35,top-facadeY);
    float detail=1-smoothstep(.35,.9,max(fw.x,fw.y));
    float u=grid.x*bayWidth;
    float h=facadeY;
    float cornice=front?max(v9Pulse(grid.y/6,.86,1,fw.y/6),shop?v9Pulse(grid.y,.86,1,fw.y):0):0;
    float3 wall=base;
    if(rear) {
        wall=in.tone<.58?mix(v9RGB(0x6c3d30),v9RGB(0x8a503e),fract(in.tone*7.31)):
                           mix(v9RGB(0x9a8669),v9RGB(0xb09a7a),fract(in.tone*5.17));
        if(blank&&fract(in.tone*3.7)>.74)wall=v9RGB(0x8f8b84);
    }
    if(masonry||rear||blank){
        float row=h/.24,col=u/.56+fmod(floor(row),2.0f)*.5;
        float2 brickFW=max(fwidth(float2(col,row)),float2(.0001));
        float brickDetail=1-smoothstep(.5,1.0,max(brickFW.x,brickFW.y));
        float mortar=max(1-v9Pulse(col,.016/.56,1-.016/.56,brickFW.x),
                         1-v9Pulse(row,.016/.24,1-.016/.24,brickFW.y));
        wall*=1+(v9Hash(float2(floor(col),floor(row))+s.seed)-.5)*.14*brickDetail;
        wall=mix(wall,wall*.62,mortar*(1-coping));
        float soot=(.5+.5*sin(u*1.4+sin(h*.05)))*.18*(1-smoothstep(0.0f,180.0f,h));
        wall=mix(wall,v9RGB(0x4a4236),soot);
        wall=mix(wall,trim,max(cornice*.62+(shop?.28:0),coping*.8));
    }else{
        wall=mix(trim,trim*.52,v9Pulse(grid.y,0,.20,fw.y));
    }
    float3 wallAlbedo=wall;
    // Source default masonry roughness .76 / metalness .06. The curtain
    // wall frames use a provisional .45 / .55.
    wall*=light*(.9+.2*saturate(in.tone));
    wall+=v9Specular(normal,view,wallAlbedo,masonry?.76:.45,masonry?.06:.55,visibility,e);
    float rnd=v9Hash(id+float2(s.seed,19.4));
    float3 warm=mix(v9RGB(0xcfe2ff),v9RGB(0xffcf86),step(1-s.warmth,v9Hash(id+float2(s.seed,83.1))));
    float occupancy=1,shopSchedule=1;
    if(atmosphere.z>.5f){
        float hour=atmosphere.x;
        float day=smoothstep(6.5f,9.0f,hour)*(1-smoothstep(17.0f,21.0f,hour));
        float evening=smoothstep(16.0f,19.0f,hour)*(1-smoothstep(22.0f,24.0f,hour));
        float home=max(evening,.22f+.22f*(1-day));
        float office=.12f+.88f*day;
        float4 lu=float4(0);
        if(urban.y>.5f){
            constexpr sampler mapSampler(filter::linear,address::clamp_to_edge);
            float2 uv=(in.buildingXZ-float2(-14000,-24000))/float2(32000,52000);
            if(all(uv>=0)&&all(uv<1))lu=landUse.sample(mapSampler,uv);
        }
        float residential=max(masonry?.75f:.20f,lu.z);
        occupancy=mix(office,home,residential);
        occupancy=mix(occupancy,.08f+.75f*day,lu.y);
        occupancy*=1-.45f*max(lu.x,lu.w);
        shopSchedule=.10f+.90f*smoothstep(7.0f,10.0f,hour)*(1-smoothstep(20.0f,23.0f,hour));
    }
    float roomSeed=v9Hash(float2(floor(id.x/3),id.y)+in.seed);
    float threshold=1-s.lit*clamp(e.state.x,.12f,1.0f)*occupancy;
    float lit=atmosphere.z>.5f?smoothstep(threshold-.025f,threshold+.025f,roomSeed):step(threshold,rnd);
    float2 paneUV=clamp((q-float2(.25,.21))/float2(.5,.58),0.0f,1.0f);
    // Cheap parallax interior substitute: stable room grouping and curtain
    // silhouettes, not original 3D room ray intersection.
    float room=v9Hash(float2(floor(id.x/3),id.y)+s.seed);
    float curtain=step(paneUV.x,.10+.16*room)+step(.90-.16*room,paneUV.x);
    float3 interior=mix(v9Decode(float3(.055,.065,.075)),warm*(.24+.34*room)*e.state.x,lit);
    interior=mix(interior,interior*.48,saturate(curtain)*detail);
    float grime=.52+.25*(1-smoothstep(0.0f,.32,paneUV.y));
    float3 glazed=mix(interior,glass,grime);
    if(shop){
        float shelves=1-.34*step(.76,fract(q.y*3));
        float shopLit=atmosphere.z>.5f?smoothstep(1-shopSchedule-.025f,1-shopSchedule+.025f,rnd):step(.24,rnd);
        glazed=mix(glass,warm*(.24+.48*q.y)*shelves*mix(.28f,.88f,shopLit)*e.state.x*shopSchedule,.62);
    }
    float3 reflectDir=reflect(-view,normal);
    float elev=saturate(reflectDir.y*.65+.38);
    float fresnel=pow(saturate(1-abs(dot(view,normal))),2.1);
    float3 sky=v9Sky(elev,e);
    float az=u*.045+(reflectDir.x+reflectDir.z)*3.8;
    float tower=.16+.46*v9Hash(float2(floor(az*2.4),s.seed));
    float reflected=1-smoothstep(tower-.025,tower+.025,elev);
    float2 reflectedGrid=float2(az*15,elev*30);
    float2 rf=max(fwidth(reflectedGrid),float2(.0001));
    float reflectedWindows=v9Pulse(reflectedGrid.x,.32,1,rf.x)*v9Pulse(reflectedGrid.y,.32,1,rf.y);
    float3 city=mix(v9RGB(0x17232e),v9RGB(0x9b7956),reflectedWindows*.42);
    float3 environment=mix(sky,city,reflected*.62);
    float3 pane=mix(glazed,environment,saturate(fresnel*s.reflectivity+(masonry?.08:.18)));
    // Source curtain glass roughness .12 / metalness .72. Masonry windows
    // use a dielectric approximation rather than treating the wall as metal.
    pane+=v9Specular(normal,view,glass,masonry?.18:.12,masonry?0.0:.72,visibility,e);
    float opening=0,frame=0;
    if(!solid&&!door){
        if(masonry){
            float hx=shop?.11:.25,hy=shop?.10:.21;
            opening=v9Pulse(grid.x,hx,1-hx,fw.x)*v9Pulse(grid.y,hy,1-hy,fw.y)*(1-cornice)*(1-coping);
            frame=shop?max(v9Line(grid.y,.70,.015,fw.y),v9Line(grid.x*2,.5,.018,fw.x*2)):
                       max(v9Line(grid.y,.52,.012,fw.y),v9Line(grid.x,.50,.009,fw.x)*.55);
            float shade=1-.35*max(smoothstep(1-hy-.14,1-hy,q.y),1-smoothstep(hx,hx+.08,q.x));
            pane*=mix(1.0f,shade,detail);
            float sill=v9Pulse(grid.x,max(0.0f,hx-.045),min(1.0f,1-hx+.045),fw.x)*
                       v9Pulse(grid.y,max(0.0f,hy-.032),hy,fw.y)*(1-cornice);
            wall=mix(wall,trim*light,sill*.8);
        }else{
            opening=v9Pulse(grid.x,.0375,.9625,fw.x)*v9Pulse(grid.y,.215,.9625,fw.y)*(1-coping);
            if(id.y>=4&&fmod(id.y+s.seed,16)<1)opening=0;
        }
    }
    // Analytic cavity shading at window reveals and sash edges.
    // This is material-local occlusion, not SSAO or a geometry buffer.
    float cavity=1-.18*opening*(1-frame)*detail;
    float3 result=mix(wall,mix(pane*cavity,trim*light*.46,frame),opening);
    // Match V15RetailMassingRecord.bayOffset. Corner piers are outside
    // the numbered bays. Use unseeded coordinates for fine metalwork.
    if(shop&&!partial&&bay>=0&&bay<bays&&max(fw.x,fw.y)<.16){
        float x=fract(bay),y=q.y;
        bool marketDoor=inner>=2&&bayWidth>=1.4&&
            floor(bay)==min(floor(saturate(in.tone)*bays),bays-1);
        float accentSeed=fract(in.tone*13.7+s.seed);
        float3 enamel=mix(v9RGB(0x125654),v9RGB(0x892f25),step(.5,accentSeed))*light;
        float3 brass=v9RGB(0xf5c572)*light;
        float3 iron=v9RGB(0x19232c)*light;
        float3 display=pane;
        if(marketDoor){
            // Recess, paired glazed leaves, kick plates and brass pulls.
            float dx=abs(x-.5);
            float reveal=v9Pulse(x,.14,.86,fw.x);
            float leaf=v9Pulse(x,.19,.81,fw.x);
            float glazing=v9Pulse(x,.22,.78,fw.x)*v9Pulse(y,.09,.68,fw.y);
            float stile=1-smoothstep(.012,.012+fw.x,dx);
            float pull=(1-smoothstep(.009,.009+fw.x,abs(dx-.055)))*v9Pulse(y,.23,.43,fw.y);
            display=mix(wall,iron*.45,reveal);
            display=mix(display,enamel,leaf);
            display=mix(display,pane*.63,glazing*(1-stile));
            display=mix(display,brass,max(pull,leaf*v9Pulse(y,.012,.055,fw.y)*.58));
        }else{
            // Merchandise silhouettes behind the reflective glass.
            float shelfStyle=v9Hash(float2(floor(bay),in.tone*93.0));
            float columns=shelfStyle<.33 ? 7.0 : (shelfStyle<.66 ? 10.0 : 14.0);
            float rows=shelfStyle<.33 ? 4.1 : 6.15;
            float2 shelf=float2(x*columns,(y-.13)*rows);
            float r=v9Hash(floor(shelf)+id*17.31);
            float stock=v9Pulse(shelf.x,.08,.92,fw.x*columns)*v9Pulse(shelf.y,.05,.28+.55*r,fw.y*rows);
            float3 pack=mix(v9RGB(0xb43e28),v9RGB(0xffce69),r);
            pack=mix(pack,v9RGB(0x428485),step(.68,r))*light;
            pack=mix(pack,v9RGB(0xffedcf)*light,v9Line(shelf.y,.22,.045,fw.y*rows)*.65);
            float band=v9Pulse(y,.13,.62,fw.y)*v9Pulse(x,.09,.91,fw.x);
            display=mix(result,mix(pane,pack,stock*.63),band*(1-fresnel));
            display=mix(display,iron,v9Line(shelf.y,.05,.046,fw.y*rows)*band);
            display=mix(display,iron,v9Line(x,.5,.012,fw.x)*band);
            // Two pendant shades below the valance, with pools of warm light.
            float dx=abs(x-.5)-.19;
            float dy=y-.606;
            float shade=(1-smoothstep(.047,.047+fw.x,abs(dx)+dy*.65))*v9Pulse(y,.60,.65,fw.y);
            float cord=(1-smoothstep(.004,.004+fw.x,abs(dx)))*v9Pulse(y,.65,.71,fw.y);
            float bulb=(1-smoothstep(.04,.04+fw.x,abs(dx)))*v9Line(y,.596,.007,fw.y);
            float glow=saturate(1-abs(dx)*4.5-abs(dy)*3.5);
            float3 lamp=v9RGB(0xffca79)*shopSchedule*(.32+.78*e.state.x);
            display+=lamp*glow*glow*.46*(1-fresnel);
            display=mix(display,brass*.65,max(shade,cord));
            display+=lamp*bulb*1.6;
        }
        // Continuous striped valance, shaded underside and pinstripe.
        display*=1-.46*smoothstep(.56,.72,y);
        float stripe=v9Pulse(x*8,.25,.75,fw.x*8);
        float3 fabric=mix(enamel,v9RGB(0xffebbc)*light,stripe*.85);
        display=mix(display,fabric,v9Pulse(y,.71,.79,fw.y));
        display=mix(display,enamel,v9Pulse(y,.79,.95,fw.y));
        display=mix(display,brass,v9Line(y,.925,.006,fw.y));
        if(marketDoor){
            float plaque=v9Pulse(x,.32,.68,fw.x)*v9Pulse(y,.815,.902,fw.y);
            display=mix(display,brass,plaque);
            float diamond=abs(x-.5)+abs(y-.858)*1.4;
            display=mix(display,enamel,1-smoothstep(.037,.037+fw.y,diamond));
        }
        float nearDetail=1-smoothstep(.035,.16,max(fw.x,fw.y));
        result=mix(result,display,nearDetail*(1-smoothstep(.95,.96,y)));
    }
    // Residential doorway: one tone-selected bay, surround and glazed transom.
    if(door&&!partial){
        float surround=v9Pulse(grid.x,.21,.79,fw.x)*v9Pulse(grid.y,0,.86,fw.y);
        float entry=v9Pulse(grid.x,.27,.73,fw.x)*v9Pulse(grid.y,.065,.8,fw.y);
        float transom=v9Pulse(grid.y,.67,.78,fw.y);
        float3 paint=mix(v9RGB(0x203528),v9RGB(0x4c2018),step(.5,fract(in.tone*11.3)));
        result=mix(result,trim*light*.85,surround);
        float2 panelUV=float2(bay*2,grid.y*4);
        float panel=v9Pulse(panelUV.x,.62,.94,fw.x*2)+v9Pulse(panelUV.x,.06,.38,fw.x*2);
        panel*=v9Pulse(panelUV.y,.33,.88,fw.y*4)*(1-smoothstep(.47,.50,q.y));
        float lite=v9Pulse(bay,.305,.695,fw.x)*v9Pulse(grid.y,.50,.63,fw.y);
        float grille=max(v9Line(bay,.5,.01,fw.x),v9Line(grid.y,.565,.008,fw.y));
        float handle=v9Line(bay,.68,.012,fw.x)*v9Pulse(grid.y,.26,.36,fw.y);
        float3 wood=paint*light*(1-.48*panel);
        float3 finish=mix(wood,pane,max(transom,lite)*(1-grille));
        finish=mix(finish,v9RGB(0xeab669)*light,handle);
        result=mix(result,finish,entry);
    }
    return float4(v9Fog(result,in.viewVector,e),1);
}
