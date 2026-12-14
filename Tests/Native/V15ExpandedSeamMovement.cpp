// Reuse the exact frozen fixture parser, seam scanner and physical walk
// protocol. A distinct entry point tests the 110-cell second revision.
#define main nyc_frozen_seam_entry
#include "V15FrozenSeamMovement.cpp"
#undef main
#include <iomanip>

namespace {
bool original(Key k){return k.first>=-4&&k.first<=4&&k.second>=-4&&k.second<=4;}
struct Census{
    unsigned edges=0,qualified=0,held=0,actualWalks=0,outerEdges=0,outerQualified=0;
    unsigned oldEdges=0,oldQualified=0,inheritedEdges=0,inheritedQualified=0;
    double meters=0,maximumStep=0;
    uint64_t peak=0;
    void record(const WalkResult& r){meters+=r.distance;maximumStep=std::max(maximumStep,r.deltaHeight);peak=std::max(peak,r.peak);++actualWalks;}
};

// Independently explain a blocked probe using the original oriented
// foundation boxes and read-only surveyed contact query. No collider is
// removed and no clearance or traversal rule is changed.
struct Cause{
    unsigned samples=0,collision=0,contactMissing=0,clear=0,waiting=0;
    unsigned collisionWithContact=0,collisionWithoutContact=0;
    unsigned analyticMismatch=0,fullySupportedRows=0,fullyClearRows=0;
    unsigned boxBlockedRows=0,missingOnlyRows=0,mixedRows=0;
    unsigned narrowRows=0;
};
bool intersectsBox(const NYCObstacle& b,Point p,double radius){
    const double dx=p.x-b.x,dz=p.z-b.z;
    const double cs=std::cos(b.yaw),sn=std::sin(b.yaw);
    const double lx=dx*cs-dz*sn,lz=dx*sn+dz*cs;
    const double ox=std::max(0.,std::abs(lx)-b.halfX);
    const double oz=std::max(0.,std::abs(lz)-b.halfZ);
    return ox*ox+oz*oz<radius*radius;
}
bool boxesAt(const Cell& a,const Cell& b,Point p,double radius){
    for(int x=int(std::floor((p.x-radius)/64));x<=int(std::floor((p.x+radius)/64));++x)
        for(int z=int(std::floor((p.z-radius)/64));z<=int(std::floor((p.z+radius)/64));++z){
            const Key key{x,z};
            const Cell* cell=key==a.id?&a:key==b.id?&b:nullptr;
            require(cell!=nullptr,"cause sampling outside resident pair");
            for(const auto& box:cell->boxes)if(intersectsBox(box,p,radius))return true;
        }
    return false;
}
Cause explain(NYCWorld* w,const Edge& e,const Cell& a,const Cell& b){
    Cause c;
    // Unlike scan(), never stop on the first blocked point. Independently
    // query support even where the obstacle check masks the ground result.
    for(double tangent=2;tangent<=62;tangent+=.5){
        bool missing=false,blocked=false,clear=true,pointClear=true;
        for(int i=0;i<=16;++i){
            const auto p=e.point(-2+double(i)*.25,tangent);
            const auto walk=nyc_world_probe_walk(w,p.x,p.z);
            double y=0;
            const bool supported=nyc_world_actor_ground(w,p.x,p.z,&y)==2&&std::isfinite(y);
            const bool analytic=boxesAt(a,b,p,.30);
            const bool collision=walk.blocked==NYC_DRIVE_COLLISION;
            if(analytic!=collision)++c.analyticMismatch;
            ++c.samples;
            if(!supported){++c.contactMissing;missing=true;}
            if(collision){
                ++c.collision;blocked=true;
                if(supported)++c.collisionWithContact;else ++c.collisionWithoutContact;
            }else if(walk.ready){
                ++c.clear;require(supported,"clear sample lacks surveyed contact");
            }else if(walk.blocked==NYC_DRIVE_WAITING){++c.waiting;}
            clear&=bool(walk.ready);
            // Center-only geometry is diagnostic of conservative footprint
            // expansion, never an alternative movement or collision rule.
            pointClear&=!boxesAt(a,b,p,0.000001);
        }
        c.fullySupportedRows+=!missing;
        c.fullyClearRows+=clear;
        c.boxBlockedRows+=blocked&&!missing;
        c.missingOnlyRows+=missing&&!blocked;
        c.mixedRows+=missing&&blocked;
        c.narrowRows+=pointClear&&blocked&&!missing;
    }
    require(c.samples==121*17&&c.analyticMismatch==0&&c.waiting==0,"independent collision cause parity");
    return c;
}

void continuousRoundtrip(const std::filesystem::path& root){
    // The original measured route is reused on the second expanded
    // revision, not inferred from its predecessor's contact hashes.
    stressPrimaryTransfers(root);
}
void seams(const std::filesystem::path& root){
    Census c;
    unsigned explained=0,boxOnly=0,mixed=0,groundOnly=0,contactRows=0,narrowRows=0;
    uint64_t causeSamples=0,collisionSamples=0,contactMissing=0;
    std::map<Key,std::set<Key>> graph;
    for(int x=-5;x<=5;++x)for(int z=-5;z<=4;++z)graph[{x,z}]={};
    for(const auto& [a,unused]:graph){
        (void)unused;
        for(Key b:{Key{a.first+1,a.second},Key{a.first,a.second+1}}){
            if(!graph.contains(b))continue;
            ++c.edges;
            const bool outer=!original(a)||!original(b),inherited=original(a)!=original(b);
            c.outerEdges+=outer;c.oldEdges+=!outer;c.inheritedEdges+=inherited;
            const auto e=edge(a,b);
            auto first=load(root,a),second=load(root,b);
            auto w=worldAt(e.point(0,32));
            install(w.get(),first);install(w.get(),second);
            const auto scanResult=scan(w.get(),e,true);
            if(!scanResult.supported){
                const auto cause=explain(w.get(),e,first,second);
                ++explained;causeSamples+=cause.samples;collisionSamples+=cause.collision;contactMissing+=cause.contactMissing;
                contactRows+=cause.fullySupportedRows;narrowRows+=cause.narrowRows;
                const char* category=cause.fullySupportedRows&&cause.fullyClearRows==0?"box-blocked-supported-rows":
                    cause.collision&&cause.contactMissing?"mixed-collision-and-contact":
                    cause.collision?"box-blocked":"contact-only";
                if(cause.fullySupportedRows&&cause.fullyClearRows==0)++boxOnly;
                else if(cause.collision&&cause.contactMissing)++mixed;
                else if(!cause.collision)++groundOnly;else ++boxOnly;
                std::cout<<"EXPANDED SEAM CAUSE "<<a.first<<","<<a.second<<" -> "<<b.first<<","<<b.second
                         <<" category="<<category<<" samples="<<cause.samples<<" collision="<<cause.collision
                         <<" contactMissing="<<cause.contactMissing<<" collisionWithContact="<<cause.collisionWithContact
                         <<" fullSupportRows="<<cause.fullySupportedRows<<" fullClearRows="<<cause.fullyClearRows
                         <<" narrowRows="<<cause.narrowRows<<" analyticMismatch="<<cause.analyticMismatch<<"\n";
                ++c.held;
                std::cout<<"EXPANDED SEAM REVIEW "<<a.first<<","<<a.second<<" -> "<<b.first<<","<<b.second
                         <<" sampledBlocked="<<scanResult.blocked<<" sampledMissing="<<scanResult.missing<<"\n";
                continue;
            }
            w.reset();
            // A single sampled path does not qualify a physical edge.
            // Both legs must stop at absent cells, cross after arrival,
            // preserve surveyed support and survive retirement.
            try{
                const auto f=cross(e,scanResult.best,first,second,1);
                const auto r=cross(e,scanResult.best,second,first,-1);
                c.record(f);c.record(r);
                ++c.qualified;c.outerQualified+=outer;c.oldQualified+=!outer;c.inheritedQualified+=inherited;
                graph[a].insert(b);graph[b].insert(a);
                std::cout<<"EXPANDED SEAM PASS "<<a.first<<","<<a.second<<" -> "<<b.first<<","<<b.second
                         <<" samples="<<scanResult.supported<<" step="<<std::max(f.deltaHeight,r.deltaHeight)<<"\n";
            }catch(const std::runtime_error& err){
                ++c.held;
                std::cout<<"EXPANDED SEAM REVIEW "<<a.first<<","<<a.second<<" -> "<<b.first<<","<<b.second
                         <<" actualWalk="<<err.what()<<"\n";
            }
        }
    }
    require(c.edges==199&&c.oldEdges==144&&c.outerEdges==55&&c.qualified+c.held==199&&
            c.actualWalks==2*c.qualified&&c.inheritedEdges>0,"expanded seam census");
    require(c.maximumStep<=.350001&&c.peak<=128ull*1024*1024,"expanded physical limits");
    std::cout<<std::setprecision(12)<<"EXPANDED WALK SEAM AUDIT PASS edges="<<c.edges
             <<" crossed="<<c.qualified<<" held="<<c.held<<" oldCrossed="<<c.oldQualified
             <<" outerEdges="<<c.outerEdges<<" outerCrossed="<<c.outerQualified
             <<" inheritedEdges="<<c.inheritedEdges<<" inheritedCrossed="<<c.inheritedQualified
             <<" actualWalks="<<c.actualWalks<<" meters="<<c.meters<<" maxStep="<<c.maximumStep
             <<" peakTwoCellNative="<<c.peak<<" largestLocalComponent="<<largestComponent(graph)<<"\n";
    require(explained<=c.held&&boxOnly+mixed+groundOnly==explained,"cause census");
    std::cout<<"EXPANDED SEAM CAUSE SUMMARY explained="<<explained<<" boxSupportedOrOnly="<<boxOnly
             <<" mixed="<<mixed<<" contactOnly="<<groundOnly<<" samples="<<causeSamples
             <<" collisionSamples="<<collisionSamples<<" contactMissingSamples="<<contactMissing
             <<" fullSupportRows="<<contactRows<<" narrowRows="<<narrowRows<<" analyticMismatch=0\n";
    std::cout<<"LIMIT: local physical crossings, not a continuous path between arbitrary seams or runtime qualification.\n";
}
}
int main(int argc,char** argv){
    try{
        require(argc==2,"expanded complete resource root");
        const std::filesystem::path root=argv[1];
        continuousRoundtrip(root);
        seams(root);
        return 0;
    }catch(const std::exception& err){
        std::cerr<<"EXPANDED WALK FAIL "<<err.what()<<"\n";return 1;
    }
}
