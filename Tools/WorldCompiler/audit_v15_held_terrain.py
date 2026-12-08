"""Localize held terrain cells without modifying the survey or road assets.

The original displacement review is a sampled diagnostic. Reproduce it,
then distinguish samples intersecting original classified game ground from
samples outside that support. Compute exact adaptive pattern face counts
without allocating the full rejected meshes. Do not automatically admit
cells: sample absence is not a continuous certificate.
"""
import argparse
from collections import Counter
import json
from pathlib import Path
import numpy as np
import shapely
from shapely.strtree import STRtree
from v15_urban_sources import read_json,read_bytes,pack_rows,sha,STATIC_SHA
from build_v15_smooth_surface import source,CURVE_REVIEW
from v15_adaptive_smooth_mesh import choose_levels,edge_rates,hessian_bound,pattern,TARGET,CELL_TRIANGLE_LIMIT

FAMILIES={"road-surface","sidewalk","curb","park-paving","park-lawn"}

def require(ok,msg):
    if not ok:raise ValueError(msg)

def exact_faces(levels,edges):
    configs=np.concatenate((levels[:,:,None],edges),axis=2).reshape(-1,5)
    unique,counts=np.unique(configs,axis=0,return_counts=True)
    return sum(int(n)*len(pattern(*(int(v) for v in q))) for q,n in zip(unique,counts))

def overlap_metrics(xy,delta,shapes,families):
    require(len(xy)==len(delta) and len(shapes)==len(families),"held support inputs")
    tree=STRtree(shapes)
    a,b=tree.query(shapely.points(xy),predicate="intersects")
    hit=np.zeros(len(xy),dtype=bool)
    hit[a]=True
    hot=delta>CURVE_REVIEW
    result={}
    for f in sorted(set(families)):
        at=np.unique(a[np.asarray(families)[b]==f])
        result[f]=dict(samples=len(at),overLimit=int(hot[at].sum()),
                       maximumSampledDisplacement=float(delta[at].max()) if len(at) else None)
    return dict(coveredSamples=int(hit.sum()),overLimitCovered=int((hit&hot).sum()),
                overLimitOutside=int((~hit&hot).sum()),
                maximumCoveredDisplacement=float(delta[hit].max()) if hit.any() else None,
                families=result)

