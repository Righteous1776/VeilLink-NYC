#include "../../Engine/Native/Interop/NYCNativeCore.h"
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <iterator>
#include <map>
#include <memory>
#include <queue>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
using World=std::unique_ptr<NYCWorld,decltype(&nyc_world_destroy)>;
using Key=std::pair<int,int>;
struct Point{double x,z;};
struct Cell{
    Key id;
    std::vector<NYCGroundTriangle> contact;
    std::vector<NYCObstacle> boxes;
    std::vector<NYCAirObstacle> air;
};
void require(bool value,const char* message){if(!value)throw std::runtime_error(message);}
struct Reader{
    std::vector<uint8_t> data;
    size_t at=0;
    explicit Reader(const std::filesystem::path& path){
        std::ifstream f(path,std::ios::binary|std::ios::ate);
        require(bool(f),"fixture file open");
        auto n=f.tellg();
        require(n>0&&n<=16*1024*1024,"fixture extent");
        data.resize(static_cast<size_t>(n));f.seekg(0);
        require(bool(f.read(reinterpret_cast<char*>(data.data()),n)),"fixture read");
    }
    uint32_t word(){
        require(at+4<=data.size(),"fixture truncated");
        const uint32_t value=uint32_t(data[at])|uint32_t(data[at+1])<<8|
            uint32_t(data[at+2])<<16|uint32_t(data[at+3])<<24;
        at+=4;return value;
    }
    float scalar(){
        float v;auto bits=word();std::memcpy(&v,&bits,4);
        require(std::isfinite(v),"fixture finite");return v;
    }
    void skip(size_t n){require(n<=data.size()-at,"fixture skip");at+=n;}
    void end(){require(at==data.size(),"fixture trailing bytes");}
};
Cell load(const std::filesystem::path& root,Key id){
    const auto stem=std::to_string(id.first)+"_"+std::to_string(id.second);
    Reader t(root/"Contact"/(stem+".tri")),f(root/"Foundation"/(stem+".fnd"));
    require(t.data.size()%36==0&&t.data.size()/36<=131072,"contact extent");
    Cell c{id,{},{},{}};
    c.contact.reserve(t.data.size()/36);
    while(t.at<t.data.size()){
        NYCGroundTriangle g{t.scalar(),t.scalar(),t.scalar(),t.scalar(),t.scalar(),t.scalar(),t.scalar(),t.scalar(),t.scalar()};
        c.contact.push_back(g);
    }
    require(f.data.size()>=36&&std::memcmp(f.data.data(),"NYCFND01",8)==0,"foundation header");
    f.at=8;
    require(int32_t(f.word())==id.first&&int32_t(f.word())==id.second,"foundation identity");
    const auto n=f.word(),g=f.word(),a=f.word(),b=f.word(),p=f.word();
    require(n<=131072&&g<=a&&a<=8000&&b+p==n,"foundation counts");
    require(f.data.size()==36+size_t(n)*48+size_t(g)*24+size_t(a)*32,"foundation extent");
    f.skip(size_t(n)*48);
    for(uint32_t i=0;i<g;i++){
        const auto key=f.word();require(key<1000000,"obstacle identity");
        c.boxes.push_back({f.scalar(),f.scalar(),f.scalar(),f.scalar(),f.scalar()});
    }
    for(uint32_t i=0;i<a;i++){
        const auto key=f.word();require(key<1000000,"air identity");
        c.air.push_back({f.scalar(),f.scalar(),f.scalar(),f.scalar(),f.scalar(),f.scalar(),f.scalar()});
    }
    f.end();return c;
}
World worldAt(Point p){
    World w(nyc_world_create(),nyc_world_destroy);
    require(bool(w),"world allocation");
    require(nyc_world_restore_observer(w.get(),p.x,p.z)!=0,"world start");
    return w;
}
uint64_t install(NYCWorld* w,const Cell& c){
    const auto [x,z]=c.id;
    require(nyc_world_set_complete_physics_cell(w,x,z,c.boxes.data(),uint32_t(c.boxes.size()),
        c.contact.data(),uint32_t(c.contact.size()),c.air.data(),uint32_t(c.air.size()),1)!=0,"native cell install");
    const auto r=nyc_world_physics_memory(w,x,z);
    require(r.present&&r.groundCount==c.contact.size(),"native receipt");
    return r.groundBytes+r.binBytes+r.obstacleBytes+r.airBytes+r.cellBytes;
}
void remove(NYCWorld* w,const Cell& c){
    nyc_world_remove_physics_cell(w,c.id.first,c.id.second);
    require(nyc_world_physics_memory(w,c.id.first,c.id.second).present==0,"native release");
}
struct Edge{
    Key a,b;
    bool acrossX;
    double seam;
    double along;
    Point point(double delta,double tangent)const{
        return acrossX?Point{seam+delta,along+tangent}:Point{along+tangent,seam+delta};
    }
    double side(NYCWorldStats s)const{return (acrossX?s.x:s.z)-seam;}
    Point axis(double sign)const{return acrossX?Point{sign,0}:Point{0,sign};}
};
Edge edge(Key a,Key b){
    require((b.first==a.first+1&&b.second==a.second)||(b.second==a.second+1&&b.first==a.first),"cardinal edge");
    const bool x=a.first!=b.first;
    return {a,b,x,double(x?b.first:b.second)*64,double(x?a.second:a.first)*64};
}
struct Scan{
    int supported=0,blocked=0,missing=0;
    double maxJump=0;
    double best=0;
    double bestJump=1e9;
};
Scan scan(NYCWorld* w,const Edge& e,bool pedestrian=false){
    Scan out;
    // A conservative car-radius probe at each sample identifies
    // sufficient walking clearance, not a claim of road lane connectivity.
    for(double tangent=2;tangent<=62;tangent+=.5){
        bool good=true;double last=0,jump=0;
        bool have=false;
        for(int i=0;i<=16;i++){
            auto p=e.point(-2+double(i)*.25,tangent);
            const auto d=pedestrian?NYCDriveStats{}:nyc_world_probe_drive(w,p.x,p.z);
            const auto s=pedestrian?nyc_world_probe_walk(w,p.x,p.z):NYCWalkStats{};
            const auto ready=pedestrian?s.ready:d.ready;
            const auto blocked=pedestrian?s.blocked:d.blocked;
            const auto ground=pedestrian?s.groundY:d.groundY;
            if(!ready){
                if(blocked==NYC_DRIVE_COLLISION)++out.blocked;else ++out.missing;
                good=false;break;
            }
            if(have)jump=std::max(jump,std::abs(ground-last));
            last=ground;have=true;
        }
        if(!good||jump>.35)continue;
        ++out.supported;out.maxJump=std::max(out.maxJump,jump);
        if(jump<out.bestJump){out.best=tangent;out.bestJump=jump;}
    }
    return out;
}
struct WalkResult{double distance,deltaHeight;uint64_t peak;};
WalkResult cross(const Edge& e,double tangent,const Cell& from,const Cell& to,double sign){
    auto start=e.point(-2*sign,tangent);
    auto direction=e.axis(sign*.65);
    auto w=worldAt(start);
    auto first=install(w.get(),from);
    // The target is genuinely absent. Motion may approach its boundary
    // but must not move a footprint into an uninstalled cell.
    nyc_world_reset_walk(w.get(),0);
    for(int i=0;i<240;i++)nyc_world_walk_step(w.get(),direction.x,direction.z,1.0/60.0);
    const auto stopped=nyc_world_stats(w.get());
    require(e.side(stopped)*sign<=-.299999,"walk entered missing cell");
    double beforeY=0;
    require(nyc_world_actor_ground(w.get(),stopped.x,stopped.z,&beforeY)==2,"held walk lost surveyed support");
    const auto second=install(w.get(),to);
    double last=beforeY,maxJump=0;
    bool crossed=false;
    for(int i=0;i<300;i++){
        nyc_world_walk_step(w.get(),direction.x,direction.z,1.0/60.0);
        const auto p=nyc_world_stats(w.get());
        double y=0;
        require(nyc_world_actor_ground(w.get(),p.x,p.z,&y)==2,"walk lost surveyed support");
        const auto stats=nyc_world_walk_stats(w.get());
        require(stats.ready&&std::abs(stats.groundY-y)<.001,"walk ground mismatch");
        maxJump=std::max(maxJump,std::abs(y-last));last=y;
        require(maxJump<=.350001,"walk exceeded native height step");
        if(e.side(p)*sign>=1.5){crossed=true;break;}
    }
    require(crossed,"admitted walk failed seam crossing");
    const auto finish=nyc_world_stats(w.get());
    const auto distance=std::hypot(finish.x-start.x,finish.z-start.z);
    require(distance>=3.5,"walk distance");
    remove(w.get(),from);
    require(nyc_world_physics_memory(w.get(),to.id.first,to.id.second).present!=0,"retire removed active neighbor");
    double h=0;
    require(nyc_world_actor_ground(w.get(),finish.x,finish.z,&h)==2,"retire lost active support");
    remove(w.get(),to);
    return {distance,maxJump,first+second};
}
// Same observer, nine-cell footprint and fixed timestep as the primary
// renderer's first-person surface review. Unlike short seam probes, this
// must travel continuously through a block on the original city axes.
void walkPrimaryDistrict(const std::filesystem::path& root){
    auto world=worldAt({5,50});
    for(int x=-1;x<=1;++x)for(int z=-1;z<=1;++z)
        install(world.get(),load(root,{x,z}));
    auto* w=world.get();
    nyc_world_reset_walk(w,0);
    double start=0;
    require(nyc_world_actor_ground(w,5,50,&start)==2&&nyc_world_probe_drive(w,5,50).ready,
            "primary spawn not supported");
    double last=start,largest=0;
    for(int frame=0;frame<1050;++frame){
        nyc_world_walk_step(w,0,-1,1.0/60);
        const auto p=nyc_world_stats(w);
        const auto walk=nyc_world_walk_stats(w);
        double y=0;
        require(nyc_world_actor_ground(w,p.x,p.z,&y)==2&&walk.ready&&
                std::abs(walk.groundY-y)<0.001,"primary observer support mismatch");
        largest=std::max(largest,std::abs(y-last));
        last=y;
    }
    const auto p=nyc_world_stats(w);
    require(std::abs(p.x-5)<0.01&&p.z < -20&&start-last>1&&largest<=0.350001,
            "primary walk distance, relief or step");
    std::cout<<"PRIMARY WALK PASS distance="<<50-p.z<<" startY="<<start<<" endY="<<last
             <<" maxStep="<<largest<<"\n";
}
// Run both grades with the original obstacles installed. A successful
// center-height probe alone is not evidence of four-wheel support.
void drivePrimaryDistrict(const std::filesystem::path& root, bool uphill){
    const double z=uphill?-22.0:50.0;
    auto world=worldAt({5,z});
    auto* w=world.get();
    for(int x=-1;x<=1;++x)for(int cellZ=-1;cellZ<=1;++cellZ)
        install(w,load(root,{x,cellZ}));
    nyc_world_reset_drive(w,uphill?std::acos(-1.0):0.0);
    double first=0,last=0,peak=0;
    for(int i=0;i<1200;++i){
        nyc_world_drive_surface(w,0,.35,0,0,0,1.0/60);
        const auto d=nyc_world_drive_stats(w);
        const auto body=nyc_world_drive_dynamics(w);
        const auto p=nyc_world_stats(w);
        require(d.ready&&d.blocked==NYC_DRIVE_CLEAR&&body.contacts==15,
                "primary sedan missing wheel contact or blocked");
        require(std::isfinite(d.groundY)&&std::isfinite(body.heave)&&
                std::isfinite(body.pitch)&&std::isfinite(body.roll),"primary sedan nonfinite");
        if(i==0)first=d.groundY;
        else peak=std::max(peak,std::abs(d.groundY-last));
        last=d.groundY;
        const double distance=(uphill?1:-1)*(p.z-z);
        if(distance<72)continue;
        require(std::abs(p.x-5)<0.01&&(uphill?last-first:first-last)>1&&peak<.02,
                "primary sedan grade continuity");
        std::cout<<"PRIMARY SEDAN PASS uphill="<<uphill<<" distance="<<distance
                 <<" fourWheelTicks="<<i+1<<" maxTickDelta="<<peak<<"\n";
        return;
    }
    throw std::runtime_error("primary sedan failed to traverse block");
}
// Stress the same real surveyed block used by the first-person review.
// No teleport between legs: observer, walking clock, support and obstacles
// remain live while isolated map nodes are prepared, transferred and retired.
std::set<Key> halo(Key center){
    std::set<Key> out;
    for(int x=-1;x<=1;++x)for(int z=-1;z<=1;++z)
        out.insert({center.first+x,center.second+z});
    return out;
}
uint64_t cellCapacity(NYCWorld* w,Key key){
    const auto r=nyc_world_physics_memory(w,key.first,key.second);
    require(r.present&&r.groundCount>0,"streaming capacity receipt");
    return r.groundBytes+r.binBytes+r.obstacleBytes+r.airBytes+r.cellBytes;
}
uint64_t capacityOf(NYCWorld* w,const std::set<Key>& ids){
    uint64_t total=0;
    for(auto key:ids)total+=cellCapacity(w,key);
    return total;
}
std::vector<Key> difference(const std::set<Key>& a,const std::set<Key>& b){
    std::vector<Key> out;
    std::set_difference(a.begin(),a.end(),b.begin(),b.end(),std::back_inserter(out));
    return out;
}
Key observerCell(NYCWorld* w){
    const auto p=nyc_world_stats(w);
    return {int(std::floor(p.x/64)),int(std::floor(p.z/64))};
}
void stressPrimaryTransfers(const std::filesystem::path& root){
    constexpr int legs=6;
    constexpr uint64_t limit=128ull*1024*1024;
    const Key north{0,0},south{0,-1};
    auto live=worldAt({5,50});
    auto* w=live.get();
    auto center=north;
    auto resident=halo(center);
    const auto northern=resident,southern=halo(south);
    std::set<Key> unionCells=northern;
    unionCells.insert(southern.begin(),southern.end());
    for(auto key:resident)install(w,load(root,key));
    const auto initialCapacity=capacityOf(w,resident);
    auto peak=initialCapacity;
    nyc_world_reset_walk(w,0);
    unsigned transfers=0,retirements=0,ticks=0;
    double distance=0,maxStep=0,previousHeight=0;
    require(nyc_world_actor_ground(w,5,50,&previousHeight)==2,"streaming spawn ground");
    std::map<Key,uint64_t> stableCapacity;
    for(auto key:resident)stableCapacity[key]=cellCapacity(w,key);

    for(int leg=0;leg<legs;++leg){
        const bool outbound=leg%2==0;
        const auto target=outbound?south:north;
        const auto next=halo(target);
        const auto incoming=difference(next,resident),outgoing=difference(resident,next);
        require(incoming.size()==3&&outgoing.size()==3,"streaming delta cardinal");
        const double endZ=outbound?-22:50;
        const double dz=outbound?-1:1;
        World staging(nullptr,nyc_world_destroy);
        bool switched=false,finished=false;
        uint64_t stagedCapacity=0;
        for(int frame=0;frame<1800;++frame){
            auto before=nyc_world_stats(w);
            if(!staging&&!switched&&std::abs(before.z)<=12){
                // Worker simulation uses a distinct world. Check the live
                // receipt is unchanged while the entering cells are built.
                const auto oldCapacity=capacityOf(w,resident);
                staging=worldAt({0,0});
                for(auto key:incoming){
                    const auto measured=install(staging.get(),load(root,key));
                    stagedCapacity+=measured;
                    require(!nyc_world_physics_memory(w,key.first,key.second).present,"staged leak");
                    if(stableCapacity.contains(key))
                        require(stableCapacity.at(key)==measured,"staged capacity drift");
                    else stableCapacity[key]=measured;
                }
                require(oldCapacity==capacityOf(w,resident),"worker mutated live residency");
                peak=std::max(peak,oldCapacity+stagedCapacity);
                require(peak<=limit,"native overlap capacity");
                // Rejected multi-key transfer must not consume any node.
                const int32_t bad[]={incoming[0].first,incoming[0].second,center.first,center.second};
                require(!nyc_world_transfer_surveyed_cells(w,staging.get(),bad,2),"invalid transfer admitted");
                require(!nyc_world_physics_memory(w,incoming[0].first,incoming[0].second).present&&
                        cellCapacity(staging.get(),incoming[0])==stableCapacity.at(incoming[0]),
                        "failed transfer mutated either world");
            }
            nyc_world_walk_step(w,0,dz,1.0/60);
            ++ticks;
            auto after=nyc_world_stats(w);
            double height=0;
            require(nyc_world_actor_ground(w,after.x,after.z,&height)==2&&
                    nyc_world_walk_stats(w).ready,"streaming actor support");
            maxStep=std::max(maxStep,std::abs(height-previousHeight));
            previousHeight=height;
            distance+=std::hypot(after.x-before.x,after.z-before.z);
            require(std::abs(after.x-5)<.01&&maxStep<=.350001,"streaming path drift or step");
            if(!switched&&observerCell(w)==target){
                require(bool(staging),"crossing before isolated prepare");
                std::vector<int32_t> coords;
                for(auto key:incoming){coords.push_back(key.first);coords.push_back(key.second);}
                require(nyc_world_transfer_surveyed_cells(w,staging.get(),coords.data(),uint32_t(incoming.size())),
                        "surveyed halo transfer");
                for(auto key:incoming){
                    require(!nyc_world_physics_memory(staging.get(),key.first,key.second).present,
                            "staging node not consumed");
                    require(cellCapacity(w,key)==stableCapacity.at(key),"transfer capacity changed");
                }
                for(auto key:outgoing){
                    nyc_world_remove_physics_cell(w,key.first,key.second);
                    require(!nyc_world_physics_memory(w,key.first,key.second).present,"retired node leaked");
                }
                transfers+=unsigned(incoming.size());retirements+=unsigned(outgoing.size());
                staging.reset();resident=next;center=target;switched=true;
                for(auto key:unionCells){
                    const bool present=nyc_world_physics_memory(w,key.first,key.second).present!=0;
                    require(present==resident.contains(key),"committed halo census");
                }
                double post=0;
                require(nyc_world_actor_ground(w,after.x,after.z,&post)==2&&
                        std::abs(post-height)<.000001,"publication ground discontinuity");
                peak=std::max(peak,capacityOf(w,resident));
            }
            if((outbound&&after.z<=endZ)||(!outbound&&after.z>=endZ)){
                require(switched&&center==target&&observerCell(w)==target,"leg did not commit");
                finished=true;break;
            }
        }
        require(finished,"streaming route timeout");
        std::cout<<"PRIMARY STREAM LEG "<<leg+1<<" center="<<center.first<<","<<center.second
                 <<" resident=9 nativeBytes="<<capacityOf(w,resident)<<" transferred="<<transfers
                 <<" retired="<<retirements<<"\n";
    }
    require(center==north&&resident==northern&&transfers==18&&retirements==18,
            "round-trip publication census");
    require(capacityOf(w,resident)==initialCapacity&&distance>=431.9,"round-trip memory or distance");
    std::cout<<"PRIMARY STREAM ROUNDTRIP PASS legs="<<legs<<" meters="<<distance
             <<" ticks="<<ticks<<" transferred="<<transfers<<" retired="<<retirements
             <<" maxStep="<<maxStep<<" peakNativeOverlap="<<peak
             <<" initialNative="<<initialCapacity<<" finalNative="<<capacityOf(w,resident)<<"\n";
}

