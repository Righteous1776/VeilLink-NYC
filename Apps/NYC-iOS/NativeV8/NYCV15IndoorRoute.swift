import Foundation

/// Continuous room navigation backed by the same clearance predicate as
/// the simulation. No position changes, movement commands or teleports.
struct V15IndoorPoint:Equatable,Hashable{
    let x,z:Double
    var valid:Bool{x.isFinite && z.isFinite && abs(x)<=100 && abs(z)<=100}
    func distance(_ other:Self)->Double{hypot(x-other.x,z-other.z)}
    func interpolated(to other:Self,fraction:Double)->Self{
        .init(x:x+(other.x-x)*fraction,z:z+(other.z-z)*fraction)
    }
}
struct V15IndoorCell:Hashable,Comparable{
    let x,z:Int
    static func <(lhs:Self,rhs:Self)->Bool{
        lhs.z==rhs.z ? lhs.x<rhs.x:lhs.z<rhs.z
    }
}
struct V15IndoorPath:Equatable{
    let points:[V15IndoorPoint]
    let visitedNodes:Int
    var distance:Double{
        zip(points,points.dropFirst()).reduce(0){$0+$1.0.distance($1.1)}
    }
    var valid:Bool{
        (2...8192).contains(points.count) && points.allSatisfy{$0.valid} &&
        visitedNodes>=0 && visitedNodes<=8192 && distance.isFinite
    }
}
enum V15IndoorRouteFailure:Error,Equatable{
    case invalidGrid,invalidStart,invalidTarget,noRoute,budget
}
struct V15IndoorRouteGrid {
    static let step=0.25
    static let maximumCells=8192
    let resolution:Double
    let minX,minZ:Double
    let width,height:Int
    private let walkable:[Bool]
    init(bounds:CGRect,resolution:Double=Self.step,clear:(Double,Double)->Bool)throws{
        guard resolution==0.125 || resolution==Self.step || resolution==0.5 else{throw V15IndoorRouteFailure.invalidGrid}
        self.resolution=resolution
        guard [bounds.minX,bounds.minY,bounds.width,bounds.height].allSatisfy({$0.isFinite}),
              bounds.width>0,bounds.height>0,bounds.width<=40,bounds.height<=40,
              abs(bounds.minX)<=100,abs(bounds.minY)<=100 else{
            throw V15IndoorRouteFailure.invalidGrid
        }
        minX=Double(bounds.minX)
        minZ=Double(bounds.minY)
        width=Int(ceil(Double(bounds.width)/resolution))
        height=Int(ceil(Double(bounds.height)/resolution))
        guard width>0,height>0,width*height<=Self.maximumCells else{throw V15IndoorRouteFailure.budget}
        var cells=[Bool]()
        cells.reserveCapacity(width*height)
        for z in 0..<height{
            for x in 0..<width{
                let px=minX+(Double(x)+0.5)*resolution
                let pz=minZ+(Double(z)+0.5)*resolution
                cells.append(bounds.contains(CGPoint(x:px,y:pz)) && clear(px,pz))
            }
        }
        walkable=cells
    }
    func contains(_ cell:V15IndoorCell)->Bool{
        (0..<width).contains(cell.x) && (0..<height).contains(cell.z)
    }
    func open(_ cell:V15IndoorCell)->Bool{
        contains(cell) && walkable[cell.z*width+cell.x]
    }
    func cell(_ point:V15IndoorPoint)->V15IndoorCell?{
        guard point.valid else{return nil}
        let value=V15IndoorCell(x:Int(floor((point.x-minX)/resolution)),
                                z:Int(floor((point.z-minZ)/resolution)))
        return contains(value) ? value:nil
    }
    func point(_ cell:V15IndoorCell)->V15IndoorPoint{
        .init(x:minX+(Double(cell.x)+0.5)*resolution,
              z:minZ+(Double(cell.z)+0.5)*resolution)
    }
    func segment(_ a:V15IndoorPoint,_ b:V15IndoorPoint,clear:(Double,Double)->Bool)->Bool{
        guard a.valid,b.valid else{return false}
        let length=a.distance(b)
        let count=max(1,Int(ceil(length/0.055)))
        guard count<=2000 else{return false}
        for index in 0...count{
            let p=a.interpolated(to:b,fraction:Double(index)/Double(count))
            guard clear(p.x,p.z) else{return false}
        }
        return true
    }
    func nearestOpen(_ point:V15IndoorPoint,clear:(Double,Double)->Bool)->V15IndoorCell?{
        guard point.valid,clear(point.x,point.z),let origin=cell(point) else{return nil}
        var possible=[V15IndoorCell]()
        for dz in -2...2{
            for dx in -2...2{
                let candidate=V15IndoorCell(x:origin.x+dx,z:origin.z+dz)
                if open(candidate),segment(point,self.point(candidate),clear:clear){
                    possible.append(candidate)
                }
            }
        }
        return possible.min{
            let a=point.distance(self.point($0)),b=point.distance(self.point($1))
            return a==b ? $0<$1:a<b
        }
    }
    func neighbors(_ cell:V15IndoorCell,clear:(Double,Double)->Bool)->[(V15IndoorCell,Double)]{
        var output=[(V15IndoorCell,Double)]()
        for dz in -1...1{
            for dx in -1...1 where dx != 0 || dz != 0{
                let next=V15IndoorCell(x:cell.x+dx,z:cell.z+dz)
                guard open(next) else{continue}
                if dx != 0 && dz != 0{
                    guard open(.init(x:cell.x+dx,z:cell.z)),open(.init(x:cell.x,z:cell.z+dz)) else{continue}
                }
                guard segment(point(cell),point(next),clear:clear) else{continue}
                output.append((next,dx != 0 && dz != 0 ? 1.4142135623730951:1))
            }
        }
        return output
    }
}
private struct V15IndoorFrontierNode{
    let cell:V15IndoorCell
    let cost,priority:Double
    func precedes(_ other:Self)->Bool{
        if priority != other.priority{return priority<other.priority}
        if cost != other.cost{return cost<other.cost}
        return cell<other.cell
    }
}
private struct V15IndoorFrontier{
    private var values=[V15IndoorFrontierNode]()
    var empty:Bool{values.isEmpty}
    mutating func insert(_ node:V15IndoorFrontierNode){
        values.append(node)
        var index=values.count-1
        while index>0{
            let parent=(index-1)/2
            guard values[index].precedes(values[parent]) else{break}
            values.swapAt(index,parent)
            index=parent
        }
    }
    mutating func remove()->V15IndoorFrontierNode?{
        guard !values.isEmpty else{return nil}
        if values.count==1{return values.removeLast()}
        let first=values[0]
        values[0]=values.removeLast()
        var index=0
        while true{
            let left=index*2+1,right=left+1
            guard left<values.count else{break}
            let child=right<values.count && values[right].precedes(values[left]) ? right:left
            guard values[child].precedes(values[index]) else{break}
            values.swapAt(child,index)
            index=child
        }
        return first
    }
}
enum V15IndoorRouteSolver{
    private static func estimate(_ a:V15IndoorCell,_ b:V15IndoorCell)->Double{
        let x=abs(a.x-b.x),z=abs(a.z-b.z)
        return Double(max(x,z)-min(x,z))+Double(min(x,z))*1.4142135623730951
    }
    static func route(grid:V15IndoorRouteGrid,from start:V15IndoorPoint,to target:V15IndoorPoint,
                      clear:(Double,Double)->Bool)throws->V15IndoorPath{
        guard start.valid,clear(start.x,start.z) else{throw V15IndoorRouteFailure.invalidStart}
        guard target.valid,clear(target.x,target.z) else{throw V15IndoorRouteFailure.invalidTarget}
        if grid.segment(start,target,clear:clear){
            return .init(points:[start,target],visitedNodes:0)
        }
        guard let begin=grid.nearestOpen(start,clear:clear) else{throw V15IndoorRouteFailure.invalidStart}
        guard let end=grid.nearestOpen(target,clear:clear) else{throw V15IndoorRouteFailure.invalidTarget}
        var heap=V15IndoorFrontier()
        var cost=[begin:0.0]
        var parent=[V15IndoorCell:V15IndoorCell]()
        var closed=Set<V15IndoorCell>()
        heap.insert(.init(cell:begin,cost:0,priority:estimate(begin,end)))
        var reached=false
        while let node=heap.remove(){
            guard !closed.contains(node.cell),cost[node.cell]==node.cost else{continue}
            closed.insert(node.cell)
            guard closed.count<=V15IndoorRouteGrid.maximumCells else{throw V15IndoorRouteFailure.budget}
            if node.cell==end{reached=true;break}
            for (next,edge) in grid.neighbors(node.cell,clear:clear){
                guard !closed.contains(next) else{continue}
                let candidate=node.cost+edge
                if candidate<(cost[next] ?? .infinity){
                    cost[next]=candidate
                    parent[next]=node.cell
                    heap.insert(.init(cell:next,cost:candidate,priority:candidate+estimate(next,end)))
                }
            }
        }
        guard reached else{throw V15IndoorRouteFailure.noRoute}
        var reverse=[end],cursor=end
        while cursor != begin{
            guard let previous=parent[cursor],reverse.count<=V15IndoorRouteGrid.maximumCells else{
                throw V15IndoorRouteFailure.noRoute
            }
            reverse.append(previous)
            cursor=previous
        }
        var points=[start]
        points.append(contentsOf:reverse.reversed().map{grid.point($0)})
        points.append(target)
        let simplified=smooth(points,grid:grid,clear:clear)
        let route=V15IndoorPath(points:simplified,visitedNodes:closed.count)
        guard route.valid,zip(route.points,route.points.dropFirst()).allSatisfy({
            grid.segment($0.0,$0.1,clear:clear)
        }) else{throw V15IndoorRouteFailure.noRoute}
        return route
    }
    private static func smooth(_ points:[V15IndoorPoint],grid:V15IndoorRouteGrid,
                               clear:(Double,Double)->Bool)->[V15IndoorPoint]{
        guard points.count>2 else{return points}
        var result=[points[0]],index=0
        while index<points.count-1{
            // Bounded look-ahead avoids quadratic work in large rooms.
            var next=min(points.count-1,index+40)
            while next>index+1 && !grid.segment(points[index],points[next],clear:clear){next-=1}
            result.append(points[next])
            index=next
        }
        return result
    }
}


