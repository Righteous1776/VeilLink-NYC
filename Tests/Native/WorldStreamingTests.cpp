#include "../../Engine/Native/Interop/NYCNativeCore.h"
#include <cassert>
#include <array>
#include <cmath>
#include <limits>
#include <set>
#include <utility>
#include <iostream>
#include <vector>
int main(){
    auto*w=nyc_world_create();assert(w);
    assert(nyc_world_stats(w).count==0);
    nyc_world_step(w,0,0,1.0/60);
    assert(nyc_world_stats(w).count==4);
    for(int i=0;i<30;i++)nyc_world_step(w,0,0,1.0/60);
    auto s=nyc_world_stats(w);assert(s.count==25&&s.active==9&&s.pending==0);
    for(int i=0;i<1200;i++){
        nyc_world_step(w,1,0,1.0/60);
        s=nyc_world_stats(w);assert(s.count<=64&&s.active<=9);
        NYCTile tiles[64];auto n=nyc_world_copy_tiles(w,tiles,64);assert(n==s.count);
        std::set<std::pair<int,int>> ids;
        for(unsigned j=0;j<n;j++)assert(ids.emplace(tiles[j].x,tiles[j].z).second);
    }
    assert(s.x>800&&s.evicted>0);
    for(int i=0;i<1800;i++)nyc_world_step(w,-1,0,1.0/60);
    s=nyc_world_stats(w);assert(s.x<0&&s.evicted>0);
    auto tick=s.tick;nyc_world_step(w,0,0,std::numeric_limits<double>::quiet_NaN());assert(nyc_world_stats(w).tick==tick);
    nyc_world_step(w,std::numeric_limits<double>::infinity(),0,1.0/60);assert(std::isfinite(nyc_world_stats(w).x));
    nyc_world_trim(w);for(int i=0;i<10;i++)nyc_world_step(w,0,0,1.0/60);
    assert(nyc_world_stats(w).count==9);
    nyc_world_set_pressure(w,1);for(int i=0;i<10;i++)nyc_world_step(w,0,0,1.0/60);
    assert(nyc_world_stats(w).count==25);
    nyc_world_set_pressure(w,0);for(int i=0;i<10;i++)nyc_world_step(w,1,0,1.0/60);
    assert(nyc_world_stats(w).count>=25 && nyc_world_stats(w).count<=64);
    std::cout<<"V8 pressure mode recovery PASS\\n";
    NYCTile one{};assert(nyc_world_copy_tiles(w,&one,1)==1);
    assert(nyc_world_copy_tiles(w,nullptr,1)==0);
    assert(!nyc_world_restore_observer(w,std::numeric_limits<double>::quiet_NaN(),0));
    assert(!nyc_world_restore_observer(w,1000001,0));
    assert(nyc_world_restore_observer(w,-128.5,320.25));
    auto restored=nyc_world_stats(w);
    assert(restored.x==-128.5&&restored.z==320.25&&restored.vx==0&&restored.vz==0&&restored.tick==0);
    for(int i=0;i<30;i++)nyc_world_step(w,0,0,1.0/60);
    NYCTile restoredTiles[64];auto restoredCount=nyc_world_copy_tiles(w,restoredTiles,64);
    for(unsigned i=0;i<restoredCount;++i)assert(std::abs(restoredTiles[i].x+3)<=2&&std::abs(restoredTiles[i].z-5)<=2);
    assert(nyc_world_probe_drive(w,-128.5,320.25).blocked==NYC_DRIVE_WAITING);
    nyc_world_destroy(w);nyc_world_destroy(nullptr);
    std::cout<<"V8 observer restore: validated coordinates, reset motion and physics, replan PASS\n";
    auto*car=nyc_world_create();assert(car);
    nyc_world_drive_step(car,0,1,1.0/60);
    assert(nyc_world_drive_stats(car).blocked==NYC_DRIVE_WAITING);
    auto tileGround=[](int x,int z){
        float a=float(x*64),b=float(z*64);
        return std::array<NYCGroundTriangle,2>{{{a,0,b,a+64,0,b,a+64,0,b+64},{a,0,b,a+64,0,b+64,a,0,b+64}}};
    };
    // Worker-owned staging cells are invisible to the live world until
    // all keys are validated and the map nodes transfer at the render owner.
    {
        auto*live=nyc_world_create();auto*stage=nyc_world_create();assert(live&&stage);
        assert(nyc_world_restore_observer(live,32,32));
        // Legacy fixture triangles have the opposite winding. Surveyed
        // installation requires upward normals, so reverse the second
        // and third vertices before installing these three test cells.
        auto surveyed=[&](int x,int z){
            auto tris=tileGround(x,z);
            for(auto&t:tris){
                std::swap(t.bx,t.cx);std::swap(t.by,t.cy);std::swap(t.bz,t.cz);
            }
            return tris;
        };
        auto g0=surveyed(0,0),g1=surveyed(1,0),g2=surveyed(2,0);
        assert(nyc_world_set_complete_physics_cell(live,0,0,nullptr,0,g0.data(),2,nullptr,0,1));
        assert(nyc_world_set_complete_physics_cell(stage,1,0,nullptr,0,g1.data(),2,nullptr,0,1));
        assert(nyc_world_set_complete_physics_cell(stage,2,0,nullptr,0,g2.data(),2,nullptr,0,1));
        const auto before=nyc_world_physics_memory(stage,1,0);
        const int32_t missing[]={1,0,3,0},duplicate[]={1,0,1,0},existing[]={1,0,0,0};
        assert(!nyc_world_transfer_surveyed_cells(live,stage,missing,2));
        assert(!nyc_world_transfer_surveyed_cells(live,stage,duplicate,2));
        assert(!nyc_world_transfer_surveyed_cells(live,stage,existing,2));
        assert(!nyc_world_transfer_surveyed_cells(stage,stage,missing,1));
        assert(!nyc_world_transfer_surveyed_cells(live,stage,nullptr,1));
        assert(!nyc_world_transfer_surveyed_cells(live,stage,missing,0));
        assert(!nyc_world_transfer_surveyed_cells(live,stage,missing,10));
        assert(!nyc_world_physics_memory(live,1,0).present&&nyc_world_physics_memory(stage,1,0).present);
        auto g3=surveyed(3,0);
        assert(nyc_world_set_surveyed_physics_cell(stage,3,0,nullptr,0,g3.data(),2));
        assert(!nyc_world_transfer_surveyed_cells(live,stage,missing,2));
        assert(nyc_world_physics_memory(stage,1,0).present);
        const int32_t valid[]={1,0,2,0};
        assert(nyc_world_transfer_surveyed_cells(live,stage,valid,2));
        const auto after=nyc_world_physics_memory(live,1,0);
        assert(after.present&&before.groundBytes==after.groundBytes&&before.binBytes==after.binBytes);
        assert(!nyc_world_physics_memory(stage,1,0).present&&!nyc_world_physics_memory(stage,2,0).present);
        nyc_world_destroy(stage);
        double y=0;assert(nyc_world_actor_ground(live,96,32,&y)==2);
        assert(nyc_world_stats(live).x==32&&nyc_world_stats(live).z==32);
        nyc_world_reset_walk(live,0);
        for(int i=0;i<1100;++i)nyc_world_walk_step(live,1,0,1.0/60);
        assert(nyc_world_stats(live).x>96);
        nyc_world_remove_physics_cell(live,0,0);
        auto actor=nyc_world_stats(live);
        assert(nyc_world_actor_ground(live,actor.x,actor.z,&y)==2);
        nyc_world_destroy(live);
        std::cout<<"V15 isolated surveyed transfer: preflight atomicity, unchanged capacities, live traversal PASS\n";
    }
    // Static walker probe distinguishes a narrow corridor from a car-width
    // corridor; the native actor itself still performs dynamic checks.
    {
        auto*w=nyc_world_create();assert(w);
        auto g=tileGround(0,0);
        for(auto&t:g){std::swap(t.bx,t.cx);std::swap(t.by,t.cy);std::swap(t.bz,t.cz);}
        const NYCObstacle sides[]={{30.9f,32,.5f,8,0},{33.1f,32,.5f,8,0}};
        assert(nyc_world_set_complete_physics_cell(w,0,0,sides,2,g.data(),2,nullptr,0,1));
        assert(nyc_world_probe_walk(w,32,32).ready);
        assert(!nyc_world_probe_drive(w,32,32).ready);
        assert(!nyc_world_probe_walk(w,30.9,32).ready);
        assert(!nyc_world_probe_walk(w,64,32).ready);
        assert(!nyc_world_probe_walk(w,std::numeric_limits<double>::quiet_NaN(),32).ready);
        assert(nyc_world_stats(w).tick==0);
        nyc_world_destroy(w);
        std::cout<<"V15 distinct pedestrian static footprint probe PASS\n";
    }
    NYCObstacle wall{0,-12,3,0.1f,0};
    for(int x=-1;x<=0;++x)for(int z=-1;z<=0;++z){
        auto g=tileGround(x,z);
        assert(nyc_world_set_physics_cell(car,x,z,&wall,1,g.data(),2));
    }
    for(int i=0;i<600;++i)nyc_world_drive_step(car,0,1,1.0/60);
    auto cs=nyc_world_stats(car);auto ds=nyc_world_drive_stats(car);
    // Full 2.25 m sedan nose plus the wall's .1 m half-depth.
    assert(cs.z < -9.55 && cs.z >= -9.650001 && ds.blocked==NYC_DRIVE_COLLISION && ds.speed==0);
    for(int i=0;i<100;++i)nyc_world_drive_step(car,0,-1,1.0/60);
    assert(nyc_world_stats(car).z>cs.z);
    nyc_world_remove_physics_cell(car,0,-1);
    auto before=nyc_world_stats(car);
    nyc_world_drive_step(car,0,1,1.0/60);
    assert(nyc_world_drive_stats(car).blocked==NYC_DRIVE_WAITING && nyc_world_stats(car).z==before.z);
    assert(!nyc_world_set_physics_cell(car,0,0,nullptr,1,nullptr,0));
    auto*empty=nyc_world_create();assert(empty);
    for(int x=-1;x<=0;++x)for(int z=-1;z<=0;++z)assert(nyc_world_set_physics_cell(empty,x,z,nullptr,0,nullptr,0));
    nyc_world_drive_step(empty,0,1,1.0/60);
    assert(nyc_world_drive_stats(empty).blocked==NYC_DRIVE_NO_GROUND);
    nyc_world_destroy(empty);nyc_world_destroy(car);
    std::cout<<"V8 driving: readiness, swept obstacle, reverse, eviction, missing ground PASS\\n";
    // Surveyed domain: explicitly admit an uphill plane at a nonzero datum.
    // Legacy admission remains flat-only and cannot accidentally accept elevated structures.
    {
    auto slopeGround=[](int x,int z){
        float a=float(x*64),b=float(z*64);
        auto h=[](float q){return 20.0f-q*.125f;};
        return std::array<NYCGroundTriangle,2>{{{a,h(b),b,a+64,h(b+64),b+64,a+64,h(b),b},{a,h(b),b,a,h(b+64),b+64,a+64,h(b+64),b+64}}};
    };
    auto*hill=nyc_world_create();assert(hill);
    for(int x=-1;x<=1;++x)for(int z=-2;z<=1;++z){
        auto g=slopeGround(x,z);
        assert(nyc_world_set_surveyed_physics_cell(hill,x,z,nullptr,0,g.data(),2));
    }
    assert(nyc_world_probe_drive(hill,0,0).ready);
    assert(std::abs(nyc_world_probe_drive(hill,0,-16).groundY-22)<1e-6);
    assert(std::abs(nyc_world_probe_drive(hill,0,16).groundY-18)<1e-6);
    auto badGround=slopeGround(0,0);badGround[0].ax=-1;
    assert(!nyc_world_set_surveyed_physics_cell(hill,0,0,nullptr,0,badGround.data(),2));
    assert(std::abs(nyc_world_probe_drive(hill,0,0).groundY-20)<1e-6);
    auto oldGround=slopeGround(1,1);
    assert(nyc_world_set_physics_cell(hill,1,1,nullptr,0,oldGround.data(),2));
    assert(nyc_world_probe_drive(hill,80,80).blocked==NYC_DRIVE_NO_GROUND);
    nyc_world_reset_walk(hill,0);
    for(int i=0;i<180;++i)nyc_world_walk_step(hill,0,-1,1.0/60);
    auto hs=nyc_world_stats(hill);auto ws=nyc_world_walk_stats(hill);
    assert(hs.z<-8&&ws.ready&&ws.groundY>21);
    assert(std::abs(ws.groundY-(20-hs.z*.125))<1e-5);
    for(int i=0;i<180;++i)nyc_world_walk_step(hill,0,1,1.0/60);
    assert(nyc_world_walk_stats(hill).groundY<ws.groundY-1);
    nyc_world_reset_drive(hill,0);
    for(int i=0;i<120;++i)nyc_world_drive_surface(hill,0,.5,0,0,0,1.0/60);
    auto sd=nyc_world_drive_stats(hill);auto ss=nyc_world_stats(hill);
    assert(sd.ready&&ss.z< -2&&std::abs(sd.groundY-(20-ss.z*.125))<1e-5);
    assert(nyc_world_drive_dynamics(hill).contacts==15);
    // Dense surveyed cell: 32768 half-metre triangles, above legacy cap.
    // Height queries at bin boundaries must agree with the analytic slope.
    std::vector<NYCGroundTriangle> dense;dense.reserve(32768);
    for(int j=0;j<128;++j)for(int i=0;i<128;++i){
        float x=i*.5f,z=j*.5f,X=x+.5f,Z=z+.5f;
        auto h=[](float q){return 20.f-q*.125f;};
        dense.push_back({x,h(z),z,X,h(Z),Z,X,h(z),z});
        dense.push_back({x,h(z),z,x,h(Z),Z,X,h(Z),Z});
    }
    assert(!nyc_world_set_physics_cell(hill,0,0,nullptr,0,dense.data(),uint32_t(dense.size())));
    assert(nyc_world_set_surveyed_physics_cell(hill,0,0,nullptr,0,dense.data(),uint32_t(dense.size())));
    for(int i=1;i<8;++i)for(int j=1;j<8;++j)for(double delta:{-.0001,0.,.0001}){
        auto q=nyc_world_probe_drive(hill,i*8+delta,j*8+delta);
        assert(q.ready&&std::abs(q.groundY-(20-(j*8+delta)*.125))<1e-5);
    }
    // Overloaded bin is rejected atomically; prior ground stays resident.
    std::vector<NYCGroundTriangle> overloaded(8193,dense.front());
    assert(!nyc_world_set_surveyed_physics_cell(hill,0,0,nullptr,0,overloaded.data(),uint32_t(overloaded.size())));
    assert(nyc_world_probe_drive(hill,32,32).ready);
    // Presentation samples are read-only and do not require adjacent collision
    // cells or a car-sized free footprint. Invalid/missing preserves output.
    double actorY=999;
    assert(nyc_world_has_surveyed_ground(hill)==1);
    assert(nyc_world_actor_ground(hill,32,32,&actorY)==NYC_ACTOR_GROUND_SURVEYED&&std::abs(actorY-16)<1e-6);
    assert(nyc_world_actor_ground(hill,80,80,&actorY)==NYC_ACTOR_GROUND_LEGACY&&actorY==0);
    actorY=999;
    assert(nyc_world_actor_ground(hill,1000,1000,&actorY)==NYC_ACTOR_GROUND_UNKNOWN&&actorY==999);
    assert(nyc_world_actor_ground(hill,NAN,0,&actorY)==NYC_ACTOR_GROUND_UNKNOWN&&actorY==999);
    assert(nyc_world_actor_ground(hill,0,0,nullptr)==NYC_ACTOR_GROUND_UNKNOWN);
    assert(nyc_world_set_surveyed_physics_cell(hill,2,2,nullptr,0,nullptr,0));
    assert(nyc_world_actor_ground(hill,130,130,&actorY)==NYC_ACTOR_GROUND_UNKNOWN&&actorY==999);
    // Complete replacement must preserve the old cell on invalid air/ground.
    const NYCAirObstacle roof{32,32,3,3,0,30,35};
    assert(nyc_world_set_complete_physics_cell(hill,0,0,nullptr,0,dense.data(),uint32_t(dense.size()),&roof,1,1));
    assert(nyc_world_roof_cover(hill,32,32,16)==1);
    auto invalidRoof=roof;invalidRoof.minY=40;
    assert(!nyc_world_set_complete_physics_cell(hill,0,0,nullptr,0,dense.data(),uint32_t(dense.size()),&invalidRoof,1,1));
    assert(nyc_world_roof_cover(hill,32,32,16)==1);
    assert(nyc_world_actor_ground(hill,32,32,&actorY)==NYC_ACTOR_GROUND_SURVEYED&&std::abs(actorY-16)<1e-6);
    assert(!nyc_world_set_complete_physics_cell(hill,0,0,nullptr,0,badGround.data(),2,nullptr,0,1));
    assert(nyc_world_roof_cover(hill,32,32,16)==1);
    assert(!nyc_world_set_complete_physics_cell(hill,0,0,nullptr,0,dense.data(),uint32_t(dense.size()),nullptr,0,2));
    assert(nyc_world_set_complete_physics_cell(hill,0,0,nullptr,0,dense.data(),uint32_t(dense.size()),nullptr,0,1));
    assert(nyc_world_roof_cover(hill,32,32,16)==0);
    nyc_world_destroy(hill);
    assert(nyc_world_has_surveyed_ground(nullptr)==0);
    std::cout<<"V15 complete cell atomic ground/air replacement PASS\n";
    std::cout<<"V15 surveyed actor contact height, legacy isolation and missing coverage PASS\n";
    std::cout<<"V15 surveyed ground: legacy isolation, atomic invalid rejection, walking and driving elevation PASS\\n";
    }
    // Two moving NPC envelopes sandwich a stopped sedan. Holding a drive
    // command must permit bounded separating contact correction, never
    // disable collision checks or require resetting the world.
    auto*trapped=nyc_world_create();assert(trapped);
    for(int x=-1;x<=0;++x)for(int z=-1;z<=0;++z){
        auto g=tileGround(x,z);
        assert(nyc_world_set_physics_cell(trapped,x,z,nullptr,0,g.data(),2));
    }
    NYCDynamicCircle pair[2]={{0,-2,1},{0,2,1}};
    assert(nyc_world_set_dynamic(trapped,pair,2));
    for(int i=0;i<30;++i)nyc_world_drive_controls(trapped,0,0,0,0,1.0/60);
    assert(nyc_world_stats(trapped).x==0&&nyc_world_stats(trapped).z==0);
    for(int i=0;i<120;++i)nyc_world_drive_controls(trapped,0,1,0,0,1.0/60);
    auto escaped=nyc_world_stats(trapped);
    assert(std::abs(escaped.x)>0.1&&std::abs(escaped.x)<=3.0);
    assert(std::hypot(escaped.x,escaped.z+2)>=2&&std::hypot(escaped.x,escaped.z-2)>=2);
    // Missing neighboring collision cells still prohibit any movement.
    nyc_world_remove_physics_cell(trapped,-1,0);
    nyc_world_remove_physics_cell(trapped,0,0);
    auto frozen=nyc_world_stats(trapped);
    nyc_world_drive_controls(trapped,0,1,0,0,1.0/60);
    assert(nyc_world_stats(trapped).x==frozen.x&&nyc_world_stats(trapped).z==frozen.z);
    nyc_world_destroy(trapped);
    // The actual NPC body is narrow across its sides, long front to back.
    // An adjacent sedan must not be stopped by the old enclosing circle.
    auto*precise=nyc_world_create();assert(precise);
    for(int x=-1;x<=0;++x)for(int z=-1;z<=0;++z){
        auto g=tileGround(x,z);assert(nyc_world_set_physics_cell(precise,x,z,nullptr,0,g.data(),2));
    }
    NYCDynamicCircle broad{2.5f,-5,2.2f};
    NYCObstacle body{2.5f,-5,1.04f,2.25f,0};
    assert(nyc_world_set_dynamic(precise,&broad,1));
    auto invalidBody=body;invalidBody.x+=1;
    assert(!nyc_world_set_dynamic_vehicles(precise,&invalidBody,1));
    assert(nyc_world_set_dynamic_vehicles(precise,&body,1));
    for(int i=0;i<150;++i)nyc_world_drive_controls(precise,0,1,0,0,1.0/60);
    assert(nyc_world_stats(precise).z<-8);
    nyc_world_destroy(precise);
    auto*front=nyc_world_create();assert(front);
    for(int x=-1;x<=0;++x)for(int z=-1;z<=0;++z){
        auto g=tileGround(x,z);assert(nyc_world_set_physics_cell(front,x,z,nullptr,0,g.data(),2));
    }
    NYCDynamicCircle frontBroad{0,-8,2.2f};
    NYCObstacle frontBody{0,-8,1.04f,2.25f,0};
    assert(nyc_world_set_dynamic(front,&frontBroad,1));
    assert(nyc_world_set_dynamic_vehicles(front,&frontBody,1));
    for(int i=0;i<180;++i)nyc_world_drive_controls(front,0,1,0,0,1.0/60);
    auto frontStopped=nyc_world_stats(front);
    // Both noses now contribute 2.25 m, instead of a 1.05 m player circle.
    assert(frontStopped.z>=-3.500001&&frontStopped.z<-3.40&&nyc_world_drive_stats(front).blocked==NYC_DRIVE_COLLISION);
    for(int i=0;i<60;++i)nyc_world_drive_controls(front,0,1,0,1,1.0/60);
    assert(nyc_world_stats(front).z>frontStopped.z+.5);
    nyc_world_destroy(front);
    // A perpendicular NPC has its narrow side facing the approaching nose.
    // Changing the target yaw must change contact distance, not its radius.
    auto*crossing=nyc_world_create();assert(crossing);
    for(int x=-1;x<=0;++x)for(int z=-1;z<=0;++z){
        auto g=tileGround(x,z);assert(nyc_world_set_physics_cell(crossing,x,z,nullptr,0,g.data(),2));
    }
    NYCObstacle crossingBody{0,-8,1.04f,2.25f,1.57079632679f};
    assert(nyc_world_set_dynamic(crossing,&frontBroad,1));
    assert(nyc_world_set_dynamic_vehicles(crossing,&crossingBody,1));
    for(int i=0;i<180;++i)nyc_world_drive_controls(crossing,0,1,0,0,1.0/60);
    const auto crossStopped=nyc_world_stats(crossing);
    assert(crossStopped.z>=-4.710001&&crossStopped.z<-4.60);
    assert(nyc_world_drive_stats(crossing).blocked==NYC_DRIVE_COLLISION);
    nyc_world_destroy(crossing);
    std::cout<<"V14 two-body oriented vehicle SAT: side clearance, aligned and perpendicular nose contacts, reverse PASS\n";
    auto*analog=nyc_world_create();assert(analog);
    for(int x=-1;x<=0;++x)for(int z=-1;z<=0;++z){
        auto g=tileGround(x,z);
        assert(nyc_world_set_physics_cell(analog,x,z,nullptr,0,g.data(),2));
    }
    for(int i=0;i<60;++i)nyc_world_drive_controls(analog,0,.6,0,0,1.0/60);
    const double accelerated=nyc_world_drive_stats(analog).speed;
    assert(accelerated>2.9&&accelerated<3.1);
    for(int i=0;i<30;++i)nyc_world_drive_controls(analog,0,0,0,0,1.0/60);
    assert(nyc_world_drive_stats(analog).speed>0&&nyc_world_drive_stats(analog).speed<accelerated);
    for(int i=0;i<120;++i)nyc_world_drive_controls(analog,0,1,1,0,1.0/60);
    assert(nyc_world_drive_stats(analog).speed==0);
    for(int i=0;i<60;++i)nyc_world_drive_controls(analog,0,.6,0,1,1.0/60);
    assert(nyc_world_drive_stats(analog).speed< -2.9);
    for(int i=0;i<120;++i)nyc_world_drive_controls(analog,0,0,1,1,1.0/60);
    assert(nyc_world_drive_stats(analog).speed==0);
    nyc_world_destroy(analog);
    auto*dry=nyc_world_create();auto*wet=nyc_world_create();assert(dry&&wet);
    for(auto*w:{dry,wet})for(int x=-1;x<=0;++x)for(int z=-1;z<=0;++z){
        auto g=tileGround(x,z);assert(nyc_world_set_physics_cell(w,x,z,nullptr,0,g.data(),2));
    }
    for(int i=0;i<120;++i){
        nyc_world_drive_surface(dry,0,1,0,0,0,1.0/60);
        nyc_world_drive_surface(wet,0,1,0,0,1,1.0/60);
    }
    auto pitch=nyc_world_drive_dynamics(dry);
    assert(pitch.contacts==15&&pitch.pitch>0&&pitch.grip>.9&&std::abs(pitch.wheel)>0.01);
    assert(nyc_world_drive_stats(dry).speed>nyc_world_drive_stats(wet).speed);
    // Compare wet/dry braking from equal speed, rather than conflating
    // the stronger dry launch with the subsequent braking measurement.
    NYCPlayerMotion equalBrake{};equalBrake.mode=1;equalBrake.speed=8;
    assert(nyc_world_restore_motion(dry,&equalBrake,1)==NYC_DRIVE_CLEAR);
    assert(nyc_world_restore_motion(wet,&equalBrake,1)==NYC_DRIVE_CLEAR);
    for(int i=0;i<30;++i){
        nyc_world_drive_surface(dry,.6,0,1,0,0,1.0/60);
        nyc_world_drive_surface(wet,.6,0,1,0,1,1.0/60);
    }
    assert(nyc_world_drive_stats(wet).speed>nyc_world_drive_stats(dry).speed);
    double load=0;
    for(unsigned k=0;k<4;++k){
        auto f=nyc_world_drive_wheel_force(wet,k);
        assert(f.load>0&&f.utilization>=0&&f.utilization<=1.000001);
        assert(std::hypot(f.longitudinal,f.lateral)<=.55*f.load+1e-7);
        load+=f.load;
    }
    assert(std::abs(load-9.81)<1e-8);
    assert(nyc_world_drive_wheel_force(wet,4).load==0);
    auto wd=nyc_world_drive_dynamics(wet);
    assert(wd.slip>0&&wd.grip<.6&&wd.steering>0&&std::isfinite(wd.roll));
    const auto savedDynamics=nyc_world_capture_drive_continuation(wet);
    auto invalidDynamics=savedDynamics;invalidDynamics.heave=1;
    assert(!nyc_world_restore_drive_continuation(wet,&invalidDynamics,1));
    assert(nyc_world_capture_drive_continuation(wet).wheel==savedDynamics.wheel);
    nyc_world_reset_drive(wet,0);assert(nyc_world_drive_dynamics(wet).wheel==0);
    assert(nyc_world_restore_drive_continuation(wet,&savedDynamics,0));
    assert(!nyc_world_restore_drive_continuation(wet,&savedDynamics,1));
    nyc_world_drive_surface(wet,0,0,0,0,1,1.0/60);
    assert(nyc_world_restore_drive_continuation(wet,&savedDynamics,1));
    const auto restoredDynamics=nyc_world_capture_drive_continuation(wet);
    assert(restoredDynamics.wheel==savedDynamics.wheel&&restoredDynamics.pitchVelocity==savedDynamics.pitchVelocity&&restoredDynamics.roll==savedDynamics.roll);
    nyc_world_destroy(dry);nyc_world_destroy(wet);
    std::cout<<"V13 dry/wet combined grip, wheel contacts and spring state PASS\n";
    std::cout<<"V13 drive analog controls PASS\n";
    auto*ped=nyc_world_create();assert(ped);
    nyc_world_walk_step(ped,0,-1,1.0/60);
    assert(nyc_world_walk_stats(ped).blocked==NYC_DRIVE_WAITING);
    for(int x=-1;x<=0;++x)for(int z=-1;z<=0;++z){
        auto g=tileGround(x,z);assert(nyc_world_set_physics_cell(ped,x,z,&wall,1,g.data(),2));
    }
    for(int i=0;i<600;++i)nyc_world_walk_step(ped,0,-1,1.0/60);
    auto ps=nyc_world_stats(ped);auto ws=nyc_world_walk_stats(ped);
    assert(ps.z<-11 && ps.z>-11.7 && ws.speed==0 && ws.blocked==NYC_DRIVE_COLLISION);
    assert(ws.distance>11 && ws.distance<12);
    nyc_world_walk_step(ped,0,0,1.0/60);assert(nyc_world_stats(ped).z==ps.z);
    nyc_world_remove_physics_cell(ped,0,-1);
    nyc_world_walk_step(ped,0,1,1.0/60);assert(nyc_world_walk_stats(ped).blocked==NYC_DRIVE_WAITING);
    nyc_world_destroy(ped);
    std::cout<<"V10 pedestrian: readiness, smaller footprint, collision, stop, eviction PASS\n";
    for(unsigned motor=0;motor<2;++motor){
        auto*ride=nyc_world_create();assert(ride);
        nyc_world_ride_step(ride,0,1,motor,1.0/60);
        assert(nyc_world_ride_stats(ride).blocked==NYC_DRIVE_WAITING);
        for(int x=-1;x<=0;++x)for(int z=-1;z<=0;++z){
            auto g=tileGround(x,z);assert(nyc_world_set_physics_cell(ride,x,z,&wall,1,g.data(),2));
        }
        for(int i=0;i<600;++i)nyc_world_ride_step(ride,0,1,motor,1.0/60);
        auto state=nyc_world_ride_stats(ride);auto pos=nyc_world_stats(ride);
        assert(state.blocked==NYC_DRIVE_COLLISION&&state.speed==0&&pos.z<-8&&pos.z>-11.4);
        assert(std::isfinite(state.wheel)&&std::isfinite(state.crank));
        for(int i=0;i<60;++i)nyc_world_ride_step(ride,0,-1,motor,1.0/60);
        assert(nyc_world_stats(ride).z==pos.z);
        nyc_world_destroy(ride);
    }
    std::cout<<"V10 two-wheel: independent clearance, collision, brake, no reverse PASS\n";
    auto*flight=nyc_world_create();assert(flight);
    nyc_world_reset_flight(flight,0);
    nyc_world_flight_step(flight,0,0,1,1.0/60);
    assert(nyc_world_flight_stats(flight).blocked==NYC_DRIVE_WAITING);
    NYCAirObstacle tower{0,-20,3,3,0,0,25};
    for(int x=-1;x<=0;++x)for(int z=-1;z<=0;++z){
        auto g=tileGround(x,z);assert(nyc_world_set_physics_cell(flight,x,z,nullptr,0,g.data(),2));
        assert(nyc_world_set_air_cell(flight,x,z,&tower,1));
    }
    for(int i=0;i<60;++i)nyc_world_flight_step(flight,0,0,1,1.0/60);
    assert(nyc_world_flight_stats(flight).altitude>5);
    for(int i=0;i<180;++i)nyc_world_flight_step(flight,0,1,0,1.0/60);
    assert(nyc_world_flight_stats(flight).blocked==NYC_DRIVE_COLLISION);
    auto stopped=nyc_world_stats(flight);
    for(int i=0;i<180;++i)nyc_world_flight_step(flight,0,0,1,1.0/60);
    assert(nyc_world_flight_stats(flight).altitude>29);
    for(int i=0;i<75;++i)nyc_world_flight_step(flight,0,1,0,1.0/60);
    assert(nyc_world_stats(flight).z<stopped.z-5);
    nyc_world_destroy(flight);
    // Independent translation does not change heading. Opposite input returns
    // to the starting point; a yaw-only command does not move a hovering craft.
    auto*strafe=nyc_world_create();assert(strafe);
    for(int x=-1;x<=0;++x)for(int z=-1;z<=0;++z){
        auto g=tileGround(x,z);assert(nyc_world_set_physics_cell(strafe,x,z,nullptr,0,g.data(),2));
        assert(nyc_world_set_air_cell(strafe,x,z,nullptr,0));
    }
    NYCPlayerMotion hovering{};hovering.mode=5;hovering.altitude=12;
    assert(nyc_world_restore_motion(strafe,&hovering,1)==NYC_DRIVE_CLEAR);
    for(int i=0;i<30;++i)nyc_world_flight_controls(strafe,0,0,1,0,1.0/60);
    auto right=nyc_world_stats(strafe);
    assert(std::abs(right.x-10)<1e-7&&std::abs(right.z)<1e-7&&right.vx>19);
    assert(std::abs(nyc_world_flight_stats(strafe).heading)<1e-9);
    for(int i=0;i<30;++i)nyc_world_flight_controls(strafe,0,0,-1,0,1.0/60);
    assert(std::abs(nyc_world_stats(strafe).x)<1e-7);
    for(int i=0;i<30;++i)nyc_world_flight_controls(strafe,1,0,0,0,1.0/60);
    assert(nyc_world_flight_stats(strafe).heading>0.6&&std::abs(nyc_world_stats(strafe).x)<1e-7);
    nyc_world_remove_physics_cell(strafe,0,0);
    nyc_world_flight_controls(strafe,0,0,1,0,1.0/60);
    assert(nyc_world_flight_stats(strafe).blocked==NYC_DRIVE_WAITING);
    assert(std::abs(nyc_world_stats(strafe).x)<1e-7);
    nyc_world_destroy(strafe);
    std::cout<<"V14 independent lateral/yaw control and readiness PASS\n";
    // Low-altitude dynamic footprint prevents descent or horizontal approach.
    auto*low=nyc_world_create();assert(low);
    for(int x=-1;x<=0;++x)for(int z=-1;z<=0;++z){
        auto g=tileGround(x,z);assert(nyc_world_set_physics_cell(low,x,z,nullptr,0,g.data(),2));
        assert(nyc_world_set_air_cell(low,x,z,nullptr,0));
    }
    NYCDynamicCircle pad{0,0,2};
    assert(nyc_world_set_dynamic(low,&pad,1));
    assert(nyc_world_probe_spawn(low,1,6.5)==NYC_DRIVE_COLLISION);
    NYCPlayerMotion air{};air.mode=5;air.altitude=5;
    assert(nyc_world_restore_motion(low,&air,1)==NYC_DRIVE_CLEAR);
    for(int i=0;i<120;++i)nyc_world_flight_step(low,0,0,-1,1.0/60);
    assert(nyc_world_flight_stats(low).altitude>=4&&nyc_world_flight_stats(low).blocked==NYC_DRIVE_COLLISION);
    assert(nyc_world_set_dynamic(low,nullptr,0));
    for(int i=0;i<120;++i)nyc_world_flight_step(low,0,0,-1,1.0/60);
    assert(nyc_world_flight_stats(low).altitude<=.251);
    air.altitude=2;assert(nyc_world_restore_motion(low,&air,1)==NYC_DRIVE_CLEAR);
    NYCDynamicCircle nearby{0,-12,1};
    assert(nyc_world_set_dynamic(low,&nearby,1));
    for(int i=0;i<120;++i)nyc_world_flight_step(low,0,1,0,1.0/60);
    assert(nyc_world_stats(low).z>=-4.5-1e-8&&nyc_world_flight_stats(low).blocked==NYC_DRIVE_COLLISION);
    nyc_world_destroy(low);
    std::cout<<"V13 low-altitude dynamic clearance PASS\n";
    std::cout<<"V10 flight: resident geometry, ascent, height-dependent collision PASS\n";
    auto*spawn=nyc_world_create();assert(spawn);
    assert(nyc_world_probe_spawn(spawn,0,1.05)==NYC_DRIVE_WAITING);
    for(int x=-1;x<=0;++x)for(int z=-1;z<=0;++z){
        auto g=tileGround(x,z);
        assert(nyc_world_set_physics_cell(spawn,x,z,nullptr,0,g.data(),2));
    }
    assert(nyc_world_probe_spawn(spawn,0,1.05)==NYC_DRIVE_CLEAR);
    assert(nyc_world_probe_spawn(spawn,1,1.05)==NYC_DRIVE_WAITING);
    for(int x=-1;x<=0;++x)for(int z=-1;z<=0;++z)
        assert(nyc_world_set_air_cell(spawn,x,z,nullptr,0));
    assert(nyc_world_probe_spawn(spawn,1,1.05)==NYC_DRIVE_CLEAR);
    NYCObstacle small{0,0,.2f,.2f,0};
    auto g=tileGround(0,0);
    assert(nyc_world_set_physics_cell(spawn,0,0,&small,1,g.data(),2));
    assert(nyc_world_probe_spawn(spawn,0,.35)==NYC_DRIVE_COLLISION);
    assert(nyc_world_restore_observer(spawn,0,0));
    for(int x=-1;x<=0;++x)for(int z=-1;z<=0;++z)
        assert(nyc_world_set_physics_cell(spawn,x,z,nullptr,0,nullptr,0));
    assert(nyc_world_probe_spawn(spawn,0,1.05)==NYC_DRIVE_NO_GROUND);
    assert(nyc_world_probe_spawn(spawn,0,-1)==NYC_DRIVE_WAITING);
    // Dynamic snapshots are atomic, and blocked movement does not mutate static cells.
    assert(nyc_world_restore_observer(spawn,0,0));
    for(int x=-1;x<=0;++x)for(int z=-1;z<=0;++z){
        auto floor=tileGround(x,z);assert(nyc_world_set_physics_cell(spawn,x,z,nullptr,0,floor.data(),2));
    }
    NYCDynamicCircle dynamic{0,-5,1};
    assert(nyc_world_set_dynamic(spawn,&dynamic,1));
    NYCDynamicCircle busEnvelope{0,0,6.1f};assert(nyc_world_set_dynamic(spawn,&busEnvelope,1));
    NYCDynamicCircle tooLarge{0,0,8.1f};assert(!nyc_world_set_dynamic(spawn,&tooLarge,1));
    assert(nyc_world_set_dynamic(spawn,&dynamic,1)); // restore original fixture
    NYCDynamicCircle invalid{0,0,-1};assert(!nyc_world_set_dynamic(spawn,&invalid,1));
    for(int i=0;i<300;++i)nyc_world_walk_step(spawn,0,-1,1.0/60);
    assert(nyc_world_stats(spawn).z>-3.71&&nyc_world_walk_stats(spawn).blocked==NYC_DRIVE_COLLISION);
    assert(nyc_world_set_dynamic(spawn,nullptr,0));
    auto pos=nyc_world_stats(spawn);
    assert(nyc_world_local_transfer(spawn,pos.x+5,pos.z,.3,0)==NYC_DRIVE_COLLISION);
    assert(nyc_world_park_transfer(spawn,pos.x+9,pos.z,.3,2,0)==NYC_DRIVE_COLLISION);
    assert(nyc_world_park_transfer(spawn,pos.x,pos.z,.3,3,0)==NYC_DRIVE_COLLISION);
    assert(nyc_world_local_transfer(spawn,pos.x+2.8,pos.z,.3,0)==NYC_DRIVE_CLEAR);
    assert(nyc_world_stats(spawn).x==pos.x);
    assert(nyc_world_local_transfer(spawn,pos.x+2.8,pos.z,.3,1)==NYC_DRIVE_CLEAR);
    assert(std::abs(nyc_world_stats(spawn).x-pos.x-2.8)<1e-8);
    assert(nyc_world_probe_drive(spawn,pos.x,pos.z).ready);
    nyc_world_destroy(spawn);
    auto*resume=nyc_world_create();assert(resume);
    NYCPlayerMotion m{};m.mode=1;m.heading=.4;m.speed=8;
    assert(nyc_world_restore_motion(resume,&m,0)==NYC_DRIVE_WAITING);
    assert(nyc_world_drive_stats(resume).speed==0);
    for(int x=-1;x<=0;++x)for(int z=-1;z<=0;++z){
        auto floor=tileGround(x,z);assert(nyc_world_set_physics_cell(resume,x,z,nullptr,0,floor.data(),2));
        assert(nyc_world_set_air_cell(resume,x,z,nullptr,0));
    }
    assert(nyc_world_restore_motion(resume,&m,0)==NYC_DRIVE_CLEAR);
    assert(nyc_world_park_transfer(resume,7,0,.35,2,0)==NYC_DRIVE_CLEAR);
    assert(nyc_world_park_transfer(resume,7,0,6.5,1,0)==NYC_DRIVE_CLEAR);
    assert(nyc_world_stats(resume).x==0);
    assert(nyc_world_drive_stats(resume).speed==0);
    assert(nyc_world_restore_motion(resume,&m,1)==NYC_DRIVE_CLEAR);
    assert(nyc_world_drive_stats(resume).speed==8&&nyc_world_drive_stats(resume).heading==.4);
    NYCDynamicCircle obstacle{0,0,1};
    assert(nyc_world_set_dynamic(resume,&obstacle,1));
    assert(nyc_world_restore_motion(resume,&m,1)==NYC_DRIVE_COLLISION);
    assert(nyc_world_drive_stats(resume).speed==8);
    assert(nyc_world_set_dynamic(resume,nullptr,0));
    m.mode=2;m.speed=1;m.walkDistance=100;
    assert(nyc_world_restore_motion(resume,&m,1)==0);
    assert(nyc_world_walk_stats(resume).distance==100);
    for(uint32_t mode:{3u,4u}){
        m.mode=mode;m.speed=5;m.wheel=1;m.crank=.5;
        assert(nyc_world_restore_motion(resume,&m,1)==0);
        assert(nyc_world_ride_stats(resume).speed==5&&nyc_world_ride_stats(resume).wheel==1);
    }
    m.mode=5;m.altitude=60;m.speed=10;m.verticalSpeed=2;m.rotor=1;
    assert(nyc_world_restore_motion(resume,&m,1)==0);
    assert(nyc_world_flight_stats(resume).altitude==60&&nyc_world_flight_stats(resume).verticalSpeed==2);
    m.altitude=999;
    assert(nyc_world_restore_motion(resume,&m,1)==NYC_DRIVE_COLLISION);
    assert(nyc_world_flight_stats(resume).altitude==60);
    m.mode=0;m.altitude=0;m.verticalSpeed=0;m.speed=0;
    assert(nyc_world_restore_motion(resume,&m,1)==0);
    assert(nyc_world_stats(resume).x==0&&nyc_world_stats(resume).z==0);
    nyc_world_destroy(resume);
    // Isolated passenger contact fixture. Same cabin offsets as the native
    // traffic lease; the world may not infer a seat from an arbitrary point.
    auto*passengerWorld=nyc_world_create();assert(passengerWorld);
    assert(nyc_world_restore_observer(passengerWorld,12,5.14));
    for(int x=-1;x<=1;++x)for(int z=-1;z<=1;++z){
        auto floor=tileGround(x,z);
        assert(nyc_world_set_physics_cell(passengerWorld,x,z,nullptr,0,floor.data(),2));
    }
    nyc_world_reset_walk(passengerWorld,0);
    nyc_world_walk_step(passengerWorld,0,0,1.0/60);
    NYCTransitPassengerPose p{};
    p.actor=12;p.seat=11;p.originLane=1;p.destinationLane=2;p.currentLane=1;
    p.dwell=50;p.token=1;p.tick=100;p.x=10;p.z=10;p.heading=0;
    auto updateAnchors=[](NYCTransitPassengerPose&v){
        const double angle=3.14159265358979323846-v.heading,cs=std::cos(angle),sn=std::sin(angle);
        const double sx=v.seat%2==0?-.10:.10,sz=-4.55+.70*v.seat;
        v.seatX=v.x+sx*cs+sz*sn;v.seatZ=v.z-sx*sn+sz*cs;
        v.doorX=v.x-1.45*cs+4.86*sn;v.doorZ=v.z+1.45*sn+4.86*cs;
    };
    updateAnchors(p);
    auto installBus=[&](const NYCTransitPassengerPose&v){
        NYCDynamicCircle circle{float(v.x),float(v.z),6.1f};
        NYCObstacle box{float(v.x),float(v.z),1.34f,5.78f,float(3.14159265358979323846-v.heading)};
        assert(nyc_world_set_dynamic(passengerWorld,&circle,1));
        assert(nyc_world_set_dynamic_vehicles(passengerWorld,&box,1));
    };
    assert(nyc_world_passenger_attach(passengerWorld,&p,0)==NYC_DRIVE_WAITING);
    installBus(p);
    auto pre=nyc_world_stats(passengerWorld);
    auto invalidPose=p;invalidPose.seatX+=1;
    assert(nyc_world_passenger_attach(passengerWorld,&invalidPose,1)==NYC_DRIVE_COLLISION);
    assert(nyc_world_passenger_token(passengerWorld)==0);
    assert(nyc_world_passenger_attach(passengerWorld,&p,0)==NYC_DRIVE_CLEAR);
    assert(nyc_world_stats(passengerWorld).x==pre.x&&nyc_world_passenger_token(passengerWorld)==0);
    assert(nyc_world_passenger_attach(passengerWorld,&p,1)==NYC_DRIVE_CLEAR);
    assert(nyc_world_passenger_token(passengerWorld)==p.token);
    assert(std::abs(nyc_world_stats(passengerWorld).x-p.seatX)<1e-8);
    assert(std::abs(nyc_world_walk_stats(passengerWorld).groundY-.49)<1e-8);
    auto attached=nyc_world_stats(passengerWorld);
    nyc_world_walk_step(passengerWorld,1,1,.1);
    assert(nyc_world_stats(passengerWorld).x==attached.x);
    nyc_world_step(passengerWorld,1,0,.1);
    nyc_world_drive_step(passengerWorld,0,1,.1);
    nyc_world_ride_step(passengerWorld,0,1,0,.1);
    nyc_world_flight_controls(passengerWorld,0,1,0,1,.1);
    nyc_world_reset_walk(passengerWorld,1);
    assert(nyc_world_stats(passengerWorld).x==attached.x&&nyc_world_stats(passengerWorld).z==attached.z);
    assert(std::abs(nyc_world_walk_stats(passengerWorld).groundY-.49)<1e-8);
    assert(nyc_world_local_transfer(passengerWorld,attached.x+.5,attached.z,.35,1)==NYC_DRIVE_COLLISION);
    assert(nyc_world_passenger_attach(passengerWorld,&p,1)==NYC_DRIVE_COLLISION);
    auto stale=p;stale.tick-=1;
    assert(nyc_world_passenger_follow(passengerWorld,&stale,1)==NYC_DRIVE_COLLISION);
    auto jump=p;jump.x+=20;++jump.tick;updateAnchors(jump);
    assert(nyc_world_passenger_follow(passengerWorld,&jump,1)==NYC_DRIVE_COLLISION);
    p.z-=1;++p.tick;p.dwell=0;p.speed=10;updateAnchors(p);installBus(p);
    assert(nyc_world_passenger_follow(passengerWorld,&p,0)==NYC_DRIVE_CLEAR);
    assert(nyc_world_stats(passengerWorld).z==attached.z);
    assert(nyc_world_passenger_follow(passengerWorld,&p,1)==NYC_DRIVE_CLEAR);
    assert(std::abs(nyc_world_stats(passengerWorld).z-p.seatZ)<1e-8);
    assert(nyc_world_passenger_exit(passengerWorld,&p,p.doorX+1,p.doorZ,1)==NYC_DRIVE_COLLISION);
    p.currentLane=2;p.atDestination=1;p.dwell=50;p.speed=0;++p.tick;
    updateAnchors(p);installBus(p);
    assert(nyc_world_passenger_follow(passengerWorld,&p,1)==NYC_DRIVE_CLEAR);
    assert(nyc_world_passenger_exit(passengerWorld,&p,p.x,p.z,0)==NYC_DRIVE_COLLISION);
    const double exitX=p.doorX+1,exitZ=p.doorZ;
    NYCDynamicCircle crowd[]={{float(p.x),float(p.z),6.1f},{float(exitX),float(exitZ),.35f}};
    assert(nyc_world_set_dynamic(passengerWorld,crowd,2));
    // Circle replacement intentionally invalidates the old oriented boxes.
    assert(nyc_world_passenger_exit(passengerWorld,&p,exitX,exitZ,0)==NYC_DRIVE_WAITING);
    NYCObstacle ownBox{float(p.x),float(p.z),1.34f,5.78f,float(3.14159265358979323846-p.heading)};
    assert(nyc_world_set_dynamic_vehicles(passengerWorld,&ownBox,1));
    assert(nyc_world_passenger_exit(passengerWorld,&p,exitX,exitZ,0)==NYC_DRIVE_COLLISION);
    assert(nyc_world_passenger_token(passengerWorld)==p.token);
    installBus(p);
    assert(nyc_world_passenger_exit(passengerWorld,&p,exitX,exitZ,0)==NYC_DRIVE_CLEAR);
    assert(nyc_world_passenger_token(passengerWorld)==p.token);
    assert(nyc_world_passenger_exit(passengerWorld,&p,exitX,exitZ,1)==NYC_DRIVE_CLEAR);
    assert(nyc_world_passenger_token(passengerWorld)==0);
    assert(std::abs(nyc_world_stats(passengerWorld).x-exitX)<1e-8);
    assert(nyc_world_passenger_follow(passengerWorld,&p,1)==NYC_DRIVE_COLLISION);
    nyc_world_destroy(passengerWorld);
    std::cout<<"V15 passenger contact: verified cabin anchor, bounded follow, blocked egress, two-phase release PASS\n";
    // Continuous surveyed residency delta: preserve unrelated legacy
    // coverage, reject invalid transactions without changing either world,
    // replace a cell and retire another in one exclusive owner commit.
    {
        auto*live=nyc_world_create();auto*stage=nyc_world_create();
        assert(live&&stage);
        auto surveyed=[](NYCWorld* w,int x,int z,float y){
            const float a=float(x*64),b=float(z*64);
            const NYCGroundTriangle g[]={
                {a,y,b,a,y,b+64,a+64,y,b},
                {a+64,y,b,a,y,b+64,a+64,y,b+64}
            };
            return nyc_world_set_complete_physics_cell(w,x,z,nullptr,0,g,2,nullptr,0,1);
        };
        assert(surveyed(live,0,0,1));
        assert(surveyed(live,1,0,2));
        assert(surveyed(stage,1,0,3));
        assert(surveyed(stage,2,0,4));
        const NYCGroundTriangle legacy[]={
            {-64,0,0,-64,0,64,0,0,0},
            {0,0,0,-64,0,64,0,0,64}
        };
        assert(nyc_world_set_complete_physics_cell(live,-1,0,nullptr,0,legacy,2,nullptr,0,0));
        const int32_t add[]={1,0,2,0},retire[]={0,0,1,0};
        const int32_t missing[]={1,0,3,0},duplicate[]={1,0,1,0},protectedCell[]={-1,0,1,0};
        auto height=[](NYCWorld* w,double x,double expected){
            double y=-100;
            return nyc_world_actor_ground(w,x,32,&y)==NYC_ACTOR_GROUND_SURVEYED&&std::abs(y-expected)<1e-6;
        };
        const auto before=nyc_world_stats(live);
        assert(!nyc_world_transition_surveyed_cells(live,stage,missing,2,retire,2));
        assert(!nyc_world_transition_surveyed_cells(live,stage,duplicate,2,retire,2));
        assert(!nyc_world_transition_surveyed_cells(live,stage,add,2,protectedCell,2));
        assert(!nyc_world_transition_surveyed_cells(live,stage,add,2,duplicate,2));
        assert(!nyc_world_transition_surveyed_cells(live,stage,add,2,nullptr,0));
        assert(!nyc_world_transition_surveyed_cells(live,stage,nullptr,0,nullptr,0));
        assert(!nyc_world_transition_surveyed_cells(live,live,add,2,retire,2));
        assert(height(live,32,1)&&height(live,96,2));
        assert(height(stage,96,3)&&height(stage,160,4));
        const auto staged=nyc_world_physics_memory(stage,1,0);
        assert(nyc_world_transition_surveyed_cells(live,stage,add,2,retire,2));
        assert(!nyc_world_physics_memory(live,0,0).present);
        assert(!nyc_world_physics_memory(stage,1,0).present);
        assert(!nyc_world_physics_memory(stage,2,0).present);
        assert(nyc_world_physics_memory(live,-1,0).present);
        assert(height(live,96,3)&&height(live,160,4));
        auto installed=nyc_world_physics_memory(live,1,0);
        assert(installed.groundBytes==staged.groundBytes&&installed.binBytes==staged.binBytes);
        const auto after=nyc_world_stats(live);
        assert(after.x==before.x&&after.z==before.z&&after.tick==before.tick);
        const int32_t onlyRetire[]={2,0};
        assert(nyc_world_transition_surveyed_cells(live,stage,nullptr,0,onlyRetire,1));
        assert(!nyc_world_physics_memory(live,2,0).present&&height(live,96,3));
        assert(!nyc_world_transition_surveyed_cells(live,stage,nullptr,0,onlyRetire,1));
        nyc_world_destroy(stage);nyc_world_destroy(live);
        std::cout<<"V15_SURVEYED_RESIDENCY_DELTA PASS atomic_replace_retire=true legacy_preserved=true no_world_step=true\n";
    }
    // Layered support is independent of the existing highest-surface ABI.
    // Include two elevations within the road layer, a high pad, and exact
    // ties; verify continuity considers all original source triangles.
    {
        auto*live=nyc_world_create();auto*stage=nyc_world_create();assert(live&&stage);
        std::vector<NYCGroundTriangle> rows;
        auto square=[&](float y){
            rows.push_back({0,y,0,0,y,64,64,y,0});
            rows.push_back({64,y,0,0,y,64,64,y,64});
        };
        square(0);square(0.1f);square(2);square(5);
        assert(nyc_world_set_layered_physics_cell(stage,0,0,nullptr,0,rows.data(),8,2,4,2,nullptr,0));
        NYCSupportLayers layers{};
        assert(nyc_world_support_layers(stage,10,10,&layers)&&layers.mask==7);
        assert(layers.terrain==0&&layers.road==2&&layers.pad==5);
        NYCSupportChoice selected{};
        assert(nyc_world_resolve_support(stage,10,10,0.1,.35,.35,7,NYC_SUPPORT_ROAD,&selected));
        assert(selected.layer==NYC_SUPPORT_ROAD&&std::abs(selected.height-.1)<1e-6&&selected.ordinal>=2&&selected.ordinal<4);
        assert(nyc_world_resolve_support(stage,10,10,5,.35,.35,7,NYC_SUPPORT_PAD,&selected)&&selected.layer==NYC_SUPPORT_PAD);
        const auto before=selected;
        assert(!nyc_world_resolve_support(stage,10,10,0,.35,.35,NYC_SUPPORT_PAD,0,&selected));
        assert(selected.height==before.height&&selected.ordinal==before.ordinal);
        assert(!nyc_world_resolve_support(stage,10,10,0,3,.35,7,0,&selected));
        assert(!nyc_world_resolve_support(stage,10,10,0,.35,.35,8,0,&selected));
        assert(!nyc_world_resolve_support(stage,10,10,std::numeric_limits<double>::quiet_NaN(),.35,.35,7,0,&selected));
        assert(!nyc_world_set_layered_physics_cell(stage,0,0,nullptr,0,rows.data(),8,2,5,2,nullptr,0));
        assert(nyc_world_support_layers(stage,10,10,&layers)&&layers.pad==5);
        double legacy=0;assert(nyc_world_actor_ground(stage,10,10,&legacy)==NYC_ACTOR_GROUND_SURVEYED&&legacy==5);
        const int32_t key[]={0,0};
        assert(nyc_world_transition_surveyed_cells(live,stage,key,1,nullptr,0));
        assert(!nyc_world_support_layers(stage,10,10,&layers));
        assert(nyc_world_support_layers(live,10,10,&layers)&&layers.mask==7);
        assert(nyc_world_resolve_support(live,10,10,0,.35,.35,7,NYC_SUPPORT_TERRAIN,&selected)&&selected.layer==NYC_SUPPORT_TERRAIN);
        assert(!nyc_world_support_layers(live,64,10,&layers));
        assert(nyc_world_set_complete_physics_cell(live,0,0,nullptr,0,rows.data(),2,nullptr,0,1));
        assert(!nyc_world_support_layers(live,10,10,&layers));
        // A real movement step must use the selected low support even
        // though the old query selects the five-meter pad above it.
        assert(nyc_world_restore_observer(live,10,10));
        assert(nyc_world_set_layered_physics_cell(live,0,0,nullptr,0,rows.data(),8,2,4,2,nullptr,0));
        NYCSupportChoice walkSupport{};
        assert(nyc_world_resolve_support(live,10,10,.1,.001,.001,7,NYC_SUPPORT_ROAD,&walkSupport));
        auto forged=walkSupport;forged.ordinal=99;
        const auto old=nyc_world_stats(live);
        assert(!nyc_world_walk_step_layered(live,1,0,1.0/60,7,&forged));
        assert(nyc_world_stats(live).tick==old.tick);
        assert(!nyc_world_walk_step_layered(live,1,0,1.0/60,NYC_SUPPORT_PAD,&walkSupport));
        for(int i=0;i<120;i++){
            assert(nyc_world_walk_step_layered(live,1,0,1.0/60,7,&walkSupport));
            assert(walkSupport.layer==NYC_SUPPORT_ROAD&&std::abs(walkSupport.height-.1)<1e-6);
            assert(std::abs(nyc_world_walk_stats(live).groundY-.1)<1e-6);
        }
        const auto moved=nyc_world_stats(live);
        assert(moved.x>15&&moved.tick==old.tick+120);
        assert(nyc_world_actor_ground(live,moved.x,moved.z,&legacy)==NYC_ACTOR_GROUND_SURVEYED&&legacy==5);
        NYCObstacle wall{float(moved.x+1),float(moved.z),.25f,2,0};
        assert(nyc_world_set_layered_physics_cell(live,0,0,&wall,1,rows.data(),8,2,4,2,nullptr,0));
        for(int i=0;i<120;i++)assert(nyc_world_walk_step_layered(live,1,0,1.0/60,7,&walkSupport));
        assert(nyc_world_stats(live).x<moved.x+1);
        assert(nyc_world_walk_stats(live).blocked==NYC_DRIVE_COLLISION);
        nyc_world_destroy(stage);nyc_world_destroy(live);
        std::cout<<"V15_LAYERED_WALK PASS shared_integrator=true original_collision=true stale_receipt_rejected=true\n";
        std::cout<<"V15_LAYERED_SUPPORT PASS native_partition=true bounded_continuity=true original_highest_unchanged=true\n";
    }
    auto*roof=nyc_world_create();assert(roof);
    assert(nyc_world_roof_cover(roof,10,10,1.6)==2);
    auto ground=tileGround(0,0);
    assert(nyc_world_set_physics_cell(roof,0,0,nullptr,0,ground.data(),2));
    assert(nyc_world_roof_cover(roof,10,10,1.6)==2);
    NYCAirObstacle overhead{10,10,4,2,.4f,3,4};
    assert(nyc_world_set_air_cell(roof,0,0,&overhead,1));
    assert(nyc_world_roof_cover(roof,10,10,1.6)==1);
    assert(nyc_world_roof_cover(roof,20,20,1.6)==0);
    assert(nyc_world_roof_cover(roof,10,10,3.5)==0);
    assert(nyc_world_roof_cover(roof,10,10,5)==0);
    assert(nyc_world_roof_cover(roof,10,10,std::numeric_limits<double>::quiet_NaN())==2);
    nyc_world_destroy(roof);
    std::cout<<"V13 roof coverage, exposed and unknown residency PASS\n";
    std::cout<<"V12 six-mode checkpoint motion validation and atomic restore PASS\\n";
    std::cout<<"V12 dynamic footprints and local transfer PASS\\n";
    std::cout<<"V10 spawn: missing cells, ground, air envelope readiness and obstruction PASS\n";
    std::cout<<"V8 world streaming: bounded admission, eviction, reversal, invalid input, trim PASS\n";
}
