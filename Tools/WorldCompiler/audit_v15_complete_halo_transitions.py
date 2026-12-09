"""V15 Batch 01: replay adjacent full-quality halo transitions.

The existing empty-to-halo audit uses measured native allocations plus
modeled GPU allocation and scratch allowances. This tool consumes that
immutable receipt without re-generating or re-installing the geometry.
It distinguishes a fence-first transition from an overlap-preserving
transition and does not claim either is measured GPU/device performance.
"""
import argparse
from collections import Counter, deque
import json
from pathlib import Path

from analyze_v15_complete_stream_residency import EXPECTED, schedule_peak
from compile_v15_complete_urban import HALO_BUDGET, REQUEST_BUDGET
from v15_urban_sources import sha

SCHEMA = "nyc-v15-complete-halo-transition.v1"
CENTERS = {(x, z) for x in range(-3, 4) for z in range(-3, 4)}
CELLS = {(x, z) for x in range(-4, 5) for z in range(-4, 5)}
CARDINAL = ((-1,0),(1,0),(0,-1),(0,1))
DIAGONAL = ((-1,-1),(-1,1),(1,-1),(1,1))
SCENARIOS = {(a,k) for a in (4096,16384,65536) for k in (64,96,128)}


def require(ok, label):
    if not ok:
        raise ValueError(label)


def key(row):
    x,z=row["x"],row["z"]
    require(type(x) is int and type(z) is int, "transition coordinates")
    return x,z


def bounded_int(value, minimum=0, maximum=HALO_BUDGET*81):
    require(type(value) is int and minimum<=value<=maximum,"transition byte extent")
    return value


def keyed(rows, extent):
    result={}
    for row in rows:
        k=key(row)
        require(k in extent and k not in result,"transition duplicate/outside row")
        result[k]=row
    require(set(result)==extent,"transition missing rows")
    return result


def halo(center):
    x,z=center
    require(center in CENTERS,"transition center")
    return {(x+i,z+j) for i in (-1,0,1) for j in (-1,0,1)}


def residency(ids, cells):
    return sum(cells[k]["finalBytes"] for k in ids)


def optimal_load(ids, cells, retained=0):
    """Minimum serial peak under fixed resident/request model.

    The returned resident total includes retained allocations. The
    input set has no duplicates and no resource is freed during loads.
    """
    bounded_int(retained)
    total,peak,order=schedule_peak([(k,cells[k]) for k in sorted(ids)])
    return retained+total, max(retained,retained+peak), order


def validate_scenario(s):
    cells=keyed(s["cells"],CELLS)
    halos=keyed(s["halos"],CENTERS)
    for c in cells.values():
        f=bounded_int(c["finalBytes"],1)
        r=bounded_int(c["requestBytes"],f)
        gpu=bounded_int(c["gpuBufferModel"],1)
        native=bounded_int(c["nativeMeasured"],1)
        phases=[bounded_int(c[k],1) for k in ("decodePeak","layerPeak","nativeInstallPeak")]
        require(gpu+native==f and max(f,*phases)==r,"transition phase accounting")
    for center,h in halos.items():
        ids=halo(center)
        final,peak,order=optimal_load(ids,cells)
        held=sorted(k for k in ids if cells[k]["requestBytes"]>REQUEST_BUDGET)
        reasons=[]
        if held:reasons.append("per-request")
        if final>HALO_BUDGET:reasons.append("final-residency")
        elif peak>HALO_BUDGET:reasons.append("serial-staging")
        require(h["residentBytes"]==final and h["scheduledPeakBytes"]==peak and
                [tuple(k) for k in h["loadOrder"]]==order and
                sorted(tuple(k) for k in h["requestHeldCells"])==held and
                h["reasons"]==reasons and
                h["status"]==("review" if reasons else "within-model"),
                "transition source halo replay")
    require(sum(h["status"]=="within-model" for h in halos.values())==s["halosWithinModel"],
            "transition source scenario totals")
    return cells,halos


