"""Independent source-ledger and native height validation for outer roads."""
import argparse
from collections import Counter
import json
from pathlib import Path
import numpy as np
from build_v15_primary_terrain_extension import read
from build_v15_primary_foundation_delta import EXTENSION_SHA
from verify_v15_curve_roads import pages,adaptive_index,projection,FAMILIES,require
from v15_urban_sources import pack_rows,read_bytes,sha,STATIC_SHA

def verify(world,terrain,root):
    extension=read(terrain/"extension.json",EXTENSION_SHA)
    m=json.loads((root/"outer-roads.json").read_bytes())
    require(m["schema"]=="nyc-v15-primary-outer-roads.v1" and m["sourceExtensionSHA256"]==EXTENSION_SHA,"outer roads lineage")
    index,raw=pack_rows(world,"world-static","nyc-native-static.v1",STATIC_SHA)
    proto=index["materialProtocol"];attr=index["attributeProtocol"]
    table=proto["materials"]
    require(json.loads((root/"materials.json").read_bytes())==table,"outer material table")
    original_materials=read_bytes(world/"world-static.materials.bin",proto["bytes"],proto["sha256"])
    attributes=read_bytes(world/"world-static.attributes.bin",attr["bytes"],attr["sha256"])
    require(sha(original_materials)==m["sourceMaterialSHA256"] and sha(attributes)==m["sourceAttributesSHA256"],"outer source sidecars")
    source=np.frombuffer(raw,dtype="<f4").reshape(-1,3,4)
    mats=np.frombuffer(original_materials,dtype="<u2")
    srcattrs=np.frombuffer(attributes,dtype=np.dtype([("bits","<u4"),("u","<f4"),("v","<f4")])).reshape(-1,3)
    family=np.array([r["family"] for r in table])
    cells={(r["x"],r["z"]):r for r in index["chunks"]}
    outer={(r["x"],r["z"]):r for r in extension["rows"] if r["expansion"]=="survey-extension"}
    rows={(r["x"],r["z"]):r for r in m["cells"]}
    require(len(rows)==29 and set(rows)==set(outer),"outer road cell set")
    total=Counter();max_height=0.;max_uv=0.
    for key,r in sorted(rows.items()):
        require(r["sourceMeshSHA256"]==outer[key]["sha256"],"outer road mesh identity")
        if r["status"]=="review":
            require(not (root/f"{key[0]}_{key[1]}.tri").exists(),"held road payload")
            total["review"]+=1;continue
        require(r["status"]=="classified-candidate" and key in cells,"outer road status")
        n=r["triangles"];stem=f"{key[0]}_{key[1]}"
        g,ids,uv=pages(root,r,table)
        src=np.frombuffer(read_bytes(root/(stem+".source"),n*4,r["sourceIDsSHA256"]),dtype="<u4")
        rel=np.frombuffer(read_bytes(root/(stem+".relative"),n*12,r["relativeSHA256"]),dtype="<f4").reshape(n,3)
        row=cells[key];first=row["offset"]//48
        require((src>=first).all() and (src<first+row["count"]).all() and np.array_equal(mats[src],ids),"outer source IDs")
        scopes=[name for name,count in row["scopeRuns"] for _ in range(count)]
        require(len(scopes)==row["count"],"outer source scopes")
        expected=[]
        for i in range(row["count"]):
            ident=first+i;t=source[ident,:,:3].astype(np.float64)
            if scopes[i]=="ground" and family[mats[ident]] in FAMILIES and abs(projection(t[None])[0])*.5>=1e-9 and (t[:,1]>=-.1).all() and (t[:,1]<=.5).all():
                expected.append(ident)
        ledger_raw=(root/(stem+".json")).read_bytes()
        require(sha(ledger_raw)==r["ledgerSHA256"],"outer ledger digest")
        ledger=json.loads(ledger_raw)
        require([q["source"] for q in ledger]==expected and len(ledger)==r["sourceTriangles"],"outer full source selection")
        cursor=0;det=projection(g.astype(np.float64))
        require((det>1e-9).all(),"outer upward winding")
        for a in ledger:
            count=a["count"];end=cursor+count;ident=a["source"]
            require(a["first"]==cursor and 0<count<=n-cursor and np.all(src[cursor:end]==ident),"outer ledger span")
            original=abs(projection(source[ident:ident+1,:,:3].astype(np.float64))[0])/2
            projected=float(det[cursor:end].sum()/2)
            require(abs(projected-original)<=max(.002,original*.0001),"outer source area")
            cursor=end
        require(cursor==n and np.isfinite(rel).all(),"outer ledger end")
        # Validate every emitted vertex against the exact terrain parent,
        # and interpolate the original UV and relative Y from its source face.
        xyz=g.astype(np.float64);p=xyz[:,:,[0,2]]
        field=adaptive_index(terrain,outer[key])
        y=field.heights(p.reshape(-1,2)).reshape(n,3)
        require(np.isfinite(y).all(),"outer terrain coverage")
        error=float(np.max(np.abs(xyz[:,:,1]-rel-y)))
        require(error<=.00002,"outer terrain projection height")
        max_height=max(max_height,error)
        tri=source[src,:,:3].astype(np.float64)
        tri[:,:,0]+=key[0]*64;tri[:,:,2]+=key[1]*64
        a=tri[:,1,:]-tri[:,0,:];b=tri[:,2,:]-tri[:,0,:]
        d=a[:,0]*b[:,2]-a[:,2]*b[:,0]
        w=p-tri[:,None,0,:][:,:,[0,2]]
        u=(w[:,:,0]*b[:,None,2]-w[:,:,1]*b[:,None,0])/d[:,None]
        v=(a[:,None,0]*w[:,:,1]-a[:,None,2]*w[:,:,0])/d[:,None]
        def compare(values,actual):
            da=values[:,1]-values[:,0];db=values[:,2]-values[:,0]
            predicted=values[:,None,0]+u*da[:,None]+v*db[:,None]
            gx=(da*b[:,2]-db*a[:,2])/d;gz=(a[:,0]*db-b[:,0]*da)/d
            residual=np.abs(predicted-actual)
            tol=(np.abs(gx)+np.abs(gz))[:,None]/32768+1e-5+np.abs(predicted)*1e-7
            require((residual<=tol).all(),"outer source affine interpolation")
            return float(residual.max(initial=0))
        compare(tri[:,:,1],rel)
        original_uv=srcattrs[src]
        valid=((original_uv["bits"]&0x80000000)!=0).all(axis=1)
        require(np.array_equal((uv["bits"]&0x80000000)!=0,np.broadcast_to(valid[:,None],(n,3))),"outer UV validity")
        for name in ("u","v"):
            values=original_uv[name].astype(np.float64)
            values[~valid]=0
            max_uv=max(max_uv,compare(values,uv[name]))
        contact=int(np.count_nonzero(family[ids]!="curb"))
        require(contact==r["contactTriangles"]<=131072 and n<=262144,"outer contact count")
        total["admitted"]+=1;total["triangles"]+=n;total["contact"]+=contact;total["fragments"]+=len(ledger)
    require(total["admitted"]==m["admittedCells"] and total["review"]==m["reviewCells"] and total["triangles"]==m["triangles"],"outer summary parity")
    print("PRIMARY OUTER ROAD VERIFY "+json.dumps(dict(total,maximumHeightError=max_height,maximumUVError=max_uv)))
if __name__=="__main__":
    p=argparse.ArgumentParser()
    for k in ("world","terrain","roads"):p.add_argument(k,type=Path)
    a=p.parse_args();verify(a.world,a.terrain,a.roads)
