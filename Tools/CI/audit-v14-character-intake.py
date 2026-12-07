#!/usr/bin/env python3
"""Audit real staged character and motion inputs. Never install unretargeted rigs.
Preserve source names, hierarchy and authored channel order. The report is
build evidence, not a replacement character asset or a runtime acceptance.
"""
import argparse,hashlib,json,math,re,struct,sys,zipfile
from pathlib import Path,PurePosixPath
LOCK=Path(__file__).with_name("v14-character-intake-lock.json")
def need(x,m):
    if not x:raise ValueError(m)
def sha(data):return hashlib.sha256(data).hexdigest()
def exact(z,row):
    p=row["path"];need(not PurePosixPath(p).is_absolute() and ".." not in PurePosixPath(p).parts,"unsafe source path")
    matches=[i for i in z.infolist() if not i.is_dir() and (i.filename==p or i.filename.endswith("/"+p))]
    need(len(matches)==1 and matches[0].file_size==row["bytes"] and 0<row["bytes"]<2*1024*1024,"source extent "+p)
    data=z.read(matches[0]);need(sha(data)==row["sha256"],"source digest "+p);return data
def glb(data,row,dependencies):
    need(len(data)>=20 and struct.unpack_from("<4sII",data)==(b"glTF",2,len(data)),"GLB header")
    cursor=12;chunks=[]
    while cursor<len(data):
        need(cursor+8<=len(data),"GLB chunk header")
        n,kind=struct.unpack_from("<II",data,cursor);cursor+=8
        need(n%4==0 and cursor+n<=len(data),"GLB chunk extent")
        chunks.append((kind,data[cursor:cursor+n]));cursor+=n
    need(cursor==len(data) and chunks and chunks[0][0]==0x4e4f534a and len(chunks)<=2,"GLB chunk layout")
    doc=json.loads(chunks[0][1]);need(doc["asset"]["version"]=="2.0","GLB version")
    nodes=doc["nodes"];skins=doc["skins"];animations=doc["animations"];access=doc["accessors"]
    need(len(skins)==row["skins"] and len(animations)==row["clips"],"GLB authored clip count")
    need(0<len(nodes)<=1024 and len(access)<=8192,"GLB bounds")
    bin_size=len(chunks[1][1]) if len(chunks)>1 and chunks[1][0]==0x004e4942 else 0
    for buf in doc.get("buffers",[]):
        need("uri" not in buf and 0<buf["byteLength"]<=bin_size,"GLB embedded buffer")
    for image in doc.get("images",[]):
        if "uri" in image:
            uri=str(PurePosixPath(row["path"]).parent/PurePosixPath(image["uri"]))
            need(uri in dependencies,"unverified external image "+uri)
    bones=[]
    for skin in skins:
        ids=skin["joints"];need(len(ids)>0 and len(ids)==len(set(ids)) and all(type(i)==int and 0<=i<len(nodes) for i in ids),"skin joints")
        if "inverseBindMatrices" in skin:
            i=skin["inverseBindMatrices"];need(0<=i<len(access) and access[i]["type"]=="MAT4" and access[i]["count"]==len(ids),"inverse bind matrices")
        bones.append([nodes[i].get("name",str(i)) for i in ids])
    clips=[]
    for a in animations:
        samplers=a["samplers"];channels=a["channels"];need(samplers and channels,"empty clip")
        for ch in channels:
            si=ch["sampler"];target=ch["target"]
            need(0<=si<len(samplers) and 0<=target["node"]<len(nodes) and target["path"] in ("translation","rotation","scale","weights"),"clip target")
        frames=0;duration=0
        for s in samplers:
            i,o=s["input"],s["output"];need(0<=i<len(access) and 0<=o<len(access),"clip accessor")
            a0,a1=access[i],access[o];need(a0["type"]=="SCALAR" and a0["componentType"]==5126 and 0<a0["count"]<=100000,"clip input")
            need(a1["count"]>0 and s.get("interpolation","LINEAR") in ("LINEAR","STEP","CUBICSPLINE"),"clip output")
            frames=max(frames,a0["count"])
            if a0.get("max") and a0.get("min"):
                end=a0["max"][0]-a0["min"][0];need(math.isfinite(end) and end>=0,"clip time");duration=max(duration,end)
        clips.append(dict(name=a.get("name",""),channels=len(channels),maxKeyframes=frames,durationSeconds=duration))
    return dict(path=row["path"],sha256=row["sha256"],skins=bones,clips=clips,meshCount=len(doc.get("meshes",[])),license=row["license"],runtimeAdmitted=False,reason="separate stylized skinned asset; retarget/visual review required")
