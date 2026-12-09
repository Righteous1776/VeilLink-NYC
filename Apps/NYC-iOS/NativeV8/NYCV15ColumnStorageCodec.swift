import Foundation

/// Bounded storage decoder. The output is the unchanged existing Metal
/// resource ABI. This decoder never performs Float32 arithmetic.
enum V15ColumnStorageCodec{
    enum Invalid:Error,Equatable{case extent,header,layout,block,padding,range}
    static let limit=1024
    static let maxRaw=32+131072*48
    static let maxFile=maxRaw+128*1024
    struct Group{
        let width,rows,columns:Int
    }
    private struct Cursor{
        let data:Data
        let end:Int
        var offset:Int
        init(_ data:Data,offset:Int=0,end:Int?=nil){
            self.data=data;self.offset=offset;self.end=end ?? data.count
        }
        mutating func byte()throws->UInt8{
            guard offset>=0,offset<end else{throw Invalid.extent}
            defer{offset+=1}
            return data[data.startIndex+offset]
        }
        mutating func word(_ width:Int)throws->UInt32{
            guard width==2 || width==4 else{throw Invalid.layout}
            var v:UInt32=0
            for i in 0..<width{v |= UInt32(try byte())<<UInt32(i*8)}
            return v
        }
        mutating func int()throws->Int{Int(try word(4))}
        mutating func span(_ length:Int)throws->Cursor{
            guard length>=0,length<=end-offset else{throw Invalid.extent}
            let start=offset;offset+=length
            return Cursor(data,offset:start,end:offset)
        }
        mutating func bytes(_ length:Int)throws->Data{
            let s=try span(length)
            return data.subdata(in:(data.startIndex+s.offset)..<(data.startIndex+s.end))
        }
        func finish()throws{
            guard offset==end else{throw Invalid.layout}
        }
        var remaining:Int{end-offset}
    }
    private static func mask(_ width:Int)->UInt64{
        width==2 ? 65535:4294967295
    }
    private static func bits(_ v:UInt64)->Int{64-v.leadingZeroBitCount}
    private static func unpack(_ c:inout Cursor,count:Int,width:Int)throws->[UInt64]{
        guard (0...limit).contains(count),(0...32).contains(width),
              c.remaining==(count*width+7)/8 else{throw Invalid.block}
        if width==0{return [UInt64](repeating:0,count:count)}
        let mask=(UInt64(1)<<UInt64(width))-1
        var acc:UInt64=0,available=0
        var result=[UInt64]();result.reserveCapacity(count)
        for _ in 0..<count{
            while available<width{
                acc |= UInt64(try c.byte())<<UInt64(available)
                available+=8
            }
            result.append(acc&mask)
            acc >>= UInt64(width)
            available-=width
        }
        guard acc==0 else{throw Invalid.padding}
        try c.finish()
        return result
    }
    private static func block(_ c:inout Cursor,mode:Int,bits widthBits:Int,count:Int,width:Int)throws->[UInt32]{
        guard (0...6).contains(mode),(1...limit).contains(count),
              (0...width*8).contains(widthBits),c.remaining<=count*width else{throw Invalid.block}
        let span=c.remaining,m=mask(width)
        switch mode{
        case 0:
            guard widthBits==0,span==count*width else{throw Invalid.block}
            var a=[UInt32]();a.reserveCapacity(count)
            for _ in 0..<count{a.append(try c.word(width))}
            return a
        case 1:
            guard widthBits==0,span==width else{throw Invalid.block}
            let v=try c.word(width)
            return [UInt32](repeating:v,count:count)
        default:
            guard span<count*width else{throw Invalid.block}
        }
        if (2...4).contains(mode){
            let base=UInt64(try c.word(width))
            let n=mode==2 ? count:count-1
            let codes=try unpack(&c,count:n,width:widthBits)
            guard bits(codes.max() ?? 0)==widthBits else{throw Invalid.block}
            var result=[UInt32]();result.reserveCapacity(count)
            if mode==2{
                guard codes.min()==0 else{throw Invalid.block}
                for code in codes{
                    guard code<=m-base else{throw Invalid.range}
                    result.append(UInt32(base+code))
                }
            }else{
                guard count>1 else{throw Invalid.block}
                var previous=base
                result.append(UInt32(previous))
                for code in codes{
                    if mode==3{previous ^= code}
                    else{
                        let half=Int64(code>>1)
                        let d=code&1==0 ? half:-half-1
                        previous=UInt64(bitPattern:Int64(previous)+d)&m
                    }
                    guard previous<=m else{throw Invalid.range}
                    result.append(UInt32(previous))
                }
            }
            return result
        }
        if mode==5{
            let n=Int(try c.word(2))
            guard n>=2,n<=min(256,count),bits(UInt64(n-1))==widthBits else{throw Invalid.block}
            var palette=[UInt32]()
            for _ in 0..<n{
                let value=try c.word(width)
                guard palette.last.map({$0<value}) != false else{throw Invalid.range}
                palette.append(value)
            }
            let indices=try unpack(&c,count:count,width:widthBits)
            var used=[Bool](repeating:false,count:n)
            var result=[UInt32]();result.reserveCapacity(count)
            for index in indices{
                guard index<UInt64(n) else{throw Invalid.range}
                let i=Int(index);used[i]=true;result.append(palette[i])
            }
            guard used.allSatisfy({$0}) else{throw Invalid.range}
            return result
        }
        guard mode==6,widthBits==0,span%(width+2)==0 else{throw Invalid.block}
        var result=[UInt32]();result.reserveCapacity(count)
        var prior:UInt32?
        while c.remaining>0{
            let run=Int(try c.word(2)),value=try c.word(width)
            guard run>0,run<=count-result.count,prior != value else{throw Invalid.block}
            for _ in 0..<run{result.append(value)}
            prior=value
        }
        guard result.count==count else{throw Invalid.block}
        return result
    }
    private static func layout(_ header:Data,kind:Int)throws->[Group]{
        guard header.count==32 else{throw Invalid.header}
        var c=Cursor(header,offset:8)
        let x=Int32(bitPattern:try c.word(4)),z=Int32(bitPattern:try c.word(4))
        guard (-4...4).contains(x),(-4...4).contains(z) else{throw Invalid.header}
        let a=try c.int(),b=try c.int(),d=try c.int(),e=try c.int()
        if kind==1{
            guard header.prefix(8)==Data("NYCFC001".utf8),(0...16).contains(a),
                  (1...16000).contains(b),(1...min(48000,b*3)).contains(d),e==0 else{throw Invalid.header}
            return [.init(width:4,rows:d,columns:5),.init(width:2,rows:b,columns:3),
                    .init(width:4,rows:b,columns:2),.init(width:2,rows:b,columns:1)]
        }
        guard kind==2,header.prefix(8)==Data("NYCFLAT1".utf8),(1...2).contains(a),
              [0,2,4].contains(b),(0...131072).contains(d),(0...d*3).contains(e) else{throw Invalid.header}
        if b==0{
            guard e==d*3 else{throw Invalid.header}
            return [.init(width:4,rows:e,columns:4)]
        }
        guard d>0,e>0,(b==2)==(e<=65536) else{throw Invalid.header}
        return [.init(width:4,rows:e,columns:4),.init(width:b,rows:d,columns:3)]
    }
    static func decode(_ data:Data)throws->Data{
        guard (72...maxFile).contains(data.count),data.prefix(8)==Data("NYCCOL01".utf8) else{throw Invalid.extent}
        var c=Cursor(data,offset:8)
        let version=try c.int(),kind=try c.int(),original=try c.int(),sections=try c.int()
        let blockLimit=try c.int(),headerBytes=try c.int(),flags=try c.int(),reserved=try c.int()
        guard version==1,(1...2).contains(kind),(32...maxRaw).contains(original),
              (4...11).contains(sections),blockLimit==limit,headerBytes==32,flags==0,reserved==0 else{throw Invalid.header}
        let header=try c.bytes(32)
        let groups=try layout(header,kind:kind)
        guard groups.reduce(0,{$0+$1.columns})==sections,
              32+groups.reduce(0,{$0+$1.width*$1.rows*$1.columns})==original else{throw Invalid.layout}
        var output=Data(count:original)
        output.replaceSubrange(0..<32,with:header)
        var groupOffset=32
        for group in groups{
            let n=group.rows,w=group.width,k=group.columns
            for column in 0..<k{
                let width=try c.int(),count=try c.int(),blocks=try c.int(),size=try c.int()
                guard width==w,count==n,blocks==(n+limit-1)/limit,size<=n*w+blocks*8 else{throw Invalid.layout}
                var section=try c.span(size),row=0
                for _ in 0..<blocks{
                    let mode=Int(try section.byte()),b=Int(try section.byte())
                    let length=Int(try section.word(2)),span=try section.int()
                    guard length==min(limit,n-row) else{throw Invalid.block}
                    var body=try section.span(span)
                    let values=try block(&body,mode:mode,bits:b,count:length,width:w)
                    try body.finish()
                    guard values.count==length else{throw Invalid.block}
                    output.withUnsafeMutableBytes{(raw:UnsafeMutableRawBufferPointer) in
                        for (i,v) in values.enumerated(){
                            let start=groupOffset+((row+i)*k+column)*w
                            for j in 0..<w{raw[start+j]=UInt8(truncatingIfNeeded:v>>UInt32(j*8))}
                        }
                    }
                    row+=length
                }
                guard row==n else{throw Invalid.layout}
                try section.finish()
            }
            groupOffset+=n*w*k
        }
        try c.finish()
        guard groupOffset==original else{throw Invalid.layout}
        return output
    }
}