def transition(source,target,cells,halos):
    a,b=halo(source),halo(target)
    keep,retire,load=a&b,a-b,b-a
    old=residency(a,cells)
    retained=residency(keep,cells)
    new=residency(b,cells)
    final,fence_peak,order=optimal_load(load,cells,retained)
    union,overlap_peak,overlap_order=optimal_load(load,cells,old)
    require(final==new and union==residency(a|b,cells),"transition set accounting")
    # Fence-first releases every departing cell after the last frame.
    # Source allocation remains charged until actual acknowledgment.
    fence_peak=max(old,fence_peak)
    # Overlap-preserving retains the entire previous halo until the new
    # halo is staged and fully complete. No retiring bytes are credited.
    overlap_peak=max(old,overlap_peak)
    # Do not admit a path from/to a held empty-halo endpoint. A runtime
    # can use a different staged architecture, but this receipt cannot
    # certify that change.
    reasons=[]
    if halos[source]["status"]!="within-model":reasons.append("source-held")
    if halos[target]["status"]!="within-model":reasons.append("target-held")
    oversized=sorted(k for k in load if cells[k]["requestBytes"]>REQUEST_BUDGET)
    if oversized:reasons.append("new-request-held")
    eligible=not reasons
    fence_ok=eligible and fence_peak<=HALO_BUDGET
    overlap_ok=eligible and overlap_peak<=HALO_BUDGET
    require(not overlap_ok or fence_ok,"transition overlap dominance")
    return dict(source=list(source),target=list(target),
                retainedCells=len(keep),retiredCells=len(retire),newCells=len(load),
                sourceBytes=old,targetBytes=new,retainedBytes=retained,
                retiringBytes=residency(retire,cells),unionBytes=union,
                fenceFirstPeakBytes=fence_peak,overlapPeakBytes=overlap_peak,
                fenceFirstLoadOrder=[list(k) for k in order],
                overlapLoadOrder=[list(k) for k in overlap_order],
                oversizedNewCells=[list(k) for k in oversized],
                endpointReasons=reasons,fenceFirstWithinModel=fence_ok,
                overlapWithinModel=overlap_ok,
                classification=("overlap-within-model" if overlap_ok else
                                "fence-first-only" if fence_ok else
                                "endpoint-held" if reasons else "transition-budget-held"))


def pairs(offsets):
    for a in sorted(CENTERS):
        for dx,dz in offsets:
            b=a[0]+dx,a[1]+dz
            if b in CENTERS:
                yield a,b


def connected_components(nodes,edges,field):
    """Strongly connected components: only mutual reachability counts."""
    graph={n:set() for n in nodes}
    for e in edges:
        if e[field]:
            a,b=tuple(e["source"]),tuple(e["target"])
            require(a in graph and b in graph,"transition graph endpoint")
            graph[a].add(b)
    def reachable(start):
        seen={start}
        work=deque([start])
        while work:
            for n in graph[work.popleft()]:
                if n not in seen:
                    seen.add(n)
                    work.append(n)
        return seen
    reach={n:reachable(n) for n in nodes}
    remaining=set(nodes)
    components=[]
    while remaining:
        start=min(remaining)
        component={n for n in reach[start] if start in reach[n]}
        require(component<=remaining,"transition component partition")
        components.append(sorted(component))
        remaining-=component
    return sorted(components,key=lambda c:(-len(c),c))


def summarize_edges(edges):
    counts=Counter(e["classification"] for e in edges)
    eligible=[e for e in edges if not e["endpointReasons"]]
    return dict(directedEdges=len(edges),eligibleEndpointEdges=len(eligible),
                overlapEdges=counts["overlap-within-model"],
                fenceFirstOnlyEdges=counts["fence-first-only"],
                heldEdges=counts["endpoint-held"]+counts["transition-budget-held"],
                peakFenceFirstBytes=max((e["fenceFirstPeakBytes"] for e in eligible),default=0),
                peakOverlapBytes=max((e["overlapPeakBytes"] for e in eligible),default=0))


