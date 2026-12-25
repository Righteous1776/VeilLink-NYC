#include "../Interop/NYCNativeCore.h"
#include "NYCV15RoadSupport.h"
#include "NYCV15PlayerHandling.h"
#include "NYCV15RoadFleet.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <new>
#include <cstdlib>
#include <map>
#include <vector>
#include <utility>
#include <limits>

namespace {
constexpr int capacity = NYC_TILE_CAPACITY;
constexpr double cell = 64.0, worldLimit = 1000000.0, speed = 44.4444444444;
constexpr double step = 1.0 / 60.0;
constexpr double carRadius=1.05, walkRadius=.30, maxDriveSpeed=32.0;
struct PhysicsCell {
    std::vector<NYCObstacle> boxes;
    std::vector<NYCGroundTriangle> ground;
    std::vector<NYCAirObstacle> air;
    bool airReady=false,surveyedGround=false,layeredGround=false;
    uint32_t terrainEnd=0,roadEnd=0;
    std::vector<std::vector<uint32_t>> groundBins;
    // Never appended to ordinary ground. The candidate shares residency,
    // transfer and retirement with its exact base cell.
    std::vector<NYCBridgeContactTriangle> bridge;
    uint64_t bridgeGeneration=0;
};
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
    uint32_t pressure=0;
    std::map<std::pair<int,int>,PhysicsCell> physics;
    std::array<NYCDynamicCircle,NYC_DYNAMIC_CAPACITY> dynamic{};
    uint32_t dynamicCount=0;
    std::array<NYCObstacle,NYC_DYNAMIC_VEHICLE_CAPACITY> dynamicVehicles{};
    uint32_t dynamicVehicleCount=0;
    uint32_t driveFamily=NYC_FLEET_SEDAN;
    const nyc15fleet::Profile& profile()const{return nyc15fleet::get(driveFamily);}
    // Four-axis separating-axis test for two oriented vehicle bodies.
    // The player's local dimensions match the source sedan BODY_SPECS.
    // Positive gap = separated; negative = minimum-axis penetration.
    // Circle-only actors use the same profile's oriented body.
    double bodyGap(const NYCObstacle&b,double x,double z,double heading)const{
        const double dx=x-b.x,dz=z-b.z;
        const double a=3.141592653589793-heading;
        const double ac=std::cos(a),as=std::sin(a),bc=std::cos(b.yaw),bs=std::sin(b.yaw);
        const auto&p=profile();
        const double playerHalfX=p.halfX,playerHalfZ=p.halfZ;
        const double alignment=std::abs(ac*bc+as*bs);
        const double cross=std::abs(as*bc-ac*bs);
        const double onAX=std::abs(dx*ac-dz*as)-playerHalfX-b.halfX*alignment-b.halfZ*cross;
        const double onAZ=std::abs(dx*as+dz*ac)-playerHalfZ-b.halfX*cross-b.halfZ*alignment;
        const double onBX=std::abs(dx*bc-dz*bs)-b.halfX-playerHalfX*alignment-playerHalfZ*cross;
        const double onBZ=std::abs(dx*bs+dz*bc)-b.halfZ-playerHalfX*cross-playerHalfZ*alignment;
        return std::max({onAX,onAZ,onBX,onBZ});
    }
    double vehicleGap(uint32_t i,double x,double z,double heading)const{
        return bodyGap(dynamicVehicles[i],x,z,heading);
    }
    // Sedan's full body is checked for static contacts. Allow a separating
    // move from an old checkpoint that already overlaps a box, but never
    // deepen that overlap. Require every intersected physics cell.
    uint32_t checkSedanMove(double x,double z,double h,double nx,double nz,double nh,double&height)const{
        const double extent=driveFamily==NYC_FLEET_SEDAN?2.48:profile().extent();
        for(int cx=tileIndex(std::min(x,nx)-extent);cx<=tileIndex(std::max(x,nx)+extent);++cx)
          for(int cz=tileIndex(std::min(z,nz)-extent);cz<=tileIndex(std::max(z,nz)+extent);++cz){
            const auto it=physics.find({cx,cz});
            if(it==physics.end())return NYC_DRIVE_WAITING;
            for(const auto&b:it->second.boxes){
                const double before=bodyGap(b,x,z,h),after=bodyGap(b,nx,nz,nh);
                if(after<0&&after<before-1e-8)return NYC_DRIVE_COLLISION;
            }
          }
        return groundAt(nx,nz,height);
    }
    double driveActorGap(uint32_t i,double x,double z,double heading)const{
        if(i<dynamicVehicleCount)return vehicleGap(i,x,z,heading);
        const auto&p=dynamic[i];
        return profile().circleGap(x,z,heading,p.x,p.z,p.radius);
    }
    double dynamicDistance(uint32_t i,double x,double z,bool precise)const{
        // Preserve the generic radius threshold for existing movement callers,
        // but use the complete body for every road actor in precise mode.
        if(precise)return carRadius+driveActorGap(i,x,z,drive.heading);
        const auto&p=dynamic[i];
        return std::hypot(x-p.x,z-p.z)-p.radius;
    }
    bool vehicleTurnClear(double x,double z,double previous,double next)const{
        for(uint32_t i=0;i<dynamicCount;++i){
            const double before=driveActorGap(i,x,z,previous);
            const double after=driveActorGap(i,x,z,next);
            if(after<0&&after<before-1e-8)return false;
        }
        return true;
    }
    bool dynamicClear(double x,double z,double nx,double nz,double radius,bool precise=false) const {
        for(uint32_t i=0;i<dynamicCount;++i){
            const double current=dynamicDistance(i,x,z,precise),next=dynamicDistance(i,nx,nz,precise);
            // Permit escape if a moving NPC entered the player's footprint.
            if(next<radius && next<current-1e-8)return false;
        }
        return true;
    }
    // A dynamic actor may move into a stopped sedan. When a requested move
    // is blocked, allow a tiny separating slide only if every existing
    // overlap is non-increasing, at least one decreases, and static ground
    // and obstacles remain clear. Never bypass streaming readiness.
    bool escapeDynamic(double dx,double dz,double& height) {
        const double length=std::hypot(dx,dz);
        if(length<1e-10)return false;
        bool overlapping=false;
        for(uint32_t i=0;i<dynamicCount;++i){
            if(dynamicDistance(i,stats.x,stats.z,true)<carRadius){overlapping=true;break;}
        }
        if(!overlapping)return false;
        const double stride=std::min(.025,length);
        const double ux=dx/length,uz=dz/length;
        for(double side:{1.0,-1.0}){
            const double nx=stats.x-uz*stride*side,nz=stats.z+ux*stride*side;
            if(std::abs(nx)>worldLimit||std::abs(nz)>worldLimit)continue;
            if(!dynamicClear(stats.x,stats.z,nx,nz,carRadius,true))continue;
            bool improves=false;
            for(uint32_t i=0;i<dynamicCount;++i){
                const double old=dynamicDistance(i,stats.x,stats.z,true);
                if(old>=carRadius)continue;
                const double next=dynamicDistance(i,nx,nz,true);
                if(next>old+1e-8){improves=true;break;}
                // The signed distance is flat along the interior of a face.
                // Allow a tangential separating slide on this plateau only
                // after dynamicClear has rejected every worsening overlap.
                if(i>=dynamicVehicleCount&&std::abs(next-old)<=1e-8){
                    const auto&p=dynamic[i];
                    const double priorCenter=std::hypot(stats.x-p.x,stats.z-p.z);
                    const double nextCenter=std::hypot(nx-p.x,nz-p.z);
                    if(nextCenter>priorCenter+1e-8){improves=true;break;}
                }
            }
            double y=height;
            if(improves&&checkSedanMove(stats.x,stats.z,drive.heading,nx,nz,drive.heading,y)==NYC_DRIVE_CLEAR){
                stats.x=nx;stats.z=nz;height=y;return true;
            }
        }
        return false;
    }
    NYCDriveStats drive{};
    double driveAccumulator=0;
    NYCDriveDynamics dynamics{};
    std::array<NYCDriveWheelForce,4> wheelForces{};
    double pitchVelocity=0,rollVelocity=0,heaveVelocity=0;
    std::array<double,4> contactY{};
    uint32_t contactMask=0;
    unsigned contactClock=0;
    void resetDynamics(){dynamics={};wheelForces={};pitchVelocity=rollVelocity=heaveVelocity=0;contactY={};contactMask=0;contactClock=0;}
    NYCWalkStats walk{};
    struct PassengerSupport {
        uint64_t token=0,tick=0;
        uint32_t actor=0,seat=0,origin=0,destination=0;
        double centerX=0,centerZ=0,heading=0;
    };
    PassengerSupport passenger{};
    double walkAccumulator=0;
    NYCRideStats ride{};
    double rideAccumulator=0;
    NYCFlightStats flight{};
    double flightAccumulator=0;
    uint32_t checkFootprint(double x,double z,double radius) const {
        // All intersecting cells must be decoded before moving the footprint.
        for(int cx=tileIndex(x-radius);cx<=tileIndex(x+radius);++cx)
          for(int cz=tileIndex(z-radius);cz<=tileIndex(z+radius);++cz){
            const auto it=physics.find({cx,cz});
            if(it==physics.end())return NYC_DRIVE_WAITING;
            for(const auto &b:it->second.boxes){
                const double dx=x-b.x,dz=z-b.z,cs=std::cos(b.yaw),sn=std::sin(b.yaw);
                const double lx=dx*cs-dz*sn,lz=dx*sn+dz*cs;
                const double ox=std::max(0.0,std::abs(lx)-b.halfX),oz=std::max(0.0,std::abs(lz)-b.halfZ);
                if(ox*ox+oz*oz<radius*radius)return NYC_DRIVE_COLLISION;
            }
          }
        return NYC_DRIVE_CLEAR;
    }
    uint32_t check(double x,double z,double &height,double radius=carRadius) const {
        const auto clearance=checkFootprint(x,z,radius);
        return clearance==NYC_DRIVE_CLEAR?groundAt(x,z,height):clearance;
    }
    uint32_t groundAt(double x,double z,double&height)const {
        const auto it=physics.find({tileIndex(x),tileIndex(z)});
        if(it==physics.end())return NYC_DRIVE_WAITING;
        double best=-std::numeric_limits<double>::infinity();
        const auto& surface=it->second;
        const auto* ids=surface.surveyedGround ? &surface.groundBins[std::clamp(int((z-tileIndex(z)*cell)/8),0,7)*8+std::clamp(int((x-tileIndex(x)*cell)/8),0,7)] : nullptr;
        const size_t count=ids?ids->size():surface.ground.size();
        for(size_t i=0;i<count;++i){
            const auto&g=surface.ground[ids?(*ids)[i]:i];
            const double ux=g.bx-g.ax,uz=g.bz-g.az,vx=g.cx-g.ax,vz=g.cz-g.az;
            const double det=ux*vz-uz*vx;
            if(std::abs(det)<1e-9)continue;
            const double dx=x-g.ax,dz=z-g.az;
            const double b=(dx*vz-dz*vx)/det,cc=(ux*dz-uz*dx)/det;
            if(b < -1e-6 || cc < -1e-6 || b+cc > 1.000001)continue;
            const double y=g.ay+b*(g.by-g.ay)+cc*(g.cy-g.ay);
            if(it->second.surveyedGround || (y>=-.1&&y<=.5))best=std::max(best,y);
        }
        if(!std::isfinite(best))return NYC_DRIVE_NO_GROUND;
        height=best;return NYC_DRIVE_CLEAR;
    }
    void plan() {
        const int cx=tileIndex(stats.x), cz=tileIndex(stats.z);
        // Three seconds of velocity-based lookahead; bounded square around player.
        const int fx=std::clamp(tileIndex(stats.x+stats.vx*3.0)-cx,-3,3);
        const int fz=std::clamp(tileIndex(stats.z+stats.vz*3.0)-cz,-3,3);
        std::array<Request,81> requests{};
        size_t n=0;
        for(int dz=-4;dz<=4;++dz) for(int dx=-4;dx<=4;++dx) {
            const int d=distance(dx,dz,0,0);
            const bool ahead=pressure==0 && (fx||fz) && distance(dx,dz,fx,fz)<=1;
            if(d>(pressure>=2?1:2) && !ahead) continue;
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
            else if(pressure==0&&distance(s.tile.x,s.tile.z,cx,cz)<=3) s.tile.state=NYC_TILE_CACHED;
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
extern "C" int nyc_world_restore_observer(NYCWorld*w,double x,double z){
    if(!w||!std::isfinite(x)||!std::isfinite(z)||std::abs(x)>worldLimit||std::abs(z)>worldLimit)return 0;
    w->passenger={};w->slots={};w->stats={};w->physics.clear();w->dynamicCount=0;w->dynamicVehicleCount=0;w->driveFamily=NYC_FLEET_SEDAN;w->drive={};w->resetDynamics();w->accumulator=0;w->driveAccumulator=0;w->walk={};w->walkAccumulator=0;w->ride={};w->rideAccumulator=0;w->flight={};w->flightAccumulator=0;
    w->stats.x=x;w->stats.z=z;w->plan();return 1;
}
extern "C" void nyc_world_step(NYCWorld*w,double x,double z,double dt){
    if(!w||w->passenger.token||!std::isfinite(dt)||dt<=0)return;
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
extern "C" void nyc_world_set_pressure(NYCWorld*w,uint32_t level){if(w){const auto next=std::min(level,2u);if(w->pressure!=next){w->pressure=next;w->plan();}}}
extern "C" void nyc_world_trim(NYCWorld*w){nyc_world_set_pressure(w,2);}
extern "C" NYCWorldStats nyc_world_stats(const NYCWorld*w){return w?w->stats:NYCWorldStats{};}
extern "C" uint32_t nyc_world_copy_tiles(const NYCWorld*w,NYCTile*out,uint32_t cap){
    if(!w||!out)return 0;
    uint32_t n=0;
    for(const auto&s:w->slots)if(s.used&&n<cap)out[n++]=s.tile;
    return n;
}

static int setPhysicsCell(NYCWorld*w,int32_t x,int32_t z,const NYCObstacle*o,uint32_t n,const NYCGroundTriangle*g,uint32_t m,bool surveyed,const NYCAirObstacle*air=nullptr,uint32_t airCount=0,bool complete=false){
    if(!w||std::abs(int64_t(x))>15626||std::abs(int64_t(z))>15626||n>22000||m>(surveyed?131072u:22000u)||(!o&&n)||(!g&&m))return 0;
    if(airCount>22000||(!air&&airCount)||(!complete&&airCount))return 0;
    for(uint32_t i=0;i<airCount;++i){
        const auto& b=air[i];const float values[]={b.x,b.z,b.halfX,b.halfZ,b.yaw,b.minY,b.maxY};
        for(float v:values)if(!std::isfinite(v)||std::abs(v)>1e6)return 0;
        if(b.halfX<=0||b.halfZ<=0||b.halfX>5000||b.halfZ>5000||b.minY>b.maxY)return 0;
    }
    const auto key=std::make_pair(int(x),int(z));
    if(w->physics.size()>=capacity&&!w->physics.contains(key))return 0;
    for(uint32_t i=0;i<n;++i){
        const auto&b=o[i];if(!std::isfinite(b.x)||!std::isfinite(b.z)||!std::isfinite(b.halfX)||!std::isfinite(b.halfZ)||!std::isfinite(b.yaw)||b.halfX<=0||b.halfZ<=0||b.halfX>5000||b.halfZ>5000)return 0;
    }
    for(uint32_t i=0;i<m;++i){
        const auto&t=g[i];const float values[]={t.ax,t.ay,t.az,t.bx,t.by,t.bz,t.cx,t.cy,t.cz};
        for(float v:values)if(!std::isfinite(v)||std::abs(v)>1e6)return 0;
        if(surveyed){
            const double loX=double(x)*cell,loZ=double(z)*cell;
            const auto inside=[&](float px,float py,float pz){return px>=loX&&px<=loX+cell&&pz>=loZ&&pz<=loZ+cell&&std::abs(py)<=10000;};
            if(!inside(t.ax,t.ay,t.az)||!inside(t.bx,t.by,t.bz)||!inside(t.cx,t.cy,t.cz))return 0;
            const double det=double(t.bx-t.ax)*(t.cz-t.az)-double(t.bz-t.az)*(t.cx-t.ax);
            // Surveyed mesh contract: upward winding and nondegenerate XZ footprint.
            if(!(det < -1e-9))return 0;
        }
    }
    try {
        PhysicsCell cell;
        cell.surveyedGround=surveyed;
        cell.airReady=complete;
        if(airCount)cell.air.assign(air,air+airCount);
        if(n)cell.boxes.assign(o,o+n);
        if(m)cell.ground.assign(g,g+m);
        if(surveyed){
            cell.groundBins.resize(64);
            size_t memberships=0;
            const auto bin=[](double p,int32_t c){return std::clamp(int(std::floor((p-double(c)*64)/8)),0,7);};
            for(uint32_t i=0;i<m;++i){
                const auto&t=g[i];
                // Include near-edge neighbors to match the barycentric tolerance.
                const int x0=bin(std::min({t.ax,t.bx,t.cx})-.001,x),x1=bin(std::max({t.ax,t.bx,t.cx})+.001,x);
                const int z0=bin(std::min({t.az,t.bz,t.cz})-.001,z),z1=bin(std::max({t.az,t.bz,t.cz})+.001,z);
                for(int j=z0;j<=z1;++j)for(int k=x0;k<=x1;++k){
                    auto& bucket=cell.groundBins[j*8+k];
                    if(bucket.size()>=8192||++memberships>1048576)return 0;
                    bucket.push_back(i);
                }
            }
        }
        w->physics.insert_or_assign(key,std::move(cell));return 1;
    } catch(...) {return 0;}
}
extern "C" int nyc_world_set_physics_cell(NYCWorld*w,int32_t x,int32_t z,const NYCObstacle*o,uint32_t n,const NYCGroundTriangle*g,uint32_t m){
    return setPhysicsCell(w,x,z,o,n,g,m,false);
}
extern "C" int nyc_world_set_surveyed_physics_cell(NYCWorld*w,int32_t x,int32_t z,const NYCObstacle*o,uint32_t n,const NYCGroundTriangle*g,uint32_t m){
    return setPhysicsCell(w,x,z,o,n,g,m,true);
}
extern "C" int nyc_world_set_complete_physics_cell(NYCWorld*w,int32_t x,int32_t z,const NYCObstacle*o,uint32_t n,const NYCGroundTriangle*g,uint32_t m,const NYCAirObstacle*a,uint32_t k,uint32_t surveyed){
    if(surveyed>1)return 0;
    return setPhysicsCell(w,x,z,o,n,g,m,surveyed!=0,a,k,true);
}
// The layer partition is metadata over the original triangle stream.
// No extra per-triangle arrays, copies, or changes to the legacy query.
// All counts are checked before the existing atomic cell install.
extern "C" int nyc_world_set_layered_physics_cell(NYCWorld*w,int32_t x,int32_t z,
    const NYCObstacle*o,uint32_t n,const NYCGroundTriangle*g,uint32_t m,
    uint32_t terrainCount,uint32_t roadCount,uint32_t padCount,const NYCAirObstacle*a,uint32_t k){
    if(!terrainCount||terrainCount>m||roadCount>m-terrainCount||
       padCount!=m-terrainCount-roadCount)return 0;
    if(!setPhysicsCell(w,x,z,o,n,g,m,true,a,k,true))return 0;
    auto&v=w->physics.find({x,z})->second;
    v.layeredGround=true;v.terrainEnd=terrainCount;v.roadEnd=terrainCount+roadCount;
    return 1;
}
namespace {
bool layeredHeight(const NYCGroundTriangle&g,double x,double z,double&y){
    const double ux=g.bx-g.ax,uz=g.bz-g.az,vx=g.cx-g.ax,vz=g.cz-g.az;
    const double det=ux*vz-uz*vx;
    if(std::abs(det)<1e-9)return false;
    const double dx=x-g.ax,dz=z-g.az;
    const double b=(dx*vz-dz*vx)/det,cc=(ux*dz-uz*dx)/det;
    if(b < -1e-6 || cc < -1e-6 || b+cc > 1.000001)return false;
    y=g.ay+b*(g.by-g.ay)+cc*(g.cy-g.ay);
    return std::isfinite(y);
}
const PhysicsCell* layeredCell(const NYCWorld*w,double x,double z){
    if(!w||!std::isfinite(x)||!std::isfinite(z)||
       std::abs(x)>worldLimit||std::abs(z)>worldLimit)return nullptr;
    const auto it=w->physics.find({tileIndex(x),tileIndex(z)});
    if(it==w->physics.end()||!it->second.layeredGround||
       !it->second.surveyedGround||!it->second.airReady)return nullptr;
    return &it->second;
}
template<class Visit> void visitLayered(const PhysicsCell&v,double x,double z,Visit visit){
    const auto&ids=v.groundBins[std::clamp(int((z-tileIndex(z)*cell)/8),0,7)*8+
        std::clamp(int((x-tileIndex(x)*cell)/8),0,7)];
    for(const auto index:ids){
        double y=0;
        if(!layeredHeight(v.ground[index],x,z,y))continue;
        const uint32_t layer=index<v.terrainEnd?NYC_SUPPORT_TERRAIN:
            index<v.roadEnd?NYC_SUPPORT_ROAD:NYC_SUPPORT_PAD;
        visit(layer,index,y);
    }
}
}
extern "C" uint32_t nyc_world_support_layers(const NYCWorld*w,double x,double z,NYCSupportLayers*out){
    if(!out)return 0;
    const auto*v=layeredCell(w,x,z);
    if(!v)return 0;
    NYCSupportLayers result{};
    visitLayered(*v,x,z,[&](uint32_t layer,uint32_t,double y){
        double*height=layer==NYC_SUPPORT_TERRAIN?&result.terrain:
            layer==NYC_SUPPORT_ROAD?&result.road:&result.pad;
        if(!(result.mask&layer)||y>*height)*height=y;
        result.mask|=layer;
    });
    *out=result;return 1;
}
extern "C" uint32_t nyc_world_resolve_support(const NYCWorld*w,double x,double z,
    double reference,double maxRise,double maxDrop,uint32_t allowed,uint32_t preferred,NYCSupportChoice*out){
    constexpr uint32_t all=NYC_SUPPORT_TERRAIN|NYC_SUPPORT_ROAD|NYC_SUPPORT_PAD;
    if(!out||!std::isfinite(reference)||std::abs(reference)>10000||
       !std::isfinite(maxRise)||!std::isfinite(maxDrop)||
       maxRise<0||maxRise>2||maxDrop<0||maxDrop>2||
       !allowed||(allowed&~all)||(preferred&&preferred!=NYC_SUPPORT_TERRAIN&&
       preferred!=NYC_SUPPORT_ROAD&&preferred!=NYC_SUPPORT_PAD))return 0;
    const auto*v=layeredCell(w,x,z);
    if(!v)return 0;
    NYCSupportChoice chosen{};
    double best=std::numeric_limits<double>::infinity();
    // Compare every intersecting triangle, not just the highest hit in
    // each layer. A lower surface in the same layer may be reachable.
    // Exact ties preserve prior layer, then road/terrain/pad, then ordinal.
    const auto rank=[&](uint32_t layer){
        return layer==preferred?0:layer==NYC_SUPPORT_ROAD?1:layer==NYC_SUPPORT_TERRAIN?2:3;
    };
    visitLayered(*v,x,z,[&](uint32_t layer,uint32_t index,double y){
        if(!(layer&allowed))return;
        const double delta=y-reference;
        if(delta>maxRise+1e-8||delta< -maxDrop-1e-8)return;
        const double error=std::abs(delta);
        const bool tie=std::abs(error-best)<=1e-8;
        if(!chosen.layer||error<best-1e-8||
           (tie&&(rank(layer)<rank(chosen.layer)||(rank(layer)==rank(chosen.layer)&&index<chosen.ordinal)))){
            chosen={y,layer,index};best=error;
        }
    });
    if(!chosen.layer)return 0;
    *out=chosen;return 1;
}
namespace {
constexpr double bridgeGradeLimit=.25,bridgeSeedTolerance=.006;
constexpr double bridgeSeamTolerance=.003,bridgeMaxProbe=.5,bridgeProbeStep=.05;
bool bridgeIdentity(uint32_t bridge){
    return bridge==NYC_BRIDGE_BROOKLYN||bridge==NYC_BRIDGE_VERRAZZANO;
}
bool bridgePoint(double x,double z){
    return std::isfinite(x)&&std::isfinite(z)&&std::abs(x)<=worldLimit&&std::abs(z)<=worldLimit;
}
bool bridgeTriangleValid(const NYCBridgeContactTriangle&t){
    if(!bridgeIdentity(t.bridge)||t.segment>=2000)return false;
    const auto&g=t.surface;
    const auto inside=[&](float px,float py,float pz){
        return std::isfinite(px)&&std::isfinite(py)&&std::isfinite(pz)&&std::abs(py)<=10000&&
            px>=0&&px<=cell&&pz>=0&&pz<=cell;
    };
    if(!inside(g.ax,g.ay,g.az)||!inside(g.bx,g.by,g.bz)||!inside(g.cx,g.cy,g.cz))return false;
    const double ux=double(g.bx)-g.ax,uy=double(g.by)-g.ay,uz=double(g.bz)-g.az,
        vx=double(g.cx)-g.ax,vy=double(g.cy)-g.ay,vz=double(g.cz)-g.az;
    const double nx=uy*vz-uz*vy,ny=uz*vx-ux*vz,nz=ux*vy-uy*vx;
    // Upward winding, non-degenerate footprint, bounded grade. Float32 seam
    // fragments with unstable slopes must be repaired by the producer.
    return ny>1e-7&&std::hypot(nx,nz)<=ny*bridgeGradeLimit+1e-10;
}
const PhysicsCell* bridgeCell(const NYCWorld*w,double x,double z,uint64_t generation){
    if(!w||!generation||!bridgePoint(x,z))return nullptr;
    const auto it=w->physics.find({tileIndex(x),tileIndex(z)});
    if(it==w->physics.end()||!it->second.airReady||it->second.bridgeGeneration!=generation)return nullptr;
    return &it->second;
}
// Query every candidate in the bounded cell. No default movement path
// invokes this, so no new frame-loop work or elevated-ground teleport.
bool selectBridge(const NYCWorld*w,double x,double z,double reference,double tolerance,
    uint32_t bridge,uint64_t generation,const NYCBridgeSupportReceipt*prior,NYCBridgeSupportReceipt&out){
    const auto*v=bridgeCell(w,x,z,generation);
    if(!v||!bridgeIdentity(bridge)||!std::isfinite(reference)||std::abs(reference)>10000)return false;
    double best=std::numeric_limits<double>::infinity(),minimum=best,maximum=-best;
    NYCBridgeSupportReceipt result{};
    for(uint32_t i=0;i<v->bridge.size();++i){
        const auto&t=v->bridge[i];
        if(t.bridge!=bridge||(prior&&std::abs(int64_t(t.segment)-prior->segment)>1))continue;
        double height=0;
        if(!layeredHeight(t.surface,x-tileIndex(x)*cell,z-tileIndex(z)*cell,height)||
            std::abs(height-reference)>tolerance)continue;
        minimum=std::min(minimum,height);maximum=std::max(maximum,height);
        const double delta=std::abs(height-reference);
        const bool previous=prior&&t.segment==prior->segment;
        const bool chosenPrevious=prior&&result.segment==prior->segment;
        const bool tie=std::abs(delta-best)<=1e-9;
        if(!result.bridge||delta<best-1e-9||
            (tie&&((previous&&!chosenPrevious)||(previous==chosenPrevious&&i<result.ordinal)))){
            result={x,z,height,generation,bridge,t.segment,i};best=delta;
        }
    }
    // Reject ambiguous overlapping candidate heights even when both are
    // within the reference bound. Adjacent triangles may share an edge.
    if(!result.bridge||maximum-minimum>bridgeSeamTolerance)return false;
    out=result;return true;
}
bool validateBridgeReceipt(const NYCWorld*w,const NYCBridgeSupportReceipt&prior){
    const auto*v=bridgeCell(w,prior.x,prior.z,prior.generation);
    if(!v||!bridgeIdentity(prior.bridge)||prior.ordinal>=v->bridge.size()||
        !std::isfinite(prior.height))return false;
    const auto&t=v->bridge[prior.ordinal];double height=0;
    return t.bridge==prior.bridge&&t.segment==prior.segment&&
        layeredHeight(t.surface,prior.x-tileIndex(prior.x)*cell,prior.z-tileIndex(prior.z)*cell,height)&&
        std::abs(height-prior.height)<=1e-7;
}
}
extern "C" int nyc_world_set_bridge_contact_cell(NYCWorld*w,int32_t x,int32_t z,
    const NYCBridgeContactTriangle*triangles,uint32_t count,uint64_t generation){
    if(!w||!triangles||!count||count>NYC_BRIDGE_CONTACT_CAPACITY||!generation)return 0;
    auto it=w->physics.find({x,z});
    if(it==w->physics.end()||!it->second.airReady)return 0;
    auto&v=it->second;
    // A generation is immutable while resident. Identical idempotent
    // replay succeeds, but a stale/altered same-generation receipt does not.
    if(v.bridgeGeneration>generation)return 0;
    for(uint32_t i=0;i<count;++i)if(!bridgeTriangleValid(triangles[i]))return 0;
    if(v.bridgeGeneration==generation){
        if(v.bridge.size()!=count)return 0;
        for(uint32_t i=0;i<count;++i){
            const auto&a=v.bridge[i];const auto&b=triangles[i];
            const auto&p=a.surface;const auto&q=b.surface;
            if(a.bridge!=b.bridge||a.segment!=b.segment||
                p.ax!=q.ax||p.ay!=q.ay||p.az!=q.az||p.bx!=q.bx||p.by!=q.by||
                p.bz!=q.bz||p.cx!=q.cx||p.cy!=q.cy||p.cz!=q.cz)return 0;
        }
        return 1;
    }
    try{
        std::vector<NYCBridgeContactTriangle> staged(triangles,triangles+count);
        v.bridge.swap(staged);v.bridgeGeneration=generation;return 1;
    }catch(...){return 0;}
}
extern "C" uint32_t nyc_world_seed_bridge_support(const NYCWorld*w,double x,double z,double reference,
    uint32_t bridge,uint64_t generation,NYCBridgeSupportReceipt*out){
    if(!out)return 0;
    NYCBridgeSupportReceipt candidate{};
    if(!selectBridge(w,x,z,reference,bridgeSeedTolerance,bridge,generation,nullptr,candidate))return 0;
    *out=candidate;return 1;
}
extern "C" uint32_t nyc_world_follow_bridge_support(const NYCWorld*w,const NYCBridgeSupportReceipt*prior,
    double x,double z,NYCBridgeSupportReceipt*out){
    if(!prior||!out||!bridgePoint(x,z)||!validateBridgeReceipt(w,*prior))return 0;
    const double distance=std::hypot(x-prior->x,z-prior->z);
    if(distance>bridgeMaxProbe+1e-10)return 0;
    const int steps=std::max(1,int(std::ceil(distance/bridgeProbeStep)));
    NYCBridgeSupportReceipt current=*prior;
    for(int i=1;i<=steps;++i){
        const double t=double(i)/steps,nx=prior->x+(x-prior->x)*t,nz=prior->z+(z-prior->z)*t;
        NYCBridgeSupportReceipt next{};
        const double horizontal=std::hypot(nx-current.x,nz-current.z);
        if(!selectBridge(w,nx,nz,current.height,horizontal*bridgeGradeLimit+bridgeSeamTolerance,
            current.bridge,current.generation,&current,next))return 0;
        current=next;
    }
    *out=current;return 1;
}
extern "C" int nyc_world_transfer_surveyed_cells(NYCWorld*destination,NYCWorld*staging,
                                                 const int32_t*coordinates,uint32_t count){
    if(!destination||!staging||destination==staging||!coordinates||count==0||count>9)return 0;
    if(destination->physics.size()>capacity-count)return 0;
    std::array<std::pair<int,int>,9> keys{};
    // Validate the complete transaction before extracting any node. The
    // maps have the same allocator; node insertion transfers vectors and
    // bins without copying/rebuilding triangles or allocating a new node.
    for(uint32_t i=0;i<count;++i){
        const std::pair<int,int> key{coordinates[i*2],coordinates[i*2+1]};
        if(std::find(keys.begin(),keys.begin()+i,key)!=keys.begin()+i||
           destination->physics.contains(key))return 0;
        const auto it=staging->physics.find(key);
        if(it==staging->physics.end()||!it->second.surveyedGround||
           !it->second.airReady||it->second.ground.empty())return 0;
        keys[i]=key;
    }
    for(uint32_t i=0;i<count;++i){
        auto node=staging->physics.extract(keys[i]);
        destination->physics.insert(std::move(node));
    }
    return 1;
}
// Exclusive owner transaction for an already qualified surveyed region.
// Existing legacy cells cannot be replaced or retired through this API.
// Caller remains responsible for matching visual/physics identities,
// protected primary coverage, occupied-cell policy and epoch admission.
extern "C" int nyc_world_transition_surveyed_cells(NYCWorld*destination,NYCWorld*staging,
    const int32_t*incoming,uint32_t incomingCount,const int32_t*retiring,uint32_t retiringCount){
    if(!destination||!staging||destination==staging||
       incomingCount>9||retiringCount>9||(!incomingCount&&!retiringCount)||
       (incomingCount&&!incoming)||(retiringCount&&!retiring))return 0;
    using Key=std::pair<int,int>;
    std::array<Key,9> adds{},removes{};
    auto qualified=[](const PhysicsCell& cell){
        return cell.surveyedGround&&cell.airReady&&!cell.ground.empty();
    };
    // All keys, old ownership and complete incoming nodes are validated
    // before any extraction. An overlapping key means explicit replacement.
    for(uint32_t i=0;i<retiringCount;++i){
        const Key key{retiring[2*i],retiring[2*i+1]};
        if(std::find(removes.begin(),removes.begin()+i,key)!=removes.begin()+i)return 0;
        const auto old=destination->physics.find(key);
        if(old==destination->physics.end()||!qualified(old->second))return 0;
        removes[i]=key;
    }
    for(uint32_t i=0;i<incomingCount;++i){
        const Key key{incoming[2*i],incoming[2*i+1]};
        if(std::find(adds.begin(),adds.begin()+i,key)!=adds.begin()+i)return 0;
        const auto next=staging->physics.find(key);
        if(next==staging->physics.end()||!qualified(next->second))return 0;
        if(destination->physics.contains(key)&&
           std::find(removes.begin(),removes.begin()+retiringCount,key)==removes.begin()+retiringCount)return 0;
        adds[i]=key;
    }
    if(destination->physics.size()-retiringCount+incomingCount>size_t(capacity))return 0;
    // std::map node handles retain the existing allocator, vectors and bins.
    // No allocating insert, callbacks or world steps inside the commit.
    // Displaced cells are retained until all incoming nodes have moved.
    using Node=decltype(destination->physics)::node_type;
    std::array<Node,9> retired{};
    for(uint32_t i=0;i<retiringCount;++i)retired[i]=destination->physics.extract(removes[i]);
    for(uint32_t i=0;i<incomingCount;++i){
        auto node=staging->physics.extract(adds[i]);
        destination->physics.insert(std::move(node));
    }
    return 1;
}
extern "C" void nyc_world_remove_physics_cell(NYCWorld*w,int32_t x,int32_t z){if(w)w->physics.erase({x,z});}
extern "C" NYCPhysicsMemoryReceipt nyc_world_physics_memory(const NYCWorld*w,int32_t x,int32_t z){
    NYCPhysicsMemoryReceipt out{};
    if(!w)return out;
    const auto it=w->physics.find({x,z});
    if(it==w->physics.end())return out;
    const auto&v=it->second;
    out.present=1;
    out.groundCount=uint32_t(v.ground.size());
    out.groundBytes=v.ground.capacity()*sizeof(NYCGroundTriangle);
    out.obstacleBytes=v.boxes.capacity()*sizeof(NYCObstacle);
    out.airBytes=v.air.capacity()*sizeof(NYCAirObstacle);
    out.cellBytes=sizeof(PhysicsCell)+v.groundBins.capacity()*sizeof(std::vector<uint32_t>)+
        v.bridge.capacity()*sizeof(NYCBridgeContactTriangle);
    for(const auto& b:v.groundBins){
        out.binBytes+=b.capacity()*sizeof(uint32_t);
        out.binMemberships+=uint32_t(b.size());
    }
    return out;
}
extern "C" uint32_t nyc_road_drive_profile(uint32_t family,NYCRoadDriveProfile*out){
    const auto*p=nyc15fleet::find(family);
    if(!p||!p->valid()||!out)return 0;
    *out=p->receipt();return 1;
}
extern "C" uint32_t nyc_world_drive_family(const NYCWorld*w){
    return w?w->driveFamily:NYC_FLEET_SEDAN;
}
namespace {
// Temporarily select the candidate footprint and heading only for the
// bounded probe. No externally observable mutation on rejection.
uint32_t familyPlacement(NYCWorld*w,uint32_t family,double x,double z,double h,double&y){
    const auto old=w->driveFamily;
    const auto oldHeading=w->drive.heading;
    w->driveFamily=family;w->drive.heading=h;
    const double extent=w->profile().extent();
    uint32_t status=NYC_DRIVE_CLEAR;
    for(int cx=tileIndex(x-extent);cx<=tileIndex(x+extent)&&status==NYC_DRIVE_CLEAR;++cx){
        for(int cz=tileIndex(z-extent);cz<=tileIndex(z+extent);++cz){
            const auto cell=w->physics.find({cx,cz});
            if(cell==w->physics.end()){status=NYC_DRIVE_WAITING;break;}
            for(const auto& obstacle:cell->second.boxes){
                if(w->bodyGap(obstacle,x,z,h)<0){status=NYC_DRIVE_COLLISION;break;}
            }
            if(status!=NYC_DRIVE_CLEAR)break;
        }
    }
    if(status==NYC_DRIVE_CLEAR){
        for(uint32_t i=0;i<w->dynamicCount;++i){
            if(w->driveActorGap(i,x,z,h)<0){
                status=NYC_DRIVE_COLLISION;break;
            }
        }
    }
    if(status==NYC_DRIVE_CLEAR)status=w->groundAt(x,z,y);
    if(status==NYC_DRIVE_CLEAR){
        const auto&p=w->profile();
        NYCRoadSurface road{};
        if(nyc15road::sampleFootprint(w,x,z,h,{p.halfTrack,p.halfWheelbase},road)==NYC_ROAD_SURFACE_UNKNOWN)
            status=NYC_DRIVE_NO_GROUND;
    }
    w->driveFamily=old;w->drive.heading=oldHeading;
    return status;
}
}
extern "C" uint32_t nyc_world_enter_drive_family(NYCWorld*w,uint32_t family,double x,double z,double h,uint32_t apply){
    if(!w||!nyc15fleet::find(family)||apply>1||w->passenger.token||
       !std::isfinite(x)||!std::isfinite(z)||!std::isfinite(h)||
       std::abs(x)>worldLimit||std::abs(z)>worldLimit||std::abs(h)>3.142||
       std::hypot(x-w->stats.x,z-w->stats.z)>(apply?.001:4.00001))
        return NYC_DRIVE_COLLISION;
    double y=0;
    const auto status=familyPlacement(w,family,x,z,h,y);
    if(status!=NYC_DRIVE_CLEAR||!apply)return status;
    w->driveFamily=family;
    w->drive={h,0,y,NYC_DRIVE_CLEAR,1};
    w->resetDynamics();w->driveAccumulator=0;
    w->stats.vx=w->stats.vz=0;
    return NYC_DRIVE_CLEAR;
}
extern "C" uint32_t nyc_world_select_drive_family(NYCWorld*w,uint32_t family,uint32_t apply){
    if(!w||std::abs(w->drive.speed)>.001||std::hypot(w->stats.vx,w->stats.vz)>.001)
        return NYC_DRIVE_COLLISION;
    return nyc_world_enter_drive_family(w,family,w->stats.x,w->stats.z,w->drive.heading,apply);
}
extern "C" uint32_t nyc_world_leave_drive_family(NYCWorld*w){
    if(!w||w->passenger.token||std::abs(w->drive.speed)>.800001)return 0;
    w->driveFamily=NYC_FLEET_SEDAN;
    w->drive={};w->resetDynamics();w->driveAccumulator=0;
    return 1;
}
extern "C" void nyc_world_reset_drive(NYCWorld*w,double heading){
    if(!w||w->passenger.token)return;
    w->drive={};w->drive.heading=std::isfinite(heading)?std::remainder(heading,6.283185307179586):0;
    w->resetDynamics();w->driveAccumulator=0;w->stats.vx=w->stats.vz=0;
}
extern "C" NYCDriveStats nyc_world_drive_stats(const NYCWorld*w){return w?w->drive:NYCDriveStats{};}
extern "C" NYCDriveDynamics nyc_world_drive_dynamics(const NYCWorld*w){return w?w->dynamics:NYCDriveDynamics{};}
extern "C" NYCDriveContinuation nyc_world_capture_drive_continuation(const NYCWorld*w){
    if(!w)return {};
    const auto&d=w->dynamics;
    return {d.pitch,d.roll,d.heave,d.steering,d.wheel,w->pitchVelocity,w->rollVelocity,w->heaveVelocity};
}
static bool validDriveContinuation(const NYCDriveContinuation*s,const nyc15fleet::Profile&profile){
    if(!s)return false;
    for(double v:{s->pitch,s->roll,s->heave,s->steering,s->wheel,s->pitchVelocity,s->rollVelocity,s->heaveVelocity})
        if(!std::isfinite(v))return 0;
    if(std::abs(s->pitch)>.200001||std::abs(s->roll)>.220001||std::abs(s->heave)>.140001||
       std::abs(s->steering)>profile.steer+1e-6||std::abs(s->wheel)>3.141593||
       std::abs(s->pitchVelocity)>4||std::abs(s->rollVelocity)>4||std::abs(s->heaveVelocity)>4)return 0;
    return true;
}
extern "C" int nyc_world_restore_drive_continuation(NYCWorld*w,const NYCDriveContinuation*s,uint32_t apply){
    if(!w||apply>1||!validDriveContinuation(s,w->profile()))return 0;
    if(!apply)return 1;
    if(!w->drive.ready)return 0;
    w->resetDynamics();
    w->dynamics.pitch=s->pitch;w->dynamics.roll=s->roll;w->dynamics.heave=s->heave;
    w->dynamics.steering=s->steering;w->dynamics.wheel=s->wheel;
    w->pitchVelocity=s->pitchVelocity;w->rollVelocity=s->rollVelocity;w->heaveVelocity=s->heaveVelocity;
    return 1;
}
extern "C" NYCDriveWheelForce nyc_world_drive_wheel_force(const NYCWorld*w,uint32_t index){
    return w&&index<4?w->wheelForces[index]:NYCDriveWheelForce{};
}
static void driveStep(NYCWorld*w,double steer,double throttle,double dt,bool separate,double brake,uint32_t reverse,double wetness=-1){
    const bool surface=wetness>=0;
    if(!w||w->passenger.token||!std::isfinite(dt)||dt<=0||(!surface&&w->driveFamily!=NYC_FLEET_SEDAN))return;
    const auto&profile=w->profile();
    steer=safe(steer);throttle=safe(throttle);
    brake=std::clamp(safe(brake),0.0,1.0);
    w->driveAccumulator+=std::min(dt,.1);
    for(int i=0;i<6&&w->driveAccumulator>=step-1e-12;++i){
        w->driveAccumulator=std::max(0.0,w->driveAccumulator-step);
        auto&s=w->stats;auto&d=w->drive;
        const double oldSpeed=d.speed,oldHeading=d.heading;
        double lateral=0,signedTravel=0;
        NYCRoadSurface road{};
        double ground=d.groundY;
        d.blocked=w->checkSedanMove(s.x,s.z,d.heading,s.x,s.z,d.heading,ground);d.ready=(d.blocked==NYC_DRIVE_CLEAR);
        if(d.ready){
            d.groundY=ground;
            if(surface)nyc15road::sampleFootprint(w,s.x,s.z,d.heading,{profile.halfTrack,profile.halfWheelbase},road);
            if(separate){
                const double gas=std::max(0.0,throttle),direction=reverse?-1.0:1.0;
                const double limit=reverse?profile.reverse:(surface?profile.speed:maxDriveSpeed);
                if(brake>0 || d.speed*direction<-.001){
                    const double maxBrake=surface?profile.brake:12.0;
                    const double delta=(brake>0?maxBrake*brake:maxBrake)*step;
                    d.speed+=std::clamp(-d.speed,-delta,delta);
                }else if(gas>0){
                    const double acceleration=surface?profile.power(gas,d.speed):5.0*gas*std::min(1.0,12.0/std::max(12.0,std::abs(d.speed)));
                    d.speed=direction*std::min(limit,std::abs(d.speed)+acceleration*step);
                }else{
                    const double drag=((surface?profile.rolling:.45)+(surface?profile.drag:.012)*d.speed*d.speed)*step;
                    d.speed+=std::clamp(-d.speed,-drag,drag);
                }
                double turn=steer*d.speed*.055/(1+std::abs(d.speed)*.045);
                if(surface){
                    auto&v=w->dynamics;
                    const double mu=profile.grip(wetness);
                    v.grip=mu;
                    v.steering=profile.angle(v.steering,profile.steeringInput(steer,d.speed),step);
                    turn=profile.yaw(d.speed,v.steering);
                    const double gravityLong=nyc15road::longitudinal(road);
                    const double gravityLat=nyc15road::lateral(road);
                    const bool graded=nyc15road::graded(road);
                    const bool braking=brake>0||oldSpeed*direction<-.001;
                    const double requestedLong=(d.speed-oldSpeed)/step;
                    const double requestedLat=turn*d.speed;
                    // Existing throttle demand is a tire demand. Braking
                    // compensates gravity within the same friction budget.
                    const double tireLong=graded&&braking?requestedLong-gravityLong:requestedLong;
                    const double tireLat=graded?requestedLat-gravityLat:requestedLat;
                    // Quasi-static load transfer. Each tyre has its own
                    // friction circle, axle demand and saturation, in F/m units.
                    const double com=profile.com,wheelbase=profile.wheelbase(),track=profile.track();
                    const double g=nyc15road::normalLoad(road);
                    const double front=std::clamp(profile.frontWeight-tireLong*com/(g*wheelbase),.24,.80);
                    const double left=std::clamp(.5+tireLat*com/(g*track),.22,.78);
                    double actualLong=0,actualLat=0,slip=0;
                    for(unsigned k=0;k<4;++k){
                        const bool fore=k<2,plus=k%2==1;
                        const double axle=fore?front:1-front;
                        const double side=plus?left:1-left;
                        const double load=axle*side*g;
                        // Load-proportional drive, mildly front-biased braking.
                        const double brakingBias=oldSpeed*tireLong<0?std::clamp(front+.04,.24,.84):front;
                        const double lx=tireLong*(fore?brakingBias:1-brakingBias)*side;
                        const double ly=tireLat*(fore?profile.frontLateral:1-profile.frontLateral)*side;
                        const double demand=std::hypot(lx,ly),capacity=mu*load;
                        const double scale=demand>capacity?capacity/demand:1;
                        w->wheelForces[k]={load,lx*scale,ly*scale,capacity>0?demand*scale/capacity:0};
                        actualLong+=lx*scale;actualLat+=ly*scale;slip=std::max(slip,1-scale);
                    }
                    d.speed=oldSpeed+actualLong*step;
                    if(graded){
                        const double signedLimit=oldSpeed<0&&!gas?profile.reverse:limit;
                        d.speed=nyc15road::boundedSpeed(oldSpeed,oldSpeed+(actualLong+gravityLong)*step,
                                                      direction,signedLimit,braking,gas>0);
                        if(std::abs(requestedLat)>1e-9)
                            turn*=std::clamp((actualLat+gravityLat)/requestedLat,0.0,1.0);
                    }else if(std::abs(requestedLat)>1e-9)turn*=std::clamp(actualLat/requestedLat,0.0,1.0);
                    lateral=turn*d.speed;
                    v.slip=slip;
                }
                d.heading=std::remainder(d.heading+turn*step,6.283185307179586);
            }else{
                const double target=throttle>=0?throttle*maxDriveSpeed:throttle*7.0;
                const double accel=(std::abs(target)<std::abs(d.speed)||target*d.speed<0)?12:5;
                d.speed+=std::clamp(target-d.speed,-accel*step,accel*step);
                d.heading=std::remainder(d.heading+steer*d.speed*.055*step,6.283185307179586);
            }
            // Reject only the heading change if it deepens an NPC overlap.
            // Translation can still separate the vehicles (including reverse).
            if(!w->vehicleTurnClear(s.x,s.z,oldHeading,d.heading)||
               w->checkSedanMove(s.x,s.z,oldHeading,s.x,s.z,d.heading,ground)!=NYC_DRIVE_CLEAR){
                d.heading=oldHeading;
                // No accepted yaw means no cornering-induced body roll.
                lateral=0;
            }
            // Record direction before a later contact can zero the speed.
            const double travelDirection=d.speed<0?-1.0:1.0;
            const double dx=std::sin(d.heading)*d.speed*step,dz=-std::cos(d.heading)*d.speed*step;
            const int slices=std::max(1,int(std::ceil(std::hypot(dx,dz)/.25)));
            for(int k=0;k<slices;++k){
                const double nx=std::clamp(s.x+dx/slices,-worldLimit,worldLimit),nz=std::clamp(s.z+dz/slices,-worldLimit,worldLimit);
                d.blocked=w->checkSedanMove(s.x,s.z,d.heading,nx,nz,d.heading,ground);
                if(d.blocked==NYC_DRIVE_CLEAR&&!w->dynamicClear(s.x,s.z,nx,nz,carRadius,true)){
                    // Preserve the blocked status and zero drive speed, even
                    // if a bounded contact correction was possible.
                    if(w->escapeDynamic(nx-s.x,nz-s.z,ground))d.groundY=ground;
                    d.blocked=NYC_DRIVE_COLLISION;
                }
                if(d.blocked!=NYC_DRIVE_CLEAR){d.speed=0;break;}
                bool surveyed=false;
                if(nyc15road::graded(road)){
                    double sample=0;
                    surveyed=nyc_world_actor_ground(w,nx,nz,&sample)==NYC_ACTOR_GROUND_SURVEYED;
                }
                // Only accepted longitudinal slices drive the wheels.
                // A lateral overlap correction is not rolling distance.
                signedTravel+=travelDirection*nyc15road::traveled(nx-s.x,nz-s.z,d.groundY,ground,surveyed);
                s.x=nx;s.z=nz;d.groundY=ground;
            }
        }else d.speed=0;
        if(surface){
            auto&v=w->dynamics;
            // Four wheel contact probes use the selected family's fitted
            // dimensions. Sample at 20 Hz; integrate springs at 60 Hz.
            if(w->contactClock++%3==0){
                w->contactMask=0;
                const double a=3.141592653589793-d.heading,cs=std::cos(a),sn=std::sin(a);
                for(unsigned k=0;k<4;++k){
                    const double x=(k%2==0?-profile.halfTrack:profile.halfTrack),z=k<2?profile.halfWheelbase:-profile.halfWheelbase;
                    double y=0;
                    if(w->groundAt(s.x+x*cs+z*sn,s.z-x*sn+z*cs,y)==NYC_DRIVE_CLEAR){
                        w->contactY[k]=y;w->contactMask|=1u<<k;
                    }
                }
            }
            v.contacts=w->contactMask;
            const bool full=w->contactMask==15&&d.ready;
            const auto&h=w->contactY;
            const double grade=full?std::atan2((h[0]+h[1]-h[2]-h[3])*.5,profile.wheelbase()):0;
            const double bank=full?std::atan2((h[1]+h[3]-h[0]-h[2])*.5,profile.track()):0;
            const double avg=full?(h[0]+h[1]+h[2]+h[3])*.25-d.groundY:0;
            const double longitudinal=std::clamp((d.speed-oldSpeed)/step,-12.0,12.0);
            auto spring=[&profile](double&position,double&velocity,double target,double limit){
                velocity+=(profile.spring*(target-position)-profile.damper*velocity)*step;
                position=std::clamp(position+velocity*step,-limit,limit);
            };
            spring(v.pitch,w->pitchVelocity,std::clamp(grade+longitudinal*profile.pitchGain,-.16,.16),.20);
            spring(v.roll,w->rollVelocity,std::clamp(bank+lateral*profile.rollGain,-.18,.18),.22);
            spring(v.heave,w->heaveVelocity,std::clamp(avg,-.10,.10),.14);
            v.wheel=std::remainder(v.wheel+signedTravel/profile.wheelRadius,6.283185307179586);
            if(!d.ready||d.blocked!=NYC_DRIVE_CLEAR){v.slip=0;w->wheelForces={};}
        }
        s.vx=std::sin(d.heading)*d.speed;s.vz=-std::cos(d.heading)*d.speed;
        ++s.tick;w->plan();
    }
}

extern "C" void nyc_world_drive_step(NYCWorld*w,double steer,double throttle,double dt){
    driveStep(w,steer,throttle,dt,false,0,0);
}
extern "C" void nyc_world_drive_controls(NYCWorld*w,double steer,double gas,double brake,uint32_t reverse,double dt){
    if(reverse>1)return;
    driveStep(w,steer,gas,dt,true,brake,reverse);
}
extern "C" void nyc_world_drive_surface(NYCWorld*w,double steer,double gas,double brake,uint32_t reverse,double wetness,double dt){
    if(reverse>1)return;
    driveStep(w,steer,gas,dt,true,brake,reverse,std::clamp(std::isfinite(wetness)?wetness:0.0,0.0,1.0));
}
extern "C" uint32_t nyc_world_has_surveyed_ground(const NYCWorld*w){
    if(!w)return 0;
    for(const auto& entry:w->physics)if(entry.second.surveyedGround)return 1;
    return 0;
}
extern "C" uint32_t nyc_world_actor_ground(const NYCWorld*w,double x,double z,double*height){
    if(!height||!w||!std::isfinite(x)||!std::isfinite(z)||std::abs(x)>worldLimit||std::abs(z)>worldLimit)return NYC_ACTOR_GROUND_UNKNOWN;
    const auto it=w->physics.find({tileIndex(x),tileIndex(z)});
    if(it==w->physics.end())return NYC_ACTOR_GROUND_UNKNOWN;
    if(!it->second.surveyedGround){*height=0;return NYC_ACTOR_GROUND_LEGACY;}
    double y=0;
    if(w->groundAt(x,z,y)!=NYC_DRIVE_CLEAR)return NYC_ACTOR_GROUND_UNKNOWN;
    *height=y;return NYC_ACTOR_GROUND_SURVEYED;
}
namespace {
constexpr double busFramePi=3.14159265358979323846;
constexpr double busMaxGrade=.45,busMaxResidual=.18;

bool busFrameValid(const NYCBusFrame&frame){
    if(frame.mode<NYC_BUS_FRAME_LEGACY||frame.mode>NYC_BUS_FRAME_LEVEL)return false;
    for(double v:{frame.x,frame.y,frame.z,frame.heading,frame.pitch,frame.roll,frame.residual})
        if(!std::isfinite(v))return false;
    if(std::abs(frame.x)>worldLimit||std::abs(frame.z)>worldLimit||
       std::abs(frame.y)>10000||std::abs(frame.heading)>busFramePi+.001||
       std::abs(frame.pitch)>std::atan(busMaxGrade)||std::abs(frame.roll)>std::atan(busMaxGrade)||
       frame.residual<0||frame.residual>busMaxResidual)return false;
    if(frame.mode!=NYC_BUS_FRAME_SURVEYED&&(frame.pitch!=0||frame.roll!=0||frame.residual!=0))return false;
    if(frame.mode==NYC_BUS_FRAME_LEGACY&&frame.y!=0)return false;
    return true;
}

NYCBusPoint busTransform(const NYCBusFrame&frame,double x,double y,double z){
    const double cp=std::cos(frame.pitch),sp=std::sin(frame.pitch);
    const double cr=std::cos(frame.roll),sr=std::sin(frame.roll);
    const double py=y*cp+z*sp,pz=z*cp-y*sp;
    const double rx=x*cr-py*sr,ry=py*cr+x*sr;
    const double yaw=busFramePi-frame.heading,cs=std::cos(yaw),sn=std::sin(yaw);
    return {frame.x+rx*cs+pz*sn,frame.y+ry,frame.z-rx*sn+pz*cs};
}
}
extern "C" uint32_t nyc_world_road_surface(const NYCWorld*w,double x,double z,double heading,uint32_t vehicle,NYCRoadSurface*out){
    if(!out)return NYC_ROAD_SURFACE_UNKNOWN;
    NYCRoadSurface result{};
    const auto status=nyc15road::sample(w,x,z,heading,vehicle,result);
    if(status!=NYC_ROAD_SURFACE_UNKNOWN)*out=result;
    return status;
}
extern "C" uint32_t nyc_world_bus_frame(const NYCWorld*w,double x,double z,double heading,NYCBusFrame*out){
    if(!w||!out||!std::isfinite(heading)||std::abs(heading)>busFramePi+.001)
        return NYC_BUS_FRAME_UNKNOWN;
    double center=0;
    const auto domain=nyc_world_actor_ground(w,x,z,&center);
    if(domain==NYC_ACTOR_GROUND_UNKNOWN)return NYC_BUS_FRAME_UNKNOWN;
    NYCBusFrame frame{x,center,z,heading,0,0,0,
        domain==NYC_ACTOR_GROUND_LEGACY?NYC_BUS_FRAME_LEGACY:NYC_BUS_FRAME_LEVEL};
    if(domain==NYC_ACTOR_GROUND_SURVEYED){
        NYCRoadSurface support{};
        const auto status=nyc_world_road_surface(w,x,z,heading,NYC_ROAD_BUS,&support);
        if(status==NYC_ROAD_SURFACE_UNKNOWN)return NYC_BUS_FRAME_UNKNOWN;
        if(status==NYC_ROAD_SURFACE_SURVEYED){
            frame.y=support.supportY;
            frame.pitch=std::atan(support.forwardGrade);
            frame.roll=std::atan(support.crossGrade);
            frame.residual=support.residual;
            frame.mode=NYC_BUS_FRAME_SURVEYED;
        }
    }
    if(!busFrameValid(frame))return NYC_BUS_FRAME_UNKNOWN;
    *out=frame;
    return frame.mode;
}
extern "C" uint32_t nyc_bus_frame_point(const NYCBusFrame*frame,double x,double y,double z,NYCBusPoint*out){
    if(!frame||!out||!busFrameValid(*frame)||
       !std::isfinite(x)||!std::isfinite(y)||!std::isfinite(z)||
       std::abs(x)>16||std::abs(y)>16||std::abs(z)>16)return 0;
    const auto point=busTransform(*frame,x,y,z);
    if(std::abs(point.x)>worldLimit||std::abs(point.z)>worldLimit||std::abs(point.y)>10016)return 0;
    *out=point;
    return 1;
}

extern "C" NYCDriveStats nyc_world_probe_drive(const NYCWorld*w,double x,double z){
    NYCDriveStats result{};
    result.blocked=NYC_DRIVE_WAITING;
    if(!w||!std::isfinite(x)||!std::isfinite(z)||std::abs(x)>worldLimit||std::abs(z)>worldLimit)return result;
    result.blocked=w->check(x,z,result.groundY);
    result.ready=(result.blocked==NYC_DRIVE_CLEAR);
    return result;
}

extern "C" void nyc_world_reset_walk(NYCWorld*w,double heading){
    if(!w||w->passenger.token)return;
    w->walk={};w->walk.heading=std::isfinite(heading)?std::remainder(heading,6.283185307179586):0;
    w->walkAccumulator=0;w->stats.vx=w->stats.vz=0;
}
extern "C" NYCWalkStats nyc_world_walk_stats(const NYCWorld*w){return w?w->walk:NYCWalkStats{};}
extern "C" NYCWalkStats nyc_world_probe_walk(const NYCWorld*w,double x,double z){
    NYCWalkStats result{};
    result.blocked=NYC_DRIVE_WAITING;
    if(!w||!std::isfinite(x)||!std::isfinite(z)||std::abs(x)>worldLimit||std::abs(z)>worldLimit)return result;
    result.blocked=w->check(x,z,result.groundY,walkRadius);
    result.ready=result.blocked==NYC_DRIVE_CLEAR;
    return result;
}
static void walkStep(NYCWorld*w,double x,double z,double dt,NYCSupportChoice*support,uint32_t allowed){
    if(!w||w->passenger.token||!std::isfinite(dt)||dt<=0)return;
    x=safe(x);z=safe(z);
    const double magnitude=std::min(1.0,std::hypot(x,z));
    const double len=std::hypot(x,z);
    if(len>1){x/=len;z/=len;}
    w->walkAccumulator+=std::min(dt,.1);
    for(int i=0;i<6&&w->walkAccumulator>=step-1e-12;++i){
        w->walkAccumulator=std::max(0.0,w->walkAccumulator-step);
        auto&s=w->stats;auto&p=w->walk;
        constexpr double radius=walkRadius;
        double ground=p.groundY;
        // Only the explicit layered path uses height continuity. The
        // ordinary game path retains its original highest-surface query.
        auto query=[&](double nx,double nz,double&y,NYCSupportChoice&candidate){
            if(!support)return w->check(nx,nz,y,radius);
            const auto clearance=w->checkFootprint(nx,nz,radius);
            if(clearance!=NYC_DRIVE_CLEAR)return clearance;
            if(!nyc_world_resolve_support(w,nx,nz,support->height,.35,.35,
                                         allowed,support->layer,&candidate))
                return uint32_t(NYC_DRIVE_NO_GROUND);
            y=candidate.height;return uint32_t(NYC_DRIVE_CLEAR);
        };
        NYCSupportChoice current{};
        p.blocked=query(s.x,s.z,ground,current);p.ready=p.blocked==NYC_DRIVE_CLEAR;
        const double oldX=s.x,oldZ=s.z;
        if(p.ready){
            p.groundY=ground;
            if(support)*support=current;
            // Analog stick: gradual walk, full deflection jog/run.
            const double target=magnitude<=.65 ? magnitude/0.65*1.55 : 1.55+(magnitude-.65)/.35*2.65;
            const double velocity=p.speed+std::clamp(target-p.speed,-9*step,7*step);
            if(magnitude>0.02){
                const double heading=std::atan2(x,-z);
                p.heading=std::remainder(p.heading+std::clamp(std::remainder(heading-p.heading,6.283185307179586),-8*step,8*step),6.283185307179586);
                const double dx=x/std::max(magnitude,1e-6)*velocity*step,dz=z/std::max(magnitude,1e-6)*velocity*step;
                auto attempt=[&](double nx,double nz){
                    double y=p.groundY;
                    NYCSupportChoice candidate{};
                    auto blocked=query(nx,nz,y,candidate);
                    if(blocked==NYC_DRIVE_CLEAR&&!w->dynamicClear(s.x,s.z,nx,nz,radius))blocked=NYC_DRIVE_COLLISION;
                    if(blocked!=NYC_DRIVE_CLEAR){p.blocked=blocked;return false;}
                    if(std::abs(y-p.groundY)>.35){p.blocked=NYC_DRIVE_NO_GROUND;return false;}
                    s.x=nx;s.z=nz;p.groundY=y;
                    if(support)*support=candidate;
                    return true;
                };
                if(!attempt(std::clamp(s.x+dx,-worldLimit,worldLimit),std::clamp(s.z+dz,-worldLimit,worldLimit))){
                    // Slide along a wall without bypassing residency/ground checks.
                    if(std::abs(dx)>1e-8)attempt(std::clamp(s.x+dx,-worldLimit,worldLimit),s.z);
                    if(std::abs(dz)>1e-8)attempt(s.x,std::clamp(s.z+dz,-worldLimit,worldLimit));
                }
            }
        }
        s.vx=(s.x-oldX)/step;s.vz=(s.z-oldZ)/step;
        p.speed=std::hypot(s.vx,s.vz);p.distance+=p.speed*step;
        ++s.tick;w->plan();
    }
}

extern "C" void nyc_world_walk_step(NYCWorld*w,double x,double z,double dt){
    walkStep(w,x,z,dt,nullptr,0);
}
extern "C" uint32_t nyc_world_walk_step_layered(NYCWorld*w,double x,double z,double dt,
    uint32_t allowed,NYCSupportChoice*support){
    if(!w||w->passenger.token||!support||!std::isfinite(x)||!std::isfinite(z)||
       std::abs(x)>1||std::abs(z)>1||!std::isfinite(dt)||dt<=0||dt>.1||
       !support->layer||!(allowed&support->layer))return 0;
    NYCSupportChoice verified{};
    // The owner must seed from an actual current-position layer query.
    // Never silently use a stale, moved, or invented support receipt.
    if(!nyc_world_resolve_support(w,w->stats.x,w->stats.z,support->height,1e-6,1e-6,
        allowed,support->layer,&verified)||verified.layer!=support->layer||
        verified.ordinal!=support->ordinal)return 0;
    walkStep(w,x,z,dt,support,allowed);
    return 1;
}

extern "C" void nyc_world_reset_ride(NYCWorld*w,double heading){
    if(!w||w->passenger.token)return;
    w->ride={};w->ride.heading=std::isfinite(heading)?std::remainder(heading,6.283185307179586):0;
    w->rideAccumulator=0;w->stats.vx=w->stats.vz=0;
}
extern "C" NYCRideStats nyc_world_ride_stats(const NYCWorld*w){return w?w->ride:NYCRideStats{};}
extern "C" void nyc_world_ride_step(NYCWorld*w,double steer,double throttle,uint32_t motor,double dt){
    if(!w||w->passenger.token||!std::isfinite(dt)||dt<=0)return;
    steer=safe(steer);throttle=safe(throttle);
    const double radius=motor?1.15:.65;
    const auto handling=nyc15handling::TwoWheel::profile(motor!=0);
    const double limit=handling.maximum,rolling=handling.rolling,drag=handling.drag,coast=handling.coast,brake=handling.brake;
    w->rideAccumulator+=std::min(dt,.1);
    for(int i=0;i<6&&w->rideAccumulator>=step-1e-12;++i){
        w->rideAccumulator=std::max(0.0,w->rideAccumulator-step);
        auto&s=w->stats;auto&b=w->ride;
        double ground=b.groundY;
        b.blocked=w->check(s.x,s.z,ground,radius);b.ready=b.blocked==NYC_DRIVE_CLEAR;
        double distance=0;
        if(b.ready){
            b.groundY=ground;
            NYCRoadSurface road{};
            nyc_world_road_surface(w,s.x,s.z,b.heading,motor?NYC_ROAD_MOTORCYCLE:NYC_ROAD_BICYCLE,&road);
            double speed=std::max(0.0,b.speed-(rolling+(throttle<0?-throttle*brake:throttle==0?coast:0))*step)/(1+drag*b.speed*step);
            if(throttle>0)speed=std::min(limit,speed+handling.power(throttle,speed)*step);
            if(nyc15road::graded(road)&&throttle>=0&&(b.speed>0||throttle>0)){
                speed=std::clamp(speed+nyc15road::longitudinal(road)*step,0.0,limit);
            }
            b.speed=speed;
            const double turn=handling.yaw(speed);
            b.heading=std::remainder(b.heading+steer*turn*step,6.283185307179586);
            const double dx=std::sin(b.heading)*speed*step,dz=-std::cos(b.heading)*speed*step;
            const int n=std::max(1,int(std::ceil(std::hypot(dx,dz)/.15)));
            for(int k=0;k<n;++k){
                const double nx=std::clamp(s.x+dx/n,-worldLimit,worldLimit),nz=std::clamp(s.z+dz/n,-worldLimit,worldLimit);
                b.blocked=w->check(nx,nz,ground,radius);
                if(b.blocked==NYC_DRIVE_CLEAR&&!w->dynamicClear(s.x,s.z,nx,nz,radius))b.blocked=NYC_DRIVE_COLLISION;
                if(b.blocked!=NYC_DRIVE_CLEAR){b.speed=0;break;}
                bool surveyed=false;
                if(nyc15road::graded(road)){
                    double sample=0;
                    surveyed=nyc_world_actor_ground(w,nx,nz,&sample)==NYC_ACTOR_GROUND_SURVEYED;
                }
                distance+=nyc15road::traveled(nx-s.x,nz-s.z,b.groundY,ground,surveyed);
                s.x=nx;s.z=nz;b.groundY=ground;
            }
        }else b.speed=0;
        const double target=-steer*std::min(1.0,b.speed/(motor?14:9))*(motor?.48:.34);
        b.lean+=(target-b.lean)*std::min(1.0,step*9);
        const double delta=distance/(motor?.34:.35);
        b.wheel=std::remainder(b.wheel+delta,6.283185307179586);
        if(!motor&&throttle>0)b.crank=std::remainder(b.crank+delta/3.2,6.283185307179586);
        s.vx=std::sin(b.heading)*b.speed;s.vz=-std::cos(b.heading)*b.speed;
        ++s.tick;w->plan();
    }
}

extern "C" int nyc_world_set_air_cell(NYCWorld*w,int32_t x,int32_t z,const NYCAirObstacle*o,uint32_t n){
    if(!w||n>22000||(!o&&n))return 0;
    auto it=w->physics.find({x,z});if(it==w->physics.end())return 0;
    for(uint32_t i=0;i<n;++i){const auto&b=o[i];const float v[]={b.x,b.z,b.halfX,b.halfZ,b.yaw,b.minY,b.maxY};
        for(float f:v)if(!std::isfinite(f)||std::abs(f)>1e6)return 0;
        if(b.halfX<=0||b.halfZ<=0||b.minY>b.maxY)return 0;
    }
    try{it->second.air.clear();if(n)it->second.air.assign(o,o+n);it->second.airReady=true;return 1;}catch(...){return 0;}
}
extern "C" uint32_t nyc_world_roof_cover(const NYCWorld*w,double x,double z,double eyeY){
    if(!w||!std::isfinite(x)||!std::isfinite(z)||!std::isfinite(eyeY)||
       std::abs(x)>worldLimit||std::abs(z)>worldLimit||std::abs(eyeY)>worldLimit)return 2;
    const auto it=w->physics.find({tileIndex(x),tileIndex(z)});
    if(it==w->physics.end()||!it->second.airReady)return 2;
    for(const auto&b:it->second.air){
        // Only geometry above the eye, never falsely certify being inside
        // a solid massing box as an accessible building interior.
        if(b.minY<eyeY+.15||b.maxY-b.minY<.02)continue;
        const double dx=x-b.x,dz=z-b.z,c=std::cos(b.yaw),s=std::sin(b.yaw);
        if(std::abs(dx*c-dz*s)<=b.halfX&&std::abs(dx*s+dz*c)<=b.halfZ)return 1;
    }
    return 0;
}
static uint32_t flightClear(const NYCWorld*w,double x,double z,double y){
    // Conservative game-only collision envelope, not aircraft simulation.
    constexpr double radius=6.5;
    for(int cx=tileIndex(x-radius);cx<=tileIndex(x+radius);++cx)
      for(int cz=tileIndex(z-radius);cz<=tileIndex(z+radius);++cz){
        auto it=w->physics.find({cx,cz});
        if(it==w->physics.end()||!it->second.airReady)return NYC_DRIVE_WAITING;
        for(const auto &b:it->second.air){
            if(y-.25>b.maxY||y+3.4<b.minY)continue;
            const double dx=x-b.x,dz=z-b.z,cs=std::cos(b.yaw),sn=std::sin(b.yaw);
            const double ox=std::max(0.0,std::abs(dx*cs-dz*sn)-b.halfX);
            const double oz=std::max(0.0,std::abs(dx*sn+dz*cs)-b.halfZ);
            if(ox*ox+oz*oz<radius*radius)return NYC_DRIVE_COLLISION;
        }
      }
    if(y<1){double ground=0;return w->check(x,z,ground,radius);}
    return NYC_DRIVE_CLEAR;
}
// Ground actors are represented as bounded planar footprints, not 3D
// aircraft bodies. Use the existing low-altitude restore threshold.
static bool flightDynamicOccupied(const NYCWorld*w,double x,double z){
    for(uint32_t i=0;i<w->dynamicCount;++i){
        const auto&p=w->dynamic[i];
        if(std::hypot(x-p.x,z-p.z)<6.5+p.radius)return true;
    }
    return false;
}
extern "C" uint32_t nyc_world_probe_spawn(const NYCWorld*w,uint32_t helicopter,double radius){
    if(!w||!std::isfinite(radius)||radius<=0||radius>6.5)return NYC_DRIVE_WAITING;
    if(helicopter){
        const auto status=flightClear(w,w->stats.x,w->stats.z,.25);
        return status==NYC_DRIVE_CLEAR&&flightDynamicOccupied(w,w->stats.x,w->stats.z)?uint32_t(NYC_DRIVE_COLLISION):status;
    }
    double y=0;return w->check(w->stats.x,w->stats.z,y,radius);
}
extern "C" void nyc_world_reset_flight(NYCWorld*w,double heading){
    if(!w||w->passenger.token)return;
    w->flight={};w->flight.heading=std::isfinite(heading)?std::remainder(heading,6.283185307179586):0;
    w->flight.altitude=.25;w->flightAccumulator=0;w->stats.vx=w->stats.vz=0;
}
extern "C" NYCFlightStats nyc_world_flight_stats(const NYCWorld*w){return w?w->flight:NYCFlightStats{};}
extern "C" void nyc_world_flight_step(NYCWorld*w,double turn,double forward,double lift,double dt){
    nyc_world_flight_controls(w,turn,forward,0,lift,dt);
}
extern "C" void nyc_world_flight_controls(NYCWorld*w,double turn,double forward,double lateral,double lift,double dt){
    if(!w||w->passenger.token||!std::isfinite(dt)||dt<=0)return;
    turn=safe(turn);forward=safe(forward);lateral=safe(lateral);lift=safe(lift);
    // The lateral game input is transient, never persisted as a held control.
    using H=nyc15handling::Helicopter;
    const double sideSpeed=lateral*H::lateralLimit;
    w->flightAccumulator+=std::min(dt,.1);
    for(int i=0;i<6&&w->flightAccumulator>=step-1e-12;++i){
        w->flightAccumulator=std::max(0.0,w->flightAccumulator-step);
        auto&s=w->stats;auto&f=w->flight;
        const double oldX=s.x,oldZ=s.z;
        f.blocked=flightClear(w,s.x,s.z,f.altitude);f.ready=f.blocked==NYC_DRIVE_CLEAR;
        if(f.ready){
            f.heading=std::remainder(f.heading+turn*H::yawRate*step,6.283185307179586);
            f.speed=H::axis(f.speed,forward,H::forwardResponse,H::backwardLimit,H::forwardLimit,1.8,step);
            f.verticalSpeed=H::axis(f.verticalSpeed,lift,H::verticalResponse,H::verticalLimit,H::verticalLimit,3.5,step);
            // No ground taxi: climb first, then translate. Independent axial checks allow hover.
            const double y=std::clamp(f.altitude+f.verticalSpeed*step,.25,H::ceiling);
            const double deltaY=y-f.altitude;
            const int verticalSlices=std::max(1,int(std::ceil(std::abs(deltaY)/H::sweepStep)));
            for(int k=0;k<verticalSlices;++k){
                const double next=std::clamp(f.altitude+deltaY/verticalSlices,.25,H::ceiling);
                auto status=flightClear(w,s.x,s.z,next);
                // Preserve ground actor clearance and allow upward escape.
                if(status==NYC_DRIVE_CLEAR&&next<4&&next<f.altitude&&flightDynamicOccupied(w,s.x,s.z))
                    status=NYC_DRIVE_COLLISION;
                if(status!=NYC_DRIVE_CLEAR){f.verticalSpeed=0;f.blocked=status;break;}
                f.altitude=next;
            }
            if(f.altitude<=.25||f.altitude>=H::ceiling)f.verticalSpeed=0;
            if(f.altitude>1){
                const double rawX=std::sin(f.heading)*f.speed+std::cos(f.heading)*sideSpeed;
                const double rawZ=-std::cos(f.heading)*f.speed+std::sin(f.heading)*sideSpeed;
                const double magnitude=std::hypot(rawX,rawZ);
                const double scale=magnitude>H::forwardLimit?H::forwardLimit/magnitude:1;
                const double dx=rawX*scale*step,dz=rawZ*scale*step;
                const int slices=std::max(1,int(std::ceil(std::hypot(dx,dz)/H::sweepStep)));
                for(int k=0;k<slices;++k){
                    const double x=std::clamp(s.x+dx/slices,-worldLimit,worldLimit);
                    const double z=std::clamp(s.z+dz/slices,-worldLimit,worldLimit);
                    auto status=flightClear(w,x,z,f.altitude);
                    if(status==NYC_DRIVE_CLEAR&&f.altitude<4&&!w->dynamicClear(s.x,s.z,x,z,6.5))
                        status=NYC_DRIVE_COLLISION;
                    if(status!=NYC_DRIVE_CLEAR){f.speed=0;f.blocked=status;break;}
                    s.x=x;s.z=z;
                }
            }else f.speed=0;
        }else{f.speed=0;f.verticalSpeed=0;}
        f.pitch+=(H::pitch(f.speed)-f.pitch)*std::min(1.0,step*5);
        f.roll+=(std::clamp(lateral*.28+turn*.08,-.28,.28)-f.roll)*std::min(1.0,step*5);
        f.rotor=std::remainder(f.rotor+35*step,6.283185307179586);
        s.vx=(s.x-oldX)/step;s.vz=(s.z-oldZ)/step;
        ++s.tick;w->plan();
    }
}

extern "C" int nyc_world_set_dynamic(NYCWorld*w,const NYCDynamicCircle*p,uint32_t count){
    if(!w||count>NYC_DYNAMIC_CAPACITY||(!p&&count))return 0;
    for(uint32_t i=0;i<count;++i)if(!std::isfinite(p[i].x)||!std::isfinite(p[i].z)||!std::isfinite(p[i].radius)||
      std::abs(p[i].x)>worldLimit||std::abs(p[i].z)>worldLimit||p[i].radius<=0||p[i].radius>8)return 0;
    if(count)std::copy_n(p,count,w->dynamic.begin());
    w->dynamicCount=count;w->dynamicVehicleCount=0;return 1;
}
extern "C" int nyc_world_set_dynamic_vehicles(NYCWorld*w,const NYCObstacle*p,uint32_t count){
    if(!w||count>NYC_DYNAMIC_VEHICLE_CAPACITY||count>w->dynamicCount||(!p&&count))return 0;
    for(uint32_t i=0;i<count;++i){
        const auto&b=p[i];
        if(!std::isfinite(b.x)||!std::isfinite(b.z)||!std::isfinite(b.halfX)||!std::isfinite(b.halfZ)||!std::isfinite(b.yaw)||
           b.x!=w->dynamic[i].x||b.z!=w->dynamic[i].z||b.halfX<=0||b.halfX>2||b.halfZ<=0||b.halfZ>6.5)return 0;
    }
    if(count)std::copy_n(p,count,w->dynamicVehicles.begin());
    w->dynamicVehicleCount=count;return 1;
}
extern "C" uint32_t nyc_world_local_transfer(NYCWorld*w,double x,double z,double radius,uint32_t apply){
    return nyc_world_park_transfer(w,x,z,radius,0,apply);
}
extern "C" uint32_t nyc_world_park_transfer(NYCWorld*w,double x,double z,double radius,uint32_t aircraft,uint32_t apply){
    if(!w||w->passenger.token||!std::isfinite(x)||!std::isfinite(z)||!std::isfinite(radius)||std::abs(x)>worldLimit||std::abs(z)>worldLimit||
       aircraft>2||apply>1||radius<.3||radius>(aircraft==1?6.5:1.15)||
       std::hypot(x-w->stats.x,z-w->stats.z)>(aircraft?8.0:4.0))return NYC_DRIVE_COLLISION;
    if(aircraft==1){
        auto status=flightClear(w,x,z,.25);
        if(status!=NYC_DRIVE_CLEAR)return status;
    }
    const double ox=w->stats.x,oz=w->stats.z;
    const int steps=std::max(1,int(std::ceil(std::hypot(x-ox,z-oz)/.15)));
    double last=0;
    for(int i=0;i<=steps;++i){
        double height=0;const double f=double(i)/steps;
        const auto status=w->check(ox+(x-ox)*f,oz+(z-oz)*f,height,i==steps?radius:.3);
        if(status!=NYC_DRIVE_CLEAR)return status;
        if(i&&std::abs(height-last)>.35)return NYC_DRIVE_NO_GROUND;
        last=height;
    }
    if(apply){w->stats.x=x;w->stats.z=z;w->stats.vx=w->stats.vz=0;w->plan();}
    return NYC_DRIVE_CLEAR;
}

namespace {
constexpr double cabinFloor=.49,passengerRadius=.35;
constexpr double bodyHalfX=1.34,bodyHalfZ=5.78;
constexpr double piPassenger=3.14159265358979323846;
bool passengerPoseValid(const NYCTransitPassengerPose*p){
    if(!p||!p->actor||!p->token||p->seat>=12||p->originLane==p->destinationLane||
       p->dwell>80||p->atDestination>1)return false;
    for(double v:{p->x,p->z,p->seatX,p->seatZ,p->doorX,p->doorZ})
        if(!std::isfinite(v)||std::abs(v)>worldLimit)return false;
    if(!std::isfinite(p->heading)||std::abs(p->heading)>piPassenger+.001||
       !std::isfinite(p->speed)||p->speed<0||p->speed>30)return false;
    if(p->atDestination&&(p->currentLane!=p->destinationLane||p->dwell<10||p->dwell>70))return false;
    const double a=piPassenger-p->heading,cs=std::cos(a),sn=std::sin(a);
    const double sx=p->seat%2==0?-.10:.10,sz=-4.55+.70*p->seat;
    return std::hypot(p->seatX-(p->x+sx*cs+sz*sn),p->seatZ-(p->z-sx*sn+sz*cs))<.001&&
           std::hypot(p->doorX-(p->x-1.45*cs+4.86*sn),p->doorZ-(p->z+1.45*sn+4.86*cs))<.001;
}
bool supportMatches(const NYCWorld*w,const NYCTransitPassengerPose*p){
    const auto&s=w->passenger;
    return s.token==p->token&&s.actor==p->actor&&s.seat==p->seat&&
           s.origin==p->originLane&&s.destination==p->destinationLane;
}
bool passengerOpen(const NYCTransitPassengerPose*p){
    return p->speed<=.01&&p->dwell>=10&&p->dwell<=70;
}
double pointBoxGap(double x,double z,double cx,double cz,double yaw,double hx,double hz){
    const double cs=std::cos(yaw),sn=std::sin(yaw),dx=x-cx,dz=z-cz;
    const double lx=std::abs(dx*cs-dz*sn)-hx,lz=std::abs(dx*sn+dz*cs)-hz;
    return std::hypot(std::max(0.0,lx),std::max(0.0,lz));
}
// The traffic snapshot contains leading oriented vehicle boxes. Ignore only
// the one matching the leased bus's exact native center and dimensions.
// Every other vehicle and pedestrian remains an obstacle.
int ownBus(const NYCWorld*w,const NYCTransitPassengerPose*p){
    for(uint32_t i=0;i<w->dynamicVehicleCount&&i<w->dynamicCount;++i){
        const auto&box=w->dynamicVehicles[i];
        if(std::hypot(box.x-p->x,box.z-p->z)<=.05&&
           std::abs(box.halfX-bodyHalfX)<=.02&&std::abs(box.halfZ-bodyHalfZ)<=.02&&
           std::abs(std::remainder(box.yaw-(piPassenger-p->heading),2*piPassenger))<=.02&&
           std::hypot(w->dynamic[i].x-p->x,w->dynamic[i].z-p->z)<=.05)
            return int(i);
    }
    return -1;
}
bool passengerDynamicClear(const NYCWorld*w,double x,double z,int bus){
    for(uint32_t i=0;i<w->dynamicCount;++i){
        if(int(i)==bus)continue;
        if(i<w->dynamicVehicleCount){
            const auto&b=w->dynamicVehicles[i];
            if(pointBoxGap(x,z,b.x,b.z,b.yaw,b.halfX,b.halfZ)<passengerRadius)return false;
        }else{
            const auto&c=w->dynamic[i];
            if(std::hypot(x-c.x,z-c.z)<passengerRadius+c.radius)return false;
        }
    }
    return true;
}
uint32_t passengerGroundPath(const NYCWorld*w,double ax,double az,double bx,double bz,
                             int bus,bool checkDynamic,double&last){
    const double length=std::hypot(bx-ax,bz-az);
    if(length>12)return NYC_DRIVE_COLLISION;
    const int count=std::max(1,int(std::ceil(length/.15)));
    for(int i=0;i<=count;++i){
        const double f=double(i)/count,x=ax+(bx-ax)*f,z=az+(bz-az)*f;
        double y=0;
        const auto status=w->check(x,z,y,passengerRadius);
        if(status!=NYC_DRIVE_CLEAR)return status;
        if(i&&std::abs(y-last)>.35)return NYC_DRIVE_NO_GROUND;
        if(checkDynamic&&!passengerDynamicClear(w,x,z,bus))return NYC_DRIVE_COLLISION;
        last=y;
    }
    return NYC_DRIVE_CLEAR;
}
struct PassengerAnchors {
    NYCBusFrame frame{};
    NYCBusPoint seat{},door{};
};
uint32_t passengerAnchors(const NYCWorld*w,const NYCTransitPassengerPose*p,PassengerAnchors&anchors){
    if(nyc_world_bus_frame(w,p->x,p->z,p->heading,&anchors.frame)==NYC_BUS_FRAME_UNKNOWN)
        return NYC_DRIVE_WAITING;
    const double sx=p->seat%2==0?-.10:.10,sz=-4.55+.70*p->seat;
    if(!nyc_bus_frame_point(&anchors.frame,sx,cabinFloor,sz,&anchors.seat)||
       !nyc_bus_frame_point(&anchors.frame,-1.45,cabinFloor,4.86,&anchors.door))
        return NYC_DRIVE_NO_GROUND;
    double surface=0,seatGround=0;
    const auto status=w->check(anchors.seat.x,anchors.seat.z,seatGround,passengerRadius);
    if(status!=NYC_DRIVE_CLEAR)return status;
    if(w->groundAt(p->x,p->z,surface)!=NYC_DRIVE_CLEAR)return NYC_DRIVE_WAITING;
    if(std::abs(surface-seatGround)>2.0||
       std::abs(anchors.seat.y-seatGround)>2.0)return NYC_DRIVE_NO_GROUND;
    return NYC_DRIVE_CLEAR;
}
void installPassenger(NYCWorld*w,const NYCTransitPassengerPose*p,const PassengerAnchors&anchors){
    w->passenger={p->token,p->tick,p->actor,p->seat,p->originLane,p->destinationLane,p->x,p->z,p->heading};
    w->stats.x=anchors.seat.x;w->stats.z=anchors.seat.z;
    w->stats.vx=std::sin(p->heading)*p->speed;
    w->stats.vz=-std::cos(p->heading)*p->speed;
    w->walk.heading=p->heading;w->walk.groundY=anchors.seat.y;
    w->walk.speed=0;w->walk.ready=1;w->walk.blocked=NYC_DRIVE_CLEAR;
    w->walkAccumulator=0;
    w->plan();
}
}
extern "C" uint64_t nyc_world_passenger_token(const NYCWorld*w){
    return w?w->passenger.token:0;
}
extern "C" uint32_t nyc_world_passenger_attach(NYCWorld*w,const NYCTransitPassengerPose*p,uint32_t apply){
    if(!w||!passengerPoseValid(p)||apply>1||w->passenger.token||
       p->currentLane!=p->originLane||!passengerOpen(p)||!w->walk.ready||
       w->walk.speed>1.5||std::hypot(w->stats.x-p->doorX,w->stats.z-p->doorZ)>2)
        return NYC_DRIVE_COLLISION;
    const int bus=ownBus(w,p);
    if(bus<0)return NYC_DRIVE_WAITING;
    PassengerAnchors anchors;
    auto status=passengerAnchors(w,p,anchors);
    if(status!=NYC_DRIVE_CLEAR)return status;
    if(std::hypot(w->stats.x-anchors.door.x,w->stats.z-anchors.door.z)>2.0)return NYC_DRIVE_COLLISION;
    double y=0;
    status=passengerGroundPath(w,w->stats.x,w->stats.z,anchors.door.x,anchors.door.z,bus,true,y);
    if(status!=NYC_DRIVE_CLEAR)return status;
    status=passengerGroundPath(w,anchors.door.x,anchors.door.z,anchors.seat.x,anchors.seat.z,bus,false,y);
    if(status!=NYC_DRIVE_CLEAR)return status;
    if(apply)installPassenger(w,p,anchors);
    return NYC_DRIVE_CLEAR;
}
extern "C" uint32_t nyc_world_passenger_follow(NYCWorld*w,const NYCTransitPassengerPose*p,uint32_t apply){
    if(!w||!passengerPoseValid(p)||apply>1||!supportMatches(w,p)||p->tick<w->passenger.tick)
        return NYC_DRIVE_COLLISION;
    const auto elapsed=p->tick-w->passenger.tick;
    if(elapsed>2||std::hypot(p->x-w->passenger.centerX,p->z-w->passenger.centerZ)>4.0*double(elapsed)+.001)
        return NYC_DRIVE_COLLISION;
    PassengerAnchors anchors;
    const auto status=passengerAnchors(w,p,anchors);
    if(status!=NYC_DRIVE_CLEAR)return status;
    const double distance=std::hypot(anchors.seat.x-w->stats.x,anchors.seat.z-w->stats.z);
    // Native traffic advances in 0.1s quanta. No stale jump or teleport.
    // Same-tick readbacks must agree with the installed seat position.
    if((elapsed==0&&distance>.001)||elapsed>2||distance>4.0*double(elapsed)+.001)
        return NYC_DRIVE_COLLISION;
    if(apply){
        installPassenger(w,p,anchors);
        w->stats.tick+=elapsed;
    }
    return NYC_DRIVE_CLEAR;
}
extern "C" uint32_t nyc_world_passenger_exit(NYCWorld*w,const NYCTransitPassengerPose*p,double x,double z,uint32_t apply){
    if(!w||!passengerPoseValid(p)||apply>1||!supportMatches(w,p)||
       p->tick!=w->passenger.tick||!passengerOpen(p)||
       !std::isfinite(x)||!std::isfinite(z)||std::abs(x)>worldLimit||std::abs(z)>worldLimit||
       std::hypot(x-p->doorX,z-p->doorZ)>2.5)
        return NYC_DRIVE_COLLISION;
    PassengerAnchors anchors;
    const auto admission=passengerAnchors(w,p,anchors);
    if(admission!=NYC_DRIVE_CLEAR)return admission;
    if(std::hypot(x-anchors.door.x,z-anchors.door.z)>2.5||
       std::hypot(w->stats.x-anchors.seat.x,w->stats.z-anchors.seat.z)>.001)
        return NYC_DRIVE_COLLISION;
    if(pointBoxGap(x,z,p->x,p->z,piPassenger-p->heading,bodyHalfX,bodyHalfZ)<passengerRadius)
        return NYC_DRIVE_COLLISION;
    const int bus=ownBus(w,p);
    if(bus<0)return NYC_DRIVE_WAITING;
    double y=0;
    auto status=passengerGroundPath(w,anchors.seat.x,anchors.seat.z,anchors.door.x,anchors.door.z,bus,false,y);
    if(status!=NYC_DRIVE_CLEAR)return status;
    status=passengerGroundPath(w,anchors.door.x,anchors.door.z,x,z,bus,true,y);
    if(status!=NYC_DRIVE_CLEAR)return status;
    if(apply){
        w->passenger={};
        w->stats.x=x;w->stats.z=z;w->stats.vx=w->stats.vz=0;
        w->walk.heading=p->heading;w->walk.speed=0;w->walk.groundY=y;
        w->walk.blocked=NYC_DRIVE_CLEAR;w->walk.ready=1;
        w->walkAccumulator=0;
        w->plan();
    }
    return NYC_DRIVE_CLEAR;
}

extern "C" uint32_t nyc_world_restore_motion(NYCWorld*w,const NYCPlayerMotion*m,uint32_t apply){
    if(!w||w->passenger.token||!m||m->mode>5||apply>1||w->driveFamily!=NYC_FLEET_SEDAN)return NYC_DRIVE_COLLISION;
    const double pi=3.141592653589793;
    for(double v:{m->heading,m->speed,m->altitude,m->verticalSpeed,m->walkDistance,m->lean,m->wheel,m->crank,m->pitch,m->roll,m->rotor})
        if(!std::isfinite(v))return NYC_DRIVE_COLLISION;
    if(std::abs(m->heading)>pi+.001||m->walkDistance<0||m->walkDistance>1e8||
       std::abs(m->lean)>.481||std::abs(m->wheel)>pi+.001||std::abs(m->crank)>pi+.001||
       std::abs(m->pitch)>.25||std::abs(m->roll)>.281||std::abs(m->rotor)>pi+.001)
        return NYC_DRIVE_COLLISION;
    const double minSpeed[]={0,-w->profile().reverse,0,0,0,-nyc15handling::Helicopter::backwardLimit};
    const double maxSpeed[]={44.445,w->profile().speed,4.201,nyc15handling::TwoWheel::profile(false).maximum,nyc15handling::TwoWheel::profile(true).maximum,nyc15handling::Helicopter::forwardLimit};
    if(m->speed<minSpeed[m->mode]-.0001||m->speed>maxSpeed[m->mode]+.0001)return NYC_DRIVE_COLLISION;
    if(m->mode==5){
        if(m->altitude<.25||m->altitude>nyc15handling::Helicopter::ceiling||std::abs(m->verticalSpeed)>nyc15handling::Helicopter::verticalLimit+.0001)return NYC_DRIVE_COLLISION;
    }else if(m->altitude!=0||m->verticalSpeed!=0)return NYC_DRIVE_COLLISION;
    const double radii[]={0,1.05,.30,.65,1.15,6.5};
    const double radius=radii[m->mode],x=w->stats.x,z=w->stats.z;
    double ground=0;
    const auto status=m->mode==0?uint32_t(NYC_DRIVE_CLEAR):m->mode==5?flightClear(w,x,z,m->altitude):w->check(x,z,ground,radius);
    if(status!=NYC_DRIVE_CLEAR)return status;
    // Ground/low-altitude resume cannot start inside another actor.
    if(m->mode!=0 && (m->mode!=5||m->altitude<4)){
        for(uint32_t i=0;i<w->dynamicCount;++i){
            const auto&p=w->dynamic[i];
            if(std::hypot(x-p.x,z-p.z)<radius+p.radius)return NYC_DRIVE_COLLISION;
        }
    }
    if(!apply)return NYC_DRIVE_CLEAR;
    w->accumulator=w->driveAccumulator=w->walkAccumulator=w->rideAccumulator=w->flightAccumulator=0;
    w->stats.vx=w->stats.vz=0;
    switch(m->mode){
        case 1:w->drive={m->heading,m->speed,ground,NYC_DRIVE_CLEAR,1};w->resetDynamics();break;
        case 2:w->walk={m->heading,m->speed,ground,m->walkDistance,NYC_DRIVE_CLEAR,1};break;
        case 3:case 4:w->ride={m->heading,m->speed,ground,m->lean,m->wheel,m->crank,NYC_DRIVE_CLEAR,1};break;
        case 5:w->flight={m->heading,m->speed,m->altitude,m->verticalSpeed,m->pitch,m->roll,m->rotor,NYC_DRIVE_CLEAR,1};break;
        default:break;
    }
    // No input replay or position displacement at commit. Future motion uses
    // the existing collision-swept integrators with fresh controls.
    w->plan();return NYC_DRIVE_CLEAR;
}

extern "C" uint32_t nyc_world_restore_road_family(NYCWorld*w,uint32_t family,uint32_t revision,
    const NYCPlayerMotion*m,const NYCDriveContinuation*d,uint32_t apply){
    // Structural native restore includes all five nondefault profiles.
    // Asset admission remains the Swift session owner's exact mask gate.
    const auto*p=nyc15fleet::find(family);
    if(!w||!p||family<NYC_FLEET_GT||family>NYC_FLEET_PICKUP||revision!=1||apply>1||
       !m||m->mode!=1||w->passenger.token||w->driveFamily!=NYC_FLEET_SEDAN||
       !validDriveContinuation(d,*p))return NYC_DRIVE_COLLISION;
    for(double v:{m->heading,m->speed,m->altitude,m->verticalSpeed,m->walkDistance,m->lean,
                  m->wheel,m->crank,m->pitch,m->roll,m->rotor})
        if(!std::isfinite(v))return NYC_DRIVE_COLLISION;
    const double pi=3.141592653589793;
    if(std::abs(m->heading)>pi+.001||m->speed < -p->reverse-.0001||m->speed>p->speed+.0001||
       m->altitude!=0||m->verticalSpeed!=0||m->walkDistance<0||m->walkDistance>1e8||
       std::abs(m->lean)>.481||std::abs(m->wheel)>pi+.001||std::abs(m->crank)>pi+.001||
       std::abs(m->pitch)>.25||std::abs(m->roll)>.281||std::abs(m->rotor)>pi+.001)
        return NYC_DRIVE_COLLISION;
    double ground=0;
    const auto status=familyPlacement(w,family,w->stats.x,w->stats.z,m->heading,ground);
    if(status!=NYC_DRIVE_CLEAR||!apply)return status;
    // All fallible checks precede mutation, on the sole simulation owner.
    w->driveFamily=family;
    w->accumulator=w->driveAccumulator=w->walkAccumulator=w->rideAccumulator=w->flightAccumulator=0;
    w->stats.vx=w->stats.vz=0;
    w->drive={m->heading,m->speed,ground,NYC_DRIVE_CLEAR,1};
    w->resetDynamics();
    w->dynamics.pitch=d->pitch;w->dynamics.roll=d->roll;w->dynamics.heave=d->heave;
    w->dynamics.steering=d->steering;w->dynamics.wheel=d->wheel;
    w->pitchVelocity=d->pitchVelocity;w->rollVelocity=d->rollVelocity;w->heaveVelocity=d->heaveVelocity;
    w->plan();return NYC_DRIVE_CLEAR;
}
