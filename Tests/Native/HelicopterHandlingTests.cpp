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
using H=nyc15handling::Helicopter;
constexpr double dt=1.0/60;
void near(double a,double b,double tolerance=1e-6){assert(std::abs(a-b)<=tolerance);}
World fixture(const NYCAirObstacle*obstacle=nullptr){
    World w(nyc_world_create(),nyc_world_destroy);
    assert(w&&nyc_world_restore_observer(w.get(),16,16));
    for(int cx=-2;cx<=2;++cx)for(int cz=-5;cz<=2;++cz){
        const float a=float(cx*64),b=float(cz*64),c=a+64,d=b+64;
        const std::array<NYCGroundTriangle,2> floor{{{a,0,b,c,0,b,c,0,d},{a,0,b,c,0,d,a,0,d}}};
        assert(nyc_world_set_physics_cell(w.get(),cx,cz,nullptr,0,floor.data(),2));
        assert(nyc_world_set_air_cell(w.get(),cx,cz,obstacle,obstacle?1:0));
    }
    return w;
}
void restore(NYCWorld*w,double speed=0,double altitude=40,double vertical=0){
    NYCPlayerMotion m{};m.mode=5;m.altitude=altitude;m.speed=speed;m.verticalSpeed=vertical;
    assert(nyc_world_restore_motion(w,&m,0)==NYC_DRIVE_CLEAR);
    assert(nyc_world_restore_motion(w,&m,1)==NYC_DRIVE_CLEAR);
}
void response(){
    auto w=fixture();
    restore(w.get());
    for(int i=0;i<120;++i)nyc_world_flight_controls(w.get(),0,1,0,0,dt);
    near(nyc_world_flight_stats(w.get()).speed,H::forwardLimit);
    assert(nyc_world_flight_stats(w.get()).ready);
    assert(nyc_world_stats(w.get()).z< -35);
    auto before=nyc_world_stats(w.get());
    nyc_world_flight_controls(w.get(),0,1,1,0,dt);
    auto after=nyc_world_stats(w.get());
    near(std::hypot(after.x-before.x,after.z-before.z)/dt,H::forwardLimit);
    assert(std::abs(nyc_world_flight_stats(w.get()).pitch)<=.24);
    auto hover=fixture();
    restore(hover.get());
    for(int i=0;i<30;++i)nyc_world_flight_controls(hover.get(),0,0,1,0,dt);
    near(nyc_world_stats(hover.get()).x,26);
    near(nyc_world_stats(hover.get()).z,16);
    near(nyc_world_flight_stats(hover.get()).heading,0);
    for(int i=0;i<30;++i)nyc_world_flight_controls(hover.get(),0,0,-1,0,dt);
    near(nyc_world_stats(hover.get()).x,16);
    for(int i=0;i<30;++i)nyc_world_flight_controls(hover.get(),1,0,0,0,dt);
    near(nyc_world_flight_stats(hover.get()).heading,1);
    near(nyc_world_stats(hover.get()).x,16);
    near(nyc_world_stats(hover.get()).z,16);
    auto climb=fixture();
    restore(climb.get());
    for(int i=0;i<120;++i)nyc_world_flight_controls(climb.get(),0,0,0,1,dt);
    near(nyc_world_flight_stats(climb.get()).verticalSpeed,H::verticalLimit);
    assert(nyc_world_flight_stats(climb.get()).altitude>70);
    restore(climb.get(),0,379,20);
    for(int i=0;i<10;++i)nyc_world_flight_controls(climb.get(),0,0,0,1,dt);
    near(nyc_world_flight_stats(climb.get()).altitude,H::ceiling);
    near(nyc_world_flight_stats(climb.get()).verticalSpeed,0);
    restore(climb.get(),-27,40,-19);
    near(nyc_world_flight_stats(climb.get()).speed,-27);
    NYCPlayerMotion bad{};bad.mode=5;bad.altitude=40;bad.speed=49;
    assert(nyc_world_restore_motion(climb.get(),&bad,0)==NYC_DRIVE_COLLISION);
    bad.speed=0;bad.verticalSpeed=21;
    assert(nyc_world_restore_motion(climb.get(),&bad,0)==NYC_DRIVE_COLLISION);
    std::cout<<"V15 fictional helicopter translation, yaw, ascent, cap and restore PASS\n";
}
// Fixed-tick game input replay: independent channels, release and invalid
// samples must produce the same motion across equivalent frame partitions.
void inputReplay(){
    auto a=fixture(),b=fixture();
    restore(a.get());restore(b.get());
    for(int phase=0;phase<4;++phase){
        const double turn=phase==0?.3:phase==1?-.3:0;
        const double forward=phase==0?.5:phase==1?-.5:0;
        const double lateral=phase==0?.4:phase==1?-.4:0;
        const double lift=phase==0?.35:phase==1?-.35:0;
        const auto before=nyc_world_stats(a.get());
        for(int i=0;i<60;++i)
            nyc_world_flight_controls(a.get(),turn,forward,lateral,lift,dt);
        for(int i=0;i<30;++i)
            nyc_world_flight_controls(b.get(),turn,forward,lateral,lift,dt*2);
        const auto pa=nyc_world_stats(a.get()),pb=nyc_world_stats(b.get());
        const auto fa=nyc_world_flight_stats(a.get()),fb=nyc_world_flight_stats(b.get());
        assert(pa.tick==pb.tick&&fa.ready&&fb.ready);
        near(pa.x,pb.x);near(pa.z,pb.z);
        near(fa.heading,fb.heading);near(fa.altitude,fb.altitude);
        near(fa.speed,fb.speed);near(fa.verticalSpeed,fb.verticalSpeed);
        if(phase==0){assert(pa.x>before.x&&pa.z<before.z&&fa.heading>0&&fa.altitude>40);}
        if(phase==3){near(fa.heading,0);near(fa.speed,0);near(fa.verticalSpeed,0);}
    }
    const auto invalid=std::numeric_limits<double>::quiet_NaN();
    const auto inf=std::numeric_limits<double>::infinity();
    nyc_world_flight_controls(a.get(),invalid,inf,-inf,invalid,dt);
    nyc_world_flight_controls(b.get(),0,0,0,0,dt);
    near(nyc_world_stats(a.get()).x,nyc_world_stats(b.get()).x);
    near(nyc_world_stats(a.get()).z,nyc_world_stats(b.get()).z);
    near(nyc_world_flight_stats(a.get()).heading,nyc_world_flight_stats(b.get()).heading);
    near(nyc_world_flight_stats(a.get()).altitude,nyc_world_flight_stats(b.get()).altitude);
    const auto tick=nyc_world_stats(a.get()).tick;
    for(double elapsed:{invalid,inf,-dt,0.0})nyc_world_flight_controls(a.get(),1,1,1,1,elapsed);
    assert(nyc_world_stats(a.get()).tick==tick);
    std::cout<<"V15 helicopter fixed-step input replay and neutral/invalid channels PASS\n";
}
void collision(){
    const NYCAirObstacle wall{16,-20,3,.1f,0,10,80};
    auto w=fixture(&wall);
    restore(w.get(),47,40);
    for(int i=0;i<120;++i)nyc_world_flight_controls(w.get(),0,1,0,0,dt);
    const auto pos=nyc_world_stats(w.get());
    assert(pos.z>=-13.40001&&pos.z< -12.9);
    assert(nyc_world_flight_stats(w.get()).blocked==NYC_DRIVE_COLLISION);
    assert(nyc_world_flight_stats(w.get()).speed==0);
    auto missing=fixture();
    restore(missing.get(),47,40);
    nyc_world_remove_physics_cell(missing.get(),0,0);
    const auto before=nyc_world_stats(missing.get());
    nyc_world_flight_controls(missing.get(),0,1,0,0,dt);
    assert(nyc_world_flight_stats(missing.get()).blocked==NYC_DRIVE_WAITING);
    near(nyc_world_stats(missing.get()).z,before.z);
    const NYCAirObstacle overhead{16,16,2,2,0,45,46};
    auto ceiling=fixture(&overhead);
    restore(ceiling.get(),0,40,19);
    for(int i=0;i<60;++i)nyc_world_flight_controls(ceiling.get(),0,0,0,1,dt);
    assert(nyc_world_flight_stats(ceiling.get()).blocked==NYC_DRIVE_COLLISION);
    assert(nyc_world_flight_stats(ceiling.get()).altitude<41.61);
    assert(nyc_world_flight_stats(ceiling.get()).verticalSpeed==0);
    std::cout<<"V15 fictional helicopter swept horizontal/vertical and missing-cell guards PASS\n";
}
}
int main(){response();inputReplay();collision();}
