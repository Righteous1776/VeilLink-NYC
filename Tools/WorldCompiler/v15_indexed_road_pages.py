"""Lossless page-local vertex indexing for the verified curved-road format.

Deduplicate the full 28-byte vertex record, not positions alone: normal,
UV validity, UV, and legacy RGB remain exact. Triangle order and material
IDs are unchanged. Contact triangles are independent of render indices.
"""
import struct
import numpy as np

HEADER=struct.Struct("<8siiIIII")
MAGIC=b"NYCIDX01"
VERTEX_BYTES=28
MAX_TRIANGLES=16000
MAX_VERTICES=MAX_TRIANGLES*3

def encode(metal,attr,material,x,z,page):
    if len(metal)%48 or not 0<len(metal)//48<=MAX_TRIANGLES:
        raise ValueError("indexed page geometry extent")
    n=len(metal)//48
    if len(attr)!=n*36 or len(material)!=n*2 or not 0<=page<=32:
        raise ValueError("indexed page attribute extent")
    geometry=np.frombuffer(metal,dtype=np.uint8).reshape(-1,16)
    attributes=np.frombuffer(attr,dtype=np.uint8).reshape(-1,12)
    full=np.ascontiguousarray(np.concatenate((geometry,attributes),axis=1))
    # np.unique compares all bytes; no quantization, normal averaging,
    # or welding across UV/material discontinuities.
    keys=full.view(np.dtype((np.void,VERTEX_BYTES))).ravel()
    _,first,inverse=np.unique(keys,return_index=True,return_inverse=True)
    order=np.argsort(first)
    vertices=full[first[order]]
    remap=np.empty(len(order),dtype=np.uint16)
    remap[order]=np.arange(len(order),dtype=np.uint16)
    indices=remap[inverse].astype("<u2")
    if not 0<len(vertices)<=MAX_VERTICES:
        raise ValueError("indexed vertex extent")
    return HEADER.pack(MAGIC,x,z,page,n,len(vertices),0)+vertices.tobytes()+indices.tobytes()+material,len(vertices)

def decode(raw,x,z,page):
    if len(raw)<HEADER.size:raise ValueError("indexed header extent")
    magic,a,b,p,n,k,reserved=HEADER.unpack_from(raw)
    if (magic,a,b,p,reserved)!=(MAGIC,x,z,page,0) or not 0<n<=MAX_TRIANGLES or not 0<k<=min(n*3,MAX_VERTICES):
        raise ValueError("indexed header")
    at=HEADER.size+k*VERTEX_BYTES
    if len(raw)!=at+n*8:raise ValueError("indexed payload extent")
    vertex=np.frombuffer(raw,dtype=np.uint8,count=k*VERTEX_BYTES,offset=HEADER.size).reshape(k,VERTEX_BYTES)
    indices=np.frombuffer(raw,dtype="<u2",count=n*3,offset=at)
    if (indices>=k).any() or len(np.unique(indices))!=k:
        raise ValueError("indexed references")
    if len(np.unique(vertex.view(np.dtype((np.void,VERTEX_BYTES)))))!=k:
        raise ValueError("duplicate indexed vertex")
    expanded=vertex[indices]
    return expanded[:,:16].tobytes(),expanded[:,16:].tobytes(),raw[at+n*6:],k