def bvh(data,row):
    txt=data.decode("utf-8-sig")
    h,sep,m=txt.partition("MOTION")
    need(sep and h.strip().startswith("HIERARCHY"),"BVH hierarchy")
    tokens=re.findall(r"[^\s{}]+|[{}]",h)
    i=0;joints=[];channels=[]
    def take():
        nonlocal i
        need(i<len(tokens),"truncated BVH hierarchy")
        t=tokens[i];i+=1;return t
    def expect(v):need(take()==v,"expected "+v)
    def vec():
        v=[float(take()) for _ in range(3)]
        need(all(math.isfinite(x) and abs(x)<1e6 for x in v),"BVH finite offset")
        return v
    def joint(parent,root=False):
        expect("ROOT" if root else "JOINT");name=take();expect("{");expect("OFFSET");offset=vec()
        expect("CHANNELS");n=int(take());need(0<n<=6,"BVH channel count")
        cs=[take() for _ in range(n)];allowed={a+b for a in "XYZ" for b in ("position","rotation")}
        need(len(set(cs))==n and set(cs)<=allowed,"BVH channel order")
        idx=len(joints);need(idx<256,"BVH skeleton bound");joints.append(dict(name=name,parent=parent,offset=offset,channels=cs));channels.extend(cs)
        while i<len(tokens) and tokens[i]!="}":
            if tokens[i]=="JOINT":joint(idx)
            elif tokens[i]=="End":
                expect("End");expect("Site");expect("{");expect("OFFSET");joints[idx].setdefault("ends",[]).append(vec());expect("}")
            else:raise ValueError("unexpected BVH hierarchy token "+tokens[i])
        expect("}")
    expect("HIERARCHY");joint(-1,True);need(i==len(tokens),"BVH hierarchy trailing tokens")
    mm=re.match(r"\s*Frames\s*:\s*(\d+)\s*Frame\s+Time\s*:\s*([^\s]+)\s*",m)
    need(mm is not None,"BVH frame header")
    frames=int(mm[1]);dt=float(mm[2]);need(0<frames<=100000 and math.isfinite(dt) and 0<dt<=1,"BVH frame dimensions")
    cols=len(channels);need(0<cols<=1536 and frames*cols<=3_000_000,"BVH numeric extent")
    # Validate every sample and preserve the actual authored channel order.
    values=m[mm.end():].split();need(len(values)==frames*cols,"BVH motion sample count")
    low=[math.inf]*cols;high=[-math.inf]*cols
    for k,word in enumerate(values):
        x=float(word);need(math.isfinite(x) and abs(x)<1e7,"BVH invalid sample")
        j=k%cols;low[j]=min(low[j],x);high[j]=max(high[j],x)
    return dict(path=row["path"],sha256=row["sha256"],joints=joints,channels=cols,frames=frames,frameTime=dt,durationSeconds=max(0,frames-1)*dt,channelMin=low,channelMax=high,
        license=row["license"],runtimeAdmitted=False,reason="BVH hierarchy/rotation order must be retargeted to native 15-bone skeleton; root motion stays under simulation control")
def main():
    p=argparse.ArgumentParser();p.add_argument("staging",type=Path);p.add_argument("report",type=Path);args=p.parse_args()
    lock=json.loads(LOCK.read_text());need(lock["schema"]==1,"lock version")
    models=[];motions=[];dependencies={x["path"] for x in lock["files"] if x["kind"]=="dependency"}
    provenance=[]
    for row in lock["files"]:
        with zipfile.ZipFile(args.staging/row["archive"]) as z:data=exact(z,row)
        if row["kind"]=="model":models.append(glb(data,row,dependencies))
        elif row["kind"]=="animation":motions.append(bvh(data,row))
        else:provenance.append(dict(path=row["path"],sha256=row["sha256"],bytes=len(data),license=row["license"]))
    need(len(models)==13 and len(motions)==7 and sum(len(m["clips"]) for m in models)==416,"source inventory")
    result=dict(schema=1,sourceCommit=lock["sourceCommit"],sourceFiles=len(lock["files"]),models=models,motions=motions,provenance=provenance,nativeRigBones=15,runtimeAdmitted=0)
    args.report.parent.mkdir(parents=True,exist_ok=True);args.report.write_text(json.dumps(result,indent=2)+"\n")
    print("V14_CHARACTER_SOURCE_AUDIT PASS",json.dumps(dict(models=len(models),clips=sum(len(m["clips"]) for m in models),motionFiles=len(motions),motionFrames=sum(m["frames"] for m in motions),skeletonJointCounts=sorted({len(m["joints"]) for m in motions}),runtimeAdmitted=0)))
if __name__=="__main__":main()
