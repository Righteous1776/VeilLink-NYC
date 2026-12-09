"""Exact indexed flat layers for the V15 complete urban candidate.

The flat shader consumes float4(position, legacyRGB). Deduplicate the
entire 16-byte record, not merely position. Preserve corner order and
every IEEE754 bit, including signed zero. Index width is selected by
vertex count; an incompressible layer retains its original flat stream.
No quantization, triangle simplification, recoloring, or contact rewrite.
"""
from dataclasses import dataclass
import struct
import numpy as np

MAGIC=b"NYCFLAT1"
HEADER=struct.Struct("<8sii4I")
CONTEXT=1
FOUNDATION=2
RAW=0
INDEX16=2
INDEX32=4
MAX_TRIANGLES=131072
MAX_BYTES=HEADER.size+MAX_TRIANGLES*48


def require(ok,label):
    if not ok:
        raise ValueError(label)


def identity(x,z,kind):
    require(type(x) is int and type(z) is int and -4<=x<=4 and -4<=z<=4,
            "flat layer cell")
    require(kind in (CONTEXT,FOUNDATION),"flat layer kind")


def validate_corners(words,kind):
    require(words.dtype==np.dtype("<u4") and words.ndim==2 and
            words.shape[1]==4 and len(words)%3==0 and len(words)<=MAX_TRIANGLES*3,
            "flat layer vertex extent")
    q=words.view("<f4").reshape(-1,3,4)
    require(np.isfinite(q).all(),"flat layer nonfinite")
    require((q[:,:,[0,2]]>=0).all() and (q[:,:,[0,2]]<=64).all() and
            (np.abs(q[:,:,1])<=10000).all(),"flat layer vertex range")
    color=q[:,:,3]
    require((color>=0).all() and (color<=16777215).all() and
            (color==np.floor(color)).all() and (color==color[:,:1]).all(),
            "flat layer triangle color")
    xyz=q[:,:,:3].astype(np.float64)
    n=np.cross(xyz[:,1]-xyz[:,0],xyz[:,2]-xyz[:,0])
    require((np.linalg.norm(n,axis=1)>2e-10).all(),"flat layer degenerate")
    if kind==CONTEXT:
        require((n[:,1]>0).all(),"flat layer context winding")


@dataclass(frozen=True)
class FlatLayer:
    x:int
    z:int
    kind:int
    mode:int
    triangles:int
    vertices:np.ndarray
    indices:np.ndarray

    @property
    def vertex_count(self):
        return len(self.vertices)

    @property
    def render_bytes(self):
        return self.vertices.nbytes+self.indices.nbytes

    def expand(self):
        if self.mode==RAW:
            return self.vertices.tobytes()
        return self.vertices[self.indices].tobytes()


def first_use_indices(corners):
    """Canonical insertion order, independent of NumPy sorting order."""
    unique,first,inverse=np.unique(corners,axis=0,return_index=True,return_inverse=True)
    order=np.argsort(first,kind="stable")
    remap=np.empty(len(order),dtype="<u4")
    remap[order]=np.arange(len(order),dtype="<u4")
    return np.ascontiguousarray(unique[order],dtype="<u4"),remap[inverse.reshape(-1)]


def encode(raw,x,z,kind):
    identity(x,z,kind)
    require(len(raw)%48==0 and len(raw)<=MAX_TRIANGLES*48,"flat layer raw extent")
    n=len(raw)//48
    corners=np.frombuffer(raw,dtype="<u4").reshape(-1,4)
    validate_corners(corners,kind)
    if n:
        vertices,indices=first_use_indices(corners)
        mode=INDEX16 if len(vertices)<=65536 else INDEX32
        if vertices.nbytes+len(indices)*mode<len(raw):
            index=indices.astype("<u2" if mode==INDEX16 else "<u4")
            return HEADER.pack(MAGIC,x,z,kind,mode,n,len(vertices))+vertices.tobytes()+index.tobytes()
    return HEADER.pack(MAGIC,x,z,kind,RAW,n,n*3)+raw


def decode(raw,x,z,kind):
    identity(x,z,kind)
    require(HEADER.size<=len(raw)<=MAX_BYTES,"flat layer encoded extent")
    magic,px,pz,pk,mode,n,v=HEADER.unpack_from(raw)
    require((magic,px,pz,pk)==(MAGIC,x,z,kind),"flat layer header")
    require(0<=n<=MAX_TRIANGLES and 0<=v<=n*3 and mode in (RAW,INDEX16,INDEX32),
            "flat layer counts")
    if mode==RAW:
        require(v==n*3 and len(raw)==HEADER.size+v*16,"flat raw layout")
        vertices=np.frombuffer(raw,dtype="<u4",offset=HEADER.size,count=v*4).reshape(v,4)
        validate_corners(vertices,kind)
        return FlatLayer(x,z,kind,mode,n,vertices,np.empty(0,dtype="<u2"))
    require(n>0 and v>0 and (mode==INDEX16)==(v<=65536),
            "flat index width")
    require(len(raw)==HEADER.size+v*16+n*3*mode and v*16+n*3*mode<n*48,
            "flat index layout")
    vertices=np.frombuffer(raw,dtype="<u4",offset=HEADER.size,count=v*4).reshape(v,4)
    indices=np.frombuffer(raw,dtype="<u2" if mode==INDEX16 else "<u4",
                          offset=HEADER.size+v*16,count=n*3)
    require((indices<v).all(),"flat index range")
    # Check no orphan or repeated vertex records and first-use ordering.
    require(len(np.unique(vertices,axis=0))==v,"flat duplicate record")
    first=np.full(v,len(indices),dtype=np.int64)
    np.minimum.at(first,indices,np.arange(len(indices),dtype=np.int64))
    require((first<len(indices)).all() and (np.diff(first)>0).all(),
            "flat first-use identity")
    validate_corners(vertices[indices],kind)
    return FlatLayer(x,z,kind,mode,n,vertices,indices)
