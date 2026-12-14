"""Lossless face-constant factoring of the complete V15 road render pages.

Only pages whose three original RGB and packed normal/UV-validity words
agree on each triangle are eligible. Position and UV bits are untouched.
The new vertex key contains exactly five original Float32 words. Face
records retain the two omitted words and the original material ID.
"""
from dataclasses import dataclass
import struct
import numpy as np

HEADER=struct.Struct("<8siiIIII")
MAGIC=b"NYCFC001"
VERTEX_BYTES=20
MAX_TRIANGLES=16000
MAX_VERTICES=48000
FACE_BYTES=8
MATERIAL_BYTES=2

def require(ok,label):
    if not ok:
        raise ValueError(label)

@dataclass(frozen=True)
class CompactPage:
    vertices:np.ndarray
    indices:np.ndarray
    faces:np.ndarray
    materials:bytes

    @property
    def vertex_count(self):return len(self.vertices)

    @property
    def triangle_count(self):return len(self.faces)

    @property
    def payload_bytes(self):
        return self.vertices.nbytes+self.indices.nbytes+self.faces.nbytes+len(self.materials)

    def expand(self):
        n=self.triangle_count
        key=self.vertices[self.indices].reshape(n,3,5)
        geometry=np.empty((n,3,4),dtype="<u4")
        attributes=np.empty((n,3,3),dtype="<u4")
        geometry[:,:,:3]=key[:,:,:3]
        geometry[:,:,3]=self.faces[:,0,None]
        attributes[:,:,0]=self.faces[:,1,None]
        attributes[:,:,1:]=key[:,:,3:]
        return geometry.tobytes(),attributes.tobytes(),self.materials

def validate_words(g,a):
    # Geometry is still the exact existing diagnostic source ABI.
    p=g.view("<f4")
    u=a[:,:,1:].copy().view("<f4")
    require(np.isfinite(p).all() and np.isfinite(u).all(),"face codec finite geometry")
    require((p[:,:,[0,2]]>=0).all() and (p[:,:,[0,2]]<=64).all()
            and (np.abs(p[:,:,1])<=10000).all(),"face codec vertex bounds")
    color=p[:,:,3]
    require((color>=0).all() and (color<=16777215).all()
            and (color==np.floor(color)).all(),"face codec RGB")
    require((g[:,:,3]==g[:,:1,3]).all(),"face codec nonconstant color")
    require((a[:,:,0]==a[:,:1,0]).all(),"face codec nonconstant packed normal")
    bits=a[:,:,0]
    require(((bits&0x40000000)!=0).all(),"face codec missing normal")
    absent=(bits&0x80000000)==0
    # Invalid UV slots are encoded as numeric zero by the original ABI.
    # Preserve a negative-zero word if the source contains one.
    require((u[absent]==0).all() and (np.abs(u)<=1e6).all(),"face codec UV")
    xyz=p[:,:,:3].astype(np.float64)
    ab=xyz[:,1]-xyz[:,0]
    ac=xyz[:,2]-xyz[:,0]
    require((ab[:,0]*ac[:,2]-ab[:,2]*ac[:,0]<-1e-9).all(),"face codec winding")

def identity(x,z,page,regional=False):
    bounds=(-24<=x<=23 and -24<=z<=23) if regional else (-5<=x<=5 and -5<=z<=4)
    require(type(x) is int and type(z) is int and bounds
            and isinstance(page,int) and 0<=page<=16,"face codec page identity")

def encode(geometry,attributes,materials,x,z,page,*,regional=False):
    identity(x,z,page,regional)
    require(len(geometry)%48==0,"face codec source geometry")
    n=len(geometry)//48
    require(0<n<=MAX_TRIANGLES and len(attributes)==n*36 and len(materials)==n*2,
            "face codec source span")
    g=np.frombuffer(geometry,dtype="<u4").reshape(n,3,4)
    a=np.frombuffer(attributes,dtype="<u4").reshape(n,3,3)
    validate_words(g,a)
    # Never compare floats or quantize. NaN is rejected above, and signed
    # zeros remain distinct keys if their source bits differ.
    key=np.ascontiguousarray(np.concatenate((g[:,:,:3],a[:,:,1:]),axis=2)).reshape(n*3,5)
    keys=key.view(np.dtype((np.void,VERTEX_BYTES))).ravel()
    _,first,inverse=np.unique(keys,return_index=True,return_inverse=True)
    order=np.argsort(first)
    vertices=np.ascontiguousarray(key[first[order]],dtype="<u4")
    require(0<len(vertices)<=min(n*3,MAX_VERTICES),"face codec vertex count")
    remap=np.empty(len(order),dtype="<u2")
    remap[order]=np.arange(len(order),dtype="<u2")
    indices=remap[inverse].astype("<u2")
    faces=np.ascontiguousarray(np.column_stack((g[:,0,3],a[:,0,0])),dtype="<u4")
    header=HEADER.pack(MAGIC,x,z,page,n,len(vertices),0)
    payload=header+vertices.tobytes()+indices.tobytes()+faces.tobytes()+materials
    return payload,len(vertices)

def decode(raw,x,z,page,*,regional=False):
    identity(x,z,page,regional)
    require(len(raw)>=HEADER.size,"face codec header extent")
    magic,px,pz,p,n,k,reserved=HEADER.unpack_from(raw)
    require((magic,px,pz,p,reserved)==(MAGIC,x,z,page,0)
            and 0<n<=MAX_TRIANGLES and 0<k<=min(n*3,MAX_VERTICES),"face codec header")
    vertex_end=HEADER.size+k*VERTEX_BYTES
    index_end=vertex_end+n*6
    face_end=index_end+n*FACE_BYTES
    require(len(raw)==face_end+n*MATERIAL_BYTES,"face codec payload extent")
    vertices=np.frombuffer(raw,dtype="<u4",count=k*5,offset=HEADER.size).reshape(k,5)
    indices=np.frombuffer(raw,dtype="<u2",count=n*3,offset=vertex_end)
    faces=np.frombuffer(raw,dtype="<u4",count=n*2,offset=index_end).reshape(n,2)
    require((indices<k).all() and len(np.unique(indices))==k,"face codec vertex references")
    require(len(np.unique(vertices.view(np.dtype((np.void,VERTEX_BYTES)))))==k,
            "face codec duplicate vertex")
    decoded=CompactPage(vertices,indices,faces,raw[face_end:])
    g,a,_=decoded.expand()
    validate_words(np.frombuffer(g,dtype="<u4").reshape(n,3,4),
                   np.frombuffer(a,dtype="<u4").reshape(n,3,3))
    require(decoded.payload_bytes==len(raw)-HEADER.size,"face codec decoded span")
    return decoded
