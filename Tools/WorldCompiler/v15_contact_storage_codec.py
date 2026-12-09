"""Bounded, exact storage codec for complete-world native contact triangles.

All positions remain their original world-space binary32 bit patterns.
Triangle order, orientation, zero sign and all native contact data are
unchanged. Blocks are independently bounded and choose the smallest of
raw, canonical first-use dictionary, and variable-length dictionary forms.
No floating-point arithmetic is performed by the compression transform.
"""
from dataclasses import dataclass
import struct
import numpy as np

MAGIC=b"NYCCTP01"
HEADER=struct.Struct("<8sii4I")
BLOCK=struct.Struct("<6I")
RAW=0
INDEX16=1
DELTA=2
BLOCK_TRIANGLES=4096
MAX_TRIANGLES=131072
MAX_RAW=MAX_TRIANGLES*36
MAX_FILE=HEADER.size+MAX_RAW+((MAX_TRIANGLES+BLOCK_TRIANGLES-1)//BLOCK_TRIANGLES)*BLOCK.size


def require(ok,label):
    if not ok:
        raise ValueError(label)


def cell_identity(x,z):
    require(type(x) is int and type(z) is int and -4<=x<=4 and -4<=z<=4,
            "contact cell identity")


def validate_geometry(data,x,z):
    require(0<len(data)<=MAX_RAW and len(data)%36==0,"contact raw extent")
    points=np.frombuffer(data,dtype="<f4").reshape(-1,3,3).astype(np.float64)
    require(np.isfinite(points).all(),"contact finite")
    require((points[:,:,0]>=64*x-1e-5).all() and (points[:,:,0]<=64*(x+1)+1e-5).all() and
            (points[:,:,2]>=64*z-1e-5).all() and (points[:,:,2]<=64*(z+1)+1e-5).all() and
            (np.abs(points[:,:,1])<=10000).all(),"contact world bounds")
    a,b=points[:,1]-points[:,0],points[:,2]-points[:,0]
    d=a[:,0]*b[:,2]-a[:,2]*b[:,0]
    require((d < -1e-9).all(),"contact upward nondegenerate triangles")


def dictionary(corners):
    unique,first,inverse=np.unique(corners,axis=0,return_index=True,return_inverse=True)
    order=np.argsort(first,kind="stable")
    mapping=np.empty(len(order),dtype="<u2")
    mapping[order]=np.arange(len(order),dtype="<u2")
    return np.ascontiguousarray(unique[order],dtype="<u4"),mapping[inverse.reshape(-1)]


def put_varint(out,value):
    require(0<=value<=0xffffffff,"contact varint range")
    while value>=128:
        out.append((value&127)|128)
        value>>=7
    out.append(value)


class Varints:
    def __init__(self,data):
        self.data=data
        self.pos=0

    def get(self):
        value=0
        for i in range(5):
            require(self.pos<len(self.data),"contact truncated varint")
            b=self.data[self.pos]
            self.pos+=1
            require(i!=4 or b<=15,"contact varint overflow")
            value|=(b&127)<<(7*i)
            if not b&128:
                require(i==0 or b!=0,"contact noncanonical varint")
                return value
        raise ValueError("contact unterminated varint")

    def end(self):
        require(self.pos==len(self.data),"contact trailing varints")


def encode_vertices(vertices):
    # Previous value is separate per coordinate axis. XOR is reversible
    # even across sign/exponent boundaries; no delta rounding.
    out=bytearray()
    prev=[0,0,0]
    for row in vertices.tolist():
        for i,value in enumerate(row):
            put_varint(out,value^prev[i])
            prev[i]=value
    return bytes(out)


def encode_indices(indices):
    out=bytearray()
    prev=0
    for value in indices.tolist():
        delta=value-prev
        put_varint(out,delta*2 if delta>=0 else -delta*2-1)
        prev=value
    return bytes(out)


def decode_vertices(data,count):
    reader=Varints(data)
    result=np.empty((count,3),dtype="<u4")
    prev=[0,0,0]
    for i in range(count):
        for axis in range(3):
            prev[axis]^=reader.get()
            result[i,axis]=prev[axis]
    reader.end()
    return result


def decode_indices(data,count,vertices):
    reader=Varints(data)
    result=np.empty(count,dtype="<u2")
    prev=0
    for i in range(count):
        value=reader.get()
        delta=value//2 if value%2==0 else -(value//2)-1
        prev+=delta
        require(0<=prev<vertices,"contact delta index range")
        result[i]=prev
    reader.end()
    return result


def validate_dictionary(vertices,indices):
    n=len(vertices)
    require(0<n<=len(indices) and len(np.unique(vertices,axis=0))==n,
            "contact duplicate dictionary vertex")
    require((indices<n).all(),"contact dictionary index range")
    first=np.full(n,len(indices),dtype=np.int64)
    np.minimum.at(first,indices,np.arange(len(indices),dtype=np.int64))
    require((first<len(indices)).all() and (np.diff(first)>0).all(),
            "contact noncanonical dictionary order")


@dataclass(frozen=True)
class BlockInfo:
    triangles:int
    vertices:int
    mode:int
    vertex_bytes:int
    index_bytes:int

    @property
    def payload_bytes(self):
        return self.vertex_bytes+self.index_bytes

    @property
    def raw_bytes(self):
        return self.triangles*36


def choose_block(data):
    n=len(data)//36
    require(0<n<=BLOCK_TRIANGLES and len(data)==n*36,"contact block extent")
    corners=np.frombuffer(data,dtype="<u4").reshape(-1,3)
    vertices,indices=dictionary(corners)
    fixed_v=vertices.tobytes()
    fixed_i=indices.astype("<u2",copy=False).tobytes()
    delta_v=encode_vertices(vertices)
    delta_i=encode_indices(indices)
    candidates=[
        (len(data),RAW,data,b"",n*3),
        (len(fixed_v)+len(fixed_i),INDEX16,fixed_v,fixed_i,len(vertices)),
        (len(delta_v)+len(delta_i),DELTA,delta_v,delta_i,len(vertices)),
    ]
    _,mode,v,i,k=min(candidates,key=lambda a:(a[0],a[1]))
    return BlockInfo(n,k,mode,len(v),len(i)),v,i


def encode(data,x,z):
    cell_identity(x,z)
    validate_geometry(data,x,z)
    n=len(data)//36
    blocks=(n+BLOCK_TRIANGLES-1)//BLOCK_TRIANGLES
    out=bytearray(HEADER.pack(MAGIC,x,z,n,blocks,BLOCK_TRIANGLES,0))
    for begin in range(0,len(data),BLOCK_TRIANGLES*36):
        info,v,i=choose_block(data[begin:begin+BLOCK_TRIANGLES*36])
        out.extend(BLOCK.pack(info.triangles,info.vertices,info.mode,
                              info.vertex_bytes,info.index_bytes,0))
        out.extend(v)
        out.extend(i)
    require(len(out)<=MAX_FILE,"contact encoded extent")
    return bytes(out)


def decode(data,x,z):
    cell_identity(x,z)
    require(HEADER.size<=len(data)<=MAX_FILE,"contact file extent")
    magic,X,Z,n,blocks,limit,reserved=HEADER.unpack_from(data)
    require((magic,X,Z)==(MAGIC,x,z) and 0<n<=MAX_TRIANGLES and limit==BLOCK_TRIANGLES and
            blocks==(n+limit-1)//limit and reserved==0,"contact file header")
    cursor=HEADER.size
    output=bytearray()
    infos=[]
    for index in range(blocks):
        require(cursor+BLOCK.size<=len(data),"contact truncated block")
        t,k,mode,v,i,flags=BLOCK.unpack_from(data,cursor)
        cursor+=BLOCK.size
        require(t==min(limit,n-index*limit) and 0<k<=t*3 and flags==0 and
                mode in (RAW,INDEX16,DELTA) and v+i<=t*36 and
                v+i<=len(data)-cursor,"contact block header")
        vb=data[cursor:cursor+v]
        ib=data[cursor+v:cursor+v+i]
        cursor+=v+i
        if mode==RAW:
            require(k==t*3 and v==t*36 and i==0,"contact raw layout")
            expanded=vb
        else:
            require(v>0 and i>0 and v+i<t*36,"contact indexed layout")
            if mode==INDEX16:
                require(v==k*12 and i==t*6,"contact index16 layout")
                vertices=np.frombuffer(vb,dtype="<u4").reshape(k,3)
                indices=np.frombuffer(ib,dtype="<u2")
            else:
                require(k*3<=v<=k*15 and t*3<=i<=t*15,"contact delta layout")
                vertices=decode_vertices(vb,k)
                indices=decode_indices(ib,t*3,k)
            validate_dictionary(vertices,indices)
            expanded=vertices[indices].tobytes()
        require(len(expanded)==t*36,"contact expanded block")
        output.extend(expanded)
        infos.append(BlockInfo(t,k,mode,v,i))
    require(cursor==len(data) and len(output)==n*36,"contact complete extent")
    result=bytes(output)
    validate_geometry(result,x,z)
    return result,infos
