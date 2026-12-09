#ifndef NYC_V15_ROAD_SUPPORT_H
#define NYC_V15_ROAD_SUPPORT_H
#include "../Interop/NYCNativeCore.h"
#include <algorithm>
#include <array>
#include <cmath>

// Internal game simulation math. The public C receipt exposes sampled
// support, not a control or source-data authority.
namespace nyc15road {
constexpr double pi=3.14159265358979323846;
constexpr double gravity=9.81;
constexpr double maxGrade=.45;
constexpr double maxResidual=.18;

struct Footprint {
    double halfTrack,halfWheelbase;
};
inline bool footprint(uint32_t kind,Footprint&out){
    switch(kind){
    case NYC_ROAD_SEDAN:out={.83,1.38};return true;
    case NYC_ROAD_BICYCLE:out={.20,.54};return true;
    case NYC_ROAD_MOTORCYCLE:out={.26,.72};return true;
    case NYC_ROAD_BUS:out={1.05,3.6};return true;
    default:return false;
    }
}
struct Point {
    double x,z;
};
inline Point world(double x,double z,double heading,double lx,double lz){
    const double a=pi-heading,cs=std::cos(a),sn=std::sin(a);
    return {x+lx*cs+lz*sn,z-lx*sn+lz*cs};
}
inline bool validCoordinate(double v){return std::isfinite(v)&&std::abs(v)<=1000000;}
inline bool validHeight(double v){return std::isfinite(v)&&std::abs(v)<=10000;}
inline uint32_t sampleFootprint(const NYCWorld*w,double x,double z,double heading,Footprint fp,NYCRoadSurface&out){
    if(!w||!validCoordinate(x)||!validCoordinate(z)||!std::isfinite(heading)||
       std::abs(heading)>pi+.001||!std::isfinite(fp.halfTrack)||!std::isfinite(fp.halfWheelbase)||
       fp.halfTrack<=0||fp.halfTrack>4||fp.halfWheelbase<=0||fp.halfWheelbase>8)
        return NYC_ROAD_SURFACE_UNKNOWN;
    double center=0;
    const auto domain=nyc_world_actor_ground(w,x,z,&center);
    if(domain==NYC_ACTOR_GROUND_UNKNOWN||!validHeight(center))return NYC_ROAD_SURFACE_UNKNOWN;
    if(domain==NYC_ACTOR_GROUND_LEGACY){
        out={0,0,0,0,0,1,NYC_ROAD_SURFACE_LEGACY,0};
        return out.mode;
    }
    std::array<double,4> h{};
    for(unsigned i=0;i<h.size();++i){
        const auto pos=world(x,z,heading,i%2?fp.halfTrack:-fp.halfTrack,
                             i<2?fp.halfWheelbase:-fp.halfWheelbase);
        if(nyc_world_actor_ground(w,pos.x,pos.z,&h[i])!=NYC_ACTOR_GROUND_SURVEYED||!validHeight(h[i]))
            return NYC_ROAD_SURFACE_UNKNOWN;
    }
    const double avg=(h[0]+h[1]+h[2]+h[3])*.25;
    const double forward=(h[0]+h[1]-h[2]-h[3])/(4*fp.halfWheelbase);
    const double cross=(h[1]+h[3]-h[0]-h[2])/(4*fp.halfTrack);
    const double p=forward*fp.halfWheelbase,q=cross*fp.halfTrack;
    const double residual=std::max({std::abs(center-avg),std::abs(h[0]-(avg+p-q)),
        std::abs(h[1]-(avg+p+q)),std::abs(h[2]-(avg-p-q)),std::abs(h[3]-(avg-p+q))});
    if(!std::isfinite(residual)||std::abs(forward)>maxGrade||std::abs(cross)>maxGrade||residual>maxResidual){
        out={center,center,0,0,residual,1,NYC_ROAD_SURFACE_REVIEW,15};
        return out.mode;
    }
    const double normal=1/std::sqrt(1+forward*forward+cross*cross);
    out={center,avg,forward,cross,residual,normal,NYC_ROAD_SURFACE_SURVEYED,15};
    return out.mode;
}
inline uint32_t sample(const NYCWorld*w,double x,double z,double heading,uint32_t vehicle,NYCRoadSurface&out){
    Footprint fp{};
    if(!footprint(vehicle,fp))return NYC_ROAD_SURFACE_UNKNOWN;
    return sampleFootprint(w,x,z,heading,fp,out);
}
inline bool graded(const NYCRoadSurface&s){return s.mode==NYC_ROAD_SURFACE_SURVEYED;}
inline double longitudinal(const NYCRoadSurface&s){
    return graded(s)?-gravity*s.forwardGrade*s.normalFactor:0;
}
inline double lateral(const NYCRoadSurface&s){
    return graded(s)?-gravity*s.crossGrade*s.normalFactor:0;
}
inline double normalLoad(const NYCRoadSurface&s){
    return graded(s)?gravity*s.normalFactor:gravity;
}
// Use the game's existing bounded signed speed and brake semantics. Grade
// affects moving or commanded vehicles, not a parked vehicle at rest.
// Braking/gear changes cannot cause a spontaneous reversal.
inline double boundedSpeed(double before,double after,double direction,double limit,bool braking,bool powered){
    if(braking){
        if(std::abs(before)<1e-9||before*after<=0)return 0;
        return std::copysign(std::min(std::abs(before),std::abs(after)),before);
    }
    if(!powered){
        if(std::abs(before)<1e-9||before*after<=0)return 0;
        return std::copysign(std::min(limit,std::abs(after)),before);
    }
    return direction*std::clamp(after*direction,0.0,limit);
}
inline double traveled(double dx,double dz,double oldY,double newY,bool surveyed){
    const double horizontal=std::hypot(dx,dz);
    return surveyed?std::hypot(horizontal,newY-oldY):horizontal;
}
}
#endif
