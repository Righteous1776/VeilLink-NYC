import Foundation

/// Explicitly bounded diagnostic region. This is not an extension of the
/// production world or a save-game coordinate migration.
struct V15PilotRegion:Equatable{
    let minCell,maxCell:Int
    let minMovement,maxMovement:Double
    init?(minCell:Int,maxCell:Int,minMovement:Double,maxMovement:Double){
        guard [2,4].contains(maxCell),minCell == -maxCell,
              minMovement == Double((minCell+1)*64),maxMovement == Double(maxCell*64) else{return nil}
        self.minCell=minCell;self.maxCell=maxCell
        self.minMovement=minMovement;self.maxMovement=maxMovement
    }
    var cellCount:Int{(maxCell-minCell+1)*(maxCell-minCell+1)}
    func contains(_ id:V8CellID)->Bool{
        (minCell...maxCell).contains(Int(id.x)) && (minCell...maxCell).contains(Int(id.z))
    }
    func cell(x:Double,z:Double)->V8CellID?{
        guard x.isFinite,z.isFinite,abs(x)<1000,abs(z)<1000 else{return nil}
        let id=V8CellID(x:Int32(floor(x/64)),z:Int32(floor(z/64)))
        return contains(id) ? id:nil
    }
    /// A complete 3x3 support halo, nearest cell first.
    func demand(x:Double,z:Double)->[V8CellID]{
        guard let c=cell(x:x,z:z) else{return []}
        var result=[V8CellID]()
        for j in -1...1{for i in -1...1{
            let id=V8CellID(x:c.x+Int32(i),z:c.z+Int32(j))
            if contains(id){result.append(id)}
        }}
        return result.sorted{
            let a=abs($0.x-c.x)+abs($0.z-c.z),b=abs($1.x-c.x)+abs($1.z-c.z)
            return a==b ? ($0.x==$1.x ? $0.z<$1.z:$0.x<$1.x):a<b
        }
    }
    func movement(x:Double,z:Double,dx:Double,dz:Double)->SIMD2<Double>{
        guard [x,z,dx,dz].allSatisfy(\.isFinite),
              (minMovement...maxMovement).contains(x),(minMovement...maxMovement).contains(z) else{return .zero}
        // Native walking step is bounded by 4.2 m/s; 0.5 m is a
        // conservative guard for the capped 50 ms pilot frame step.
        let a=max(-1,min(1,dx)),b=max(-1,min(1,dz))
        return SIMD2(x<=minMovement+0.5 && a<0 || x>=maxMovement-0.5 && a>0 ? 0:a,
                     z<=minMovement+0.5 && b<0 || z>=maxMovement-0.5 && b>0 ? 0:b)
    }
}
/// Admission accounting for decoded payload plus GPU and native-copy estimates.
/// Single owner; work requests are separately charged before decoding.
struct V15PilotResidency {
    struct Entry:Equatable{let id:V8CellID;let bytes:Int}
    let budget:Int
    let perJob:Int
    private(set) var entries=[V8CellID:Int]()
    private(set) var pending:V8CellID?
    var resident:Int{entries.values.reduce(0,+)}
    var charged:Int{resident+(pending == nil ? 0:perJob)}
    init(budget:Int=128*1024*1024,perJob:Int=20*1024*1024){
        precondition(budget>0 && perJob>0 && perJob<=budget)
        self.budget=budget;self.perJob=perJob
    }
    mutating func request(_ id:V8CellID)->Bool{
        guard pending==nil,entries[id]==nil,charged<=budget-perJob else{return false}
        pending=id;return true
    }
    mutating func complete(_ id:V8CellID,bytes:Int)->Bool{
        guard pending==id else{return false}
        pending=nil
        guard bytes>0,bytes<=perJob,resident<=budget-bytes else{return false}
        entries[id]=bytes;return true
    }
    mutating func fail(_ id:V8CellID){
        if pending==id{pending=nil}
    }
    mutating func retain(_ ids:Set<V8CellID>)->[V8CellID]{
        let removed=entries.keys.filter{!ids.contains($0)}
        for id in removed{entries.removeValue(forKey:id)}
        return removed
    }
    mutating func removeAll(){
        entries.removeAll();pending=nil
    }
    func ready(_ ids:Set<V8CellID>)->Bool{
        !ids.isEmpty && ids.isSubset(of:Set(entries.keys))
    }
}
