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

let temp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:true)
defer{try? FileManager.default.removeItem(at:temp)}
func atlasFixture(_ x:Int32)->Data{
    var d=Data("NYCELEV1".utf8)
    func word(_ v:Int32){var n=v.littleEndian;withUnsafeBytes(of:&n){d.append(contentsOf:$0)}}
    word(x);word(0);word(16);word(5)
    for j in 0..<5{for i in 0..<5{word((x*4+Int32(i))*100+Int32(j)*200)}}
    return d
}
let a=atlasFixture(-1),b=atlasFixture(0)
try (a+b).write(to:temp.appendingPathComponent("height.bin"))
let hash=String(repeating:"a",count:64)
func row(_ x:Int,_ offset:Int)->[String:Any]{["x":x,"z":0,"offset":offset,"length":124,"sha256":hash,"source":"synthetic","sourceSHA256":hash]}
func index(_ rows:[[String:Any]])throws{
    let json:[String:Any]=["format":"NYCELEV-PACK1","verticalDatum":"NAVD88","spacing":16,"byteCount":248,"tiles":rows]
    try JSONSerialization.data(withJSONObject:json).write(to:temp.appendingPathComponent("index.json"))
}
try index([row(-1,0),row(0,124)])
let atlas=try V15ElevationAtlas(directory:temp,cacheTiles:1,verify:{d,h in h==hash && (d==a || d==b)})
let left=try atlas.height(x:-8,z:16),right=try atlas.height(x:8,z:16),edge=try atlas.height(x:0,z:16)
check(left==1.5 && right==2.5 && edge==2)
let border=try atlas.height(x:64,z:16),missingHeight=try atlas.height(x:65,z:16)
check(border==6 && missingHeight==nil)
let gradient=try atlas.gradient(x:0,z:32)
check(gradient?.x==0.0625 && gradient?.z==0.125)
let grid=try atlas.grid(minX:-16,minZ:16,step:16,columns:3,rows:2)
check(grid==[1,2,3,3,4,5] && atlas.cachedTileCount<=1)
let corrupt=try V15ElevationAtlas(directory:temp,verify:{_,_ in false})
do{_ = try corrupt.height(x:0,z:0);fatalError("accepted bad checksum")}catch V15ElevationAtlas.Invalid.tile{}
try index([row(-1,0),row(-1,124)])
do{_ = try V15ElevationAtlas(directory:temp);fatalError("accepted duplicate index")}catch V15ElevationAtlas.Invalid.index{}
print("V15 elevation atlas cross-cell gradient, viewport, bounded cache, checksum and index PASS")

let req=V15TerrainMapRequest(x:0,z:0,width:320,height:160,scale:1)!
let nn=V15TerrainMapRequest.count
let plane=(0..<nn*nn).map{ i in Optional(Double(i%nn)*2+Double(i/nn))}
let f=V15TerrainMapFrame.build(request:req,heights:plane)!
check(f.cells.count==1024 && f.centerHeight==48 && f.coveredNodes==1089)
check(!f.lines.isEmpty && f.lines.allSatisfy{$0.elevation.truncatingRemainder(dividingBy:f.interval)==0 && $0.a != $0.b})
var hole=plane;hole[16*nn+16]=nil
let hf=V15TerrainMapFrame.build(request:req,heights:hole)!
check(hf.cells.count==1020 && hf.centerHeight==nil && hf.coveredNodes==1088)
let empty=V15TerrainMapFrame.build(request:req,heights:Array(repeating:nil,count:1089))!
check(empty.cells.isEmpty && empty.lines.isEmpty)
check(V15TerrainMapFrame.build(request:req,heights:[.nan])==nil)
check(V15TerrainMapRequest(x:0,z:0,width:320,height:160,scale:0)==nil)
print("V15 elevation map contours, no-data, bounded viewport PASS")

let mesh=V15GroundMesh(tile:t)
check(mesh.triangles.count==32 && mesh.missingQuads==0)
check(mesh.triangles.allSatisfy{$0.normal.y>0 && abs($0.normal.x*$0.normal.x+$0.normal.y*$0.normal.y+$0.normal.z*$0.normal.z-1)<1e-10})
check(mesh.height(worldX:-56,worldZ:8)==1.5)
check(mesh.grade(from:SIMD2(-64,0),to:SIMD2(-48,0))==0.0625)
check(mesh.height(worldX:1,worldZ:0)==nil)
let gapMesh=V15GroundMesh(tile:m)
check(gapMesh.missingQuads==4 && gapMesh.triangles.count==24)
check(gapMesh.height(worldX:-56,worldZ:8)==nil)
let leftMesh=V15GroundMesh(tile:try V15ElevationTile(data:a))
let rightMesh=V15GroundMesh(tile:try V15ElevationTile(data:b))
for j in 0...64 {check(leftMesh.height(worldX:0,worldZ:Double(j))==rightMesh.height(worldX:0,worldZ:Double(j)))}
// Saddle cell distinguishes actual triangle surface from bilinear interpolation.
var saddle=atlasFixture(0)
var y=Int32(900).littleEndian
withUnsafeBytes(of:&y){saddle.replaceSubrange(24+6*4..<24+7*4,with:$0)}
let st=try V15ElevationTile(data:saddle),sm=V15GroundMesh(tile:st)
check(sm.height(worldX:8,worldZ:8)==4.5)
check(st.height(x:8,z:8)==3)
print("V15 ground mesh: upward normals, cross-tile seams, missing quads, triangle contact PASS")

