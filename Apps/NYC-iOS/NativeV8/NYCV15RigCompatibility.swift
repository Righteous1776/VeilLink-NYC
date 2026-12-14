import Foundation

/// A source clip is only available when its exact identity is supplied.
/// Required but absent animation roles remain explicitly blocked.
enum V15AnimationRole:String,Codable,CaseIterable{
    case idle,walk,run,turn,sit,reach,door,shop,entry,exit,steer,seat,ride
    case trainDoor,airCabin,domainTransition,look,wave
}
struct V15AnimationRoleBinding:Codable,Equatable{
    let role:V15AnimationRole
    let clip:String
}
struct V15AnimationAvailability:Equatable{
    let bound:[V15AnimationRoleBinding]
    let missing:[V15AnimationRole]
    var complete:Bool{missing.isEmpty}
}
struct V15AnimationRoleManifest{
    let required:[V15AnimationRole]
    let bindings:[V15AnimationRoleBinding]
    func inspect(clipNames:Set<String>)throws->V15AnimationAvailability{
        guard required.count<=V15AnimationRole.allCases.count,
              Set(required).count==required.count,
              bindings.count<=V15AnimationRole.allCases.count,
              Set(bindings.map(\.role)).count==bindings.count,
              bindings.allSatisfy({V15AnimationSpec.token($0.clip) && clipNames.contains($0.clip)})
        else{throw V15RigFault.mapping}
        let available=Set(bindings.map(\.role))
        return .init(bound:bindings,missing:required.filter{!available.contains($0)})
    }
    static let walker=Self(required:[.idle,.walk,.run,.turn,.sit,.reach,.door,.shop,.entry,.exit,.seat,.ride],
        bindings:[.init(role:.idle,clip:"idle"),.init(role:.walk,clip:"walk"),
                  .init(role:.look,clip:"look_around"),.init(role:.wave,clip:"wave")])
}

/// Pair the original local pose sidecar with the existing indexed walker
/// pack. This does not assert that a target humanoid rig is compatible.
struct V15WalkerRigCompatibility{
    let catalogue:V15WalkerCatalogue
    let manifest:V15RigManifest
    func validate()throws->V15AnimationAvailability{
        guard catalogue.valid,manifest.valid else{throw V15RigFault.identity}
        for row in catalogue.records{
            guard let rig=manifest.record(lod:row.lod),rig.sourceSHA256==row.sourceSHA256,
                  rig.joints.count==row.jointCount,rig.frames==row.frames,
                  rig.clips.count==row.clips.count else{throw V15RigFault.identity}
            for (clip,source) in zip(rig.clips,row.clips){
                guard clip.name==source.name.rawValue,clip.start==source.start,
                      clip.count==source.count,abs(clip.duration-source.duration)<0.000001
                else{throw V15RigFault.identity}
            }
        }
        guard let first=manifest.record(lod:2) else{throw V15RigFault.identity}
        return try V15AnimationRoleManifest.walker.inspect(clipNames:Set(first.clips.map(\.name)))
    }
    /// Joint indices may differ by LOD. A path signature includes every
    /// helper ancestor and sibling index; duplicate names alone cannot
    /// certify topology. Use it for review, never automatic retargeting.
    func jointPaths(lod:Int)throws->[String]{
        guard let rig=manifest.record(lod:lod),rig.valid else{throw V15RigFault.identity}
        var result=[String]()
        for joint in rig.joints{
            var pieces=[String](),current:Int?=joint
            while let i=current{
                let node=rig.nodes[i]
                let siblings=rig.nodes.indices.filter{rig.nodes[$0].parent==node.parent}
                let ordinal=siblings.firstIndex(of:i) ?? 0
                pieces.append("\(ordinal):\(node.name.utf8.count):\(node.name)")
                current=node.parent
            }
            result.append(pieces.reversed().joined(separator:"/"))
        }
        return result
    }
    func sameJointPaths(_ a:Int,_ b:Int)throws->Bool{
        try jointPaths(lod:a)==jointPaths(lod:b)
    }
}

struct V15RigAuditResult:Equatable{
    let lod,frames,joints,matrixComparisons:Int
    let maxAbsoluteError,maxRelativeError:Double
}
enum V15RigPaletteAudit{
    static func matrix(_ data:Data,frame:Int,joint:Int,frames:Int,joints:Int)throws->V15RigMatrix{
        guard (0..<frames).contains(frame),(0..<joints).contains(joint),
              frames>0,frames<=1024,joints>0,joints<=128,
              data.count==frames*joints*64 else{throw V15RigFault.extent}
        return try data.withUnsafeBytes{raw in
            let offset=(frame*joints+joint)*64
            return try .init((0..<16).map{i in
                Double(Float(bitPattern:UInt32(littleEndian:raw.loadUnaligned(fromByteOffset:offset+i*4,as:UInt32.self))))
            })
        }
    }
    /// Compare the independently evaluated local TRS hierarchy to every
    /// original GPU skin matrix. No generated approximation replaces it.
    static func audit(bank:V15RigPoseBank,palette:Data)throws->V15RigAuditResult{
        let rig=bank.definition
        guard palette.count==rig.frames*rig.joints.count*64 else{throw V15RigFault.extent}
        var absolute=0.0,relative=0.0,compared=0
        for frame in 0..<rig.frames{
            let evaluated=try rig.palette(bank.pose(frame:frame))
            for joint in rig.joints.indices{
                let original=try matrix(palette,frame:frame,joint:joint,frames:rig.frames,joints:rig.joints.count)
                for (a,b) in zip(evaluated[joint].values,original.values){
                    let error=abs(a-b)
                    absolute=max(absolute,error)
                    relative=max(relative,error/max(1,abs(b)))
                    guard error<=0.002+abs(b)*0.0002 else{throw V15RigFault.transform}
                }
                compared+=1
            }
        }
        return .init(lod:rig.lod,frames:rig.frames,joints:rig.joints.count,
            matrixComparisons:compared,maxAbsoluteError:absolute,maxRelativeError:relative)
    }
    static func verifyInterpolation(bank:V15RigPoseBank)throws->Int{
        var samples=0
        for clip in bank.definition.clips{
            for i in 0...32{
                let pose=try bank.pose(clip:clip.name,phase:Double(i)/32)
                guard pose.allSatisfy(\.valid) else{throw V15RigFault.transform}
                let matrices=try bank.definition.palette(pose)
                guard matrices.count==bank.definition.joints.count else{throw V15RigFault.extent}
                samples+=1
            }
        }
        return samples
    }
}
