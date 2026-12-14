import Foundation

/// Portable local-space animation ABI. All transforms use column vectors,
/// x/y/z translation, quaternion x/y/z/w, and positive local scale.
/// It is presentation data only: no physics or player-position authority.
enum V15RigFault:Error,Equatable {
    case extent, transform, hierarchy, identity, topology, sample, mapping, unsupported
}
struct V15RigVector:Codable,Equatable {
    let x,y,z:Double
    static let zero=Self(x:0,y:0,z:0)
    static let one=Self(x:1,y:1,z:1)
    init(x:Double,y:Double,z:Double){self.x=x;self.y=y;self.z=z}
    init(_ values:[Double])throws{
        guard values.count==3 else{throw V15RigFault.extent}
        self.init(x:values[0],y:values[1],z:values[2])
    }
    var values:[Double]{[x,y,z]}
    var finite:Bool{values.allSatisfy{$0.isFinite && abs($0)<=100000}}
    var length:Double{sqrt(x*x+y*y+z*z)}
    static func +(a:Self,b:Self)->Self{.init(x:a.x+b.x,y:a.y+b.y,z:a.z+b.z)}
    static func -(a:Self,b:Self)->Self{.init(x:a.x-b.x,y:a.y-b.y,z:a.z-b.z)}
    static func *(a:Self,b:Double)->Self{.init(x:a.x*b,y:a.y*b,z:a.z*b)}
    func interpolated(to b:Self,weight:Double)->Self{self+(b-self)*weight}
}
struct V15RigQuaternion:Codable,Equatable {
    let x,y,z,w:Double
    static let identity=Self(x:0,y:0,z:0,w:1)
    init(x:Double,y:Double,z:Double,w:Double){self.x=x;self.y=y;self.z=z;self.w=w}
    init(_ values:[Double])throws{
        guard values.count==4 else{throw V15RigFault.extent}
        self.init(x:values[0],y:values[1],z:values[2],w:values[3])
    }
    var values:[Double]{[x,y,z,w]}
    var lengthSquared:Double{x*x+y*y+z*z+w*w}
    var valid:Bool{values.allSatisfy{$0.isFinite && abs($0)<=1.001} && abs(lengthSquared-1)<=0.002}
    func normalized()throws->Self{
        let n=sqrt(lengthSquared)
        guard n.isFinite,n>1e-10 else{throw V15RigFault.transform}
        return .init(x:x/n,y:y/n,z:z/n,w:w/n)
    }
    func inverse()->Self{.init(x:-x,y:-y,z:-z,w:w)}
    func dot(_ q:Self)->Double{x*q.x+y*q.y+z*q.z+w*q.w}
    func multiplied(by b:Self)throws->Self{
        guard valid,b.valid else{throw V15RigFault.transform}
        return try Self(x:w*b.x+x*b.w+y*b.z-z*b.y,
            y:w*b.y-x*b.z+y*b.w+z*b.x,
            z:w*b.z+x*b.y-y*b.x+z*b.w,
            w:w*b.w-x*b.x-y*b.y-z*b.z).normalized()
    }
    func interpolated(to other:Self,weight:Double)throws->Self{
        guard valid,other.valid,weight.isFinite,(0...1).contains(weight) else{throw V15RigFault.transform}
        let a=try normalized()
        var b=try other.normalized()
        var cosTheta=a.dot(b)
        if cosTheta<0{
            b=Self(x:-b.x,y:-b.y,z:-b.z,w:-b.w)
            cosTheta = -cosTheta
        }
        cosTheta=max(-1,min(1,cosTheta))
        if cosTheta>0.9995{
            return try Self(x:a.x+(b.x-a.x)*weight,
                y:a.y+(b.y-a.y)*weight,z:a.z+(b.z-a.z)*weight,
                w:a.w+(b.w-a.w)*weight).normalized()
        }
        let angle=acos(cosTheta),s=sin(angle)
        guard s>1e-10 else{return a}
        let l=sin((1-weight)*angle)/s,r=sin(weight*angle)/s
        return try Self(x:a.x*l+b.x*r,y:a.y*l+b.y*r,
            z:a.z*l+b.z*r,w:a.w*l+b.w*r).normalized()
    }
}
struct V15RigTransform:Codable,Equatable {
    let translation:V15RigVector
    let rotation:V15RigQuaternion
    let scale:V15RigVector
    static let identity=Self(translation:.zero,rotation:.identity,scale:.one)
    var valid:Bool{
        translation.finite && rotation.valid && scale.finite &&
        scale.values.allSatisfy{(0.0001...1000).contains($0)}
    }
    func blended(to other:Self,weight:Double)throws->Self{
        guard valid,other.valid,weight.isFinite,(0...1).contains(weight) else{throw V15RigFault.transform}
        return .init(translation:translation.interpolated(to:other.translation,weight:weight),
            rotation:try rotation.interpolated(to:other.rotation,weight:weight),
            scale:scale.interpolated(to:other.scale,weight:weight))
    }
    func matrix()throws->V15RigMatrix{
        guard valid else{throw V15RigFault.transform}
        let q=try rotation.normalized(),x=q.x,y=q.y,z=q.z,w=q.w
        let a=scale.x,b=scale.y,c=scale.z
        return try .init([
            (1-2*y*y-2*z*z)*a,(2*x*y+2*z*w)*a,(2*x*z-2*y*w)*a,0,
            (2*x*y-2*z*w)*b,(1-2*x*x-2*z*z)*b,(2*y*z+2*x*w)*b,0,
            (2*x*z+2*y*w)*c,(2*y*z-2*x*w)*c,(1-2*x*x-2*y*y)*c,0,
            translation.x,translation.y,translation.z,1
        ])
    }
}
struct V15RigMatrix:Equatable {
    let values:[Double]
    static let identity=try! Self([1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1])
    init(_ values:[Double])throws{
        guard values.count==16,values.allSatisfy({$0.isFinite && abs($0)<=1e9}),
              abs(values[3])<0.0001,abs(values[7])<0.0001,
              abs(values[11])<0.0001,abs(values[15]-1)<0.0001 else{throw V15RigFault.transform}
        self.values=values
    }
    subscript(row:Int,column:Int)->Double{values[column*4+row]}
    func multiplied(by b:Self)throws->Self{
        var out=Array(repeating:0.0,count:16)
        for col in 0..<4{
            for row in 0..<4{
                var sum=0.0
                for k in 0..<4{sum+=self[row,k]*b[k,col]}
                out[col*4+row]=sum
            }
        }
        return try .init(out)
    }
    func point(_ v:V15RigVector)throws->V15RigVector{
        guard v.finite else{throw V15RigFault.transform}
        let p=V15RigVector(
            x:self[0,0]*v.x+self[0,1]*v.y+self[0,2]*v.z+self[0,3],
            y:self[1,0]*v.x+self[1,1]*v.y+self[1,2]*v.z+self[1,3],
            z:self[2,0]*v.x+self[2,1]*v.y+self[2,2]*v.z+self[2,3])
        guard p.finite else{throw V15RigFault.transform}
        return p
    }
    func maximumDifference(_ other:Self)->Double{
        zip(values,other.values).map{abs($0-$1)}.max() ?? .infinity
    }
}

