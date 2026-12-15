#include "../../Engine/Native/Interop/NYCNativeCore.h"
#include <algorithm>
#include <array>
#include <bit>
#include <cmath>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <limits>
#include <map>
#include <memory>
#include <set>
#include <stdexcept>
#include <utility>
#include <vector>

// Isolated base-terrain plus road native ABI diagnostic. The engine
// selects the highest surveyed support across these two original layers.
// Pad/raised-context precedence remains outside this test. No live world.
namespace {
using World=std::unique_ptr<NYCWorld,decltype(&nyc_world_destroy)>;
using Key=std::pair<int32_t,int32_t>;
constexpr size_t maxBytes=32u*1024u*1024u;
void require(bool value,const char* label){if(!value)throw std::runtime_error(label);}
struct Reader{
    std::vector<uint8_t> bytes;
    size_t offset=0;
    explicit Reader(const std::filesystem::path& path){
        std::ifstream f(path,std::ios::binary|std::ios::ate);
        require(bool(f),"open diagnostic input");
        const auto length=f.tellg();
        require(length>=12&&length<=std::streamoff(maxBytes),"input extent");
        bytes.resize(size_t(length));
        f.seekg(0);
        require(bool(f.read(reinterpret_cast<char*>(bytes.data()),length)),"read input");
        const std::array<uint8_t,8> magic={'N','Y','C','R','C','D','0','2'};
        require(std::equal(magic.begin(),magic.end(),bytes.begin()),"input ABI");
        offset=8;
    }
    uint32_t word(){
        require(offset<=bytes.size()-4,"truncated word");
        const auto* p=bytes.data()+offset;
        offset+=4;
        return uint32_t(p[0])|uint32_t(p[1])<<8|uint32_t(p[2])<<16|uint32_t(p[3])<<24;
    }
    float number(){
        const float v=std::bit_cast<float>(word());
        require(std::isfinite(v),"finite word");
        return v;
    }
    void end()const{require(offset==bytes.size(),"extra bytes");}
};
struct GroundBox{uint32_t id;NYCObstacle value;};
struct AirBox{uint32_t id;NYCAirObstacle value;};
struct Cell{
    Key key;
    uint32_t terrainTriangles=0,roadTriangles=0;
    std::vector<NYCGroundTriangle> triangles;
    std::vector<GroundBox> boxes;
    std::vector<AirBox> air;
};
std::array<uint32_t,5> bits(const NYCObstacle& b){
    return {std::bit_cast<uint32_t>(b.x),std::bit_cast<uint32_t>(b.z),
        std::bit_cast<uint32_t>(b.halfX),std::bit_cast<uint32_t>(b.halfZ),std::bit_cast<uint32_t>(b.yaw)};
}
NYCObstacle footprint(const NYCAirObstacle& b){return {b.x,b.z,b.halfX,b.halfZ,b.yaw};}
std::array<uint32_t,7> bits(const NYCAirObstacle& b){
    const auto f=bits(footprint(b));
    return {f[0],f[1],f[2],f[3],f[4],std::bit_cast<uint32_t>(b.minY),std::bit_cast<uint32_t>(b.maxY)};
}
bool contains(const Cell& c,double x,double z){
    return x>=64.0*c.key.first&&x<=64.0*(c.key.first+1)&&
           z>=64.0*c.key.second&&z<=64.0*(c.key.second+1);
}
std::vector<Cell> load(const std::filesystem::path& path){
    Reader r(path);
    const auto count=r.word();
    require(count==2,"two-cell diagnostic");
    std::set<Key> keys;
    std::map<uint32_t,std::array<uint32_t,7>> known;
    std::vector<Cell> cells;
    for(uint32_t i=0;i<count;++i){
        Cell c{};
        c.key={std::bit_cast<int32_t>(r.word()),std::bit_cast<int32_t>(r.word())};
        require(c.key.first>=-24&&c.key.first<24&&c.key.second>=-24&&c.key.second<24&&
                keys.insert(c.key).second,"cell identity");
        c.terrainTriangles=r.word();
        c.roadTriangles=r.word();
        const auto g=r.word(),a=r.word();
        const uint64_t n=uint64_t(c.terrainTriangles)+c.roadTriangles;
        require(c.terrainTriangles>0&&c.roadTriangles>0&&n<=131072&&g<=a&&a<=8000,
                "native terrain/road cell bounds");
        c.triangles.reserve(size_t(n));
        for(uint64_t j=0;j<n;++j){
            NYCGroundTriangle t{r.number(),r.number(),r.number(),r.number(),r.number(),
                r.number(),r.number(),r.number(),r.number()};
            require(contains(c,t.ax,t.az)&&contains(c,t.bx,t.bz)&&contains(c,t.cx,t.cz),"original coordinate bounds");
            c.triangles.push_back(t);
        }
        for(uint32_t j=0;j<g;++j){
            const auto id=r.word();
            require(id<1000000&&(c.boxes.empty()||id>c.boxes.back().id),"ground identity");
            c.boxes.push_back({id,{r.number(),r.number(),r.number(),r.number(),r.number()}});
        }
        std::map<uint32_t,NYCObstacle> footprints;
        for(uint32_t j=0;j<a;++j){
            const auto id=r.word();
            require(id<1000000&&(c.air.empty()||id>c.air.back().id),"air identity");
            NYCAirObstacle b{r.number(),r.number(),r.number(),r.number(),r.number(),r.number(),r.number()};
            require(b.minY<b.maxY,"authored height span");
            const auto [it,fresh]=known.emplace(id,bits(b));
            require(fresh||it->second==bits(b),"cross-cell original component identity");
            footprints.emplace(id,footprint(b));
            c.air.push_back({id,b});
        }
        for(const auto& b:c.boxes){
            const auto it=footprints.find(b.id);
            require(it!=footprints.end()&&bits(it->second)==bits(b.value),"ground/air parity");
        }
        cells.push_back(std::move(c));
    }
    r.end();
    require(std::abs(cells[0].key.first-cells[1].key.first)+
            std::abs(cells[0].key.second-cells[1].key.second)==1,"cardinal cells");
    return cells;
}
World world(){
    World w(nyc_world_create(),nyc_world_destroy);
    require(bool(w),"isolated world allocation");
    return w;
}
uint64_t capacity(const NYCPhysicsMemoryReceipt& r){
    return r.groundBytes+r.binBytes+r.obstacleBytes+r.airBytes+r.cellBytes;
}
bool same(const NYCPhysicsMemoryReceipt& a,const NYCPhysicsMemoryReceipt& b){
    return a.present==b.present&&a.groundCount==b.groundCount&&
        a.binMemberships==b.binMemberships&&a.groundBytes==b.groundBytes&&
        a.binBytes==b.binBytes&&a.obstacleBytes==b.obstacleBytes&&
        a.airBytes==b.airBytes&&a.cellBytes==b.cellBytes;
}
NYCPhysicsMemoryReceipt receipt(NYCWorld* w,Key k){return nyc_world_physics_memory(w,k.first,k.second);}
int install(NYCWorld* w,const Cell& c){
    std::vector<NYCObstacle> g;
    std::vector<NYCAirObstacle> a;
    for(const auto& item:c.boxes)g.push_back(item.value);
    for(const auto& item:c.air)a.push_back(item.value);
    return nyc_world_set_complete_physics_cell(w,c.key.first,c.key.second,g.data(),uint32_t(g.size()),
        c.triangles.data(),uint32_t(c.triangles.size()),a.data(),uint32_t(a.size()),1);
}
// Independent exhaustive reference for the native binned highest-surface
// query. Keep layer identity through the entire calculation so a correct
// native result cannot be mistaken for a validated precedence policy.
struct Height{bool present=false;double y=0;};
struct LayerHeights{
    Height terrain,road;
    Height combined()const{
        if(!terrain.present)return road;
        if(!road.present)return terrain;
        return {true,std::max(terrain.y,road.y)};
    }
};
LayerHeights reference(const Cell& c,double x,double z){
    LayerHeights out;
    for(size_t i=0;i<c.triangles.size();++i){
        const auto& t=c.triangles[i];
        const double ux=t.bx-t.ax,uz=t.bz-t.az,vx=t.cx-t.ax,vz=t.cz-t.az;
        const double det=ux*vz-uz*vx;
        if(std::abs(det)<1e-9)continue;
        const double dx=x-t.ax,dz=z-t.az;
        const double b=(dx*vz-dz*vx)/det,d=(ux*dz-uz*dx)/det;
        if(b < -1e-6||d < -1e-6||b+d>1.000001)continue;
        const double y=t.ay+b*(t.by-t.ay)+d*(t.cy-t.ay);
        auto& layer=i<c.terrainTriangles?out.terrain:out.road;
        if(!layer.present||y>layer.y)layer={true,y};
    }
    return out;
}
// Sampled observations, not geometric area or a unique-position census.
// "terrainHigher" identifies a precedence review case under the existing
// highest-surface semantics; it is not permission to remove geometry.
struct ProbeStats{
    size_t known=0,missing=0;
    size_t terrainOnly=0,roadOnly=0,overlap=0;
    size_t terrainHigher=0,roadHigher=0,coincident=0;
    double delta=0,maxLayerSeparation=0;
    void observe(const LayerHeights& v){
        if(v.terrain.present&&v.road.present){
            ++overlap;
            const double gap=v.road.y-v.terrain.y;
            maxLayerSeparation=std::max(maxLayerSeparation,std::abs(gap));
            if(gap>1e-6)++roadHigher;
            else if(gap< -1e-6)++terrainHigher;
            else ++coincident;
        }else if(v.terrain.present)++terrainOnly;
        else if(v.road.present)++roadOnly;
    }
    void merge(const ProbeStats& v){
        known+=v.known;missing+=v.missing;
        terrainOnly+=v.terrainOnly;roadOnly+=v.roadOnly;overlap+=v.overlap;
        terrainHigher+=v.terrainHigher;roadHigher+=v.roadHigher;coincident+=v.coincident;
        delta=std::max(delta,v.delta);
        maxLayerSeparation=std::max(maxLayerSeparation,v.maxLayerSeparation);
    }
    void validate()const{
        require(known==terrainOnly+roadOnly+overlap,"layer coverage partition");
        require(overlap==terrainHigher+roadHigher+coincident,"overlap precedence partition");
        require(std::isfinite(maxLayerSeparation)&&maxLayerSeparation>=0,"layer separation");
    }
};
void probe(NYCWorld* w,const Cell& c,double x,double z,ProbeStats& stats){
    require(x>=64.0*c.key.first&&x<64.0*(c.key.first+1)&&
            z>=64.0*c.key.second&&z<64.0*(c.key.second+1),"half-open query cell");
    const auto layers=reference(c,x,z);
    const auto expected=layers.combined();
    double y=0;
    const auto got=nyc_world_actor_ground(w,x,z,&y);
    if(expected.present){
        require(got==NYC_ACTOR_GROUND_SURVEYED,"reference ground absent");
        const auto d=std::abs(y-expected.y);
        require(std::isfinite(y)&&d<=1e-6,"reference/native height mismatch");
        stats.delta=std::max(stats.delta,d);++stats.known;
    }else{
        require(got==NYC_ACTOR_GROUND_UNKNOWN,"invented coverage");
        ++stats.missing;
    }
    stats.observe(layers);
}
ProbeStats scan(NYCWorld* w,const Cell& c){
    ProbeStats s;
    const double ox=64.0*c.key.first,oz=64.0*c.key.second;
    for(int z=0;z<16;++z)for(int x=0;x<16;++x)
        probe(w,c,ox+2+4*x,oz+2+4*z,s);
    const auto stride=std::max(size_t(1),c.triangles.size()/64);
    for(size_t i=0;i<c.triangles.size();i+=stride){
        const auto& t=c.triangles[i];
        const double x=(double(t.ax)+t.bx+t.cx)/3.0,z=(double(t.az)+t.bz+t.cz)/3.0;
        if(x>=ox&&x<ox+64&&z>=oz&&z<oz+64)probe(w,c,x,z,s);
    }
    return s;
}
void invalidReplacement(NYCWorld* w,const Cell& c){
    const auto before=receipt(w,c.key);
    auto bad=c;
    bad.triangles[0].ax=std::numeric_limits<float>::quiet_NaN();
    require(!install(w,bad),"nonfinite replacement accepted");
    require(same(before,receipt(w,c.key)),"failed replacement changed capacity");
    bad=c;
    bad.triangles[0].ax=float(c.key.first*64-1);
    require(!install(w,bad),"outside replacement accepted");
    require(same(before,receipt(w,c.key)),"outside failure changed capacity");
}
bool run(const std::vector<Cell>& cells){
    auto staging=world(),target=world();
    uint64_t bytes=0;
    size_t triangles=0,terrainTriangles=0,roadTriangles=0,accepted=0;
    for(const auto& c:cells){
        // Some producer triangles may lose upward winding after the
        // original Float32 world translation. Record rejection; never
        // repair coordinates or silently drop original triangles.
        if(!install(staging.get(),c)){
            require(!receipt(staging.get(),c.key).present,"partial rejected native cell");
            std::cout<<"V15_REGIONAL_NATIVE_DIAGNOSTIC HOLD reason=native_geometry_or_bin_bounds terrainAndRoad=true\n";
            return false;
        }
        const auto r=receipt(staging.get(),c.key);
        require(r.present&&r.groundCount==c.triangles.size(),"native capacity receipt");
        require(!receipt(target.get(),c.key).present,"staging mutated target");
        bytes+=capacity(r);triangles+=c.triangles.size();
        terrainTriangles+=c.terrainTriangles;roadTriangles+=c.roadTriangles;++accepted;
        invalidReplacement(staging.get(),c);
    }
    require(accepted==2&&bytes<=64u*1024u*1024u,"native diagnostic capacity");
    const auto a=cells[0].key,b=cells[1].key;
    const std::array<int32_t,4> duplicate={a.first,a.second,a.first,a.second};
    require(!nyc_world_transfer_surveyed_cells(target.get(),staging.get(),duplicate.data(),2),
        "duplicate transfer");
    require(receipt(staging.get(),a).present&&receipt(staging.get(),b).present&&
            !receipt(target.get(),a).present,"rejected transfer atomicity");
    const std::array<int32_t,4> coords={a.first,a.second,b.first,b.second};
    const auto first=receipt(staging.get(),a),second=receipt(staging.get(),b);
    require(nyc_world_transfer_surveyed_cells(target.get(),staging.get(),coords.data(),2),
        "isolated native node transfer");
    require(!receipt(staging.get(),a).present&&!receipt(staging.get(),b).present&&
            same(first,receipt(target.get(),a))&&same(second,receipt(target.get(),b)),
            "transferred capacity parity");
    ProbeStats total;
    for(const auto& c:cells){
        const auto s=scan(target.get(),c);
        s.validate();
        total.merge(s);
    }
    require(total.known>0,"no sampled source coverage");
    total.validate();
    for(const auto& c:cells){
        nyc_world_remove_physics_cell(target.get(),c.key.first,c.key.second);
        require(!receipt(target.get(),c.key).present,"retired native cell");
    }
    std::cout<<"V15_REGIONAL_NATIVE_DIAGNOSTIC PASS cells=2 terrainTriangles="<<terrainTriangles
             <<" roadTriangles="<<roadTriangles<<" totalGroundTriangles="<<triangles
             <<" nativeBytes="<<bytes<<" knownProbes="<<total.known<<" missingProbes="<<total.missing
             <<" maxHeightDelta="<<total.delta
             <<" terrainOnlyProbes="<<total.terrainOnly<<" roadOnlyProbes="<<total.roadOnly
             <<" overlapProbes="<<total.overlap<<" terrainHigherProbes="<<total.terrainHigher
             <<" roadHigherProbes="<<total.roadHigher<<" coincidentProbes="<<total.coincident
             <<" maxLayerSeparation="<<total.maxLayerSeparation
             <<" terrainAndRoad=true padPrecedence=false defaultActivation=false\n";
    return true;
}
}
int main(int argc,char** argv){
    try{
        require(argc==2,"diagnostic input path");
        return run(load(argv[1])) ? 0 : 2;
    }catch(const std::exception& e){
        std::cerr<<"V15_REGIONAL_NATIVE_DIAGNOSTIC FAIL "<<e.what()<<'\n';
        return 1;
    }
}
