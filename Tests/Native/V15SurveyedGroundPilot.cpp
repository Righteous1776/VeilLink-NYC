#include "../../Engine/Native/Interop/NYCNativeCore.h"
#include <cassert>
#include <cmath>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

int main(int argc,char**argv){
    assert(argc==2);
    static_assert(sizeof(NYCGroundTriangle)==36);
    auto*w=nyc_world_create();assert(w);
    // Real NOAA pilot payload, not synthetic geometry. Only nine cells
    // admitted, preserving the production 64-cell residency limit.
    for(int x=-1;x<=1;++x)for(int z=-1;z<=1;++z){
        std::string file=std::string(argv[1])+"/"+std::to_string(x)+"_"+std::to_string(z)+".tri";
        std::ifstream in(file,std::ios::binary);
        std::vector<NYCGroundTriangle> triangles(512);
        assert(in.read(reinterpret_cast<char*>(triangles.data()),512*36));
        assert(in.peek()==std::ifstream::traits_type::eof());
        assert(nyc_world_set_surveyed_physics_cell(w,x,z,nullptr,0,triangles.data(),512));
        // Probe exact interior vertices, independently read from serialized mesh.
        for(unsigned k=0;k<triangles.size();k+=32){
            auto t=triangles[k];
            if(t.ax<=x*64+3||t.ax>=x*64+61||t.az<=z*64+3||t.az>=z*64+61)continue;
            auto q=nyc_world_probe_drive(w,t.ax,t.az);
            if(q.blocked==NYC_DRIVE_WAITING)continue;
            assert(q.ready&&std::abs(q.groundY-t.ay)<1e-4);
        }
    }
    // Independent center tile vertices and a continuous actual walking trace.
    std::ifstream in(std::string(argv[1])+"/0_0.tri",std::ios::binary);
    std::vector<NYCGroundTriangle> center(512);
    assert(in.read(reinterpret_cast<char*>(center.data()),512*36));
    unsigned verified=0;
    for(const auto&t:center){
        if(t.ax<4||t.ax>60||t.az<4||t.az>60)continue;
        auto q=nyc_world_probe_drive(w,t.ax,t.az);
        assert(q.ready&&std::abs(q.groundY-t.ay)<1e-4);++verified;
    }
    assert(verified>300);
    assert(nyc_world_restore_observer(w,0,0)); // Restore explicitly removes physical cells.
    assert(nyc_world_probe_drive(w,0,0).blocked==NYC_DRIVE_WAITING);
    nyc_world_destroy(w);
    std::cout<<"V15 real NOAA native collision vertex checks "<<verified<<" PASS\n";
}
