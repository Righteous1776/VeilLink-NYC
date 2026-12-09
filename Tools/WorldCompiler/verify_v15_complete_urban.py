"""Independent complete-cell payload and actual C++ world verification."""
import argparse
import ctypes as C
from dataclasses import dataclass
import hashlib
import json
from pathlib import Path
import time

import numpy as np
import shapely
from shapely.geometry import box
from shapely.strtree import STRtree

from assemble_v15_road_ground_authority import EXTENT, rows_by_cell
from compile_v15_complete_urban import (
    SCHEMA,ROAD_SCHEMA,CONTEXT_HEADER,CONTEXT_MAGIC,HALO_BUDGET,REQUEST_BUDGET,
    get_mask,verify_mask,modeled_cost,halo_budget,
)
from reconcile_v15_foundation_authority import decode as decode_foundation
from v15_complete_road_clipping import Page,ATTR,det,concatenate
from v15_indexed_road_pages import decode
from v15_urban_sources import read_json,read_bytes,sha
from verify_v15_source_bounded_native import NativeWorld


def require(ok,label):
    if not ok:
        raise ValueError(label)


@dataclass
class CompleteCell:
    key:tuple
    contact:np.ndarray
    ground:np.ndarray
    air:np.ndarray
    row:dict


def decode_context(root,row):
    x,z=row["x"],row["z"]
    require(row["contextFile"]==f"{x}_{z}.ctx","complete context filename")
    raw=read_bytes(root/"Context"/row["contextFile"],row["contextBytes"],row["contextSHA256"],
                   8*1024*1024)
    require(len(raw)>=CONTEXT_HEADER.size,"complete context header")
    magic,X,Z,n=CONTEXT_HEADER.unpack_from(raw)
    require((magic,X,Z,n)==(CONTEXT_MAGIC,x,z,row["contextTriangles"]) and
            0<=n<=131072 and len(raw)==CONTEXT_HEADER.size+n*48,"complete context extent")
    v=np.frombuffer(raw,dtype="<f4",offset=CONTEXT_HEADER.size).reshape(n,3,4)
    require(np.isfinite(v).all() and (v[:,:,[0,2]]>=0).all() and
            (v[:,:,[0,2]]<=64).all() and (det(v)<-1e-9).all() and
            (v[:,:,3]==0x667563).all(),"complete context vertices")
    return Page(v,np.zeros((n,3),dtype=ATTR),np.zeros(n,dtype="<u2"))


def load_collision(root,row):
    x,z=row["x"],row["z"]
    require(row["contactFile"]==f"{x}_{z}.tri" and
            row["foundationFile"]==f"{x}_{z}.fnd","complete collision filenames")
    data=read_bytes(root/"Contact"/row["contactFile"],row["contactBytes"],
                    row["contactSHA256"],131072*36)
    require(len(data)==row["contactTriangles"]*36,"complete contact extent")
    ground=np.frombuffer(data,dtype="<f4").reshape(-1,3,3)
    require(np.isfinite(ground).all() and (det(ground)<-1e-9).all(),"complete contact geometry")
    raw=read_bytes(root/"Foundation"/row["foundationFile"],row["foundationBytes"],
                   row["foundationSHA256"],16*1024*1024)
    v,boxes,air,metrics=decode_foundation(raw,(x,z))
    require(len(v)==row["foundationTriangles"] and len(boxes)==row["groundBoxes"]
            and len(air)==row["airBoxes"] and metrics["buildingTriangles"]==row["buildingTriangles"]
            and metrics["padTriangles"]==row["padTriangles"],"complete foundation receipt")
    b=np.asarray(list(boxes.values()),dtype="<f4").reshape(-1,5)
    a=np.asarray(list(air.values()),dtype="<f4").reshape(-1,7)
    return CompleteCell((x,z),ground,b,a,row),v,boxes,air


