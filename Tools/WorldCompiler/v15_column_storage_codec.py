"""Bit-exact column codec for V15 face-road and flat-layer storage.

The GPU ABI remains NYCFC001 / NYCFLAT1 after decoding. This is an
outer storage representation, not a new geometric approximation.
Every word is treated as an unsigned bit pattern, including Float32
signed zero. No vertex sorting, primitive reordering or quantization.
"""
from dataclasses import dataclass
import struct
import numpy as np

MAGIC=b"NYCCOL01"
VERSION=1
ROAD=1
FLAT=2
HEADER=struct.Struct("<8s8I")
SECTION=struct.Struct("<4I")
BLOCK=struct.Struct("<BBHI")
BLOCK_WORDS=1024
MAX_RAW=32+131072*48
MAX_FILE=MAX_RAW+128*1024
RAW=0
CONST=1
FOR=2
XOR=3
DELTA=4
PALETTE=5
RUN=6
MODES=(RAW,CONST,FOR,XOR,DELTA,PALETTE,RUN)
DTYPES={2:np.dtype("<u2"),4:np.dtype("<u4")}


def require(ok,label):
    if not ok:
        raise ValueError(label)


def dtype(width):
    require(width in DTYPES,"column word width")
    return DTYPES[width]


def mask(width):
    return (1<<(width*8))-1


def word(value,width):
    require(0<=int(value)<=mask(width),"column word range")
    return int(value).to_bytes(width,"little")


def width_for(values):
    return int(values.max()).bit_length() if len(values) else 0


def pack_bits(values,bits):
    require(0<=bits<=32,"column bit width")
    if not bits:
        require(not np.any(values),"column zero bit stream")
        return b""
    v=np.asarray(values,dtype=np.uint64)
    require((v<(1<<bits)).all(),"column bit value")
    matrix=((v[:,None]>>np.arange(bits,dtype=np.uint64))&1).astype(np.uint8)
    return np.packbits(matrix.reshape(-1),bitorder="little").tobytes()


