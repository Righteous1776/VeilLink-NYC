"""Preserve source attributes when clipping classified roads to building pads."""
from dataclasses import dataclass
import math
import numpy as np
import shapely
from shapely.geometry import Polygon

from v15_urban_mesh import tessellate, POSITION_STEP
from v15_urban_sources import f32

ATTR=np.dtype([("bits","<u4"),("u","<f4"),("v","<f4")])
AREA_EPS=1e-10


def require(ok,label):
    if not ok:
        raise ValueError(label)


def det(vertices):
    q=np.asarray(vertices,dtype=np.float64)
    a=q[:,1]-q[:,0]
    b=q[:,2]-q[:,0]
    return a[:,0]*b[:,2]-a[:,2]*b[:,0]


@dataclass
class Page:
    geometry:np.ndarray
    attributes:np.ndarray
    materials:np.ndarray

    @classmethod
    def read(cls,g,a,m):
        n=len(g)//48
        require(len(g)==n*48 and len(a)==n*36 and len(m)==n*2 and n>0,
                "composition source page extent")
        return cls(np.frombuffer(g,dtype="<f4").reshape(n,3,4),
                   np.frombuffer(a,dtype=ATTR).reshape(n,3),
                   np.frombuffer(m,dtype="<u2"))

    def __len__(self):
        return len(self.geometry)

    def bytes(self):
        return self.geometry.tobytes(),self.attributes.tobytes(),self.materials.tobytes()

    def slice(self,start,end):
        return Page(self.geometry[start:end],self.attributes[start:end],self.materials[start:end])

    def world_xyz(self,x,z):
        q=self.geometry[:,:,:3].copy()
        q[:,:,0]+=x*64
        q[:,:,2]+=z*64
        return q

    def validate(self,table):
        require(self.geometry.shape==(len(self),3,4) and
                self.attributes.shape==(len(self),3) and self.materials.shape==(len(self),),
                "composition page shape")
        g=self.geometry
        require(np.isfinite(g).all() and (g[:,:,[0,2]]>=0).all() and
                (g[:,:,[0,2]]<=64).all() and (np.abs(g[:,:,1])<=10000).all(),
                "composition page vertex bounds")
        require((det(g)<-1e-9).all(),"composition upward winding")
        require((self.materials<len(table)).all(),"composition material IDs")
        colors=np.asarray([m["legacyRGB"] for m in table])
        require((g[:,:,3]==colors[self.materials,None]).all(),"composition material color")
        a=self.attributes
        require(np.isfinite(a["u"]).all() and np.isfinite(a["v"]).all() and
                (np.abs(a["u"])<=1e6).all() and (np.abs(a["v"])<=1e6).all(),
                "composition attributes")
        require(((a["bits"]&0x40000000)!=0).all(),"composition normal validity")
        require((a["bits"]==a["bits"][:,:1]).all(),"composition face normal/UV mode")
        absent=(a["bits"]&0x80000000)==0
        require((a["u"][absent]==0).all() and (a["v"][absent]==0).all(),
                "composition absent UV")


def empty_page():
    return Page(np.empty((0,3,4),dtype="<f4"),np.empty((0,3),dtype=ATTR),
                np.empty(0,dtype="<u2"))


def concatenate(pages):
    p=[q for q in pages if len(q)]
    if not p:return empty_page()
    return Page(np.concatenate([q.geometry for q in p]),
                np.concatenate([q.attributes for q in p]),
                np.concatenate([q.materials for q in p]))


def transform_fragment(tri,attr,points):
    """Evaluate all clipped vertices on the same affine source plane.

    Horizontal quantization is the existing urban ABI. Original RGB,
    material ID, packed normal and UV-valid bit remain unchanged. UVs
    and heights interpolate from the source triangle at the emitted
    positions, not from the ideal survey field a second time.
    """
    local=np.asarray(points,dtype=np.float64)
    local=np.rint(local*POSITION_STEP)/POSITION_STEP
    local=np.clip(local,0,64)
    origin=tri[0,[0,2]].astype(np.float64)
    a=tri[1,[0,2]].astype(np.float64)-origin
    b=tri[2,[0,2]].astype(np.float64)-origin
    d=a[0]*b[1]-a[1]*b[0]
    require(d<-1e-9,"composition source plane")
    w=local-origin
    u=(w[:,0]*b[1]-w[:,1]*b[0])/d
    v=(a[0]*w[:,1]-a[1]*w[:,0])/d
    weights=np.column_stack((1-u-v,u,v))
    y=weights@tri[:,1].astype(np.float64)
    out=np.empty((3,4),dtype="<f4")
    out[:,0]=local[:,0]
    out[:,1]=y
    out[:,2]=local[:,1]
    out[:,3]=tri[0,3]
    attrs=np.empty(3,dtype=ATTR)
    attrs["bits"]=attr["bits"][0]
    valid=bool(int(attr["bits"][0])&0x80000000)
    for key in ("u","v"):
        attrs[key]=weights@attr[key].astype(np.float64) if valid else 0
    direction=float(det(out[None])[0])
    if abs(direction)<=1e-9:
        return None
    if direction>0:
        out[[1,2]]=out[[2,1]]
        attrs[[1,2]]=attrs[[2,1]]
    return out,attrs


