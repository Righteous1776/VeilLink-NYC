#include "../../Engine/Native/Interop/NYCNativeCore.h"
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <limits>
#include <map>
#include <set>
#include <string>
#include <vector>
namespace {
constexpr uint64_t generation=93;
using Key=std::pair<int,int>;
struct Point{double x,y,z;};
Key cell(double x,double z){return {int(std::floor(x/64)),int(std::floor(z/64))};}
void base(NYCWorld*w,Key k){
    const float x=float(k.first*64),z=float(k.second*64);
    const NYCGroundTriangle rows[]={{x,0,z,x,0,z+64,x+64,0,z},{x+64,0,z,x,0,z+64,x+64,0,z+64}};
    assert(nyc_world_set_complete_physics_cell(w,k.first,k.second,nullptr,0,rows,2,nullptr,0,0));
}
std::vector<NYCBridgeContactTriangle> plane(double left,double right,float y0,float y1,uint32_t seg,uint32_t id=NYC_BRIDGE_BROOKLYN){
    const float a=float(left),b=float(right);
    return {{{a,y0,12,a,y0,52,b,y1,12},id,seg},
        {{b,y1,12,a,y0,52,b,y1,52},id,seg}};
}
void install(NYCWorld*w,Key k,const std::vector<NYCBridgeContactTriangle>&rows,uint64_t gen=generation){
    assert(nyc_world_set_bridge_contact_cell(w,k.first,k.second,rows.data(),uint32_t(rows.size()),gen));
}
void synthetic(){
    auto*w=nyc_world_create();assert(w);
    auto one=plane(0,64,10,10.64f,8),two=plane(0,64,10.64f,11.28f,9);
    assert(!nyc_world_set_bridge_contact_cell(w,0,0,one.data(),2,generation));
    base(w,{0,0});base(w,{1,0});install(w,{0,0},one);install(w,{1,0},two);
    install(w,{0,0},one); // exact idempotence
    NYCBridgeSupportReceipt q{},out{};out.x=999;
    assert(!nyc_world_seed_bridge_support(w,30,32,0,NYC_BRIDGE_BROOKLYN,generation,&out));
    assert(out.x==999);
    assert(!nyc_world_seed_bridge_support(w,30,32,10.3,NYC_BRIDGE_VERRAZZANO,generation,&out));
    assert(!nyc_world_seed_bridge_support(w,30,32,10.3,NYC_BRIDGE_BROOKLYN,generation+1,&out));
    assert(nyc_world_seed_bridge_support(w,63.8,32,10.638,NYC_BRIDGE_BROOKLYN,generation,&q));
    const auto old=q;
    assert(nyc_world_follow_bridge_support(w,&q,64.2,32,&q));
    assert(q.segment==9&&std::abs(q.height-10.642)<1e-4);
    const auto ground=nyc_world_probe_walk(w,30,32);
    assert(ground.ready&&ground.groundY==0); // upper bridge never enters ordinary ground
    assert(nyc_world_follow_bridge_support(w,&q,63.8,32,&q)&&q.segment==8);
    auto forged=old;forged.height+=.001;
    assert(!nyc_world_follow_bridge_support(w,&forged,64.1,32,&out)&&out.x==999);
    forged=old;forged.ordinal=999;
    assert(!nyc_world_follow_bridge_support(w,&forged,64.1,32,&out));
    assert(!nyc_world_follow_bridge_support(w,&old,65,32,&out)); // max probe distance
    assert(!nyc_world_follow_bridge_support(w,&old,std::numeric_limits<double>::quiet_NaN(),32,&out));
    auto changed=one;changed[0].segment=12;
    assert(!nyc_world_set_bridge_contact_cell(w,0,0,changed.data(),2,generation));
    assert(!nyc_world_set_bridge_contact_cell(w,0,0,one.data(),2,generation-1));
    changed=one;changed[0].surface.ax=-.01f;
    assert(!nyc_world_set_bridge_contact_cell(w,0,0,changed.data(),2,generation+1));
    changed=one;changed[0].surface.cy=90;
    assert(!nyc_world_set_bridge_contact_cell(w,0,0,changed.data(),2,generation+1));
    changed=one;std::swap(changed[0].surface.bz,changed[0].surface.cz);
    assert(!nyc_world_set_bridge_contact_cell(w,0,0,changed.data(),2,generation+1));
    changed=one;changed[0].surface.ax=std::numeric_limits<float>::quiet_NaN();
    assert(!nyc_world_set_bridge_contact_cell(w,0,0,changed.data(),2,generation+1));
    assert(nyc_world_follow_bridge_support(w,&old,64.1,32,&q)); // failed updates leave old generation
    // Holes, generation changes, nonadjacent segments, retirement all fail.
    auto hole=plane(.25,64,10.64f,11.28f,9);
    install(w,{1,0},hole,generation+1);
    assert(!nyc_world_follow_bridge_support(w,&old,64.1,32,&out));
    install(w,{0,0},one,generation+1);
    assert(!nyc_world_follow_bridge_support(w,&old,63.9,32,&out)); // stale old receipt
    assert(nyc_world_seed_bridge_support(w,63.8,32,10.638,1,generation+1,&q));
    assert(!nyc_world_follow_bridge_support(w,&q,64.2,32,&out)); // uncovered gap
    auto disconnected=plane(0,64,10.64f,11.28f,15);
    install(w,{1,0},disconnected,generation+2);install(w,{0,0},one,generation+2);
    assert(nyc_world_seed_bridge_support(w,63.8,32,10.638,1,generation+2,&q));
    assert(!nyc_world_follow_bridge_support(w,&q,64.2,32,&out));
    nyc_world_remove_physics_cell(w,0,0);
    assert(!nyc_world_follow_bridge_support(w,&q,63.9,32,&out));
    base(w,{0,0});
    assert(!nyc_world_seed_bridge_support(w,63.8,32,10.638,1,generation+2,&out));
    // Existing memory report accounts for additional candidate allocation.
    const auto before=nyc_world_physics_memory(w,0,0);
    install(w,{0,0},one,generation+2);
    const auto after=nyc_world_physics_memory(w,0,0);
    assert(after.groundCount==before.groundCount&&after.cellBytes>=before.cellBytes+2*sizeof(NYCBridgeContactTriangle));
    nyc_world_destroy(w);
    // Same x/z and identity but ambiguous candidate heights may not resolve.
    w=nyc_world_create();base(w,{-1,-1});
    auto a=plane(0,64,12,12,1),b=plane(0,64,12.008f,12.008f,1);
    a.insert(a.end(),b.begin(),b.end());install(w,{-1,-1},a);
    assert(!nyc_world_seed_bridge_support(w,-32,-32,12.004,1,generation,&out));
    nyc_world_destroy(w);
    // Bridge evidence is part of the existing surveyed cell transaction,
    // never a second map with independent residency.
    auto*staging=nyc_world_create();w=nyc_world_create();
    assert(staging&&w);
    const NYCGroundTriangle floor[]={{0,0,0,0,0,64,64,0,0},{64,0,0,0,0,64,64,0,64}};
    assert(nyc_world_set_complete_physics_cell(staging,0,0,nullptr,0,floor,2,nullptr,0,1));
    install(staging,{0,0},one);
    const int32_t coords[]={0,0};
    assert(nyc_world_transfer_surveyed_cells(w,staging,coords,1));
    assert(!nyc_world_seed_bridge_support(staging,32,32,10.32,1,generation,&out));
    assert(nyc_world_seed_bridge_support(w,32,32,10.32,1,generation,&q));
    assert(nyc_world_follow_bridge_support(w,&q,32.3,32,&q));
    assert(nyc_world_restore_observer(w,32,32));
    assert(!nyc_world_follow_bridge_support(w,&q,32.4,32,&out));
    nyc_world_destroy(staging);nyc_world_destroy(w);
    std::cout<<"NYC_BRIDGE_SUPPORT_SYNTHETIC PASS identity generation isolation step gap retirement atomic memory transfer restore\n";
}
// Real visual-derived bridge candidates; ordinary cells are fixture-only
// planes to exercise residency, not a claim of surveyed terrain or gameplay.
struct Route{uint32_t id;std::vector<Point> points;};
void actual(const char*path){
    std::ifstream input(path);std::string schema;input>>schema;assert(schema=="NYC_BRIDGE_FIXTURE_V1");
    size_t count=0;input>>count;assert(count>0&&count<5000);
    std::map<Key,std::vector<NYCBridgeContactTriangle>> cells;
    for(size_t i=0;i<count;i++){
        Key k;size_t n=0;input>>k.first>>k.second>>n;assert(n>0&&n<=NYC_BRIDGE_CONTACT_CAPACITY);
        auto&rows=cells[k];assert(rows.empty());rows.resize(n);
        for(auto&r:rows){
            auto&g=r.surface;
            input>>r.bridge>>r.segment>>g.ax>>g.ay>>g.az>>g.bx>>g.by>>g.bz>>g.cx>>g.cy>>g.cz;
        }
    }
    size_t routes=0;input>>routes;assert(routes==2);
    std::vector<Route> paths(routes);
    for(auto&r:paths){
        size_t n=0;input>>r.id>>n;assert(n>=12&&n<=2001);r.points.resize(n);
        for(auto&p:r.points)input>>p.x>>p.y>>p.z;
    }
    assert(input.good());
    for(const auto&source:paths)for(int reverse=0;reverse<2;++reverse)for(int lane=-1;lane<=1;++lane){
        auto r=source;
        // Three independent longitudinal tracks (center and both lane
        // offsets), in both directions. This is a geometry-support test,
        // not a simulation, wheel footprint, pedestrian or lane admission.
        const auto&first=source.points.front();const auto&last=source.points.back();
        const double length=std::hypot(last.x-first.x,last.z-first.z),
            width=r.id==NYC_BRIDGE_BROOKLYN?26.0:31.0,
            offset=lane*width*.30;
        for(auto&p:r.points){
            p.x-=(last.z-first.z)/length*offset;
            p.z+=(last.x-first.x)/length*offset;
        }
        if(reverse)std::reverse(r.points.begin(),r.points.end());
        auto*w=nyc_world_create();assert(w);std::set<Key> resident;
        auto load=[&](double x,double z){
            const Key k=cell(x,z);
            for(auto it=resident.begin();it!=resident.end();){
                if(std::max(std::abs(it->first-k.first),std::abs(it->second-k.second))>1){
                    nyc_world_remove_physics_cell(w,it->first,it->second);it=resident.erase(it);
                }else ++it;
            }
            for(int dx=-1;dx<=1;dx++)for(int dz=-1;dz<=1;dz++){
                const Key near{k.first+dx,k.second+dz};
                if(!resident.insert(near).second)continue;
                base(w,near);const auto it=cells.find(near);
                if(it!=cells.end())install(w,near,it->second);
            }
        };
        size_t probes=0,blocked=0,seedsFailed=0,cellChanges=0;
        double maxError=0;NYCBridgeSupportReceipt receipt{};
        bool hasReceipt=false;
        for(size_t j=1;j<r.points.size();j++){
            const auto&a=r.points[j-1],&b=r.points[j];
            const double length=std::hypot(b.x-a.x,b.z-a.z);
            const int steps=std::max(1,int(std::ceil(length/.40)));
            // Probe the exact candidate centerline; endpoints held a tiny
            // distance inside the slab to avoid floating-point boundary ties.
            for(int i=1;i<=steps;i++){
                if(j+1==r.points.size()&&i==steps)break;
                const double t=double(i)/steps;const Point p{a.x+(b.x-a.x)*t,a.y+(b.y-a.y)*t,a.z+(b.z-a.z)*t};
                load(p.x,p.z);
                NYCBridgeSupportReceipt next{};
                if(hasReceipt){
                    if(cell(receipt.x,receipt.z)!=cell(p.x,p.z))cellChanges++;
                    if(!nyc_world_follow_bridge_support(w,&receipt,p.x,p.z,&next)){
                        ++blocked;
                        hasReceipt=false;
                    }
                }
                if(!hasReceipt&&!nyc_world_seed_bridge_support(w,p.x,p.z,p.y,r.id,generation,&next)){
                    ++seedsFailed;continue;
                }
                hasReceipt=true;receipt=next;probes++;
                maxError=std::max(maxError,std::abs(p.y-receipt.height));
            }
        }
        std::cout<<"NYC_BRIDGE_REAL_CANDIDATE id="<<r.id<<" reverse="<<reverse<<" lane="<<lane<<" probes="<<probes<<" cellChanges="<<cellChanges
            <<" blocked="<<blocked<<" seedFailures="<<seedsFailed<<" maxYError="<<maxError<<"\n";
        assert(probes>1000&&cellChanges>10&&maxError<.006&&blocked==0&&seedsFailed==0);
        // The sampled paths must have no reseeds or support failures.
        // This does not assert clearance, landings or actual gameplay.
        nyc_world_destroy(w);
    }
}
}
int main(int argc,char**argv){
    synthetic();
    if(argc==2)actual(argv[1]);
    else assert(argc==1);
}
