#include "../../Engine/Native/Interop/NYCNativeCore.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <iterator>
#include <map>
#include <memory>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
using Key=std::pair<int,int>;
using World=std::unique_ptr<NYCWorld,decltype(&nyc_world_destroy)>;
struct Vertex {float x,y,z;};
struct Face {uint32_t a,b,c;};
struct Mesh {
    Key key;
    std::vector<Vertex> vertices;
    std::vector<Face> faces;
    std::vector<NYCGroundTriangle> contact;
};
void require(bool ok,const char* message){if(!ok)throw std::runtime_error(message);}
bool old(Key k){return k.first>=-4&&k.first<=4&&k.second>=-4&&k.second<=4;}
template<class T> T get(std::ifstream& in){
    T v{};require(bool(in.read(reinterpret_cast<char*>(&v),sizeof(v))),"mesh header extent");
    return v;
}
template<class T> void read(std::ifstream& in,std::vector<T>& values){
    require(bool(in.read(reinterpret_cast<char*>(values.data()),std::streamsize(values.size()*sizeof(T)))),"mesh payload extent");
}
Mesh load(const std::filesystem::path& root,Key key){
    const auto name=std::to_string(key.first)+"_"+std::to_string(key.second)+".adp";
    std::ifstream in(root/name,std::ios::binary);
    const auto magic=get<std::array<char,8>>(in);
    require(std::string(magic.data(),8)=="NYCADP01","mesh magic");
    require(get<int32_t>(in)==key.first&&get<int32_t>(in)==key.second,"mesh identity");
    const auto n=get<uint32_t>(in),m=get<uint32_t>(in);
    require(n>0&&n<=393216&&m>0&&m<=131072,"mesh count");
    Mesh out{key,std::vector<Vertex>(n),std::vector<Face>(m),{}};
    static_assert(sizeof(Vertex)==12&&sizeof(Face)==12&&sizeof(NYCGroundTriangle)==36);
    read(in,out.vertices);read(in,out.faces);
    require(in.peek()==std::ifstream::traits_type::eof(),"mesh trailing bytes");
    for(auto& v:out.vertices){
        require(std::isfinite(v.x)&&std::isfinite(v.y)&&std::isfinite(v.z)&&
                v.x>=0&&v.x<=64&&v.z>=0&&v.z<=64&&std::abs(v.y)<=10000,"mesh vertex bounds");
        v.x+=float(key.first*64);v.z+=float(key.second*64);
    }
    out.contact.reserve(m);
    for(const auto f:out.faces){
        require(f.a<n&&f.b<n&&f.c<n,"mesh index");
        const auto a=out.vertices[f.a],b=out.vertices[f.b],c=out.vertices[f.c];
        const double det=double(b.x-a.x)*(c.z-a.z)-double(b.z-a.z)*(c.x-a.x);
        require(det<0,"mesh winding");
        out.contact.push_back({a.x,a.y,a.z,b.x,b.y,b.z,c.x,c.y,c.z});
    }
    return out;
}
uint64_t install(NYCWorld* w,const Mesh& mesh){
    const auto [x,z]=mesh.key;
    require(nyc_world_set_complete_physics_cell(w,x,z,nullptr,0,mesh.contact.data(),
            uint32_t(mesh.contact.size()),nullptr,0,1)!=0,"native surveyed admission");
    const auto m=nyc_world_physics_memory(w,x,z);
    require(m.present&&m.groundCount==mesh.contact.size(),"native cell receipt");
    return m.groundBytes+m.binBytes+m.obstacleBytes+m.airBytes+m.cellBytes;
}
double ground(NYCWorld* w,double x,double z){
    double y=0;
    require(nyc_world_actor_ground(w,x,z,&y)==2&&std::isfinite(y),"native ground support");
    return y;
}
double centroidChecks(NYCWorld* w,const Mesh& mesh,uint64_t& probes){
    double error=0;
    // Probe a deterministic bounded subset including the final face.
    const size_t stride=std::max<size_t>(1,mesh.contact.size()/512);
    for(size_t i=0;i<mesh.contact.size();i+=stride){
        const auto& t=mesh.contact[i];
        const double x=(double(t.ax)+t.bx+t.cx)/3,z=(double(t.az)+t.bz+t.cz)/3;
        const double y=(double(t.ay)+t.by+t.cy)/3;
        const auto actual=ground(w,x,z);
        error=std::max(error,std::abs(actual-y));++probes;
    }
    require(error<.0001,"native centroid interpolation");
    return error;
}
std::map<float,float> boundary(const Mesh& m,int axis,bool high){
    std::map<float,float> points;
    const float edge=float((axis==0?m.key.first:m.key.second)*64+(high?64:0));
    for(const auto v:m.vertices){
        if((axis==0?v.x:v.z)!=edge)continue;
        const auto [it,inserted]=points.emplace(axis==0?v.z:v.x,v.y);
        require(inserted||it->second==v.y,"boundary duplicate height");
    }
    require(points.size()>=2,"boundary endpoints");
    return points;
}
}
int main(int argc,char** argv){
    try{
        require(argc==2,"expanded mesh root");
        const std::filesystem::path root=argv[1];
        std::set<Key> keys;
        for(const auto& entry:std::filesystem::directory_iterator(root)){
            if(entry.path().extension()!=".adp")continue;
            const auto name=entry.path().stem().string();
            const auto split=name.find('_');
            require(split!=std::string::npos,"tile name");
            const Key k{std::stoi(name.substr(0,split)),std::stoi(name.substr(split+1))};
            require(k.first>=-8&&k.first<=7&&k.second>=-8&&k.second<=7&&keys.insert(k).second,"tile census");
        }
        require(keys.size()>=81&&keys.size()<=256,"expanded cell count");
        for(int x=-4;x<=4;++x)for(int z=-4;z<=4;++z)require(keys.contains({x,z}),"original cell missing");
        uint64_t probes=0,seamProbes=0,peak=0;
        unsigned newCells=0,seams=0,inheritedSeams=0;
        double maximumError=0,maximumSeamError=0;
        for(auto key:keys){
            if(!old(key)){
                const auto mesh=load(root,key);
                World w(nyc_world_create(),nyc_world_destroy);require(bool(w),"world allocation");
                peak=std::max(peak,install(w.get(),mesh));
                maximumError=std::max(maximumError,centroidChecks(w.get(),mesh,probes));
                nyc_world_remove_physics_cell(w.get(),key.first,key.second);
                require(!nyc_world_physics_memory(w.get(),key.first,key.second).present,"retirement");
                ++newCells;
            }
            for(int axis=0;axis<2;++axis){
                Key next{key.first+(axis==0),key.second+(axis==1)};
                if(!keys.contains(next)||(old(key)&&old(next)))continue;
                auto a=load(root,key),b=load(root,next);
                const auto edge=boundary(a,axis,true);
                require(edge==boundary(b,axis,false),"native seam source parity");
                World w(nyc_world_create(),nyc_world_destroy);require(bool(w),"world allocation");
                const auto bytes=install(w.get(),a)+install(w.get(),b);
                peak=std::max(peak,bytes);
                const double at=(axis==0?next.first:next.second)*64.0;
                for(auto it=edge.begin();it!=edge.end();++it){
                    // Exact seam points and midpoint interpolation query
                    // the native engine's actual cell ownership rule.
                    const auto verify=[&](double tangent,double expected){
                        const double x=axis==0?at:tangent,z=axis==0?tangent:at;
                        const double y=ground(w.get(),x,z);
                        maximumSeamError=std::max(maximumSeamError,std::abs(y-expected));
                        ++seamProbes;
                    };
                    const auto following=std::next(it);
                    if(following==edge.end())break; // far corner belongs to a third cell
                    verify(it->first,it->second);
                    verify((double(it->first)+following->first)/2,
                           (double(it->second)+following->second)/2);
                }
                require(maximumSeamError<.0001,"native seam interpolation");
                ++seams;inheritedSeams+=old(key)!=old(next);
            }
        }
        require(newCells==keys.size()-81&&peak<=128ull*1024*1024,"native capacity census");
        std::cout<<"PRIMARY EXTENSION NATIVE PASS newCells="<<newCells<<" seams="<<seams
                 <<" inheritedSeams="<<inheritedSeams<<" centroidProbes="<<probes
                 <<" seamProbes="<<seamProbes<<" maxCentroidError="<<maximumError
                 <<" maxSeamError="<<maximumSeamError<<" peakTwoCellNative="<<peak<<"\n";
        return 0;
    }catch(const std::exception& e){
        std::cerr<<"PRIMARY EXTENSION NATIVE FAIL "<<e.what()<<"\n";return 1;
    }
}
