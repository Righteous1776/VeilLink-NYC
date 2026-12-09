#include "../../Engine/Native/Interop/NYCNativeCore.h"
#include <algorithm>
#include <cassert>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <memory>
#include <string_view>
#include <vector>
using World=std::unique_ptr<NYCWorld,decltype(&nyc_world_destroy)>;
int main(int argc,char**argv){
    assert(argc==2 || (argc==3 && std::string_view(argv[2])=="--require-all"));
    const bool strict=argc==3;
    size_t cells=0,accepted=0,rejected=0,probes=0,peak=0;
    for(const auto& entry:std::filesystem::directory_iterator(argv[1])){
        auto p=entry.path();if(p.extension()!=".tri")continue;
        const auto stem=p.stem().string();const auto split=stem.find('_');assert(split!=std::string::npos);
        const int x=std::stoi(stem.substr(0,split)),z=std::stoi(stem.substr(split+1));
        const auto bytes=std::filesystem::file_size(p);
        assert(bytes%sizeof(NYCGroundTriangle)==0);
        const auto count=bytes/sizeof(NYCGroundTriangle);assert(count>0&&count<=131072);
        std::vector<NYCGroundTriangle> g(count);
        std::ifstream file(p,std::ios::binary);assert(file.read(reinterpret_cast<char*>(g.data()),std::streamsize(bytes)));
        World world(nyc_world_create(),nyc_world_destroy);assert(world);
        ++cells;peak=std::max(peak,size_t(count));
        for(int i=x-1;i<=x+1;++i)for(int j=z-1;j<=z+1;++j)
            assert(nyc_world_set_surveyed_physics_cell(world.get(),i,j,nullptr,0,nullptr,0));
        if(!nyc_world_set_surveyed_physics_cell(world.get(),x,z,nullptr,0,g.data(),uint32_t(g.size()))){
            ++rejected;std::cout<<"V15 curve contact REVIEW "<<x<<","<<z<<" triangles="<<count<<"\n";continue;
        }
        ++accepted;
        for(size_t i=0;i<count;i+=std::max<size_t>(1,count/128)){
            const auto&t=g[i];
            const double X=(double(t.ax)+t.bx+t.cx)/3,Z=(double(t.az)+t.bz+t.cz)/3,Y=(double(t.ay)+t.by+t.cy)/3;
            if(X<=x*64+.01||X>=(x+1)*64-.01||Z<=z*64+.01||Z>=(z+1)*64-.01)continue;
            double h=0;const auto status=nyc_world_actor_ground(world.get(),X,Z,&h);
            assert(status==2&&h>=Y-.001);
            ++probes;
        }
    }
    assert(cells>0&&accepted>0&&accepted+rejected==cells&&probes>0);
    if(strict && (cells!=81 || accepted!=81 || rejected!=0)){
        std::cerr<<"V15 strict road contact rejected: expected 81 admitted cells, got "<<accepted<<" of "<<cells<<"\n";
        return 2;
    }
    std::cout<<"V15 curve road diagnostic cells="<<cells<<" nativeAccepted="<<accepted<<" nativeReview="<<rejected
        <<" heightProbes="<<probes<<" peakContactTriangles="<<peak<<" PASS (diagnostic only)\n";
}
