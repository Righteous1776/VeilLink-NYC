"""Authenticated game-source readers used by the surveyed urban diagnostic.

The data describes existing authored game geometry, not property ownership or
real-world structural/entrance information. No guessed road width is used.
"""
from dataclasses import dataclass
from pathlib import Path
from collections import defaultdict
import hashlib
import json
import math
import struct

from shapely.geometry import Polygon, LineString, MultiPoint, box
from shapely.ops import unary_union
from shapely.strtree import STRtree

STATIC_SHA = "9e250ad9df8f09d21c7c22cbdb5fc83332cd85ff83a4140b9b8491c34c2218b6"
MASS_SHA = "bc8ebcdac956814e853dc72677480abd8b871bc71510843c5ca23dab0dc9da65"
PILOT = box(-512, -512, 512, 512)
DISTRICT = box(-128, -128, 192, 192)
EPS = 1e-7

def sha(data):
    return hashlib.sha256(data).hexdigest()

def read_json(path, limit=64*1024*1024):
    if not 0 < path.stat().st_size <= limit:
        raise ValueError("JSON extent: " + str(path))
    return json.loads(path.read_bytes())

def read_bytes(path, expected, digest, limit=512*1024*1024):
    if not 0 < expected <= limit or path.stat().st_size != expected:
        raise ValueError("binary extent: " + str(path))
    data = path.read_bytes()
    if len(data) != expected or sha(data) != digest:
        raise ValueError("binary digest: " + str(path))
    return data

def f32(x):
    return struct.unpack("<f", struct.pack("<f", x))[0]

def finite(seq, bound=1e6):
    return all(isinstance(x, (float, int)) and math.isfinite(x) and abs(x) <= bound for x in seq)

def polygon(points):
    if not 3 <= len(points) <= 10000 or not all(len(p)==2 and finite(p) for p in points):
        raise ValueError("polygon coordinates")
    p = Polygon(points)
    if not p.is_valid or p.area <= EPS:
        raise ValueError("invalid polygon")
    return p

def parts(g):
    if g.is_empty:
        return []
    if g.geom_type == "Polygon":
        return [g]
    if hasattr(g, "geoms"):
        return [p for child in g.geoms for p in parts(child)]
    return []

class Spatial:
    def __init__(self, values):
        self.values = list(values)
        self.tree = STRtree([v[1] for v in self.values])
    def query(self, geometry):
        for i in self.tree.query(geometry):
            yield self.values[int(i)]
    def intersections(self, geometry, area_only=False):
        for key, shape in self.query(geometry):
            if not shape.intersects(geometry):
                continue
            if area_only and shape.intersection(geometry).area <= EPS:
                continue
            yield key, shape

@dataclass(frozen=True)
class Mass:
    id: int
    material: int
    x: float
    y: float
    z: float
    width: float
    height: float
    depth: float
    yaw: float
    tone: float
    faces: int
    seed: float
    raw_hash: str

    @property
    def base(self):
        return self.y-self.height/2

    @property
    def top(self):
        return self.y+self.height/2

    def corners(self):
        c,s=math.cos(self.yaw),math.sin(self.yaw)
        return [(self.x+u*c+v*s,self.z-u*s+v*c)
                for u,v in ((-self.width/2,-self.depth/2),
                            (self.width/2,-self.depth/2),
                            (self.width/2,self.depth/2),
                            (-self.width/2,self.depth/2))]

    def footprint(self):
        return polygon(self.corners())

    @staticmethod
    def decode(raw):
        if len(raw)!=48:
            raise ValueError("massing record size")
        ident,material,x,y,z,w,h,d,r,tone,faces,seed=struct.unpack("<II8fIf",raw)
        if not 0<=ident<1000000 or not 0<=material<=6:
            raise ValueError("massing identity")
        if not finite((x,y,z,w,h,d,r,tone,seed)) or not 0<min(w,h,d) or max(w,h,d)>10000:
            raise ValueError("massing coordinates")
        if not 0<=tone<=1 or not 0<=seed<1000 or faces>=4096:
            raise ValueError("massing facade")
        return Mass(ident,material,x,y,z,w,h,d,r,tone,faces,seed,sha(raw))

