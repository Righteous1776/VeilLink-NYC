"""Audit the actual pinned primary halo transition domain.

The 49 possible centers and 312 neighboring directions are geometry
possibilities, not a guarantee of available source ownership. Apply the
same unresolved-massing and overlap admission policy as the Swift review.
A modeled pass is not a physical walking or Metal completion result.
"""
import argparse
from collections import Counter,deque
import hashlib
import json
from pathlib import Path

LIMIT=128*1024*1024
PRESENTATION=256*1024
# Explicit conservative fixed resource allowance for the model, not measured
# Metal or process RSS. The runtime checks actual allocation sizes.
SHARED=12*1024*1024
PINS={
    "ownership":"d53a7cec22f464e7e531705e7cf49ce3ab91352e7b8cd0574df48ea924fde8f5",
    "staging":"1ef383432449bc47873cb43f647696b49a917c844770959700b74c25cf596a06",
    "paint":"9c142bd920357e2caf712b8b6164d5872d36f6e19e3e82abe6da279de1740a30",
    "street":"a3a56fb91dda28e426fc8dfababda95cb504de6713c46a6d1173619913fc9036",
    "trees":"ee90ad34c013ea9b21038d562dae125537b150329d9d21c0e9bff44ea8ce873d",
}
DOMAIN={(x,z) for x in range(-4,5) for z in range(-4,5)}
CENTERS={(x,z) for x in range(-3,4) for z in range(-3,4)}

def require(ok,reason):
    if not ok:raise ValueError(reason)

def read(path,key):
    raw=path.read_bytes()
    require(len(raw)<=8*1024*1024 and hashlib.sha256(raw).hexdigest()==PINS[key],key+" pin")
    return json.loads(raw)

def index(rows):
    out={(r["x"],r["z"]):r for r in rows}
    require(len(rows)==81 and set(out)==DOMAIN,"81-cell source identity")
    return out

def halo(center):
    x,z=center
    return {(x+a,z+b) for a in (-1,0,1) for b in (-1,0,1)}

def neighbors(center):
    x,z=center
    return sorted((x+a,z+b) for a in (-1,0,1) for b in (-1,0,1)
                  if (a or b) and (x+a,z+b) in CENTERS)

def costs(staging,paint,street,trees):
    scenario=[s for s in staging["scenarios"] if s["alignmentBytes"]==65536
              and s["keyAllowanceBytes"]==128]
    require(len(scenario)==1,"staging model")
    base=index(scenario[0]["cells"])
    marks=index(paint["paintCells"])
    furniture=index(street["cells"])
    vegetation=index(trees["cells"])
    out={}
    for k in sorted(DOMAIN):
        b,p,s,t=base[k],marks[k],furniture[k],vegetation[k]
        # Match the exact native preflight allowances; retained overlay
        # charges are conservatively modeled as their request upper bounds.
        paint_charge=p["bytes"]+96*p["triangles"]+64*p["fragments"]+65536
        street_charge=s["bytes"]+96*s["triangles"]+64*s["instances"]+1024*s["solids"]+65536
        tree_charge=65536+1008*len(t["poses"])+1168*len(t["solids"])
        extra=paint_charge+street_charge+tree_charge
        require(0<b["finalBytes"]<=b["requestBytes"]<=20*1024*1024 and extra>=0,
                "cell cost extent")
        out[k]=(b["finalBytes"]+extra,b["requestBytes"]+extra)
    return out

def plan(old,new,cost):
    source,target=halo(old),halo(new)
    entering=target-source
    charged=SHARED+sum(cost[k][0] for k in source)+PRESENTATION
    peak=charged
    order=sorted(entering,key=lambda k:(-(cost[k][1]-cost[k][0]),k))
    for k in order:
        resident,request=cost[k]
        peak=max(peak,charged+request)
        charged+=resident
    peak=max(peak,charged+PRESENTATION)
    return peak,order

def audit(ownership,staging,paint,street,trees):
    own=index(ownership["cells"])
    qualified={k for k,r in own.items() if "unresolved-massing" not in r["blockers"]}
    allowed={k for k in CENTERS if halo(k)<=qualified}
    require((0,0) in allowed,"primary spawn halo")
    cost=costs(staging,paint,street,trees)
    graph={k:set() for k in CENTERS}
    rows=[]
    counts=Counter()
    for a in sorted(CENTERS):
        for b in neighbors(a):
            peak,order=plan(a,b,cost)
            status=("ownership" if a not in allowed or b not in allowed else
                    "budget" if peak>LIMIT else "modeled-overlap")
            if status=="modeled-overlap":graph[a].add(b)
            counts[status]+=1
            rows.append(dict(source=list(a),target=list(b),status=status,
                             overlapPeak=peak,enteringOrder=[list(k) for k in order]))
    require(len(rows)==312,"directed edge count")
    reachable={(0,0)}
    pending=deque(reachable)
    while pending:
        a=pending.popleft()
        for b in sorted(graph[a]-reachable):
            reachable.add(b);pending.append(b)
    require(reachable<=allowed,"reachable center ownership")
    result=dict(schema="nyc-v15-primary-halo-audit.v1",status="diagnostic-only",
                sourcePins=PINS,possibleCenters=49,qualifiedCells=len(qualified),
                ownershipQualifiedCenters=len(allowed),modeledReachableCenters=len(reachable),
                directedEdges=dict(counts),maximumModeledPeak=max((r["overlapPeak"] for r in rows
                    if r["status"]=="modeled-overlap"),default=0),
                southFromSpawn=next(r for r in rows if r["source"]==[0,0] and r["target"]==[0,-1]),
                reachable=[list(k) for k in sorted(reachable)],
                ownershipHeld=[list(k) for k in sorted(CENTERS-allowed)],
                sharedModelBytes=SHARED,presentationAllowance=PRESENTATION,budgetBytes=LIMIT,
                limitations=["model only, not measured device memory",
                             "no route inside cells or seam crossing guarantee",
                             "no default activation"],edges=rows)
    return result

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for name in (*PINS,"output"):p.add_argument(name,type=Path)
    a=p.parse_args()
    result=audit(*(read(getattr(a,k),k) for k in PINS))
    a.output.parent.mkdir(parents=True,exist_ok=True)
    a.output.write_text(json.dumps(result,separators=(",",":")))
    print(json.dumps({k:v for k,v in result.items() if k not in ("edges","sourcePins")}))
