#include "../../Engine/Native/Interop/NYCNativeCore.h"
#include "../../Engine/Native/World/NYCV15PlayerHandling.h"
#include <array>
#include <cassert>
#include <cmath>
#include <iostream>
#include <memory>
#include <limits>

namespace {
using World=std::unique_ptr<NYCWorld,decltype(&nyc_world_destroy)>;
constexpr double dt=1.0/60;
void near(double a,double b,double tolerance=1e-6){assert(std::abs(a-b)<=tolerance);}
World fixture(double grade=0,bool surveyed=false,const NYCObstacle*wall=nullptr){
    World w(nyc_world_create(),nyc_world_destroy);
    assert(w&&nyc_world_restore_observer(w.get(),16,16));
    for(int cx=-1;cx<=1;++cx)for(int cz=-10;cz<=2;++cz){
        const float a=float(cx*64),b=float(cz*64),c=a+64,d=b+64;
        const auto y=[&](float z){return float(-grade*z);};
        std::array<NYCGroundTriangle,2> floor{{{a,y(b),b,c,y(d),d,c,y(b),b},
            {a,y(b),b,a,y(d),d,c,y(d),d}}};
        assert(surveyed?nyc_world_set_surveyed_physics_cell(w.get(),cx,cz,wall,wall?1:0,floor.data(),2):
                         nyc_world_set_physics_cell(w.get(),cx,cz,wall,wall?1:0,floor.data(),2));
    }
    return w;
}
void setMotion(NYCWorld*w,uint32_t mode,double speed,double heading=0){
    NYCPlayerMotion motion{};
    motion.mode=mode;motion.speed=speed;motion.heading=heading;
    assert(nyc_world_restore_motion(w,&motion,0)==NYC_DRIVE_CLEAR);
    assert(nyc_world_restore_motion(w,&motion,1)==NYC_DRIVE_CLEAR);
}
void calibration(){
    using namespace nyc15handling;
    near(Sedan::power(1,0),8);
    near(Sedan::power(.5,0),4);
    assert(Sedan::power(1,44)>3.8);
    double angle=0;
    for(int i=0;i<60;++i)angle=Sedan::steer(angle,1,dt);
    near(angle,.52);
    const double oldRadius=2.76*(1+3*.045)/std::tan(.32);
    const double newRadius=3/Sedan::yaw(3,angle);
    assert(newRadius<oldRadius*.60);
    near(Sedan::yaw(-3,angle),-Sedan::yaw(3,angle));
    assert(Sedan::yaw(0,angle)==0);
    for(bool motor:{false,true}){
        const auto profile=TwoWheel::profile(motor);
        assert(profile.yaw(0)==0);
        const double v=3;
        const double old=motor?std::min(1.8,.65*v)/(1+v*.045):2.15*std::min(1.0,v/1.5);
        assert(profile.yaw(v)>old);
        assert(profile.power(1,profile.maximum)>0);
    }
    std::cout<<"V15 game handling calibration: faster response and smaller low-speed turn radius PASS\n";
}
void sedan(){
    auto w=fixture();
    nyc_world_reset_drive(w.get(),0);
    for(int i=0;i<480;++i)nyc_world_drive_surface(w.get(),0,1,0,0,0,dt);
    const auto high=nyc_world_drive_stats(w.get());
    assert(high.ready&&high.speed>32&&high.speed<=44.000001);
    const auto start=nyc_world_stats(w.get());
    for(int i=0;i<240;++i)nyc_world_drive_surface(w.get(),0,0,1,0,0,dt);
    assert(nyc_world_drive_stats(w.get()).speed<high.speed);
    assert(nyc_world_stats(w.get()).z<start.z);
    auto corner=fixture();
    setMotion(corner.get(),1,3);
    for(int i=0;i<30;++i)nyc_world_drive_surface(corner.get(),1,0,0,0,0,dt);
    const auto pose=nyc_world_drive_stats(corner.get());
    const auto dynamics=nyc_world_drive_dynamics(corner.get());
    assert(pose.ready&&pose.heading>.20&&dynamics.steering>.50);
    const auto save=nyc_world_capture_drive_continuation(corner.get());
    assert(nyc_world_restore_drive_continuation(corner.get(),&save,0));
    auto invalid=save;invalid.steering=.54;
    assert(!nyc_world_restore_drive_continuation(corner.get(),&invalid,0));
    auto restored=fixture();
    setMotion(restored.get(),1,42);
    near(nyc_world_drive_stats(restored.get()).speed,42);
    NYCPlayerMotion bad{};bad.mode=1;bad.speed=45;
    assert(nyc_world_restore_motion(restored.get(),&bad,0)==NYC_DRIVE_COLLISION);
    std::cout<<"V15 sedan: faster straight-line game motion, steering response and checkpoint bounds PASS\n";
}
void controlReplay(){
    auto a=fixture(),b=fixture();
    nyc_world_reset_drive(a.get(),0);nyc_world_reset_drive(b.get(),0);
    struct Command{double steer,gas,brake;uint32_t reverse;};
    const std::array<Command,6> commands{{
        {0,1,0,0},{.4,.5,0,0},{0,0,1,0},
        {0,0,1,1},{-.4,.5,0,1},{0,0,1,1}
    }};
    for(size_t phase=0;phase<commands.size();++phase){
        const auto c=commands[phase];
        for(int i=0;i<120;++i)
            nyc_world_drive_surface(a.get(),c.steer,c.gas,c.brake,c.reverse,0,dt);
        for(int i=0;i<60;++i)
            nyc_world_drive_surface(b.get(),c.steer,c.gas,c.brake,c.reverse,0,dt*2);
        const auto pa=nyc_world_stats(a.get()),pb=nyc_world_stats(b.get());
        const auto da=nyc_world_drive_stats(a.get()),db=nyc_world_drive_stats(b.get());
        const auto va=nyc_world_drive_dynamics(a.get()),vb=nyc_world_drive_dynamics(b.get());
        assert(pa.tick==pb.tick&&da.ready&&db.ready);
        near(pa.x,pb.x);near(pa.z,pb.z);near(da.speed,db.speed);near(da.heading,db.heading);
        near(va.steering,vb.steering);near(va.wheel,vb.wheel);
        if(phase==0)assert(da.speed>0&&pa.z<16);
        if(phase==1)assert(da.heading>0&&va.steering>0);
        if(phase==3||phase==5)near(da.speed,0);
        if(phase==4)assert(da.speed<0&&va.steering<0);
    }
    const auto invalid=std::numeric_limits<double>::quiet_NaN();
    nyc_world_drive_surface(a.get(),invalid,invalid,invalid,0,invalid,dt);
    nyc_world_drive_surface(b.get(),0,0,0,0,0,dt);
    near(nyc_world_stats(a.get()).x,nyc_world_stats(b.get()).x);
    near(nyc_world_stats(a.get()).z,nyc_world_stats(b.get()).z);
    near(nyc_world_drive_stats(a.get()).speed,nyc_world_drive_stats(b.get()).speed);
    std::cout<<"V15 sedan fixed-step forward/steer/brake/reverse and invalid input replay PASS\n";
}
void slopes(){
    auto up=fixture(.125,true),flat=fixture(0,true),down=fixture(-.125,true);
    for(auto*w:{up.get(),flat.get(),down.get()})nyc_world_reset_drive(w,0);
    for(int i=0;i<120;++i)for(auto*w:{up.get(),flat.get(),down.get()})
        nyc_world_drive_surface(w,0,.5,0,0,0,dt);
    const auto u=nyc_world_drive_stats(up.get()),f=nyc_world_drive_stats(flat.get()),d=nyc_world_drive_stats(down.get());
    assert(u.ready&&f.ready&&d.ready&&u.speed>4&&u.speed<f.speed&&f.speed<d.speed);
    assert(nyc_world_stats(up.get()).z<11);
    near(u.groundY,-.125*nyc_world_stats(up.get()).z,1e-5);
    std::cout<<"V15 virtual surveyed uphill acceleration and downhill distinction PASS\n";
}
void twoWheel(){
    for(uint32_t motor=0;motor<=1;++motor){
        auto w=fixture();
        nyc_world_reset_ride(w.get(),0);
        for(int i=0;i<540;++i)nyc_world_ride_step(w.get(),0,1,motor,dt);
        const auto high=nyc_world_ride_stats(w.get());
        assert(high.ready&&high.speed>(motor?30:12.8)&&high.speed<=(motor?40:17)+1e-6);
        auto corner=fixture();
        setMotion(corner.get(),motor?4:3,3);
        for(int i=0;i<15;++i)nyc_world_ride_step(corner.get(),1,0,motor,dt);
        assert(nyc_world_ride_stats(corner.get()).heading>.48);
        auto resume=fixture();
        setMotion(resume.get(),motor?4:3,motor?39:16);
        assert(nyc_world_ride_stats(resume.get()).ready);
        std::cout<<"V15 "<<(motor?"motorcycle":"bicycle")<<" handling, speed and restore PASS\n";
    }
}
void blockedAtHigherSpeed(){
    // Synthetic in-game obstacle, not real driving. Existing swept contacts
    // must still stop the body even with a restored higher-speed state.
    const NYCObstacle wall{16,-18,10,.1f,0};
    auto car=fixture(0,false,&wall);
    setMotion(car.get(),1,42);
    for(int i=0;i<90;++i)nyc_world_drive_surface(car.get(),0,1,0,0,0,dt);
    const auto p=nyc_world_stats(car.get());
    const auto d=nyc_world_drive_stats(car.get());
    assert(d.blocked==NYC_DRIVE_COLLISION&&d.speed==0);
    assert(p.z>=-15.65001&&p.z< -15.3);
    for(uint32_t motor=0;motor<=1;++motor){
        auto w=fixture(0,false,&wall);
        setMotion(w.get(),motor?4:3,motor?39:16);
        for(int i=0;i<180;++i)nyc_world_ride_step(w.get(),0,1,motor,dt);
        const auto pos=nyc_world_stats(w.get());
        assert(nyc_world_ride_stats(w.get()).blocked==NYC_DRIVE_COLLISION);
        assert(nyc_world_ride_stats(w.get()).speed==0&&pos.z> -18);
    }
    auto missing=fixture();
    setMotion(missing.get(),1,42);
    nyc_world_remove_physics_cell(missing.get(),0,0);
    const auto before=nyc_world_stats(missing.get());
    nyc_world_drive_surface(missing.get(),0,1,0,0,0,dt);
    const auto after=nyc_world_stats(missing.get());
    assert(before.x==after.x&&before.z==after.z);
    assert(nyc_world_drive_stats(missing.get()).blocked==NYC_DRIVE_WAITING);
    std::cout<<"V15 higher speed: swept obstacle and missing-cell guards PASS\n";
}
}
int main(){
    calibration();
    sedan();
    controlReplay();
    slopes();
    twoWheel();
    blockedAtHigherSpeed();
    std::cout<<"V15 player vehicle handling native regression PASS\n";
}