def unpack_bits(data,count,bits):
    require(0<=bits<=32 and 0<=count<=BLOCK_WORDS,"column bit extent")
    require(len(data)==(count*bits+7)//8,"column packed length")
    if not bits:return np.zeros(count,dtype=np.uint64)
    if count*bits%8:
        require(data[-1]>>(count*bits%8)==0,"column nonzero padding")
    raw=np.unpackbits(np.frombuffer(data,dtype=np.uint8),bitorder="little",count=count*bits)
    return (raw.reshape(count,bits).astype(np.uint64)<<np.arange(bits,dtype=np.uint64)).sum(axis=1)


def differences(values,width):
    v=values.astype(np.int64)
    m=mask(width)
    d=(v[1:]-v[:-1])&m
    signed=np.where(d>(m>>1),d-(m+1),d)
    return np.where(signed>=0,signed*2,-signed*2-1).astype(np.uint64)


def encode_block(values,width):
    require(values.dtype==dtype(width) and 0<len(values)<=BLOCK_WORDS,"column input block")
    count=len(values)
    raw=values.tobytes()
    if np.all(values==values[0]):
        return BLOCK.pack(CONST,0,count,width)+word(values[0],width),CONST
    candidates=[(RAW,0,raw)]
    v=values.astype(np.uint64)
    base=int(v.min())
    relative=v-base
    b=width_for(relative)
    candidates.append((FOR,b,word(base,width)+pack_bits(relative,b)))
    xor=v[1:]^v[:-1]
    b=width_for(xor)
    candidates.append((XOR,b,word(v[0],width)+pack_bits(xor,b)))
    delta=differences(values,width)
    b=width_for(delta)
    candidates.append((DELTA,b,word(v[0],width)+pack_bits(delta,b)))
    unique,inverse=np.unique(values,return_inverse=True)
    if len(unique)<=256:
        b=(len(unique)-1).bit_length()
        body=struct.pack("<H",len(unique))+unique.tobytes()+pack_bits(inverse,b)
        candidates.append((PALETTE,b,body))
    boundaries=np.flatnonzero(values[1:]!=values[:-1])+1
    starts=np.r_[0,boundaries]
    ends=np.r_[boundaries,count]
    if len(starts)*(width+2)<len(raw):
        body=bytearray()
        for i,j in zip(starts,ends):
            body.extend(struct.pack("<H",int(j-i)))
            body.extend(word(values[i],width))
        candidates.append((RUN,0,bytes(body)))
    mode,bits,payload=min(candidates,key=lambda p:(len(p[2]),p[0]))
    return BLOCK.pack(mode,bits,count,len(payload))+payload,mode


def decode_block(payload,mode,bits,count,width):
    require(mode in MODES and 0<count<=BLOCK_WORDS and 0<=bits<=width*8 and
            len(payload)<=count*width,"column block bounds")
    dt=dtype(width)
    m=mask(width)
    if mode==RAW:
        require(bits==0 and len(payload)==count*width,"column raw block")
        return np.frombuffer(payload,dtype=dt)
    if mode==CONST:
        require(bits==0 and len(payload)==width,"column constant block")
        return np.full(count,int.from_bytes(payload,"little"),dtype=dt)
    require(len(payload)<count*width,"column nonbeneficial block")
    if mode in (FOR,XOR,DELTA):
        require(len(payload)>=width,"column base extent")
        base=int.from_bytes(payload[:width],"little")
        length=count if mode==FOR else count-1
        v=unpack_bits(payload[width:],length,bits)
        require(width_for(v)==bits,"column nonminimal bit width")
        if mode==FOR:
            require(int(v.min())==0 and int(v.max())<=m-base,"column FOR overflow")
            return (v+base).astype(dt)
        require(count>1,"column predictive count")
        if mode==XOR:
            return np.bitwise_xor.accumulate(np.r_[np.uint64(base),v]).astype(dt)
        d=v.astype(np.int64)
        d=np.where(d%2==0,d//2,-(d//2)-1)
        return (np.cumsum(np.r_[np.int64(base),d],dtype=np.int64)&m).astype(dt)
    if mode==PALETTE:
        require(len(payload)>=2,"column palette header")
        n=struct.unpack_from("<H",payload)[0]
        end=2+n*width
        require(2<=n<=min(256,count) and bits==(n-1).bit_length() and end<=len(payload),
                "column palette extent")
        keys=np.frombuffer(payload[2:end],dtype=dt)
        require((keys[1:]>keys[:-1]).all(),"column palette order")
        indices=unpack_bits(payload[end:],count,bits)
        require((indices<n).all() and len(np.unique(indices))==n,"column palette references")
        return keys[indices]
    require(mode==RUN and bits==0 and len(payload)%(2+width)==0,"column run layout")
    result=np.empty(count,dtype=dt)
    cursor=0
    prev=None
    for i in range(0,len(payload),2+width):
        n=struct.unpack_from("<H",payload,i)[0]
        value=int.from_bytes(payload[i+2:i+2+width],"little")
        require(0<n<=count-cursor and value!=prev,"column run canonical")
        result[cursor:cursor+n]=value
        cursor+=n
        prev=value
    require(cursor==count,"column run total")
    return result


@dataclass(frozen=True)
class Layout:
    kind:int
    x:int
    z:int
    sub:int
    triangles:int
    vertices:int
    groups:tuple

    @property
    def section_count(self):
        return sum(columns for _,_,columns in self.groups)

    @property
    def bytes(self):
        return 32+sum(width*rows*columns for width,rows,columns in self.groups)


def layout(raw):
    require(32<=len(raw)<=MAX_RAW,"column source extent")
    magic,x,z,a,b,c,d=struct.unpack_from("<8sii4I",raw)
    require(-4<=x<=4 and -4<=z<=4,"column source cell")
    if magic==b"NYCFC001":
        page,n,k,reserved=a,b,c,d
        require(0<=page<=16 and 0<n<=16000 and 0<k<=min(n*3,48000) and reserved==0,
                "column road source header")
        groups=((4,k,5),(2,n,3),(4,n,2),(2,n,1))
        value=Layout(ROAD,x,z,page,n,k,groups)
    else:
        require(magic==b"NYCFLAT1","column source magic")
        kind,mode,n,k=a,b,c,d
        require(kind in (1,2) and mode in (0,2,4) and 0<=n<=131072 and 0<=k<=n*3,
                "column flat source header")
        if mode==0:
            require(k==n*3,"column flat raw vertices")
            groups=((4,k,4),)
        else:
            require(n>0 and k>0 and (mode==2)==(k<=65536),"column flat index width")
            groups=((4,k,4),(mode,n,3))
        value=Layout(FLAT,x,z,kind,n,k,groups)
    require(value.bytes==len(raw),"column source layout")
    return value


def sections(raw,info):
    cursor=32
    for width,rows,columns in info.groups:
        size=width*rows*columns
        array=np.frombuffer(raw,dtype=dtype(width),count=rows*columns,offset=cursor).reshape(rows,columns)
        cursor+=size
        for column in range(columns):
            yield width,np.ascontiguousarray(array[:,column])
    require(cursor==len(raw),"column source end")


def encode(raw):
    info=layout(raw)
    output=bytearray(HEADER.pack(MAGIC,VERSION,info.kind,len(raw),info.section_count,
                                 BLOCK_WORDS,32,0,0))
    output.extend(raw[:32])
    stats={str(m):0 for m in MODES}
    for width,values in sections(raw,info):
        count=len(values)
        blocks=(count+BLOCK_WORDS-1)//BLOCK_WORDS
        body=bytearray()
        for offset in range(0,count,BLOCK_WORDS):
            block,mode=encode_block(values[offset:offset+BLOCK_WORDS],width)
            body.extend(block)
            stats[str(mode)]+=1
        output.extend(SECTION.pack(width,count,blocks,len(body)))
        output.extend(body)
    require(len(output)<=MAX_FILE,"column encoded size")
    return bytes(output),stats


def decode(raw):
    require(HEADER.size+32<=len(raw)<=MAX_FILE,"column storage extent")
    magic,version,kind,original,section_count,limit,header_bytes,flags,reserved=HEADER.unpack_from(raw)
    require(magic==MAGIC and version==VERSION and kind in (ROAD,FLAT)
            and 32<=original<=MAX_RAW and 4<=section_count<=11
            and limit==BLOCK_WORDS and header_bytes==32 and flags==reserved==0,"column storage header")
    source_header=raw[HEADER.size:HEADER.size+32]
    # Validate source header without allocating the original payload.
    source_magic,x,z,a,b,c,d=struct.unpack("<8sii4I",source_header)
    require(-4<=x<=4 and -4<=z<=4,"column stored source cell")
    if kind==ROAD:
        require(source_magic==b"NYCFC001" and 0<=a<=16 and 0<b<=16000 and
                0<c<=min(48000,b*3) and d==0,"column stored road header")
        groups=((4,c,5),(2,b,3),(4,b,2),(2,b,1))
    else:
        require(source_magic==b"NYCFLAT1" and a in (1,2) and b in (0,2,4)
                and 0<=c<=131072 and 0<=d<=c*3,"column stored flat header")
        if b==0:
            require(d==c*3,"column stored flat raw")
            groups=((4,d,4),)
        else:
            require(c>0 and d>0 and (b==2)==(d<=65536),"column stored flat index")
            groups=((4,d,4),(b,c,3))
    require(sum(columns for _,_,columns in groups)==section_count and
            32+sum(w*n*k for w,n,k in groups)==original,"column stored source span")
    cursor=HEADER.size+32
    output=bytearray(source_header)
    for width,rows,columns in groups:
        array=np.empty((rows,columns),dtype=dtype(width))
        for column in range(columns):
            require(cursor+SECTION.size<=len(raw),"column section truncated")
            w,n,blocks,size=SECTION.unpack_from(raw,cursor)
            cursor+=SECTION.size
            require(w==width and n==rows and blocks==(n+limit-1)//limit and
                    size<=n*w+blocks*BLOCK.size and size<=len(raw)-cursor,"column section header")
            end=cursor+size
            offset=0
            for _ in range(blocks):
                require(cursor+BLOCK.size<=end,"column block truncated")
                mode,bits,count,span=BLOCK.unpack_from(raw,cursor)
                cursor+=BLOCK.size
                require(count==min(limit,n-offset) and span<=end-cursor,"column block span")
                values=decode_block(raw[cursor:cursor+span],mode,bits,count,width)
                cursor+=span
                array[offset:offset+count,column]=values
                offset+=count
            require(cursor==end and offset==n,"column section end")
        output.extend(array.tobytes())
    require(cursor==len(raw) and len(output)==original,"column storage trailing bytes")
    result=bytes(output)
    require(layout(result).kind==kind,"column final identity")
    return result
