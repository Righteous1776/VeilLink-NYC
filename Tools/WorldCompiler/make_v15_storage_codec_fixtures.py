"""Small cross-language fixtures independent of large city artifacts.

Force all seven column modes instead of relying on compressor selection.
The fixture words are structural ABI bit patterns, not valid city meshes.
The already accepted real-resource harness separately validates geometry.
"""
import json
from pathlib import Path
import struct
import sys
import zlib

import numpy as np

from v15_column_storage_codec import (
    MAGIC,HEADER,SECTION,BLOCK,BLOCK_WORDS,RAW,CONST,FOR,XOR,DELTA,PALETTE,RUN,
    pack_bits,decode,decode_block,differences,word,width_for,
)

COUNT=300
WIDTH=4
SOURCE_HEADER=struct.pack("<8sii4I",b"NYCFLAT1",0,0,1,0,COUNT//3,COUNT)


def pattern(mode):
    i=np.arange(COUNT,dtype="<u4")
    if mode==RAW:return np.bitwise_xor(i*2654435761,0x80000000).astype("<u4")
    if mode==CONST:return np.full(COUNT,0x80000000,dtype="<u4")
    if mode==FOR:return (0xffff0000+i%31).astype("<u4")
    if mode==XOR:return (0x40000000^(i%32)).astype("<u4")
    if mode==DELTA:return ((i.astype(np.uint64)+0xfffffff0)&0xffffffff).astype("<u4")
    if mode==PALETTE:return np.array([1,0x80000000,0xffffffff],dtype="<u4")[i%3]
    if mode==RUN:return np.repeat(np.array([5,7,0xffffffff],dtype="<u4"),100)
    raise ValueError("fixture mode")


def forced(mode):
    a=pattern(mode)
    v=a.astype(np.uint64)
    bits=0
    if mode==RAW:
        payload=a.tobytes()
    elif mode==CONST:
        payload=word(a[0],WIDTH)
    elif mode==FOR:
        base=int(v.min())
        codes=v-base
        bits=width_for(codes)
        payload=word(base,WIDTH)+pack_bits(codes,bits)
    elif mode in (XOR,DELTA):
        codes=v[1:]^v[:-1] if mode==XOR else differences(a,WIDTH)
        bits=width_for(codes)
        payload=word(v[0],WIDTH)+pack_bits(codes,bits)
    elif mode==PALETTE:
        keys,indices=np.unique(a,return_inverse=True)
        bits=(len(keys)-1).bit_length()
        payload=struct.pack("<H",len(keys))+keys.tobytes()+pack_bits(indices,bits)
    elif mode==RUN:
        payload=b"".join(struct.pack("<HI",100,int(a[j])) for j in (0,100,200))
    else:
        raise ValueError("fixture mode")
    assert decode_block(payload,mode,bits,COUNT,WIDTH).tobytes()==a.tobytes()
    return a,BLOCK.pack(mode,bits,COUNT,len(payload))+payload


def envelope(block):
    section=SECTION.pack(WIDTH,COUNT,1,len(block))+block
    return HEADER.pack(MAGIC,1,2,32+COUNT*WIDTH*4,4,BLOCK_WORDS,32,0,0)+SOURCE_HEADER+section*4


def bad_block(data,offset,replacement):
    changed=bytearray(data)
    changed[offset:offset+len(replacement)]=replacement
    return bytes(changed)


def build(root):
    root.mkdir(parents=True,exist_ok=False)
    cases=[]
    def fixture(name,kind,data,expected=None,extent=None):
        path=name+".bin"
        (root/path).write_bytes(data)
        row=dict(name=name,kind=kind,input=path,valid=expected is not None)
        if expected is not None:
            target=name+".expected"
            (root/target).write_bytes(expected)
            row["expected"]=target
        if extent is not None:row["extent"]=extent
        cases.append(row)
    blocks={}
    for mode in range(7):
        a,b=forced(mode)
        blocks[mode]=b
        raw=SOURCE_HEADER+np.repeat(a[:,None],4,axis=1).astype("<u4").tobytes()
        packed=envelope(b)
        assert decode(packed)==raw
        fixture(f"column-mode-{mode}","column",packed,raw)
    negatives=[
        ("raw-width",bad_block(blocks[RAW],1,b"\x01")),
        ("constant-width",bad_block(blocks[CONST],1,b"\x01")),
        ("for-overflow",bad_block(blocks[FOR],BLOCK.size,b"\xff\xff\xff\xff")),
        ("xor-padding",blocks[XOR][:-1]+bytes([blocks[XOR][-1]|0x80])),
        ("delta-width",bad_block(blocks[DELTA],1,b"\x21")),
        ("palette-duplicate",bad_block(blocks[PALETTE],BLOCK.size+2+4,blocks[PALETTE][BLOCK.size+2:BLOCK.size+6])),
        ("run-zero",bad_block(blocks[RUN],BLOCK.size,b"\0\0")),
        ("run-repeated",bad_block(blocks[RUN],BLOCK.size+6+2,blocks[RUN][BLOCK.size+2:BLOCK.size+6])),
    ]
    for name,block in negatives:
        data=envelope(block)
        try:decode(data)
        except ValueError:pass
        else:raise AssertionError("negative fixture accepted: "+name)
        fixture("invalid-"+name,"column",data)
    raw=(bytes(range(256))*1024)+b"NYC exact entropy fixture"
    compressed=zlib.compress(raw,9)
    fixture("zlib-exact","zlib",compressed,raw,len(raw))
    for name,data,n in [
        ("truncated",compressed[:-1],len(raw)),
        ("trailing",compressed+b"\0",len(raw)),
        ("concatenated",compressed+compressed,len(raw)),
        ("short-output",compressed,len(raw)-1),
        ("long-output",compressed,len(raw)+1),
        ("checksum",compressed[:-1]+bytes([compressed[-1]^1]),len(raw)),
        ("oversize",compressed,8*1024*1024+1),
    ]:
        fixture("zlib-"+name,"zlib",data,extent=n)
    (root/"fixtures.json").write_text(json.dumps(cases,separators=(",",":")))
    print(f"cross-language storage fixtures {len(cases)}")


if __name__=="__main__":build(Path(sys.argv[1]))
