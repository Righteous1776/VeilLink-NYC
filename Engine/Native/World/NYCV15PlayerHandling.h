#ifndef NYC_V15_PLAYER_HANDLING_H
#define NYC_V15_PLAYER_HANDLING_H
#include <algorithm>
#include <cmath>

// Game-only response calibration for the native player controller. Do not
// feed these values into autonomous traffic or actual vehicle engineering.
namespace nyc15handling {
struct Sedan {
    static constexpr double forwardLimit=44.0;
    static constexpr double reverseLimit=7.0;
    static constexpr double acceleration=8.0;
    static constexpr double taperStart=21.0;
    static constexpr double steeringLimit=.52;
    static constexpr double steeringSlew=3.2;
    static constexpr double wheelbase=2.76;
    static constexpr double steeringDamping=.022;

    static double power(double input,double speed){
        return acceleration*std::clamp(input,0.0,1.0)*
            std::min(1.0,taperStart/std::max(taperStart,std::abs(speed)));
    }
    static double steer(double previous,double input,double dt){
        const double target=std::clamp(input,-1.0,1.0)*steeringLimit;
        return std::clamp(previous+std::clamp(target-previous,-steeringSlew*dt,steeringSlew*dt),
                          -steeringLimit,steeringLimit);
    }
    static double yaw(double speed,double angle){
        return speed*std::tan(std::clamp(angle,-steeringLimit,steeringLimit))/
            (wheelbase*(1+std::abs(speed)*steeringDamping));
    }
};
// Responsive fictional aircraft movement profile; not flight mechanics.
struct Helicopter {
    static constexpr double forwardLimit=48;
    static constexpr double backwardLimit=28;
    static constexpr double lateralLimit=20;
    static constexpr double verticalLimit=20;
    static constexpr double forwardResponse=32;
    static constexpr double verticalResponse=28;
    static constexpr double yawRate=2.0;
    static constexpr double ceiling=380;
    static constexpr double sweepStep=.25;
    static double axis(double value,double input,double response,double negative,double positive,double damping,double dt){
        return input!=0?std::clamp(value+input*response*dt,-negative,positive):
            value*std::max(0.0,1-damping*dt);
    }
    static double pitch(double speed){
        return std::clamp(speed/forwardLimit*.24,-.24,.24);
    }
};
struct TwoWheel {
    double maximum,acceleration,taper,rolling,drag,coast,brake;
    double yawLimit,yawGain,yawDamping;
    static constexpr TwoWheel profile(bool motor){
        return motor?TwoWheel{40,9,19,.18,.0018,.7,10,2.6,1.0,.025}:
                     TwoWheel{17,11,17,.08,.004,.2,7.5,3.2,2.0,.012};
    }
    double power(double throttle,double speed)const{
        return acceleration*std::clamp(throttle,0.0,1.0)*
            std::min(1.0,taper/std::max(taper,speed));
    }
    double yaw(double speed)const{
        return std::min(yawLimit,yawGain*std::max(0.0,speed))/(1+std::max(0.0,speed)*yawDamping);
    }
};
}
#endif
