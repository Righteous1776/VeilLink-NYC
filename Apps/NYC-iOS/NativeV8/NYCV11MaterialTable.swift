import Foundation
import simd

// Stable shader ABI: eight float4s per descriptor. RGB integers fit exactly
// in float32. Unsupported node/texture families deliberately use legacy RGB.
enum V11MaterialGPU {
    static let vectorsPerMaterial=8
    static func encode(_ m:V11MaterialDescriptor)->[SIMD4<Float>] {
        let p=m.parameters
        func f(_ key:String,_ fallback:Double=0)->Float{Float(p[key] ?? fallback)}
        func unit(_ key:String,_ fallback:Double=0)->Float{max(0,min(1,f(key,fallback)))}
        func rgb(_ key:String,_ fallback:UInt32)->Float{Float(max(0,min(Double(0xffffff),p[key] ?? Double(fallback))).rounded())}
        let families=["standard":1,"landmark-weathered":2,"emissive-trim":3,"striped-stack":4,"glass-band":5,"bridge-lamp":6,"prewar":7,"curtain-wall":8,"chrysler-crown":9,"urban-water":10,"park-lawn":11,"road-surface":12,"sidewalk":13,"curb":14,"park-paving":15,"borough-land":16,"bulkhead":17,"park-wall":18,"billboard":19]
        let family=(m.textureReferenced && m.family != "borough-land" && m.family != "billboard") || m.transparent || m.alphaTest>0 ? 0:families[m.family] ?? 0
        var a=SIMD4<Float>.zero,b=SIMD4<Float>.zero,c=SIMD4<Float>.zero
        var tint=SIMD4<Float>(Float(m.emissiveRGB),Float(m.emissiveIntensity),0,0)
        switch family {
        case 2:a=SIMD4(unit("noise",0.18),max(0,f("courses")),max(0,f("flood")),0)
        case 3:a=SIMD4(max(0,f("dayGlow")),max(0,f("nightGlow")),0,0)
        case 4:a=SIMD4(rgb("stripeRGB",0xa83329),max(0.01,f("period",30)),0,0)
        case 5:a.x=max(0,f("nightGlow",0.6))
        case 6:a.x=max(0,f("nightGlow"));tint.x=rgb("emissiveRGB",0xffe0a8)
        case 7,8:
            a=SIMD4(max(0.1,f("windowWidth",2.7)),max(0.1,f("floorHeight",3.8)),unit("litProbability",0.36),unit("warmth",0.7))
            b=SIMD4(rgb(family==7 ? "trimColor":"frameTint",0x9e937f),rgb("windowGlassColor",m.baseRGB),unit("windowRatioX",0.5),unit("windowRatioY",0.58))
            c=SIMD4(f("seed"),unit("mullionThickness",0.075),unit("spandrelRatio",0.2),unit("reflectivity",0.92))
            tint.z=rgb("crownGlowColor",0xffe0a3);tint.w=f("crownGlowHeight",9999)
        case 9:
            a=SIMD4(rgb("seamRGB",0x8e9ba8),rgb("frameRGB",0x28323c),rgb("glassRGB",0x162432),rgb("glowRGB",0xffe094))
        case 11:a=SIMD4(rgb("midRGB",0x36682c),rgb("sunRGB",0x6b9c3e),0,0)
        case 12,13,14:a=SIMD4(rgb("lightRGB",m.baseRGB),max(0.01,f("panel",1.5)),0,0)
        case 16:a.x=f("ridge")
        case 17:a=SIMD4(max(0.01,f("course",0.85)),f("wetLow",-1.95),f("wetHigh",-1),0)
        case 19:a.x=max(0,min(5,f("themeIndex")))
        default:break
        }
        let boxLocal=(family==7 || family==8) && f("boxLocal")==1 && f("boxW")>0 && f("boxH")>0 && f("boxD")>0
        let boxCenter=boxLocal ? SIMD4(f("boxX"),f("boxY"),f("boxZ"),max(0,f("cornerPier"))) : .zero
        let boxSize=boxLocal ? SIMD4(f("boxW"),f("boxH"),f("boxD"),f("boxSeed")) : .zero
        return [SIMD4(Float(family),Float(m.baseRGB),Float(m.roughness),Float(m.metalness)),tint,a,b,c,SIMD4(Float(m.legacyRGB),Float(m.opacity),Float(m.side),0),boxCenter,boxSize]
    }
}
