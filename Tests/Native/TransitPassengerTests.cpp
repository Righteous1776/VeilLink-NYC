#include "../../Engine/Native/Interop/NYCNativeCore.h"
#include <array>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <iostream>
#include <limits>
#include <memory>
#include <set>
#include <vector>

namespace {
constexpr double pi=3.14159265358979323846;
using Traffic=std::unique_ptr<NYCTraffic,decltype(&nyc_traffic_destroy)>;
using World=std::unique_ptr<NYCWorld,decltype(&nyc_world_destroy)>;

struct Point {
    double x,z;
    double distance(Point other)const{return std::hypot(x-other.x,z-other.z);}
};

Point anchor(const NYCTrafficPose&p,double lx,double lz){
    const double angle=pi-p.heading,cs=std::cos(angle),sn=std::sin(angle);
    return {p.x+lx*cs+lz*sn,p.z-lx*sn+lz*cs};
}

Point door(const NYCTrafficPose&p){return anchor(p,-1.45,4.86);}
Point sidewalk(const NYCTrafficPose&p,double offset=1.0){return anchor(p,-1.45-offset,4.86);}

double height(double x,double z,bool slope){
    return slope?12.0+.015*x+.04*z:0.0;
}

std::array<NYCGroundTriangle,2> floorCell(int cx,int cz,bool slope){
    const float a=float(cx*64),b=float(cz*64),c=a+64,d=b+64;
    const auto y=[&](float x,float z){return float(height(x,z,slope));};
    return {{{a,y(a,b),b,c,y(c,d),d,c,y(c,b),b},
             {a,y(a,b),b,a,y(a,d),d,c,y(c,d),d}}};
}

void installCell(NYCWorld*w,int x,int z,bool slope,const NYCObstacle*obstacle=nullptr){
    const auto floor=floorCell(x,z,slope);
    if(slope){
        assert(nyc_world_set_surveyed_physics_cell(w,x,z,obstacle,obstacle?1:0,floor.data(),2));
    }else{
        assert(nyc_world_set_physics_cell(w,x,z,obstacle,obstacle?1:0,floor.data(),2));
    }
}

void installDistrict(NYCWorld*w,bool slope){
    for(int x=-1;x<=2;++x)
        for(int z=-1;z<=1;++z)
            installCell(w,x,z,slope);
}

Traffic makeLoop(bool explicitService=true){
    const NYCLane lanes[]={{0,0,1,0,100},{100,20,-1,0,100}};
    const NYCLaneLink links[]={{0,1,100,0,110,0,110,20,100,20},
                               {1,0,0,20,-10,20,-10,0,0,0}};
    Traffic traffic(nyc_traffic_create(lanes,2),nyc_traffic_destroy);
    assert(traffic);
    assert(nyc_traffic_set_links(traffic.get(),links,2));
    nyc_traffic_enable_fleet(traffic.get(),1);
    const NYCTransitStop stops[]={{0,40},{1,40}};
    assert(nyc_traffic_set_transit_stops(traffic.get(),stops,2));
    if(explicitService){
        const uint32_t lines[]={1,2,2,0,1,2,1,0};
        assert(nyc_traffic_set_transit_lines(traffic.get(),lines,8));
    }
    NYCTrafficCheckpointMeta meta{};
    meta.nextID=13;meta.target=1;
    NYCTrafficCheckpointCar car{0,12,0,0,-1,35,0,0};
    assert(nyc_traffic_restore(traffic.get(),&meta,&car,1));
    return traffic;
}

NYCTrafficPose oneBus(NYCTraffic*t){
    std::array<NYCTrafficPose,NYC_TRAFFIC_CAPACITY> poses{};
    assert(nyc_traffic_copy(t,poses.data(),poses.size())==1);
    assert(poses[0].id==12);
    return poses[0];
}

NYCTrafficPose waitForOpenDeparture(NYCTraffic*t,uint32_t lane){
    for(unsigned i=0;i<2000;++i){
        nyc_traffic_step(t,50,10,.1);
        NYCTransitServicePose service{};
        if(nyc_traffic_bus_service(t,12,&service)&&
           service.originLane==lane&&service.currentLane==lane&&service.cursor==0&&
           nyc_traffic_bus_door(t,12)>=.999f)
            return oneBus(t);
    }
    assert(false&&"fixture did not produce open service departure");
    return {};
}

void installDynamics(NYCWorld*w,const NYCTrafficPose&p,const std::vector<NYCDynamicCircle>&others={}){
    std::vector<NYCDynamicCircle> circles{{p.x,p.z,6.1f}};
    circles.insert(circles.end(),others.begin(),others.end());
    const NYCObstacle box{p.x,p.z,1.34f,5.78f,float(pi-p.heading)};
    assert(nyc_world_set_dynamic(w,circles.data(),uint32_t(circles.size())));
    assert(nyc_world_set_dynamic_vehicles(w,&box,1));
}

void verifyGroundedSeat(NYCWorld*w,const NYCTransitPassengerPose&p,bool slope){
    const auto stats=nyc_world_stats(w);
    const auto walk=nyc_world_walk_stats(w);
    NYCBusFrame frame{};
    const auto mode=nyc_world_bus_frame(w,p.x,p.z,p.heading,&frame);
    assert(mode==(slope?NYC_BUS_FRAME_SURVEYED:NYC_BUS_FRAME_LEGACY));
    NYCBusPoint seat{};
    assert(nyc_bus_frame_point(&frame,p.seat%2==0?-.10:.10,.49,-4.55+.70*p.seat,&seat));
    assert(std::abs(stats.x-seat.x)<1e-7);
    assert(std::abs(stats.z-seat.z)<1e-7);
    assert(std::abs(walk.groundY-seat.y)<.0001);
    if(!slope)assert(std::abs(seat.y-.49)<1e-7);
    else{
        assert(std::abs(frame.pitch)+std::abs(frame.roll)>.01);
        assert(std::abs(frame.y-height(p.x,p.z,true))<.0001);
        assert(std::abs(seat.y-(frame.y+.49))>.00001);
    }
    assert(walk.speed==0&&walk.ready==1&&walk.blocked==NYC_DRIVE_CLEAR);
    assert(std::abs(std::hypot(stats.vx,stats.vz)-p.speed)<.0001);
    assert(nyc_world_passenger_token(w)==p.token);
}

void boardAndRide(bool slope,uint32_t slot){
    auto traffic=makeLoop();
    auto departure=waitForOpenDeparture(traffic.get(),0);
    const auto curb=sidewalk(departure);
    const auto d=door(departure);
    assert(curb.distance(d)<2);
    World world(nyc_world_create(),nyc_world_destroy);
    assert(world);
    assert(nyc_world_restore_observer(world.get(),curb.x,curb.z));
    installDistrict(world.get(),slope);
    nyc_world_reset_walk(world.get(),departure.heading);
    nyc_world_walk_step(world.get(),0,0,1.0/60);
    installDynamics(world.get(),departure);
    const auto before=nyc_world_stats(world.get());
    NYCTransitPassengerPose lease{};
    assert(nyc_traffic_passenger_board(traffic.get(),12,0,1,slot,curb.x,curb.z,&lease)==NYC_PASSENGER_OK);
    assert(nyc_world_passenger_attach(world.get(),&lease,0)==NYC_DRIVE_CLEAR);
    assert(nyc_world_stats(world.get()).x==before.x);
    assert(nyc_world_passenger_attach(world.get(),&lease,1)==NYC_DRIVE_CLEAR);
    verifyGroundedSeat(world.get(),lease,slope);
    const auto token=lease.token;
    const double walkDistance=nyc_world_walk_stats(world.get()).distance;
    auto previous=lease;
    bool moved=false,turned=false,passedCell=false,exited=false,heldMissingGround=false,pinned=false;
    std::set<std::pair<int,int>> traversed;
    for(unsigned i=0;i<2000;++i){
        const auto pos=nyc_world_stats(world.get());
        // A deliberately distant observer would retire this actor without
        // the passenger lease. Only one tick; no artificial second bus.
        if(!pinned&&i>100){
            nyc_traffic_step(traffic.get(),1000,1000,.1);
            assert(oneBus(traffic.get()).id==12);
            pinned=true;
        }else{
            nyc_traffic_step(traffic.get(),pos.x,pos.z,.1);
        }
        assert(nyc_traffic_passenger_pose(traffic.get(),token,&lease)==NYC_PASSENGER_OK);
        assert(lease.token==token&&lease.actor==12&&lease.seat==slot);
        assert(lease.originLane==0&&lease.destinationLane==1);
        assert(lease.tick==previous.tick+1);
        const Point a{lease.seatX,lease.seatZ},b{previous.seatX,previous.seatZ};
        assert(a.distance(b)<=4.001);
        const auto actual=oneBus(traffic.get());
        const auto actualSeat=anchor(actual,slot%2==0?-.10:.10,-4.55+.70*slot);
        assert(a.distance(actualSeat)<1e-6);
        installDynamics(world.get(),actual);
        NYCBusFrame frame{};
        NYCBusPoint seat{};
        assert(nyc_world_bus_frame(world.get(),lease.x,lease.z,lease.heading,&frame));
        assert(nyc_bus_frame_point(&frame,slot%2==0?-.10:.10,.49,-4.55+.70*slot,&seat));
        const int cx=int(std::floor(seat.x/64)),cz=int(std::floor(seat.z/64));
        traversed.emplace(cx,cz);
        if(lease.speed>2&&!heldMissingGround){
            // Stop the native simulation while a cell is unavailable.
            // Restore only the missing fixture cell, not the world.
            nyc_world_remove_physics_cell(world.get(),cx,cz);
            const auto retained=nyc_world_stats(world.get());
            const auto status=nyc_world_passenger_follow(world.get(),&lease,1);
            assert(status==NYC_DRIVE_WAITING||status==NYC_DRIVE_NO_GROUND);
            assert(nyc_world_stats(world.get()).x==retained.x);
            assert(nyc_world_passenger_token(world.get())==token);
            installCell(world.get(),cx,cz,slope);
            heldMissingGround=true;
        }
        assert(nyc_world_passenger_follow(world.get(),&lease,0)==NYC_DRIVE_CLEAR);
        assert(nyc_world_passenger_follow(world.get(),&lease,1)==NYC_DRIVE_CLEAR);
        verifyGroundedSeat(world.get(),lease,slope);
        // Repeated copies of the same native tick must be idempotent.
        const auto stable=nyc_world_stats(world.get());
        assert(nyc_world_passenger_follow(world.get(),&lease,1)==NYC_DRIVE_CLEAR);
        assert(nyc_world_stats(world.get()).tick==stable.tick);
        assert(nyc_world_walk_stats(world.get()).distance==walkDistance);
        moved|=a.distance({departure.x,departure.z})>20;
        turned|=std::abs(std::remainder(lease.heading-departure.heading,2*pi))>.5;
        passedCell|=traversed.size()>1;
        if(lease.speed>.1){
            NYCTransitPassengerPose denied{};
            assert(nyc_traffic_passenger_exit(traffic.get(),token,1,&denied)==NYC_PASSENGER_DOORS_CLOSED);
            assert(nyc_world_passenger_exit(world.get(),&lease,lease.doorX,lease.doorZ,1)==NYC_DRIVE_COLLISION);
        }
        if(lease.atDestination){
            const auto landing=sidewalk(actual);
            NYCTransitPassengerPose exit{};
            assert(nyc_traffic_passenger_exit(traffic.get(),token,0,&exit)==NYC_PASSENGER_OK);
            assert(exit.currentLane==1&&exit.atDestination);
            // Another actor occupies the exact landing point; retain both
            // world attachment and traffic lease until the path clears.
            installDynamics(world.get(),actual,{{float(landing.x),float(landing.z),.4f}});
            assert(nyc_world_passenger_exit(world.get(),&exit,landing.x,landing.z,0)==NYC_DRIVE_COLLISION);
            assert(nyc_world_passenger_token(world.get())==token);
            assert(nyc_traffic_passenger_pose(traffic.get(),token,&lease)==NYC_PASSENGER_OK);
            installDynamics(world.get(),actual);
            assert(nyc_world_passenger_exit(world.get(),&exit,landing.x,landing.z,0)==NYC_DRIVE_CLEAR);
            assert(nyc_world_passenger_exit(world.get(),&exit,landing.x,landing.z,1)==NYC_DRIVE_CLEAR);
            assert(nyc_traffic_passenger_exit(traffic.get(),token,1,&exit)==NYC_PASSENGER_OK);
            assert(nyc_world_passenger_token(world.get())==0);
            const auto landed=nyc_world_stats(world.get());
            const auto feet=nyc_world_walk_stats(world.get());
            assert(std::hypot(landed.x-landing.x,landed.z-landing.z)<1e-7);
            assert(std::abs(feet.groundY-height(landing.x,landing.z,slope))<.0001);
            assert(feet.speed==0&&feet.distance==walkDistance);
            assert(nyc_traffic_passenger_pose(traffic.get(),token,&lease)==NYC_PASSENGER_STALE);
            assert(nyc_world_passenger_follow(world.get(),&exit,1)==NYC_DRIVE_COLLISION);
            exited=true;
            break;
        }
        previous=lease;
    }
    assert(moved&&turned&&passedCell&&heldMissingGround&&pinned&&exited);
    std::cout<<"V15 combined passenger route "<<(slope?"surveyed":"flat")
             <<" slot="<<slot<<" cells="<<traversed.size()<<" PASS\n";
}

void busFrameContract(){
    World world(nyc_world_create(),nyc_world_destroy);
    assert(world);
    NYCBusFrame sentinel{123,456,789,0,0,0,0,NYC_BUS_FRAME_LEGACY};
    assert(nyc_world_bus_frame(world.get(),10,10,0,&sentinel)==NYC_BUS_FRAME_UNKNOWN);
    assert(sentinel.x==123&&sentinel.y==456);
    installDistrict(world.get(),true);
    for(double heading=-pi;heading<=pi;heading+=.05){
        NYCBusFrame frame{};
        assert(nyc_world_bus_frame(world.get(),20,30,heading,&frame)==NYC_BUS_FRAME_SURVEYED);
        const double angle=pi-heading;
        assert(std::abs(std::tan(frame.pitch)-(.015*std::sin(angle)+.04*std::cos(angle)))<.00001);
        assert(std::abs(std::tan(frame.roll)-(.015*std::cos(angle)-.04*std::sin(angle)))<.00001);
        assert(std::abs(frame.y-height(20,30,true))<.0001);
        for(unsigned i=0;i<12;++i){
            const double x=i%2==0?-.10:.10,z=-4.55+.70*i;
            NYCBusPoint point{},center{};
            assert(nyc_bus_frame_point(&frame,x,.49,z,&point));
            assert(nyc_bus_frame_point(&frame,0,0,0,&center));
            const double d2=(point.x-center.x)*(point.x-center.x)+(point.y-center.y)*(point.y-center.y)+(point.z-center.z)*(point.z-center.z);
            assert(std::abs(d2-(x*x+.49*.49+z*z))<1e-8);
        }
        NYCBusPoint invalid{1,2,3};
        assert(!nyc_bus_frame_point(&frame,17,0,0,&invalid));
        assert(invalid.x==1&&invalid.y==2&&invalid.z==3);
    }
    // A center inside a surveyed cell cannot borrow missing front-wheel data.
    nyc_world_remove_physics_cell(world.get(),1,0);
    NYCBusFrame frame{};
    assert(nyc_world_bus_frame(world.get(),63,32,pi/2,&frame)==NYC_BUS_FRAME_UNKNOWN);
    installCell(world.get(),1,0,true);
    assert(nyc_world_bus_frame(world.get(),63,32,pi/2,&frame)==NYC_BUS_FRAME_SURVEYED);
    auto malformed=frame;
    malformed.pitch=std::numeric_limits<double>::quiet_NaN();
    NYCBusPoint point{};
    assert(!nyc_bus_frame_point(&malformed,0,0,0,&point));
    std::cout<<"V15 shared bus frame: signed slopes, rigid local anchors and streamed edge PASS\n";
}

void rollbackAndRestore(){
    auto traffic=makeLoop();
    const auto departure=waitForOpenDeparture(traffic.get(),0);
    const auto d=door(departure),curb=sidewalk(departure);
    NYCTransitPassengerPose p{};
    assert(nyc_traffic_passenger_board(traffic.get(),12,0,1,11,curb.x,curb.z,&p)==NYC_PASSENGER_OK);
    const uint64_t old=p.token;
    World world(nyc_world_create(),nyc_world_destroy);
    assert(nyc_world_restore_observer(world.get(),curb.x,curb.z));
    assert(nyc_world_passenger_attach(world.get(),&p,1)!=NYC_DRIVE_CLEAR);
    assert(nyc_world_passenger_token(world.get())==0);
    assert(nyc_traffic_passenger_abort(traffic.get(),old));
    assert(nyc_traffic_passenger_pose(traffic.get(),old,&p)==NYC_PASSENGER_STALE);
    assert(nyc_traffic_passenger_board(traffic.get(),12,0,1,11,d.x,d.z,&p)==NYC_PASSENGER_OK);
    assert(p.token!=old);
    const uint64_t second=p.token;
    assert(!nyc_traffic_passenger_abort(traffic.get(),old));
    NYCTrafficCheckpointMeta meta{};
    std::array<NYCTrafficCheckpointCar,NYC_TRAFFIC_CAPACITY> cars{};
    const auto count=nyc_traffic_capture(traffic.get(),&meta,cars.data(),cars.size());
    assert(count==1);
    std::array<uint32_t,NYC_TRAFFIC_TRIP_WORD_CAPACITY> words{};
    const auto wordCount=nyc_traffic_capture_trips(traffic.get(),words.data(),words.size());
    assert(wordCount>3);
    assert(nyc_traffic_restore(traffic.get(),&meta,cars.data(),count));
    assert(nyc_traffic_restore_trips(traffic.get(),words.data(),wordCount));
    assert(nyc_traffic_passenger_pose(traffic.get(),second,&p)==NYC_PASSENGER_STALE);
    assert(nyc_traffic_passenger_board(traffic.get(),12,0,1,11,d.x,d.z,&p)==NYC_PASSENGER_OK);
    assert(p.token>second);
    assert(nyc_traffic_passenger_abort(traffic.get(),p.token));
    std::cout<<"V15 passenger rollback and legacy checkpoint lease invalidation PASS\n";
}

void legacyDenied(){
    auto traffic=makeLoop(false);
    for(unsigned i=0;i<500;++i){
        nyc_traffic_step(traffic.get(),50,10,.1);
        if(nyc_traffic_bus_door(traffic.get(),12)<.999f)continue;
        const auto p=oneBus(traffic.get());
        const auto d=door(p);
        NYCTransitPassengerPose value{};
        assert(nyc_traffic_passenger_board(traffic.get(),12,0,1,11,d.x,d.z,&value)==NYC_PASSENGER_WRONG_SERVICE);
        std::cout<<"V15 legacy non-service bus passenger admission denied PASS\n";
        return;
    }
    assert(false&&"legacy bus never opened doors");
}
}
int main(){
    boardAndRide(false,11);
    boardAndRide(true,0);
    busFrameContract();
    rollbackAndRestore();
    legacyDenied();
    std::cout<<"V15 native traffic/world passenger combined regression PASS\n";
}