def verify_pack(root,foundation):
    manifest=read_json(root/"complete.json")
    fraw=(foundation/"foundations.json").read_bytes()
    f=json.loads(fraw)
    require(manifest["schema"]==SCHEMA and manifest["status"]=="diagnostic-only"
            and manifest["sourceFoundationSHA256"]==sha(fraw)
            and manifest["sourceAuthoritySHA256"]==f["sourceAuthoritySHA256"],
            "complete manifest identity")
    p_raw=(root/"Roads"/"curve-roads.json").read_bytes()
    i_raw=(root/"Roads"/"indexed.json").read_bytes()
    mat_raw=(root/"Roads"/"materials.json").read_bytes()
    require(sha(p_raw)==manifest["roadParentSHA256"] and
            sha(i_raw)==manifest["roadIndexSHA256"] and
            sha(mat_raw)==manifest["materialTableSHA256"],"complete submanifest digest")
    p,i,table=map(json.loads,(p_raw,i_raw,mat_raw))
    require(p["schema"]==ROAD_SCHEMA and p["status"]=="candidate-not-active"
            and p["sourceAuthoritySHA256"]==manifest["sourceAuthoritySHA256"]
            and p["sourceRoadSHA256"]==manifest["sourceRoadSHA256"]
            and p["sourceFoundationSHA256"]==manifest["sourceFoundationSHA256"]
            and i["sourceRoadSHA256"]==sha(p_raw) and i["materialTableSHA256"]==sha(mat_raw),
            "complete submanifest parent")
    rows=rows_by_cell(manifest,"complete")
    parents=rows_by_cell(p,"complete parent")
    indexes=rows_by_cell(i,"complete index")
    source=rows_by_cell(f,"complete foundation source")
    groups={q["id"]:q for q in f["records"]}
    known_ground,known_air={},{}
    totals={k:0 for k in ("roadTriangles","roadVertices","roadPages","roadEncodedBytes",
                           "contactTriangles","contextTriangles","foundationTriangles")}
    count=0
    expected_files={d:set() for d in ("Roads","Context","Contact","Foundation")}
    for key,row in sorted(rows.items()):
        parent,index,fr=parents[key],indexes[key],source[key]
        if row["status"]=="review":
            require(parent["status"]==index["status"]=="review","complete held parity")
            continue
        require(row["status"]=="admitted" and parent["status"]=="classified-candidate"
                and index["status"]=="indexed-candidate" and fr["status"]=="admitted",
                "complete cell state")
        require(row["terrainSHA256"]==parent["sourceMeshSHA256"]==fr["terrainSHA256"]
                and row["foundationSHA256"]==fr["sha256"] and row["groupIDs"]==fr["groupIDs"]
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
    require(count==manifest["totals"]["admittedCells"]==p["admittedCells"] and
            count+manifest["totals"].get("reviewCells",0)==81,"complete aggregate cells")
    require(all(v==manifest["totals"][k] for k,v in totals.items()),"complete aggregate bytes")
    require(totals["roadTriangles"]==p["triangles"]==i["triangles"] and
            totals["roadVertices"]==i["vertices"] and totals["roadPages"]==i["pages"]
            and totals["roadEncodedBytes"]==i["indexedRenderBytes"],"complete index totals")
    for directory,expected in expected_files.items():
        suffix={"Roads":".idx","Context":".ctx","Contact":".tri","Foundation":".fnd"}[directory]
        require({q.name for q in (root/directory).glob("*"+suffix)}==expected,
                "complete orphan payload "+directory)
    require(halo_budget(list(rows.values()))==manifest["halos"],"complete halo budget replay")
    return manifest,rows


class DriveStats(C.Structure):
    _fields_=[("heading",C.c_double),("speed",C.c_double),("groundY",C.c_double),
              ("blocked",C.c_uint32),("ready",C.c_uint32)]


class WalkStats(C.Structure):
    _fields_=[("heading",C.c_double),("speed",C.c_double),("groundY",C.c_double),
              ("distance",C.c_double),("blocked",C.c_uint32),("ready",C.c_uint32)]


class CompleteNative(NativeWorld):
    def __init__(self,lib):
        super().__init__(lib)
        ptr=C.c_void_p
        u32,i32,dbl=C.c_uint32,C.c_int32,C.c_double
        self.lib.nyc_world_set_complete_physics_cell.argtypes=[
            ptr,i32,i32,ptr,u32,ptr,u32,ptr,u32,u32]
        self.lib.nyc_world_set_complete_physics_cell.restype=C.c_int
        self.lib.nyc_world_probe_drive.argtypes=[ptr,dbl,dbl]
        self.lib.nyc_world_probe_drive.restype=DriveStats
        self.lib.nyc_world_restore_observer.argtypes=[ptr,dbl,dbl]
        self.lib.nyc_world_restore_observer.restype=C.c_int
        self.lib.nyc_world_reset_walk.argtypes=[ptr,dbl]
        self.lib.nyc_world_reset_walk.restype=None
        self.lib.nyc_world_walk_step.argtypes=[ptr,dbl,dbl,dbl]
        self.lib.nyc_world_walk_step.restype=None
        self.lib.nyc_world_walk_stats.argtypes=[ptr]
        self.lib.nyc_world_walk_stats.restype=WalkStats

    def install_complete(self,cell):
        key=cell.key
        require(key not in self.installed,"complete duplicate native install")
        def p(a):
            return C.c_void_p(a.ctypes.data) if len(a) else None
        require(cell.contact.nbytes==len(cell.contact)*36 and
                cell.ground.nbytes==len(cell.ground)*20 and
                cell.air.nbytes==len(cell.air)*28,"complete native ABI")
        result=self.lib.nyc_world_set_complete_physics_cell(
            self.handle,*key,p(cell.ground),len(cell.ground),
            p(cell.contact),len(cell.contact),p(cell.air),len(cell.air),1)
        require(result==1,f"complete native rejected {key}")
        self.installed.add(key)
        r=self.memory(key)
        require(r.present and r.groundCount==len(cell.contact),"complete native count")
        return int(r.groundBytes+r.binBytes+r.obstacleBytes+r.airBytes+r.cellBytes)

    def drive(self,x,z):
        return self.lib.nyc_world_probe_drive(self.handle,x,z)

    def reset_observer(self,x,z):
        require(not self.installed,"complete reset with live cells")
        require(self.lib.nyc_world_restore_observer(self.handle,x,z)==1,
                "complete observer reset")
        self.lib.nyc_world_reset_walk(self.handle,0)

    def walk(self,x,z,dt):
        self.lib.nyc_world_walk_step(self.handle,x,z,dt)
        return self.lib.nyc_world_walk_stats(self.handle)


class Reference:
    def __init__(self,contact):
        self.xyz=contact.astype(np.float64)
        self.polys=shapely.polygons(self.xyz[:,:,[0,2]])
        self.tree=STRtree(self.polys)

    def at(self,x,z):
        # Native barycentric tolerance can include a thin fringe of a
        # neighboring face. Query conservative envelopes, then test each.
        ids=self.tree.query(box(x-.001,z-.001,x+.001,z+.001))
        q=self.xyz[ids]
        a=q[:,1]-q[:,0]
        b=q[:,2]-q[:,0]
        w=np.array([x,z])-q[:,0][:,[0,2]]
        d=a[:,0]*b[:,2]-a[:,2]*b[:,0]
        u=(w[:,0]*b[:,2]-w[:,1]*b[:,0])/d
        v=(a[:,0]*w[:,1]-a[:,2]*w[:,0])/d
        inside=(u>=-1e-6)&(v>=-1e-6)&(u+v<=1.000001)
        require(inside.any(),"complete independent contact gap")
        y=q[:,0,1]+u*a[:,1]+v*b[:,1]
        return float(y[inside].max())


def native_check(root,rows,lib):
    admitted={k:r for k,r in rows.items() if r["status"]=="admitted"}
    allocations={}
    probes=0
    error=0.
    with CompleteNative(lib) as world:
        for key,row in sorted(admitted.items()):
            cell,*_=load_collision(root,row)
            allocations[key]=world.install_complete(cell)
            ref=Reference(cell.contact)
            for t in cell.contact[::max(1,len(cell.contact)//128)]:
                x,y,z=t.astype(np.float64).mean(axis=0)
                if not key[0]*64+.01<x<(key[0]+1)*64-.01 or not key[1]*64+.01<z<(key[1]+1)*64-.01:
                    continue
                status,value=world.height(x,z)
                expected=ref.at(x,z)
                require(status==2 and abs(value-expected)<=.00002,
                        f"complete native height parity {key}")
                probes+=1
                error=max(error,abs(value-expected))
            world.remove(key)
        # Roll all feasible 3x3 halos through one native owner. Never
        # install all 81 in the 64-cell native storage simultaneously.
        resident={}
        seen=set()
        installations=evictions=hits=halos=0
        peak_native=0
        def move(center):
            nonlocal installations,evictions,peak_native
            x,z=center
            need={(a,b) for a in range(x-1,x+2) for b in range(z-1,z+2)}
            if not need.issubset(admitted):return False
            for key in set(resident)-need:
                world.remove(key)
                del resident[key]
                evictions+=1
            for key in sorted(need-set(resident)):
                cell,*_=load_collision(root,admitted[key])
                native=world.install_complete(cell)
                require(native==allocations[key],"complete native allocation instability")
                resident[key]=cell
                installations+=1
                seen.add(key)
            peak_native=max(peak_native,sum(allocations[k] for k in resident))
            require(len(resident)==9,"complete native halo ownership")
            return True
        for z in range(-3,4):
            for x in (range(-3,4) if z%2 else range(3,-4,-1)):
                key=x,z
                if not move(key):continue
                halos+=1
                for X,Z,*_ in resident[key].ground:
                    if x*64+1.1<X<(x+1)*64-1.1 and z*64+1.1<Z<(z+1)*64-1.1:
                        require(world.drive(float(X),float(Z)).blocked==2,
                                "complete building collision missing")
                        hits+=1
        walked=0.
        spawn=None
        if move((0,0)):
            candidates=sorted(((x,z) for x in range(5,60,2) for z in range(5,60,2)),
                              key=lambda p:(p[0]-32)**2+(p[1]-32)**2)
            spawn=next((p for p in candidates if world.drive(*p).ready),None)
            require(spawn,"complete safe spawn missing")
            for k in list(resident):world.remove(k)
            resident.clear()
            world.reset_observer(*spawn)
            require(move((0,0)),"complete spawn halo")
            initial=world.walk(0,0,.05)
            require(initial.ready,"complete spawn walking contact")
            for direction in ((0,-.65),(.65,0),(0,.65),(-.65,0)):
                for _ in range(60):
                    current=world.walk(*direction,.05)
                    if current.distance-initial.distance>.2:break
                walked=current.distance-initial.distance
                if walked>.2:break
            require(walked>.2,"complete native movement did not advance")
        for k in list(resident):world.remove(k)
    actual_halos=[]
    for x,z in ((x,z) for z in range(-3,4) for x in range(-3,4)):
        keys=[(a,b) for a in range(x-1,x+2) for b in range(z-1,z+2)]
        if not all(k in admitted for k in keys):continue
        # Replace modeled native capacities with actual receipts while
        # leaving the explicit, unmeasured CPU/GPU charges unchanged.
        adjusted=[]
        for k in keys:
            r=admitted[k]
            native=r["contactTriangles"]*60+r["groundBoxes"]*64+r["airBoxes"]*80+4096
            adjusted.append((r["residentModelBytes"]-native+allocations[k],
                             r["requestModelBytes"]-r["residentModelBytes"]))
        final=sum(a for a,_ in adjusted)
        peak=max(final+b for _,b in adjusted)
        actual_halos.append(dict(x=x,z=z,nativeBytes=sum(allocations[k] for k in keys),
                                 adjustedModelPeak=peak,withinBudget=peak<=HALO_BUDGET and
                                 all(a+b<=REQUEST_BUDGET for a,b in adjusted)))
    return dict(nativeAcceptedCells=len(allocations),nativeHeightProbes=probes,
                maximumNativeHeightError=error,rollingHalos=halos,rollingUniqueCells=len(seen),
                installs=installations,evictions=evictions,buildingCollisionProbes=hits,
                peakNativeHaloBytes=peak_native,maximumNativeCellBytes=max(allocations.values()),
                adjustedReadyHalos=sum(q["withinBudget"] for q in actual_halos),
                walkedMeters=walked,spawn=spawn,halos=actual_halos)


def run(root,foundation,lib,out):
    started=time.monotonic()
    m,rows=verify_pack(root,foundation)
    result=native_check(root,rows,lib)
    report=dict(schema="nyc-v15-complete-urban-verification.v1",status="diagnostic-only",
                sourceCompleteSHA256=sha((root/"complete.json").read_bytes()),
                admittedCells=m["totals"]["admittedCells"],modeledReadyHalos=m["modeledReadyHalos"],
                elapsedSeconds=time.monotonic()-started,**result,
                limitations=["actual CPU native installation and movement, no Metal or device result",
                             "GPU portion of adjusted residency is modeled",
                             "no street props, roof/paint/vegetation or production world activation"])
    out.parent.mkdir(parents=True,exist_ok=True)
    out.write_text(json.dumps(report,separators=(",",":"),allow_nan=False))
    print(json.dumps({k:v for k,v in report.items() if k!="halos"}))


if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("root","foundation","library","output"):
        p.add_argument(n,type=Path)
    a=p.parse_args()
    run(a.root,a.foundation,a.library,a.output)
