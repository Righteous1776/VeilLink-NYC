#!/usr/bin/env python3
"""Derived pickup wheel-graft candidate, never a production asset admission.

Reuse the verified electric-GT wheel subtrees and their original materials.
The original pickup is a fused mesh: select only local wheel-region faces
and emit exact removal counts for visual review. Never modify source files.
"""
import copy
import hashlib
import importlib.util
import json
import math
import struct
import sys
from pathlib import Path

spec = importlib.util.spec_from_file_location("topology", Path(__file__).with_name("analyze-v15-pickup-topology.py"))
top = importlib.util.module_from_spec(spec)
spec.loader.exec_module(top)
check = top.check
mul = top.mul
transform = top.transform
PICKUP = "futuristic-electric-pickup"
DONOR = "electric-gt"
PINS = {PICKUP: "304caa308fcedf3650eb9786ebf9274ff86e3f2333f102a3322c7c12a7076a9c",
        DONOR: "0a6ae1eb931161d7310bfaebaa1bab22948d28a3cdcdbb162e9917946440b837"}
NAMES = ("wheel_FL", "wheel_FR", "wheel_RL", "wheel_RR")
RECIPE = "pickup-gt-wheel-graft-review-v1"

def sha(data):
    return hashlib.sha256(data).hexdigest()

def encoded(value):
    return (json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False) + "\n").encode()

def translation(x, y, z):
    out = top.identity()
    out[12:15] = [x, y, z]
    return out

def scale(s):
    check(math.isfinite(s) and s > 0, "positive scale")
    return [s,0,0,0, 0,s,0,0, 0,0,s,0, 0,0,0,1]

def affine_inverse(m):
    a,b,c,d,e,f,g,h,i = (m[k] for k in (0,4,8,1,5,9,2,6,10))
    A,B,C = e*i-f*h,c*h-b*i,b*f-c*e
    D,E,F = f*g-d*i,a*i-c*g,c*d-a*f
    G,H,I = d*h-e*g,b*g-a*h,a*e-b*d
    det = a*A+b*D+c*G
    check(math.isfinite(det) and abs(det)>1e-15, "singular source transform")
    q=1/det
    x,y,z=m[12:15]
    return [A*q,D*q,G*q,0,B*q,E*q,H*q,0,C*q,F*q,I*q,0,
            -(A*x+B*y+C*z)*q,-(D*x+E*y+F*z)*q,-(G*x+H*y+I*z)*q,1]

def open_source(root, records, asset, lod):
    row = next(x for x in records if x["id"] == asset and x["lod"] == lod)
    check(row["sourceSHA256"] == PINS[asset], "source lock")
    raw = top.read_verified(root,row["index"],(root/row["index"]).stat().st_size,row["indexSHA256"])
    geo = top.read_verified(root,row["geometry"],row["geometryBytes"],row["geometrySHA256"])
    index = json.loads(raw)
    check(index["sourceSHA256"]==PINS[asset] and index["geometry"]["sha256"]==sha(geo)
          and index["triangles"]==row["triangles"], "source identity")
    return index, geo, row

def scene_nodes(index):
    out={}
    def visit(i, parent, depth):
        check(0<=i<len(index["nodes"]) and i not in out and depth<=64, "scene graph")
        node=index["nodes"][i]
        world=mul(parent,top.local(node))
        out[i]=world
        for child in node.get("children",[]): visit(child,world,depth+1)
    for i in index["sceneRoots"]: visit(i,top.identity(),0)
    return out

def primitives(index, i):
    node=index["nodes"][i]
    return index["meshes"][node["mesh"]]["primitives"] if node.get("mesh") is not None else []

def positions(index, geo, primitive):
    return top.unpack_stream(index,geo,primitive["attributes"]["POSITION"],"float32",3)

def triangles(index, geo, primitive):
    stream=primitive.get("index")
    ids=list(range(primitive["vertexCount"])) if stream is None else [
        x[0] for x in top.unpack_stream(index,geo,stream,"uint32",1)]
    check(len(ids)==primitive["indexCount"] and len(ids)%3==0 and
          all(0<=x<primitive["vertexCount"] for x in ids),"source faces")
    return [tuple(ids[i:i+3]) for i in range(0,len(ids),3)]

def wheel_centers(profile):
    t,b,r=profile["halfTrack"],profile["halfWheelbase"],profile["wheelRadius"]
    return {name:(t if name.endswith("L") else -t,r,b if name[6]=="F" else -b)
            for name in NAMES}

def region(point, hub, radius, half_width):
    # Axial slab + radial cross-section. Entire faces must fit the region.
    # A vertex outside this envelope is not automatically removed.
    x,y,z=point
    return abs(x-hub[0])<=half_width and math.hypot(y-hub[1],z-hub[2])<=radius