def pack_rows(root, stem, schema, expected=None):
    index=read_json(root/(stem+".index.json"))
    if index["schema"]!=schema or index["cellMeters"]!=64 or index["recordBytes"]!=48:
        raise ValueError("source pack ABI "+stem)
    if expected and index["binarySHA256"]!=expected:
        raise ValueError("source pack identity "+stem)
    raw=read_bytes(root/(stem+".bin"),index["bytes"],index["binarySHA256"])
    cursor=0
    for row in index["chunks"]:
        if row["offset"]!=cursor or row["bytes"]!=row["count"]*48 or row["count"]<=0:
            raise ValueError("source cell extent")
        data=raw[cursor:cursor+row["bytes"]]
        if len(data)!=row["bytes"] or sha(data)!=row["sha256"]:
            raise ValueError("source cell digest")
        cursor+=row["bytes"]
    if cursor!=len(raw) or cursor//48!=index["fragments"]:
        raise ValueError("source pack coverage")
    return index,raw

def load_masses(root,domain=PILOT):
    index,raw=pack_rows(root,"world-massing","nyc-native-massing.v2",MASS_SHA)
    records={}
    membership=defaultdict(set)
    for row in index["chunks"]:
        cell=(row["x"],row["z"])
        for at in range(row["offset"],row["offset"]+row["bytes"],48):
            m=Mass.decode(raw[at:at+48])
            if m.id in records and records[m.id]!=m:
                raise ValueError("duplicate mass identity")
            records[m.id]=m
            if cell in membership[m.id]:
                raise ValueError("duplicate mass membership")
            membership[m.id].add(cell)
    if len(records)!=index["sourceCount"] or set(records)!=set(range(index["sourceCount"])):
        raise ValueError("source IDs")
    selected={}
    roads=[]
    for ident,m in records.items():
        p=m.footprint()
        if not p.intersects(domain):
            continue
        if m.material==6:
            roads.append((ident,p))
        else:
            selected[ident]=m
    return selected,Spatial(roads),membership

class LotDomains:
    def __init__(self,data,provenance):
        if data["schema"]!="nyc-v15-buildable-domains.v1" or data["status"]!="game-authoring-domains":
            raise ValueError("lot domain schema")
        if data["sourceProvenance"]!={k:provenance[k] for k in data["sourceProvenance"]}:
            raise ValueError("lot source provenance")
        if set(data["sourceProvenance"])!={"city-config.js","city-grid.js","nyc-geodata.js","buildings.js"}:
            raise ValueError("lot provenance coverage")
        self.by_id={}
        self.lots=[]
        self.excluded=[]
        for row in data["blocks"]:
            ident=row["id"]
            if not isinstance(ident,int) or ident<0 or ident in self.by_id:
                raise ValueError("lot identity")
            curb=polygon(row["curb"])
            self.by_id[ident]=curb
            if row["median"] or row["park"]>.6:
                self.excluded.append((ident,curb))
                if row["lots"]:
                    raise ValueError("excluded block contains lots")
                continue
            p=[polygon(q) for q in row["lots"]]
            if p:
                # Original rectangular lot cover is only authoritative inside
                # the actual curb outline. Never allow it to spill into roads.
                lots=unary_union(p).intersection(curb)
                if not lots.is_empty:
                    self.lots.append((ident,lots))
        self.spatial=Spatial(self.lots)
        self.park=Spatial(self.excluded)

    def owner(self,shape):
        # A 5 mm numerical allowance is game-coordinate tolerance, not an
        # enlargement of the cadastral parcel or public sidewalk.
        ids=[]
        for ident,lot in self.spatial.query(shape):
            outside=shape.difference(lot.buffer(.005)).area
            if outside<=EPS:
                ids.append(ident)
        return ids[0] if len(ids)==1 else None

def load_domains(root,path):
    static=read_json(root/"world-static.index.json")
    if static["binarySHA256"]!=STATIC_SHA:
        raise ValueError("wrong original static source")
    return LotDomains(read_json(path),static["sourceProvenance"])