@dataclass
class ClipResult:
    page:Page
    original_area:float
    removed_area:float
    retained_area:float
    quantized_area:float
    untouched:int
    modified:int
    slivers:int


def clip_page(page,mask):
    """Subtract exact building mask while retaining original face order."""
    area=-det(page.geometry)/2
    require((area>0).all(),"composition source winding")
    total=float(area.sum())
    if mask.is_empty:
        return ClipResult(page,total,0.,total,total,len(page),0,0)
    require(mask.is_valid,"composition building mask")
    g=page.geometry
    lo=g[:,:,[0,2]].min(axis=1)
    hi=g[:,:,[0,2]].max(axis=1)
    a,b,c,d=mask.bounds
    possible=np.flatnonzero((lo[:,0]<=c)&(hi[:,0]>=a)&
                            (lo[:,1]<=d)&(hi[:,1]>=b))
    polys=shapely.polygons(g[possible][:,:,[0,2]])
    intersects=shapely.area(shapely.intersection(polys,mask))
    selected=possible[intersects>AREA_EPS]
    selected_poly=polys[intersects>AREA_EPS]
    selected_area=intersects[intersects>AREA_EPS]
    if not len(selected):
        return ClipResult(page,total,0.,total,total,len(page),0,0)
    # Split only selected rows. Whole untouched ranges are copied
    # byte-for-byte, including material, normal, RGB and source UV.
    output=[]
    cursor=0
    removed=retained=quantized=0.
    slivers=0
    for i,p,overlap in zip(selected,selected_poly,selected_area):
        i=int(i)
        if cursor<i:
            output.append(page.slice(cursor,i))
        cursor=i+1
        remain=p.difference(mask)
        removed+=float(overlap)
        retained+=remain.area
        require(abs(remain.area+overlap-area[i])<=max(1e-8,area[i]*1e-7),
                "composition fragment area conservation")
        faces=[]
        attrs=[]
        for points in tessellate(remain):
            q=transform_fragment(g[i],page.attributes[i],points)
            if q is None:
                slivers+=1
                continue
            faces.append(q[0])
            attrs.append(q[1])
        if faces:
            f=np.stack(faces)
            uv=np.stack(attrs)
            quantized+=float((-det(f)/2).sum())
            output.append(Page(f,uv,np.full(len(f),page.materials[i],dtype="<u2")))
    if cursor<len(page):
        output.append(page.slice(cursor,len(page)))
    untouched=len(page)-len(selected)
    unchanged_area=total-float(area[selected].sum())
    retained+=unchanged_area
    quantized+=unchanged_area
    require(abs(total-removed-retained)<=max(.001,total*1e-7),
            "composition page area conservation")
    require(abs(quantized-retained)<=max(.02,retained*2e-5),
            "composition quantized page area")
    return ClipResult(concatenate(output),total,removed,retained,quantized,
                      untouched,len(selected),slivers)


def context_page(vertices,triangles,rgb):
    """Render-only bare earth context, lowered by the established 20 cm."""
    q=vertices[triangles].astype("<f4")
    geometry=np.empty((len(q),3,4),dtype="<f4")
    geometry[:,:,:3]=q
    geometry[:,:,1]-=np.float32(.2)
    geometry[:,:,3]=rgb
    a=geometry[:,1,:3].astype(np.float64)-geometry[:,0,:3]
    b=geometry[:,2,:3].astype(np.float64)-geometry[:,0,:3]
    n=np.cross(a,b)
    length=np.linalg.norm(n,axis=1)
    require((length>0).all() and (n[:,1]>0).all(),"context normal")
    n/=length[:,None]
    encoded=np.rint(np.clip(n,-1,1)*511).astype(np.int32)&1023
    bits=(encoded[:,0]|(encoded[:,1]<<10)|(encoded[:,2]<<20)|0x40000000).astype("<u4")
    attributes=np.zeros((len(q),3),dtype=ATTR)
    attributes["bits"]=bits[:,None]
    return Page(geometry,attributes,np.zeros(len(q),dtype="<u2"))
