#include "../Interop/NYCNativeCore.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <map>
#include <memory>
#include <vector>
namespace {
constexpr double cell=64,keep=224,spawnNear=35,spawnFar=175,spacing=9;
constexpr int cap=NYC_TRAFFIC_CAPACITY;
using Key=std::pair<int,int>;
Key key(double x,double z){return {int(std::floor(x/cell)),int(std::floor(z/cell))};}
struct Car {bool used=false;uint32_t lane=0,id=0;double s=0,v=0;};
}
struct NYCTraffic {
    std::vector<NYCLane> lanes;
    std::map<Key,std::vector<uint32_t>> index;
    std::array<Car,cap> cars{};
    double accumulator=0;
    uint32_t nextID=1;
    size_t cursor=0;
    NYCTrafficPose pose(const Car&c) const {
        const auto&l=lanes[c.lane];
        return {float(l.x+l.dx*c.s),float(l.z+l.dz*c.s),float(std::atan2(l.dx,-l.dz)),float(c.v),c.id,c.lane};
    }
    void tick(double x,double z) {
        for(auto&c:cars)if(c.used){
            const auto p=pose(c);
            if(std::hypot(p.x-x,p.z-z)>keep)c.used=false;
        }
        // Synchronous following: compute all advances before mutating positions.
        std::array<double,cap> advances{},velocities{};
        for(size_t i=0;i<cars.size();++i){
            const auto&c=cars[i];if(!c.used)continue;
            const auto&l=lanes[c.lane];
            double gap=std::max(0.0,double(l.length)-2.5-c.s);
            for(const auto&o:cars)if(o.used&&o.lane==c.lane&&o.s>c.s)
                gap=std::min(gap,std::max(0.0,o.s-c.s-spacing));
            const double desired=std::min(11.0,std::sqrt(2.0*3.0*gap));
            velocities[i]=std::clamp(desired,c.v-.45,c.v+.2);
            advances[i]=std::min(gap,std::max(0.0,velocities[i])*.1);
        }
        for(size_t i=0;i<cars.size();++i)if(cars[i].used){cars[i].s+=advances[i];cars[i].v=advances[i]*10;}
        const auto [cx,cz]=key(x,z);
        std::vector<uint32_t> candidates;
        for(int dx=-3;dx<=3;++dx)for(int dz=-3;dz<=3;++dz){
            const auto it=index.find({cx+dx,cz+dz});
            if(it!=index.end())candidates.insert(candidates.end(),it->second.begin(),it->second.end());
        }
        std::sort(candidates.begin(),candidates.end());candidates.erase(std::unique(candidates.begin(),candidates.end()),candidates.end());
        if(candidates.empty())return;
        // At most two admissions per tick; no near-player respawn.
        unsigned added=0;
        for(size_t j=0;j<candidates.size()&&added<2;++j){
            auto free=std::find_if(cars.begin(),cars.end(),[](const Car&c){return !c.used;});
            if(free==cars.end())break;
            uint32_t id=candidates[(cursor+j)%candidates.size()];
            const auto&l=lanes[id];if(l.length<12)continue;
            double s=std::clamp((x-l.x)*l.dx+(z-l.z)*l.dz+55.0,5.0,double(l.length)-5.0);
            const double px=l.x+l.dx*s,pz=l.z+l.dz*s,dist=std::hypot(px-x,pz-z);
            if(dist<spawnNear||dist>spawnFar)continue;
            bool clear=true;
            for(const auto&o:cars)if(o.used){auto p=pose(o);if(std::hypot(p.x-px,p.z-pz)<spacing){clear=false;break;}}
            if(!clear)continue;
            *free={true,id,nextID++,s,0};++added;
        }
        cursor=(cursor+17)%candidates.size();
    }
};
extern "C" NYCTraffic *nyc_traffic_create(const NYCLane *lanes,uint32_t count){
    if(!lanes||!count||count>100000)return nullptr;
    try{
        auto t=std::make_unique<NYCTraffic>();
        t->lanes.assign(lanes,lanes+count);
        size_t memberships=0;
        for(uint32_t i=0;i<count;++i){
            const auto&l=lanes[i];
            if(!std::isfinite(l.x)||!std::isfinite(l.z)||!std::isfinite(l.dx)||!std::isfinite(l.dz)||!std::isfinite(l.length)||
              std::abs(l.x)>1e6||std::abs(l.z)>1e6||std::abs(std::hypot(l.dx,l.dz)-1)>1e-4||l.length<=0||l.length>10000)return nullptr;
            // Sample at <= 32m and include neighboring cells to avoid missed corners.
            int n=std::max(1,int(std::ceil(l.length/32)));
            std::vector<Key> keys;
            for(int j=0;j<=n;++j){
                double s=double(l.length)*j/n;
                auto [x,z]=key(l.x+l.dx*s,l.z+l.dz*s);
                for(int dx=-1;dx<=1;++dx)for(int dz=-1;dz<=1;++dz)keys.emplace_back(x+dx,z+dz);
            }
            std::sort(keys.begin(),keys.end());keys.erase(std::unique(keys.begin(),keys.end()),keys.end());
            memberships+=keys.size();if(memberships>4000000)return nullptr;
            for(const auto&k:keys)t->index[k].push_back(i);
        }
        return t.release();
    }catch(...){return nullptr;}
}
extern "C" void nyc_traffic_destroy(NYCTraffic*t){delete t;}
extern "C" void nyc_traffic_step(NYCTraffic*t,double x,double z,double dt){
    if(!t||!std::isfinite(x)||!std::isfinite(z)||!std::isfinite(dt)||std::abs(x)>1e6||std::abs(z)>1e6||dt<=0)return;
    t->accumulator+=std::min(dt,.25);
    for(int i=0;i<3&&t->accumulator>=.1-1e-10;++i){t->accumulator=std::max(0.0,t->accumulator-.1);t->tick(x,z);}
}
extern "C" uint32_t nyc_traffic_copy(const NYCTraffic*t,NYCTrafficPose*out,uint32_t capacity){
    if(!t||!out)return 0;
    uint32_t n=0;for(const auto&c:t->cars)if(c.used&&n<capacity)out[n++]=t->pose(c);return n;
}
