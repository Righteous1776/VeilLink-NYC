#include "../../Engine/Native/Interop/NYCNativeCore.h"
#include "../../Engine/Native/World/NYCV15RoadFleet.h"
#include <array>
#include <cassert>
#include <cmath>
#include <iostream>
#include <memory>
namespace {
using W=std::unique_ptr<NYCWorld,decltype(&nyc_world_destroy)>;
constexpr double dt=1.0/60.0;
W fixture(const NYCObstacle* obstacle=nullptr,double grade=0){
    W w(nyc_world_create(),nyc_world_destroy);
    assert(w&&nyc_world_restore_observer(w.get(),16,16));
    for(int x=-1;x<=1;++x)for(int z=-10;z<=2;++z){
        const float a=float(x*64),b=float(z*64),c=a+64,d=b+64;
        auto y=[&](float v){return float(-v*grade);};
        std::array<NYCGroundTriangle,2> ground{{
            {a,y(b),b,c,y(d),d,c,y(b),b},
            {a,y(b),b,a,y(d),d,c,y(d),d}
        }};
        assert(nyc_world_set_surveyed_physics_cell(w.get(),x,z,obstacle,obstacle?1:0,ground.data(),2));
    }
    nyc_world_reset_drive(w.get(),0);
    return w;
}
void step(NYCWorld*w,int count,double steer,double gas,double brake=0,double wet=0){
    for(int i=0;i<count;++i)nyc_world_drive_surface(w,steer,gas,brake,0,wet,dt);
}
}
int main(){
    for(uint32_t id=0;id<6;++id){
        NYCRoadDriveProfile p{};
        assert(nyc_road_drive_profile(id,&p)&&p.id==id&&p.mass>0);
        assert(nyc15fleet::get(id).valid());
        auto w=fixture();
        assert(nyc_world_drive_family(w.get())==NYC_FLEET_SEDAN);
        assert(nyc_world_select_drive_family(w.get(),id,0)==NYC_DRIVE_CLEAR);
        assert(nyc_world_drive_family(w.get())==NYC_FLEET_SEDAN);
        assert(nyc_world_select_drive_family(w.get(),id,1)==NYC_DRIVE_CLEAR);
        assert(nyc_world_drive_family(w.get())==id);
        step(w.get(),120,0,1);
        const auto before=nyc_world_drive_stats(w.get());
        assert(before.ready&&before.speed>5&&before.speed<=p.forwardLimit);
        assert(nyc_world_select_drive_family(w.get(),(id+1)%6,1)==NYC_DRIVE_COLLISION);
        assert(nyc_world_drive_family(w.get())==id);
        step(w.get(),30,.5,.2);
        const auto turn=nyc_world_drive_dynamics(w.get());
        assert(turn.steering>0&&turn.steering<=p.steeringLimit);
        assert(turn.contacts==15);
        step(w.get(),480,0,0,1);
        assert(std::abs(nyc_world_drive_stats(w.get()).speed)<.001);
        assert(nyc_world_select_drive_family(w.get(),NYC_FLEET_SEDAN,1)==NYC_DRIVE_CLEAR);
        std::cout<<"V15_FLEET_GAME_PROFILE "<<id<<" ready, motion, contacts, stop and selection PASS\n";
    }
    auto w=fixture();
    NYCRoadDriveProfile invalid{};
    assert(!nyc_road_drive_profile(99,&invalid)&&!nyc_road_drive_profile(0,nullptr));
    assert(nyc_world_select_drive_family(w.get(),99,1)==NYC_DRIVE_COLLISION);
    nyc_world_remove_physics_cell(w.get(),0,0);
    assert(nyc_world_select_drive_family(w.get(),NYC_FLEET_PICKUP,1)==NYC_DRIVE_WAITING);
    assert(nyc_world_drive_family(w.get())==NYC_FLEET_SEDAN);
    // Wall just beyond the sedan's narrower body but within pickup body.
    const NYCObstacle wall{17.17f,16,.04f,1,0};
    auto narrow=fixture(&wall);
    assert(nyc_world_select_drive_family(narrow.get(),NYC_FLEET_SEDAN,1)==NYC_DRIVE_CLEAR);
    assert(nyc_world_select_drive_family(narrow.get(),NYC_FLEET_PICKUP,1)==NYC_DRIVE_COLLISION);
    assert(nyc_world_drive_family(narrow.get())==NYC_FLEET_SEDAN);
    auto gt=fixture(),sedan=fixture();
    assert(nyc_world_select_drive_family(gt.get(),NYC_FLEET_GT,1)==NYC_DRIVE_CLEAR);
    step(gt.get(),90,0,.6);step(sedan.get(),90,0,.6);
    assert(nyc_world_drive_stats(gt.get()).speed>nyc_world_drive_stats(sedan.get()).speed);
    // A nondefault family cannot masquerade as a legacy saved sedan.
    NYCPlayerMotion legacy{};legacy.mode=1;
    assert(nyc_world_restore_motion(gt.get(),&legacy,0)==NYC_DRIVE_COLLISION);
    assert(nyc_world_restore_observer(gt.get(),16,16));
    assert(nyc_world_drive_family(gt.get())==NYC_FLEET_SEDAN);
    // A nearby entry probe must not teleport or change the active family.
    for(const uint32_t family:{uint32_t(NYC_FLEET_GT),uint32_t(NYC_FLEET_FORMULA)}){
        auto car=fixture();
        auto pos=nyc_world_stats(car.get());
        assert(nyc_world_enter_drive_family(car.get(),family,pos.x+2,pos.z,.4,0)==NYC_DRIVE_CLEAR);
        assert(nyc_world_drive_family(car.get())==NYC_FLEET_SEDAN);
        assert(nyc_world_stats(car.get()).x==pos.x);
        assert(nyc_world_enter_drive_family(car.get(),family,pos.x+2,pos.z,.4,1)==NYC_DRIVE_COLLISION);
        assert(nyc_world_park_transfer(car.get(),pos.x+2,pos.z,.35,0,1)==NYC_DRIVE_CLEAR);
        assert(nyc_world_enter_drive_family(car.get(),family,pos.x+2,pos.z,.4,1)==NYC_DRIVE_CLEAR);
        assert(nyc_world_drive_family(car.get())==family);
        assert(std::abs(nyc_world_drive_stats(car.get()).heading-.4)<1e-9);
        step(car.get(),90,0,.3);
        assert(!nyc_world_leave_drive_family(car.get()));
        step(car.get(),480,0,0,1);
        assert(nyc_world_leave_drive_family(car.get()));
        assert(nyc_world_drive_family(car.get())==NYC_FLEET_SEDAN);
        const auto stopped=nyc_world_stats(car.get());
        assert(nyc_world_enter_drive_family(car.get(),family,stopped.x,stopped.z,.4,0)==NYC_DRIVE_CLEAR);
        NYCDynamicCircle blocker{float(stopped.x),float(stopped.z),.35f};
        assert(nyc_world_set_dynamic(car.get(),&blocker,1));
        assert(nyc_world_enter_drive_family(car.get(),family,stopped.x,stopped.z,.4,1)==NYC_DRIVE_COLLISION);
        assert(nyc_world_drive_family(car.get())==NYC_FLEET_SEDAN);
        assert(nyc_world_set_dynamic(car.get(),nullptr,0));
        assert(nyc_world_enter_drive_family(car.get(),family,stopped.x,stopped.z,.4,1)==NYC_DRIVE_CLEAR);
        assert(nyc_world_drive_family(car.get())==family);
    }
    std::cout<<"V15_FLEET_PLAYER_ENTRY PASS two source-qualified families; probe, transfer, exit, occupancy and re-entry\n";
    std::cout<<"V15_FLEET_GATE PASS\n";
}
