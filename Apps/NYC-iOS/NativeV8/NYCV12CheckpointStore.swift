import Foundation
import CryptoKit

/// A bounded, versioned continuation record. Captured values are distinct
/// from supported restore semantics: no raw pointer or streamed GPU state.
struct V13SedanContinuation:Codable,Equatable {
    let pitch,roll,heave,steering,wheel,pitchVelocity,rollVelocity,heaveVelocity:Double
    let reverse:Bool
    var valid:Bool{
        [pitch,roll,heave,steering,wheel,pitchVelocity,rollVelocity,heaveVelocity].allSatisfy{$0.isFinite} &&
        abs(pitch)<=0.200001 && abs(roll)<=0.220001 && abs(heave)<=0.140001 &&
        abs(steering)<=0.520001 && abs(wheel)<=3.141593 &&
        [pitchVelocity,rollVelocity,heaveVelocity].allSatisfy{abs($0)<=4}
    }
}
struct V12PlayerMotionState:Codable,Equatable {
    let viewYaw,look,verticalSpeed,walkDistance,lean,wheel,crank,pitch,roll,rotor:Double
    var sedan:V13SedanContinuation? = nil
    var road:V15RoadSavedIdentity? = nil
    var valid:Bool {
        guard [viewYaw,look,verticalSpeed,walkDistance,lean,wheel,crank,pitch,roll,rotor].allSatisfy({$0.isFinite}) else{return false}
        guard abs(viewYaw)<=Double.pi+0.001,abs(look)<=1.551,abs(verticalSpeed)<=20.001,
              (0.0...100_000_000.0).contains(walkDistance),abs(lean)<=0.481,abs(pitch)<=0.25,abs(roll)<=0.281 else{return false}
        return [wheel,crank,rotor].allSatisfy{abs($0)<=Double.pi+0.001} && (sedan?.valid ?? true) && (road?.valid ?? true)
    }
}
struct V15RoadSavedIdentity:Codable,Equatable {
    let schema,family,profileRevision:UInt32
    var valid:Bool{schema==1 && profileRevision==1 && (1...5).contains(family)}
    var forwardLimit:Double{switch family{case 1:return 49;case 2:return 48;case 3:return 55;case 4:return 58;case 5:return 43;default:return 0}}
    var reverseLimit:Double{family==4 ? 5:family==5 ? 6:7}
    var steeringLimit:Double{switch family{case 1:return 0.51;case 2,3,5:return 0.48;case 4:return 0.43;default:return 0}}
}
struct V12CheckpointState:Codable,Equatable {
    let observer:V8ObserverCheckpoint
    let mode:String
    let heading,speed,altitude:Double
    let firstPerson:Bool
    let tick:UInt64
    let timeMode,weatherMode,weatherPhase:String
    let cycleElapsed,weatherElapsed,cloud,rain,fog,water:Double
    var actors:V12ActorCheckpoint? = nil
    var motion:V12PlayerMotionState? = nil
    var surfaceWater:V13SurfaceWater? = nil
    var interior:V13InteriorState? = nil
    var roadMask:UInt32{actors?.traffic.roadPolicy?.roadFamilyMask ?? 0}
    var requiresRoadPack:Bool{roadMask != 0 || motion?.road != nil || observer.parkedRoads.contains{$0.roadFamily != 0}}
    var roadIdentityValid:Bool{
        let mask=roadMask
        // Recognize the sixth structural family without granting admission.
        // Bootstrap must still load the exact saved mask or protect the save.
        guard mask & ~UInt32(62)==0 else{return false}
        for parked in observer.parkedRoads where parked.roadFamily != 0{
            let family=parked.roadFamily
            guard family<=5 && mask & (1<<family) != 0 else{return false}
        }
        if mode=="sedan",observer.parkedRoads.contains(where:{$0.roadFamily==(motion?.road?.family ?? 0)}){return false}
        if let identity=motion?.road{
            guard identity.valid,mode=="sedan",let sedan=motion?.sedan,
                  mask & (1<<identity.family) != 0,
                  speed >= -identity.reverseLimit-0.0001,speed<=identity.forwardLimit+0.0001,
                  abs(sedan.steering)<=identity.steeringLimit+0.000001 else{return false}
        }
        return true
    }
    var valid:Bool {
        guard observer.valid,roadIdentityValid,["orbit","sedan","walk","bicycle","motorcycle","helicopter"].contains(mode) else{return false}
        guard heading.isFinite,abs(heading)<=Double.pi+0.001,speed.isFinite,abs(speed)<=1000 else{return false}
        guard altitude.isFinite,(0.0...10_000.0).contains(altitude),tick<=1_897_344_000 else{return false}
        guard ["midday","golden","twilight","midnight","cycle"].contains(timeMode),
              ["automatic","clear","overcast","rain","fog"].contains(weatherMode),
              ["clear","overcast","rain","fog"].contains(weatherPhase) else{return false}
        guard [cycleElapsed,weatherElapsed].allSatisfy({$0.isFinite && (0.0...31_622_400.0).contains($0)}) else{return false}
        guard [cloud,rain,fog,water].allSatisfy({$0.isFinite && (0.0...1.0).contains($0)}) else{return false}
        return (interior?.valid ?? true) && (interior==nil || mode=="walk") && (surfaceWater?.valid ?? true) && (actors?.valid ?? true) && (motion?.valid ?? true) && (motion?.sedan==nil || mode=="sedan") && !(observer.parkedVehicles ?? []).contains{$0.mode==mode}
    }
}
struct V12CheckpointRecord:Codable,Equatable {
    let schema:Int
    let build,session:String
    let sequence,epoch,frameID:UInt64
    let state:V12CheckpointState
}
/// One serial disk writer, two atomic slots, monotonic reserved sequence.
/// Incompatible and future schema records are protected, not overwritten.
/// Exact build binding with explicit, audited compatible predecessor SHAs.
/// Other builds and future schemas stay protected. Legacy storage is separate.
final class V12CheckpointStore {
    private struct Envelope:Codable {let schema:Int;let payload:Data;let checksum:String}
    private struct Counter:Codable {let sequence:UInt64;let checksum:String}
    enum Fault:Error {case invalid,protected,sequence,readback,oversized}
    private enum Slot {case missing,invalid,protected,valid(V12CheckpointRecord)}
    private let folder:URL
    private let build:String
    private let compatiblePredecessors:Set<String>
    private let queue=DispatchQueue(label:"nyc.checkpoint.v3",qos:.utility)
    private let lock=NSLock()
    private var active:String?
    private var pending:(session:String,epoch:UInt64,frameID:UInt64,state:V12CheckpointState)?
    private var draining=false
    private var lastError:String?
    // Last validated disk readback; UI polls never wait on the disk queue.
    private var verified:V12CheckpointRecord?
    // Bounded route arrays (48x512 traffic and 96x64 pedestrian lanes)
    // can exceed the former 64 KiB JSON envelope after Base64 encoding.
    private let maxBytes=512*1024
    init(folder:URL,build:String,compatiblePredecessors:Set<String> = []){
        self.folder=folder;self.build=build;self.compatiblePredecessors=compatiblePredecessors
    }
    private var validBuild:Bool{build.utf8.count==40 && build.allSatisfy{"0123456789abcdef".contains($0)}}
    static func digest(_ data:Data)->String{SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()}
    private func url(_ name:String)->URL{folder.appendingPathComponent(name)}
    private func read(_ name:String,max:Int)throws->Data{
        let path=url(name)
        guard let size=try path.resourceValues(forKeys:[.fileSizeKey]).fileSize,size>0,size<=max else{throw Fault.oversized}
        let data=try Data(contentsOf:path)
        guard data.count<=max else{throw Fault.oversized}
        return data
    }
    private func inspect(_ name:String)->Slot{
        guard FileManager.default.fileExists(atPath:url(name).path) else{return .missing}
        do{
            let data=try read(name,max:maxBytes)
            if let object=try JSONSerialization.jsonObject(with:data) as? [String:Any],let schema=object["schema"] as? Int,schema>3{return .protected}
            let e=try JSONDecoder().decode(Envelope.self,from:data)
            guard e.schema==3,Self.digest(e.payload)==e.checksum else{return .invalid}
            let r=try JSONDecoder().decode(V12CheckpointRecord.self,from:e.payload)
            guard r.schema==3,(r.build==build || compatiblePredecessors.contains(r.build)) else{return .protected}
            guard r.sequence>0,r.frameID>0,UUID(uuidString:r.session) != nil,r.state.valid else{return .invalid}
            return .valid(r)
        }catch{return .invalid}
    }
    private func record(_ slot:Slot)->V12CheckpointRecord?{if case .valid(let r)=slot{return r};return nil}
    private func loadInternal()->V12CheckpointRecord?{
        guard validBuild else{return nil}
        return [inspect("A.json"),inspect("B.json")].compactMap(record).max{$0.sequence<$1.sequence}
    }
    func cachedReadback()->V12CheckpointRecord?{
        lock.lock();defer{lock.unlock()};return verified
    }

