#include "../../Engine/Native/Interop/NYCNativeCore.h"
#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
using World=std::unique_ptr<NYCWorld,decltype(&nyc_world_destroy)>;
constexpr double dt=1./60.;
constexpr size_t warmup=60;
struct Route{
    int id,x,z;
    double startX,startZ,heading;
    size_t ticks;
};
struct Moment{
    double squares=0,peak=0;
    size_t count=0;
    void add(double x){
        if(!std::isfinite(x))throw std::runtime_error("nonfinite dynamics");
        squares+=x*x;peak=std::max(peak,std::abs(x));++count;
    }
    double rms()const{return count?std::sqrt(squares/count):0;}
};
struct Sample{
    double x,z,ground,pitch,roll,heave,heaveVelocity,pitchVelocity,rollVelocity;
    uint32_t ready,blocked,contacts;
};
std::vector<NYCGroundTriangle> load(const std::filesystem::path& p){
    auto bytes=std::filesystem::file_size(p);
    if(bytes%sizeof(NYCGroundTriangle)||!bytes||bytes/sizeof(NYCGroundTriangle)>131072)
        throw std::runtime_error("invalid ground extent");
    std::vector<NYCGroundTriangle> v(bytes/sizeof(NYCGroundTriangle));
    std::ifstream file(p,std::ios::binary);
    if(!file.read(reinterpret_cast<char*>(v.data()),std::streamsize(bytes)))
        throw std::runtime_error("invalid ground read");
    return v;
}
std::vector<Sample> drive(const Route&r,const std::vector<NYCGroundTriangle>& ground){
    World world(nyc_world_create(),nyc_world_destroy);
    if(!world||!nyc_world_restore_observer(world.get(),r.startX,r.startZ))
        throw std::runtime_error("observer restore");
    // Neighbor residency is explicit but contains no fallback surface.
    for(int x=r.x-1;x<=r.x+1;++x)for(int z=r.z-1;z<=r.z+1;++z){
        if(!nyc_world_set_surveyed_physics_cell(world.get(),x,z,nullptr,0,nullptr,0))
            throw std::runtime_error("neighbor admission");
    }
    if(!nyc_world_set_surveyed_physics_cell(world.get(),r.x,r.z,nullptr,0,ground.data(),uint32_t(ground.size())))
        throw std::runtime_error("trial ground admission");
    nyc_world_reset_drive(world.get(),r.heading);
    std::vector<Sample> samples;
    samples.reserve(r.ticks);
    for(size_t i=0;i<r.ticks;++i){
        // Fixed virtual game input; same engine and tick in every variant.
        nyc_world_drive_surface(world.get(),0,.35,0,0,0,dt);
        const auto s=nyc_world_stats(world.get());
        const auto d=nyc_world_drive_stats(world.get());
        const auto v=nyc_world_drive_dynamics(world.get());
        const auto c=nyc_world_capture_drive_continuation(world.get());
        Sample q{s.x,s.z,d.groundY,v.pitch,v.roll,v.heave,c.heaveVelocity,c.pitchVelocity,c.rollVelocity,d.ready,d.blocked,v.contacts};
        for(double a:{q.x,q.z,q.ground,q.pitch,q.roll,q.heave,q.heaveVelocity,q.pitchVelocity,q.rollVelocity})
            if(!std::isfinite(a))throw std::runtime_error("nonfinite sample");
        samples.push_back(q);
    }
    return samples;
}
void report(const Route&r,const char* name,const std::vector<Sample>& s,const std::vector<Sample>& baseline){
    Moment pitch,roll,heave,verticalVelocity,verticalAcceleration,heaveAcceleration,pitchAcceleration,rollAcceleration;
    size_t ready=0,contacts=0,blocked=0,measured=0;
    double maxTrajectoryDelta=0,groundDelta=0;
    for(size_t i=0;i<s.size();++i){
        const auto&q=s[i];
        ready+=q.ready!=0;contacts+=q.contacts==15;blocked+=q.blocked!=NYC_DRIVE_CLEAR;
        maxTrajectoryDelta=std::max(maxTrajectoryDelta,std::hypot(q.x-baseline[i].x,q.z-baseline[i].z));
        groundDelta=std::max(groundDelta,std::abs(q.ground-baseline[i].ground));
        // Remove initial settling, but keep every invalid tick visible.
        if(i<warmup||i<2)continue;
        const auto&a=s[i-1],&b=s[i-2];
        if(q.contacts!=15||a.contacts!=15||b.contacts!=15||q.blocked||a.blocked||b.blocked||!q.ready||!a.ready||!b.ready)continue;
        pitch.add(q.pitch);roll.add(q.roll);heave.add(q.heave);
        const double y=q.ground+q.heave,y1=a.ground+a.heave,y2=b.ground+b.heave;
        verticalVelocity.add((y-y1)/dt);verticalAcceleration.add((y-2*y1+y2)/(dt*dt));
        heaveAcceleration.add((q.heaveVelocity-a.heaveVelocity)/dt);
        pitchAcceleration.add((q.pitchVelocity-a.pitchVelocity)/dt);
        rollAcceleration.add((q.rollVelocity-a.rollVelocity)/dt);
        ++measured;
    }
    const double travel=std::hypot(s.back().x-r.startX,s.back().z-r.startZ);
    std::cout<<r.id<<','<<name<<','<<s.size()<<','<<ready<<','<<contacts<<','<<blocked<<','<<measured<<','<<travel<<','<<maxTrajectoryDelta<<','<<groundDelta;
    for(const auto*m:{&pitch,&roll,&heave,&verticalVelocity,&verticalAcceleration,&heaveAcceleration,&pitchAcceleration,&rollAcceleration})
        std::cout<<','<<m->rms()<<','<<m->peak;
    std::cout<<'\n';
}
}
int main(int argc,char**argv){
    if(argc!=2)throw std::runtime_error("fixture directory");
    const std::filesystem::path root(argv[1]);
    std::ifstream in(root/"routes.txt");
    if(!in)throw std::runtime_error("missing routes");
    std::cout<<std::setprecision(17);
    std::cout<<"id,variant,ticks,ready,contacts,blocked,measured,travel,trajectoryDelta,groundDelta,pitchRMS,pitchPeak,rollRMS,rollPeak,heaveRMS,heavePeak,verticalVelocityRMS,verticalVelocityPeak,verticalAccelerationRMS,verticalAccelerationPeak,heaveAccelerationRMS,heaveAccelerationPeak,pitchAccelerationRMS,pitchAccelerationPeak,rollAccelerationRMS,rollAccelerationPeak\n";
    constexpr std::array<const char*,3> names{"original","refined","gradeSafe"};
    Route r{};size_t count=0;
    while(in>>r.id>>r.x>>r.z>>r.startX>>r.startZ>>r.heading>>r.ticks){
        if(r.id!=int(count)||r.ticks!=240||r.x< -4||r.x>4||r.z< -4||r.z>4)
            throw std::runtime_error("invalid route identity");
        const auto stem=std::to_string(r.x)+"_"+std::to_string(r.z)+".tri";
        std::vector<Sample> baseline;
        for(auto name:names){
            const auto g=load(root/name/stem);
            auto samples=drive(r,g);
            if(baseline.empty())baseline=samples;
            report(r,name,samples,baseline);
        }
        ++count;
    }
    if(!in.eof()||!count)throw std::runtime_error("route coverage");
}
