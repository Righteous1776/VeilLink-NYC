#include "../../Engine/Native/Interop/NYCNativeCore.h"
#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <fstream>
#include <iostream>
#include <string_view>
#include <vector>

struct Site {float x,z; unsigned heads[2];};
struct Box {float minX,maxX,minY,maxY,minZ,maxZ;};
static unsigned resolve(const Site&s,unsigned axis,const NYCTrafficSignalPose*poses,unsigned n){
    unsigned result=0;
    for(unsigned i=0;i<n;++i){
        const auto&p=poses[i];
        if(p.state<1||p.state>3||std::abs(p.dx)+std::abs(p.dz)<=.5f)continue;
        if(axis?std::abs(p.dz)<=std::abs(p.dx):std::abs(p.dx)<=std::abs(p.dz))continue;
        const float dx=p.x-s.x,dz=p.z-s.z;
        if(dx*dx+dz*dz>900)continue;
        if(result&&result!=p.state)return 0;
        result=p.state;
    }
    return result;
}
int main(int argc,char**argv){
    assert(argc==2||(argc==3&&std::string_view(argv[2])=="--strict"));
    const bool strict=argc==3;
    std::ifstream in(argv[1]);unsigned nl,nc,ns,nb;
    assert(in>>nl>>nc>>ns>>nb);assert(nl&&nc&&ns>63&&nb>20);
    std::vector<NYCLane> lanes(nl);std::vector<NYCLaneLink> links(nc);
    std::vector<Site> sites(ns);std::vector<Box> boxes(nb);
    for(auto&l:lanes)assert(in>>l.x>>l.z>>l.dx>>l.dz>>l.length);
    for(auto&l:links)assert(in>>l.from>>l.to>>l.x0>>l.z0>>l.x1>>l.z1>>l.x2>>l.z2>>l.x3>>l.z3);
    for(auto&s:sites)assert(in>>s.x>>s.z>>s.heads[0]>>s.heads[1]);
    for(auto&b:boxes)assert(in>>b.minX>>b.maxX>>b.minY>>b.maxY>>b.minZ>>b.maxZ);
    auto*t=nyc_traffic_create(lanes.data(),nl);assert(t);
    assert(nyc_traffic_set_links(t,links.data(),nc));nyc_traffic_set_target(t,0);
    for(unsigned phase=0;phase<4;++phase){
        if(phase)for(unsigned k=0;k<(phase==2?40u:200u);++k)nyc_traffic_step(t,0,0,.1);
        std::array<NYCTrafficSignalPose,NYC_TRAFFIC_SIGNAL_CAPACITY> p{};
        unsigned both=0,partial=0,none=0,lit=0,total=0;
        unsigned noApproach=0,oneAxis=0,uncontrolled=0,outsideRadius=0;
        for(const auto&s:sites){
            auto n=nyc_traffic_copy_signals(t,s.x,s.z,p.data(),p.size());
            auto x=resolve(s,0,p.data(),n),z=resolve(s,1,p.data(),n);
            assert(!(x==NYC_SIGNAL_GREEN&&z==NYC_SIGNAL_GREEN));
            if(strict && x && z){
                for(const float offset:{-120.f,120.f}){
                    auto count=nyc_traffic_copy_signals(t,s.x+offset,s.z,p.data(),p.size());
                    assert(resolve(s,0,p.data(),count)==x && resolve(s,1,p.data(),count)==z);
                }
            }
            both+=x&&z;partial+=bool(x)!=bool(z);none+=!x&&!z;
            if(phase==0 && (!x||!z)){
                // Diagnose the source graph without inventing a green phase.
                bool linked[2]={false,false},controlled[2]={false,false},nearby[2]={false,false};
                for(unsigned i=0;i<nl;++i){
                    const auto&l=lanes[i];unsigned axis=std::abs(l.dz)>std::abs(l.dx)?1:0;
                    double d=std::hypot(l.x+l.dx*l.length-s.x,l.z+l.dz*l.length-s.z);
                    if(d<=30&&std::any_of(links.begin(),links.end(),[&](const auto&k){return k.from==i;}))linked[axis]=true;
                    if(nyc_traffic_signal(t,i)!=NYC_SIGNAL_UNCONTROLLED){if(d<=30)controlled[axis]=true;if(d<=50)nearby[axis]=true;}
                }
                if(!linked[0]&&!linked[1])++noApproach;
                else if(!linked[0]||!linked[1])++oneAxis;
                else if(!controlled[0]||!controlled[1])++uncontrolled;
                else ++outsideRadius;
                std::cout<<"V14_SIGNAL_GAP "<<s.x<<","<<s.z<<" linked="<<linked[0]<<linked[1]<<" controlled="<<controlled[0]<<controlled[1]<<" nearby50="<<nearby[0]<<nearby[1]<<"\n";
            }
            lit+=(x?s.heads[0]:0)+(z?s.heads[1]:0);total+=s.heads[0]+s.heads[1];
        }
        std::cout<<"V14_SIGNAL_REAL tick="<<nyc_traffic_stats(t).tick<<" both="<<both<<" partial="<<partial<<" unmatched="<<none<<" litHeads="<<lit<<"/"<<total<<std::endl;
        if(phase==0)std::cout<<"V14_SIGNAL_GAP_SUMMARY noApproach="<<noApproach<<" oneAxis="<<oneAxis<<" uncontrolled="<<uncontrolled<<" ambiguous="<<outsideRadius<<std::endl;
        assert(both>63);
        if(strict)assert(both==ns&&lit==total&&none==0&&partial==0);
    }
    nyc_traffic_destroy(t);
    unsigned ground=0,air=0,openGround=0,above=0;
    for(const auto&b:boxes){
        const float x=(b.minX+b.maxX)*.5f,z=(b.minZ+b.maxZ)*.5f,hx=(b.maxX-b.minX)*.5f,hz=(b.maxZ-b.minZ)*.5f;
        const bool solid=b.minY<2&&b.maxY>.35f;
        auto*w=nyc_world_create();assert(w&&nyc_world_restore_observer(w,x,z));
        NYCObstacle o{x,z,hx,hz,0};NYCAirObstacle a{x,z,hx,hz,0,b.minY,b.maxY};
        int cx=int(std::floor(x/64)),cz=int(std::floor(z/64));
        for(int ix=cx-1;ix<=cx+1;++ix)for(int iz=cz-1;iz<=cz+1;++iz){
            float u=64.f*ix,v=64.f*iz;
            NYCGroundTriangle g[]={{u,0,v,u+64,0,v,u+64,0,v+64},{u,0,v,u+64,0,v+64,u,0,v+64}};
            bool belongs=ix>=int(std::floor(b.minX/64))&&ix<=int(std::floor(b.maxX/64))&&iz>=int(std::floor(b.minZ/64))&&iz<=int(std::floor(b.maxZ/64));
            assert(nyc_world_set_physics_cell(w,ix,iz,solid&&belongs?&o:nullptr,solid&&belongs?1:0,g,2));
            assert(nyc_world_set_air_cell(w,ix,iz,belongs?&a:nullptr,belongs?1:0));
        }
        const auto actual=nyc_world_probe_drive(w,x,z).blocked;
        if(actual!=(solid?NYC_DRIVE_COLLISION:NYC_DRIVE_CLEAR))std::cerr<<"ground mismatch at "<<x<<","<<z<<" status="<<actual<<std::endl;
        assert(actual==(solid?NYC_DRIVE_COLLISION:NYC_DRIVE_CLEAR));
        if(solid)++ground;else ++openGround;
        if(b.minY<=380&&b.maxY>=.25f){
            NYCPlayerMotion m{};m.mode=5;m.altitude=std::clamp(double(b.minY+b.maxY)*.5,.25,380.);
            const auto status=nyc_world_restore_motion(w,&m,0);
            if(status!=NYC_DRIVE_COLLISION)std::cerr<<"air mismatch at "<<x<<","<<z<<" altitude="<<m.altitude<<" status="<<status<<std::endl;
            assert(status==NYC_DRIVE_COLLISION);++air;
        }else ++above;
        // A surviving adjacent cell can report collision before the missing
        // centre cell is visited. Remove the complete fixture to test eviction.
        for(int ix=cx-1;ix<=cx+1;++ix)for(int iz=cz-1;iz<=cz+1;++iz)nyc_world_remove_physics_cell(w,ix,iz);
        assert(nyc_world_probe_drive(w,x,z).blocked==NYC_DRIVE_WAITING);
        nyc_world_destroy(w);
    }
    std::cout<<"V14_LANDMARK_REAL boxes="<<nb<<" groundBlocked="<<ground<<" elevatedGroundClear="<<openGround<<" airBlocked="<<air<<" outsideFlightRange="<<above<<"\n";
}