// Compact record uses the same centimeter lattice and exact missing sentinel.
var compact=Data("NYCELEV2".utf8)
compact.append(contentsOf:a.dropFirst(8).prefix(16))
var baseline=Int32(-400).littleEndian
withUnsafeBytes(of:&baseline){compact.append(contentsOf:$0)}
for j in 0..<5{for i in 0..<5{
    var delta=UInt16(i*100+j*200).littleEndian
    withUnsafeBytes(of:&delta){compact.append(contentsOf:$0)}
}}
let expanded=try V15ElevationTile.expanded(compact)
check(expanded==a)
try compact.write(to:temp.appendingPathComponent("height.bin"))
var cr=row(-1,0);cr["length"]=compact.count;cr["decodedSHA256"]=hash
let compactIndex:[String:Any]=["format":"NYCELEV-PACK2","verticalDatum":"NAVD88","spacing":16,"byteCount":compact.count,"tiles":[cr]]
try JSONSerialization.data(withJSONObject:compactIndex).write(to:temp.appendingPathComponent("index.json"))
let ca=try V15ElevationAtlas(directory:temp,verify:{d,h in h==hash && (d==compact || d==a)})
check(ca.hasTile(x:-1,z:0) && !ca.hasTile(x:0,z:0))
let ct=try ca.surveyedTile(x:-1,z:0)
check(ct?.node(column:0,row:0) == -4)
let ch=try ca.height(x:-8,z:16);check(ch==1.5)
do{_ = try V15ElevationTile.expanded(compact.dropLast());fatalError("accepted truncated compact tile")}catch V15ElevationTile.Invalid.format{}
let bad=try V15ElevationAtlas(directory:temp,verify:{d,_ in d==compact})
do{_ = try bad.surveyedTile(x:-1,z:0);fatalError("accepted decoded checksum mismatch")}catch V15ElevationAtlas.Invalid.tile{}
var nodata=compact
nodata.replaceSubrange(28..<30,with:[UInt8(255),255])
let nt=try V15ElevationTile(data:V15ElevationTile.expanded(nodata))
check(nt.node(column:0,row:0)==nil)
print("V15 compact elevation lossless round-trip, coverage and decoded checksum PASS")

let indexed=try V15IndexedTerrain(tile:t)
check(indexed.vertices.count==25 && indexed.indices.count==96 && indexed.triangleCount==32)
check(indexed.worldTriangles()==mesh.worldTriangleVertices())
check(indexed.classifiedContactVertices()==nil)
let missingIndexed=try V15IndexedTerrain(tile:m)
check(missingIndexed.omittedQuads==4 && missingIndexed.triangleCount==24)
var mask=Array(repeating:true,count:16);mask[0]=false
let masked=try V15IndexedTerrain(tile:t,allowedQuads:mask)
check(masked.triangleCount==30 && masked.classifiedContactVertices()?.count==90)
let tiny=V15TerrainMeshCache(atlas:ca,budget:1024)
let loaded=try tiny.preview(x:-1,z:0)
check(loaded?.triangleCount==32 && tiny.residentCells==1 && tiny.residentBytes<=1024)
tiny.trim();check(tiny.residentBytes==0 && tiny.residentCells==0)
print("V15 indexed terrain shared topology, no-data mask and bounded cache PASS")


