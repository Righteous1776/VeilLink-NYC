#include "../../Engine/Native/World/NYCV15RoadFleet.h"
#include <iostream>
int main(){
    std::cout<<"[";
    bool first=true;
    for(const auto&p:nyc15fleet::profiles){
        if(!p.valid())return 1;
        if(!first)std::cout<<",";
        first=false;
        std::cout<<"{\"id\":"<<p.id<<",\"asset\":\""<<p.asset<<"\",\"halfX\":"<<p.halfX
                 <<",\"halfZ\":"<<p.halfZ<<",\"halfTrack\":"<<p.halfTrack
                 <<",\"halfWheelbase\":"<<p.halfWheelbase<<",\"wheelRadius\":"<<p.wheelRadius
                 <<",\"mass\":"<<p.mass<<"}";
    }
    std::cout<<"]\n";
}
