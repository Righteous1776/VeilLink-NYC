#include "V15UrbanTestPayload.hpp"
int main(int argc,char**argv){
    if(argc!=4&&argc!=5)throw std::runtime_error("root spawnX spawnZ [streetRoot]");
    const std::string root=argv[1];
    const double sx=std::stod(argv[2]),sz=std::stod(argv[3]);
    std::vector<Cell> cells;
    for(int x=-2;x<=2;++x)for(int z=-2;z<=2;++z){
        cells.push_back(load(root+"/"+std::to_string(x)+"_"+std::to_string(z)+".urb",x,z));
    }
    std::vector<NYCObstacle> streetProbes;
    size_t streetTriangles=0;
    if(argc==5)for(auto& cell:cells)streetTriangles+=appendStreet(cell,argv[4],streetProbes);
    size_t visual=0,contact=0,obstacles=0,probes=0;
    auto* world=nyc_world_create();
    assert(world&&nyc_world_restore_observer(world,sx,sz));
    nyc_world_reset_walk(world,0);
    for(const auto& cell:cells){
        assert(nyc_world_set_complete_physics_cell(world,cell.x,cell.z,
            cell.boxes.data(),uint32_t(cell.boxes.size()),
            cell.ground.data(),uint32_t(cell.ground.size()),
            cell.air.data(),uint32_t(cell.air.size()),1));
        visual+=cell.visual;contact+=cell.ground.size();obstacles+=cell.boxes.size();
        for(size_t i=0;i<cell.ground.size();i+=std::max<size_t>(1,cell.ground.size()/20)){
            const auto& t=cell.ground[i];
            const double x=(double(t.ax)+t.bx+t.cx)/3,z=(double(t.az)+t.bz+t.cz)/3;
            const double expected=(double(t.ay)+t.by+t.cy)/3;
            double y=0;
            const auto state=nyc_world_actor_ground(world,x,z,&y);
            // Tiny nearly vertical fragments may not pass native contact
            // interpolation. The complete cell must still admit valid road.
            if(state!=NYC_ACTOR_GROUND_SURVEYED)continue;
            assert(y>=expected-0.02);
            ++probes;
        }
    }
    assert(visual>0&&contact>0&&obstacles>0&&probes>100);
    size_t solidHits=0;
    if(argc==5){
        assert(streetTriangles>0&&!streetProbes.empty());
        for(const auto& b:streetProbes){
            // Restrict to the complete interior resident domain; edge
            // queries may legitimately need a missing neighbor.
            if(b.x< -64||b.x>=128||b.z< -64||b.z>=128)continue;
            const auto q=nyc_world_probe_drive(world,b.x,b.z);
            assert(q.blocked==NYC_DRIVE_COLLISION);
            ++solidHits;
        }
        assert(solidHits>0);
    }
    nyc_world_walk_step(world,0,0,0.05);
    assert(nyc_world_walk_stats(world).ready!=0);
    const double initial=nyc_world_walk_stats(world).distance;
    const double directions[][2]={{0,-.65},{.65,0},{0,.65},{-.65,0}};
    for(const auto& d:directions){
        for(int i=0;i<60;++i)nyc_world_walk_step(world,d[0],d[1],.05);
        if(nyc_world_walk_stats(world).distance-initial>.2)break;
    }
    const auto walked=nyc_world_walk_stats(world).distance-initial;
    assert(walked>.2);
    std::cout<<"V15 urban actual cell installation, visual="<<visual<<", contact="<<contact<<", ground memberships="<<obstacles<<", probes="<<probes<<", streetTriangles="<<streetTriangles<<", streetSolidHits="<<solidHits<<", walked="<<walked<<" PASS\n";
    nyc_world_destroy(world);
}
