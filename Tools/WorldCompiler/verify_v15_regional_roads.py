"""Independently replay regional source selection and projected road evidence.

The original static scope, material, triangle IDs and UVs are checked.
Every generated triangle has an original authored source and a verified
terrain parent. No unknown elevated surface is silently classified.
"""
import argparse
from collections import Counter
import json
from pathlib import Path

import numpy as np
import shapely

from build_v15_regional_terrain_mesh import decode_mesh
from v15_urban_sources import pack_rows,read_bytes,sha,STATIC_SHA
from verify_v15_curve_roads import HeightIndex,pages,projection,FAMILIES,require

TERRAIN_PIN="b57adcaf4f0280e29428e6ae911870b04a5cfd17df6d23ef6fe4439265cfb93d"
VERIFICATION_PIN="9f6f1ff343c2cae5cb1c4a7ae10b3ec54433c43c9d21d003bbe05c4611fd9199"
REGIONAL_STEP=8192
VISUAL_LIMIT=262144
CONTACT_LIMIT=131072
ATTR=np.dtype([("bits","<u4"),("u","<f4"),("v","<f4")])


def load_manifest(path,pin,limit):
    raw=path.read_bytes()
    require(0<len(raw)<=limit and sha(raw)==pin,"manifest pin "+path.name)
    return json.loads(raw)


def expected_source(row,xyz,materials,families):
    first=row["offset"]//48
    expected=[];excluded=Counter();at=0
    for scope,count in row["scopeRuns"]:
        require(isinstance(scope,str) and type(count) is int and count>0 and at+count<=row["count"],
                "source scope count")
        for i in range(at,at+count):
            ident=first+i
            t=xyz[ident,:,:3].astype(np.float64)
            require(np.isfinite(t).all() and (t[:,[0,2]]>=0).all() and (t[:,[0,2]]<=64).all(),
                    "source geometry extent")
            if scope!="ground" or families[materials[ident]] not in FAMILIES:
                excluded["scope-or-family"]+=1
                continue
            if abs(projection(t[None])[0])*.5<1e-9 or (t[:,1]<-.1).any() or (t[:,1]>.5).any():
                excluded["vertical-raised-or-degenerate"]+=1
                continue
            expected.append(ident)
        at+=count
    require(at==row["count"],"source scope end")
    return expected,dict(excluded)


def source_weights(tri,p):
    a=tri[:,1]-tri[:,0];b=tri[:,2]-tri[:,0]
    d=a[:,0]*b[:,2]-a[:,2]*b[:,0]
    require((np.abs(d)>1e-9).all(),"source nondegenerate")
    w=p-tri[:,None,0,:][:,:,[0,2]]
    u=(w[:,:,0]*b[:,None,2]-w[:,:,1]*b[:,None,0])/d[:,None]
    v=(a[:,None,0]*w[:,:,1]-a[:,None,2]*w[:,:,0])/d[:,None]
    return a,b,d,u,v


def interpolation(values,actual,geometry):
    a,b,d,u,v=geometry
    da=values[:,1]-values[:,0];db=values[:,2]-values[:,0]
    predicted=values[:,None,0]+u*da[:,None]+v*db[:,None]
    gx=(da*b[:,2]-db*a[:,2])/d;gz=(a[:,0]*db-b[:,0]*da)/d
    residual=np.abs(predicted-actual)
    tolerance=(np.abs(gx)+np.abs(gz))[:,None]/(2*REGIONAL_STEP)+2e-5+np.abs(predicted)*1e-7
    require((residual<=tolerance).all(),"source affine attributes")
    return float(residual.max(initial=0))


def validate_ledger(root,row,expected,source,src,det,ids):
    stem=f"{row['x']}_{row['z']}"
    raw=(root/(stem+".json")).read_bytes()
    require(0<len(raw)<=32*1024*1024 and sha(raw)==row["ledgerSHA256"],"ledger digest")
    records=json.loads(raw)
    require([r["source"] for r in records]==expected and len(records)==row["sourceTriangles"],
            "complete authored source selection")
    cursor=0;original_area=0.;output_area=0.
    for r in records:
        n=r["count"];end=cursor+n;ident=r["source"]
        require(r["first"]==cursor and 0<n<=len(det)-cursor and
                np.all(src[cursor:end]==ident) and np.all(ids[cursor:end]==r["id"]),"ledger membership")
        a=abs(projection(source[ident:ident+1,:,:3].astype(np.float64))[0])/2
        b=float(det[cursor:end].sum()/2)
        require(abs(a-b)<=max(.002,a*.0001) and abs(r["sourceArea"]-a)<=1e-8 and
                abs(r["outputArea"]-b)<=1e-8,"ledger source area")
        original_area+=a;output_area+=b;cursor=end
    require(cursor==len(det) and abs(row["sourceProjectedArea"]-original_area)<=1e-6 and
            abs(row["outputProjectedArea"]-output_area)<=1e-6,"ledger census")
    return original_area,output_area


