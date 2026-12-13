#!/usr/bin/env python3
"""Offline source-geometry preview, not a textured or GPU-rendered frame."""
import html
import importlib.util
import json
import math
import sys
from pathlib import Path

spec=importlib.util.spec_from_file_location("graft",Path(__file__).with_name("graft-v15-pickup-wheels.py"))
g=importlib.util.module_from_spec(spec)
spec.loader.exec_module(g)

def dot(a,b): return sum(x*y for x,y in zip(a,b))
def sub(a,b): return tuple(x-y for x,y in zip(a,b))
def cross(a,b): return (a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0])
def unit(a):
    n=math.sqrt(dot(a,a))
    return tuple(v/n for v in a) if n>1e-12 else (0,0,0)

def faces(index,geo,fit=None):
    worlds=g.scene_nodes(index)
    parent={c:i for i,node in enumerate(index["nodes"]) for c in node.get("children",[])}
    out=[]
    for i,m in worlds.items():
        node=i
        donor=False
        while node is not None:
            if index["nodes"][node].get("name") in g.NAMES:donor=True
            node=parent.get(node)
        if fit is not None:m=g.mul(fit,m)
        for p in g.primitives(index,i):
            vertices=[g.transform(m,v) for v in g.positions(index,geo,p)]
            for face in g.triangles(index,geo,p):
                tri=tuple(vertices[j] for j in face)
                out.append((tri,donor))
    g.check(len(out)==index["triangles"],"preview parity")
    return out

def open_candidate(root):
    report=json.loads((root/"PICKUP_WHEEL_GRAFT.json").read_text())
    raw=(root/"lod0.json").read_bytes()
    geo=(root/"lod0.meshbin").read_bytes()
    g.check(g.sha(raw)==report["indexSHA256"] and g.sha(geo)==report["geometrySHA256"],"candidate hash")
    return json.loads(raw),geo,report

def render(sets,view,path):
    name,right,up,eye=view
    all_points=[v for _,mesh in sets for tri,_ in mesh for v in tri]
    x0=min(dot(v,right) for v in all_points);x1=max(dot(v,right) for v in all_points)
    y0=min(dot(v,up) for v in all_points);y1=max(dot(v,up) for v in all_points)
    panel_w,panel_h=500,420
    scale=min(430/(x1-x0),340/(y1-y0))
    parts=['<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1500 470">',
           '<rect width="1500" height="470" fill="#17202a"/>',
           '<text x="20" y="24" font-size="16" fill="#e7eaf0" font-family="sans-serif">'+html.escape(name)+' / geometry review</text>']
    light=unit((.5,.9,.6))
    for k,(label,mesh) in enumerate(sets):
        ox=k*panel_w+panel_w/2
        oy=242
        def project(v):
            return ox+(dot(v,right)-(x0+x1)/2)*scale,oy-(dot(v,up)-(y0+y1)/2)*scale
        parts.append(f'<rect x="{k*panel_w+5}" y="39" width="490" height="405" rx="8" fill="#26313b"/>')
        parts.append(f'<text x="{ox}" y="64" text-anchor="middle" font-size="16" fill="white" font-family="sans-serif">{html.escape(label)} ({len(mesh):,} tris)</text>')
        ordered=sorted(mesh,key=lambda item:sum(dot(v,eye) for v in item[0])/3)
        for tri,donor in ordered:
            n=unit(cross(sub(tri[1],tri[0]),sub(tri[2],tri[0])))
            brightness=.55+.45*abs(dot(n,light))
            base=(53,195,158) if donor else (180,190,205)
            color=tuple(min(255,round(v*brightness)) for v in base)
            pts=" ".join(f"{x:.2f},{y:.2f}" for x,y in map(project,tri))
            parts.append(f'<polygon points="{pts}" fill="rgb{color}" stroke="rgb{color}" stroke-width=".22"/>')
        parts.append(f'<text x="{ox}" y="432" text-anchor="middle" font-size="11" fill="#b6c3d2" font-family="sans-serif">grey: original body / green: donor wheel</text>')
    parts.append('</svg>')
    # SVG rgb() requires no tuple-specific syntax beyond the comma list.
    path.write_text("\n".join(parts))

def main(source,baseline,exact,output):
    output.mkdir(parents=True,exist_ok=False)
    records=json.loads((source/"CONVERSION_MANIFEST.json").read_text())["records"]
    original,geo,_=g.open_source(source,records,g.PICKUP,0)
    a,ag,ar=open_candidate(baseline)
    b,bg,br=open_candidate(exact)
    points,_=g.top.scene(original,geo)
    bounds=g.top.bounds(points)
    cx,_,cz=bounds["center"]
    fit=g.mul(g.scale(ar["sourceBodyFit"]),g.translation(-cx,-bounds["min"][1],-cz))
    sets=[("Original",faces(original,geo,fit)),("Whole-face cut",faces(a,ag)),("Boundary clip",faces(b,bg))]
    diagonal=unit((1,.42,1))
    right=unit(cross((0,1,0),diagonal))
    up=unit(cross(diagonal,right))
    views=[("side",(0,0,1),(0,1,0),(-1,0,0)),
           ("front",(1,0,0),(0,1,0),(0,0,1)),
           ("rear",(-1,0,0),(0,1,0),(0,0,-1)),
           ("three-quarter",right,up,diagonal)]
    for view in views:render(sets,view,output/(view[0]+".svg"))
    summary={"baselineTriangles":ar["candidateTriangles"],"exactTriangles":br["candidateTriangles"],
             "fullyRemoved":sum(map(len,br["removedTriangleOrdinals"].values())),
             "partiallyClipped":sum(map(len,br["partialTriangleOrdinals"].values())),
             "untouchedOriginal":br["untouchedOriginalTriangles"],
             "removedArea":br["removedAreaSquareMeters"],
             "runtimeAdmitted":False,"preview":"untextured orthographic painter approximation"}
    (output/"comparison.json").write_bytes(g.encoded(summary))
    (output/"index.html").write_text('<!doctype html><meta charset="utf-8"><title>Pickup geometry comparison</title><body style="background:#17202a;color:white;font:16px sans-serif"><h1>Pickup wheel graft review</h1><p>Untextured geometry, not Metal screenshots. Green identifies donor wheels.</p>'+''.join(f'<h2>{v[0]}</h2><img style="max-width:100%" src="{v[0]}.svg">' for v in views))
    print("V15_PICKUP_BOUNDARY_COMPARISON",json.dumps(summary,sort_keys=True),flush=True)

if __name__=="__main__":
    g.check(len(sys.argv)==5,"usage: review SOURCE BASELINE EXACT OUTPUT")
    main(*(Path(x) for x in sys.argv[1:]))
