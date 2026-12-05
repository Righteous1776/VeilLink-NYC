#include "../Interop/NYCNativeCore.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <new>
#include <cstdlib>

namespace {
constexpr int capacity = NYC_TILE_CAPACITY;
constexpr double cell = 64.0, worldLimit = 1000000.0, speed = 44.4444444444;
constexpr double step = 1.0 / 60.0;
struct Slot { NYCTile tile{}; bool used=false; };
struct Request { int x,z,priority; uint32_t state; };
int tileIndex(double v) { return static_cast<int>(std::floor(v / cell)); }
int distance(int x,int z,int cx,int cz) { return std::max(std::abs(x-cx),std::abs(z-cz)); }
double safe(double v) { return std::isfinite(v) ? std::clamp(v,-1.0,1.0) : 0.0; }
}
struct NYCWorld {
    std::array<Slot,capacity> slots{};
    NYCWorldStats stats{};
    double accumulator=0;
    bool trim=false;
    void plan() {
        const int cx=tileIndex(stats.x), cz=tileIndex(stats.z);
        // Three seconds of velocity-based lookahead; bounded square around player.
        const int fx=std::clamp(tileIndex(stats.x+stats.vx*3.0)-cx,-3,3);
        const int fz=std::clamp(tileIndex(stats.z+stats.vz*3.0)-cz,-3,3);
        std::array<Request,81> requests{};
        size_t n=0;
        for(int dz=-4;dz<=4;++dz) for(int dx=-4;dx<=4;++dx) {
            const int d=distance(dx,dz,0,0);
            const bool ahead=!trim && (fx||fz) && distance(dx,dz,fx,fz)<=1;
            if(d>(trim?1:2) && !ahead) continue;
            const uint32_t state=d<=1?NYC_TILE_ACTIVE:d<=2?NYC_TILE_RESIDENT:NYC_TILE_PREFETCH;
            requests[n++]={cx+dx,cz+dz,static_cast<int>(state)*100+d*10+distance(dx,dz,fx,fz),state};
        }
        std::sort(requests.begin(),requests.begin()+n,[](const Request&a,const Request&b){
            if(a.priority!=b.priority)return a.priority<b.priority;
            if(a.x!=b.x)return a.x<b.x;
            return a.z<b.z;
        });
        // Hysteresis: retain visited cells within radius 3 unless under pressure.
        for(auto &s:slots) if(s.used) {
            const auto it=std::find_if(requests.begin(),requests.begin()+n,[&](const Request&r){return r.x==s.tile.x&&r.z==s.tile.z;});
            if(it!=requests.begin()+n) s.tile.state=it->state;
            else if(!trim&&distance(s.tile.x,s.tile.z,cx,cz)<=3) s.tile.state=NYC_TILE_CACHED;
            else {s.used=false;++stats.evicted;}
        }
        unsigned admits=0; stats.pending=0;
        for(size_t i=0;i<n;++i) {
            const auto &r=requests[i];
            if(std::any_of(slots.begin(),slots.end(),[&](const Slot&s){return s.used&&s.tile.x==r.x&&s.tile.z==r.z;})) continue;
            if(admits>=4){++stats.pending;continue;}
            auto free=std::find_if(slots.begin(),slots.end(),[](const Slot&s){return !s.used;});
            if(free==slots.end()) {
                free=std::find_if(slots.begin(),slots.end(),[](const Slot&s){return s.used&&s.tile.state==NYC_TILE_CACHED;});
                if(free==slots.end()){++stats.pending;continue;}
                ++stats.evicted;
            }
            // Prototype logical cell admission; real I/O/GPU residency is not claimed.
            free->used=true;free->tile={r.x,r.z,r.state,0};++stats.loaded;++admits;
        }
        stats.count=stats.active=0;
        for(const auto&s:slots)if(s.used){++stats.count;if(s.tile.state==NYC_TILE_ACTIVE)++stats.active;}
    }
};
extern "C" NYCWorld *nyc_world_create(void) { return new(std::nothrow) NYCWorld{}; }
extern "C" void nyc_world_destroy(NYCWorld*w){delete w;}
extern "C" void nyc_world_step(NYCWorld*w,double x,double z,double dt){
    if(!w||!std::isfinite(dt)||dt<=0)return;
    x=safe(x);z=safe(z);
    const double length=std::hypot(x,z);
    if(length>1){x/=length;z/=length;}
    w->accumulator+=std::min(dt,0.1);
    for(int i=0;i<6&&w->accumulator>=step-1e-12;++i){
        w->accumulator=std::max(0.0,w->accumulator-step);
        auto&s=w->stats;
        s.vx=x*speed;s.vz=z*speed;
        s.x=std::clamp(s.x+s.vx*step,-worldLimit,worldLimit);
        s.z=std::clamp(s.z+s.vz*step,-worldLimit,worldLimit);
        ++s.tick;w->plan();
    }
}
extern "C" void nyc_world_trim(NYCWorld*w){if(w){w->trim=true;w->plan();}}
extern "C" NYCWorldStats nyc_world_stats(const NYCWorld*w){return w?w->stats:NYCWorldStats{};}
extern "C" uint32_t nyc_world_copy_tiles(const NYCWorld*w,NYCTile*out,uint32_t cap){
    if(!w||!out)return 0;
    uint32_t n=0;
    for(const auto&s:w->slots)if(s.used&&n<cap)out[n++]=s.tile;
    return n;
}
