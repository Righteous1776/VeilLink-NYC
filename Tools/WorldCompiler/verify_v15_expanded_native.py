"""Independent 110-cell composed world verification and native capacity audit.

No authored slot or production authority is issued by this diagnostic.
"""
import argparse
from collections import deque
import hashlib
import json
from pathlib import Path
import numpy as np
from audit_v15_expanded_recovery import REVISION,HANDOFF_SHA,BOUNDS,halo
from build_v15_expanded_world_handoff import DELTA_SHA
from build_v15_primary_ownership import COMPLETE_SHA,require
from build_v15_primary_terrain_extension import read
from verify_v15_complete_urban import load_collision,decode_context,CompleteNative,Reference
from compile_v15_complete_urban import get_mask,verify_mask,modeled_cost,HALO_BUDGET,REQUEST_BUDGET
from v15_complete_road_clipping import Page
from v15_indexed_road_pages import decode
from v15_urban_sources import sha,read_bytes

def indexed(rows):
    out={(r["x"],r["z"]):r for r in rows}
    require(len(out)==len(rows),"duplicate cell")
    return out

SECOND_REVISION="c6cd4925fe751b1454635725384a1d0d4c364dd440b9ad3784cdc8805b1a479a"
SECOND_HANDOFF="dc226d52ff836999da81fff40bbdbef17b0ebf28c97518c2b259cbcb0e5b77e9"
SECOND_DELTA="88f9660279f87d72390cfee5138d19797cbdbdad08792f7e43fd9f24054a2852"

def verify_pack(root,complete,foundation,delta,second=None):
    revision,handoff_sha=(SECOND_REVISION,SECOND_HANDOFF) if second is not None else (REVISION,HANDOFF_SHA)
    manifest=read(root/"expanded-world.json",revision)
    handoff=read(root/"world-handoff.json",handoff_sha)
    c=read(complete/"complete.json",COMPLETE_SHA)
    f=read(foundation/"foundations.json",c["sourceFoundationSHA256"])
    d=read(delta/"foundation-delta.json",DELTA_SHA)
    require(manifest["status"]=="candidate-not-active" and handoff["worldRevision"]==revision and
            not handoff["canQualifyParking"] and not handoff["admittedSlots"] and
            not handoff["runtimeQualifiedCells"],"candidate authority")
    p=read(root/"Roads"/"expanded-parent.json",manifest["roadParentSHA256"])
    i=read(root/"Roads"/"expanded-indexed.json",manifest["roadIndexSHA256"])
    require(p["sourcePins"]==manifest["sourcePins"] and i["parentSHA256"]==manifest["roadParentSHA256"],"road parent")
    table=json.loads((root/"Roads"/"materials.json").read_bytes())
    require(sha((root/"Roads"/"materials.json").read_bytes())==i["materialTableSHA256"]==c["materialTableSHA256"],"material digest")
    rows,parents,indexes,catalog=map(indexed,(manifest["cells"],p["cells"],i["cells"],handoff["cells"]))
    a,b,h,k=BOUNDS
    domain={(x,z) for x in range(a,h+1) for z in range(b,k+1)}
    require(set(rows)==set(parents)==set(indexes)==set(catalog)==domain and len(domain)==110,"expanded extent")
    groups={q["id"]:q for q in f["records"]}
    groups.update({q["id"]:dict(q,status="admitted-fixed-level") for q in d["records"] if q["status"]=="candidate-delta"})
    if second is not None:
        extra=read(second/"foundation-delta.json",SECOND_DELTA)
        require(manifest["sourcePins"]["previousExpanded"]==REVISION and
                manifest["sourcePins"]["secondFoundationDelta"]==SECOND_DELTA and
                extra["sourceWorldRevision"]==REVISION,"second delta ancestry")
        additions={q["id"]:dict(q,status="admitted-fixed-level") for q in extra["records"] if q["status"]=="candidate-delta"}
        require(len(additions)==17 and not set(additions)&set(groups),"second group identity")
        groups.update(additions)
    require(len(groups)==(131 if second is not None else 114),"source group count")
    for key,row in rows.items():
        h=catalog[key]
        require(not h["runtimeQualified"] and not h["parkingQualified"] and h["geometryCandidate"] and
                all(h[k]==row[k] for k in ("terrainSHA256","roadGeometrySHA256","contactSHA256","foundationSHA256","contextSHA256")),
                "handoff payload identity")
    known_ground,known_air={},{}
    totals={k:0 for k in ("roadTriangles","roadVertices","roadPages","roadEncodedBytes",
                           "contactTriangles","contextTriangles","foundationTriangles")}
    count=0
    expected_files={d:set() for d in ("Roads","Context","Contact","Foundation")}
    for key,row in sorted(rows.items()):
        parent,index=parents[key],indexes[key]
        require(row["status"]=="admitted" and parent["status"]=="classified-candidate"
                and index["status"]=="indexed-candidate",
                "complete cell state")
        require(row["terrainSHA256"]==parent["sourceMeshSHA256"]
                and row["roadGeometrySHA256"]==parent["geometrySHA256"]==index["sourceGeometrySHA256"],
                "complete cell parent receipt")
        mask=get_mask(groups,row["groupIDs"],key)
        geom=hashlib.sha256()
        contact=[]
        vertices=encoded=render=triangles=0
        residual=0.
        family=np.asarray([m["family"] for m in table])
        require(len(index["pages"])==len(parent["pages"])==row["roadPages"],
                "complete page count")
        for j,(q,original) in enumerate(zip(index["pages"],parent["pages"])):
            name=f"{key[0]}_{key[1]}_p{j}.idx"
            require(q["page"]==original["page"]==j and q["file"]==name and
                    q["firstTriangle"]==original["firstTriangle"]==triangles and
                    q["triangles"]==original["triangles"],"complete page ordering")
            raw=read_bytes(root/"Roads"/name,q["bytes"],q["sha256"],2*1024*1024)
            g,a,m,k=decode(raw,*key,j)
            require(k==q["vertices"] and sha(g)==q["sourceGeometrySHA256"]==original["geometrySHA256"]
                    and sha(a)==q["sourceAttributeSHA256"]==original["attributeSHA256"]
                    and sha(m)==q["sourceMaterialSHA256"]==original["materialSHA256"],
                    "complete indexed expansion")
            page=Page.read(g,a,m)
            page.validate(table)
            residual+=verify_mask(page,mask,"complete independently decoded road")
            xyz=page.world_xyz(*key)
            geom.update(xyz.tobytes())
            contact.append(xyz[family[page.materials]!="curb"])
            triangles+=len(page)
            vertices+=k
            encoded+=len(raw)
            render+=len(raw)-32
            expected_files["Roads"].add(name)
        require(geom.hexdigest()==row["roadGeometrySHA256"] and
                (triangles,vertices,encoded,render)==(row["roadTriangles"],row["roadVertices"],
                                                      row["roadEncodedBytes"],row["roadRenderBytes"]),
                "complete road aggregate")
        cell,_,boxes,air=load_collision(root,row)
        derived=np.concatenate(contact)
        require(np.array_equal(derived,cell.contact) and sha(derived.tobytes())==row["contactSHA256"],
                "complete exact native/visual contact")
        require(residual<=max(.02,mask.length*.0002),"complete cell footprint residual")
        context=decode_context(root,row)
        verify_mask(context,mask,"complete independently decoded context")
        for current,known in ((boxes,known_ground),(air,known_air)):
            for ident,b in current.items():
                require(ident not in known or known[ident]==b,"complete cross-cell obstacle identity")
                known[ident]=b
        resident,request=modeled_cost(render,len(cell.contact),row["contextBytes"],
                                      row["foundationBytes"],len(boxes),len(air),
                                      max(q["triangles"] for q in index["pages"]))
        require((resident,request)==(row["residentModelBytes"],row["requestModelBytes"]),
                "complete residency receipt")
        for k in totals:totals[k]+=row[k]
        expected_files["Context"].add(row["contextFile"])
        expected_files["Contact"].add(row["contactFile"])
        expected_files["Foundation"].add(row["foundationFile"])
        count+=1

    require(count==110 and all(totals[k]==manifest["totals"][k] for k in ("roadTriangles","contactTriangles","contextTriangles","foundationTriangles")),
            "expanded aggregate")
    for directory,expected in expected_files.items():
        suffix={"Roads":".idx","Context":".ctx","Contact":".tri","Foundation":".fnd"}[directory]
        require({q.name for q in (root/directory).glob("*"+suffix)}==expected,"orphan payload "+directory)
    require(len(known_air)==(433 if second is not None else 390),"unique building air obstacle identities")
    return rows,catalog,totals

