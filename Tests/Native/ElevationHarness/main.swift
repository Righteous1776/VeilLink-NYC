import Foundation
func check(_ b: @autoclosure () -> Bool) { precondition(b()) }
func fixture(missing: Bool = false) -> Data {
    var d=Data("NYCELEV1".utf8)
    func word(_ v: Int32) { var n=v.littleEndian; withUnsafeBytes(of:&n) { d.append(contentsOf:$0) } }
    word(-1);word(0);word(16);word(5)
    for z in 0..<5 { for x in 0..<5 { word(missing && x==1 && z==1 ? Int32.min : Int32(x*100+z*200)) } }
    return d
}
let t=try V15ElevationTile(data:fixture())
check(t.height(x:-64,z:0)==0)
check(t.height(x:-56,z:8)==1.5)
check(t.height(x:0,z:64)==12)
check(t.height(x:0.01,z:0)==nil)
check(t.height(x:.nan,z:0)==nil)
let m=try V15ElevationTile(data:fixture(missing:true))
check(m.height(x:-56,z:8)==nil)
check(m.height(x:-64,z:0)==0)
do { _ = try V15ElevationTile(data:fixture().dropLast()); fatalError("accepted truncated data") } catch V15ElevationTile.Invalid.format {}
print("V15 elevation tile interpolation, bounds, nodata and format PASS")
