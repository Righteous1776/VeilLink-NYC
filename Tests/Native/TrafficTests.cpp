#include "../../Engine/Native/Interop/NYCNativeCore.h"
#include <cassert>
#include <cmath>
#include <set>
#include <iostream>
int main(){
    const NYCLane lanes[]={{-150,10,1,0,300},{-150,30,1,0,300},{850,10,1,0,300}};
    auto*t=nyc_traffic_create(lanes,3);assert(t);
    NYCTrafficPose poses[NYC_TRAFFIC_CAPACITY];
    for(int i=0;i<200;++i)nyc_traffic_step(t,0,0,.1);
    auto n=nyc_traffic_copy(t,poses,NYC_TRAFFIC_CAPACITY);assert(n>0&&n<=NYC_TRAFFIC_CAPACITY);
    std::set<uint32_t> ids;
    for(unsigned i=0;i<n;i++){
        assert(ids.insert(poses[i].id).second);assert(poses[i].x<=150&&poses[i].x>=-150);
        for(unsigned j=0;j<i;j++)if(poses[i].lane==poses[j].lane)assert(std::abs(poses[i].x-poses[j].x)>=8.99);
    }
    for(int i=0;i<100;++i)nyc_traffic_step(t,1000,0,.1);
    n=nyc_traffic_copy(t,poses,NYC_TRAFFIC_CAPACITY);assert(n>0);
    for(unsigned i=0;i<n;i++)assert(poses[i].lane==2);
    nyc_traffic_destroy(t);
    const NYCLane connected[]={{-100,0,1,0,100},{10,10,0,1,100}};
    NYCLaneLink link{0,1,0,0,8,0,10,2,10,10};
    auto* u=nyc_traffic_create(connected,2);assert(u);
    assert(nyc_traffic_set_links(u,&link,1));
    for(int i=0;i<1000;++i)nyc_traffic_step(u,-45,0,.1);
    assert(nyc_traffic_completed_turns(u)>0);
    assert(nyc_traffic_peak_concurrent_turns(u)==1);
    nyc_traffic_destroy(u);
    // A bus approaching a known connector indicates its actual turn;
    // the signal switches with authoritative tick and survives restore.
    auto*indicator=nyc_traffic_create(connected,2);assert(indicator&&nyc_traffic_set_links(indicator,&link,1));
    nyc_traffic_enable_fleet(indicator,1);
    NYCTrafficCheckpointMeta im{0,0,0,13,0,0};
    NYCTrafficCheckpointCar ic{0,12,0,0,-1,90,0,0};
    assert(nyc_traffic_restore(indicator,&im,&ic,1));
    assert(nyc_traffic_indicator(indicator,12)==2);
    assert(nyc_traffic_indicator(indicator,99)==0);
    for(int i=0;i<5;++i)nyc_traffic_step(indicator,-10,0,.1);
    assert(nyc_traffic_indicator(indicator,12)==0);
    for(int i=0;i<5;++i)nyc_traffic_step(indicator,-10,0,.1);
    assert(nyc_traffic_indicator(indicator,12)==2);
    nyc_traffic_destroy(indicator);
    const NYCLane separate[]={{-100,-50,1,0,100},{10,-40,0,1,80},{-100,50,1,0,100},{10,60,0,1,80}};
    const NYCLaneLink separateLinks[]={{0,1,0,-50,8,-50,10,-48,10,-40},{2,3,0,50,8,50,10,52,10,60}};
    auto*parallel=nyc_traffic_create(separate,4);assert(parallel);
    assert(nyc_traffic_set_links(parallel,separateLinks,2));
    for(int i=0;i<1000;++i)nyc_traffic_step(parallel,-45,0,.1);
    assert(nyc_traffic_completed_turns(parallel)>=2);
    assert(nyc_traffic_peak_concurrent_turns(parallel)>=2);
    nyc_traffic_destroy(parallel);
    // Crossing approaches share a deterministic, nonoverlapping synthetic phase.
    const NYCLane crossing[]={{-100,0,1,0,100},{10,0,1,0,100},{0,-100,0,1,100},{0,10,0,1,100}};
    const NYCLaneLink crossingLinks[]={{0,1,0,0,3,0,7,0,10,0},{2,3,0,0,0,3,0,7,0,10}};
    auto* signal=nyc_traffic_create(crossing,4);assert(signal);
    assert(nyc_traffic_set_links(signal,crossingLinks,2));
    assert(nyc_traffic_stats(signal).signalizedLanes==2);
    assert(nyc_traffic_signal(signal,0)==NYC_SIGNAL_GREEN);
    assert(nyc_traffic_signal(signal,2)==NYC_SIGNAL_RED);
    assert(nyc_traffic_signal(signal,1)==NYC_SIGNAL_UNCONTROLLED);
    NYCTrafficSignalPose lights[NYC_TRAFFIC_SIGNAL_CAPACITY]{};
    assert(nyc_traffic_copy_signals(signal,0,0,lights,NYC_TRAFFIC_SIGNAL_CAPACITY)==2);
    assert(lights[0].lane==0&&lights[0].state==NYC_SIGNAL_GREEN);
    assert(lights[1].lane==2&&lights[1].state==NYC_SIGNAL_RED);
    for(uint32_t i=0;i<2;++i){const auto&l=crossing[lights[i].lane];
        assert(std::abs(lights[i].x-(l.x+l.dx*l.length))<.001f);
        assert(std::abs(lights[i].z-(l.z+l.dz*l.length))<.001f);
    }
    assert(nyc_traffic_copy_signals(signal,0,0,lights,1)==1);
    assert(nyc_traffic_copy_signals(signal,1000,1000,lights,NYC_TRAFFIC_SIGNAL_CAPACITY)==0);
    nyc_traffic_set_target(signal,8);
    for(int i=0;i<200;++i){nyc_traffic_step(signal,-40,-40,.1);assert(nyc_traffic_stats(signal).active<=8);}
    assert(nyc_traffic_signal(signal,0)==NYC_SIGNAL_AMBER);
    assert(nyc_traffic_copy_signals(signal,0,0,lights,NYC_TRAFFIC_SIGNAL_CAPACITY)==2&&lights[0].state==NYC_SIGNAL_AMBER);
    for(int i=0;i<20;++i)nyc_traffic_step(signal,-40,-40,.1);
    assert(nyc_traffic_signal(signal,0)==NYC_SIGNAL_RED&&nyc_traffic_signal(signal,2)==NYC_SIGNAL_RED);
    for(int i=0;i<20;++i)nyc_traffic_step(signal,-40,-40,.1);
    assert(nyc_traffic_signal(signal,2)==NYC_SIGNAL_GREEN);
    const auto before=nyc_traffic_stats(signal);
    nyc_traffic_set_target(signal,0);
    for(int i=0;i<500;++i){
        nyc_traffic_step(signal,-40,-40,.1);
        assert(!(nyc_traffic_signal(signal,0)==NYC_SIGNAL_GREEN&&nyc_traffic_signal(signal,2)==NYC_SIGNAL_GREEN));
    }
    assert(nyc_traffic_stats(signal).spawned==before.spawned);
    nyc_traffic_set_target(signal,9999);
    assert(nyc_traffic_stats(signal).target==NYC_TRAFFIC_CAPACITY);
    nyc_traffic_destroy(signal);
    // Isolate a single eastbound approach during its red phase.
    // Start with no actors so admission order and arrival are deterministic.
    auto* waiting=nyc_traffic_create(crossing,4);assert(waiting);
    assert(nyc_traffic_set_links(waiting,crossingLinks,2));
    nyc_traffic_set_target(waiting,0);
    for(int i=0;i<240;++i)nyc_traffic_step(waiting,-40,-40,.1);
    assert(nyc_traffic_signal(waiting,0)==NYC_SIGNAL_RED);
    nyc_traffic_set_target(waiting,1);
    for(int i=0;i<160;++i)nyc_traffic_step(waiting,-40,-40,.1);
    auto count=nyc_traffic_copy(waiting,poses,NYC_TRAFFIC_CAPACITY);
    assert(count==1&&poses[0].lane==0);
    assert(poses[0].x<=-2.49); // red stop line before connector
    assert(nyc_traffic_stats(waiting).redWaitTicks>0);
    assert(nyc_traffic_completed_turns(waiting)==0);
    for(int i=0;i<200;++i)nyc_traffic_step(waiting,-40,-40,.1);
    assert(nyc_traffic_completed_turns(waiting)>0);
    NYCTrafficCheckpointMeta meta{};
    NYCTrafficCheckpointCar saved[NYC_TRAFFIC_CAPACITY]{};
    const auto savedCount=nyc_traffic_capture(waiting,&meta,saved,NYC_TRAFFIC_CAPACITY);
    assert(savedCount>0);
    auto*restored=nyc_traffic_create(crossing,4);assert(restored);
    assert(nyc_traffic_set_links(restored,crossingLinks,2));
    assert(nyc_traffic_restore(restored,&meta,saved,savedCount));
    assert(nyc_traffic_stats(restored).tick==meta.tick);
    assert(nyc_traffic_signal(restored,0)==nyc_traffic_signal(waiting,0));
    NYCTrafficPose restoredPoses[NYC_TRAFFIC_CAPACITY]{};
    const auto oldCount=nyc_traffic_copy(waiting,poses,NYC_TRAFFIC_CAPACITY);
    assert(nyc_traffic_copy(restored,restoredPoses,NYC_TRAFFIC_CAPACITY)==oldCount);
    for(uint32_t i=0;i<oldCount;++i){
        assert(restoredPoses[i].id==poses[i].id&&restoredPoses[i].lane==poses[i].lane&&restoredPoses[i].x==poses[i].x&&restoredPoses[i].z==poses[i].z);
    }
    auto invalid=saved[0];invalid.lane=999999;
    assert(!nyc_traffic_restore(restored,&meta,&invalid,1));
    assert(nyc_traffic_stats(restored).active==savedCount);
    nyc_traffic_set_target(restored,0);nyc_traffic_set_target(waiting,0);
    for(int i=0;i<120;++i){nyc_traffic_step(restored,-40,-40,.1);nyc_traffic_step(waiting,-40,-40,.1);}
    const auto n1=nyc_traffic_copy(restored,restoredPoses,NYC_TRAFFIC_CAPACITY),n2=nyc_traffic_copy(waiting,poses,NYC_TRAFFIC_CAPACITY);
    assert(n1==n2);
    for(uint32_t i=0;i<n1;++i){assert(restoredPoses[i].id==poses[i].id&&restoredPoses[i].x==poses[i].x&&restoredPoses[i].z==poses[i].z);}
    nyc_traffic_destroy(restored);
    nyc_traffic_destroy(waiting);
    // Player/parked avoidance on an isolated lane: deterministic restored
    // actor stops before the footprint, invalid replacement is atomic,
    // clearing the obstacle permits travel again.
    auto* blocked=nyc_traffic_create(lanes,3);assert(blocked);
    NYCTrafficCheckpointMeta bm{0,0,0,2,0,0};
    NYCTrafficCheckpointCar bc{0,1,0,0,-1,100,0,0};
    assert(nyc_traffic_restore(blocked,&bm,&bc,1));
    NYCDynamicCircle obstacle{0,10,2.0f};
    NYCDynamicCircle five[5]={obstacle,{100,100,2.35f},{120,100,.8f},{130,100,1.2f},{150,100,6.5f}};
    assert(nyc_traffic_set_obstacles(blocked,five,5));
    static_assert(NYC_TRAFFIC_OBSTACLE_CAPACITY==10);
    NYCDynamicCircle ten[NYC_TRAFFIC_OBSTACLE_CAPACITY+1] = {
        obstacle,{100,100,2.35f},{120,100,.8f},{130,100,1.2f},{150,100,6.5f},
        {170,100,2.7f},{180,100,2.8f},{190,100,2.6f},{200,100,3.0f},
        {210,100,3.15f},{220,100,3.15f}
    };
    assert(nyc_traffic_set_obstacles(blocked,ten,NYC_TRAFFIC_OBSTACLE_CAPACITY));
    assert(!nyc_traffic_set_obstacles(blocked,ten,NYC_TRAFFIC_OBSTACLE_CAPACITY+1));
    NYCDynamicCircle invalidObstacle{0,10,-1};
    assert(!nyc_traffic_set_obstacles(blocked,&invalidObstacle,1));
    for(int i=0;i<300;++i)nyc_traffic_step(blocked,0,0,.1);
    assert(nyc_traffic_copy(blocked,poses,NYC_TRAFFIC_CAPACITY)==1);
    assert(poses[0].x<-4.19f&&poses[0].x>-5.0f);
    assert(nyc_traffic_set_obstacles(blocked,nullptr,0));
    for(int i=0;i<100;++i)nyc_traffic_step(blocked,0,0,.1);
    assert(nyc_traffic_copy(blocked,poses,NYC_TRAFFIC_CAPACITY)==1&&poses[0].x>0);
    nyc_traffic_destroy(blocked);
    // A walking player's 0.35 m footprint must induce braking before
    // the next displacement intersects it, rather than merely clipping
    // a vehicle at the contact boundary. A lateral footprint must not
    // inhibit travel; clearing a footprint restores normal motion.
    auto* yielding=nyc_traffic_create(lanes,3);
    auto* lateral=nyc_traffic_create(lanes,3);
    assert(yielding&&lateral);
    NYCTrafficCheckpointCar approaching{0,1,0,0,-1,140,8,0};
    assert(nyc_traffic_restore(yielding,&bm,&approaching,1));
    assert(nyc_traffic_restore(lateral,&bm,&approaching,1));
    const NYCDynamicCircle walker{0,10,.35f},offLane{0,20,.35f};
    assert(nyc_traffic_set_obstacles(yielding,&walker,1));
    assert(nyc_traffic_set_obstacles(lateral,&offLane,1));
    nyc_traffic_step(yielding,0,10,.1);
    nyc_traffic_step(lateral,0,10,.1);
    NYCTrafficPose unobstructed[NYC_TRAFFIC_CAPACITY];
    assert(nyc_traffic_copy(yielding,poses,NYC_TRAFFIC_CAPACITY)==1);
    assert(nyc_traffic_copy(lateral,unobstructed,NYC_TRAFFIC_CAPACITY)==1);
    assert(poses[0].speed<8&&poses[0].speed>0&&poses[0].x>-10);
    assert(unobstructed[0].speed>8&&unobstructed[0].x>poses[0].x);
    for(int i=0;i<150;++i)nyc_traffic_step(yielding,0,10,.1);
    assert(nyc_traffic_copy(yielding,poses,NYC_TRAFFIC_CAPACITY)==1);
    assert(poses[0].x<=-2.55f&&poses[0].x>-2.75f&&poses[0].speed<.01f);
    assert(nyc_traffic_set_obstacles(yielding,nullptr,0));
    for(int i=0;i<80;++i)nyc_traffic_step(yielding,0,10,.1);
    assert(nyc_traffic_copy(yielding,poses,NYC_TRAFFIC_CAPACITY)==1);
    assert(poses[0].x>0&&poses[0].speed>0);
    nyc_traffic_destroy(yielding);
    nyc_traffic_destroy(lateral);
    std::cout<<"V15_PLAYER_ANTICIPATORY_YIELD PASS\n";
    // New crossing admission follows the conflicting signal; existing
    // reservations survive a phase flip and don't need a second green/WALK.
    auto*walkSignal=nyc_traffic_create(crossing,4);assert(walkSignal&&nyc_traffic_set_links(walkSignal,crossingLinks,2));
    nyc_traffic_set_target(walkSignal,0);
    assert(!nyc_traffic_try_crossing_entry(walkSignal,0,-5,0,5));
    for(int i=0;i<220;++i)nyc_traffic_step(walkSignal,0,0,.1);
    assert(nyc_traffic_try_crossing_entry(walkSignal,0,-5,0,5));
    for(int i=0;i<260;++i)nyc_traffic_step(walkSignal,0,0,.1);
    nyc_traffic_clear_crossings(walkSignal);
    assert(!nyc_traffic_try_crossing_entry(walkSignal,0,-5,0,5));
    assert(nyc_traffic_try_crossing(walkSignal,0,-5,0,5));
    nyc_traffic_destroy(walkSignal);
    // A crossing reservation blocks the lane until the pedestrian clears it.
    auto* crossingLease=nyc_traffic_create(lanes,3);assert(crossingLease);
    assert(nyc_traffic_restore(crossingLease,&bm,&bc,1));
    assert(nyc_traffic_try_crossing(crossingLease,0,5,0,15));
    assert(nyc_traffic_try_crossing(crossingLease,0,15,0,5)); // same corridor
    assert(!nyc_traffic_try_crossing(crossingLease,-50,5,-50,15)); // occupied by car
    assert(!nyc_traffic_try_crossing(crossingLease,0,0,0,100));
    assert(nyc_traffic_crossing_count(crossingLease)==1);
    assert(nyc_traffic_crossing_available(crossingLease,0,5,0,15));
    assert(!nyc_traffic_crossing_available(crossingLease,-50,5,-50,15));
    assert(!nyc_traffic_crossing_available(crossingLease,0,0,0,100));
    assert(nyc_traffic_curb_clear(crossingLease,250,15));
    assert(!nyc_traffic_curb_clear(crossingLease,-50,10));
    assert(!nyc_traffic_curb_clear(nullptr,250,15));
    assert(nyc_traffic_crossing_count(crossingLease)==1);
    // Failed renewal after a valid prefix must leave the *old* corridor
    // blocking the approaching vehicle, not the proposed distant corridor.
    const NYCTrafficCrossingSegment mixed[]={{250,5,250,15},{-50,5,-50,15}};
    const NYCTrafficCrossingSegment malformed[]={{250,5,250,15},{0,0,0,100}};
    assert(!nyc_traffic_replace_crossings(crossingLease,mixed,2));
    assert(!nyc_traffic_replace_crossings(crossingLease,malformed,2));
    assert(!nyc_traffic_replace_crossings(crossingLease,nullptr,1));
    assert(!nyc_traffic_replace_crossings(crossingLease,mixed,NYC_TRAFFIC_CROSSING_CAPACITY+1));
    assert(nyc_traffic_crossing_count(crossingLease)==1);
    for(int i=0;i<300;++i)nyc_traffic_step(crossingLease,0,0,.1);
    assert(nyc_traffic_copy(crossingLease,poses,NYC_TRAFFIC_CAPACITY)==1);
    assert(poses[0].x<-2.79f&&poses[0].x>-3.5f);
    // Valid replacement discards the old corridor, deduplicates reverse
    // traversal and preserves a second distinct corridor.
    const NYCTrafficCrossingSegment replacement[]={{250,5,250,15},{250,15,250,5},{300,5,300,15}};
    assert(nyc_traffic_replace_crossings(crossingLease,replacement,3));
    assert(nyc_traffic_crossing_count(crossingLease)==2);
    for(int i=0;i<100;++i)nyc_traffic_step(crossingLease,0,0,.1);
    assert(nyc_traffic_copy(crossingLease,poses,NYC_TRAFFIC_CAPACITY)==1&&poses[0].x>0);
    assert(nyc_traffic_replace_crossings(crossingLease,nullptr,0));
    assert(nyc_traffic_crossing_count(crossingLease)==0);
    assert(!nyc_traffic_replace_crossings(nullptr,nullptr,0));
    nyc_traffic_destroy(crossingLease);
    // A car occupies only the already-traversed crossing prefix. The
    // real native transaction may reserve the remaining segment without
    // granting a new full-route entry or moving the car through the lease.
    auto*receding=nyc_traffic_create(lanes,3);assert(receding);
    assert(nyc_traffic_restore(receding,&bm,&bc,1));
    const NYCTrafficCrossingSegment fullCrossing[]={{-50,10,0,10}};
    const NYCTrafficCrossingSegment remainingCrossing[]={{-35,10,0,10}};
    assert(!nyc_traffic_replace_crossings(receding,fullCrossing,1));
    assert(nyc_traffic_replace_crossings(receding,remainingCrossing,1));
    assert(nyc_traffic_crossing_count(receding)==1);
    assert(!nyc_traffic_try_crossing_entry(receding,-50,10,0,10));
    assert(!nyc_traffic_replace_crossings(receding,fullCrossing,1));
    assert(nyc_traffic_crossing_count(receding)==1);
    for(int i=0;i<300;++i)nyc_traffic_step(receding,0,0,.1);
    assert(nyc_traffic_copy(receding,poses,NYC_TRAFFIC_CAPACITY)==1);
    assert(poses[0].x<-37.79f&&poses[0].x>-39.0f);
    nyc_traffic_destroy(receding);
    std::cout<<"V15_RECEDING_CROSSING_NATIVE PASS retained_suffix=true blocked_new_entry=true\n";
    // Regression: the corner of a conservative connector hull can overlap
    // an active crossing even when every sampled centerline segment misses it.
    // New connector admission must not invalidate the renewed lease.
    auto* symmetric=nyc_traffic_create(connected,2);assert(symmetric);
    assert(nyc_traffic_set_links(symmetric,&link,1));
    NYCTrafficCheckpointCar atEnd{0,1,0,0,-1,100,0,0};
    assert(nyc_traffic_restore(symmetric,&bm,&atEnd,1));
    for(int i=0;i<120;++i){
        nyc_traffic_clear_crossings(symmetric);
        assert(nyc_traffic_try_crossing(symmetric,0,7,0,8));
        nyc_traffic_step(symmetric,0,0,.1);
        assert(nyc_traffic_completed_turns(symmetric)==0);
    }
    assert(nyc_traffic_stats(symmetric).tick==120);
    nyc_traffic_clear_crossings(symmetric);
    for(int i=0;i<150;++i)nyc_traffic_step(symmetric,0,0,.1);
    assert(nyc_traffic_completed_turns(symmetric)>0);
    nyc_traffic_destroy(symmetric);
    auto* fleet=nyc_traffic_create(lanes,3);assert(fleet);
    nyc_traffic_enable_fleet(fleet,1);
    assert(nyc_traffic_vehicle_kind(12,1)==3&&nyc_traffic_vehicle_kind(7,1)==2&&nyc_traffic_vehicle_kind(5,1)==1);
    assert(nyc_traffic_vehicle_kind(12,0)==0);
    assert(nyc_traffic_vehicle_radius(fleet,12)>6&&nyc_traffic_vehicle_radius(fleet,7)>2.6);
    NYCTrafficCheckpointMeta fm{0,0,0,13,0,0};
    NYCTrafficCheckpointCar fc{0,12,0,0,-1,100,0,0};
    assert(nyc_traffic_restore(fleet,&fm,&fc,1));
    for(int i=0;i<10;++i)nyc_traffic_step(fleet,0,0,.1);
    assert(nyc_traffic_copy(fleet,poses,NYC_TRAFFIC_CAPACITY)==1&&poses[0].speed<1.2&&poses[0].speed>1);
    // Stop on a deterministic long service lane; continue after dwell,
    // and restore exact route/dwell state through the versioned extension.
    for(int i=0;i<300;++i){
        nyc_traffic_step(fleet,0,0,.1);
        nyc_traffic_copy(fleet,poses,NYC_TRAFFIC_CAPACITY);
        if(poses[0].x>14.97f&&poses[0].x<15.01f&&poses[0].speed==0)break;
    }
    assert(poses[0].x>14.97f&&poses[0].x<15.01f&&poses[0].speed==0);
    NYCTrafficCheckpointMeta dwellMeta{};NYCTrafficCheckpointCar dwellCars[NYC_TRAFFIC_CAPACITY]{};
    uint32_t words[NYC_TRAFFIC_TRIP_WORD_CAPACITY]{};
    auto dwellCount=nyc_traffic_capture(fleet,&dwellMeta,dwellCars,NYC_TRAFFIC_CAPACITY);
    auto wordCount=nyc_traffic_capture_trips(fleet,words,NYC_TRAFFIC_TRIP_WORD_CAPACITY);
    assert(dwellCount==1&&wordCount>=12);
    assert(nyc_traffic_bus_door(fleet,12)==0&&nyc_traffic_bus_dwell(fleet,12)==80);
    assert(nyc_traffic_bus_door(fleet,1)==0);
    auto* resumedBus=nyc_traffic_create(lanes,3);assert(resumedBus);
    nyc_traffic_enable_fleet(resumedBus,1);
    assert(nyc_traffic_restore(resumedBus,&dwellMeta,dwellCars,dwellCount));
    assert(nyc_traffic_restore_trips(resumedBus,words,wordCount));
    auto oldVersion=words[0];words[0]=99;
    assert(!nyc_traffic_restore_trips(resumedBus,words,wordCount));words[0]=oldVersion;
    bool opened=false,closed=false;
    for(int i=0;i<150;++i){
        nyc_traffic_step(fleet,0,0,.1);nyc_traffic_step(resumedBus,0,0,.1);
        const float phase=nyc_traffic_bus_door(fleet,12);
        assert(phase==nyc_traffic_bus_door(resumedBus,12)&&phase>=0&&phase<=1);
        assert(nyc_traffic_bus_dwell(fleet,12)==nyc_traffic_bus_dwell(resumedBus,12));
        if(phase>=.99f)opened=true;
        if(opened&&phase==0)closed=true;
        assert(nyc_traffic_copy(fleet,poses,NYC_TRAFFIC_CAPACITY)==1);
        assert(nyc_traffic_copy(resumedBus,restoredPoses,NYC_TRAFFIC_CAPACITY)==1);
        assert(poses[0].x==restoredPoses[0].x&&poses[0].speed==restoredPoses[0].speed);
    }
    assert(poses[0].x>15.5f&&opened&&closed);
    nyc_traffic_destroy(resumedBus);
    nyc_traffic_destroy(fleet);
    // Explicit stop table overrides legacy percentage-based stop positions.
    auto*curb=nyc_traffic_create(lanes,3);assert(curb);
    nyc_traffic_enable_fleet(curb,1);
    const NYCTransitStop validStop{0,130},invalidStop{0,299};
    assert(nyc_traffic_set_transit_stops(curb,&validStop,1));
    assert(!nyc_traffic_set_transit_stops(curb,&invalidStop,1));
    assert(nyc_traffic_restore(curb,&fm,&fc,1));
    assert(!nyc_traffic_set_transit_stops(curb,nullptr,0));
    for(int i=0;i<400;++i){
        nyc_traffic_step(curb,0,0,.1);
        if(nyc_traffic_bus_dwell(curb,12))break;
    }
    assert(nyc_traffic_bus_dwell(curb,12)>0);
    assert(nyc_traffic_copy(curb,poses,NYC_TRAFFIC_CAPACITY)==1&&std::abs(poses[0].x+20)<.03f);
    nyc_traffic_destroy(curb);
    // Real directed OD path through multiple connectors, not local greedy choice.
    const NYCLane odLanes[]={{0,0,1,0,20},{30,0,1,0,20},{60,0,1,0,20},{90,0,1,0,20},{0,40,1,0,20}};
    const NYCLaneLink odLinks[]={{0,1,20,0,23,0,27,0,30,0},{1,2,50,0,53,0,57,0,60,0},{2,3,80,0,83,0,87,0,90,0}};
    auto*od=nyc_traffic_create(odLanes,5);assert(od&&nyc_traffic_set_links(od,odLinks,3));
    uint32_t route[8]{};
    assert(nyc_traffic_route(od,0,3,route,8)==4&&route[0]==0&&route[1]==1&&route[2]==2&&route[3]==3);
    assert(nyc_traffic_route(od,3,0,route,8)==0);
    assert(nyc_traffic_route(od,0,4,route,8)==0);
    assert(nyc_traffic_route(od,0,3,route,2)==0);
    nyc_traffic_destroy(od);
    const NYCLane loopLanes[]={{0,0,1,0,100},{100,20,-1,0,100}};
    const NYCLaneLink loopLinks[]={{0,1,100,0,110,0,110,20,100,20},{1,0,0,20,-10,20,-10,0,0,0}};
    auto*loop=nyc_traffic_create(loopLanes,2);assert(loop&&nyc_traffic_set_links(loop,loopLinks,2));
    nyc_traffic_enable_fleet(loop,1);
    const NYCTransitStop loopStops[]={{0,40},{1,40}};
    assert(nyc_traffic_set_transit_stops(loop,loopStops,2));
    const uint32_t fixed[]={1,2,2,0,1,2,1,0},badFixed[]={1,2,2,0,1,2,1,1};
    assert(nyc_traffic_set_transit_lines(loop,fixed,8));
    assert(!nyc_traffic_set_transit_lines(loop,badFixed,8));
    NYCTrafficCheckpointCar loopCar{0,12,0,0,-1,35,0,0};
    assert(nyc_traffic_restore(loop,&fm,&loopCar,1));
    NYCTransitServicePose service{};
    assert(!nyc_traffic_bus_service(nullptr,12,&service));
    assert(!nyc_traffic_bus_service(loop,12,nullptr));
    assert(!nyc_traffic_bus_service(loop,1,&service));
    bool first=false,second=false,again=false,seenOutbound=false,seenInbound=false,seenDwell=false;
    for(int i=0;i<1800;++i){
        nyc_traffic_step(loop,50,10,.1);
        assert(nyc_traffic_copy(loop,poses,NYC_TRAFFIC_CAPACITY)==1);
        if(nyc_traffic_bus_service(loop,12,&service)){
            assert(service.count==2&&service.cursor<service.count);
            assert(service.currentLane==poses[0].lane);
            assert(service.originLane!=service.destinationLane);
            assert(service.originLane<2&&service.destinationLane<2);
            assert(service.currentLane==(service.cursor==0?service.originLane:service.destinationLane));
            assert(service.dwell==nyc_traffic_bus_dwell(loop,12));
            seenOutbound|=service.originLane==0;
            seenInbound|=service.originLane==1;
            seenDwell|=service.dwell>0;
        }
        if(nyc_traffic_bus_dwell(loop,12)){
            if(poses[0].lane==0){if(second)again=true;first=true;}
            if(poses[0].lane==1&&first)second=true;
        }
        if(again)break;
    }
    assert(first&&second&&again&&seenOutbound&&seenInbound&&seenDwell);
    nyc_traffic_destroy(loop);
    // Player passenger lease uses the existing moving service actor, not
    // a new car or a separate route simulation.
    auto*ride=nyc_traffic_create(loopLanes,2);
    assert(ride&&nyc_traffic_set_links(ride,loopLinks,2));
    nyc_traffic_enable_fleet(ride,1);
    assert(nyc_traffic_set_transit_stops(ride,loopStops,2));
    assert(nyc_traffic_set_transit_lines(ride,fixed,8));
    assert(nyc_traffic_restore(ride,&fm,&loopCar,1));
    NYCTransitPassengerPose passenger{};
    assert(nyc_traffic_passenger_pose(ride,0,&passenger)==NYC_PASSENGER_INVALID);
    assert(nyc_traffic_passenger_pose(ride,99,&passenger)==NYC_PASSENGER_STALE);
    assert(nyc_traffic_passenger_board(ride,12,0,1,12,0,0,&passenger)==NYC_PASSENGER_INVALID);
    bool boarded=false,travelled=false,exited=false;
    uint64_t token=0;
    double startX=0,startZ=0;
    for(int i=0;i<1800;++i){
        nyc_traffic_step(ride,50,10,.1);
        assert(nyc_traffic_copy(ride,poses,NYC_TRAFFIC_CAPACITY)==1);
        const auto p=poses[0];
        if(!boarded){
            NYCTransitServicePose servicePose{};
            if(!nyc_traffic_bus_service(ride,12,&servicePose)||
               servicePose.originLane!=0||servicePose.cursor!=0||
               nyc_traffic_bus_door(ride,12)<.999f)continue;
            const double angle=3.14159265358979323846-p.heading;
            const double doorX=p.x-1.45*std::cos(angle)+4.86*std::sin(angle);
            const double doorZ=p.z+1.45*std::sin(angle)+4.86*std::cos(angle);
            assert(nyc_traffic_passenger_board(ride,12,1,0,0,doorX,doorZ,&passenger)==NYC_PASSENGER_WRONG_SERVICE);
            assert(nyc_traffic_passenger_board(ride,12,0,1,0,doorX+20,doorZ,&passenger)==NYC_PASSENGER_TOO_FAR);
            assert(nyc_traffic_passenger_board(ride,12,0,1,11,doorX,doorZ,&passenger)==NYC_PASSENGER_OK);
            token=passenger.token;
            assert(token>0&&passenger.actor==12&&passenger.seat==11);
            assert(passenger.currentLane==0&&passenger.atDestination==0);
            assert(nyc_traffic_passenger_board(ride,12,0,1,0,doorX,doorZ,&passenger)==NYC_PASSENGER_BUSY);
            assert(nyc_traffic_passenger_pose(ride,token+1,&passenger)==NYC_PASSENGER_STALE);
            assert(nyc_traffic_passenger_exit(ride,token,0,&passenger)==NYC_PASSENGER_OK);
            assert(nyc_traffic_passenger_pose(ride,token,&passenger)==NYC_PASSENGER_OK);
            startX=passenger.seatX;startZ=passenger.seatZ;
            boarded=true;
        }else{
            assert(nyc_traffic_passenger_pose(ride,token,&passenger)==NYC_PASSENGER_OK);
            assert(passenger.actor==12&&passenger.token==token);
            assert(std::isfinite(passenger.seatX)&&std::isfinite(passenger.seatZ));
            if(std::hypot(passenger.seatX-startX,passenger.seatZ-startZ)>10)travelled=true;
            if(passenger.speed>.1){
                assert(nyc_traffic_passenger_exit(ride,token,1,&passenger)==NYC_PASSENGER_DOORS_CLOSED);
            }
            if(passenger.atDestination){
                assert(travelled);
                assert(nyc_traffic_passenger_exit(ride,token,0,&passenger)==NYC_PASSENGER_OK);
                assert(nyc_traffic_passenger_exit(ride,token,1,&passenger)==NYC_PASSENGER_OK);
                assert(nyc_traffic_passenger_pose(ride,token,&passenger)==NYC_PASSENGER_STALE);
                assert(!nyc_traffic_passenger_abort(ride,token));
                exited=true;
                break;
            }
        }
    }
    assert(boarded&&travelled&&exited);
    nyc_traffic_destroy(ride);
    NYCLane bad{0,0,0,0,10};assert(!nyc_traffic_create(&bad,1));
    std::cout<<"V8 traffic bounded population, lane gap and distant eviction PASS\n";
}