def analyze(s):
    cells,halos=validate_scenario(s)
    nodes={k for k,h in halos.items() if h["status"]=="within-model"}
    cardinal=[transition(a,b,cells,halos) for a,b in pairs(CARDINAL)]
    diagonal=[transition(a,b,cells,halos) for a,b in pairs(DIAGONAL)]
    require(len(cardinal)==168 and len(diagonal)==144,"transition edge coverage")
    fence=connected_components(nodes,cardinal,"fenceFirstWithinModel")
    overlap=connected_components(nodes,cardinal,"overlapWithinModel")
    # A cell with final allocation alone above the request limit cannot
    # be admitted under a single complete-cell request merely by
    # eliminating scratch. It needs separately bounded subresources.
    held=[k for k,c in cells.items() if c["requestBytes"]>REQUEST_BUDGET]
    final_held=[k for k in held if cells[k]["finalBytes"]>REQUEST_BUDGET]
    scratch_held=sorted(set(held)-set(final_held))
    large_halos=sorted(k for k,h in halos.items() if h["residentBytes"]>HALO_BUDGET)
    return dict(alignmentBytes=s["alignmentBytes"],keyAllowanceBytes=s["keyAllowanceBytes"],
                eligibleEmptyHalos=len(nodes),cardinal=summarize_edges(cardinal),
                diagonal=summarize_edges(diagonal),
                largestFenceFirstComponent=len(fence[0]) if fence else 0,
                largestOverlapComponent=len(overlap[0]) if overlap else 0,
                fenceFirstComponents=[[list(k) for k in c] for c in fence],
                overlapComponents=[[list(k) for k in c] for c in overlap],
                requestHeldCells=[list(k) for k in sorted(held)],
                finalAboveRequestCells=[list(k) for k in sorted(final_held)],
                scratchOnlyRequestHeldCells=[list(k) for k in scratch_held],
                finalAboveGlobalHalos=[list(k) for k in large_halos],
                edges=cardinal+diagonal)


def run(model,output):
    raw=model.read_bytes()
    m=json.loads(raw)
    require(m["schema"]=="nyc-v15-complete-stream-residency-model.v1" and
            m["status"]=="diagnostic-only" and m["sourceCompleteSHA256"]==EXPECTED and
            m["nativeMeasuredCells"]==81 and m["budgetBytes"]==HALO_BUDGET and
            m["requestBudgetBytes"]==REQUEST_BUDGET,"transition parent model")
    require(len(m["scenarios"])==9 and
            {(s["alignmentBytes"],s["keyAllowanceBytes"]) for s in m["scenarios"]}==SCENARIOS,
            "transition scenario coverage")
    scenarios=[analyze(s) for s in m["scenarios"]]
    report=dict(schema=SCHEMA,status="diagnostic-only",sourceModelSHA256=sha(raw),
                sourceCompleteSHA256=EXPECTED,budgetBytes=HALO_BUDGET,
                requestBudgetBytes=REQUEST_BUDGET,scenarios=scenarios,
                limitations=[
                    "model replay, not Apple GPU or device measurement",
                    "fence-first may stall movement and does not preserve the outgoing full halo",
                    "overlap retains all old cells until new cells have been admitted",
                    "serial optimal order is hypothetical; existing runtime may use a different order",
                    "no source asset changes, no automatic budget or quality change"])
    output.parent.mkdir(parents=True,exist_ok=True)
    output.write_text(json.dumps(report,separators=(",",":"),allow_nan=False))
    for s in scenarios:
        print(json.dumps({k:v for k,v in s.items() if k not in ("edges","fenceFirstComponents","overlapComponents")},separators=(",",":")))


if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("model",type=Path)
    parser.add_argument("output",type=Path)
    args=parser.parse_args()
    run(args.model,args.output)