def native_cells(root,rows,lib):
    allocations={};probes=0;error=0.
    with CompleteNative(lib) as world:
        for key,row in sorted(rows.items()):
            cell,*_=load_collision(root,row)
            allocations[key]=world.install_complete(cell)
            ref=Reference(cell.contact)
            for t in cell.contact[::max(1,len(cell.contact)//128)]:
                x,y,z=t.astype(np.float64).mean(axis=0)
                if not key[0]*64+.01<x<(key[0]+1)*64-.01 or not key[1]*64+.01<z<(key[1]+1)*64-.01:continue
                status,value=world.height(x,z)
                expected=ref.at(x,z)
                require(status==2 and abs(value-expected)<=.00002,f"expanded native height parity {key}")
                probes+=1;error=max(error,abs(value-expected))
            world.remove(key)
        centers={k for k in rows if halo(k)<=set(rows)}
        resident=set();seen=set();installs=evictions=0;peak=0;hits=0
        for center in sorted(centers,key=lambda k:(k[1],k[0] if k[1]%2 else -k[0])):
            need=halo(center)
            for key in sorted(resident-need):
                world.remove(key);evictions+=1
            for key in sorted(need-resident):
                cell,*_=load_collision(root,rows[key])
                require(world.install_complete(cell)==allocations[key],"native capacity replay")
                installs+=1;seen.add(key)
            resident=need
            require(world.installed==resident and len(resident)==9,"rolling halo census")
            peak=max(peak,sum(allocations[k] for k in resident))
            cell,*_=load_collision(root,rows[center])
            x,z=center
            for X,Z,*_ in cell.ground:
                if x*64+1.1<X<(x+1)*64-1.1 and z*64+1.1<Z<(z+1)*64-1.1:
                    require(world.drive(float(X),float(Z)).blocked==2,"building collision absent")
                    hits+=1
        for key in sorted(resident):world.remove(key);evictions+=1
        require(not world.installed and installs==evictions and len(seen)==110,"native residency release")
    return allocations,dict(nativeAcceptedCells=len(allocations),nativeHeightProbes=probes,maximumNativeHeightError=error,
                rollingHalos=len(centers),rollingUniqueCells=len(seen),installs=installs,evictions=evictions,
                buildingCollisionProbes=hits,peakNativeHaloBytes=peak,maximumNativeCellBytes=max(allocations.values()))

def budget(rows,catalog,actual):
    # Explicitly excludes street/vegetation overlays, shared Metal buffers,
    # and measured device RSS. Do not promote this to the runtime budget.
    costs={}
    for k,r in rows.items():
        modeled=r["contactTriangles"]*60+r["groundBoxes"]*64+r["airBoxes"]*80+4096
        resident=r["residentModelBytes"]-modeled+actual[k]
        request=resident+r["requestModelBytes"]-r["residentModelBytes"]
        require(0<resident<=request,"adjusted costs")
        costs[k]=(resident,request)
    centers={k for k in rows if halo(k)<=set(rows)}
    qualified={c for c in centers if not any(catalog[k]["unresolvedMassingIDs"] for k in halo(c))}
    graph={k:set() for k in centers};directions=[];steady=[]
    for a in sorted(centers):
        old=halo(a);current=sum(costs[k][0] for k in old)
        peak=max(current+costs[k][1]-costs[k][0] for k in old)
        steady.append(dict(center=list(a),peak=peak,withinModel=peak<=HALO_BUDGET and all(costs[k][1]<=REQUEST_BUDGET for k in old)))
        for dx,dz in ((-1,0),(1,0),(0,-1),(0,1)):
            b=a[0]+dx,a[1]+dz
            if b not in centers:continue
            entering=halo(b)-old
            charge=current;overlap=current
            for key in sorted(entering,key=lambda k:(-(costs[k][1]-costs[k][0]),k)):
                resident,request=costs[key]
                overlap=max(overlap,charge+request);charge+=resident
            status="ownership" if a not in qualified or b not in qualified else (
                "budget" if overlap>HALO_BUDGET or any(costs[k][1]>REQUEST_BUDGET for k in entering|old) else "modeled")
            if status=="modeled":graph[a].add(b)
            directions.append(dict(source=list(a),target=list(b),peak=overlap,status=status))
    require(len(centers)==72 and len(directions)==254,"expanded cardinal topology")
    seen={(0,0)};queue=deque(seen)
    while queue:
        for k in sorted(graph[queue.popleft()]-seen):seen.add(k);queue.append(k)
    return dict(centers=len(centers),ownershipQualifiedCenters=len(qualified),
                steadyModelCenters=sum(r["withinModel"] for r in steady),
                cardinalDirections=len(directions),modelDirections=sum(r["status"]=="modeled" for r in directions),
                modelReachableCenters=len(seen),maximumModelOverlap=max((r["peak"] for r in directions if r["status"]=="modeled"),default=0),
                budgetBytes=HALO_BUDGET,steady=steady,directions=directions,
                reachable=[list(k) for k in sorted(seen)])

def run(root,complete,foundation,delta,lib,out,second=None):
    rows,catalog,totals=verify_pack(root,complete,foundation,delta,second)
    revision,handoff_sha=(SECOND_REVISION,SECOND_HANDOFF) if second is not None else (REVISION,HANDOFF_SHA)
    actual,native=native_cells(root,rows,lib)
    model=budget(rows,catalog,actual)
    receipt=dict(schema="nyc-v15-expanded-native-verification.v1",status="diagnostic-only",
        worldRevision=revision,sourceHandoffSHA256=handoff_sha,**native,model=model,
        runtimeQualifiedCells=[],admittedSlots=[],
        allocations=[dict(x=k[0],z=k[1],nativeBytes=v) for k,v in sorted(actual.items())],
        limitations=["native installation and capacity only; not gameplay activation",
                     "modeled budget excludes street overlays and shared resource costs",
                     "no slot authority or Metal performance claim"])
    out.parent.mkdir(parents=True,exist_ok=True)
    require(not out.exists(),"native receipt already exists")
    raw=json.dumps(receipt,separators=(",",":"),allow_nan=False).encode();out.write_bytes(raw)
    print("EXPANDED NATIVE "+json.dumps(native))
    print("EXPANDED BUDGET "+json.dumps({k:v for k,v in model.items() if k not in ("steady","directions","reachable")}))
    print("EXPANDED NATIVE SHA256 "+sha(raw))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for k in ("root","complete","foundation","delta","lib","output"):p.add_argument(k,type=Path)
    p.add_argument("--second",type=Path)
    a=p.parse_args();run(a.root,a.complete,a.foundation,a.delta,a.lib,a.output,a.second)
