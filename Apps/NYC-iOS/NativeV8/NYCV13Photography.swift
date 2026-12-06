import Foundation
import UIKit
import SwiftUI
import UniformTypeIdentifiers
import Metal

/// On-demand duplicate of the existing final HDR composite into an
/// offscreen BGRA target. The live drawable remains framebuffer-only.
/// No additional target/encoder on ordinary frames.
struct V13PhotoCapture {
    let token:UUID
    let buffer:MTLBuffer
    let width,height,rowBytes:Int
    var allocationBytes:Int{width*height*4+rowBytes*height}
    static func encode(token:UUID,device:MTLDevice,command:MTLCommandBuffer,hdr:V9HDRRenderer,
                       scene:V9HDRRenderer.Lease,legacy:Bool,params:SIMD4<Float>,mode:SIMD4<Float>,
                       pressure:UInt32,weather:SIMD4<Float>,roofCovered:Bool,reserve:(Int)->(() -> Void)?)->V13PhotoCapture?{
        let w=scene.texture.width,h=scene.texture.height
        guard w>0,h>0,w<=4096,h<=4096,w*h<=8_388_608 else{return nil}
        let stride=((w*4+255)/256)*256
        guard let finish=reserve(w*h*4+stride*h) else{return nil}
        defer{finish()}
        let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:h,mipmapped:false)
        desc.storageMode = .private;desc.usage = [.renderTarget]
        guard let output=device.makeTexture(descriptor:desc),
              let read=device.makeBuffer(length:stride*h,options:.storageModeShared),
              hdr.composite(command:command,scene:scene.texture,depth:scene.depth,drawable:output,legacy:legacy,
                params:params,mode:mode,pressure:pressure,weather:weather,roofCovered:roofCovered),
              let blit=command.makeBlitCommandEncoder() else{return nil}
        blit.copy(from:output,sourceSlice:0,sourceLevel:0,sourceOrigin:MTLOrigin(x:0,y:0,z:0),
                  sourceSize:MTLSize(width:w,height:h,depth:1),to:read,destinationOffset:0,
                  destinationBytesPerRow:stride,destinationBytesPerImage:stride*h)
        blit.endEncoding()
        return .init(token:token,buffer:read,width:w,height:h,rowBytes:stride)
    }
    enum Fault:Error{case image,capacity}
    private static var directory:URL{
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("NYC-Photos",isDirectory:true)
    }
    static func latest()->URL?{
        let files=(try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:[.contentModificationDateKey],options:.skipsHiddenFiles)) ?? []
        return files.filter{$0.pathExtension=="png"}.max{a,b in
            let x=(try? a.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let y=(try? b.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return x<y
        }
    }
    // Call on a utility queue, only after a qualified command completes.
    func save()throws->URL{
        let folder=Self.directory
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let existing=try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)
        guard existing.filter({$0.pathExtension=="png"}).count<64 else{throw Fault.capacity}
        let data=Data(bytes:buffer.contents(),count:rowBytes*height)
        guard let provider=CGDataProvider(data:data as CFData),
              let color=CGColorSpace(name:CGColorSpace.sRGB),
              let image=CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:rowBytes,
                space:color,bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipFirst.rawValue).union(.byteOrder32Little),
                provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent),
              let png=UIImage(cgImage:image).pngData() else{throw Fault.image}
        let url=folder.appendingPathComponent(token.uuidString).appendingPathExtension("png")
        try png.write(to:url,options:.atomic)
        return url
    }
}
struct V13PNGDocument:FileDocument {
    static var readableContentTypes:[UTType]{[.png]}
    var data:Data
    init(data:Data=Data()){self.data=data}
    init(configuration:ReadConfiguration)throws{
        guard let bytes=configuration.file.regularFileContents else{throw CocoaError(.fileReadCorruptFile)}
        data=bytes
    }
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper{FileWrapper(regularFileWithContents:data)}
}
