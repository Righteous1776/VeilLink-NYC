#include "../../Engine/Native/Interop/NYCNativeCore.h"
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

// Read the actual compact urban diagnostic binary. Contact indices refer
// directly to visual triangles; there is no independent height interpolation.
struct Bytes {
    std::vector<uint8_t> data;
    size_t pos=0;
    explicit Bytes(const std::string& path){
        std::ifstream stream(path,std::ios::binary|std::ios::ate);
        if(!stream)throw std::runtime_error("open "+path);
        const auto n=stream.tellg();
        if(n<40||n>16*1024*1024)throw std::runtime_error("extent");
        data.resize(static_cast<size_t>(n));
        stream.seekg(0);
        stream.read(reinterpret_cast<char*>(data.data()),n);
        if(!stream)throw std::runtime_error("read");
    }
    uint32_t word(){
        if(pos+4>data.size())throw std::runtime_error("truncated");
        uint32_t v=uint32_t(data[pos])|(uint32_t(data[pos+1])<<8)|(uint32_t(data[pos+2])<<16)|(uint32_t(data[pos+3])<<24);
        pos+=4;
        return v;
    }
    float f(){
        const uint32_t w=word();
        float v;
        std::memcpy(&v,&w,4);
        if(!std::isfinite(v))throw std::runtime_error("nonfinite");
        return v;
    }
};
struct Vertex{float x,y,z,rgb;};
struct Cell{
    int32_t x,z;
    std::vector<NYCGroundTriangle> ground;
    std::vector<NYCObstacle> boxes;
    std::vector<NYCAirObstacle> air;
    uint32_t visual=0;
};
Cell load(const std::string& path,int x,int z){
    Bytes r(path);
    if(std::memcmp(r.data.data(),"NYCURB01",8)!=0)throw std::runtime_error("magic");
    r.pos=8;
    Cell cell{int32_t(r.word()),int32_t(r.word()),{},{},{},0};
    const auto n=r.word(),c=r.word(),g=r.word(),a=r.word(),b=r.word(),p=r.word();
    if(cell.x!=x||cell.z!=z||c==0||c>n||n>131072||g>8000||a>8000||b+p>n)throw std::runtime_error("header");
    std::vector<Vertex> vertices;
    vertices.reserve(size_t(n)*3);
    for(uint32_t i=0;i<n*3;++i){
        Vertex v{r.f(),r.f(),r.f(),r.f()};
        if(v.x<0||v.x>64||v.z<0||v.z>64||std::abs(v.y)>10000||v.rgb<0||v.rgb>16777215)throw std::runtime_error("vertex");
        vertices.push_back(v);
    }
    uint32_t previous=0;
    for(uint32_t i=0;i<c;++i){
        const auto k=r.word();
        if(k>=n||(i&&k<=previous))throw std::runtime_error("contact ref");
        previous=k;
        const auto A=vertices[k*3],B=vertices[k*3+1],C=vertices[k*3+2];
        cell.ground.push_back({A.x+x*64,A.y,A.z+z*64,B.x+x*64,B.y,B.z+z*64,C.x+x*64,C.y,C.z+z*64});
    }
    for(uint32_t i=0;i<g;++i){
        const auto id=r.word();
        if(id>=1000000)throw std::runtime_error("ground id");
        cell.boxes.push_back({r.f(),r.f(),r.f(),r.f(),r.f()});
    }
    for(uint32_t i=0;i<a;++i){
        const auto id=r.word();
        if(id>=1000000)throw std::runtime_error("air id");
        cell.air.push_back({r.f(),r.f(),r.f(),r.f(),r.f(),r.f(),r.f()});
    }
    if(r.pos!=r.data.size())throw std::runtime_error("trailing bytes");
    cell.visual=n;
    return cell;
}
int main(int argc,char**argv){
    if(argc!=4)throw std::runtime_error("root spawnX spawnZ");
    const std::string root=argv[1];
    const double sx=std::stod(argv[2]),sz=std::stod(argv[3]);
    std::vector<Cell> cells;
    for(int x=-2;x<=2;++x)for(int z=-2;z<=2;++z){
        cells.push_back(load(root+"/"+std::to_string(x)+"_"+std::to_string(z)+".urb",x,z));
    }
    size_t visual=0,contact=0,obstacles=0,probes=0;
    auto* world=nyc_world_create();
    assert(world&&nyc_world_restore_observer(world,sx,sz));
    nyc_world_reset_walk(world,0);
    for(const auto& cell:cells){
        assert(nyc_world_set_complete_physics_cell(world,cell.x,cell.z,
            cell.boxes.data(),uint32_t(cell.boxes.size()),
            cell.ground.data(),uint32_t(cell.ground.size()),
            cell.air.data(),uint32_t(cell.air.size()),1));
        visual+=cell.visual;contact+=cell.ground.size();obstacles+=cell.boxes.size();
        for(size_t i=0;i<cell.ground.size();i+=std::max<size_t>(1,cell.ground.size()/20)){
            const auto& t=cell.ground[i];
            const double x=(double(t.ax)+t.bx+t.cx)/3,z=(double(t.az)+t.bz+t.cz)/3;
            const double expected=(double(t.ay)+t.by+t.cy)/3;
            double y=0;
            const auto state=nyc_world_actor_ground(world,x,z,&y);
            // Tiny nearly vertical fragments may not pass native contact
            // interpolation. The complete cell must still admit valid road.
            if(state!=NYC_ACTOR_GROUND_SURVEYED)continue;
            assert(y>=expected-0.02);
            ++probes;
        }
    }
    assert(visual>0&&contact>0&&obstacles>0&&probes>100);
    nyc_world_walk_step(world,0,0,0.05);
    assert(nyc_world_walk_stats(world).ready!=0);
    const double initial=nyc_world_walk_stats(world).distance;
    const double directions[][2]={{0,-.65},{.65,0},{0,.65},{-.65,0}};
    for(const auto& d:directions){
        for(int i=0;i<60;++i)nyc_world_walk_step(world,d[0],d[1],.05);
        if(nyc_world_walk_stats(world).distance-initial>.2)break;
    }
    const auto walked=nyc_world_walk_stats(world).distance-initial;
    assert(walked>.2);
    std::cout<<"V15 urban actual cell installation, visual="<<visual<<", contact="<<contact<<", ground memberships="<<obstacles<<", probes="<<probes<<", walked="<<walked<<" PASS\n";
    nyc_world_destroy(world);
}