    /// Automatic restart admission requires the exact latest record to remain
    /// unchanged on disk. Manual restore keeps the existing predecessor and
    /// older-slot fallback semantics.
    func exactRecoveryReadback(session:String,expected:V12CheckpointRecord?=nil)->V12CheckpointRecord?{
        queue.sync{exactRecoveryReadbackOnQueue(session:session,expected:expected)}
    }
    private func exactRecoveryReadbackOnQueue(session:String,expected:V12CheckpointRecord?)->V12CheckpointRecord?{
        dispatchPrecondition(condition:.onQueue(queue))
        guard let disk=loadInternal(),disk.build==build,disk.session==session,disk.schema==3,
              let counterData=try? read("sequence.json",max:1024),
              let counter=try? JSONDecoder().decode(Counter.self,from:counterData),
              counter.sequence==disk.sequence,
              counter.checksum==Self.digest(Data(String(disk.sequence).utf8)),
              expected.map({$0==disk}) ?? true else{return nil}
        // Check ownership after I/O, not before.
        lock.lock();defer{lock.unlock()}
        guard active==session,verified==disk,!draining,pending==nil,lastError==nil else{return nil}
        return disk
    }
    /// A proof can only originate from this store's serial disk lane.
    struct RecoveryProof {
        fileprivate let store:ObjectIdentifier
        fileprivate let record:V12CheckpointRecord
    }
    struct RecoveryHandoff {
        let successor:String
        let record:V12CheckpointRecord
        fileprivate init(successor:String,record:V12CheckpointRecord){
            self.successor=successor;self.record=record
        }
    }
    /// Completion runs on the disk lane. The caller decides whether a
    /// lifecycle/memory check permits a main-thread handoff.
    func prepareRecovery(session:String,expected:V12CheckpointRecord,
                         completion:@escaping(RecoveryProof?)->Void){
        queue.async{
            let proof=self.exactRecoveryReadbackOnQueue(session:session,expected:expected).map{
                RecoveryProof(store:ObjectIdentifier(self),record:$0)
            }
            completion(proof)
        }
    }
    /// No disk read or queue wait. Atomically consume the exact proof,
    /// retire old checkpoint admission and assign a fresh successor.
    /// A later write, ownership change or failed drain invalidates it.
    func transferRecovery(_ proof:RecoveryProof,successor:String)->RecoveryHandoff?{
        lock.lock();defer{lock.unlock()}
        let record=proof.record
        guard proof.store==ObjectIdentifier(self),UUID(uuidString:successor) != nil,
              successor != record.session,active==record.session,
              verified==record,!draining,pending==nil,lastError==nil else{return nil}
        active=successor
        return .init(successor:successor,record:record)
    }
    // Explicit restore/inspection revalidates both slots, including any
    // changes since the last successful write.
    func load()->V12CheckpointRecord?{
        queue.sync{
            let current=loadInternal()
            lock.lock();verified=current;lock.unlock()
            return current
        }
    }
    func error()->String?{lock.lock();defer{lock.unlock()};return lastError}
    func activate(session:String){
        lock.lock();active=session;pending=nil;verified=nil;lastError=nil;lock.unlock()
        // An already admitted write may finish, but no retired writer can
        // commit after this barrier returns. Session creation is infrequent.
        queue.sync{
            let current=loadInternal()
            lock.lock();if active==session{verified=current};lock.unlock()
        }
    }
    func submit(session:String,epoch:UInt64,frameID:UInt64,state:V12CheckpointState){
        lock.lock()
        guard active==session else{lock.unlock();return}
        guard validBuild,UUID(uuidString:session) != nil,frameID>0,state.valid else{
            lastError="invalidSnapshotOrBuild";lock.unlock();return
        }
        if let old=pending,old.epoch>epoch || (old.epoch==epoch && old.frameID>=frameID){lock.unlock();return}
        pending=(session,epoch,frameID,state)
        guard !draining else{lock.unlock();return}
        draining=true;lock.unlock()
        queue.async{self.drain()}
    }
    private func drain(){
        while true{
            lock.lock()
            guard let next=pending else{draining=false;lock.unlock();return}
            pending=nil;let accepted=active==next.session;lock.unlock()
            guard accepted else{continue}
            do{
                let record=try write(session:next.session,epoch:next.epoch,frameID:next.frameID,state:next.state)
                lock.lock()
                if active==next.session{if let record{verified=record};lastError=nil}
                lock.unlock()
            }catch{
                lock.lock()
                if active==next.session{lastError=String(describing:error)}
                lock.unlock()
            }
        }
    }
    private func write(session:String,epoch:UInt64,frameID:UInt64,state:V12CheckpointState)throws->V12CheckpointRecord?{
        let a=inspect("A.json"),b=inspect("B.json")
        if case .protected=a{throw Fault.protected}
        if case .protected=b{throw Fault.protected}
        let old=[a,b].compactMap(record).max{$0.sequence<$1.sequence}
        if let old,old.session==session,
           (old.epoch>epoch || (old.epoch==epoch && old.frameID>=frameID) || old.state.tick>state.tick){return old}
        let high=old?.sequence ?? 0
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        let watermark:UInt64
        if FileManager.default.fileExists(atPath:url("sequence.json").path){
            let counter=try JSONDecoder().decode(Counter.self,from:read("sequence.json",max:1024))
            guard Self.digest(Data(String(counter.sequence).utf8))==counter.checksum,counter.sequence>=high else{throw Fault.sequence}
            watermark=counter.sequence
        }else{
            guard case .missing=a,case .missing=b else{throw Fault.sequence}
            watermark=0
        }
        guard watermark<UInt64.max else{throw Fault.sequence}
        let n=watermark+1
        let r=V12CheckpointRecord(schema:3,build:build,session:session,sequence:n,epoch:epoch,frameID:frameID,state:state)
        let payload=try encoder.encode(r)
        let envelope=try encoder.encode(Envelope(schema:3,payload:payload,checksum:Self.digest(payload)))
        guard envelope.count<=maxBytes else{throw Fault.oversized}
        // Reserve sequence first. Failed writes leave gaps rather than reuse IDs.
        try encoder.encode(Counter(sequence:n,checksum:Self.digest(Data(String(n).utf8)))).write(to:url("sequence.json"),options:.atomic)
        let target=(record(a)?.sequence ?? 0)<=(record(b)?.sequence ?? 0) ? "A.json":"B.json"
        try envelope.write(to:url(target),options:.atomic)
        guard record(inspect(target))==r else{throw Fault.readback}
        return r
    }
}