/// Guidance derived only from collision-qualified route geometry. Bearings
/// are expressed in the room map's x/z axes, never as real-world compass headings.
struct V15IndoorRouteProgress: Equatable {
    enum Bend: String, Equatable {
        case straight, left, right, reverse
    }

    let remaining: Double
    let nextPoint: V15IndoorPoint
    let nextDistance: Double
    let goal: V15IndoorPoint
    let reached: Bool
    let upcomingBend: Bend?
    let segmentCount: Int

    init?(path: V15IndoorPath, position: V15IndoorPoint, arrivalRadius: Double = 0.35) {
        guard path.valid, position.valid,
              arrivalRadius.isFinite, (0.1...1).contains(arrivalRadius),
              let start = path.points.first, let goal = path.points.last,
              start.distance(position) <= 0.2 else { return nil }

        // The solver owns re-routing; do not snap a player onto a later
        // segment or suggest cutting across an obstacle to rejoin the line.
        var points = [start]
        for point in path.points.dropFirst() {
            guard let last = points.last else { return nil }
            if last.distance(point) > 0.000001 { points.append(point) }
        }
        var distance = 0.0
        for (a, b) in zip(points, points.dropFirst()) {
            distance += a.distance(b)
        }
        guard distance.isFinite else { return nil }

        self.goal = goal
        remaining = distance
        segmentCount = max(0, points.count - 1)
        reached = distance <= arrivalRadius && position.distance(goal) <= arrivalRadius
        let next = points.count > 1 ? points[1] : goal
        nextPoint = next
        nextDistance = position.distance(next)

        // A bend is relative to the direction of the preceding route leg,
        // not to camera yaw. Suppress tiny legs and nearly straight turns.
        if points.count > 2 {
            let a = points[0], b = points[1], c = points[2]
            let ux = b.x - a.x, uz = b.z - a.z
            let vx = c.x - b.x, vz = c.z - b.z
            let u = hypot(ux, uz), v = hypot(vx, vz)
            if u >= 0.08 && v >= 0.08 {
                let dot = (ux * vx + uz * vz) / (u * v)
                let cross = (ux * vz - uz * vx) / (u * v)
                if dot <= -0.90 {
                    upcomingBend = .reverse
                } else if dot >= 0.94 {
                    upcomingBend = .straight
                } else {
                    // On the floor plan +z points down, +x points right.
                    upcomingBend = cross > 0 ? .right : .left
                }
            } else {
                upcomingBend = nil
            }
        } else {
            upcomingBend = nil
        }
    }
}


