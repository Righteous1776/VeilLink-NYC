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
    const NYCLane separate[]={{-100,-50,1,0,100},{10,-40,0,1,80},{-100,50,1,0,100},{10,60,0,1,80}};
    const NYCLaneLink separateLinks[]={{0,1,0,-50,8,-50,10,-48,10,-40},{2,3,0,50,8,50,10,52,10,60}};
    auto*parallel=nyc_traffic_create(separate,4);assert(parallel);
    assert(nyc_traffic_set_links(parallel,separateLinks,2));
    for(int i=0;i<1000;++i)nyc_traffic_step(parallel,-45,0,.1);
    assert(nyc_traffic_completed_turns(parallel)>=2);
    assert(nyc_traffic_peak_concurrent_turns(parallel)>=2);
    nyc_traffic_destroy(parallel);
    NYCLane bad{0,0,0,0,10};assert(!nyc_traffic_create(&bad,1));
    std::cout<<"V8 traffic bounded population, lane gap and distant eviction PASS\n";
}
