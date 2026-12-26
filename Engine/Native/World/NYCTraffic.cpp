#include "../Interop/NYCNativeCore.h"
#include "NYCV15RoadFleet.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <map>
#include <queue>
#include <limits>
#include <memory>
#include <vector>
namespace {
constexpr double cell=64,keep=224,spawnNear=35,spawnFar=175,spacing=9;
constexpr int cap=NYC_TRAFFIC_CAPACITY;
using Key=std::pair<int,int>;
Key key(double x,double z){return {int(std::floor(x/cell)),int(std::floor(z/cell))};}
struct Car {bool used=false;uint32_t lane=0,id=0;double s=0,v=0;int link=-1;double progress=0;uint32_t terminalTicks=0;};
struct Curve {
    NYCLaneLink link{};
    std::array<double,17> xs{},zs{},distance{};
    double length=0,minX=0,maxX=0,minZ=0,maxZ=0;
};
Curve makeCurve(const NYCLaneLink& l){
    Curve c;c.link=l;
    for(int i=0;i<=16;++i){
        const double t=i/16.0,u=1-t;
        c.xs[i]=u*u*u*l.x0+3*u*u*t*l.x1+3*u*t*t*l.x2+t*t*t*l.x3;
        c.zs[i]=u*u*u*l.z0+3*u*u*t*l.z1+3*u*t*t*l.z2+t*t*t*l.z3;
        if(i)c.length+=std::hypot(c.xs[i]-c.xs[i-1],c.zs[i]-c.zs[i-1]);
        c.distance[i]=c.length;
    }
    c.minX=std::min({l.x0,l.x1,l.x2,l.x3})-4.0;c.maxX=std::max({l.x0,l.x1,l.x2,l.x3})+4.0;
    c.minZ=std::min({l.z0,l.z1,l.z2,l.z3})-4.0;c.maxZ=std::max({l.z0,l.z1,l.z2,l.z3})+4.0;
    return c;
}
bool overlaps(const Curve&a,const Curve&b){return a.minX<=b.maxX&&a.maxX>=b.minX&&a.minZ<=b.maxZ&&a.maxZ>=b.minZ;}
}
struct NYCTraffic {
    std::vector<NYCLane> lanes;
    std::map<Key,std::vector<uint32_t>> index;
    std::array<Car,cap> cars{};
    double accumulator=0;
    std::vector<Curve> curves;
    std::vector<std::vector<uint32_t>> outgoing;
    uint64_t turns=0;
    std::vector<uint8_t> signals; // 0 uncontrolled, 1 X axis, 2 Z axis
    NYCTrafficStats stats{0,0,0,0,0,0,cap,0,0};
    std::map<Key,std::vector<uint32_t>> signalIndex;
    std::array<NYCDynamicCircle,NYC_TRAFFIC_OBSTACLE_CAPACITY> obstacles{};
    uint32_t obstacleCount=0;
    bool fleet=false;
    uint32_t roadFamilyMask=0;
    struct PassengerLease {
        uint32_t actor=0,seat=0,origin=0,destination=0;
        uint64_t token=0;
    };
    PassengerLease passenger{};
    uint64_t passengerSerial=0;
    struct Trip {
        uint32_t actor=0,goal=0;
        uint64_t retry=0;
        size_t cursor=0;
        std::vector<uint32_t> route;
        uint32_t stopLane=UINT32_MAX,dwell=0;
    };
    std::array<Trip,cap> trips{};
    size_t routeOwner=0;
    // Bounded A*: path cost is directed connector length + lane length
    // with nonnegative congestion penalties. Straight-line endpoint distance
    // is admissible since all edge travel costs are at least geometric length.
    std::vector<uint32_t> route(uint32_t from,uint32_t to,const std::map<uint32_t,uint32_t>&load)const {
        if(from>=lanes.size()||to>=lanes.size())return {};
        if(from==to)return {from};
        constexpr size_t budget=4096,maxPath=512;
        using Node=std::pair<double,uint32_t>;
        std::priority_queue<Node,std::vector<Node>,std::greater<Node>> open;
        std::map<uint32_t,std::pair<double,uint32_t>> best;
        const auto&goal=lanes[to];
        const double gx=goal.x+goal.dx*goal.length,gz=goal.z+goal.dz*goal.length;
        auto h=[&](uint32_t n){
            const auto&l=lanes[n];
            return std::hypot(l.x+l.dx*l.length-gx,l.z+l.dz*l.length-gz);
        };
        best[from]={0,from};open.emplace(h(from),from);
        size_t expanded=0,examined=0;
        while(!open.empty()&&expanded<budget&&examined<budget*16){
            const auto [priority,u]=open.top();open.pop();++examined;
            const double cost=best.at(u).first;
            if(priority>cost+h(u)+1e-7)continue;
            if(u==to){
                std::vector<uint32_t> result;
                for(uint32_t v=to;;v=best.at(v).second){
                    if(result.size()>=maxPath)return {};
                    result.push_back(v);if(v==from)break;
                }
                std::reverse(result.begin(),result.end());return result;
            }
            ++expanded;
            for(uint32_t k:outgoing[u]){
                if(++examined>=budget*16)break;
                const auto&c=curves[k];const uint32_t v=c.link.to;
                const auto density=load.find(v);
                const double next=cost+c.length+lanes[v].length+12.0*(density==load.end()?0:density->second);
                auto found=best.find(v);
                if(found==best.end()||next<found->second.first-1e-8){
                    best[v]={next,u};open.emplace(next+h(v),v);
                }
            }
        }
        return {};
    }
    Trip& tripFor(size_t i){
        auto&trip=trips[i];const auto&c=cars[i];
        if(trip.actor!=c.id){
            trip=Trip{};trip.actor=c.id;
            trip.goal=uint32_t((uint64_t(c.id)*2654435761ULL)%lanes.size());
        }
        return trip;
    }
    std::map<uint32_t,double> transitStops;
    bool explicitStops=false;
    std::map<uint32_t,std::vector<uint32_t>> transitLegs;
    // Old fixture/pack fallback; production uses compiled curb-matched stops.
    double busStop(uint32_t lane)const {
        if(explicitStops){auto i=transitStops.find(lane);return i==transitStops.end()||(!transitLegs.empty()&&!transitLegs.count(lane))?-1:i->second;}
        const auto&l=lanes[lane];
        return l.length>=70 && lane%4==0 ? double(l.length)*.55:-1;
    }
    void planOne(const std::map<uint32_t,uint32_t>&load){
        if(!fleet||lanes.size()<2)return;
        for(size_t n=0;n<cars.size();++n){
            const size_t i=(routeOwner+n)%cars.size();const auto&c=cars[i];
            if(!c.used){trips[i]=Trip{};continue;}
            auto&trip=tripFor(i);
            if(c.link>=0||stats.tick<trip.retry)continue;
            if(!trip.route.empty()&&trip.cursor+1<trip.route.size()&&trip.route[trip.cursor]==c.lane)continue;
            // Once at a service endpoint, follow the precompiled reciprocal leg.
            // The same saved OD route/cursor is used; no second mutable route owner.
            if(kind(c.id)==3&&!transitLegs.empty()){
                const auto leg=transitLegs.find(c.lane);
                if(leg!=transitLegs.end()){
                    trip.route=leg->second;trip.goal=trip.route.back();trip.cursor=0;trip.retry=stats.tick;
                    routeOwner=(i+1)%cars.size();break;
                }
                auto goal=transitLegs.lower_bound(trip.goal);
                if(goal==transitLegs.end())goal=transitLegs.begin();
                trip.goal=goal->first;
                try{trip.route=route(c.lane,trip.goal,load);}catch(...){trip.route.clear();}
                trip.cursor=0;trip.retry=stats.tick+(trip.route.size()>1?0:100);
                if(trip.route.size()<2){trip.route.clear();trip.goal=uint32_t((uint64_t(goal->first)+1)%lanes.size());}
                routeOwner=(i+1)%cars.size();break;
            }
            // A stable OD target; on arrival/unreachable component try a
            // different deterministic destination after a bounded retry delay.
            if(trip.goal==c.lane)trip.goal=uint32_t((uint64_t(trip.goal)+uint64_t(c.id)*17+1)%lanes.size());
            try{trip.route=route(c.lane,trip.goal,load);}catch(...){trip.route.clear();}
            trip.cursor=0;
            trip.retry=stats.tick+(trip.route.size()>1?0:100);
            if(trip.route.size()<2){trip.route.clear();trip.goal=uint32_t((uint64_t(trip.goal)+uint64_t(c.id)*31+1)%lanes.size());}
            routeOwner=(i+1)%cars.size();break;
        }
    }
    uint32_t kind(uint32_t id)const{return nyc_traffic_vehicle_kind(id,fleet?1:0);}
    uint32_t family(uint32_t id)const{return nyc_traffic_road_family_for_id(id,fleet?1:0,roadFamilyMask);}
    NYCTrafficVehicleSpec spec(uint32_t id)const{
        const uint32_t k=kind(id),f=family(id);
        if(k==3)return {k,UINT32_MAX,1.34,5.78,1.05,3.6,.49,6.1,8.5};
        if(k==2)return {k,UINT32_MAX,1.08,2.30,.85,1.4,.38,2.65,10.5};
        if(k==1)return {k,UINT32_MAX,1.04,2.25,.83,1.38,.35,2.2,11.0};
        const auto&p=nyc15fleet::get(f);
        // Preserve old sedan spacing exactly; use a conservative circumscribed
        // radius for wider or longer newly admitted authored bodies.
        const double radius=f==NYC_FLEET_SEDAN?2.2:p.extent();
        return {k,f,p.halfX,p.halfZ,p.halfTrack,p.halfWheelbase,p.wheelRadius,radius,11.0};
    }
    double radius(uint32_t id)const{return spec(id).radius;}
    double gap(uint32_t a,uint32_t b)const{return std::max(spacing,radius(a)+radius(b)+3.0);}
    double limit(uint32_t id)const{return spec(id).speedLimit;}
    double accelerate(uint32_t id)const{
        if(kind(id)==3)return .11;
        const auto f=family(id);
        if(f==UINT32_MAX||f==NYC_FLEET_SEDAN)return .2;
        // NPCs remain city traffic, regardless of the player response cap.
        return std::clamp(nyc15fleet::get(f).acceleration*.025,.14,.24);
    }
    struct Crossing {double minX,maxX,minZ,maxZ;};
    std::array<Crossing,NYC_TRAFFIC_CROSSING_CAPACITY> crossings{};
    size_t crossingCount=0;
    // The same conservative hull rule governs both crossing lease renewal
    // and connector admission. Otherwise a new connector can invalidate a
    // previously admitted pedestrian lease and freeze the owner on its next tick.
    static bool crossingConflicts(const Crossing&r,const Curve&v,double radius){
        const double extra=std::max(0.0,radius-2.2);
        return r.minX-extra<=v.maxX&&r.maxX+extra>=v.minX&&
               r.minZ-extra<=v.maxZ&&r.maxZ+extra>=v.minZ;
    }
    static bool contains(const Crossing&r,double x,double z){
        return x>=r.minX&&x<=r.maxX&&z>=r.minZ&&z<=r.maxZ;
    }
    // Closed slab intersection, conservative expanded crossing corridor.
    static double entry(const Crossing&r,double x,double z,double nx,double nz){
        double lo=0,hi=1;
        auto slab=[&](double p,double d,double a,double b){
            if(std::abs(d)<1e-12)return p>=a&&p<=b;
            double t=(a-p)/d,u=(b-p)/d;if(t>u)std::swap(t,u);
            lo=std::max(lo,t);hi=std::min(hi,u);return lo<=hi;
        };
        return slab(x,nx-x,r.minX,r.maxX)&&slab(z,nz-z,r.minZ,r.maxZ)?lo:2.0;
    }
    // Sweep a point against a combined footprint. This is deliberately
    // also used for a connector's upstream follower: once the lead car
    // leaves the straight lane it remains a physical obstacle.
    static double circleFraction(double x,double z,double nx,double nz,double cx,double cz,double radius){
        const double dx=nx-x,dz=nz-z,a=dx*dx+dz*dz;
        if(a<=1e-12)return 1;
        const double ox=x-cx,oz=z-cz,b=ox*dx+oz*dz,c=ox*ox+oz*oz-radius*radius;
        if(c<=0)return b<0?0.0:1.0; // permit escape, never deepen an existing overlap
        if(b>=0)return 1;
        const double disc=b*b-a*c;
        if(disc<0)return 1;
        const double enter=(-b-std::sqrt(disc))/a;
        return enter<=1?std::max(0.0,enter-.02/std::sqrt(a)):1.0;
    }
    // The connector is traversed as a polyline, so its clearance must
    // cover the entire closed segment, not just its sampled endpoints.
    // Use squared distances in double precision; degenerate segments
    // reduce to a point. Tangency preserves the existing strict boundary.
    static bool segmentOverlapsCircle(double ax,double az,double bx,double bz,
                                      double cx,double cz,double radius){
        const double dx=bx-ax,dz=bz-az,lengthSquared=dx*dx+dz*dz;
        const double t=lengthSquared>0
            ?std::clamp(((cx-ax)*dx+(cz-az)*dz)/lengthSquared,0.0,1.0):0.0;
        const double ox=ax+dx*t-cx,oz=az+dz*t-cz;
        return ox*ox+oz*oz<radius*radius;
    }
    // A legacy same-lane overlap at the stop line can block every
    // connector even though one actor could safely move away. Only the
    // longitudinal leader may recover, from an exactly matching authored
    // connector start. Sweep all segments against the stationary follower;
    // never deepen the overlap or re-enter its footprint after separation.
    bool separatesFromStoppedFollower(const Car& leader,const Car& follower,
                                      const Curve& curve,double separation) const{
        if(follower.link>=0||follower.lane!=leader.lane||follower.s>leader.s||
           (follower.s==leader.s&&follower.id<leader.id))return false;
        const auto&lane=lanes[leader.lane];
        const double sx=lane.x+lane.dx*leader.s,sz=lane.z+lane.dz*leader.s;
        if(std::hypot(sx-curve.xs[0],sz-curve.zs[0])>1e-7)return false;
        const double fx=lane.x+lane.dx*follower.s,fz=lane.z+lane.dz*follower.s;
        if(std::hypot(sx-fx,sz-fz)>=separation)return false;
        for(size_t i=1;i<curve.xs.size();++i){
            if(circleFraction(curve.xs[i-1],curve.zs[i-1],curve.xs[i],curve.zs[i],
                              fx,fz,separation)<1)return false;
        }
        return std::hypot(curve.xs.back()-fx,curve.zs.back()-fz)>=separation;
    }
    // Clip a single tick's displacement against copied dynamic footprints.
    // An already-overlapping vehicle may escape outward, never move deeper.
    double clearFraction(double x,double z,double nx,double nz,double radius=2.2,bool includeCrossings=true) const {
        const double dx=nx-x,dz=nz-z,a=dx*dx+dz*dz;
        if(a<=1e-12)return 1;
        double fraction=1;
        for(uint32_t i=0;i<obstacleCount;++i){
            const auto&o=obstacles[i];
            fraction=std::min(fraction,circleFraction(x,z,nx,nz,o.x,o.z,o.radius+radius));
        }
        if(includeCrossings)for(size_t i=0;i<crossingCount;++i){
            auto box=crossings[i];const double extra=std::max(0.0,radius-2.2);
            box.minX-=extra;box.maxX+=extra;box.minZ-=extra;box.maxZ+=extra;
            const double enter=entry(box,x,z,nx,nz);
            if(enter<=1)fraction=std::min(fraction,std::max(0.0,enter-.02/std::sqrt(a)));
        }
        return fraction;
    }
    // Every moving connector uses the same 16-segment arc-length path
    // as pose(). A single start/end chord can miss an intervening bend.
    // The loop never traverses beyond the candidate distance or 16 segments.
    double curveClearDistance(const Curve& curve,double from,double requested,double radius) const{
        const double start=std::clamp(from,0.0,curve.length);
        const double end=std::min(curve.length,start+std::max(0.0,requested));
        if(end<=start)return 0;
        if(obstacleCount==0&&crossingCount==0)return end-start;
        double progress=start;
        for(size_t i=1;i<curve.distance.size()&&progress<end;++i){
            const double a=curve.distance[i-1],b=curve.distance[i];
            if(b<=progress||b<=a)continue; // degenerate sampling segment
            const double target=std::min(end,b);
            const double t0=std::clamp((progress-a)/(b-a),0.0,1.0);
            const double t1=std::clamp((target-a)/(b-a),0.0,1.0);
            const double dx=curve.xs[i]-curve.xs[i-1],dz=curve.zs[i]-curve.zs[i-1];
            const double x=curve.xs[i-1]+dx*t0,z=curve.zs[i-1]+dz*t0;
            const double nx=curve.xs[i-1]+dx*t1,nz=curve.zs[i-1]+dz*t1;
            const double fraction=clearFraction(x,z,nx,nz,radius);
            if(fraction<1)return progress-start+(target-progress)*fraction;
            progress=target;
        }
        return progress-start;
    }
    double connectorSpeed(uint32_t id) const{return kind(id)==3?2.5:4.0;}
    double braking(uint32_t id) const{return kind(id)==3?2.0:3.0;}
    // Synchronous movement retains the beginning-of-tick pose of any
    // connector leader. The path distance prevents tailgating; the exact
    // swept circle also protects tighter turns where arc length alone
    // overstates physical separation.
    double followingGap(const Car& car,const NYCLane& lane,double gap) const{
        const double remaining=std::max(0.0,double(lane.length)-car.s);
        const double x=lane.x+lane.dx*car.s,z=lane.z+lane.dz*car.s;
        for(const auto& lead:cars){
            if(!lead.used||lead.id==car.id||lead.lane!=car.lane)continue;
            if(lead.link<0){
                // Legacy saves can contain identical longitudinal positions.
                // Elect exactly one leading actor by stable ID, not slot order,
                // so the group separates using ordinary forward movement.
                const bool ahead=lead.s>car.s||(lead.s==car.s&&lead.id<car.id);
                if(ahead)gap=std::min(gap,std::max(0.0,lead.s-car.s-this->gap(car.id,lead.id)));
                if(gap<=0)return 0;
                continue;
            }
            const double separation=this->gap(car.id,lead.id);
            gap=std::min(gap,std::max(0.0,remaining+lead.progress-separation));
            if(gap<=0)return 0;
            const auto p=pose(lead);
            const double fraction=circleFraction(x,z,x+lane.dx*gap,z+lane.dz*gap,p.x,p.z,separation);
            gap*=fraction;
        }
        return gap;
    }
    bool vacant(double x,double z,double radius=2.2) const {
        for(uint32_t i=0;i<obstacleCount;++i)
            if(std::hypot(x-obstacles[i].x,z-obstacles[i].z)<obstacles[i].radius+radius)return false;
        for(size_t i=0;i<crossingCount;++i){
            auto box=crossings[i];const double extra=std::max(0.0,radius-2.2);
            box.minX-=extra;box.maxX+=extra;box.minZ-=extra;box.maxZ+=extra;
            if(contains(box,x,z))return false;
        }
        return true;
    }
    uint32_t signal(uint32_t lane) const {
        if(lane>=signals.size()||signals[lane]==0)return NYC_SIGNAL_UNCONTROLLED;
        // 48 s cycle at 10 Hz: 20 s green, 2 s amber, 2 s all-red per axis.
        const uint64_t phase=stats.tick%480;
        const uint64_t local=(phase+(signals[lane]==2?240:0))%480;
        return local<200?NYC_SIGNAL_GREEN:local<220?NYC_SIGNAL_AMBER:NYC_SIGNAL_RED;
    }
    uint32_t peakConcurrent=0;
    size_t junctionCursor=0;
    uint32_t nextID=1;
    size_t cursor=0;
    Key candidateCell{0,0};
    bool haveCandidateCell=false;
    std::vector<uint32_t> candidates;
    NYCTrafficPose pose(const Car&c) const {
        if(c.link>=0){
            const auto&v=curves[size_t(c.link)];
            int i=1;while(i<16&&v.distance[i]<c.progress)++i;
            double f=std::clamp((c.progress-v.distance[i-1])/std::max(1e-9,v.distance[i]-v.distance[i-1]),0.0,1.0);
            double dx=v.xs[i]-v.xs[i-1],dz=v.zs[i]-v.zs[i-1];
            return {float(v.xs[i-1]+dx*f),float(v.zs[i-1]+dz*f),float(std::atan2(dx,-dz)),float(c.v),c.id,c.lane};
        }
        const auto&l=lanes[c.lane];
        return {float(l.x+l.dx*c.s),float(l.z+l.dz*c.s),float(std::atan2(l.dx,-l.dz)),float(c.v),c.id,c.lane};
    }
    void tick(double x,double z) {
        ++stats.tick;stats.waiting=0;
        for(auto&c:cars)if(c.used){
            const auto p=pose(c);
            const auto distance=std::hypot(p.x-x,p.z-z);
            // Retire exhausted graph endpoints only away from the observer.
            if(c.link<0 && !curves.empty() && outgoing[c.lane].empty() &&
               lanes[c.lane].length-c.s<=radius(c.id)+.301 && c.v<.3) ++c.terminalTicks;
            else c.terminalTicks=0;
            if(c.id!=passenger.actor && (distance>keep||(distance>175&&c.terminalTicks>=80))){
                c.used=false;++stats.retired;
            }
        }
        // Synchronous following: compute all advances before mutating positions.
        std::array<double,cap> advances{},velocities{};
        for(size_t i=0;i<cars.size();++i){
            const auto&c=cars[i];if(!c.used||c.link>=0)continue;
            const auto&l=lanes[c.lane];
            auto&trip=tripFor(i);
            if(kind(c.id)==3&&trip.dwell>0){--trip.dwell;continue;}
            const auto light=signal(c.lane);
            const bool stop=outgoing[c.lane].empty()||light==NYC_SIGNAL_RED||light==NYC_SIGNAL_AMBER;
            double gap=std::max(0.0,double(l.length)-(stop?radius(c.id)+.3:0.0)-c.s);
            gap=followingGap(c,l,gap);
            if(kind(c.id)==3&&trip.stopLane!=c.lane){
                const double stopAt=busStop(c.lane);
                if(stopAt>=0){
                    if(c.s>stopAt+.02)trip.stopLane=c.lane;
                    else if(stopAt-c.s<=.02 && c.v<=.3){
                        trip.stopLane=c.lane;trip.dwell=80;continue;
                    }else gap=std::min(gap,std::max(0.0,stopAt-c.s));
                }
            }
            const double brake=braking(c.id);
            const auto p=pose(c);
            // Anticipate validated player/parked footprints and live crossing
            // corridors over the braking horizon, rather than waiting for the next
            // 100 ms displacement to intersect it. Preserve crossing lease
            // admission and the final swept collision guard independently.
            if((obstacleCount>0||crossingCount>0) && gap>0){
                const double referenceSpeed=std::max(c.v,limit(c.id));
                const double horizon=std::min(gap,referenceSpeed*referenceSpeed/(2.0*brake)+referenceSpeed*.1);
                const double fraction=clearFraction(p.x,p.z,p.x+l.dx*horizon,p.z+l.dz*horizon,radius(c.id));
                if(fraction<1.0)gap=std::min(gap,horizon*fraction);
            }
            const double desired=std::min(limit(c.id),std::sqrt(2.0*brake*gap));
            velocities[i]=std::clamp(desired,c.v-.45,c.v+accelerate(c.id));
            advances[i]=std::min(gap,std::max(0.0,velocities[i])*.1);
            advances[i]*=clearFraction(p.x,p.z,p.x+l.dx*advances[i],p.z+l.dz*advances[i],radius(c.id));
        }
        for(size_t i=0;i<cars.size();++i)if(cars[i].used&&cars[i].link<0){cars[i].s+=advances[i];cars[i].v=advances[i]*10;}
        // Each reserved connector owns its expanded control-point hull AABB.
        // Disjoint junctions can proceed concurrently. This remains conservative.
        for(auto&c:cars)if(c.used&&c.link>=0){
            const auto&curve=curves[size_t(c.link)];
            const double limit=connectorSpeed(c.id),brake=braking(c.id);
            const double remaining=std::max(0.0,curve.length-c.progress);
            double desired=limit;
            if((obstacleCount>0||crossingCount>0)&&remaining>0){
                const double reference=std::max(c.v,limit);
                const double horizon=std::min(remaining,reference*reference/(2.0*brake)+reference*.1);
                const double clear=curveClearDistance(curve,c.progress,horizon,radius(c.id));
                if(clear<horizon-1e-9)desired=std::min(limit,std::sqrt(2.0*brake*clear));
            }
            // Legacy checkpoints may hold 4 m/s on bus admission. Preserve
            // the original 2.5 m/s bus connector ceiling after restoration.
            const double previous=std::min(c.v,limit);
            const double speed=std::clamp(desired,std::max(0.0,previous-.45),std::min(limit,previous+accelerate(c.id)));
            const double requested=std::min(remaining,speed*.1);
            const double delta=curveClearDistance(curve,c.progress,requested,radius(c.id));
            c.progress+=delta;c.v=delta*10;
            if(c.progress>=curve.length-1e-6){
                c.lane=curve.link.to;c.s=0;c.link=-1;c.progress=0;++turns;
                auto&trip=tripFor(size_t(&c-cars.data()));trip.stopLane=UINT32_MAX;trip.dwell=0;
                if(trip.actor==c.id&&trip.cursor+1<trip.route.size()&&trip.route[trip.cursor+1]==c.lane)++trip.cursor;
                else {trip.route.clear();trip.cursor=0;}
            }
        }
        {
            const size_t start=junctionCursor;
            std::map<uint32_t,uint32_t> laneLoad;
            for(const auto&o:cars)if(o.used)++laneLoad[o.link>=0?curves[size_t(o.link)].link.to:o.lane];
            planOne(laneLoad);
            auto load=[&](uint32_t lane){auto it=laneLoad.find(lane);return it==laneLoad.end()?0u:it->second;};
            for(size_t j=0;j<cars.size();++j){
                size_t i=(start+j)%cars.size();auto&c=cars[i];
                if(!c.used||c.link>=0||outgoing[c.lane].empty()||trips[i].dwell>0)continue;
                const auto state=signal(c.lane);
                const double remaining=lanes[c.lane].length-c.s;
                if(state==NYC_SIGNAL_RED||state==NYC_SIGNAL_AMBER){
                    if(remaining<=radius(c.id)+.301){++stats.redWaitTicks;++stats.waiting;}
                    continue;
                }
                if(remaining>1e-4)continue;
                bool admitted=false;
                // Rank local continuations by downstream population, then a
                // stable per-vehicle rotation. Keep original reservation checks.
                const auto& options=outgoing[c.lane];
                std::vector<std::pair<uint32_t,uint32_t>> ranked;
                ranked.reserve(options.size());
                const size_t offset=(size_t(c.id)+size_t(c.lane))%options.size();
                for(size_t n=0;n<options.size();++n){
                    const uint32_t k=options[(offset+n)%options.size()];
                    const uint32_t to=curves[k].link.to;
                    // Bounded two-lane lookahead, not a global OD planner.
                    // Prefer available downstream continuations over dead ends.
                    uint32_t onward=cap+1;
                    const auto& after=outgoing[to];
                    for(size_t j=0;j<std::min(after.size(),size_t(16));++j){
                        const auto next=curves[after[j]].link.to;
                        if(next!=c.lane&&next!=to)onward=std::min(onward,load(next));
                    }
                    const auto&trip=trips[i];
                    const bool planned=trip.actor==c.id&&trip.cursor+1<trip.route.size()&&trip.route[trip.cursor]==c.lane;
                    // A valid OD path owns the next hop. If blocked, wait
                    // rather than silently abandon the destination.
                    if(planned&&to!=trip.route[trip.cursor+1])continue;
                    ranked.emplace_back(4*load(to)+onward,k);
                }
                std::stable_sort(ranked.begin(),ranked.end(),[](const auto&a,const auto&b){return a.first<b.first;});
                for(const auto& choice:ranked){
                    const uint32_t k=choice.second;
                    const auto&curve=curves[k];bool clear=true;
                    for(size_t lease=0;lease<crossingCount;++lease){
                        if(crossingConflicts(crossings[lease],curve,radius(c.id))){clear=false;break;}
                    }
                    if(!clear)continue;
                    // Check each sampled swept segment against player/parked
                    // footprints before acquiring the existing junction reservation.
                    for(int a=1;a<=16;++a){
                        if(!vacant(curve.xs[a-1],curve.zs[a-1],radius(c.id))||
                           clearFraction(curve.xs[a-1],curve.zs[a-1],curve.xs[a],curve.zs[a],radius(c.id))<1||
                           !vacant(curve.xs[a],curve.zs[a],radius(c.id))){clear=false;break;}
                    }
                    if(!clear)continue;
                    for(const auto&o:cars)if(o.used&&o.id!=c.id){
                        if(o.link>=0){
                            const auto&other=curves[size_t(o.link)];
                            if(other.link.to==curve.link.to||overlaps(other,curve)||((kind(c.id)==3||kind(o.id)==3)&&curve.minX<=other.maxX+5&&curve.maxX>=other.minX-5&&curve.minZ<=other.maxZ+5&&curve.maxZ>=other.minZ-5)){clear=false;break;}
                        }
                        if(o.lane==curve.link.to&&o.s<gap(c.id,o.id)){clear=false;break;}
                        const double separation=std::max(4.0,radius(c.id)+radius(o.id));
                        // The same stable ordering used in followingGap must
                        // also govern coincident stop-line contenders.
                        if(o.link<0&&o.lane==c.lane&&o.s==c.s&&o.id<c.id){clear=false;break;}
                        if(separatesFromStoppedFollower(c,o,curve,separation))continue;
                        auto p=pose(o);
                        for(int a=1;a<=16;++a){
                            if(segmentOverlapsCircle(curve.xs[a-1],curve.zs[a-1],
                                                     curve.xs[a],curve.zs[a],
                                                     p.x,p.z,separation)){clear=false;break;}
                        }
                        if(!clear)break;
                    }
                    if(clear){
                        --laneLoad[c.lane];++laneLoad[curve.link.to];
                        c.link=int(k);c.progress=0;c.v=std::min(c.v,connectorSpeed(c.id));admitted=true;
                        if(k!=options[offset])++stats.congestionChoices;
                        break;
                    }
                }
                if(admitted)junctionCursor=(i+1)%cars.size();else ++stats.waiting;
            }
        }

        uint32_t concurrent=0;stats.active=0;for(const auto&c:cars)if(c.used){++stats.active;if(c.link>=0)++concurrent;}
        peakConcurrent=std::max(peakConcurrent,concurrent);
        if(stats.active>=stats.target)return;
        const auto [cx,cz]=key(x,z);
        if(!haveCandidateCell||candidateCell!=Key{cx,cz}){
            candidates.clear();
            for(int dx=-3;dx<=3;++dx)for(int dz=-3;dz<=3;++dz){
                const auto it=index.find({cx+dx,cz+dz});
                if(it!=index.end())candidates.insert(candidates.end(),it->second.begin(),it->second.end());
            }
            std::sort(candidates.begin(),candidates.end());candidates.erase(std::unique(candidates.begin(),candidates.end()),candidates.end());
            candidateCell={cx,cz};haveCandidateCell=true;
            if(!candidates.empty())cursor%=candidates.size();
        }
        if(candidates.empty())return;
        // At most two admissions per tick; no near-player respawn.
        unsigned added=0;
        size_t scanned=0;
        for(size_t j=0;j<std::min(candidates.size(),size_t(256))&&added<2&&stats.active<stats.target;++j){
            ++scanned;
            auto free=std::find_if(cars.begin(),cars.end(),[](const Car&c){return !c.used;});
            if(free==cars.end())break;
            uint32_t id=candidates[(cursor+j)%candidates.size()];
            const auto&l=lanes[id];const double margin=std::max(5.0,radius(nextID)+.5);
            if(l.length<2*margin+2)continue;
            double s=std::clamp((x-l.x)*l.dx+(z-l.z)*l.dz+55.0,margin,double(l.length)-margin);
            const double px=l.x+l.dx*s,pz=l.z+l.dz*s,dist=std::hypot(px-x,pz-z);
            if(dist<spawnNear||dist>spawnFar||!vacant(px,pz,radius(nextID)))continue;
            bool clear=true;
            for(const auto&o:cars)if(o.used){
                auto p=pose(o);if(std::hypot(p.x-px,p.z-pz)<gap(nextID,o.id)){clear=false;break;}
                if(o.link>=0){const auto&reserved=curves[size_t(o.link)];
                    if((reserved.link.to==id&&s<gap(nextID,o.id))||(px>=reserved.minX&&px<=reserved.maxX&&pz>=reserved.minZ&&pz<=reserved.maxZ)){clear=false;break;}
                }
            }
            if(!clear)continue;
            *free={true,id,nextID++,s,0};
            trips[size_t(free-cars.begin())]=Trip{};
            ++added;++stats.active;++stats.spawned;
        }
        cursor=(cursor+(candidates.size()<=256?17:std::max(size_t(1),scanned)))%candidates.size();
    }
};
extern "C" NYCTraffic *nyc_traffic_create(const NYCLane *lanes,uint32_t count){
    if(!lanes||!count||count>100000)return nullptr;
    try{
        auto t=std::make_unique<NYCTraffic>();
        t->lanes.assign(lanes,lanes+count);
        t->outgoing.resize(count);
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
extern "C" int nyc_traffic_set_transit_stops(NYCTraffic*t,const NYCTransitStop*stops,uint32_t count){
    if(!t||(!stops&&count)||count>t->lanes.size()||
        std::any_of(t->cars.begin(),t->cars.end(),[](const Car&c){return c.used;}))return 0;
    try{
        std::map<uint32_t,double> next;
        for(uint32_t i=0;i<count;++i){
            const auto&v=stops[i];
            if(v.lane>=t->lanes.size()||!std::isfinite(v.s)||v.s<12||
               v.s>t->lanes[v.lane].length-12||!next.emplace(v.lane,v.s).second)return 0;
        }
        t->transitStops=std::move(next);t->transitLegs.clear();t->explicitStops=true;return 1;
    }catch(...){return 0;}
}
extern "C" int nyc_traffic_set_transit_lines(NYCTraffic*t,const uint32_t*w,uint32_t count){
    if(!t||!w||count<2||count>32834||w[0]!=1||w[1]==0||w[1]>64||
       std::any_of(t->cars.begin(),t->cars.end(),[](const Car&c){return c.used;}))return 0;
    try{
        std::map<uint32_t,std::vector<uint32_t>> next;
        uint32_t pos=2;
        for(uint32_t i=0;i<w[1];++i){
            if(pos>=count)return 0;
            const uint32_t len=w[pos++];
            if(len<2||len>512||len>count-pos)return 0;
            std::vector<uint32_t> leg(w+pos,w+pos+len);pos+=len;
            if(leg.front()==leg.back()||!t->transitStops.count(leg.front())||!t->transitStops.count(leg.back()))return 0;
            for(size_t j=0;j<leg.size();++j){
                if(leg[j]>=t->lanes.size())return 0;
                if(j){
                    const auto&out=t->outgoing[leg[j-1]];
                    if(std::none_of(out.begin(),out.end(),[&](uint32_t k){return t->curves[k].link.to==leg[j];}))return 0;
                }
            }
            if(!next.emplace(leg.front(),std::move(leg)).second)return 0;
        }
        if(pos!=count)return 0;
        for(const auto&entry:next){
            const auto rev=next.find(entry.second.back());
            if(rev==next.end()||rev->second.back()!=entry.first)return 0;
            for(size_t j=1;j+1<entry.second.size();++j)if(next.count(entry.second[j]))return 0;
        }
        t->transitLegs=std::move(next);return 1;
    }catch(...){return 0;}
}
extern "C" int nyc_traffic_bus_service(const NYCTraffic*t,uint32_t actor,NYCTransitServicePose*out){
    if(!t||!out||t->kind(actor)!=3||t->transitLegs.empty())return 0;
    for(size_t i=0;i<t->cars.size();++i){
        const auto&c=t->cars[i];
        const auto&v=t->trips[i];
        if(!c.used||c.id!=actor)continue;
        if(v.actor!=actor||v.route.size()<2||v.cursor>=v.route.size()||
           v.route[v.cursor]!=c.lane)return 0;
        const auto found=t->transitLegs.find(v.route.front());
        if(found==t->transitLegs.end()||found->second!=v.route)return 0;
        *out={v.route.front(),v.route.back(),c.lane,uint32_t(v.cursor),
              uint32_t(v.route.size()),nyc_traffic_bus_dwell(t,actor)};
        return 1;
    }
    return 0;
}
namespace {
constexpr double passengerDoorX=-1.45,passengerDoorZ=4.86;
constexpr double passengerBoardDistance=2.0;
bool fullyOpen(uint32_t dwell){return dwell>=10&&dwell<=70;}
const Car* passengerCar(const NYCTraffic*t,uint32_t id){
    if(!t||id==0||t->kind(id)!=3)return nullptr;
    for(const auto&c:t->cars)if(c.used&&c.id==id)return &c;
    return nullptr;
}
void passengerAnchor(double x,double z,double heading,double localX,double localZ,double&outX,double&outZ){
    const double angle=3.14159265358979323846-heading;
    outX=x+localX*std::cos(angle)+localZ*std::sin(angle);
    outZ=z-localX*std::sin(angle)+localZ*std::cos(angle);
}
NYCTransitPassengerPose passengerSnapshot(const NYCTraffic*t,const Car&c,const NYCTraffic::PassengerLease&lease){
    const auto p=t->pose(c);
    NYCTransitPassengerPose result{};
    result.actor=lease.actor;
    result.seat=lease.seat;
    result.originLane=lease.origin;
    result.destinationLane=lease.destination;
    result.currentLane=c.lane;
    result.dwell=nyc_traffic_bus_dwell(t,c.id);
    result.atDestination=c.lane==lease.destination&&fullyOpen(result.dwell)?1u:0u;
    result.token=lease.token;
    result.tick=t->stats.tick;
    result.x=p.x;
    result.z=p.z;
    result.heading=p.heading;
    result.speed=p.speed;
    const double seatX=lease.seat%2==0?-.10:.10;
    const double seatZ=-4.55+double(lease.seat)*.70;
    passengerAnchor(result.x,result.z,result.heading,seatX,seatZ,result.seatX,result.seatZ);
    passengerAnchor(result.x,result.z,result.heading,passengerDoorX,passengerDoorZ,result.doorX,result.doorZ);
    return result;
}
}
extern "C" uint32_t nyc_traffic_passenger_board(NYCTraffic*t,uint32_t actor,
    uint32_t origin,uint32_t destination,uint32_t seat,double x,double z,NYCTransitPassengerPose*out){
    if(!t||!out||actor==0||seat>=12||origin==destination||
       origin>=t->lanes.size()||destination>=t->lanes.size()||
       !std::isfinite(x)||!std::isfinite(z)||std::abs(x)>1e6||std::abs(z)>1e6)
        return NYC_PASSENGER_INVALID;
    if(t->passenger.actor)return NYC_PASSENGER_BUSY;
    const auto*c=passengerCar(t,actor);
    if(!c)return NYC_PASSENGER_NOT_FOUND;
    NYCTransitServicePose service{};
    if(!nyc_traffic_bus_service(t,actor,&service)||
       service.originLane!=origin||service.destinationLane!=destination||
       service.currentLane!=origin||service.cursor!=0)
        return NYC_PASSENGER_WRONG_SERVICE;
    if(!fullyOpen(service.dwell))return NYC_PASSENGER_DOORS_CLOSED;
    NYCTraffic::PassengerLease lease{actor,seat,origin,destination,0};
    const auto pose=passengerSnapshot(t,*c,lease);
    if(std::hypot(x-pose.doorX,z-pose.doorZ)>passengerBoardDistance)
        return NYC_PASSENGER_TOO_FAR;
    if(t->passengerSerial==UINT64_MAX)return NYC_PASSENGER_INVALID;
    lease.token=++t->passengerSerial;
    t->passenger=lease;
    *out=passengerSnapshot(t,*c,lease);
    return NYC_PASSENGER_OK;
}
extern "C" uint32_t nyc_traffic_passenger_pose(const NYCTraffic*t,uint64_t token,NYCTransitPassengerPose*out){
    if(!t||!out||token==0)return NYC_PASSENGER_INVALID;
    if(t->passenger.token!=token||t->passenger.actor==0)return NYC_PASSENGER_STALE;
    const auto*c=passengerCar(t,t->passenger.actor);
    if(!c)return NYC_PASSENGER_NOT_FOUND;
    *out=passengerSnapshot(t,*c,t->passenger);
    return NYC_PASSENGER_OK;
}
extern "C" uint32_t nyc_traffic_passenger_exit(NYCTraffic*t,uint64_t token,uint32_t apply,NYCTransitPassengerPose*out){
    if(!t||!out||apply>1)return NYC_PASSENGER_INVALID;
    NYCTransitPassengerPose pose{};
    const auto status=nyc_traffic_passenger_pose(t,token,&pose);
    if(status!=NYC_PASSENGER_OK)return status;
    if(!fullyOpen(pose.dwell)||t->busStop(pose.currentLane)<0)
        return NYC_PASSENGER_DOORS_CLOSED;
    if(apply)t->passenger={};
    *out=pose;
    return NYC_PASSENGER_OK;
}
extern "C" int nyc_traffic_passenger_abort(NYCTraffic*t,uint64_t token){
    if(!t||!token||t->passenger.token!=token||!t->passenger.actor)return 0;
    t->passenger={};
    return 1;
}
extern "C" uint32_t nyc_traffic_bus_dwell(const NYCTraffic*t,uint32_t actor){
    if(!t||t->kind(actor)!=3)return 0;
    for(size_t i=0;i<t->cars.size();++i){
        const auto&c=t->cars[i];const auto&v=t->trips[i];
        if(c.used&&c.id==actor&&v.actor==actor&&c.link<0&&c.v<=.01)return v.dwell;
    }
    return 0;
}
extern "C" uint32_t nyc_traffic_indicator(const NYCTraffic*t,uint32_t actor){
    if(!t||(t->stats.tick%10)>=5)return 0;
    for(size_t i=0;i<t->cars.size();++i){
        const auto&c=t->cars[i];
        if(!c.used||c.id!=actor)continue;
        const auto&l=t->lanes[c.lane];
        const auto&trip=t->trips[i];
        int link=c.link;
        if(link<0){
            if(l.length-c.s>18||trip.dwell)return 0;
            const auto&out=t->outgoing[c.lane];
            if(trip.actor==actor&&trip.cursor+1<trip.route.size()&&trip.route[trip.cursor]==c.lane){
                const uint32_t next=trip.route[trip.cursor+1];
                for(auto k:out)if(t->curves[k].link.to==next){link=int(k);break;}
            }else if(out.size()==1)link=int(out.front());
        }
        if(link<0)return 0;
        const auto&curve=t->curves[size_t(link)];
        const auto&to=t->lanes[curve.link.to];
        double cross=l.dx*to.dz-l.dz*to.dx;
        const double dot=l.dx*to.dx+l.dz*to.dz;
        if(std::abs(cross)<.25){
            if(dot>0)return 0;
            // U-turn: use connector's actual lateral departure.
            cross=l.dx*(curve.zs[8]-curve.zs[0])-l.dz*(curve.xs[8]-curve.xs[0]);
            if(std::abs(cross)<.05)return 0;
        }
        // Actor model +X maps to (dz,-dx) in world coordinates.
        return cross<0?1:2;
    }
    return 0;
}
extern "C" float nyc_traffic_bus_door(const NYCTraffic*t,uint32_t actor){
    if(!t||t->kind(actor)!=3)return 0;
    for(size_t i=0;i<t->cars.size();++i){
        const auto&c=t->cars[i];const auto&v=t->trips[i];
        if(!c.used||c.id!=actor)continue;
        if(v.actor!=actor||c.link>=0||c.v>.01||!v.dwell)return 0;
        return float(std::min({1.0,double(80-v.dwell)/10.0,double(v.dwell)/10.0}));
    }
    return 0;
}
extern "C" uint32_t nyc_traffic_copy(const NYCTraffic*t,NYCTrafficPose*out,uint32_t capacity){
    if(!t||!out)return 0;
    uint32_t n=0;for(const auto&c:t->cars)if(c.used&&n<capacity)out[n++]=t->pose(c);return n;
}

extern "C" int nyc_traffic_set_links(NYCTraffic*t,const NYCLaneLink*links,uint32_t count){
    if(!t||(!links&&count)||count>200000||std::any_of(t->cars.begin(),t->cars.end(),[](const Car&c){return c.used;}))return 0;
    try{
        std::vector<Curve> curves;std::vector<std::vector<uint32_t>> outgoing(t->lanes.size());
        curves.reserve(count);
        for(uint32_t i=0;i<count;++i){
            auto l=links[i];
            if(l.from>=t->lanes.size()||l.to>=t->lanes.size()||l.from==l.to)return 0;
            for(float v:{l.x0,l.z0,l.x1,l.z1,l.x2,l.z2,l.x3,l.z3})if(!std::isfinite(v)||std::abs(v)>1e6)return 0;
            auto a=t->lanes[l.from],b=t->lanes[l.to];
            if(std::hypot(l.x0-a.x-a.dx*a.length,l.z0-a.z-a.dz*a.length)>.15||
               std::hypot(l.x3-b.x,l.z3-b.z)>.15)return 0;
            auto curve=makeCurve(l);
            if(curve.length<.01||curve.length>250)return 0;
            outgoing[l.from].push_back(i);curves.push_back(curve);
        }
        // Infer crossing approaches from endpoint proximity in 32 m bins.
        // This is a synthetic control layer; no claim of NYC DOT signal locations.
        // A shared phase prevents opposing axis permissions from overlapping.
        constexpr double signalCell=32;
        using Endpoint=std::pair<double,double>;
        std::map<Key,std::array<std::vector<Endpoint>,2>> endpoints;
        std::vector<uint8_t> signals(t->lanes.size(),0);
        auto endpointKey=[](double x,double z){return Key{int(std::floor(x/32)),int(std::floor(z/32))};};
        auto axis=[](const NYCLane& l){return std::abs(l.dx)>=std::abs(l.dz)?0:1;};
        for(size_t i=0;i<t->lanes.size();++i)if(!outgoing[i].empty()){
            const auto& l=t->lanes[i];const double x=l.x+double(l.dx)*l.length,z=l.z+double(l.dz)*l.length;
            endpoints[endpointKey(x,z)][size_t(axis(l))].emplace_back(x,z);
        }
        uint32_t signalCount=0;
        for(size_t i=0;i<t->lanes.size();++i)if(!outgoing[i].empty()){
            const auto& l=t->lanes[i];const double x=l.x+double(l.dx)*l.length,z=l.z+double(l.dz)*l.length;
            const auto [cx,cz]=endpointKey(x,z);bool crossing=false;
            for(int dx=-1;dx<=1&&!crossing;++dx)for(int dz=-1;dz<=1&&!crossing;++dz){
                auto it=endpoints.find({cx+dx,cz+dz});if(it==endpoints.end())continue;
                const auto& others=it->second[size_t(1-axis(l))];
                // Dense malformed metadata cannot make setup unbounded per lane.
                if(others.size()>256){crossing=true;continue;}
                for(const auto& p:others)if(std::hypot(x-p.first,z-p.second)<=signalCell){crossing=true;break;}
            }
            if(crossing){signals[i]=uint8_t(axis(l)+1);++signalCount;}
        }
        std::map<Key,std::vector<uint32_t>> signalIndex;
        for(uint32_t i=0;i<signals.size();++i)if(signals[i]){
            const auto&l=t->lanes[i];
            signalIndex[key(l.x+double(l.dx)*l.length,l.z+double(l.dz)*l.length)].push_back(i);
        }
        t->curves=std::move(curves);t->outgoing=std::move(outgoing);
        t->signalIndex=std::move(signalIndex);
        t->signals=std::move(signals);t->stats.signalizedLanes=signalCount;return 1;
    }catch(...){return 0;}
}
extern "C" uint64_t nyc_traffic_completed_turns(const NYCTraffic*t){return t?t->turns:0;}

extern "C" uint32_t nyc_traffic_peak_concurrent_turns(const NYCTraffic*t){return t?t->peakConcurrent:0;}

extern "C" uint32_t nyc_traffic_vehicle_kind(uint32_t id,uint32_t enabled){
    if(enabled&&id%12==0)return 3;
    if(id%5==0)return 1;
    if(enabled&&id%7==0)return 2;
    return 0;
}
extern "C" void nyc_traffic_enable_fleet(NYCTraffic*t,uint32_t enabled){
    if(t&&t->roadFamilyMask==0&&std::none_of(t->cars.begin(),t->cars.end(),[](const Car&c){return c.used;}))t->fleet=enabled!=0;
}
namespace {
constexpr uint32_t roadMask=(1u<<NYC_FLEET_GT)|(1u<<NYC_FLEET_MUSCLE)|
    (1u<<NYC_FLEET_SUPERCAR)|(1u<<NYC_FLEET_FORMULA)|(1u<<NYC_FLEET_PICKUP);
uint32_t stableMix(uint32_t value){
    value ^= value>>16;value*=0x7feb352du;value^=value>>15;
    value*=0x846ca68bu;return value^(value>>16);
}
}
extern "C" uint32_t nyc_traffic_road_family_for_id(uint32_t id,uint32_t fleetEnabled,uint32_t admittedMask){
    if(id==0||nyc_traffic_vehicle_kind(id,fleetEnabled)!=0)return UINT32_MAX;
    // Model diversity substitutes a subset of the existing sedan pool.
    // No increase in traffic density; taxis, SUVs and bus IDs are unchanged.
    const uint32_t hash=stableMix(id);
    if(hash%4!=0)return NYC_FLEET_SEDAN;
    const uint32_t preferred=NYC_FLEET_GT+(hash/4)%5;
    return (admittedMask&roadMask&(1u<<preferred))?preferred:uint32_t(NYC_FLEET_SEDAN);
}
extern "C" uint32_t nyc_traffic_configure_road_families(NYCTraffic*t,uint32_t admittedMask){
    if(!t||(admittedMask&~roadMask)||t->stats.tick!=0||t->nextID!=1||
       std::any_of(t->cars.begin(),t->cars.end(),[](const Car&c){return c.used;}))return 0;
    t->roadFamilyMask=admittedMask;return 1;
}
extern "C" uint32_t nyc_traffic_road_family_mask(const NYCTraffic*t){return t?t->roadFamilyMask:0;}
extern "C" uint32_t nyc_traffic_vehicle_spec(const NYCTraffic*t,uint32_t id,NYCTrafficVehicleSpec*out){
    if(!t||!out||id==0)return 0;
    *out=t->spec(id);return 1;
}
extern "C" float nyc_traffic_vehicle_radius(const NYCTraffic*t,uint32_t id){return t?float(t->radius(id)):2.2f;}
extern "C" uint32_t nyc_traffic_route(const NYCTraffic*t,uint32_t from,uint32_t to,uint32_t*out,uint32_t capacity){
    if(!t||!out||!capacity)return 0;
    try{
        std::map<uint32_t,uint32_t> load;
        for(const auto&c:t->cars)if(c.used)++load[c.link>=0?t->curves[size_t(c.link)].link.to:c.lane];
        auto result=t->route(from,to,load);
        if(result.empty()||result.size()>capacity)return 0;
        std::copy(result.begin(),result.end(),out);return uint32_t(result.size());
    }catch(...){return 0;}
}
extern "C" void nyc_traffic_set_target(NYCTraffic*t,uint32_t target){if(t)t->stats.target=std::min(target,uint32_t(cap));}
extern "C" uint32_t nyc_traffic_signal(const NYCTraffic*t,uint32_t lane){return t?t->signal(lane):uint32_t(NYC_SIGNAL_UNCONTROLLED);}
extern "C" int nyc_traffic_set_obstacles(NYCTraffic*t,const NYCDynamicCircle*circles,uint32_t count){
    if(!t||(!circles&&count)||count>NYC_TRAFFIC_OBSTACLE_CAPACITY)return 0;
    for(uint32_t i=0;i<count;++i){
        const auto&o=circles[i];
        if(!std::isfinite(o.x)||!std::isfinite(o.z)||!std::isfinite(o.radius)||
           std::abs(o.x)>1e6||std::abs(o.z)>1e6||o.radius<=0||o.radius>8)return 0;
    }
    for(uint32_t i=0;i<count;++i)t->obstacles[i]=circles[i];
    t->obstacleCount=count;return 1;
}
extern "C" void nyc_traffic_clear_crossings(NYCTraffic*t){if(t)t->crossingCount=0;}
static bool crossingBox(double ax,double az,double bx,double bz,NYCTraffic::Crossing&out){
    for(double v:{ax,az,bx,bz})if(!std::isfinite(v)||std::abs(v)>1e6)return false;
    const double length=std::hypot(bx-ax,bz-az);
    if(length<.009||length>64)return false;
    out={std::min(ax,bx)-2.8,std::max(ax,bx)+2.8,std::min(az,bz)-2.8,std::max(az,bz)+2.8};
    return true;
}
static bool crossingClear(const NYCTraffic*t,const NYCTraffic::Crossing&r){
    for(const auto&c:t->cars)if(c.used){
        const auto p=t->pose(c);
        auto expanded=r;const double extra=std::max(0.0,t->radius(c.id)-2.2);
        expanded.minX-=extra;expanded.maxX+=extra;expanded.minZ-=extra;expanded.maxZ+=extra;
        if(NYCTraffic::contains(expanded,p.x,p.z))return 0;
        if(c.link>=0){
            const auto&v=t->curves[size_t(c.link)];
            if(NYCTraffic::crossingConflicts(r,v,t->radius(c.id)))return 0;
        }
    }
    return true;
}
extern "C" int nyc_traffic_crossing_available(const NYCTraffic*t,double ax,double az,double bx,double bz){
    NYCTraffic::Crossing r{};
    return t&&crossingBox(ax,az,bx,bz,r)&&crossingClear(t,r);
}
extern "C" int nyc_traffic_curb_clear(const NYCTraffic*t,double x,double z){
    if(!t||!std::isfinite(x)||!std::isfinite(z)||std::abs(x)>1e6||std::abs(z)>1e6)return 0;
    for(const auto&c:t->cars)if(c.used){
        const auto p=t->pose(c);
        if(std::hypot(x-p.x,z-p.z)<=t->radius(c.id)+.65)return 0;
        // A connector already owned by a car is a future swept reservation.
        // A curb point inside that expanded hull cannot be released early.
        if(c.link>=0){
            const auto&v=t->curves[size_t(c.link)];
            const double margin=t->radius(c.id)+.65;
            if(x>=v.minX-margin&&x<=v.maxX+margin&&z>=v.minZ-margin&&z<=v.maxZ+margin)return 0;
        }
    }
    for(uint32_t i=0;i<t->obstacleCount;++i){
        const auto&o=t->obstacles[i];
        if(std::hypot(x-o.x,z-o.z)<=o.radius+.65)return 0;
    }
    return 1;
}
extern "C" int nyc_traffic_try_crossing(NYCTraffic*t,double ax,double az,double bx,double bz){
    NYCTraffic::Crossing r{};
    if(!t||!crossingBox(ax,az,bx,bz,r))return 0;
    for(size_t i=0;i<t->crossingCount;++i){
        const auto&o=t->crossings[i];
        if(r.minX==o.minX&&r.maxX==o.maxX&&r.minZ==o.minZ&&r.maxZ==o.maxZ)return 1;
    }
    if(t->crossingCount>=t->crossings.size()||!crossingClear(t,r))return 0;
    t->crossings[t->crossingCount++]=r;return 1;
}
extern "C" int nyc_traffic_replace_crossings(NYCTraffic*t,const NYCTrafficCrossingSegment*segments,uint32_t count){
    if(!t||(!segments&&count)||count>NYC_TRAFFIC_CROSSING_CAPACITY)return 0;
    // Bounded stack copy; no allocation, no intermediate publication or
    // traffic step. Duplicate/reversed corridors retain the existing
    // geometric deduplication and each new corridor uses the same validator.
    const auto previous=t->crossings;
    const auto previousCount=t->crossingCount;
    t->crossingCount=0;
    for(uint32_t i=0;i<count;++i){
        const auto& s=segments[i];
        if(!nyc_traffic_try_crossing(t,s.ax,s.az,s.bx,s.bz)){
            t->crossings=previous;
            t->crossingCount=previousCount;
            return 0;
        }
    }
    return 1;
}
extern "C" uint32_t nyc_traffic_crossing_count(const NYCTraffic*t){
    return t?uint32_t(t->crossingCount):0;
}
extern "C" int nyc_traffic_try_crossing_entry(NYCTraffic*t,double ax,double az,double bx,double bz){
    if(!t)return 0;
    for(double v:{ax,az,bx,bz})if(!std::isfinite(v)||std::abs(v)>1e6)return 0;
    const double length=std::hypot(bx-ax,bz-az);
    if(length<.009||length>64)return 0;
    const double ux=(bx-ax)/length,uz=(bz-az)/length;
    // Nearby inferred traffic approaches which cross the walking direction.
    // Endpoint distance allows for the original graph's setback at junctions.
    const auto[cx,cz]=key((ax+bx)*.5,(az+bz)*.5);
    for(int dx=-1;dx<=1;++dx)for(int dz=-1;dz<=1;++dz){
        auto found=t->signalIndex.find({cx+dx,cz+dz});
        if(found==t->signalIndex.end())continue;
        for(uint32_t i:found->second){
            const auto&l=t->lanes[i];
            if(std::abs(l.dx*ux+l.dz*uz)>.55)continue;
            const double px=l.x+l.dx*l.length,pz=l.z+l.dz*l.length;
            const double s=std::clamp((px-ax)*ux+(pz-az)*uz,0.0,length);
            if(std::hypot(px-ax-ux*s,pz-az-uz*s)>12)continue;
            const uint64_t local=(t->stats.tick+(t->signals[i]==2?240:0))%480;
            // No new admission in the last 5 s of a conflicting red.
            // A long crossing can outlast red; existing leases still hold.
            if(t->signal(i)!=NYC_SIGNAL_RED||local>=430)return 0;
        }
    }
    return nyc_traffic_try_crossing(t,ax,az,bx,bz);
}
extern "C" uint32_t nyc_traffic_copy_signals(const NYCTraffic*t,double x,double z,NYCTrafficSignalPose*out,uint32_t capacity){
    if(!t||!out||!capacity||!std::isfinite(x)||!std::isfinite(z)||std::abs(x)>1e6||std::abs(z)>1e6)return 0;
    capacity=std::min(capacity,uint32_t(NYC_TRAFFIC_SIGNAL_CAPACITY));
    std::array<std::pair<double,uint32_t>,NYC_TRAFFIC_SIGNAL_CAPACITY> nearest{};
    uint32_t n=0;
    const auto[cx,cz]=key(x,z);
    for(int dx=-5;dx<=5;++dx)for(int dz=-5;dz<=5;++dz){
        auto it=t->signalIndex.find({cx+dx,cz+dz});if(it==t->signalIndex.end())continue;
        for(uint32_t lane:it->second){
            const auto&l=t->lanes[lane];
            const double px=l.x+double(l.dx)*l.length,pz=l.z+double(l.dz)*l.length;
            const double distance=std::hypot(px-x,pz-z);
            if(distance>250)continue;
            const auto value=std::make_pair(distance,lane);
            uint32_t i=n;
            if(n==capacity){if(!(value<nearest[n-1]))continue;i=n-1;}
            else ++n;
            while(i>0&&value<nearest[i-1]){nearest[i]=nearest[i-1];--i;}
            nearest[i]=value;
        }
    }
    for(uint32_t i=0;i<n;++i){
        const auto lane=nearest[i].second;const auto&l=t->lanes[lane];
        // Export the actual controlled approach endpoint; placement is owned by curb-validated furniture.
        out[i]={float(l.x+double(l.dx)*l.length),float(l.z+double(l.dz)*l.length),l.dx,l.dz,lane,t->signal(lane)};
    }
    return n;
}
extern "C" NYCTrafficStats nyc_traffic_stats(const NYCTraffic*t){return t?t->stats:NYCTrafficStats{};}

extern "C" uint32_t nyc_traffic_capture_trips(const NYCTraffic*t,uint32_t*out,uint32_t capacity){
    if(!t||!out||capacity<3)return 0;
    uint32_t n=3,count=0;
    for(uint32_t i=0;i<t->cars.size();++i){
        const auto&c=t->cars[i];const auto&v=t->trips[i];
        if(!c.used||v.actor!=c.id)continue;
        if(v.route.size()>512||n+9+v.route.size()>capacity)return 0;
        out[n++]=i;out[n++]=v.actor;out[n++]=v.goal;
        out[n++]=uint32_t(v.retry);out[n++]=uint32_t(v.retry>>32);
        out[n++]=uint32_t(v.cursor);out[n++]=v.stopLane;out[n++]=v.dwell;
        out[n++]=uint32_t(v.route.size());
        for(auto lane:v.route)out[n++]=lane;
        ++count;
    }
    out[0]=1;out[1]=uint32_t(t->routeOwner);out[2]=count;return n;
}
extern "C" int nyc_traffic_restore_trips(NYCTraffic*t,const uint32_t*w,uint32_t count){
    if(!t||!w||count<3||count>NYC_TRAFFIC_TRIP_WORD_CAPACITY||w[0]!=1||w[1]>=cap||w[2]>cap)return 0;
    try{
        std::array<NYCTraffic::Trip,cap> next{};
        uint32_t pos=3;
        for(uint32_t j=0;j<w[2];++j){
            if(count-pos<9)return 0;
            uint32_t slot=w[pos++],actor=w[pos++],goal=w[pos++];
            uint64_t retry=w[pos++];retry|=uint64_t(w[pos++])<<32;
            uint32_t cursor=w[pos++],stop=w[pos++],dwell=w[pos++],len=w[pos++];
            if(slot>=cap||!t->cars[slot].used||t->cars[slot].id!=actor||next[slot].actor||
               goal>=t->lanes.size()||retry>316224100||dwell>80||len>512||len>count-pos||
               (len?cursor>=len:cursor!=0)||(stop!=UINT32_MAX&&stop!=t->cars[slot].lane)||
               (dwell&&(t->kind(actor)!=3||stop==UINT32_MAX||t->cars[slot].link>=0)))return 0;
            auto&v=next[slot];v.actor=actor;v.goal=goal;v.retry=retry;v.cursor=cursor;v.stopLane=stop;v.dwell=dwell;
            for(uint32_t k=0;k<len;++k){
                uint32_t lane=w[pos++];
                if(lane>=t->lanes.size())return 0;
                if(k){
                    const auto&out=t->outgoing[v.route.back()];
                    if(std::none_of(out.begin(),out.end(),[&](uint32_t i){return t->curves[i].link.to==lane;}))return 0;
                }
                v.route.push_back(lane);
            }
            if(len&&(v.route[cursor]!=t->cars[slot].lane||v.route.back()!=goal))return 0;
        }
        if(pos!=count)return 0;
        t->trips=std::move(next);t->routeOwner=w[1];return 1;
    }catch(...){return 0;}
}
static uint32_t captureTraffic(const NYCTraffic*t,NYCTrafficCheckpointMeta*m,NYCTrafficCheckpointCar*out,uint32_t capacity){
    if(!t||!m||!out||capacity<cap)return 0;
    *m={t->stats.tick,t->turns,uint64_t(t->cursor),t->nextID,uint32_t(t->junctionCursor),t->stats.target};
    uint32_t n=0;
    for(uint32_t i=0;i<t->cars.size();++i){
        const auto&c=t->cars[i];if(c.used)out[n++]={i,c.id,c.lane,c.terminalTicks,c.link,c.s,c.v,c.progress};
    }
    return n;
}
static int restoreTraffic(NYCTraffic*t,const NYCTrafficCheckpointMeta*m,const NYCTrafficCheckpointCar*rows,uint32_t n){
    if(!t||!m||(!rows&&n)||n>cap||m->nextID==0||m->nextID>UINT32_MAX-cap||
       m->target>cap||m->junctionCursor>=cap||m->cursor>100000||m->tick>316224000)return 0;
    std::array<Car,cap> next{};
    for(uint32_t i=0;i<n;++i){
        const auto&r=rows[i];
        if(r.slot>=cap||next[r.slot].used||r.id==0||r.id>=m->nextID||r.lane>=t->lanes.size()||
           !std::isfinite(r.s)||!std::isfinite(r.speed)||!std::isfinite(r.progress)||
           r.s<0||r.s>t->lanes[r.lane].length+1e-5||r.speed<0||r.speed>11.0001||
           r.progress<0||r.link< -1)return 0;
        if(r.link>=0){
            if(size_t(r.link)>=t->curves.size())return 0;
            const auto&c=t->curves[size_t(r.link)];
            if(c.link.from!=r.lane||r.progress>c.length+1e-5||std::abs(r.s-t->lanes[r.lane].length)>1e-4)return 0;
        }else if(r.progress!=0)return 0;
        for(const auto&other:next)if(other.used){
            if(other.id==r.id)return 0;
            if(other.link>=0&&r.link>=0){
                const auto&a=t->curves[size_t(other.link)];const auto&b=t->curves[size_t(r.link)];
                if(a.link.to==b.link.to||overlaps(a,b))return 0;
            }
        }
        next[r.slot]={true,r.lane,r.id,r.s,r.speed,r.link,r.progress,r.terminalTicks};
    }
    t->passenger={}; // no leased rider is restored from a legacy traffic checkpoint
    t->cars=next;t->trips={};t->routeOwner=0;t->accumulator=0;t->turns=m->turns;t->cursor=size_t(m->cursor);
    t->nextID=m->nextID;t->junctionCursor=m->junctionCursor;
    t->haveCandidateCell=false;t->candidates.clear();
    const auto signals=t->stats.signalizedLanes;
    t->stats={};t->stats.tick=m->tick;t->stats.active=n;t->stats.target=m->target;t->stats.signalizedLanes=signals;
    t->peakConcurrent=0;for(const auto&c:next)if(c.used&&c.link>=0)++t->peakConcurrent;
    return 1;
}

extern "C" uint32_t nyc_traffic_capture(const NYCTraffic*t,NYCTrafficCheckpointMeta*m,NYCTrafficCheckpointCar*out,uint32_t capacity){
    if(!t||t->roadFamilyMask!=0)return 0;
    return captureTraffic(t,m,out,capacity);
}
extern "C" int nyc_traffic_restore(NYCTraffic*t,const NYCTrafficCheckpointMeta*m,const NYCTrafficCheckpointCar*rows,uint32_t n){
    if(!t||t->roadFamilyMask!=0)return 0;
    return restoreTraffic(t,m,rows,n);
}
extern "C" uint32_t nyc_traffic_capture_fleet(const NYCTraffic*t,NYCTrafficFleetPolicy*policy,
    NYCTrafficCheckpointMeta*m,NYCTrafficCheckpointCar*out,uint32_t capacity){
    if(!t||!policy||!m||!out||capacity<cap)return 0;
    *policy={1,t->fleet?1u:0u,t->roadFamilyMask};
    return captureTraffic(t,m,out,capacity);
}
extern "C" int nyc_traffic_restore_fleet(NYCTraffic*t,const NYCTrafficFleetPolicy*policy,
    const NYCTrafficCheckpointMeta*m,const NYCTrafficCheckpointCar*rows,uint32_t n){
    if(!t||!policy||policy->schema!=1||policy->legacyFleetEnabled!=(t->fleet?1u:0u)||
       policy->roadFamilyMask!=t->roadFamilyMask)return 0;
    return restoreTraffic(t,m,rows,n);
}
