import Foundation

/// Shared readback validation; no platform image or GPU dependency.
/// HDR samples are the actual RGBA16Float render-target components.
enum V15WalkerEvidenceFault:Error,Equatable {
    case extent,nonfinite,negative,alpha,empty,uniform,geometry,lighting,identity
}
struct V15WalkerPixelBounds:Equatable,Codable{
    let minX,minY,maxX,maxY:Int
    var width:Int{maxX-minX+1}
    var height:Int{maxY-minY+1}
}
struct V15WalkerPixelEvidence:Equatable,Codable{
    let width,height,coverage,distinctColors:Int
    let bounds:V15WalkerPixelBounds
    let meanLuminance,peakLuminance:Double
    let fingerprint,maskFingerprint:UInt64
    static func decode(data:Data,width:Int,height:Int,rowBytes:Int)throws->Self{
        guard (1...1024).contains(width),(1...1024).contains(height),
              rowBytes>=width*8,rowBytes<=8192,rowBytes%8==0,data.count==rowBytes*height
        else{throw V15WalkerEvidenceFault.extent}
        var colors=Set<UInt64>(),coverage=0
        var minX=width,minY=height,maxX = -1,maxY = -1
        var total=0.0,peak=0.0
        var hash:UInt64=14695981039346656037,mask=hash
        func update(_ current:inout UInt64,_ value:UInt64){
            current=(current ^ value) &* 1099511628211
        }
        try data.withUnsafeBytes{raw in
            for y in 0..<height{
                for x in 0..<width{
                    let offset=y*rowBytes+x*8
                    let bits=(0..<4).map{UInt16(littleEndian:raw.loadUnaligned(fromByteOffset:offset+$0*2,as:UInt16.self))}
                    guard bits.allSatisfy({$0&0x7c00 != 0x7c00}) else{throw V15WalkerEvidenceFault.nonfinite}
                    let values=bits.map{Double(Float16(bitPattern:$0))}
                    guard values.allSatisfy({$0>=0}) else{throw V15WalkerEvidenceFault.negative}
                    let occupied=values[3]>0
                    update(&mask,occupied ? 1:0)
                    guard occupied else{continue}
                    guard abs(values[3]-1)<0.002 else{throw V15WalkerEvidenceFault.alpha}
                    coverage+=1
                    minX=min(minX,x);minY=min(minY,y);maxX=max(maxX,x);maxY=max(maxY,y)
                    let color=UInt64(bits[0])<<32 | UInt64(bits[1])<<16 | UInt64(bits[2])
                    colors.insert(color)
                    update(&hash,color)
                    let l=values[0]*0.2126+values[1]*0.7152+values[2]*0.0722
                    total+=l;peak=max(peak,l)
                }
            }
        }
        guard coverage>=64,coverage<width*height,maxX>=minX,maxY>=minY else{throw V15WalkerEvidenceFault.empty}
        guard colors.count>=8,peak>0,total.isFinite else{throw V15WalkerEvidenceFault.uniform}
        return .init(width:width,height:height,coverage:coverage,distinctColors:colors.count,
            bounds:.init(minX:minX,minY:minY,maxX:maxX,maxY:maxY),
            meanLuminance:total/Double(coverage),peakLuminance:peak,fingerprint:hash,maskFingerprint:mask)
    }
    func validateDayNight(_ night:Self)throws{
        guard width==night.width,height==night.height,coverage==night.coverage,
              bounds==night.bounds,maskFingerprint==night.maskFingerprint
        else{throw V15WalkerEvidenceFault.geometry}
        guard fingerprint != night.fingerprint,meanLuminance>night.meanLuminance,
              night.meanLuminance>0 else{throw V15WalkerEvidenceFault.lighting}
    }
    /// Convert actual captured HDR to an ordinary displayable RGBA image.
    /// This is for evidence display only; no runtime render quality change.
    static func preview(data:Data,width:Int,height:Int,rowBytes:Int)throws->Data{
        _=try decode(data:data,width:width,height:height,rowBytes:rowBytes)
        var result=Data(count:width*height*4)
        data.withUnsafeBytes{source in
            result.withUnsafeMutableBytes{(target:UnsafeMutableRawBufferPointer) in
                for y in 0..<height{
                    for x in 0..<width{
                        let a=y*rowBytes+x*8,b=(y*width+x)*4
                        for k in 0..<4{
                            let bits=UInt16(littleEndian:source.loadUnaligned(fromByteOffset:a+k*2,as:UInt16.self))
                            let value=Float(Float16(bitPattern:bits))
                            let mapped:Float
                            if k==3{mapped=max(0,min(1,value))}
                            else{
                                let linear=max(0,value)/(1+max(0,value))
                                mapped=linear<=0.0031308 ? linear*12.92:1.055*pow(linear,1/2.4)-0.055
                            }
                            target[b+k]=UInt8(max(0,min(255,Int((mapped*255).rounded()))))
                        }
                    }
                }
            }
        }
        return result
    }
}

struct V15WalkerProbeComparison:Equatable{
    let count:Int
    let maximumPositionError,maximumNormalError:Float
}
enum V15WalkerProbeEvidence{
    /// Output layout is two float4 values per vertex. Compare both
    /// position and unnormalized normal before applying the world transform.
    static func compare(bank:V15WalkerSkinBank,sample:V15WalkerSkinSample,data:Data)throws->V15WalkerProbeComparison{
        guard data.count==bank.vertices.count*32 else{throw V15WalkerEvidenceFault.extent}
        var position:Float=0,normal:Float=0
        try data.withUnsafeBytes{raw in
            for i in bank.vertices.indices{
                let reference=try bank.evaluated(vertex:i,sample:sample)
                for k in 0..<6{
                    let offset=i*32+(k<3 ? k:k+1)*4
                    let value=Float(bitPattern:UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:offset,as:UInt32.self)))
                    let expected=k<3 ? reference.position[k]:reference.normal[k-3]
                    guard value.isFinite,expected.isFinite else{throw V15WalkerEvidenceFault.nonfinite}
                    let error=abs(value-expected)
                    guard error<=0.0002+abs(expected)*0.0001 else{throw V15WalkerEvidenceFault.geometry}
                    if k<3{position=max(position,error)}else{normal=max(normal,error)}
                }
            }
        }
        return .init(count:bank.vertices.count,maximumPositionError:position,maximumNormalError:normal)
    }
}