def partition(points, faces, hubs, radius, half_width):
    removed={name:[] for name in hubs}
    boundary={name:0 for name in hubs}
    keep=[]
    for ordinal, face in enumerate(faces):
        full=[]
        for name, hub in hubs.items():
            inside=sum(region(points[i],hub,radius,half_width) for i in face)
            if inside==3: full.append(name)
            elif inside: boundary[name]+=1
        check(len(full)<=1,"overlapping cut regions")
        if full: removed[full[0]].append(ordinal)
        else: keep.append(face)
    check(len(keep)+sum(map(len,removed.values()))==len(faces),"face parity")
    return keep, removed, boundary

# Each vertex carries barycentric weights against its original source face.
# Subtract a bounded convex approximation of each tire region rather than
# deleting crossing triangles wholesale. Interpolation occurs in the source
# attribute frame; the original asset remains immutable.
def wheel_planes(hub, radius, half_width, sides=24):
    check(8<=sides<=64 and radius>0 and half_width>0,"wheel clipping volume")
    x,y,z=hub
    planes=[((1.,0.,0.),x+half_width),((-1.,0.,0.),-x+half_width)]
    for i in range(sides):
        a=2*math.pi*i/sides
        c,s=math.cos(a),math.sin(a)
        planes.append(((0.,c,s),radius+c*y+s*z))
    return planes

def distance(vertex, plane):
    point,_=vertex
    n,d=plane
    return sum(a*b for a,b in zip(point,n))-d

def interpolate(a,b,t):
    return tuple(x+(y-x)*t for x,y in zip(a[0],b[0])),tuple(x+(y-x)*t for x,y in zip(a[1],b[1]))

def split_polygon(poly, plane, epsilon=1e-10):
    # Points exactly on a plane belong to both closed half spaces;
    # zero-area output is discarded before triangulation.
    inside,outside=[],[]
    if not poly:return inside,outside
    ds=[distance(v,plane) for v in poly]
    if max(ds)<=epsilon:return poly,[]
    if min(ds)>=-epsilon:return [],poly
    for a,b in zip(poly,poly[1:]+poly[:1]):
        da,db=distance(a,plane),distance(b,plane)
        if da<=epsilon: inside.append(a)
        if da>=-epsilon: outside.append(a)
        if (da < -epsilon and db > epsilon) or (da > epsilon and db < -epsilon):
            cross=interpolate(a,b,da/(da-db))
            inside.append(cross)
            outside.append(cross)
    return inside,outside

def triangle_area(a,b,c):
    u=[b[i]-a[i] for i in range(3)]
    v=[c[i]-a[i] for i in range(3)]
    cross=(u[1]*v[2]-u[2]*v[1],u[2]*v[0]-u[0]*v[2],u[0]*v[1]-u[1]*v[0])
    return math.sqrt(sum(x*x for x in cross))*.5

def polygon_area(poly):
    return sum(triangle_area(poly[0][0],poly[i][0],poly[i+1][0])
               for i in range(1,len(poly)-1)) if len(poly)>=3 else 0.

def subtract_volume(poly,planes):
    # Early-out avoids fragmentation of triangles that never intersect.
    if any(all(distance(v,p)>1e-10 for v in poly) for p in planes):
        return [poly],0.
    rest=poly
    pieces=[]
    for plane in planes:
        rest,out=split_polygon(rest,plane)
        if polygon_area(out)>1e-13:pieces.append(out)
        if polygon_area(rest)<=1e-13:
            return [poly],0.
    removed=polygon_area(rest)
    check(abs(polygon_area(poly)-sum(map(polygon_area,pieces))-removed)
          <=max(1e-9,polygon_area(poly)*1e-7),"cut area parity")
    return pieces,removed

