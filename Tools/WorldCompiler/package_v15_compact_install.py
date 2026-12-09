"""Produce a self-contained *candidate* compact city install resource tree.

The current diagnostic intentionally retains both original and compact
visual resources. Preserve source manifests for independent identity
validation, not the duplicate expanded visual payloads. Foundation
obstacle records are extracted byte-for-byte into bounded sidecars.
No original input is deleted or modified; no app packaging is performed.
"""
import argparse
from collections import Counter
import json
import os
from pathlib import Path
import struct
import tempfile

from analyze_v15_complete_stream_residency import EXPECTED
from package_v15_flat_layers import parent,source_layer
from assemble_v15_road_ground_authority import rows_by_cell
from v15_contact_storage_codec import decode as decode_contact,validate_geometry,MAX_FILE
from v15_urban_sources import sha,read_bytes

SCHEMA="nyc-v15-compact-install-candidate.v1"
OBSTACLE_SCHEMA="nyc-v15-native-obstacles.v1"
FACE_REVISION="ba0850c2aaa28836f53df7466ef1371364b88eb8d7edc473d0b76acbdeec5377"
FLAT_REVISION="d42c70e1a5d56e378ff54a56b8f6336c555a0ca643dbfb1b110a7536949d0585"
BUDGET_REVISION="548a3fbc58758c6c752d49b1e5b808f81fdd430e1634357169190a6f7e6eb828"
CONTACT_REVISION="42f1d0b7483ea0e728875fbdbde7325607e018091b8aa9f99878f2f8051397dc"
OBSTACLE_MAGIC=b"NYCOBS01"
OBSTACLE_HEADER=struct.Struct("<8sii4I")
MAX_OBSTACLES=8000
MAX_OBSTACLE_FILE=OBSTACLE_HEADER.size+MAX_OBSTACLES*56
MAX_METADATA=8*1024*1024


def require(ok,label):
    if not ok:
        raise ValueError(label)


def pinned(path,expected):
    raw=path.read_bytes()
    require(0<len(raw)<=MAX_METADATA and sha(raw)==expected,"install pinned "+path.name)
    return raw,json.loads(raw)


def source_record(path,entry,limit):
    require(not path.is_symlink() and path.is_file(),"install regular input "+str(path))
    return read_bytes(path,entry["bytes"],entry["sha256"],limit)


def obstacle_payload(raw,row):
    n,g,a,b,p=row["foundationTriangles"],row["groundBoxes"],row["airBoxes"],row["buildingTriangles"],row["padTriangles"]
    require(0<=g<=a<=MAX_OBSTACLES and n==b+p and 0<=n<=131072,"install obstacle counts")
    begin=36+n*48
    require(len(raw)==begin+g*24+a*32 and sha(raw)==row["foundationSHA256"],
            "install source foundation identity")
    payload=raw[begin:]
    return OBSTACLE_HEADER.pack(OBSTACLE_MAGIC,row["x"],row["z"],g,a,b,p)+payload


def decode_obstacles(data,row):
    require(OBSTACLE_HEADER.size<=len(data)<=MAX_OBSTACLE_FILE,"install obstacle extent")
    expected=(OBSTACLE_MAGIC,row["x"],row["z"],row["groundBoxes"],row["airBoxes"],
              row["buildingTriangles"],row["padTriangles"])
    require(OBSTACLE_HEADER.unpack_from(data)==expected,"install obstacle header")
    g,a=row["groundBoxes"],row["airBoxes"]
    require(len(data)==OBSTACLE_HEADER.size+g*24+a*32,"install obstacle payload span")
    return data[OBSTACLE_HEADER.size:]


class Tree:
    def __init__(self,root):
        self.root=root
        self.files={}
        self.totals=Counter()

    def write(self,name,data,category):
        path=Path(name)
        require(not path.is_absolute() and ".." not in path.parts and name not in self.files,
                "install output path")
        target=self.root/path
        target.parent.mkdir(parents=True,exist_ok=True)
        target.write_bytes(data)
        self.files[name]=dict(path=name,bytes=len(data),sha256=sha(data),category=category)
        self.totals[category]+=len(data)

    def input(self,src,name,entry,limit,category):
        self.write(name,source_record(src,entry,limit),category)

    def finish(self):
        actual={str(p.relative_to(self.root)) for p in self.root.rglob("*") if p.is_file()}
        require(actual==set(self.files),"install unexpected output")
        for name,row in self.files.items():
            p=self.root/name
            require(not p.is_symlink() and p.stat().st_size==row["bytes"] and sha(p.read_bytes())==row["sha256"],
                    "install final file verification")
        require(sum(self.totals.values())==sum(r["bytes"] for r in self.files.values()),"install file accounting")


def disk_bytes(root):
    files=[p for p in root.rglob("*") if p.is_file()]
    require(all(not p.is_symlink() for p in files),"install source tree symlink")
    return sum(p.stat().st_size for p in files)


