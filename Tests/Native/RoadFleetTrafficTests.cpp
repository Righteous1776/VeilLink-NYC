#include "../../Engine/Native/Interop/NYCNativeCore.h"
#include "../../Engine/Native/World/NYCV15RoadFleet.h"
#include <array>
#include <cassert>
#include <cmath>
#include <iostream>
#include <memory>
#include <set>
namespace{
using T=std::unique_ptr<NYCTraffic,decltype(&nyc_traffic_destroy)>;
constexpr uint32_t all=62;
T make(uint32_t mask){
    const NYCLane lanes[]={{-150,10,1,0,300},{-150,30,1,0,300},{-150,50,1,0,300},
                          {-150,70,1,0,300},{-150,90,1,0,300}};
    T t(nyc_traffic_create(lanes,5),nyc_traffic_destroy);
    assert(t);nyc_traffic_enable_fleet(t.get(),1);
    assert(nyc_traffic_configure_road_families(t.get(),mask));
    return t;
}
void same(double a,double b){assert(std::abs(a-b)<1e-6);}
}
int main(){
    std::array<uint32_t,6> ids{};
    auto t=make(all);
    assert(nyc_traffic_road_family_mask(t.get())==all);
    assert(!nyc_traffic_configure_road_families(t.get(),1));
    std::array<int,6> counts{};
    for(uint32_t id=1;id<10001;++id){
        const auto kind=nyc_traffic_vehicle_kind(id,1);
        const auto family=nyc_traffic_road_family_for_id(id,1,all);
        NYCTrafficVehicleSpec spec{};
        assert(nyc_traffic_vehicle_spec(t.get(),id,&spec)&&spec.kind==kind&&spec.family==family);
        if(kind!=0){
            assert(family==UINT32_MAX);
            continue;
        }
        assert(family<=5);
        ++counts[family];if(ids[family]==0)ids[family]=id;
        NYCRoadDriveProfile p{};
        assert(nyc_road_drive_profile(family,&p));
        same(spec.halfX,p.halfX);same(spec.halfZ,p.halfZ);
        same(spec.halfTrack,p.halfTrack);same(spec.halfWheelbase,p.halfWheelbase);
        same(spec.wheelRadius,p.wheelRadius);
        assert(spec.speedLimit<=11);
        if(family!=0){
            assert(spec.radius>=std::hypot(p.halfX,p.halfZ));
            assert(nyc_traffic_road_family_for_id(id,1,0)==0);
            assert(nyc_traffic_road_family_for_id(id,1,1u<<family)==family);
        }
    }
    for(uint32_t i=0;i<=5;++i){assert(counts[i]>0);assert(ids[i]>0);}
    assert(counts[0]>counts[1]+counts[2]+counts[3]+counts[4]+counts[5]);
    // Restore five actual NPCs, one of every new family, in separate lanes.
    std::array<NYCTrafficCheckpointCar,5> rows{};
    uint32_t maxID=0;
    for(uint32_t i=0;i<rows.size();++i){
        rows[i]={i,ids[i+1],i,0,-1,85,0,0};
        maxID=std::max(maxID,ids[i+1]);
    }
    NYCTrafficCheckpointMeta meta{0,0,0,maxID+1,0,5};
    NYCTrafficFleetPolicy policy{1,1,all};
    assert(!nyc_traffic_restore(t.get(),&meta,rows.data(),rows.size()));
    assert(nyc_traffic_restore_fleet(t.get(),&policy,&meta,rows.data(),rows.size()));
    assert(!nyc_traffic_configure_road_families(t.get(),0));
    for(int i=0;i<40;++i)nyc_traffic_step(t.get(),-30,50,.1);
    std::array<NYCTrafficPose,NYC_TRAFFIC_CAPACITY> poses{};
    auto n=nyc_traffic_copy(t.get(),poses.data(),poses.size());
    std::set<uint32_t> moved;
    for(uint32_t i=0;i<n;++i){
        const auto&p=poses[i];
        NYCTrafficVehicleSpec spec{};
        assert(nyc_traffic_vehicle_spec(t.get(),p.id,&spec));
        if(spec.family>=1&&spec.family<=5){
            assert(p.x>-65&&p.speed>0&&p.speed<=11.0001);
            moved.insert(spec.family);
        }
    }
    assert(moved.size()==5);
    NYCTrafficFleetPolicy saved{};
    NYCTrafficCheckpointMeta snapshot{};
    std::array<NYCTrafficCheckpointCar,NYC_TRAFFIC_CAPACITY> cars{};
    auto count=nyc_traffic_capture_fleet(t.get(),&saved,&snapshot,cars.data(),cars.size());
    assert(count==5&&saved.schema==1&&saved.roadFamilyMask==all);
    assert(nyc_traffic_capture(t.get(),&snapshot,cars.data(),cars.size())==0);
    auto replay=make(all),wrong=make(2);
    assert(!nyc_traffic_restore_fleet(wrong.get(),&saved,&snapshot,cars.data(),count));
    assert(nyc_traffic_restore_fleet(replay.get(),&saved,&snapshot,cars.data(),count));
    std::array<NYCTrafficPose,NYC_TRAFFIC_CAPACITY> restored{};
    assert(nyc_traffic_copy(replay.get(),restored.data(),restored.size())==n);
    for(uint32_t i=0;i<n;++i){
        assert(poses[i].id==restored[i].id);
        same(poses[i].x,restored[i].x);same(poses[i].speed,restored[i].speed);
        assert(nyc_traffic_road_family_for_id(poses[i].id,1,all)==
               nyc_traffic_road_family_for_id(restored[i].id,1,all));
    }
    auto legacy=make(0);
    assert(nyc_traffic_road_family_mask(legacy.get())==0);
    for(uint32_t id=1;id<1000;++id){
        NYCTrafficVehicleSpec spec{};
        assert(nyc_traffic_vehicle_spec(legacy.get(),id,&spec));
        if(spec.kind==0)assert(spec.family==0&&spec.radius==2.2);
    }
    assert(!nyc_traffic_vehicle_spec(t.get(),0,nullptr));
    std::cout<<"V15 ROAD FLEET NPC PASS all five new families advanced in traffic; shared player dimensions, city speed cap, stable IDs and policy-qualified checkpoint\n";
}
