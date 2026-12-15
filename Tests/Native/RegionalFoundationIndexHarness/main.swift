import Foundation
typealias Index=V15RegionalFoundationIndex
typealias FoundationPack=V15RegionalFoundationVisual
func check(_ v:@autoclosure ()->Bool,_ label:String){precondition(v(),label)}
func fixture(_ points:[SIMD4<Float>])->FoundationPack.Visual{
    precondition(points.count%3==0)
    var data=Data()
    for p in points{
        for f in [p.x,p.y,p.z,p.w]{
            var le=f.bitPattern.littleEndian
            withUnsafeBytes(of:&le){data.append(contentsOf:$0)}
        }
    }
    let n=points.count/3
    return .init(receipt:.init(key:.init(x:10,z:10),terrainSHA256:String(repeating:"a",count:64),
        triangles:n,buildingTriangles:n,padTriangles:0,payloadBytes:36+data.count),bytes:data)
}
func reject(_ body:()throws->Void){
    do{try body();fatalError("invalid conversion accepted")}catch{}
}
let a=SIMD4<Float>(-0.0,20,0,123),b=SIMD4<Float>(0,20,1,123)
let c=SIMD4<Float>(1,20,1,123),d=SIMD4<Float>(1,20,0,123)
let square=fixture([a,b,c,a,c,d])
let budget=try Index.Plan(triangles:2)
let result=try Index.convert(square,budget:budget.maximumWorkspace)
check(result.usedIndex && result.layer.mode == .index16,"compact square")
check(result.layer.vertexCount==4 && result.savedBytes==20,"byte census")
check(result.layer.expand()==square.bytes,"exact corner sequence")
let fallback=try Index.convert(square,budget:budget.rawBytes)
check(!fallback.usedIndex && fallback.layer.mode == .raw && fallback.layer.expand()==square.bytes,"raw fallback")
reject{_=try Index.convert(square,budget:budget.rawBytes-1)}
let empty=fixture([])
let e=try Index.convert(empty,budget:0)
check(e.layer.triangles==0 && e.layer.renderBytes==0,"empty")
let distinct=fixture([a,b,c])
let one=try Index.convert(distinct,budget:1024*1024)
check(!one.usedIndex && one.layer.expand()==distinct.bytes,"no expansion")
let signed=fixture([a,b,c,.init(0,20,0,123),c,d,a,b,c,a,b,c])
let s=try Index.convert(signed,budget:1024*1024)
check(s.usedIndex && s.layer.vertexCount==5 && s.layer.expand()==signed.bytes,"signed zero preserved")
let material=fixture([a,b,c,.init(a.x,a.y,a.z,456),.init(b.x,b.y,b.z,456),.init(c.x,c.y,c.z,456),a,b,c,a,b,c])
let m=try Index.convert(material,budget:1024*1024)
check(m.layer.vertexCount==6 && m.layer.expand()==material.bytes,"color identity")
// Exercise both index widths at the precise 65536-vertex boundary.
// The repeated sequence ensures compact encoding actually saves bytes.
for count in [65535,65536,65537,70000]{
    let v=(0..<count).map{i in SIMD4<Float>(Float(i%1024)/16,Float(i/1024),Float(i%256)/4,123)}
    // Each vertex is visited twice, then pad to a multiple of three.
    var all=v+v
    while all.count%3 != 0{all.append(v[0])}
    let f=fixture(all)
    let plan=try Index.Plan(triangles:f.receipt.triangles)
    let q=try Index.convert(f,budget:plan.maximumWorkspace)
    check(q.usedIndex && q.layer.vertexCount==count,"wide inventory")
    check(q.layer.mode==(count<=65536 ? .index16:.index32),"index width boundary")
    check(q.layer.expand()==f.bytes,"wide original bytes")
    let repeatConversion=try Index.convert(f,budget:plan.maximumWorkspace)
    check(repeatConversion.layer.vertices==q.layer.vertices && repeatConversion.layer.indices==q.layer.indices,"deterministic order")
}
print("REGIONAL_FOUNDATION_INDEX PASS: exact bytes, signed zero, color, 16/32-bit boundary, deterministic raw fallback")
