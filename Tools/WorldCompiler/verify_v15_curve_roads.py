"""Independent validation of original-classified road candidate and contact.

Reads exact source material and UV tables. Produces diagnostic road-only
contact payloads from verified visual vertices (excluding curb tops);
does not modify the approved urban world or activate the candidate.
"""
import argparse
from collections import Counter,defaultdict
import json
import math
from pathlib import Path
import struct
import numpy as np
import shapely
from shapely.strtree import STRtree
from v15_urban_sources import read_json,read_bytes,pack_rows,sha,STATIC_SHA
from v15_smooth_surface import stats

FAMILIES={"road-surface","sidewalk","curb","park-paving","park-lawn"}

def require(ok,label):
    if not ok:raise ValueError(label)

def payload(path,n,digest):
    return read_bytes(path,n,digest,16*1024*1024)

def projection(t):
    a=t[:,1]-t[:,0];b=t[:,2]-t[:,0]
    return a[:,2]*b[:,0]-a[:,0]*b[:,2]

class HeightIndex:
    def __init__(self,xyz):
        self.xyz=np.asarray(xyz,dtype=np.float64)
        self.shapes=shapely.polygons(self.xyz[:,:,[0,2]])
        self.tree=STRtree(self.shapes)
    def heights(self,xy):
        xy=np.asarray(xy,dtype=np.float64)
        result=np.full(len(xy),-np.inf)
        if not len(xy):return result
        pts=shapely.points(xy)
        a,b=self.tree.query(pts,predicate="intersects")
        if not len(a):return result
        t=self.xyz[b];p=xy[a]
        u=t[:,1]-t[:,0];v=t[:,2]-t[:,0]
        w=p-t[:,0,[0,2]]
        d=u[:,0]*v[:,2]-u[:,2]*v[:,0]
        k=(w[:,0]*v[:,2]-w[:,1]*v[:,0])/d
        l=(u[:,0]*w[:,1]-u[:,2]*w[:,0])/d
        y=t[:,0,1]+k*u[:,1]+l*v[:,1]
        np.maximum.at(result,a,y)
        return result

def adaptive_index(root,row):
    raw=payload(root/row["file"],row["bytes"],row["sha256"])
    magic,x,z,n,k=struct.unpack_from("<8siiII",raw)
    require((magic,x,z,n,k)==(b"NYCADP01",row["x"],row["z"],row["vertices"],row["triangles"]),"curve terrain header")
    v=np.frombuffer(raw,dtype="<f4",offset=24,count=n*3).reshape(n,3).astype(np.float64)
    t=np.frombuffer(raw,dtype="<u4",offset=24+n*12,count=k*3).reshape(k,3)
    require((t<n).all() and np.isfinite(v).all(),"curve terrain payload")
    v[:,0]+=x*64;v[:,2]+=z*64
    return HeightIndex(v[t])

def pages(root,row,table):
    n=row["triangles"]
    g=np.frombuffer(payload(root/f"{row['x']}_{row['z']}.tri",n*36,row["geometrySHA256"]),dtype="<f4").reshape(n,3,3)
    ids=np.empty(n,dtype="<u2")
    attrs=np.empty((n,3),dtype=np.dtype([("bits","<u4"),("u","<f4"),("v","<f4")]))
    cursor=0
    for i,p in enumerate(row["pages"]):
        k=p["triangles"];end=cursor+k
        require(p["page"]==i and p["firstTriangle"]==cursor and 0<k<=16000 and end<=n,"page span")
        m=np.frombuffer(payload(root/(p["stem"]+".metal"),k*48,p["geometrySHA256"]),dtype="<f4").reshape(k,3,4)
        mat=np.frombuffer(payload(root/(p["stem"]+".mat"),k*2,p["materialSHA256"]),dtype="<u2")
        a=np.frombuffer(payload(root/(p["stem"]+".uvn"),k*36,p["attributeSHA256"]),dtype=attrs.dtype).reshape(k,3)
        q=m[:,:,:3].copy();q[:,:,0]+=row["x"]*64;q[:,:,2]+=row["z"]*64
        require(np.array_equal(q,g[cursor:end]),"render/contact Float32 mismatch")
        require((mat<len(table)).all(),"material id")
        colors=np.array([t["legacyRGB"] for t in table])
        require((m[:,:,3]==colors[mat,None]).all(),"material color")
        require(np.isfinite(a["u"]).all() and np.isfinite(a["v"]).all() and ((a["bits"]&0x40000000)!=0).all(),"attribute finite/normal")
        ids[cursor:end]=mat;attrs[cursor:end]=a
        cursor=end
    require(cursor==n and np.isfinite(g).all(),"page coverage")
    return g,ids,attrs