struct V15RigNode:Codable,Equatable {
    let name:String
    let parent:Int?
    let rest:V15RigTransform
    var valid:Bool{
        name.utf8.count<=256 && !name.unicodeScalars.contains{CharacterSet.controlCharacters.contains($0)} && rest.valid
    }
}
struct V15RigClip:Codable,Equatable {
    let name:String
    let start,count:Int
    let duration:Double
    let channels:[Int]
    var valid:Bool{
        !name.isEmpty && name.utf8.count<=96 &&
        start>=0 && (2...1024).contains(count) &&
        duration.isFinite && (0.01...20).contains(duration) &&
        !channels.isEmpty && Set(channels).count==channels.count
    }
    func framePair(phase:Double)throws->(Int,Int,Double){
        guard valid,phase.isFinite,(0...1).contains(phase) else{throw V15RigFault.sample}
        let x=phase*Double(count-1)
        let lo=min(count-1,Int(x))
        return (start+lo,start+min(count-1,lo+1),x-Double(lo))
    }
}
struct V15RigPayload:Codable,Equatable{
    let path:String
    let bytes:Int
    let sha256:String
    static func hash(_ value:String)->Bool{
        value.utf8.count==64 && value.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    var valid:Bool{
        (1...16*1024*1024).contains(bytes) && Self.hash(sha256) &&
        !path.isEmpty && path.utf8.count<=96 &&
        path.utf8.allSatisfy{(97...122).contains($0)||(48...57).contains($0)||$0==45||$0==46}
        && path != "." && path != ".."
    }
}
struct V15RigDefinition:Codable,Equatable{
    let lod:Int
    let sourceSHA256:String
    let nodes:[V15RigNode]
    let joints:[Int]
    let inverseBinds:[[Double]]
    let frames:Int
    let clips:[V15RigClip]
    let localSamples:V15RigPayload
    static let stride=40
    var valid:Bool{(try? orderedNodes()) != nil}
    func orderedNodes()throws->[Int]{
        guard (0...2).contains(lod),V15RigPayload.hash(sourceSHA256),
              (1...512).contains(nodes.count),(1...128).contains(joints.count),
              Set(joints).count==joints.count,joints.allSatisfy(nodes.indices.contains),
              inverseBinds.count==joints.count,(2...1024).contains(frames),
              (1...32).contains(clips.count),Set(clips.map(\.name)).count==clips.count,
              localSamples.valid,localSamples.path=="lod\(lod).localtrs",
              localSamples.bytes==frames*nodes.count*Self.stride,
              nodes.allSatisfy(\.valid) else{throw V15RigFault.extent}
        for bind in inverseBinds{_=try V15RigMatrix(bind)}
        var cursor=0
        for clip in clips{
            guard clip.valid,clip.start==cursor,clip.count<=frames-cursor,
                  clip.channels.allSatisfy(nodes.indices.contains) else{throw V15RigFault.sample}
            cursor+=clip.count
        }
        guard cursor==frames else{throw V15RigFault.extent}
        var marks=Array(repeating:0,count:nodes.count),order=[Int]()
        func visit(_ i:Int)throws{
            guard nodes.indices.contains(i) else{throw V15RigFault.hierarchy}
            if marks[i]==2{return}
            guard marks[i]==0 else{throw V15RigFault.hierarchy}
            marks[i]=1
            if let parent=nodes[i].parent{try visit(parent)}
            marks[i]=2;order.append(i)
        }
        for i in nodes.indices{try visit(i)}
        return order
    }
    func worldMatrices(_ pose:[V15RigTransform])throws->[V15RigMatrix]{
        guard pose.count==nodes.count else{throw V15RigFault.extent}
        var matrices=Array(repeating:V15RigMatrix.identity,count:nodes.count)
        for i in try orderedNodes(){
            let local=try pose[i].matrix()
            if let parent=nodes[i].parent{matrices[i]=try matrices[parent].multiplied(by:local)}
            else{matrices[i]=local}
        }
        return matrices
    }
    func palette(_ pose:[V15RigTransform])throws->[V15RigMatrix]{
        let world=try worldMatrices(pose)
        return try joints.enumerated().map{try world[$0.element].multiplied(by:V15RigMatrix(inverseBinds[$0.offset]))}
    }
    func clip(_ name:String)->V15RigClip?{clips.first{$0.name==name}}
}
struct V15RigManifest:Codable,Equatable{
    let schema:Int
    let records:[V15RigDefinition]
    var valid:Bool{
        schema==1 && records.count==3 && Set(records.map(\.lod))==[0,1,2] &&
        records.allSatisfy(\.valid)
    }
    func record(lod:Int)->V15RigDefinition?{records.first{$0.lod==lod}}
}

/// Read-only local pose bank. Decode only the two requested frames, not a
/// second expanded array of every sampled pose; bounds validated at ingress.
struct V15RigPoseBank{
    let definition:V15RigDefinition
    private let data:Data
    init(definition:V15RigDefinition,data:Data)throws{
        guard definition.valid,data.count==definition.localSamples.bytes else{throw V15RigFault.extent}
        self.definition=definition;self.data=data
    }
    func pose(frame:Int)throws->[V15RigTransform]{
        guard (0..<definition.frames).contains(frame) else{throw V15RigFault.sample}
        let n=definition.nodes.count
        return try data.withUnsafeBytes{raw in
            try (0..<n).map{i in
                let offset=(frame*n+i)*V15RigDefinition.stride
                let values=(0..<10).map{k in
                    Double(Float(bitPattern:UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:offset+k*4,as:UInt32.self))))
                }
                let t=try V15RigTransform(translation:.init(Array(values[0..<3])),
                    rotation:.init(Array(values[3..<7])),scale:.init(Array(values[7..<10])))
                guard t.valid else{throw V15RigFault.transform}
                return t
            }
        }
    }
    func pose(clip name:String,phase:Double)throws->[V15RigTransform]{
        guard let clip=definition.clip(name) else{throw V15RigFault.unsupported}
        let (a,b,w)=try clip.framePair(phase:phase)
        let first=try pose(frame:a)
        if a==b || w==0{return first}
        let second=try pose(frame:b)
        return try zip(first,second).map{try $0.blended(to:$1,weight:w)}
    }
}

