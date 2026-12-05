#!/usr/bin/env python3
"""Strict V7 proof fixture/actual artifact verifier. Does not manufacture evidence.
A08 must supply expected run scope from native runner, and genuine readbacks.
JSONL is evidence, not a cryptographic attestation of the device.
"""
import argparse, hashlib, json, re, sys, uuid
from pathlib import Path

def require(ok, reason):
    if not ok: raise ValueError(reason)
def integer(v):
    return type(v) is int and 0 <= v <= 2**64-1
def uid(v):
    try: return str(uuid.UUID(v)).lower()==v.lower()
    except (ValueError,AttributeError,TypeError): return False
def read_jsonl(path):
    require(path.is_file() and path.stat().st_size<=2*1024*1024,"missing/oversized journal")
    data=path.read_bytes()
    require(data.endswith(b"\n"),"truncated journal")
    def pairs(items):
        d={}
        for k,v in items:
            require(k not in d,"duplicate key")
            d[k]=v
        return d
    rows=[json.loads(line,object_pairs_hook=pairs,parse_constant=lambda _: (_ for _ in ()).throw(ValueError("nonfinite JSON"))) for line in data.splitlines()]
    require(len(rows)>1 and all(isinstance(r,dict) for r in rows),"invalid journal")
    return rows
def verify(path,artifacts,session,generation,epoch,viewport,width,height,backend):
    require(uid(session) and all(integer(v) for v in (generation,epoch,viewport,width,height)),"invalid expected identity")
    require(width>64 and height>64 and width<=16384 and height<=16384 and backend in ("webgpu","webgl2"),"invalid expected full viewport")
    header,*rows=read_jsonl(path)
    require(header.get("schema")==2 and str(header.get("sessionID","")).lower()==session.lower(),"wrong session")
    require(all(header.get(k)==0 and type(header.get(k)) is int for k in ("droppedNormal","droppedCritical","rejected")) and header.get("storageError") is False,"incomplete journal")
    lastseq=lastmono=lastactive=0
    visuals={}; checkpoints={}; beats=[]; lastframe=lasttoken=lasttick=0; lastcp=0; valid_receipt=False
    for row in rows:
        require(row.get("schema")==2 and row.get("source")=="native" and str(row.get("sessionID","")).lower()==session.lower(),"foreign or nonnative row")
        seq,mono,active=(row.get(k) for k in ("seq","monotonicElapsedMs","activeElapsedMs"))
        require(all(integer(v) for v in (seq,mono,active)) and seq==lastseq+1 and mono>=lastmono and lastactive<=active<=mono,"sequence/time gap or regression")
        lastseq,lastmono,lastactive=seq,mono,active
        require(integer(row.get("generation")) and integer(row.get("lifecycleEpoch")),"invalid scope")
        # No fault/recovery in evidence window. A separate recovery acceptance
        # gate must select a clean newly captured journal, not splice sessions.
        require(row.get("code") not in ("fault","recovery","storageError"),"fault/recovery/storage event")
        require(row.get("code") in ("launch","transition","frame","visual","checkpoint","heartbeat","cleanup","pressure","stage","diagnostic"),"unknown event")
        if row["code"] not in ("visual","checkpoint","heartbeat"):continue
        require(row["generation"]==generation and row["lifecycleEpoch"]==epoch,"stale generation or epoch evidence")
        require(row.get("quality")=="original" and row.get("backend")==backend,"wrong backend/quality")
        e=row.get("evidence")
        require(isinstance(e,dict),"missing evidence")
        require((e.get("viewportRevision"),e.get("width"),e.get("height"))==(viewport,width,height),"wrong viewport")
        frame,tick=(e.get(k) for k in ("completedFrames","simulationTick"))
        require(integer(frame) and frame>0 and integer(tick) and tick>0,"bad frame or snapshot tick")
        key=(frame,tick)
        if row["code"]=="visual":
            sid=e.get("visualSampleID"); digest=e.get("artifactSHA256")
            require(uid(sid) and isinstance(digest,str) and re.fullmatch("[a-f0-9]{64}",digest) and sid not in visuals,"bad visual identity")
            p=artifacts/(sid+".rgba")
            require(p.is_file() and not p.is_symlink() and p.stat().st_size==64,"missing pixel artifact")
            pixels=p.read_bytes()
            require(hashlib.sha256(pixels).hexdigest()==digest,"visual artifact hash mismatch")
            luma=[(54*pixels[i]+183*pixels[i+1]+19*pixels[i+2])/256 for i in range(0,64,4)]
            require(e.get("visualEvidence")=="verified" and max(luma)-min(luma)>=3 and max(luma)>=4,"black/unverified visual")
            visuals[sid]=key
        elif row["code"]=="checkpoint":
            n=e.get("checkpointSequence")
            require(integer(n) and n>lastcp and n not in checkpoints,"invalid checkpoint sequence")
            lastcp=n;checkpoints[n]=key
        else:
            submitted,token=e.get("submittedFrames"),e.get("requestToken")
            require(row.get("state") in ("proving","running") and e.get("completionKind")=="gpu-completed" and
                    integer(submitted) and submitted>=frame and integer(token) and token>lasttoken and
                    frame>lastframe and tick>lasttick,"nonadvancing GPU/tick/probe")
            require(e.get("visualEvidence")=="verified" and visuals.get(e.get("visualSampleID"))==key,"missing correlated visual")
            n=e.get("checkpointSequence")
            if n is not None:
                require(integer(n) and checkpoints.get(n)==key,"checkpoint does not match frame/tick")
                valid_receipt=True
            beats.append(active);lastframe,lasttick,lasttoken=frame,tick,token
    require(len(beats)>=3 and beats[-1]-beats[0]>=8000 and valid_receipt,"insufficient sustained proof or persisted checkpoint")
    return {"verdict":"PASS","samples":len(beats),"activeSpanMs":beats[-1]-beats[0],"lastCompletedFrame":lastframe}
if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("journal",type=Path);p.add_argument("artifacts",type=Path);p.add_argument("--session",required=True)
    for name in ("generation","epoch","viewport","width","height"):p.add_argument("--"+name,type=int,required=True)
    p.add_argument("--backend",choices=["webgl2","webgpu"],required=True)
    a=p.parse_args()
    try:print(json.dumps(verify(a.journal,a.artifacts,a.session,a.generation,a.epoch,a.viewport,a.width,a.height,a.backend)))
    except (ValueError,OSError,TypeError,KeyError,UnicodeError) as error:
        print("FAIL:",error,file=sys.stderr);sys.exit(1)