def field_for(file,row):
    file.seek(row["offset"])
    raw=file.read(row["bytes"])
    require(len(raw)==row["bytes"] and sha(raw)==row["sha256"],"terrain span")
    v,t=decode_mesh(raw,(row["x"],row["z"]))
    xyz=v.astype(np.float64)
    xyz[:,0]+=row["x"]*64;xyz[:,2]+=row["z"]*64
    return HeightIndex(xyz[t])


def verify(world,terrain,root,sector,receipt):
    terrain=Path(terrain);world=Path(world);root=Path(root)
    mesh=load_manifest(terrain/"regional-mesh.json",TERRAIN_PIN,16*1024*1024)
    checked=load_manifest(terrain/"verification.json",VERIFICATION_PIN,65536)
    require(mesh["geometryCells"]==2259 and checked["sourceMeshSHA256"]==TERRAIN_PIN and
            checked["status"]=="terrain-only-verified" and not checked["runtimeQualifiedCells"],"terrain ancestry")
    meshes={(r["x"],r["z"]):r for r in mesh["rows"]}
    raw=(root/"regional-roads.json").read_bytes()
    require(0<len(raw)<=16*1024*1024 and (root/"regional-roads.sha256").read_text().strip()==sha(raw),
            "road manifest digest")
    m=json.loads(raw)
    require(m["schema"]=="nyc-v15-regional-classified-roads.v1" and m["status"]=="candidate-not-active" and
            m["sector"]==sector and m["sourceTerrainSHA256"]==TERRAIN_PIN and
            m["sourceTerrainVerificationSHA256"]==VERIFICATION_PIN and m["sourceStaticSHA256"]==STATIC_SHA and
            m["sourceStaticIndexSHA256"]==sha((world/"world-static.index.json").read_bytes()) and
            m["coordinateStep"]==REGIONAL_STEP and m["cellMeters"]==64 and m["triangleLimit"]==CONTACT_LIMIT and
            m["visualTriangleLimit"]==VISUAL_LIMIT and not m["runtimeQualifiedCells"],"road ancestry")
    index,source_raw=pack_rows(world,"world-static","nyc-native-static.v1",STATIC_SHA)
    material=index["materialProtocol"];attribute=index["attributeProtocol"]
    mat=read_bytes(world/"world-static.materials.bin",material["bytes"],material["sha256"])
    attr=read_bytes(world/"world-static.attributes.bin",attribute["bytes"],attribute["sha256"])
    require(sha(mat)==m["sourceMaterialSHA256"] and sha(attr)==m["sourceAttributesSHA256"],"original sidecars")
    table=material["materials"]
    require(json.loads((root/"materials.json").read_bytes())==table,"material table identity")
    source=np.frombuffer(source_raw,dtype="<f4").reshape(-1,3,4)
    materials=np.frombuffer(mat,dtype="<u2")
    attributes=np.frombuffer(attr,dtype=ATTR).reshape(-1,3)
    require(len(source)==len(materials)==len(attributes) and (materials<len(table)).all(),"source sidecar counts")
    families=np.array([v["family"] for v in table])
    source_rows={(r["x"],r["z"]):r for r in index["chunks"]}
    require(len(source_rows)==len(index["chunks"]),"original cell uniqueness")
    rows={(r["x"],r["z"]):r for r in m["cells"]}
    domain={(x,z) for x in range(-24,24) for z in range(-24,24)
            if (x<0)==(sector[1]=="w") and (z<0)==(sector[0]=="n")}
    require(len(rows)==len(m["cells"])==576 and set(rows)==domain,"sector cell partition")
    reasons=Counter();counts=Counter();family_counts=Counter()
    max_height=max_relative=max_uv=0.;source_area=output_area=0.
    with (terrain/"mesh.bin").open("rb") as file:
        require((terrain/"mesh.bin").stat().st_size==mesh["byteCount"],"mesh file size")
        for k,r in sorted(rows.items()):
            x,z=k
            ground=meshes.get(k);original=source_rows.get(k)
            require(r["sourceMeshSHA256"]==(ground["sha256"] if ground else None) and
                    r["sourceCellSHA256"]==(original["sha256"] if original else None),"cell lineage")
            inner=-5<=x<=5 and -5<=z<=4
            mandatory="inherited-world-excluded" if inner else "terrain-unavailable" if not ground else "source-cell-missing" if not original else None
            if mandatory:
                require(r["status"]=="review" and r["reason"]==mandatory,"mandatory held cell")
                reasons[mandatory]+=1;counts["review"]+=1
                require(not (root/f"{x}_{z}.tri").exists(),"held payload")
                continue
            expected,excluded=expected_source(original,source,materials,families)
            require(excluded==r["excluded"],"source exclusion census")
            if r["status"]=="review":
                reason=r["reason"]
                require(reason in ("no-classified-ground","fragment-coverage","native-triangle-budget",
                        "visual-triangle-budget","no-contact-family","cell-area-coverage"),"held reason")
                require(bool(expected)==(reason!="no-classified-ground"),"held source selection")
                if "heldSource" in r and r["heldSource"] is not None:
                    require(r["heldSource"] in expected,"held source identity")
                require(not (root/f"{x}_{z}.tri").exists(),"held payload")
                reasons[reason]+=1;counts["review"]+=1
                continue
            require(r["status"]=="classified-candidate" and expected,"candidate status")
            n=r["triangles"];stem=f"{x}_{z}"
            require(0<n<=VISUAL_LIMIT and 0<r["contactTriangles"]<=CONTACT_LIMIT,"candidate budget")
            xyz,ids,uv=pages(root,r,table)
            src=np.frombuffer(read_bytes(root/(stem+".source"),n*4,r["sourceIDsSHA256"]),dtype="<u4")
            rel=np.frombuffer(read_bytes(root/(stem+".relative"),n*12,r["relativeSHA256"]),dtype="<f4").reshape(n,3)
            first=original["offset"]//48
            require((src>=first).all() and (src<first+original["count"]).all() and
                    np.array_equal(materials[src],ids),"source identity")
            g=xyz.astype(np.float64);p=g[:,:,[0,2]]
            require((p*REGIONAL_STEP==np.rint(p*REGIONAL_STEP)).all(),"world coordinate lattice")
            require((p[:,:,0]>=x*64).all() and (p[:,:,0]<=(x+1)*64).all() and
                    (p[:,:,1]>=z*64).all() and (p[:,:,1]<=(z+1)*64).all(),"cell projection extent")
            det=projection(g)
            require((det>1e-9).all() and np.isfinite(rel).all(),"projected winding")
            aa,bb=validate_ledger(root,r,expected,source,src,det,ids)
            source_area+=aa;output_area+=bb
            field=field_for(file,ground)
            heights=field.heights(p.reshape(-1,2)).reshape(n,3)
            require(np.isfinite(heights).all(),"projected source support")
            error=np.abs(g[:,:,1]-rel-heights)
            require(float(error.max())<=.00002,"terrain height parity")
            max_height=max(max_height,float(error.max()))
            tri=source[src,:,:3].astype(np.float64)
            tri[:,:,0]+=x*64;tri[:,:,2]+=z*64
            weights=source_weights(tri,p)
            max_relative=max(max_relative,interpolation(tri[:,:,1],rel,weights))
            original_uv=attributes[src]
            valid=((original_uv["bits"]&0x80000000)!=0).all(axis=1)
            require(np.array_equal((uv["bits"]&0x80000000)!=0,np.broadcast_to(valid[:,None],(n,3))),"UV validity")
            for name in ("u","v"):
                values=original_uv[name].astype(np.float64)
                values[~valid]=0
                max_uv=max(max_uv,interpolation(values,uv[name],weights))
            # Check that every emitted piece remains inside its own source
            # triangle to horizontal quantization tolerance, independently
            # of its ID and area. Prevent translated or duplicated sources.
            polygons=shapely.polygons(tri[:,:,[0,2]])
            vertices=shapely.points(p.reshape(-1,2))
            distances=shapely.distance(np.repeat(polygons,3),vertices)
            require(float(distances.max(initial=0))<=.0001,"source projected footprint")
            contact=int(np.count_nonzero(families[ids]!="curb"))
            require(contact==r["contactTriangles"],"contact family census")
            per=Counter(families[ids].tolist())
            require(dict(per)==r["families"],"material family receipt")
            family_counts.update(per)
            counts.update(admitted=1,triangles=n,contact=contact,source=len(expected))
    require(counts["admitted"]==m["admittedCells"] and counts["review"]==m["reviewCells"] and
            counts["triangles"]==m["triangles"] and counts["source"]==m["selectedSourceFragments"] and
            dict(reasons)==m["reviewReasons"] and dict(family_counts)==m["families"] and
            abs(source_area-m["sourceProjectedArea"])<=1e-5 and abs(output_area-m["outputProjectedArea"])<=1e-5,
            "sector summary parity")
    result=dict(schema="nyc-v15-regional-road-verification.v1",status="classified-candidate-verified",
                sector=sector,sourceRoadSHA256=sha(raw),sourceTerrainSHA256=TERRAIN_PIN,
                totals=dict(counts),reviewReasons=dict(reasons),families=dict(family_counts),
                maximumHeightError=max_height,maximumRelativeError=max_relative,maximumUVError=max_uv,
                runtimeQualifiedCells=[])
    receipt.write_text(json.dumps(result,separators=(",",":"),allow_nan=False)+"\n")
    print("REGIONAL ROAD VERIFIED "+json.dumps(result),flush=True)


if __name__=="__main__":
    p=argparse.ArgumentParser()
    for name in ("world","terrain","roads"):
        p.add_argument(name,type=Path)
    p.add_argument("sector",choices=["nw","ne","sw","se"])
    p.add_argument("receipt",type=Path)
    a=p.parse_args();verify(a.world,a.terrain,a.roads,a.sector,a.receipt)