def lane_points(world,tiles):
    graph=read_json(world/"actors.index.json")
    require(graph["schema"]=="nyc-native-actors.v2","actor source")
    result=defaultdict(list)
    points=[]
    for lane in graph["lanes"]:
        x,z,dx,dz,L=(lane[k] for k in ("x","z","dx","dz","length"))
        require(0<L<=10000 and abs(math.hypot(dx,dz)-1)<=1e-5,"lane geometry")
        if max(x,x+dx*L)<-256 or min(x,x+dx*L)>320 or max(z,z+dz*L)<-256 or min(z,z+dz*L)>320:continue
        # Equal 25 cm samples; both sides of a cell seam retain same lane ID.
        for i in range(int(L*4)+1):
            X,Z=x+i*.25*dx,z+i*.25*dz
            cell=math.floor(X/64),math.floor(Z/64)
            if cell in tiles:
                at=len(points);points.append((lane["id"],i,X,Z))
                result[cell].append(at)
    return points,result

def run(base,world,adaptive,root,out):
    manifest=read_json(root/"curve-roads.json")
    require(manifest["schema"]=="nyc-v15-curve-roads.v1" and manifest["status"]=="candidate-not-active","road manifest")
    require(manifest["sourcePilotSHA256"]==sha((base/"pilot.json").read_bytes()) and manifest["sourceUrbanSHA256"]==sha((base/"Urban/urban.json").read_bytes()) and manifest["sourceAdaptiveSHA256"]==sha((adaptive/"adaptive.json").read_bytes()),"road parents")
    si,raw=pack_rows(world,"world-static","nyc-native-static.v1",STATIC_SHA)
    proto=si["materialProtocol"]
    materials=read_bytes(world/"world-static.materials.bin",proto["bytes"],proto["sha256"])
    attr=si["attributeProtocol"]
    attributes=read_bytes(world/"world-static.attributes.bin",attr["bytes"],attr["sha256"])
    table=proto["materials"]
    require(sha(materials)==manifest["sourceMaterialSHA256"] and sha(attributes)==manifest["sourceAttributesSHA256"],"road original sidecar")
    require(read_json(root/"materials.json")==table,"road material table")
    source=np.frombuffer(raw,dtype="<f4").reshape(-1,3,4)
    mat=np.frombuffer(materials,dtype="<u2")
    srcattr=np.frombuffer(attributes,dtype=np.dtype([("bits","<u4"),("u","<f4"),("v","<f4")])).reshape(-1,3)
    family=np.array([t["family"] for t in table])
    cells={(r["x"],r["z"]):r for r in manifest["cells"]}
    authority=read_json(adaptive/"adaptive.json")
    source_bounded=authority["schema"]=="nyc-v15-road-ground-authority.v1"
    if source_bounded:
        require(manifest.get("sourceBoundedAuthority") is True and
                manifest["sourceRecoverySHA256"]==authority["sourceRecoverySHA256"] and
                manifest["sourceDisplacementLimit"]==authority["sourceDisplacementLimit"]==.12 and
                authority["exactSeams"]==144 and authority["maximumContinuousDisplacement"]<=.12,
                "road source-bounded authority")
    else:
        require(not manifest.get("sourceBoundedAuthority"),"road mismatched authority")
    refined={(r["x"],r["z"]):r for r in authority["cells"]}
    old_ground={(r["x"],r["z"]):r for r in read_json(base/"Ground/alignment-index.json")["tiles"]}
    world_rows={(r["x"],r["z"]):r for r in si["chunks"]}
    old_urban={(r["x"],r["z"]):r for r in read_json(base/"Urban/urban.json")["cells"]}
    require(len(cells)==81 and set(cells)==set(refined)==set(old_ground)==set(old_urban),"road cell coverage")
    visual_limit=manifest.get("visualTriangleLimit",131072)
    require(manifest["triangleLimit"]==131072 and visual_limit in (131072,262144),"road visual/contact policy")
    selected={k for k,r in cells.items() if r["status"]=="classified-candidate"}
    require(len(selected)==manifest["admittedCells"] and len(cells)-len(selected)==manifest["reviewCells"],"road admission counts")
    points,by_cell=lane_points(world,selected)
    prev=np.full(len(points),-np.inf)
    next_=np.full(len(points),-np.inf)
    out.mkdir(parents=True,exist_ok=False)
    contact_dir=out/"Contact";contact_dir.mkdir()
    rng=np.random.default_rng(15)
    triangle_count=source_count=probes=contact_count=0
    total_area=0.;max_y=0.;max_rel=0.;max_uv=0.;reports=[]
    for key,r in sorted(cells.items()):
        x,z=key
        require(r["sourceUrbanCellSHA256"]==old_urban[key]["sha256"] and r["sourceMeshSHA256"]==refined[key].get("sha256"),"road row parent")
        if key not in selected:
            require(r["status"]=="review" and not (root/f"{x}_{z}.tri").exists(),"road review publication")
            continue
        n=r["triangles"];stem=f"{x}_{z}"
        require(0<n<=visual_limit and refined[key]["status"]==("source-bounded-admitted" if source_bounded else "within-analytic-mesh-bound"),"road capacity")
        if source_bounded:
            require(refined[key]["continuousSourceDisplacementBound"]<=.12 and
                    bool(r.get("reused",False))==refined[key]["priorRoadReusable"],
                    "road source-bounded row receipt")
        geom,ids,uv=pages(root,r,table)
        src=np.frombuffer(payload(root/(stem+".source"),n*4,r["sourceIDsSHA256"]),dtype="<u4")
        relative=np.frombuffer(payload(root/(stem+".relative"),n*12,r["relativeSHA256"]),dtype="<f4").reshape(n,3)
        row=world_rows[key];first=row["offset"]//48
        require((src>=first).all() and (src<first+row["count"]).all() and np.array_equal(mat[src],ids),"road original source IDs")
        scopes=[]
        for name,count in row["scopeRuns"]:scopes.extend([name]*count)
        require(len(scopes)==row["count"],"road source scopes")
        actual=np.unique(src)
        require(all(scopes[i-first]=="ground" and family[mat[i]] in FAMILIES for i in actual),"road source family")
        require(np.isfinite(relative).all() and (relative>=-.100001).all() and (relative<=.500001).all(),"relative height bounds")
        det=projection(geom.astype(np.float64))
        require((det>1e-9).all(),"road winding")
        raw_ledger=(root/(stem+".json")).read_bytes()
        require(sha(raw_ledger)==r["ledgerSHA256"],"road source ledger")
        ledger=json.loads(raw_ledger);cursor=0
        expected=[]
        for i in range(row["count"]):
            ident=first+i;t=source[ident,:,:3].astype(np.float64)
            if scopes[i]=="ground" and family[mat[ident]] in FAMILIES and abs(projection(t[None])[0])*.5>=1e-9 and (t[:,1]>=-.1).all() and (t[:,1]<=.5).all():
                expected.append(ident)
        require([a["source"] for a in ledger]==expected and len(ledger)==r["sourceTriangles"],"road complete source selection")
        for a in ledger:
            k=a["count"];end=cursor+k;ident=a["source"]
            require(a["first"]==cursor and 0<k<=n-cursor and np.all(src[cursor:end]==ident),"road fragment span")
            area=float(det[cursor:end].sum()/2)
            original=abs(projection(source[ident:ident+1,:,:3].astype(np.float64))[0])/2
            require(abs(area-original)<=max(.002,original*.0001) and abs(area-a["outputArea"])<=1e-6,"road fragment area")
            valid=bool(((srcattr[ident]["bits"]&0x80000000)!=0).all())
            require(a["id"]==int(mat[ident]) and a["uv"]==valid and np.all(((uv[cursor:end]["bits"]&0x80000000)!=0)==valid),"road source UV availability")
            cursor=end
        require(cursor==n and abs(float(det.sum()/2)-r["outputProjectedArea"])<=1e-5,"road area total")
        # Independent random vertex probes: evaluate the actual adaptive
        # triangle height, not a second ideal curve or old DEM.
        choices=rng.integers(0,n,size=min(2048,n))
        corners=rng.integers(0,3,size=len(choices))
        pos=geom[choices,corners].astype(np.float64)
        index=adaptive_index(adaptive,refined[key])
        h=index.heights(pos[:,[0,2]])
        error=np.abs(pos[:,1]-h-relative[choices,corners])
        require(np.isfinite(error).all() and float(error.max())<=.00002,"curve road actual mesh height")
        max_y=max(max_y,float(error.max()));probes+=len(error)
        # Original relative Y and UV interpolate on original XZ. The
        # quantized XZ can be shifted by at most the lattice rounding;
        # scale the residual tolerance by the source affine gradient.
        t=source[src[choices],:,:3].astype(np.float64)
        t[:,:,0]+=x*64;t[:,:,2]+=z*64
        a=t[:,1]-t[:,0];b=t[:,2]-t[:,0];w=pos[:,[0,2]]-t[:,0,[0,2]]
        d=a[:,0]*b[:,2]-a[:,2]*b[:,0]
        k=(w[:,0]*b[:,2]-w[:,1]*b[:,0])/d
        l=(a[:,0]*w[:,1]-a[:,2]*w[:,0])/d
        def compare(values,actual_values):
            da=values[:,1]-values[:,0];db=values[:,2]-values[:,0]
            predicted=values[:,0]+k*da+l*db
            gx=(da*b[:,2]-db*a[:,2])/d;gz=(a[:,0]*db-b[:,0]*da)/d
            residual=np.abs(predicted-actual_values)
            tol=(np.abs(gx)+np.abs(gz))/32768+1e-5+np.abs(predicted)*1e-7
            require((residual<=tol).all(),"original affine interpolation")
            return float(residual.max(initial=0))
        max_rel=max(max_rel,compare(t[:,:,1],relative[choices,corners]))
        valid=((srcattr[src[choices]]["bits"]&0x80000000)!=0).all(axis=1)
        for attr_name in ("u","v"):
            values=srcattr[src[choices]][attr_name].astype(np.float64)
            # Missing original UV deliberately emits zero for full source triangle.
            values[~valid]=0
            max_uv=max(max_uv,compare(values,uv[choices,corners][attr_name]))
        contact=geom[family[ids]!="curb"]
        require(0<len(contact)<=131072 and r.get("contactTriangles",len(contact))==len(contact),"road contact capacity")
        (contact_dir/(stem+".tri")).write_bytes(contact.astype("<f4").tobytes())
        contact_count+=len(contact)
        # Compare actual old/new classified road-surface mesh along the
        # same lane samples. Missing support on either side remains a gap.
        samples=by_cell.get(key,[])
        if samples:
            xy=np.array([points[i][2:] for i in samples])
            old,oldids,_=pages(base/"Ground",old_ground[key],table)
            prev[samples]=HeightIndex(old[family[oldids]=="road-surface"]).heights(xy)
            next_[samples]=HeightIndex(geom[family[ids]=="road-surface"]).heights(xy)
        triangle_count+=n;source_count+=len(ledger);total_area+=float(det.sum()/2)
        reports.append(dict(x=x,z=z,triangles=n,contactTriangles=len(contact),heightProbes=len(error)))
    require(triangle_count==manifest["triangles"] and source_count==manifest["selectedSourceFragments"] and abs(total_area-manifest["outputProjectedArea"])<=.001,"road aggregate")
    before=[];after=[]
    for i in range(1,len(points)-1):
        a,b,c=points[i-1:i+2]
        if a[0]!=b[0] or b[0]!=c[0] or a[1]+1!=b[1] or b[1]+1!=c[1]:continue
        if not np.isfinite(prev[i-1:i+2]).all() or not np.isfinite(next_[i-1:i+2]).all():continue
        before.append(abs(prev[i+1]-2*prev[i]+prev[i-1])*4)
        after.append(abs(next_[i+1]-2*next_[i]+next_[i-1])*4)
    require(len(before)>0,"paired road profile samples")
    result=dict(schema="nyc-v15-curve-road-verification.v1",status="diagnostic-only",
                cells=len(selected),triangles=triangle_count,sourceFragments=source_count,
                contactTriangles=contact_count,meshHeightProbes=probes,maximumMeshHeightError=max_y,
                maximumSourceRelativeError=max_rel,maximumSourceUVError=max_uv,
                laneSamples=len(points),pairedRoadGradeChanges=len(before),
                previousRoadGradeChange=stats(before),candidateRoadGradeChange=stats(after),rows=reports,
                limitations=["classified road geometry only; no building/fixture re-admission","road mesh support only, no vehicle travel or full world activation"])
    (out/"verification.json").write_text(json.dumps(result,separators=(",",":")))
    print(json.dumps({k:v for k,v in result.items() if k!="rows"}))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("base","world","adaptive","root","output"):p.add_argument(n,type=Path)
    a=p.parse_args();run(a.base,a.world,a.adaptive,a.root,a.output)
