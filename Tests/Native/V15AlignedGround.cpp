#include "../../Engine/Native/Interop/NYCNativeCore.h"
#include <cassert>
#include <cmath>
#include <fstream>
#include <iostream>
#include <vector>
#include <string>
#include <filesystem>
#include <algorithm>
int main(int argc,char**argv){
    assert(argc==2);
    unsigned cells=0,probes=0;size_t peak=0;
    // For each candidate cell, install its exact source triangles. Fill only
    // empty neighbor cells so the collision probe does not conflate residency.
    for(const auto& entry:std::filesystem::directory_iterator(argv[1])){
        auto p=entry.path();if(p.extension()!=".tri")continue;
        auto stem=p.stem().string();auto split=stem.find('_');assert(split!=std::string::npos);
        int x=std::stoi(stem.substr(0,split)),z=std::stoi(stem.substr(split+1));
        auto count=std::filesystem::file_size(p)/sizeof(NYCGroundTriangle);
        assert(count>0&&count<=131072&&count*sizeof(NYCGroundTriangle)==std::filesystem::file_size(p));
        std::vector<NYCGroundTriangle> g(count);
        std::ifstream f(p,std::ios::binary);assert(f.read(reinterpret_cast<char*>(g.data()),std::streamsize(count*sizeof(NYCGroundTriangle))));
        auto*w=nyc_world_create();assert(w);
        for(int i=x-1;i<=x+1;++i)for(int j=z-1;j<=z+1;++j)assert(nyc_world_set_surveyed_physics_cell(w,i,j,nullptr,0,nullptr,0));
        assert(nyc_world_set_surveyed_physics_cell(w,x,z,nullptr,0,g.data(),uint32_t(g.size())));
        for(size_t i=0;i<count;i+=std::max(size_t(1),count/12)){
            auto&t=g[i];double X=(double(t.ax)+t.bx+t.cx)/3,Z=(double(t.az)+t.bz+t.cz)/3,Y=(double(t.ay)+t.by+t.cy)/3;
            if(X<=x*64+.01||X>=(x+1)*64-.01||Z<=z*64+.01||Z>=(z+1)*64-.01)continue;
            auto q=nyc_world_probe_drive(w,X,Z);
            // Overlapping original surfaces use highest contact; must not fall below source face.
            assert(q.ready&&q.groundY>=Y-.001);
            ++probes;
        }
        nyc_world_destroy(w);++cells;peak=std::max(peak,count);
    }
    assert(cells>0&&probes>0);
    std::cout<<"V15 aligned surveyed cell admission "<<cells<<" cells, "<<probes<<" probes, peak "<<peak<<" triangles PASS\n";
}