// 3D map: measured triangles, projection and frontmost selection. This
// tests map geometry, not gameplay collision or a synthetic survey.
let reliefSurface=V15ReliefSurface(minX:0,minZ:0,step:1,count:3,nodes:[0,1,2,2,3,4,4,5,6])!
check(reliefSurface.triangles.count==8)
check(reliefSurface.height(.init(0.5,0.5))==1.5)
check(reliefSurface.height(.init(2,2))==6)
check(reliefSurface.height(.init(-0.1,0))==nil)
let reliefHole=V15ReliefSurface(minX:0,minZ:0,step:1,count:3,nodes:[0,1,2,2,nil,4,4,5,6])!
check(reliefHole.triangles.isEmpty && reliefHole.height(.init(0.5,0.5))==nil)
check(hf.relief.triangles.count==2040 && empty.relief.triangles.isEmpty)
check(f.relief.triangles.count==2048)
let reliefFlat=V15ReliefSurface(minX:-10,minZ:-10,step:10,count:3,nodes:Array(repeating:5,count:9))!
var reliefCases=0
for yaw in stride(from:0.0,through:360.0,by:15){
    for tilt in stride(from:0.0,through:70.0,by:5){
        let cam=V15ReliefCamera(yaw:yaw,tilt:tilt)
        for x in [-9.0,-3,0,3,9]{for z in [-9.0,-3,0,3,9]{
            let p=SIMD2(x,z),v=cam.project(.init(x,5,z),center:.zero,datum:5,scale:2)
            let pick=reliefFlat.pick(.init(v.x,v.y),camera:cam,center:.zero,scale:2)!
            check(abs(pick.x-x)<1e-7 && abs(pick.y-z)<1e-7)
            let inv=cam.unprojectPlane(.init(v.x,v.y),scale:2)
            check(abs(inv.x-p.x)<1e-7 && abs(inv.y-p.y)<1e-7)
            reliefCases+=1
        }}
        let extent=cam.viewport(width:320,height:160)
        check(extent.isFinite && extent>0)
    }
}
check(reliefCases==9375)
check(V15ReliefCamera(yaw:.nan,tilt:100).yaw==0 && V15ReliefCamera(tilt:100).tilt==70)
check(V15ReliefSurface(minX:0,minZ:0,step:0,count:3,nodes:Array(repeating:0,count:9))==nil)
check(reliefHole.pick(.zero,camera:.init(),center:.zero,scale:1)==nil)
print("V15 3D relief PASS: 9375 camera and pick cases, source triangles, no-data holes, finite viewport")


// Survey coverage and source-backed measurement. Negative coordinates
// must aggregate with floor division and holes must remain unoccupied.
do{
    let k: Set<V15ElevationAtlas.Key> = [.init(x:-2,z:-1),.init(x:-1,z:-1),.init(x:0,z:0),.init(x:4,z:3)]
    let c=V15SurveyCoverage(keys:k)!
    check(c.tileCount==4 && c.bounds.width==7 && c.bounds.height==5)
    check(c.contains(.init(-127,-63)) && !c.contains(.init(-1,1)))
    check(!c.contains(.init(.nan,0)))
    let v=c.viewport(center:.init(0,0),half:.init(1000,1000),scale:1)!
    check(v.side==1 && v.blocks.count==4 && v.representedTiles==4)
    check(v.blocks.allSatisfy{$0.count==1 && $0.fraction==1})
    check(c.viewport(center:.init(1000,1000),half:.init(10,10),scale:1)==nil)
    check(c.viewport(center:.zero,half:.init(1000,1000),scale:0)==nil)
    check(V15SurveyCoverage.floorDiv(-1,2)==(-1))
    check(V15SurveyCoverage.floorDiv(-3,2)==(-2))
    check(V15SurveyCoverage(keys:[])==nil)
    let measured=try ca.measurement(x:-8,z:16)
    check(measured?.height==1.5 && measured?.cell.x == -1 && measured?.spacing==16)
    check(measured?.source=="synthetic" && measured?.sourceSHA256==hash)
}
do{
    var keys=Set<V15ElevationAtlas.Key>()
    for z in -24..<24{for x in -24..<24 where (x+z)%7 != 0{keys.insert(.init(x:x,z:z))}}
    let coverage=V15SurveyCoverage(keys:keys)!
    var viewports=0
    for scale in [0.015,0.03,0.06,0.12,0.25,0.5,1,2]{
        let all=coverage.viewport(center:.zero,half:.init(2000,2000),scale:scale)!
        check(all.representedTiles==keys.count && all.blocks.count<=V15SurveyCoverage.maxBlocks)
        check(all.blocks.allSatisfy{$0.fraction>0 && $0.fraction<=1})
        for x in stride(from:-1500.0,through:1500,by:100){
            for z in stride(from:-1500.0,through:1500,by:100){
                let frame=coverage.viewport(center:.init(x,z),half:.init(320/scale,180/scale),scale:scale)
                if let frame{
                    check(frame.blocks.count<=V15SurveyCoverage.maxBlocks)
                    check(frame.representedTiles<=keys.count)
                }
                viewports+=1
            }
        }
    }
    check(viewports==7688)
    print("V15 sparse survey coverage PASS: 7688 bounded viewports, signed tiles, exact aggregated density and source measurements")
}
