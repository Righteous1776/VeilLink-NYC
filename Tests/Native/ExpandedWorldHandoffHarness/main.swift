import Foundation
let hash=String(repeating:"a",count:64)
let baseBlockers=["runtime-admission","street-overlays","legacy-static-and-road-authority",
                  "boundary-transition","parcel-envelope-and-access"]
func fixture()->[String:Any]{
    var rows=[[String:Any]]()
    for x in -5...5{for z in -5...4{
        rows.append(["x":x,"z":z,"terrainSHA256":hash,"geometryCandidate":true,
            "roadGeometrySHA256":hash,"contactSHA256":hash,"foundationSHA256":hash,"contextSHA256":hash,
            "sourceMassingIDs":[1,2],"unresolvedMassingIDs":[] as [Int],"retainedStaticTriangles":0,
            "runtimeQualified":false,"parkingQualified":false,"blockers":baseBlockers])
    }}
    return ["schema":"nyc-v15-world-handoff.v1","status":"candidate-not-active","worldRevision":hash,
            "coordinateFrame":"game-local-meters","verticalDatum":"NAVD88","cellMeters":64,"bounds":[-5,-5,5,4],
            "cells":rows,"runtimeQualifiedCells":[] as [Int],"admittedSlots":[] as [String],
            "canQualifyParking":false,"groundQuery":"nyc_world_actor_ground","groundReadyCode":2,
            "staticWalkQuery":"nyc_world_probe_walk"]
}
func decode(_ x:[String:Any])throws->V15ExpandedWorldHandoff{
    try .decode(JSONSerialization.data(withJSONObject:x),expectedRevision:hash)
}
func reject(_ x:[String:Any]){
    do{_ = try decode(x);fatalError("invalid candidate accepted")}catch{}
}
let packet=try decode(fixture())
precondition(packet.geometryCandidateCount==110 && packet.heldMassingCellCount==0)
precondition(packet.cell(x:-0.01,z:-64.01)?.id==V8CellID(x:-1,z:-2))
precondition(packet.cell(x:-320,z:-320)?.id==V8CellID(x:-5,z:-5))
precondition(packet.cell(x:384,z:0)==nil && packet.cell(x:0,z:320)==nil)
precondition(packet.cell(x:.nan,z:0)==nil)
var p=fixture();p["canQualifyParking"]=true;reject(p)
p=fixture();p["admittedSlots"]=["test-only"];reject(p)
p=fixture();p["runtimeQualifiedCells"]=[["x":0,"z":0]];reject(p)
p=fixture();p["worldRevision"]=String(repeating:"b",count:64);reject(p)
for field in ["runtimeQualified","parkingQualified"]{
    p=fixture()
    var rows=p["cells"] as! [[String:Any]]
    rows[0][field]=true;p["cells"]=rows;reject(p)
}
p=fixture();var rows=p["cells"] as! [[String:Any]]
rows[0]["unresolvedMassingIDs"]=[3];p["cells"]=rows;reject(p)
p=fixture();rows=p["cells"] as! [[String:Any]]
rows[0]=rows[1];p["cells"]=rows;reject(p)
p=fixture();rows=p["cells"] as! [[String:Any]]
rows[0]["blockers"]=[] as [String];p["cells"]=rows;reject(p)
p=fixture();rows=p["cells"] as! [[String:Any]]
rows[0]["contactSHA256"]="not-a-digest";p["cells"]=rows;reject(p)
print("V15 shared candidate handoff PASS 110 cells, negative coordinate parity, stale revision, duplicate and authority rejection")