def run(base,smooth,refined,world,out):
    p,radius,s=source(base)
    old=read_json(smooth/"smooth.json")
    ref=read_json(refined/"adaptive.json")
    require(radius==4 and ref["schema"]=="nyc-v15-adaptive-smooth.v2" and ref["status"]=="candidate-not-active","held source")
    require(ref["sourcePilotSHA256"]==sha((base/"pilot.json").read_bytes()) and ref["sourceSmoothSHA256"]==sha((smooth/"smooth.json").read_bytes()),"held source identity")
    require(ref["sourceElevationIndexSHA256"]==p["elevationIndexSHA256"] and ref["sourceElevationBinarySHA256"]==p["elevationBinarySHA256"],"held elevation")
    require(ref["targetErrorMeters"]==TARGET and ref["triangleLimit"]==CELL_TRIANGLE_LIMIT and old["reviewLimits"]["curveChange"]==CURVE_REVIEW,"held thresholds")
    levels=np.frombuffer(read_bytes(refined/"levels.bin",ref["levelsBytes"],ref["levelsSHA256"],1024*1024),dtype=np.uint8).reshape(ref["levelsHeight"],ref["levelsWidth"])
    bound=hessian_bound(s)
    require(np.array_equal(levels,choose_levels(bound,maximum=32)),"held levels")
    edges=edge_rates(levels)
    previous={(r["x"],r["z"]):r for r in old["cells"]}
    static,raw=pack_rows(world,"world-static","nyc-native-static.v1",STATIC_SHA)
    m=static["materialProtocol"]
    mat=np.frombuffer(read_bytes(world/"world-static.materials.bin",m["bytes"],m["sha256"]),dtype="<u2")
    table=m["materials"]
    source_geom=np.frombuffer(raw,dtype="<f4").reshape(-1,3,4)
    src={(r["x"],r["z"]):r for r in static["chunks"]}
    require(len(mat)==len(source_geom),"held material coverage")
    results=[];reason_counts=Counter()
    for row in ref["cells"]:
        if row["status"]!="review":continue
        x,z=row["x"],row["z"];key=(x,z);j,i=(z+radius)*64,(x+radius)*64
        local=levels[j:j+64,i:i+64];local_edges=edges[j:j+64,i:i+64]
        n=exact_faces(local,local_edges)
        if row["file"] is None:
            require(n>CELL_TRIANGLE_LIMIT and n>=row["triangleLowerBound"],"held exact capacity")
        else:
            require(n==row["triangles"],"held built count")
        axis=np.arange(257,dtype=np.float64)/4
        X,Z=np.meshgrid(x*64+axis,z*64+axis)
        delta=np.abs(s.evaluate(X,Z)[0]-s.linear(X,Z))
        require(abs(float(delta.max())-previous[key]["maximumCurveChange"])<=1e-9,"held displacement replay")
        r=src[key];first=r["offset"]//48
        scopes=[]
        for scope,count in r["scopeRuns"]:scopes.extend([scope]*count)
        require(len(scopes)==r["count"],"held scopes")
        shape=[];families=[]
        for k in range(r["count"]):
            ident=first+k;t=source_geom[ident,:,:3].astype(np.float64)
            f=table[int(mat[ident])]["family"]
            if scopes[k]!="ground" or f not in FAMILIES or (t[:,1]<-.1).any() or (t[:,1]>.5).any():continue
            u=t[:,[0,2]]
            d=u[1]-u[0];e=u[2]-u[0]
            if abs(d[0]*e[1]-d[1]*e[0])*.5<1e-9:continue
            shape.append(shapely.Polygon(u));families.append(f)
        xy=np.column_stack((X.ravel()-x*64,Z.ravel()-z*64))
        metric=overlap_metrics(xy,delta.ravel(),shape,families)
        hot=delta>CURVE_REVIEW
        # Mark metre squares containing at least one sampled exceedance.
        # Shared border samples intentionally belong to both adjacent squares.
        windows=np.lib.stride_tricks.sliding_window_view(hot,(5,5))[::4,::4]
        squares=windows.any(axis=(2,3))
        require(squares.shape==(64,64),"held hot square extent")
        reason_counts.update(row["reasons"])
        results.append(dict(x=x,z=z,reasons=row["reasons"],exactTerrainTriangles=n,
            capacityExcess=max(0,n-CELL_TRIANGLE_LIMIT),sourceDisplacementMaximum=float(delta.max()),
            hotSamples=int(hot.sum()),hotSquares=int(squares.sum()),classifiedFragments=len(shape),
            maximumAnalyticMeshBound=float((bound[j:j+64,i:i+64]/local.astype(np.float64)**2).max()),**metric))
    require(len(results)==ref["reviewCells"] and results,"held coverage")
    report=dict(schema="nyc-v15-held-terrain-audit.v1",status="diagnostic-only",
                heldCells=len(results),reasons=dict(reason_counts),
                sourceRefinedSHA256=sha((refined/"adaptive.json").read_bytes()),
                sourceStaticSHA256=STATIC_SHA,sourceMaterialSHA256=m["sha256"],
                sampledCellsWithGroundExceedance=sum(r["overLimitCovered"]>0 for r in results),
                sampledCellsWithoutGroundExceedance=sum(r["overLimitCovered"]==0 for r in results),
                sampledCellsWithNoClassifiedSupport=sum(r["coveredSamples"]==0 for r in results),
                heldCapacityCells=sum(r["capacityExcess"]>0 for r in results),
                maxExactTerrainTriangles=max(r["exactTerrainTriangles"] for r in results),
                hotSamples=sum(r["hotSamples"] for r in results),
                hotGroundSamples=sum(r["overLimitCovered"] for r in results),
                cells=results,limitations=["quarter-metre sampled displacement, not continuous certificate",
                    "classified authored game surfaces only; no bridge, structure or omitted-surface admission",
                    "no terrain/road rebuild and no held cells released"])
    out.parent.mkdir(parents=True,exist_ok=True)
    out.write_text(json.dumps(report,separators=(",",":"),allow_nan=False))
    print(json.dumps({k:v for k,v in report.items() if k!="cells"}))
    for r in results:print(json.dumps(r))
if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("base","smooth","refined","world","out"):p.add_argument(n,type=Path)
    a=p.parse_args();run(a.base,a.smooth,a.refined,a.world,a.out)
