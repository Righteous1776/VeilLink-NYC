import Foundation

let root=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let mass=try V8LinePack(directory:root,kind:.massing)
let staticMesh=try V8LinePack(directory:root,kind:.staticMesh)
guard let world=nyc_world_create() else { fatalError("World allocation failed") }
defer { nyc_world_destroy(world) }
let bridge=V8PhysicsBridge()
var masses=[V8LineChunk](),ground=[V8LineChunk]()
for x in -2...2 {
    for z in -2...2 {
        let id=V8CellID(x:Int32(x),z:Int32(z))
        masses.append(try mass.read(id));ground.append(try staticMesh.read(id))
    }
}
precondition(bridge.reconcile(world:world,massing:masses,ground:ground)==nil)
var clear=0,collision=0,noGround=0
var sample:(Double,Double)?
for x in stride(from:-100,through:100,by:5) {
    for z in stride(from:-100,through:100,by:5) {
        let p=nyc_world_probe_drive(world,Double(x),Double(z))
        switch p.blocked {
        case UInt32(NYC_DRIVE_CLEAR):
            precondition(p.ready != 0 && p.groundY >= -0.1 && p.groundY <= 0.5)
            clear += 1;sample=(Double(x),Double(z))
        case UInt32(NYC_DRIVE_COLLISION): collision += 1
        case UInt32(NYC_DRIVE_NO_GROUND): noGround += 1
        default: fatalError("Unexpected unavailable installed cell")
        }
    }
}
precondition(clear>0 && collision>0)
guard let sample else { fatalError("No clear Midtown point") }
precondition(bridge.reconcile(world:world,massing:[],ground:[])==nil)
let unloaded=nyc_world_probe_drive(world,sample.0,sample.1)
precondition(unloaded.ready==0 && unloaded.blocked==UInt32(NYC_DRIVE_WAITING))
print("V8 original Midtown physics: clear=\(clear), collision=\(collision), noGround=\(noGround), eviction=PASS")
