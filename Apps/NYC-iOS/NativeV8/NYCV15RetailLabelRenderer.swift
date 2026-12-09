import Foundation
import Metal
import CoreGraphics
import CoreText

/// Built on the existing asynchronous authored-interior loader, not on the
/// render thread. Texture and geometry join the existing residency ledger.
final class V15RetailLabelRenderer{
    let triangles:Int
    private let pipeline:MTLRenderPipelineState
    private let buffer:MTLBuffer
    private let atlas:MTLTexture
    var resources:[V12ResourceAuthority.TrackedGPUResource]{
        [.init(object:buffer as AnyObject,bytes:buffer.length),
         .init(object:atlas as AnyObject,bytes:max(atlas.allocatedSize,
            V15RetailLabelTile.atlasWidth*V15RetailLabelTile.atlasHeight*4))]
    }
    convenience init(device:MTLDevice,catalog:V15RetailCatalog,budget:Int)throws{
        guard let layout=V15RetailLabelLayout.build(catalog:catalog) else{throw V8PackError.invalid("retail label layout")}
        try self.init(device:device,layout:layout,budget:budget)
    }
    init(device:MTLDevice,layout:V15RetailLabelLayout,budget:Int)throws{
        guard layout.valid,MemoryLayout<V15RetailLabelVertex>.stride==32 else{
            throw V8PackError.invalid("retail label geometry")
        }
        let width=V15RetailLabelTile.atlasWidth,height=V15RetailLabelTile.atlasHeight
        let bytes=width*height*4
        let vertexBytes=layout.vertices.count*32
        guard bytes+vertexBytes<=budget else{throw V8PackError.invalid("retail label budget")}
        var pixels=[UInt8](repeating:0,count:bytes)
        let rasterized=pixels.withUnsafeMutableBytes{raw->Bool in
            guard let base=raw.baseAddress,
                  let colorSpace=CGColorSpace(name:CGColorSpace.sRGB),
                  let ctx=CGContext(data:base,width:width,height:height,bitsPerComponent:8,
                     bytesPerRow:width*4,space:colorSpace,
                     bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue|CGBitmapInfo.byteOrder32Big.rawValue)
            else{return false}
            for tile in layout.tiles{
                let r=tile.pixelRect
                // Core Graphics uses bottom-left coordinates. The backing
                // buffer's first scanline and Metal UV origin are top-left.
                let y=CGFloat(height)-r.maxY
                let box=CGRect(x:r.minX,y:y,width:r.width,height:r.height)
                ctx.setFillColor(Self.color(tile.color))
                ctx.fill(box)
                let fg=Self.color(tile.foreground)
                Self.line(tile.title,ctx:ctx,color:fg,x:box.minX+9,y:y+36,maxWidth:box.width-18,size:24)
                Self.line(tile.detail,ctx:ctx,color:fg,x:box.minX+9,y:y+12,maxWidth:box.width-18,size:19)
            }
            return true
        }
        guard rasterized else{throw V8PackError.invalid("retail label raster")}
        let descriptor=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm_srgb,width:width,height:height,mipmapped:false)
        descriptor.storageMode = .shared
        descriptor.usage = .shaderRead
        guard let texture=device.makeTexture(descriptor:descriptor),
              let vertices=layout.vertices.withUnsafeBufferPointer({p->MTLBuffer? in
                  guard let base=p.baseAddress else{return nil}
                  return device.makeBuffer(bytes:base,length:vertexBytes,options:.storageModeShared)
              }),
              let library=device.makeDefaultLibrary(),
              let vs=library.makeFunction(name:"nycV15RetailLabelVertex"),
              let fs=library.makeFunction(name:"nycV15RetailLabelFragment")
        else{throw V8PackError.invalid("retail label GPU resources")}
        pixels.withUnsafeBytes{raw in
            if let base=raw.baseAddress{
                texture.replace(region:MTLRegionMake2D(0,0,width,height),mipmapLevel:0,
                    withBytes:base,bytesPerRow:width*4)
            }
        }
        let desc=MTLRenderPipelineDescriptor()
        desc.vertexFunction=vs;desc.fragmentFunction=fs
        desc.colorAttachments[0].pixelFormat = .rgba16Float
        desc.depthAttachmentPixelFormat = .depth32Float
        let compiled=try device.makeRenderPipelineState(descriptor:desc)
        guard vertices.length+max(texture.allocatedSize,bytes)<=budget else{
            throw V8PackError.invalid("retail labels allocated budget")
        }
        pipeline=compiled;atlas=texture;buffer=vertices;triangles=layout.triangles
    }
    private static func color(_ rgb:UInt32)->CGColor{
        .init(red:CGFloat((rgb>>16)&255)/255,green:CGFloat((rgb>>8)&255)/255,
              blue:CGFloat(rgb&255)/255,alpha:1)
    }
    private static func line(_ value:String,ctx:CGContext,color:CGColor,
                             x:CGFloat,y:CGFloat,maxWidth:CGFloat,size:CGFloat){
        guard !value.isEmpty else{return}
        var fontSize=size
        var line:CTLine?
        // Constrained text fitting. Product names are immutable, bounded
        // catalog strings, so at most sixteen font sizes are considered.
        for _ in 0..<16{
            let font=CTFontCreateWithName("HelveticaNeue-Medium" as CFString,fontSize,nil)
            let text=NSAttributedString(string:value,attributes:[
                NSAttributedString.Key(kCTFontAttributeName as String):font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String):color
            ])
            let candidate=CTLineCreateWithAttributedString(text)
            if CTLineGetTypographicBounds(candidate,nil,nil,nil)<=Double(maxWidth){
                line=candidate;break
            }
            fontSize=max(8,fontSize-1)
        }
        guard let line else{return}
        ctx.textMatrix = .identity
        ctx.textPosition=CGPoint(x:x,y:y)
        CTLineDraw(line,ctx)
    }
    func draw(encoder:MTLRenderCommandEncoder,depth:MTLDepthStencilState,
              params:SIMD4<Float>,mode:SIMD4<Float>)->Int{
        var p=params,m=mode
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depth)
        encoder.setCullMode(.none)
        encoder.setVertexBuffer(buffer,offset:0,index:0)
        encoder.setVertexBytes(&p,length:16,index:1)
        encoder.setVertexBytes(&m,length:16,index:3)
        encoder.setFragmentTexture(atlas,index:0)
        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:triangles*3)
        return triangles
    }
}
