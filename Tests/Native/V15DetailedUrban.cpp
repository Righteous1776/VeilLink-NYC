#include "V15UrbanTestPayload.hpp"
#include <map>
#include <set>
#include <memory>

using Key=std::pair<int,int>;
using World=std::unique_ptr<NYCWorld,decltype(&nyc_world_destroy)>;
struct Roof{
    size_t triangles=0;
    std::vector<NYCAirObstacle> air;
    std::set<uint32_t> ids;
    std::set<uint32_t> assemblies;
};
Roof roof(const std::string& path,int x,int z){
    Bytes r(path,28);
    if(r.data.size()<28||std::memcmp(r.data.data(),"NYCROF01",8)!=0)throw std::runtime_error("roof magic");
    r.pos=8;
    if(int32_t(r.word())!=x||int32_t(r.word())!=z)throw std::runtime_error("roof cell");
    const auto n=r.word(),k=r.word(),s=r.word();
    if(n>64000||k>12000||s>8000||r.data.size()!=28+size_t(n)*48+size_t(k)*12+size_t(s)*32)throw std::runtime_error("roof extent");
    Roof result;result.triangles=n;
    for(uint32_t i=0;i<n*3;++i){
        const Vertex v{r.f(),r.f(),r.f(),r.f()};
        if(v.x<0||v.x>64||v.z<0||v.z>64||std::abs(v.y)>10000)throw std::runtime_error("roof vertex");
    }
    uint32_t previous=0,cursor=0;
    for(uint32_t i=0;i<k;++i){
        const auto id=r.word(),start=r.word(),count=r.word();
        if(id>=1000000||(i&&id<=previous)||start!=cursor||!count||count>n-cursor)throw std::runtime_error("roof span");
        previous=id;cursor+=count;result.ids.insert(id);
    }
    if(cursor!=n)throw std::runtime_error("roof span coverage");
    previous=0;
    for(uint32_t i=0;i<s;++i){
        const auto id=r.word();
        NYCAirObstacle b{r.f(),r.f(),r.f(),r.f(),r.f(),r.f(),r.f()};
        if(id>=1000000||(i&&id<=previous)||b.halfX<=0||b.halfZ<=0||b.yaw!=0||b.minY>=b.maxY)throw std::runtime_error("roof air");
        previous=id;result.air.push_back(b);result.assemblies.insert(id);
    }
    if(r.pos!=r.data.size())throw std::runtime_error("roof trailing bytes");
    return result;
}
void install(NYCWorld* w,const Cell& c,const std::vector<NYCAirObstacle>& air){
    assert(nyc_world_set_complete_physics_cell(w,c.x,c.z,c.boxes.data(),uint32_t(c.boxes.size()),
        c.ground.data(),uint32_t(c.ground.size()),air.data(),uint32_t(air.size()),1));
}
int main(int argc,char**argv){
    if(argc!=4)throw std::runtime_error("urban street roof");
    const std::string urban=argv[1],street=argv[2],roofRoot=argv[3];
    World original(nyc_world_create(),nyc_world_destroy),next(nyc_world_create(),nyc_world_destroy);
    assert(original&&next);
    std::set<uint32_t> ids,assemblies;
    size_t cells=0,triangles=0,airMemberships=0,groundProbes=0,airProbes=0;
    // Install and retire one actual cell in both engine worlds. Ground
    // contact, ground obstacle list, and all original air remain identical.
    // No artificial full-world allocation; the separate 81-cell test
    // already exercises the complete moving residency halo.
    for(int x=-4;x<=4;++x)for(int z=-4;z<=4;++z){
        const auto stem=std::to_string(x)+"_"+std::to_string(z);
        auto c=load(urban+"/"+stem+".urb",x,z);
        std::vector<NYCObstacle> ignored;
        appendStreet(c,street,ignored);
        const auto r=roof(roofRoot+"/"+stem+".rof",x,z);
        auto air=c.air;air.insert(air.end(),r.air.begin(),r.air.end());
        install(original.get(),c,c.air);
        install(next.get(),c,air);
        for(size_t i=0;i<c.ground.size();i+=std::max<size_t>(1,c.ground.size()/32)){
            const auto& t=c.ground[i];
            const double px=(double(t.ax)+t.bx+t.cx)/3,pz=(double(t.az)+t.bz+t.cz)/3;
            double a=0,b=0;
            const auto sa=nyc_world_actor_ground(original.get(),px,pz,&a);
            const auto sb=nyc_world_actor_ground(next.get(),px,pz,&b);
            assert(sa==sb&&a==b);
            const auto da=nyc_world_probe_drive(original.get(),px,pz);
            const auto db=nyc_world_probe_drive(next.get(),px,pz);
            assert(da.blocked==db.blocked);
            ++groundProbes;
        }
        for(const auto& b:r.air){
            const double loX=std::max(double(b.x-b.halfX),x*64.0),hiX=std::min(double(b.x+b.halfX),(x+1)*64.0);
            const double loZ=std::max(double(b.z-b.halfZ),z*64.0),hiZ=std::min(double(b.z+b.halfZ),(z+1)*64.0);
            if(hiX-loX<.001||hiZ-loZ<.001)continue;
            const double px=(loX+hiX)/2,pz=(loZ+hiZ)/2;
            assert(nyc_world_roof_cover(next.get(),px,pz,double(b.minY)-.2)==1);
            ++airProbes;
        }
        ids.insert(r.ids.begin(),r.ids.end());assemblies.insert(r.assemblies.begin(),r.assemblies.end());
        triangles+=r.triangles;airMemberships+=r.air.size();++cells;
        nyc_world_remove_physics_cell(original.get(),x,z);
        nyc_world_remove_physics_cell(next.get(),x,z);
    }
    assert(cells==81&&ids.size()==476&&assemblies.size()==378&&triangles==20356&&airMemberships==609&&groundProbes>1000&&airProbes>300);
    std::cout<<"V15 detailed native admission cells="<<cells<<" roofPoses="<<ids.size()<<" airAssemblies="<<assemblies.size()
        <<" groundParityProbes="<<groundProbes<<" airEnvelopeProbes="<<airProbes<<" PASS\n";
}