size_t largestComponent(const std::map<Key,std::set<Key>>& graph){
    std::set<Key> visited;size_t largest=0;
    for(const auto& [k,neighbors]:graph){
        (void)neighbors;
        if(visited.contains(k))continue;
        std::queue<Key> pending;pending.push(k);visited.insert(k);
        size_t count=0;
        while(!pending.empty()){
            auto id=pending.front();pending.pop();++count;
            for(auto next:graph.at(id))if(visited.insert(next).second)pending.push(next);
        }
        largest=std::max(largest,count);
    }
    return largest;
}
}

int main(int argc,char**argv){
    try{
        require(argc==2,"complete resource root");
        const std::filesystem::path root=argv[1];
        walkPrimaryDistrict(root);
        stressPrimaryTransfers(root);
        drivePrimaryDistrict(root,false);
        drivePrimaryDistrict(root,true);
        std::map<Key,std::set<Key>> graph;
        for(int x=-4;x<=4;x++)for(int z=-4;z<=4;z++)graph[{x,z}]={};
        int tested=0,supported=0,held=0,walks=0;
        int pedestrianRecovered=0,pedestrianHeld=0;
        double distance=0,maxJump=0;
        uint64_t peak=0;
        for(int x=-4;x<=4;x++)for(int z=-4;z<=4;z++){
            Key a{x,z};
            for(Key b:{Key{x+1,z},Key{x,z+1}}){
                if(!graph.contains(b))continue;
                ++tested;
                const auto e=edge(a,b);
                auto first=load(root,a),second=load(root,b);
                auto w=worldAt(e.point(0,32));
                install(w.get(),first);install(w.get(),second);
                const auto scanResult=scan(w.get(),e);
                if(!scanResult.supported){
                    const auto pedestrian=scan(w.get(),e,true);
                    if(pedestrian.supported){
                        // A sampled corridor is not a crossing receipt.
                        // Require both actual walking legs with missing-cell
                        // stops and retirement checks before counting it.
                        try{
                            (void)cross(e,pedestrian.best,first,second,1);
                            (void)cross(e,pedestrian.best,second,first,-1);
                            ++pedestrianRecovered;
                            std::cout<<"PEDESTRIAN SEAM "<<x<<" "<<z<<" "<<b.first<<" "<<b.second
                                     <<" PASS samples="<<pedestrian.supported<<" actualWalks=2\n";
                        }catch(const std::runtime_error& err){
                            ++pedestrianHeld;
                            std::cout<<"PEDESTRIAN SEAM REVIEW actual walk: "<<err.what()<<"\n";
                        }
                    }else{
                        ++pedestrianHeld;
                        std::cout<<"PEDESTRIAN SEAM "<<x<<" "<<z<<" "<<b.first<<" "<<b.second
                                 <<" REVIEW blocked="<<pedestrian.blocked<<" missing="<<pedestrian.missing<<"\n";
                    }
                }
                w.reset();
                if(!scanResult.supported){
                    ++held;
                    std::cout<<"SEAM "<<x<<" "<<z<<" "<<b.first<<" "<<b.second
                             <<" REVIEW no sampled continuous clear corridor; blocked="<<scanResult.blocked
                             <<" missing="<<scanResult.missing<<"\n";
                    continue;
                }
                auto forward=cross(e,scanResult.best,first,second,1);
                auto reverse=cross(e,scanResult.best,second,first,-1);
                ++supported;walks+=2;
                graph[a].insert(b);graph[b].insert(a);
                peak=std::max({peak,forward.peak,reverse.peak});
                distance+=forward.distance+reverse.distance;
                maxJump=std::max({maxJump,forward.deltaHeight,reverse.deltaHeight});
                std::cout<<"SEAM "<<x<<" "<<z<<" "<<b.first<<" "<<b.second
                         <<" PASS samples="<<scanResult.supported<<" maxSampleJump="<<scanResult.maxJump
                         <<" walkBothDirections=2 missingCellStop=2\n";
            }
        }
        require(tested==144&&supported+held==144&&supported>0&&walks==supported*2,"seam coverage");
        std::cout<<"V15 frozen equivalent native seam acceptance edges="<<tested<<" crossedEdges="<<supported
                 <<" reviewEdges="<<held<<" actualWalks="<<walks<<" missingCellStops="<<walks
                 <<" meters="<<distance<<" largestLocalSeamComponent="<<largestComponent(graph)
                 <<" maxStepHeight="<<maxJump<<" peakTwoCellNativeCapacity="<<peak<<" PASS\n";
        require(pedestrianRecovered+pedestrianHeld==held,"pedestrian review census");
        std::cout<<"V15 pedestrian-only seam review recovered="<<pedestrianRecovered
                 <<" stillHeld="<<pedestrianHeld<<" totalWalkQualified="<<supported+pedestrianRecovered
                 <<" PASS\n";
        std::cout<<"RECEIPT LIMIT: clear local seam corridors do not prove complete intra-cell navigation, full NYC coverage or device render performance.\n";
        return 0;
    }catch(const std::exception& error){
        std::cerr<<"V15 seam acceptance FAIL "<<error.what()<<"\n";
        return 1;
    }
}
