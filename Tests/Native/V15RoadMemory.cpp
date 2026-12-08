#include "../../Engine/Native/Interop/NYCNativeCore.h"
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <memory>
#include <vector>
using World=std::unique_ptr<NYCWorld,decltype(&nyc_world_destroy)>;
std::vector<NYCGroundTriangle> read(const std::filesystem::path&p){
    auto bytes=std::filesystem::file_size(p);
    assert(bytes&&bytes%sizeof(NYCGroundTriangle)==0);
    std::vector<NYCGroundTriangle> g(bytes/sizeof(NYCGroundTriangle));
    std::ifstream f(p,std::ios::binary);
    assert(f.read(reinterpret_cast<char*>(g.data()),std::streamsize(bytes)));
    return g;
}
int main(int argc,char**argv){
    assert(argc==3);
    // Exact duplicates cannot change the maximum support height. Prove
    // identical ordered records, then compare the engine's actual result.
    size_t cells=0,probes=0,original=0,unique=0;
    uint64_t peak=0;
    for(const auto& e:std::filesystem::directory_iterator(argv[2])){
        const auto p=e.path();if(p.extension()!=".tri")continue;
        const auto stem=p.stem().string();const auto split=stem.find('_');
        int x=std::stoi(stem.substr(0,split)),z=std::stoi(stem.substr(split+1));
        const auto a=read(std::filesystem::path(argv[1])/p.filename()),b=read(p);
        assert(a.size()>=b.size());
        World first(nyc_world_create(),nyc_world_destroy),second(nyc_world_create(),nyc_world_destroy);
        assert(first&&second);
        assert(nyc_world_set_surveyed_physics_cell(first.get(),x,z,nullptr,0,a.data(),uint32_t(a.size())));
        assert(nyc_world_set_surveyed_physics_cell(second.get(),x,z,nullptr,0,b.data(),uint32_t(b.size())));
        auto m=nyc_world_physics_memory(second.get(),x,z);
        assert(m.present&&m.groundCount==b.size()&&m.groundBytes>=b.size()*36&&m.binBytes>=m.binMemberships*4);
        for(size_t i=0;i<a.size();i+=std::max<size_t>(1,a.size()/256)){
            const auto&t=a[i];
            double X=(double(t.ax)+t.bx+t.cx)/3,Z=(double(t.az)+t.bz+t.cz)/3,h1=0,h2=0;
            if(X<=x*64+.01||X>=(x+1)*64-.01||Z<=z*64+.01||Z>=(z+1)*64-.01)continue;
            auto s1=nyc_world_actor_ground(first.get(),X,Z,&h1),s2=nyc_world_actor_ground(second.get(),X,Z,&h2);
            assert(s1==s2&&h1==h2);
            ++probes;
        }
        peak=std::max(peak,m.groundBytes+m.binBytes+m.obstacleBytes+m.airBytes+m.cellBytes);
        original+=a.size();unique+=b.size();++cells;
        nyc_world_remove_physics_cell(second.get(),x,z);
        assert(!nyc_world_physics_memory(second.get(),x,z).present);
        std::cout<<"CELL "<<x<<" "<<z<<" "<<m.groundBytes<<" "<<m.binBytes<<" "<<m.cellBytes<<" "<<m.binMemberships<<"\n";
    }
    assert(cells==67&&probes>0);
    std::cout<<"V15 exact contact memory cells="<<cells<<" original="<<original<<" unique="<<unique<<" probes="<<probes<<" peakNativeCapacity="<<peak<<" PASS\n";
}
