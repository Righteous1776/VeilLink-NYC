#include <metal_stdlib>
using namespace metal;

// Same original packed vertex and instance ABI as NYCV9Trees. The pilot
// projection differs from the production camera, so only the vertex
// projection and diagnostic light are adapted.
struct V15TreeUniform { float4x4 matrix; float4 origin; };
struct V15TreeOut {
    float4 position [[position]];
    float3 normal,tint,rest;
    float2 uv;
    float4 attr;
    float species [[flat]];
};
vertex V15TreeOut nycV15TreeVertex(uint vid [[vertex_id]],uint iid [[instance_id]],
    const device float4 *mesh [[buffer(0)]],constant V15TreeUniform &u [[buffer(1)]],
    const device float4 *instances [[buffer(2)]],constant float &time [[buffer(4)]]){
    float4 g=mesh[vid*3],n=mesh[vid*3+1],uv=mesh[vid*3+2];
    const device float4 *i=instances+iid*5;
    float3x3 mat=float3x3(i[0].xyz,i[1].xyz,i[2].xyz);
    float3 world=mat*g.xyz+i[3].xyz;
    float3 normal=normalize(mat[0]*n.x/max(dot(mat[0],mat[0]),1e-6f)
                          +mat[1]*n.y/max(dot(mat[1],mat[1]),1e-6f)
                          +mat[2]*n.z/max(dot(mat[2],mat[2]),1e-6f));
    float phase=fract(i[4].w)*6.2832f;
    float2 wind=float2(.86,.51);
    float gust=sin(time*.5f-dot(world.xz,wind)*.045f)*.5f+.5f,strength=gust*gust*.7f+.3f;
    float h=g.y/11.0f,lean=(sin(time*.85f+phase)*.45f+.55f)*strength*.2f;
    float rock=sin(time*.67f+phase*1.7f)*.06f*strength;
    world+=float3(wind.x*lean-wind.y*rock,0,wind.y*lean+wind.x*rock)*h*h;
    world.y+=sin(time*2.1f+g.x*.9f+g.z*.7f+phase)*.05f*uv.z*strength;
    world+=normal*sin(time*8.0f+uv.w*37.0f+g.y*2.0f)*.03f*g.w*uv.z*(strength+.25f);
    V15TreeOut o;
    o.position=u.matrix*float4(world+u.origin.xyz,1);
    o.normal=normal;o.tint=i[4].xyz;o.rest=g.xyz;o.uv=uv.xy;
    o.attr=float4(g.w,n.w,uv.z,uv.w);o.species=floor(i[4].w);
    return o;
}
static float3 treeRGB(uint rgb){
    return float3(float((rgb>>16)&255),float((rgb>>8)&255),float(rgb&255))/255.0f;
}
fragment float4 nycV15TreeFragment(V15TreeOut in [[stage_in]],bool front [[front_facing]],
    texture2d<float> atlas [[texture(1)]]){
    constexpr sampler leafSampler(filter::linear,mip_filter::linear,address::clamp_to_edge,max_anisotropy(4));
    float4 leaf=atlas.sample(leafSampler,in.uv);
    bool foliage=in.attr.x>.5f;
    if(foliage?leaf.a<.5f:!front)discard_fragment();
    float3 n=normalize(in.normal),base;
    if(foliage){
        base=in.tint*leaf.r*1.4f;
        base=mix(base,base*float3(1.25,1.08,.5),smoothstep(.62f,1.0f,leaf.g)*.55f);
        base=mix(base,base*float3(.8,.92,1.05),(1-smoothstep(0.0f,.38f,leaf.g))*.45f);
        base=mix(base,treeRGB(0x4a3b2c),leaf.b)*(in.attr.y*.45f+.55f);
        n=front?n:-n;
    }else{
        float2 p=in.uv;
        float ridge=sin(p.x*31.0f+sin(p.y*8.0f)*1.8f)*.5f+.5f;
        base=mix(treeRGB(0x2e261f),treeRGB(0x5c5043),ridge);
        if(in.species<.5f){
            float patch=smoothstep(.20f,.72f,sin(p.x*21.0f+sin(p.y*13.0f))*cos(p.y*19.0f));
            base=mix(treeRGB(0x645e4b),treeRGB(0x948c73),ridge);
            base=mix(base,treeRGB(0xb3aa8b),patch*.45f);
        }else if(in.species<1.5f){base*=.72f+.28f*ridge;}
        else{base=mix(base,treeRGB(0x777064),smoothstep(.6f,.93f,ridge)*.34f);}
        base*=in.attr.y*.4f+.6f;
    }
    float3 sun=normalize(float3(.5,.9,.4));
    float light=.56f+.44f*max(dot(n,sun),0.0f);
    if(foliage)light+=.12f*max(dot(-n,sun),0.0f);
    return float4(saturate(base*light),1);
}
