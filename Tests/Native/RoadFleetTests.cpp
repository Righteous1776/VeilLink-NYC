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
    // Same-build save/restore for each qualified authored family. The
    // destination is a fresh world with its observer already restored.
    for(uint32_t family=NYC_FLEET_GT;family<=NYC_FLEET_FORMULA;++family){
        auto origin=fixture(),target=fixture();
        assert(nyc_world_select_drive_family(origin.get(),family,1)==NYC_DRIVE_CLEAR);
        step(origin.get(),90,0,.6);
        step(origin.get(),20,.3,.2);
        const auto pos=nyc_world_stats(origin.get());
        const auto drive=nyc_world_drive_stats(origin.get());
        const auto dyn=nyc_world_capture_drive_continuation(origin.get());
        assert(nyc_world_restore_observer(target.get(),pos.x,pos.z));
        // Observer restore clears cell installation; use the fixture
        // again and position a test checkpoint at its known resident anchor.
        target=fixture();
        NYCPlayerMotion motion{};motion.mode=1;motion.heading=drive.heading;motion.speed=drive.speed;
        const auto before=nyc_world_stats(target.get());
        assert(nyc_world_restore_road_family(target.get(),family,2,&motion,&dyn,1)==NYC_DRIVE_COLLISION);
        assert(nyc_world_restore_road_family(target.get(),family,1,&motion,&dyn,0)==NYC_DRIVE_CLEAR);
        assert(nyc_world_drive_family(target.get())==0);
        auto invalid=dyn;invalid.steering=1;
        assert(nyc_world_restore_road_family(target.get(),family,1,&motion,&invalid,1)==NYC_DRIVE_COLLISION);
        assert(nyc_world_drive_family(target.get())==0);
        NYCDynamicCircle blocker{float(before.x),float(before.z),.35f};
        assert(nyc_world_set_dynamic(target.get(),&blocker,1));
        assert(nyc_world_restore_road_family(target.get(),family,1,&motion,&dyn,1)==NYC_DRIVE_COLLISION);
        assert(nyc_world_drive_family(target.get())==0);
        assert(nyc_world_set_dynamic(target.get(),nullptr,0));
        assert(nyc_world_restore_road_family(target.get(),family,1,&motion,&dyn,1)==NYC_DRIVE_CLEAR);
        assert(nyc_world_drive_family(target.get())==family);
        const auto restored=nyc_world_drive_stats(target.get());
        assert(std::abs(restored.speed-drive.speed)<1e-9 && std::abs(restored.heading-drive.heading)<1e-9);
        const auto state=nyc_world_capture_drive_continuation(target.get());
        assert(std::abs(state.steering-dyn.steering)<1e-9&&std::abs(state.wheel-dyn.wheel)<1e-9);
        assert(nyc_world_stats(target.get()).x==before.x&&nyc_world_stats(target.get()).z==before.z);
        step(target.get(),1,0,0);
        assert(nyc_world_drive_family(target.get())==family);
    }
    std::cout<<"V15 ROAD FAMILY CHECKPOINT PASS four native families, atomic probe/reject/commit\n";
    // Shared oriented footprint: six family profiles, exact side/nose
    // clearance, rotation, non-mutating placement, forward/reverse contacts.
    for(uint32_t family=0;family<6;++family){
        const auto& p=nyc15fleet::get(family);
        constexpr double radius=.35, margin=.1, pi=3.141592653589793;
        for(double heading:{0.0,pi/2,pi,-pi/2,.71}){
            const double forwardX=std::sin(heading),forwardZ=-std::cos(heading);
            const double sideX=std::cos(heading),sideZ=std::sin(heading);
            for(double sign:{-1.0,1.0}){
                const double nose=p.halfZ+radius+margin;
                const double side=p.halfX+radius+margin;
                assert(std::abs(p.circleGap(16,16,heading,16+sign*forwardX*nose,
                    16+sign*forwardZ*nose,radius)-margin)<1e-9);
                assert(std::abs(p.circleGap(16,16,heading,16+sign*sideX*side,
                    16+sign*sideZ*side,radius)-margin)<1e-9);
                assert(p.circleGap(16,16,heading,16+sign*forwardX*p.halfZ,
                    16+sign*forwardZ*p.halfZ,radius)<0);
                assert(p.circleGap(16,16,heading,16+sign*sideX*p.halfX,
                    16+sign*sideZ*p.halfX,radius)<0);
            }
            // A circle can be within the broad enclosing disc but clear
            // of the actual body; entry must not reject this side clearance.
            auto clear=fixture();
            NYCDynamicCircle beside{float(16+sideX*(p.halfX+radius+margin)),
                                    float(16+sideZ*(p.halfX+radius+margin)),float(radius)};
            assert(nyc_world_set_dynamic(clear.get(),&beside,1));
            assert(nyc_world_enter_drive_family(clear.get(),family,16,16,heading,0)==NYC_DRIVE_CLEAR);
            assert(nyc_world_drive_family(clear.get())==NYC_FLEET_SEDAN);
            assert(nyc_world_stats(clear.get()).x==16&&nyc_world_stats(clear.get()).z==16);
            NYCDynamicCircle touching{float(16+forwardX*p.halfZ),
                                      float(16+forwardZ*p.halfZ),float(radius)};
            assert(nyc_world_set_dynamic(clear.get(),&touching,1));
            assert(nyc_world_enter_drive_family(clear.get(),family,16,16,heading,1)==NYC_DRIVE_COLLISION);
            assert(nyc_world_drive_family(clear.get())==NYC_FLEET_SEDAN);
        }
        for(uint32_t reverse:{0u,1u}){
            auto car=fixture();
            assert(nyc_world_select_drive_family(car.get(),family,1)==NYC_DRIVE_CLEAR);
            const double obstacleZ=reverse?22:10;
            const NYCDynamicCircle obstacle{16,float(obstacleZ),float(radius)};
            assert(nyc_world_set_dynamic(car.get(),&obstacle,1));
            for(int i=0;i<360;++i)nyc_world_drive_surface(car.get(),0,1,0,reverse,0,dt);
            const auto stop=nyc_world_stats(car.get());
            const auto drive=nyc_world_drive_stats(car.get());
            const double expected=reverse?obstacleZ-p.halfZ-radius:obstacleZ+p.halfZ+radius;
            assert(std::abs(stop.x-16)<1e-6);
            assert(std::abs(stop.z-expected)<.25);
            assert(p.circleGap(stop.x,stop.z,drive.heading,16,obstacleZ,radius)>=-1e-6);
            assert(drive.blocked==NYC_DRIVE_COLLISION&&std::abs(drive.speed)<1e-9);
            // The opposite gear can always depart from a clear contact
            // boundary, without dropping collision or streaming checks.
            for(int i=0;i<60;++i)nyc_world_drive_surface(car.get(),0,.6,0,1-reverse,0,dt);
            const auto departed=nyc_world_stats(car.get());
            assert(reverse?departed.z<stop.z-.2:departed.z>stop.z+.2);
        }
        std::cout<<"V15_FLEET_CIRCLE_CONTACT "<<family<<" PASS\n";
    }
    std::cout<<"V15_FLEET_GATE PASS\n";
}
