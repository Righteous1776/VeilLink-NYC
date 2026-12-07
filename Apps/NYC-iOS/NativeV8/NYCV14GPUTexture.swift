import Foundation
#if canImport(Metal) && canImport(CryptoKit)
import Metal
import CryptoKit
#endif

/// Validates build-time GPU blocks before creating a texture. No Basis
/// decoder, remote URL, or runtime download is required by this ABI.
enum V14GPUTexture {
    enum Fault: Error {case invalid(String)}
    struct Level: Codable, Equatable {
        let level,width,height,offset,bytes,bytesPerRow:Int
    }
    struct Entry: Codable, Equatable {
        let sourceSHA256,path,sha256,format,transfer:String
        let bytes,width,height:Int
        let hasAlpha:Bool
        let mips:[Level]
    }
    struct UploadSlice:Equatable {
        let level,width,y,height,offset,bytes,bytesPerRow:Int
    }
    static let uploadSliceBudget=256*1024
    // Preserve the GPU block order while bounding each decoded staging
    // allocation. Every non-final stripe ends on a four-texel row.
    static func uploadSlices(_ entry:Entry)throws->[UploadSlice]{
        try validate(entry)
        var slices=[UploadSlice](),cursor=0
        for m in entry.mips{
            let blockRows=(m.height+3)/4
            let maxRows=max(1,uploadSliceBudget/m.bytesPerRow)
            var row=0
            while row<blockRows{
                let rows=min(maxRows,blockRows-row),y=row*4
                let height=min(m.height-y,rows*4),bytes=rows*m.bytesPerRow
                let offset=m.offset+row*m.bytesPerRow
                try require(offset==cursor && bytes<=uploadSliceBudget && height>0,"GPU stripe extent")
                slices.append(.init(level:m.level,width:m.width,y:y,height:height,offset:offset,bytes:bytes,bytesPerRow:m.bytesPerRow))
                row+=rows;cursor+=bytes
            }
        }
        try require(cursor==entry.bytes,"GPU stripe coverage")
        return slices
    }
    // Simulator's partial compressed replaceRegion implementation can
    // overread the source by treating texel rows as compressed block rows.
    // Use a full mip buffer with explicit blit row/image lengths instead.
    struct MipBlitLayout:Equatable{
        let rows,sourceBytesPerRow,bytesPerRow,bytesPerImage:Int
    }
    static func mipBlitLayout(_ m:Level)throws->MipBlitLayout{
        try require((1...4096).contains(m.width) && (1...4096).contains(m.height),"blit mip dimensions")
        let rows=(m.height+3)/4,sourceRow=((m.width+3)/4)*16
        try require(m.bytesPerRow==sourceRow && m.bytes==rows*sourceRow,"blit logical extent")
        let row=((sourceRow+255)/256)*256
        let bytes=row*rows
        try require(bytes>0 && bytes<=16*1024*1024,"blit staging cap")
        return .init(rows:rows,sourceBytesPerRow:sourceRow,bytesPerRow:row,bytesPerImage:bytes)
    }
    struct Manifest: Decodable {
        let schema,status:String
        let textures:[Entry]
    }
    static func require(_ condition:Bool,_ message:String)throws{
        if !condition{throw Fault.invalid(message)}
    }
    private static func hex(_ x:String)->Bool{
        x.utf8.count==64 && x.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    static func validate(_ t:Entry)throws{
        try require(hex(t.sourceSHA256) && hex(t.sha256) && t.path==t.sourceSHA256+".gpu","texture identity")
        try require(["astc4x4","etc2rgba8"].contains(t.format) && ["sRGB","linear"].contains(t.transfer),"texture format")
        try require((1...4096).contains(t.width) && (1...4096).contains(t.height) && t.bytes>0 && t.bytes<=32*1024*1024,"texture extent")
        let maxMip=Int.bitWidth-max(t.width,t.height).leadingZeroBitCount
        try require(!t.mips.isEmpty && t.mips.count<=maxMip,"mip count")
        var end=0
        for (i,m) in t.mips.enumerated(){
            let w=max(1,t.width>>i),h=max(1,t.height>>i)
            let row=((w+3)/4)*16,n=row*((h+3)/4)
            try require(m.level==i && m.width==w && m.height==h && m.offset==end && m.bytes==n && m.bytesPerRow==row,"mip extent")
            end+=n
        }
        try require(end==t.bytes,"texture block length")
    }
    static func validate(_ manifest:Manifest)throws{
        try require(manifest.schema=="nyc-gpu-textures.v1" && manifest.status=="offline_transcoded_not_device_uploaded" && !manifest.textures.isEmpty && manifest.textures.count<=256,"manifest schema")
        var seen=Set<String>(),total=0
        for t in manifest.textures{
            try validate(t)
            try require(seen.insert(t.sourceSHA256).inserted,"duplicate texture source")
            total+=t.bytes
            try require(total<=128*1024*1024,"texture catalogue budget")
        }
    }
    #if canImport(Metal) && canImport(CryptoKit)
    private static func digest(_ data:Data)->String{
        SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
    }
    static func openManifest(root:URL,expectedSHA256:String)throws->Manifest{
        try require(hex(expectedSHA256),"manifest expected digest")
        let u=root.appendingPathComponent("GPU_TEXTURE_MANIFEST.json")
        let info=try u.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
        try require(info.isRegularFile==true && (info.fileSize ?? 0)>0 && (info.fileSize ?? 0)<=2*1024*1024,"manifest extent")
        let b=try Data(contentsOf:u,options:.mappedIfSafe)
        try require(digest(b)==expectedSHA256,"manifest digest")
        let m=try JSONDecoder().decode(Manifest.self,from:b)
        try validate(m)
        return m
    }
    /// Call from the asset admission queue after reserving the decoded byte
    /// budget. sRGB/linear is selected explicitly by the material binding.
    /// Keep optional assets disabled until native visual/device validation.
    static func metalFormat(_ format:String,sRGB:Bool)throws->MTLPixelFormat{
        switch format{
        case "astc4x4":return sRGB ? .astc_4x4_srgb:.astc_4x4_ldr
        case "etc2rgba8":return sRGB ? .eac_rgba8_srgb:.eac_rgba8
        default:throw Fault.invalid("format")
        }
    }
    static func makeTexture(root:URL,entry:Entry,device:MTLDevice,sRGB:Bool,byteBudget:Int)throws->MTLTexture{
        try validate(entry)
        try require(entry.bytes<=byteBudget,"texture admission budget")
        let url=root.appendingPathComponent(entry.path)
        let info=try url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey,.isSymbolicLinkKey])
        guard info.isRegularFile==true,info.isSymbolicLink != true,let stored=info.fileSize,stored>0,stored<=entry.bytes else{throw Fault.invalid("texture file extent")}
        // Keep the existing raw-mapped fast path. Compact assets instead
        // decode bounded block rows directly into an unpublished texture.
        // The complete logical SHA is checked before returning any object.
        let rawData:Data?
        if stored==entry.bytes{
            let data=try Data(contentsOf:url,options:.mappedIfSafe)
            try require(data.count==entry.bytes && digest(data)==entry.sha256,"texture SHA256")
            rawData=data
        }else{rawData=nil}
        let format=try metalFormat(entry.format,sRGB:sRGB)
        let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:entry.width,height:entry.height,mipmapped:entry.mips.count>1)
        d.mipmapLevelCount=entry.mips.count
        #if targetEnvironment(simulator)
        d.storageMode = .private
        #else
        d.storageMode = .shared
        #endif
        d.usage = .shaderRead
        guard let texture=device.makeTexture(descriptor:d) else{throw Fault.invalid("GPU texture unavailable")}
        #if targetEnvironment(simulator)
        // EXC_BAD_ACCESS on 5d8d7ad, interior upload: MTLSimTexture's
        // replaceRegion read beyond a 256 KiB stripe. Never call that path
        // for compressed formats in the simulator. Explicit full-mip blits
        // retain byte-exact ETC2/ASTC blocks and enforce staging lifetimes.
        guard let queue=device.makeCommandQueue() else{throw Fault.invalid("simulator upload queue")}
        let file=rawData==nil ? try V14BlockFile(url:url,expected:entry.bytes):nil
        var hash=SHA256()
        for m in entry.mips{
            try autoreleasepool{
                let logical:Data
                if let rawData{logical=rawData.subdata(in:m.offset..<(m.offset+m.bytes))}
                else if let file{logical=try file.read(offset:m.offset,count:m.bytes)}
                else{throw Fault.invalid("missing texture data")}
                try require(logical.count==m.bytes,"simulator mip length")
                hash.update(data:logical)
                let layout=try mipBlitLayout(m)
                guard let staging=device.makeBuffer(length:layout.bytesPerImage,options:.storageModeShared),
                      let command=queue.makeCommandBuffer(),let blit=command.makeBlitCommandEncoder()
                else{throw Fault.invalid("simulator mip blit allocation")}
                staging.contents().initializeMemory(as:UInt8.self,repeating:0,count:layout.bytesPerImage)
                try logical.withUnsafeBytes{raw in
                    guard let base=raw.baseAddress else{throw Fault.invalid("empty simulator mip")}
                    for row in 0..<layout.rows{
                        staging.contents().advanced(by:row*layout.bytesPerRow).copyMemory(from:base.advanced(by:row*layout.sourceBytesPerRow),byteCount:layout.sourceBytesPerRow)
                    }
                }
                blit.copy(from:staging,sourceOffset:0,sourceBytesPerRow:layout.bytesPerRow,sourceBytesPerImage:layout.bytesPerImage,sourceSize:MTLSize(width:m.width,height:m.height,depth:1),to:texture,destinationSlice:0,destinationLevel:m.level,destinationOrigin:MTLOrigin(x:0,y:0,z:0))
                blit.endEncoding();command.commit();command.waitUntilCompleted()
                guard command.status == .completed else{throw Fault.invalid("simulator mip blit failed: "+String(describing:command.error))}
            }
        }
        try require(hash.finalize().map{String(format:"%02x",$0)}.joined()==entry.sha256,"simulator texture SHA256")
        #else
        if let data=rawData{
            try data.withUnsafeBytes{raw in
                guard let base=raw.baseAddress else{throw Fault.invalid("empty texture")}
                for m in entry.mips{
                    texture.replace(region:MTLRegionMake2D(0,0,m.width,m.height),mipmapLevel:m.level,withBytes:base.advanced(by:m.offset),bytesPerRow:m.bytesPerRow)
                }
            }
        }else{
            let file=try V14BlockFile(url:url,expected:entry.bytes)
            var hash=SHA256()
            for slice in try uploadSlices(entry){
                try autoreleasepool{
                    let data=try file.read(offset:slice.offset,count:slice.bytes)
                    try require(data.count==slice.bytes,"GPU stripe read")
                    hash.update(data:data)
                    try data.withUnsafeBytes{raw in
                        guard let base=raw.baseAddress else{throw Fault.invalid("empty GPU stripe")}
                        texture.replace(region:MTLRegionMake2D(0,slice.y,slice.width,slice.height),mipmapLevel:slice.level,withBytes:base,bytesPerRow:slice.bytesPerRow)
                    }
                }
            }
            let actual=hash.finalize().map{String(format:"%02x",$0)}.joined()
            try require(actual==entry.sha256,"packed texture SHA256")
        }
        #endif
        texture.label="V14 "+entry.sourceSHA256.prefix(12)
        return texture
    }
    #endif
}
