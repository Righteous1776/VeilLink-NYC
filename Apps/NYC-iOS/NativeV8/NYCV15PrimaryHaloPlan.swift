import Foundation

/// Pure admission and accounting for a moving 3x3 primary-world halo.
/// A transaction retains the current halo until all new cells, the next
/// presentation and a GPU fence have succeeded. No eviction on failure.
struct V15PrimaryHaloPlan{
    enum Invalid:Error,Equatable{case identity,domain,ownership,budget}
    /// Explicit opt-in only. The existing small-world runtime keeps its
    /// original defaults; a region candidate cannot authorize itself.
    enum Extent:Equatable{case legacy,regional}
    private static func bounded(_ id:V8CellID,extent:Extent)->Bool{
        let range:ClosedRange<Int32> = extent == .regional ? -24...23 : -8...7
        return range.contains(id.x) && range.contains(id.z)
    }
    struct Cost:Equatable{
        let resident,request:Int
    }
    let source,target:V8CellID
    let keep,retire:Set<V8CellID>
    let load:[V8CellID]
    let modeledPeak:Int

    static func halo(_ center:V8CellID,domain:Set<V8CellID>?=nil,extent:Extent = .legacy)->Set<V8CellID>{
        if let domain{
            // Bound arithmetic before adding offsets to untrusted IDs.
            guard domain.contains(center),bounded(center,extent:extent) else{return []}
        }else{
            guard extent == .legacy,(-3...3).contains(center.x),(-3...3).contains(center.z) else{return []}
        }
        var out=Set<V8CellID>()
        for x in -1...1{for z in -1...1{
            out.insert(.init(x:center.x+Int32(x),z:center.z+Int32(z)))
        }}
        if let domain,(!out.isSubset(of:domain) || (extent == .regional && !out.allSatisfy{bounded($0,extent:extent)})){return []}
        return out
    }
    static func center(x:Double,z:Double,extent:Extent = .legacy)->V8CellID?{
        guard x.isFinite,z.isFinite else{return nil}
        if extent == .regional{
            guard x >= -1536,x < 1536,z >= -1536,z < 1536 else{return nil}
        }else{guard abs(x)<1000,abs(z)<1000 else{return nil}}
        return .init(x:Int32(floor(x/64)),z:Int32(floor(z/64)))
    }
    static func order(_ a:V8CellID,_ b:V8CellID)->Bool{
        a.x==b.x ? a.z<b.z:a.x<b.x
    }

    init(source:V8CellID,target:V8CellID,active:Set<V8CellID>,
         qualified:Set<V8CellID>,costs:[V8CellID:Cost],currentBytes:Int,
         presentationAllowance:Int,limit:Int,domain:Set<V8CellID>?=nil,extent:Extent = .legacy)throws{
        let old=Self.halo(source,domain:domain,extent:extent),next=Self.halo(target,domain:domain,extent:extent)
        guard old.count==9,active==old,source != target else{throw Invalid.identity}
        guard next.count==9,abs(source.x-target.x)<=1,
              abs(source.z-target.z)<=1 else{throw Invalid.domain}
        guard next.isSubset(of:qualified) else{throw Invalid.ownership}
        guard limit>0,currentBytes>=0,currentBytes<=limit,
              presentationAllowance>=0,presentationAllowance<=limit else{throw Invalid.budget}
        let entering=next.subtracting(old)
        guard entering.allSatisfy({id in
            guard let c=costs[id] else{return false}
            return c.resident>0 && c.resident<=c.request && c.request<=limit
        }) else{throw Invalid.budget}
        let order=entering.sorted{a,b in
            let ac=costs[a]!,bc=costs[b]!
            let sa=ac.request-ac.resident,sb=bc.request-bc.resident
            return sa==sb ? Self.order(a,b):sa>sb
        }
        var charged=currentBytes,peak=currentBytes
        for id in order{
            let c=costs[id]!
            guard c.request<=limit-charged else{throw Invalid.budget}
            peak=max(peak,charged+c.request)
            charged+=c.resident
        }
        guard presentationAllowance<=limit-charged else{throw Invalid.budget}
        peak=max(peak,charged+presentationAllowance)
        self.source=source;self.target=target
        keep=old.intersection(next);retire=old.subtracting(next)
        load=order;modeledPeak=peak
    }

