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

void continuousRoundtrip(const std::filesystem::path& root){
    // The original measured route is reused on the second expanded
    // revision, not inferred from its predecessor's contact hashes.
    stressPrimaryTransfers(root);
}
void seams(const std::filesystem::path& root){
    Census c;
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
            w.reset();
            if(!scanResult.supported){
                ++c.held;
                std::cout<<"EXPANDED SEAM REVIEW "<<a.first<<","<<a.second<<" -> "<<b.first<<","<<b.second
                         <<" sampledBlocked="<<scanResult.blocked<<" sampledMissing="<<scanResult.missing<<"\n";
                continue;
            }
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
