#ifndef NYC_V15_ROAD_FLEET_H
#define NYC_V15_ROAD_FLEET_H
#include "../Interop/NYCNativeCore.h"
#include "NYCV15PlayerHandling.h"
#include <algorithm>
#include <array>
#include <cmath>
namespace nyc15fleet {
// Provisional gameplay envelope, not source-model metrology. The asset
// admission layer must match this envelope before enabling a new family.
struct Profile {
    uint32_t id;
    const char* asset;
    double halfX,halfZ,halfTrack,halfWheelbase,wheelRadius;
    double mass,com,frontWeight,frontLateral;
    double speed,reverse,acceleration,taper,brake,steer,steerSlew,damping;
    double rolling,drag,gripDry,gripWet;
    double pitchGain,rollGain,spring,damper;
    constexpr double wheelbase()const{return 2*halfWheelbase;}
    constexpr double track()const{return 2*halfTrack;}
    double extent()const{return std::hypot(halfX,halfZ)+.01;}
    // Signed game-space clearance between this oriented body and a circle.
    // Negative means overlap; a positive value is available clearance.
    // Keep the exact same footprint for spawn, translation and rotation.
    double circleGap(double x,double z,double heading,
                     double circleX,double circleZ,double radius)const{
        const double a=3.141592653589793-heading;
        const double cs=std::cos(a),sn=std::sin(a);
        const double dx=circleX-x,dz=circleZ-z;
        const double qx=std::abs(dx*cs-dz*sn)-halfX;
        const double qz=std::abs(dx*sn+dz*cs)-halfZ;
        const double outside=std::hypot(std::max(0.0,qx),std::max(0.0,qz));
        const double inside=std::min(0.0,std::max(qx,qz));
        return outside+inside-radius;
    }
    double power(double gas,double velocity)const{
        return acceleration*std::clamp(gas,0.0,1.0)*
            std::min(1.0,taper/std::max(taper,std::abs(velocity)));
    }
    // Game controller response: a little more mid-stick authority at
    // parking speeds, fading smoothly to the original linear response.
    // This changes neither maximum steering nor saved profile identity.
    double steeringInput(double input,double velocity)const{
        if(!std::isfinite(input)||!std::isfinite(velocity))return 0;
        const double clamped=std::clamp(input,-1.0,1.0);
        const double magnitude=std::abs(clamped);
        const double assist=.50*std::clamp(1-std::abs(velocity)/12.0,0.0,1.0);
        return std::copysign(magnitude+assist*magnitude*(1-magnitude),clamped);
    }
    double angle(double previous,double input,double dt)const{
        const double target=std::clamp(input,-1.0,1.0)*steer;
        return std::clamp(previous+std::clamp(target-previous,-steerSlew*dt,steerSlew*dt),-steer,steer);
    }
    double yaw(double velocity,double angle)const{
        return velocity*std::tan(std::clamp(angle,-steer,steer))/(wheelbase()*(1+std::abs(velocity)*damping));
    }
    double grip(double wetness)const{
        return gripDry+(gripWet-gripDry)*std::clamp(wetness,0.0,1.0);
    }
    bool valid()const{
        return halfX>=halfTrack && halfZ>=halfWheelbase && halfTrack>0 &&
            halfWheelbase>0 && wheelRadius>0 && mass>0 && com>0 &&
            frontWeight>=.3 && frontWeight<=.7 && frontLateral>=.3 && frontLateral<=.7 &&
            speed>0 && reverse>0 && acceleration>0 && taper>0 && brake>0 &&
            steer>0 && steer<=.65 && steerSlew>0 && damping>=0 &&
            rolling>=0 && drag>=0 && gripDry>=gripWet && gripWet>0 &&
            pitchGain>=0 && rollGain>=0 && spring>0 && damper>0;
    }
    NYCRoadDriveProfile receipt()const{
        return {id,halfX,halfZ,halfTrack,halfWheelbase,wheelRadius,mass,com,
            speed,reverse,acceleration,brake,steer};
    }
};
inline constexpr std::array<Profile,6> profiles{{
    {NYC_FLEET_SEDAN,"family-sedan",1.04,2.25,.83,1.38,.35,1600,.53,.54,.54,
        44,7,8,21,12,.52,3.2,.022,.45,.012,.95,.55,.009,.012,64,14},
    {NYC_FLEET_GT,"electric-gt",1.06,2.42,.86,1.43,.36,2050,.47,.51,.51,
        49,7,9.2,24,12.2,.51,3.2,.025,.42,.010,1.0,.57,.007,.010,72,15},
    {NYC_FLEET_MUSCLE,"muscle-car",1.05,2.52,.768055546,1.336805502,.36,1830,.56,.57,.54,
        48,7,8.4,23,11.8,.48,2.9,.028,.48,.012,.98,.54,.010,.013,60,13},
    {NYC_FLEET_SUPERCAR,"supercar",1.05,2.32,.85,1.32,.34,1480,.42,.43,.49,
        55,7,10.5,26,13,.48,3.5,.028,.36,.009,1.10,.61,.006,.008,84,16},
    {NYC_FLEET_FORMULA,"formula-car",1.08,2.72,.83,1.67,.33,810,.30,.46,.50,
        58,5,11,28,13,.43,3.8,.035,.38,.010,1.15,.58,.004,.006,96,18},
    {NYC_FLEET_PICKUP,"futuristic-electric-pickup",1.20,2.88,.91,1.73,.42,2950,.70,.52,.52,
        43,6,7.4,21,11,.48,2.5,.026,.55,.013,.93,.52,.012,.015,48,12}
}};
inline const Profile* find(uint32_t id){
    if(id>=profiles.size()||profiles[id].id!=id)return nullptr;
    return &profiles[id];
}
inline const Profile& get(uint32_t id){
    const auto* p=find(id);
    return p?*p:profiles[0];
}
}
#endif