    /// Preflight the next native walking quantum. The 12 cm margin exceeds
    /// the maximum native 4.2 m/s displacement per 1/60 s step (7 cm).
    /// Refused axes stop before a forbidden center; tangential movement is
    /// preserved where it remains within the current committed center.
    static func intent(x:Double,z:Double,dx:Double,dz:Double,extent:Extent = .legacy)->V8CellID?{
        guard dx.isFinite,dz.isFinite else{return nil}
        func shift(_ v:Double)->Double{v>0.000001 ? 0.12:v < -0.000001 ? -0.12:0}
        return center(x:x+shift(dx),z:z+shift(dz),extent:extent)
    }
    /// Choose one cardinal neighbor first at a corner. Predict early enough
    /// to overlap IO/Metal allocation with several seconds of walking.
    static func forward(x:Double,z:Double,dx:Double,dz:Double,
                        from active:V8CellID,lookahead:Double=12,extent:Extent = .legacy)->V8CellID?{
        guard center(x:x,z:z,extent:extent)==active,dx.isFinite,dz.isFinite,
              lookahead.isFinite,lookahead>=0,lookahead<=32 else{return nil}
        var options=[(Double,V8CellID)]()
        if abs(dx)>0.02{
            let edge=Double(active.x+(dx>0 ? 1:0))*64
            let d=abs(edge-x)
            if d<=lookahead{options.append((d/abs(dx),.init(x:active.x+(dx>0 ? 1:-1),z:active.z)))}
        }
        if abs(dz)>0.02{
            let edge=Double(active.z+(dz>0 ? 1:0))*64
            let d=abs(edge-z)
            if d<=lookahead{options.append((d/abs(dz),.init(x:active.x,z:active.z+(dz>0 ? 1:-1))))}
        }
        if extent == .regional{options.removeAll{!bounded($0.1,extent:extent)}}
        return options.sorted{a,b in a.0==b.0 ? order(a.1,b.1):a.0<b.0}.first?.1
    }
    static func crossing(x:Double,z:Double,dx:Double,dz:Double,from active:V8CellID,
                         ready:V8CellID?,extent:Extent = .legacy)->SIMD2<Double>{
        let safe=confined(x:x,z:z,dx:dx,dz:dz,to:active,extent:extent)
        guard let ready,forward(x:x,z:z,dx:dx,dz:dz,from:active,lookahead:0.12,extent:extent)==ready else{return safe}
        // At a diagonal corner, suppress the other crossing axis. This
        // avoids publishing a different center than the staged transaction.
        return ready.x != active.x ? .init(dx,safe.y):.init(safe.x,dz)
    }
    static func confined(x:Double,z:Double,dx:Double,dz:Double,to active:V8CellID,extent:Extent = .legacy)->SIMD2<Double>{
        guard dx.isFinite,dz.isFinite,
              center(x:x,z:z,extent:extent)==active else{return .zero}
        let a=intent(x:x,z:z,dx:dx,dz:0,extent:extent)==active ? dx:0
        let b=intent(x:x,z:z,dx:0,dz:dz,extent:extent)==active ? dz:0
        return .init(a,b)
    }
}


/// Radial dead zone and saturation for the expanded native input preview.
/// Preserve direction and analog magnitude. The halo owner separately
/// serializes seam crossings, so a diagonal stick cannot publish two halos.
enum V15ExpandedAnalogInput{
    static func vector(x:Double,z:Double,radius:Double=60,deadZone:Double=12)->SIMD2<Double>{
        guard x.isFinite,z.isFinite,radius.isFinite,deadZone.isFinite,
              radius>0,deadZone>=0,deadZone<radius else{return .zero}
        let length=hypot(x,z)
        guard length.isFinite,length>deadZone else{return .zero}
        let magnitude=min(1,(length-deadZone)/(radius-deadZone))
        return .init(x/length*magnitude,z/length*magnitude)
    }
}
