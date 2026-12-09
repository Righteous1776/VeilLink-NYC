#include "../../Engine/Native/Interop/NYCNativeCore.h"
#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <iostream>
#include <limits>
#include <memory>

namespace {
using World=std::unique_ptr<NYCWorld,decltype(&nyc_world_destroy)>;
constexpr double pi=3.14159265358979323846,dt=1.0/60;
enum class Terrain {legacy,flat,up,down,cross,steep};
double height(Terrain terrain,double x,double z){
    switch(terrain){
    case Terrain::legacy:return 0;
    case Terrain::flat:return 20;
    case Terrain::up:return 20-.12*z;
    case Terrain::down:return 20+.12*z;
    case Terrain::cross:return 20+.08*x-.12*z;
    case Terrain::steep:return 20-.6*z;
    }
    return 0;
}
void cell(NYCWorld*w,int cx,int cz,Terrain terrain){
    const float a=float(cx*64),b=float(cz*64),c=a+64,d=b+64;
    const auto y=[&](float x,float z){return float(height(terrain,x,z));};
    const std::array<NYCGroundTriangle,2> floor{{{a,y(a,b),b,c,y(c,d),d,c,y(c,b),b},
        {a,y(a,b),b,a,y(a,d),d,c,y(c,d),d}}};
    const bool ok=terrain==Terrain::legacy?
        nyc_world_set_physics_cell(w,cx,cz,nullptr,0,floor.data(),2):
        nyc_world_set_surveyed_physics_cell(w,cx,cz,nullptr,0,floor.data(),2);
    assert(ok);
}
World district(Terrain terrain){
    World w(nyc_world_create(),nyc_world_destroy);
    assert(w&&nyc_world_restore_observer(w.get(),16,16));
    for(int x=-1;x<=1;++x)for(int z=-1;z<=1;++z)cell(w.get(),x,z,terrain);
    return w;
}
void near(double a,double b,double tolerance=1e-5){assert(std::abs(a-b)<=tolerance);}
void supportContract(){
    auto w=district(Terrain::cross);
    for(uint32_t kind=NYC_ROAD_SEDAN;kind<=NYC_ROAD_BUS;++kind){
        for(double heading=-pi;heading<=pi;heading+=.04){
            NYCRoadSurface s{};
            assert(nyc_world_road_surface(w.get(),16,16,heading,kind,&s)==NYC_ROAD_SURFACE_SURVEYED);
            const double a=pi-heading;
            near(s.forwardGrade,.08*std::sin(a)-.12*std::cos(a));
            near(s.crossGrade,.08*std::cos(a)+.12*std::sin(a));
            near(s.centerY,height(Terrain::cross,16,16));
            near(s.supportY,s.centerY);
            near(s.normalFactor,1/std::sqrt(1+.08*.08+.12*.12));
            assert(s.contacts==15&&s.residual<1e-5);
        }
    }
    NYCRoadSurface unchanged{};
    unchanged.centerY=123;
    assert(!nyc_world_road_surface(w.get(),16,16,0,99,&unchanged));
    assert(unchanged.centerY==123);
    assert(!nyc_world_road_surface(w.get(),16,16,std::numeric_limits<double>::quiet_NaN(),0,&unchanged));
    assert(!nyc_world_road_surface(w.get(),16,16,0,0,nullptr));
    nyc_world_remove_physics_cell(w.get(),1,0);
    assert(!nyc_world_road_surface(w.get(),63,32,pi/2,NYC_ROAD_SEDAN,&unchanged));
    assert(unchanged.centerY==123);
    cell(w.get(),1,0,Terrain::legacy);
    assert(!nyc_world_road_surface(w.get(),63,32,pi/2,NYC_ROAD_SEDAN,&unchanged));
    cell(w.get(),1,0,Terrain::cross);
    assert(nyc_world_road_surface(w.get(),63,32,pi/2,NYC_ROAD_SEDAN,&unchanged)==NYC_ROAD_SURFACE_SURVEYED);
    auto steep=district(Terrain::steep);
    assert(nyc_world_road_surface(steep.get(),16,16,0,NYC_ROAD_SEDAN,&unchanged)==NYC_ROAD_SURFACE_REVIEW);
    assert(unchanged.forwardGrade==0&&unchanged.normalFactor==1);
    auto legacy=district(Terrain::legacy);
    assert(nyc_world_road_surface(legacy.get(),16,16,0,NYC_ROAD_SEDAN,&unchanged)==NYC_ROAD_SURFACE_LEGACY);
    assert(unchanged.centerY==0&&unchanged.contacts==0&&unchanged.normalFactor==1);
}
void compareSedans(){
    auto flat=district(Terrain::flat),up=district(Terrain::up),down=district(Terrain::down),legacy=district(Terrain::legacy);
    for(auto*w:{flat.get(),up.get(),down.get(),legacy.get()})nyc_world_reset_drive(w,0);
    for(int i=0;i<120;++i){
        for(auto*w:{flat.get(),up.get(),down.get(),legacy.get()})
            nyc_world_drive_surface(w,0,.5,0,0,0,dt);
    }
    const auto u=nyc_world_drive_stats(up.get()),d=nyc_world_drive_stats(down.get()),f=nyc_world_drive_stats(flat.get()),l=nyc_world_drive_stats(legacy.get());
    assert(u.ready&&d.ready&&f.ready&&l.ready);
    assert(u.speed>0&&u.speed<f.speed&&f.speed<d.speed);
    near(f.speed,l.speed,1e-8);
    near(nyc_world_stats(flat.get()).z,nyc_world_stats(legacy.get()).z,1e-8);
    near(u.groundY,height(Terrain::up,nyc_world_stats(up.get()).x,nyc_world_stats(up.get()).z));
    double load=0;
    for(unsigned k=0;k<4;++k){
        const auto force=nyc_world_drive_wheel_force(up.get(),k);
        assert(force.load>0&&force.utilization<=1.000001);
        load+=force.load;
    }
    near(load,9.81/std::sqrt(1+.12*.12));
    for(int i=0;i<300;++i)for(auto*w:{up.get(),down.get()})
        nyc_world_drive_surface(w,0,0,1,0,0,dt);
    assert(nyc_world_drive_stats(up.get()).speed==0&&nyc_world_drive_stats(down.get()).speed==0);
    const auto held=nyc_world_stats(down.get());
    for(int i=0;i<60;++i)nyc_world_drive_surface(down.get(),0,0,0,0,0,dt);
    near(nyc_world_stats(down.get()).z,held.z,1e-9);
    for(int i=0;i<90;++i)nyc_world_drive_surface(up.get(),0,.5,0,1,0,dt);
    assert(nyc_world_drive_stats(up.get()).speed<0);
    std::cout<<"V15 virtual sedan surveyed grade, normal load, braking and legacy parity PASS\n";
}
void compareTwoWheel(){
    for(uint32_t motor=0;motor<=1;++motor){
        auto up=district(Terrain::up),flat=district(Terrain::flat),down=district(Terrain::down),legacy=district(Terrain::legacy);
        for(auto*w:{up.get(),flat.get(),down.get(),legacy.get()})nyc_world_reset_ride(w,0);
        for(int i=0;i<120;++i)for(auto*w:{up.get(),flat.get(),down.get(),legacy.get()})
            nyc_world_ride_step(w,0,.5,motor,dt);
        const auto u=nyc_world_ride_stats(up.get()),f=nyc_world_ride_stats(flat.get()),d=nyc_world_ride_stats(down.get()),l=nyc_world_ride_stats(legacy.get());
        assert(u.ready&&f.ready&&d.ready&&l.ready);
        assert(u.speed>0&&u.speed<f.speed&&f.speed<d.speed);
        near(f.speed,l.speed,1e-8);
        for(int i=0;i<300;++i)for(auto*w:{up.get(),down.get()})nyc_world_ride_step(w,0,-1,motor,dt);
        assert(nyc_world_ride_stats(up.get()).speed==0&&nyc_world_ride_stats(down.get()).speed==0);
        const auto held=nyc_world_stats(down.get());
        for(int i=0;i<60;++i)nyc_world_ride_step(down.get(),0,0,motor,dt);
        near(nyc_world_stats(down.get()).z,held.z,1e-9);
        std::cout<<"V15 virtual "<<(motor?"motorcycle":"bicycle")<<" surveyed grade, brake and legacy parity PASS\n";
    }
}
}
int main(){
    supportContract();
    compareSedans();
    compareTwoWheel();
    std::cout<<"V15 shared road support native regression PASS\n";
}