/// Ordered, domain-local guidance choices. This helper never modifies the
/// player pose, inventory, or any scene transition.
enum V15IndoorChoiceCycle {
    static func next<T: Equatable>(in choices: [T], current: T?, delta: Int) -> T? {
        guard choices.count > 1, delta == -1 || delta == 1 else { return nil }
        guard let current, let index = choices.firstIndex(of: current) else {
            return delta > 0 ? choices.first : choices.last
        }
        return choices[(index + delta + choices.count) % choices.count]
    }
}

struct V15IndoorPadGate {
    private var armed = false
    private var lastDirection = 0

    mutating func reset() {
        armed = false
        lastDirection = 0
    }

    /// A room/modal change resets this gate. Require a fresh neutral poll.
    /// Both directions, or any unrelated digital key, invalidate the gesture.
    mutating func poll(left: Bool, right: Bool, other: Bool,
                       neutral: Bool, eligible: Bool) -> Int? {
        guard eligible else { reset(); return nil }
        if !left && !right && !other {
            lastDirection = 0
            if neutral { armed = true }
            return nil
        }
        guard armed else { return nil }
        if other || (left && right) {
            reset()
            return nil
        }
        let direction = left ? -1 : 1
        guard lastDirection == 0 else { return nil }
        lastDirection = direction
        return direction
    }
}