def exact_partition(points,faces,hubs,radius,half_width):
    volumes={n:wheel_planes(p,radius,half_width) for n,p in hubs.items()}
    cut={n:[] for n in hubs}
    edge={n:0 for n in hubs}
    partial={n:[] for n in hubs}
    removed_area={n:0. for n in hubs}
    output=[]
    for ordinal,face in enumerate(faces):
        p=[(points[v],tuple(1. if i==j else 0. for j in range(3)))
           for i,v in enumerate(face)]
        area=polygon_area(p)
        pieces=[p]
        affected=[]
        if area<=1e-13:
            # Preserve source degenerates outside the cut; no accidental
            # geometry-quality change unrelated to the wheel adaptation.
            output.append((face,[(v[1]) for v in p]))
            continue
        for name,planes in volumes.items():
            new=[]
            removed=0.
            for part in pieces:
                kept,delta=subtract_volume(part,planes)
                new.extend(kept);removed+=delta
            if removed>1e-13:
                affected.append(name)
                removed_area[name]+=removed
                if not new:cut[name].append(ordinal)
                else:partial[name].append(ordinal);edge[name]+=1
            pieces=new
            if not pieces:break
        check(len(affected)<=1,"overlapping wheel regions")
        if not affected:
            output.append((face,[v[1] for v in p]))
            continue
        for part in pieces:
            for i in range(1,len(part)-1):
                tri=[part[0],part[i],part[i+1]]
                if triangle_area(*(v[0] for v in tri))>1e-13:
                    output.append((face,[v[1] for v in tri]))
    check(len(output)<=len(faces)*8,"bounded clipping expansion")
    return output,cut,edge,partial,removed_area

def remap_material(value, texture_offset, key=""):
    if isinstance(value,list): return [remap_material(x,texture_offset,key) for x in value]
    if not isinstance(value,dict): return value
    out={k:remap_material(v,texture_offset,k) for k,v in value.items()}
    if key.lower().endswith("texture") and isinstance(out.get("index"),int):
        out["index"]+=texture_offset
    return out

def merge_materials(body, donor):
    out={k:copy.deepcopy(body[k]) for k in ("images","textures","samplers","materials")}
    offsets={k:len(v) for k,v in out.items()}
    out["images"]+=copy.deepcopy(donor["images"])
    out["samplers"]+=copy.deepcopy(donor["samplers"])
    for raw in donor["textures"]:
        tx=copy.deepcopy(raw)
        if tx.get("sampler") is not None: tx["sampler"]+=offsets["samplers"]
        if tx.get("source") is not None: tx["source"]+=offsets["images"]
        for ext in tx.get("extensions",{}).values():
            if isinstance(ext,dict) and isinstance(ext.get("source"),int): ext["source"]+=offsets["images"]
        out["textures"].append(tx)
    out["materials"] += [remap_material(m,offsets["textures"]) for m in donor["materials"]]
    return out, offsets["materials"]

