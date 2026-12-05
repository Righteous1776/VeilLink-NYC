#include "../../Engine/Native/Interop/NYCNativeCore.h"
#include <cassert>
#include <cmath>
#include <limits>
#include <set>
#include <utility>
#include <iostream>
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
    NYCTile one{};assert(nyc_world_copy_tiles(w,&one,1)==1);
    assert(nyc_world_copy_tiles(w,nullptr,1)==0);
    nyc_world_destroy(w);nyc_world_destroy(nullptr);
    std::cout<<"V8 world streaming: bounded admission, eviction, reversal, invalid input, trim PASS\n";
}