def assemble(complete,face,flat,contacts,budget,out):
    m,rows=parent(complete)
    face_raw,face_manifest=pinned(face/"face-roads.json",FACE_REVISION)
    flat_raw,flat_manifest=pinned(flat/"flat-layers.json",FLAT_REVISION)
    budget_raw,budget_manifest=pinned(budget/"receipt.json",BUDGET_REVISION)
    contact_raw,cm=pinned(contacts/"contacts.json",CONTACT_REVISION)
    require(face_manifest["schema"]=="nyc-v15-face-constant-roads.v1" and
            flat_manifest["schema"]=="nyc-v15-flat-layers.v1" and
            cm["schema"]=="nyc-v15-contact-storage.v1" and
            all(j["status"]=="candidate-not-active" and j["sourceCompleteSHA256"]==EXPECTED
                for j in (face_manifest,flat_manifest,cm)),"install compact manifest ancestry")
    require(budget_manifest["schema"]=="nyc-v15-combined-visual-residency.v1" and
            budget_manifest["status"]=="diagnostic-only" and budget_manifest["sourceCompleteSHA256"]==EXPECTED
            and budget_manifest["sourceFaceSHA256"]==FACE_REVISION
            and budget_manifest["sourceFlatSHA256"]==FLAT_REVISION,"install budget ancestry")
    require(cm["sourceAuthoritySHA256"]==m["sourceAuthoritySHA256"]==flat_manifest["sourceAuthoritySHA256"],
            "install authority")
    fr=rows_by_cell(face_manifest,"install face")
    fl=rows_by_cell(flat_manifest,"install flat")
    cr=rows_by_cell(cm,"install contact")
    require(not out.exists(),"install output exists")
    out.parent.mkdir(parents=True,exist_ok=True)
    baseline=disk_bytes(complete)+disk_bytes(face)+disk_bytes(flat)+len(budget_raw)+65
    old_visual=old_contact=0
    obstacle_rows=[]
    with tempfile.TemporaryDirectory(dir=out.parent) as temporary:
        stage=Path(temporary)/"NativeWorld"
        stage.mkdir()
        tree=Tree(stage)
        old="V15CompleteUrban/"
        new="V15CompactUrban/"
        tree.write(old+"complete.json",(complete/"complete.json").read_bytes(),"sourceMetadata")
        for name,key in (("curve-roads.json","roadParentSHA256"),("indexed.json","roadIndexSHA256"),
                         ("materials.json","materialTableSHA256")):
            data,_=pinned(complete/"Roads"/name,m[key])
            tree.write(old+"Roads/"+name,data,"sourceMetadata")
        mat,_=pinned(face/"materials.json",m["materialTableSHA256"])
        tree.write(new+"FaceRoads/materials.json",mat,"compactMetadata")
        tree.write(new+"FaceRoads/face-roads.json",face_raw,"compactMetadata")
        tree.write(new+"FlatLayers/flat-layers.json",flat_raw,"compactMetadata")
        tree.write(new+"Contacts/contacts.json",contact_raw,"compactMetadata")
        tree.write(new+"Budget/receipt.json",budget_raw,"budget")
        tree.write(new+"Budget/receipt.sha256",(BUDGET_REVISION+"\n").encode(),"budget")
        for (x,z),row in sorted(rows.items(),key=lambda p:(p[0][1],p[0][0])):
            stem=f"{x}_{z}"
            face_row,flat_row,contact=fr[x,z],fl[x,z],cr[x,z]
            require(face_row["status"]=="face-constant-candidate" and
                    flat_row["status"]==contact["status"]=="admitted" and
                    face_row["sourceRoadGeometrySHA256"]==contact["sourceRoadGeometrySHA256"]==row["roadGeometrySHA256"]
                    and face_row["sourceContactSHA256"]==contact["sourceContactSHA256"]==row["contactSHA256"]
                    and flat_row["terrainSHA256"]==contact["terrainSHA256"]==row["terrainSHA256"],
                    "install cell identity")
            require(face_row["triangles"]==row["roadTriangles"] and
                    face_row["contactTriangles"]==contact["triangles"]==row["contactTriangles"] and
                    len(face_row["pages"])==row["roadPages"],"install cell counts")
            for index,p in enumerate(face_row["pages"]):
                require(p["page"]==index and p["file"]==f"{stem}_p{index}.fcr","install face filename")
                tree.input(face/p["file"],new+"FaceRoads/"+p["file"],p,2*1024*1024,"compactRoad")
            for label,kind,count_key,hash_key in (("context",1,"contextTriangles","contextSHA256"),
                                                 ("foundation",2,"foundationTriangles","foundationSHA256")):
                entry=flat_row[label]
                require(entry["file"]==f"{stem}_{label}.flt" and entry["kind"]==kind and
                        entry["triangles"]==row[count_key] and entry["sourcePayloadSHA256"]==row[hash_key],
                        "install flat identity")
                tree.input(flat/entry["file"],new+"FlatLayers/"+entry["file"],entry,8*1024*1024,"compactFlat")
            contact_source=read_bytes(complete/"Contact"/row["contactFile"],row["contactBytes"],row["contactSHA256"],131072*36)
            require(contact["sourceContactBytes"]==len(contact_source),"install contact byte receipt")
            require(contact["mode"] in ("raw","blocked") and
                    contact["file"]==stem+(".ctp" if contact["mode"]=="blocked" else ".tri"),"install contact filename")
            data=source_record(contacts/contact["file"],contact,MAX_FILE)
            if contact["mode"]=="blocked":
                decoded,infos=decode_contact(data,x,z)
                counts=Counter(str(b.mode) for b in infos)
                require(dict(counts)==contact["blockModes"] and len(infos)==contact["blocks"],
                        "install contact block receipt")
            else:
                decoded=data;validate_geometry(decoded,x,z)
                require(contact["blocks"]==0 and not contact["blockModes"],"install raw receipt")
            require(decoded==contact_source and len(data)<=len(decoded),"install exact contact parity")
            tree.write(new+"Contacts/"+contact["file"],data,"compactContact")
            visual,source,_=source_layer(complete,row,2)
            require(len(visual)==row["foundationTriangles"]*48,"install original visual count")
            ob=obstacle_payload(source,row)
            require(decode_obstacles(ob,row)==source[36+len(visual):],"install exact obstacle parity")
            name=stem+".obs"
            tree.write(new+"Native/"+name,ob,"nativeObstacle")
            obstacle_rows.append(dict(x=x,z=z,status="admitted",terrainSHA256=row["terrainSHA256"],
                sourceFoundationSHA256=row["foundationSHA256"],file=name,sha256=sha(ob),bytes=len(ob),
                groundBoxes=row["groundBoxes"],airBoxes=row["airBoxes"],buildingTriangles=row["buildingTriangles"],
                padTriangles=row["padTriangles"],obstaclePayloadSHA256=sha(ob[OBSTACLE_HEADER.size:])))
            old_visual+=row["roadEncodedBytes"]+row["contextBytes"]+len(visual)
            old_contact+=len(contact_source)
        obstacles=dict(schema=OBSTACLE_SCHEMA,status="candidate-not-active",sourceCompleteSHA256=EXPECTED,
            sourceAuthoritySHA256=m["sourceAuthoritySHA256"],cells=obstacle_rows,
            totals=dict(cells=len(obstacle_rows),bytes=sum(r["bytes"] for r in obstacle_rows),
                        groundBoxes=sum(r["groundBoxes"] for r in obstacle_rows),
                        airBoxes=sum(r["airBoxes"] for r in obstacle_rows)))
        obstacle_raw=json.dumps(obstacles,separators=(",",":"),allow_nan=False).encode()
        tree.write(new+"Native/obstacles.json",obstacle_raw,"compactMetadata")
        tree.finish()
        size=sum(tree.totals.values())
        require(len(obstacle_rows)==81 and size<baseline and old_contact==m["totals"]["contactBytes"],
                "install complete accounting")
        report=dict(schema=SCHEMA,status="candidate-not-active",sourceCompleteSHA256=EXPECTED,
            sourceFaceSHA256=FACE_REVISION,sourceFlatSHA256=FLAT_REVISION,sourceBudgetSHA256=BUDGET_REVISION,
            sourceContactStorageSHA256=sha(contact_raw),sourceObstacleSHA256=sha(obstacle_raw),
            baselineDiagnosticPayloadBytes=baseline,candidatePayloadBytes=size,
            sourceVisualPayloadOmittedBytes=old_visual,rawContactPayloadOmittedBytes=old_contact,
            categoryBytes=dict(tree.totals),files=[tree.files[k] for k in sorted(tree.files)],
            limitations=["counts only these resource trees, not the installed application or IPA",
                         "original visual and contact payload omitted from candidate, never deleted from source",
                         "candidate requires native-sidecar reader and revised staging admission",
                         "existing combined budget receipt is provenance only, not authorization to use the new storage decoder",
                         "not production activation"])
        receipt=json.dumps(report,separators=(",",":"),allow_nan=False).encode()
        (stage/"compact-install.json").write_bytes(receipt)
        os.rename(stage,out)
    print(json.dumps({k:v for k,v in report.items() if k!="files"}))
    print("compact install manifest SHA256 "+sha(receipt))


if __name__=="__main__":
    p=argparse.ArgumentParser()
    for n in ("complete","face","flat","contacts","budget","output"):p.add_argument(n,type=Path)
    a=p.parse_args()
    assemble(a.complete,a.face,a.flat,a.contacts,a.budget,a.output)