class Builder:
    def __init__(self, material_tables):
        self.index={**material_tables,"streams":[],"meshes":[],"nodes":[],"sceneRoots":[]}
        self.geo=bytearray()
        self.count=0

    def stream(self, fmt, components, count, data):
        check(len(data)==components*count*4 and count>0,"derived stream")
        i=len(self.index["streams"])
        self.index["streams"].append({"format":fmt,"components":components,"count":count,
                                      "offset":len(self.geo),"bytes":len(data)})
        self.geo.extend(data)
        return i

    def primitive(self, source, geo, primitive, faces, material_offset):
        if not faces: return None
        # Compact vertex streams so deleted tire-only vertices do not
        # contaminate the candidate's measured geometry envelope.
        used=sorted({v for face in faces for v in face})
        remap={v:i for i,v in enumerate(used)}
        attrs={}
        for name,sid in primitive["attributes"].items():
            src=source["streams"][sid]
            n=src["components"]*4
            check(src["format"]=="float32" and src["count"]==primitive["vertexCount"],"attribute ABI")
            data=b"".join(geo[src["offset"]+v*n:src["offset"]+(v+1)*n] for v in used)
            attrs[name]=self.stream("float32",src["components"],len(used),data)
        index_data=b"".join(struct.pack("<I",remap[v]) for face in faces for v in face)
        ix=self.stream("uint32",1,len(faces)*3,index_data)
        p={"attributes":attrs,"index":ix,"vertexCount":len(used),"indexCount":len(faces)*3,
           "triangles":len(faces)}
        if primitive.get("material") is not None: p["material"]=primitive["material"]+material_offset
        self.count+=len(faces)
        return p

    def clipped_primitive(self, source, geo, primitive, fragments, material_offset):
        if not fragments:return None
        # Shared vertices use a stable sparse barycentric key. Original
        # vertex data stays byte-exact when the interpolation is one-hot.
        keys={}
        vertices=[]
        ids=[]
        for face,weights in fragments:
            for w in weights:
                entries=tuple(sorted((v,round(a,12)) for v,a in zip(face,w) if abs(a)>1e-12))
                if entries not in keys:
                    keys[entries]=len(vertices)
                    vertices.append(entries)
                ids.append(keys[entries])
        attrs={}
        for name,sid in primitive["attributes"].items():
            src=source["streams"][sid]
            n=src["components"]
            check(src["format"]=="float32" and src["count"]==primitive["vertexCount"],"clipped attribute ABI")
            data=bytearray()
            for entries in vertices:
                if len(entries)==1 and abs(entries[0][1]-1)<1e-10:
                    offset=src["offset"]+entries[0][0]*n*4
                    data.extend(geo[offset:offset+n*4])
                    continue
                values=[(struct.unpack_from("<"+"f"*n,geo,src["offset"]+v*n*4),a)
                        for v,a in entries]
                result=[sum(p[k]*a for p,a in values) for k in range(n)]
                if name=="TANGENT" and n==4:
                    result[3]=max(values,key=lambda item:item[1])[0][3]
                check(all(math.isfinite(x) for x in result),"interpolated attribute")
                data.extend(struct.pack("<"+"f"*n,*result))
            attrs[name]=self.stream("float32",n,len(vertices),data)
        ix=self.stream("uint32",1,len(ids),b"".join(struct.pack("<I",i) for i in ids))
        out={"attributes":attrs,"index":ix,"vertexCount":len(vertices),"indexCount":len(ids),"triangles":len(ids)//3}
        if primitive.get("material") is not None:out["material"]=primitive["material"]+material_offset
        self.count+=len(ids)//3
        return out

    def node(self, name, matrix, primitives, parent=None):
        idx=len(self.index["nodes"])
        node={"name":name,"matrix":matrix}
        if primitives:
            node["mesh"]=len(self.index["meshes"])
            self.index["meshes"].append({"primitives":primitives})
        self.index["nodes"].append(node)
        if parent is None: self.index["sceneRoots"].append(idx)
        else: self.index["nodes"][parent].setdefault("children",[]).append(idx)
        return idx

def graft(source, profiles, output, exact=False):
    recipe=RECIPE if not exact else "pickup-gt-wheel-graft-boundary-v2"
    check(not output.exists(),"fresh review output")
    records=json.loads((source/"CONVERSION_MANIFEST.json").read_text())["records"]
    body,bgeo,brow=open_source(source,records,PICKUP,0)
    donor,dgeo,drow=open_source(source,records,DONOR,2)
    profile=next(x for x in profiles if x["id"]==5 and x["asset"]==PICKUP)
    check(all(math.isfinite(profile[k]) and profile[k]>0 for k in
              ("halfX","halfZ","halfTrack","halfWheelbase","wheelRadius")),"profile")
    body_world=scene_nodes(body)
    donor_world=scene_nodes(donor)
    original_points, original_faces=top.scene(body,bgeo)
    bounds=top.bounds(original_points)
    width,_,length=bounds["extent"]
    uniform=min(2*profile["halfX"]/width,2*profile["halfZ"]/length)
    cx,_,cz=bounds["center"]
    fit=mul(scale(uniform),translation(-cx,-bounds["min"][1],-cz))
    hubs=wheel_centers(profile)
    radius=profile["wheelRadius"]
    # Conservative review window; not a semantic tire segmentation.
    cut_radius=radius*1.16
    cut_half_width=min(0.40,profile["halfX"]-profile["halfTrack"]+0.10)
    materials,donor_offset=merge_materials(body,donor)
    builder=Builder(materials)
    removed={name:[] for name in hubs}
    boundary={name:0 for name in hubs}
    retained=0
    partial={name:[] for name in hubs}
    area={name:0. for name in hubs}
    ordinal=0
    for i,m in body_world.items():
        fitted=mul(fit,m)
        pp=[]
        for p in primitives(body,i):
            points=[transform(fitted,v) for v in positions(body,bgeo,p)]
            faces=triangles(body,bgeo,p)
            if exact:
                keep,cut,edge,split,delta=exact_partition(points,faces,hubs,cut_radius,cut_half_width)
                for name in hubs:
                    partial[name].extend(ordinal+j for j in split[name])
                    area[name]+=delta[name]
                q=builder.clipped_primitive(body,bgeo,p,keep,0)
            else:
                keep,cut,edge=partition(points,faces,hubs,cut_radius,cut_half_width)
                q=builder.primitive(body,bgeo,p,keep,0)
            for name in hubs:
                removed[name].extend(ordinal+j for j in cut[name])
                boundary[name]+=edge[name]
            ordinal+=len(faces)
            retained+=len(keep)
            if q: pp.append(q)
        if pp: builder.node("pickup_body_"+str(i),fitted,pp)
    check(ordinal==len(original_faces)==19618,"original body triangle accounting")
    removed_count=sum(map(len,removed.values()))
    partial_count=sum(map(len,partial.values()))
    if not exact:check(retained+removed_count==ordinal,"whole face parity")
    check(ordinal-removed_count-partial_count>=ordinal*0.60,"excessive source body removal")
    check(retained>=ordinal*0.65,"retained body triangles")
    wheels=[]
    for name in NAMES:
        candidates=[i for i in donor_world if donor["nodes"][i].get("name")==name]
        check(len(candidates)==1,"donor wheel identity "+name)
        root=candidates[0]
        members=[]
        def descend(i):
            members.append(i)
            for child in donor["nodes"][i].get("children",[]): descend(child)
        descend(root)
        pivot=donor_world[root][12:15]
        geometry_points=[transform(donor_world[i],v) for i in members for p in primitives(donor,i)
                         for v in positions(donor,dgeo,p)]
        check(bool(geometry_points),"donor wheel geometry")
        # The radius is measured around the actual authored wheel hub.
        source_radius=max(math.hypot(v[1]-pivot[1],v[2]-pivot[2]) for v in geometry_points)
        check(0.05<source_radius<2,"donor wheel radius")
        ratio=radius/source_radius
        check(0.2<ratio<5,"wheel adaptation scale")
        adaptation=mul(translation(*hubs[name]),mul(scale(ratio),translation(*(-v for v in pivot))))
        wheel_world=mul(adaptation,donor_world[root])
        wheel_inverse=affine_inverse(donor_world[root])
        wi=builder.node(name,wheel_world,[])
        wheel_count=0
        for i in members:
            pp=[]
            for p in primitives(donor,i):
                faces=triangles(donor,dgeo,p)
                q=builder.primitive(donor,dgeo,p,faces,donor_offset)
                if q: pp.append(q);wheel_count+=len(faces)
            if pp:
                builder.node("donor_wheel_mesh_"+str(i),mul(wheel_inverse,donor_world[i]),pp,wi)
        check(wheel_count>0,"empty wheel")
        adapted=top.bounds([transform(adaptation,v) for v in geometry_points])
        wheels.append({"name":name,"center":list(hubs[name]),"sourceRadius":source_radius,
                       "scale":ratio,"triangles":wheel_count,"bounds":adapted,
                       "removedOriginalTriangles":len(removed[name]),"boundaryFaces":boundary[name]})
    check(builder.count==retained+sum(w["triangles"] for w in wheels),"derived scene parity")
    check(0<len(builder.geo)<=64*1024*1024,"candidate geometry budget")
    digest=sha(bytes(builder.geo))
    provenance=sha(encoded({"recipe":recipe,"body":brow["indexSHA256"],"donor":drow["indexSHA256"],
                            "geometry":digest,"profile":profile}))
    builder.index.update({"schema":"nyc-indexed-vehicle.v1","source":PICKUP+"/derived-wheel-graft/lod0.glb",
                          "sourceSHA256":provenance,"sourceUnits":"meters","sourceUp":"+Y","sourceForward":"+Z",
                          "geometry":{"path":"lod0.meshbin","bytes":len(builder.geo),"sha256":digest},
                          "triangles":builder.count})
    report={"schema":1,"recipe":recipe,"bodySourceSHA256":PINS[PICKUP],"donorSourceSHA256":PINS[DONOR],
            "sourceTriangleCount":ordinal,"retainedBodyTriangles":retained,"removedTriangleOrdinals":removed,
            "candidateTriangles":builder.count,"sourceBodyFit":uniform,"wheels":wheels,
            "boundaryClipping":exact,"partialTriangleOrdinals":partial,"removedAreaSquareMeters":area,
            "untouchedOriginalTriangles":ordinal-removed_count-partial_count,
            "geometrySHA256":digest,"indexSHA256":sha(encoded(builder.index)),
            "runtimeAdmitted":False,"manualVisualReviewRequired":True,
            "review":["fused tire/body boundary and residual original tire faces",
                      "source front direction","wheel arches and turning clearance","GPU residency"]}
    output.mkdir(parents=True)
    (output/"lod0.meshbin").write_bytes(builder.geo)
    (output/"lod0.json").write_bytes(encoded(builder.index))
    (output/"PICKUP_WHEEL_GRAFT.json").write_bytes(encoded(report))
    print("V15_PICKUP_GRAFT",retained,"body triangles retained;",builder.count,"candidate triangles",
          "cut",[(w["name"],w["removedOriginalTriangles"],w["boundaryFaces"]) for w in wheels],flush=True)
    return report

if __name__=="__main__":
    check(len(sys.argv) in (4,5) and (len(sys.argv)==4 or sys.argv[4]=="--exact"),"usage: graft SOURCE PROFILES OUTPUT [--exact]")
    graft(Path(sys.argv[1]),json.loads(Path(sys.argv[2]).read_text()),Path(sys.argv[3]),exact=len(sys.argv)==5)