/// Explicit mapping only. A matching name is not proof of compatible axes.
/// Local rotation deltas require a reviewed basis quaternion per node.
/// Target translations and scale remain authored; no source root motion.
struct V15RigRetargetMapping:Codable,Equatable{
    struct Entry:Codable,Equatable{
        let source,target:Int
        let basis:V15RigQuaternion
    }
    let sourceSHA256,targetSHA256:String
    let entries:[Entry]
    func validate(source:V15RigDefinition,target:V15RigDefinition)throws{
        guard source.valid,target.valid,source.sourceSHA256==sourceSHA256,
              target.sourceSHA256==targetSHA256,!entries.isEmpty,entries.count<=128,
              Set(entries.map(\.source)).count==entries.count,
              Set(entries.map(\.target)).count==entries.count else{throw V15RigFault.mapping}
        let index=Dictionary(uniqueKeysWithValues:entries.map{($0.source,$0.target)})
        for e in entries{
            guard source.joints.contains(e.source),target.joints.contains(e.target),e.basis.valid else{throw V15RigFault.mapping}
            // Require consistent mapped ancestry, permitting unmapped helper nodes.
            var p=source.nodes[e.source].parent,expected:Int?
            while let node=p{
                if let mapped=index[node]{expected=mapped;break}
                p=source.nodes[node].parent
            }
            var t=target.nodes[e.target].parent,actual:Int?
            let mappedTargets=Set(index.values)
            while let node=t{
                if mappedTargets.contains(node){actual=node;break}
                t=target.nodes[node].parent
            }
            guard expected==actual else{throw V15RigFault.topology}
        }
    }
    func apply(source:V15RigDefinition,target:V15RigDefinition,pose:[V15RigTransform])throws->[V15RigTransform]{
        try validate(source:source,target:target)
        guard pose.count==source.nodes.count,pose.allSatisfy(\.valid) else{throw V15RigFault.transform}
        var result=target.nodes.map(\.rest)
        for e in entries{
            let rest=source.nodes[e.source].rest.rotation
            let delta=try rest.inverse().multiplied(by:pose[e.source].rotation)
            let aligned=try e.basis.multiplied(by:delta).multiplied(by:e.basis.inverse())
            let base=result[e.target]
            result[e.target] = .init(translation:base.translation,
                rotation:try base.rotation.multiplied(by:aligned),scale:base.scale)
        }
        return result
    }
}