def lane_hazards(root,domain=PILOT):
    # Original generator's LANE_CLEAR=1.2 m. This protects the actual
    # authored travel graph, not a guess based on the island-wide asphalt.
    raw=(root/"actors.index.json").read_bytes()
    if not 0<len(raw)<=64*1024*1024:
        raise ValueError("actor index extent")
    data=json.loads(raw)
    if data["schema"]!="nyc-native-actors.v2":
        raise ValueError("actor graph schema")
    lanes=data["lanes"]
    if not 0<len(lanes)<=100000 or len(data["curves"])>200000:
        raise ValueError("actor graph count")
    edges=[]
    for i,lane in enumerate(lanes):
        x,z,dx,dz,length=(lane[k] for k in ("x","z","dx","dz","length"))
        if lane["id"]!=i or not finite((x,z,dx,dz,length)) or not 0<length<=10000 or abs(math.hypot(dx,dz)-1)>1e-5:
            raise ValueError("actor lane")
        path=LineString([(x,z),(x+dx*length,z+dz*length)])
        if path.buffer(1.2).intersects(domain):
            edges.append(("lane:"+str(i),path.buffer(1.2,cap_style=2)))
    links={(l["id"],t) for l in lanes for t in l["links"]}
    for c in data["curves"]:
        key=(c["from"],c["to"])
        if key not in links:
            raise ValueError("actor curve identity")
        links.remove(key)
        pts=[(c["x"+str(i)],c["z"+str(i)]) for i in range(4)]
        if not all(finite(p) for p in pts):
            raise ValueError("actor curve coordinates")
        # Bézier curve is contained by its control-point convex hull.
        # Conservative exclusion avoids accepting an unsampled bend.
        hull=MultiPoint(pts).convex_hull.buffer(1.2)
        if hull.intersects(domain):
            edges.append(("curve:"+str(key),hull))
    if links:
        raise ValueError("actor graph missing links")
    return Spatial(edges),sha(raw)

def protected_landmarks(root,domain=PILOT):
    index=read_json(root/"world-static.index.json")
    descriptor=index["landmarkCollision"]
    if descriptor["file"]!="landmark-collision-manhattan.json":
        raise ValueError("landmark descriptor")
    data=read_bytes(root/descriptor["file"],descriptor["bytes"],descriptor["sha256"],8*1024*1024)
    pack=json.loads(data)
    if pack["schema"]!="nyc-landmark-collision.v1" or len(pack["rows"])!=descriptor["rows"]:
        raise ValueError("landmark schema")
    shapes=[]
    for i,row in enumerate(pack["rows"]):
        values=[row[k] for k in ("minX","minY","minZ","maxX","maxY","maxZ")]
        if not finite(values) or any(values[j]>=values[j+3] for j in range(3)):
            raise ValueError("landmark bounds")
        p=box(values[0],values[2],values[3],values[5])
        if p.intersects(domain):
            shapes.append((i,p))
    return Spatial(shapes),descriptor["sha256"]

def protected_static_surfaces(root,domain=None):
    index,raw=pack_rows(root,"world-static","nyc-native-static.v1",STATIC_SHA)
    protocol=index["materialProtocol"]
    material=read_bytes(root/"world-static.materials.bin",protocol["bytes"],protocol["sha256"])
    if len(material)!=index["fragments"]*2:
        raise ValueError("material sidecar extent")
    table=protocol["materials"]
    protected=[]
    for row in index["chunks"]:
        x,z=row["x"],row["z"]
        if domain is None:
            if not -8<=x<=7 or not -8<=z<=7:continue
        elif not domain.intersects(box(x*64,z*64,(x+1)*64,(z+1)*64)):
            continue
        # Landmark scope survives static compilation. It distinguishes
        # authored landmark geometry from generic ground even if both use
        # the same material family.
        scopes=[]
        for scope,count in row.get("scopeRuns",[]):
            if not isinstance(scope,str) or not isinstance(count,int) or count<=0:
                raise ValueError("scope run")
            scopes.extend([scope]*count)
        if len(scopes)!=row["count"]:
            raise ValueError("missing scope ownership")
        for i,scope in enumerate(scopes):
            offset=row["offset"]+i*48
            mid=struct.unpack_from("<H",material,offset//48*2)[0]
            if mid>=len(table):
                raise ValueError("material ID")
            family=table[mid]["family"]
            if scope=="ground" and family not in {"park-lawn","park-paving","urban-water","bulkhead","park-wall"}:
                continue
            v=struct.unpack_from("<12f",raw,offset)
            if not finite(v,16777215):
                raise ValueError("protected geometry")
            p=Polygon([(v[j]+x*64,v[j+2]+z*64) for j in (0,4,8)])
            if p.is_valid and p.area>EPS:
                protected.append((offset//48,p))
    return Spatial(protected)
