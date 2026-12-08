#include "V15UrbanTestPayload.hpp"
#include <map>
#include <set>
#include <memory>

using Key=std::pair<int,int>;
using World=std::unique_ptr<NYCWorld,decltype(&nyc_world_destroy)>;

struct Loaded{
    Cell cell;
    std::vector<NYCObstacle> street;
    size_t streetTriangles=0;
};
Loaded loadCell(const std::string& urban,const std::string& street,Key key){
    const auto [x,z]=key;
    Loaded r{load(urban+"/"+std::to_string(x)+"_"+std::to_string(z)+".urb",x,z),{},0};
    r.streetTriangles=appendStreet(r.cell,street,r.street);
    return r;
}
void admit(NYCWorld* w,const Cell& c){
    assert(nyc_world_set_complete_physics_cell(w,c.x,c.z,c.boxes.data(),uint32_t(c.boxes.size()),
        c.ground.data(),uint32_t(c.ground.size()),c.air.data(),uint32_t(c.air.size()),1));
}
std::set<Key> halo(Key center){
    std::set<Key> result;
    for(int x=center.first-1;x<=center.first+1;++x)
        for(int z=center.second-1;z<=center.second+1;++z){
            assert(x>=-4&&x<=4&&z>=-4&&z<=4);
            result.emplace(x,z);
        }
    return result;
}
struct Stats{
    size_t unique=0,visual=0,contact=0,streetTriangles=0,installs=0,evictions=0,probes=0,solidHits=0,peak=0;
};
struct Resident{
    std::map<Key,Loaded> cells;
    std::set<Key> visited;
    Stats stats;
    void move(NYCWorld* w,Key center,const std::string& urban,const std::string& street){
        const auto demand=halo(center);
        for(auto it=cells.begin();it!=cells.end();){
            if(demand.contains(it->first)){++it;continue;}
            const auto [x,z]=it->first;
            nyc_world_remove_physics_cell(w,x,z);
            double y=0;
            assert(nyc_world_actor_ground(w,x*64+32,z*64+32,&y)==NYC_ACTOR_GROUND_UNKNOWN);
            it=cells.erase(it);
            ++stats.evictions;
        }
        for(const auto& key:demand){
            if(cells.contains(key))continue;
            auto c=loadCell(urban,street,key);
            admit(w,c.cell);
            ++stats.installs;
            if(visited.insert(key).second){
                ++stats.unique;
                stats.visual+=c.cell.visual;
                stats.contact+=c.cell.ground.size();
                stats.streetTriangles+=c.streetTriangles;
            }
            cells.emplace(key,std::move(c));
        }
        assert(cells.size()==9);
        stats.peak=std::max(stats.peak,cells.size());
        const auto& c=cells.at(center);
        for(size_t i=0;i<c.cell.ground.size();i+=std::max<size_t>(1,c.cell.ground.size()/32)){
            const auto& t=c.cell.ground[i];
            const double x=(double(t.ax)+t.bx+t.cx)/3,z=(double(t.az)+t.bz+t.cz)/3;
            const double expected=(double(t.ay)+t.by+t.cy)/3;
            double y=0;
            if(nyc_world_actor_ground(w,x,z,&y)==NYC_ACTOR_GROUND_SURVEYED){
                assert(y>=expected-.02);
                ++stats.probes;
            }
        }
        for(const auto& b:c.street){
            if(b.x<center.first*64||b.x>=(center.first+1)*64||
               b.z<center.second*64||b.z>=(center.second+1)*64)continue;
            const auto q=nyc_world_probe_drive(w,b.x,b.z);
            assert(q.blocked==NYC_DRIVE_COLLISION);
            ++stats.solidHits;
        }
    }
};
int main(int argc,char**argv){
    if(argc!=5)throw std::runtime_error("urban street spawnX spawnZ");
    const std::string urban=argv[1],street=argv[2];
    const double x=std::stod(argv[3]),z=std::stod(argv[4]);
    World world(nyc_world_create(),nyc_world_destroy);
    assert(world&&nyc_world_restore_observer(world.get(),x,z));
    nyc_world_reset_walk(world.get(),0);
    Resident resident;
    for(int j=-3;j<=3;++j){
        for(int i=-3;i<=3;++i){
            const int k=(j+3)%2==0?i:-i;
            resident.move(world.get(),{k,j},urban,street);
        }
    }
    resident.move(world.get(),{0,0},urban,street);
    assert(resident.stats.unique==81&&resident.stats.peak==9&&resident.stats.evictions>0&&resident.stats.probes>500&&resident.stats.solidHits>0);
    nyc_world_walk_step(world.get(),0,0,.05);
    assert(nyc_world_walk_stats(world.get()).ready);
    const double distance=nyc_world_walk_stats(world.get()).distance;
    for(const auto& d:std::vector<std::pair<double,double>>{{0,-.65},{.65,0},{0,.65},{-.65,0}}){
        for(int i=0;i<60;++i)nyc_world_walk_step(world.get(),d.first,d.second,.05);
        if(nyc_world_walk_stats(world.get()).distance-distance>.2)break;
    }
    const auto walked=nyc_world_walk_stats(world.get()).distance-distance;
    assert(walked>.2);
    const auto& s=resident.stats;
    std::cout<<"V15 expanded rolling native halo cells="<<s.unique<<" visual="<<s.visual<<" contact="<<s.contact
        <<" streetTriangles="<<s.streetTriangles<<" installs="<<s.installs<<" evictions="<<s.evictions
        <<" peak="<<s.peak<<" probes="<<s.probes<<" solidHits="<<s.solidHits<<" walked="<<walked<<" PASS\n";
}
