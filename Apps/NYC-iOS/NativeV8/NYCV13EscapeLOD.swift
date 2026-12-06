// CPU authority for source fire-escape LOD. Same site origin for every floor
// and its proxy, independent of template order, grouping or elevation.
enum V13EscapeLOD {
    static func forEachRun(count:Int,focus:SIMD2<Float>,detail:Bool,origin:(Int)->SIMD4<Float>,submit:(Int,Int)->Void){
        var start:Int?=nil
        for i in 0..<count{
            let p=origin(i),dx=p.x-focus.x,dz=p.z-focus.y
            let near=dx*dx+dz*dz<900
            if near==detail{
                if start==nil{start=i}
            }else if let first=start{submit(first,i-first);start=nil}
        }
        if let first=start{submit(first,count-first)}
    }
}
