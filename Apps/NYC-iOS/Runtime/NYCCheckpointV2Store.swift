import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Single writer: one actor instance for the application lifetime. A04 must
/// disable the v1 writer before activating this store. No wall-clock ordering.
actor NYCCheckpointV2Store {
    struct World: Codable, Equatable {
        let worldSchema: String
        let worldAssetHash: String
        let engineVersion: String
        var valid: Bool {
            !worldSchema.isEmpty && worldSchema.utf8.count <= 64 &&
            worldAssetHash.utf8.count == 64 && worldAssetHash.allSatisfy { "0123456789abcdef".contains($0) } &&
            !engineVersion.isEmpty && engineVersion.utf8.count <= 64
        }
    }
    struct Snapshot: Codable {
        let sessionID: UUID
        let snapshotTick: UInt64
        let capturedFrameID: UInt64
        let wallTime: Double
        let activeMode: String
        let entities: [String: NYCPlayerCheckpoint.Entity]
        let cameraPreset: String?
        let timeOfDay: String?
        let simulationSeed: UInt64?
        let simulationClock: Double?
        // Optional features remain nil until the world adapter supports them.
        var valid: Bool {
            let modes: Set<String> = ["person","car","cyclist","helicopter"]
            let cameras: Set<String> = ["chase","action","pov","centralPark","fifthAve","timesSquare","chryslerGCT","observatory","bryantPark","waterfront","drone"]
            return modes.contains(activeMode) && Set(entities.keys) == modes &&
                entities.values.allSatisfy { $0.valid && abs($0.x) <= 100_000 && abs($0.z) <= 100_000 && abs($0.y) <= 10_000 } &&
                wallTime.isFinite && cameraPreset.map(cameras.contains) != false &&
                timeOfDay.map { ["golden","midday","twilight","midnight"].contains($0) } != false &&
                simulationClock.map { $0.isFinite && $0 >= 0 } != false
        }
    }
    struct Record: Codable {
        let schemaVersion: Int
        let world: World
        let nativeSequence: UInt64
        let snapshot: Snapshot
        let migrationSource: String?
    }
    private struct Envelope: Codable {
        let schemaVersion: Int
        let payload: Data
        let checksum: String
    }
    private struct Counter: Codable { let sequence: UInt64; let checksum: String }
    enum StoreError: Error { case invalid, protectedSlot, invalidCounter, sequenceExhausted, readbackFailed, oversized }
    private enum Slot { case missing, invalid, protected, valid(Record) }
    private let folder: URL
    private let world: World
    private let digest: @Sendable (Data) throws -> String
    private let fm = FileManager.default
    private let maxBytes = 65_536
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    init(folder: URL, world: World, digest: @escaping @Sendable (Data) throws -> String) {
        self.folder=folder; self.world=world; self.digest=digest
        encoder.outputFormatting=[.sortedKeys]
    }
    #if canImport(CryptoKit)
    init(folder: URL, world: World) {
        self.folder=folder; self.world=world
        digest = { SHA256.hash(data:$0).map { String(format:"%02x",$0) }.joined() }
        encoder.outputFormatting=[.sortedKeys]
    }
    #endif
    private func read(_ url: URL, max: Int) throws -> Data {
        let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? -1
        guard size >= 0, size <= max else { throw StoreError.oversized }
        let data=try Data(contentsOf:url); guard data.count <= max else { throw StoreError.oversized }
        return data
    }
    private func url(_ name:String)->URL { folder.appendingPathComponent(name) }
    private func inspect(_ name:String)->Slot {
        let path=url(name)
        guard fm.fileExists(atPath:path.path) else { return .missing }
        do {
            let data=try read(path,max:maxBytes)
            // Preserve unknown future schemas rather than replacing them.
            if let header=try JSONSerialization.jsonObject(with:data) as? [String:Any],
               let version=header["schemaVersion"] as? Int, version > 2 { return .protected }
            let e=try decoder.decode(Envelope.self,from:data)
            guard e.schemaVersion==2,try digest(e.payload)==e.checksum else { return .invalid }
            let r=try decoder.decode(Record.self,from:e.payload)
            guard r.schemaVersion==2 else { return .protected }
            guard r.world==world else { return .protected }
            guard r.nativeSequence>0, r.snapshot.valid,
                  (r.migrationSource != nil || (r.snapshot.snapshotTick>0 && r.snapshot.capturedFrameID>0)) else { return .invalid }
            return .valid(r)
        } catch { return .invalid }
    }
    private func records(_ slots:[Slot])->[Record] {
        slots.compactMap { if case .valid(let r)=$0 { return r };return nil }
    }
    func load()->Record? {
        guard world.valid else{return nil}
        return records([inspect("A.json"),inspect("B.json")]).max(by:{$0.nativeSequence<$1.nativeSequence})
    }
    private func reserve(_ maxValid:UInt64, hasSlots:Bool)throws->UInt64 {
        let path=url("sequence.json")
        var high=maxValid
        if fm.fileExists(atPath:path.path){
            let counter=try decoder.decode(Counter.self,from:read(path,max:1024))
            guard try digest(Data(String(counter.sequence).utf8))==counter.checksum,
                  counter.sequence>=maxValid else {throw StoreError.invalidCounter}
            high=counter.sequence
        }else if hasSlots {
            // A surviving older slot cannot prove the highest reserved number:
            // a newer write could have failed or been lost. Keep reads usable
            // but refuse new writes when the durable watermark is missing.
            throw StoreError.invalidCounter
        }
        guard high<UInt64.max else{throw StoreError.sequenceExhausted}
        let n=high+1
        let counter=Counter(sequence:n,checksum:try digest(Data(String(n).utf8)))
        // Reserve first, so a failed/interrupted slot write may leave a gap,
        // but cannot reuse the same native sequence on restart.
        try encoder.encode(counter).write(to:path,options:.atomic)
        return n
    }
    private func preserveInvalid(_ name:String)throws {
        let path=url(name)
        let quarantine=url("quarantine-"+name)
        // One bounded quarantine per slot. Do not silently destroy a previous
        // quarantine or copy arbitrarily large corrupt data.
        guard !fm.fileExists(atPath:quarantine.path) else {throw StoreError.protectedSlot}
        let bytes=try read(path,max:maxBytes)
        try bytes.write(to:quarantine,options:.atomic)
    }
    private func commit(_ snapshot:Snapshot,migration:String?)throws->Record {
        guard world.valid,snapshot.valid,
              migration != nil || (snapshot.snapshotTick>0 && snapshot.capturedFrameID>0) else {throw StoreError.invalid}
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        let a=inspect("A.json"), b=inspect("B.json")
        let existing=records([a,b])
        let target:String
        switch(a,b){
        case (.protected,.protected):throw StoreError.protectedSlot
        case (.missing,_):target="A.json"
        case (_,.missing):target="B.json"
        case (.protected,.invalid),(.protected,.valid):target="B.json"
        case (.invalid,.protected),(.valid,.protected):target="A.json"
        case (.invalid,_):target="A.json"
        case (_,.invalid):target="B.json"
        case (.valid(let x),.valid(let y)):target=x.nativeSequence<=y.nativeSequence ? "A.json":"B.json"
        }
        // Never overwrite the only valid record when the other slot is
        // protected. A new world needs a distinct approved storage location.
        if (target=="A.json" && {if case .valid=a{return true};return false}() &&
            {if case .protected=b{return true};return false}()) ||
           (target=="B.json" && {if case .valid=b{return true};return false}() &&
            {if case .protected=a{return true};return false}()){throw StoreError.protectedSlot}
        let hasSlots=fm.fileExists(atPath:url("A.json").path)||fm.fileExists(atPath:url("B.json").path)
        let n=try reserve(existing.map(\.nativeSequence).max() ?? 0,hasSlots:hasSlots)
        if case .invalid=inspect(target){try preserveInvalid(target)}
        let r=Record(schemaVersion:2,world:world,nativeSequence:n,snapshot:snapshot,migrationSource:migration)
        let payload=try encoder.encode(r)
        let encoded=try encoder.encode(Envelope(schemaVersion:2,payload:payload,checksum:try digest(payload)))
        guard encoded.count<=maxBytes else{throw StoreError.oversized}
        try encoded.write(to:url(target),options:.atomic)
        guard case .valid(let back)=inspect(target),back.nativeSequence==n else{throw StoreError.readbackFailed}
        return back
    }
    func save(_ snapshot:Snapshot)throws->Record {try commit(snapshot,migration:nil)}
    /// Deterministic migration: native v1 first, then explicitly supplied legacy
    /// localStorage. Existing valid v2 always wins. Migrated state cannot serve
    /// as a fresh frame-bound proof until an actual healthy v2 snapshot is saved.
    func migrateV1(native:Data?,legacy:Data?,sessionID:UUID)throws->Record? {
        if let current=load(){return current}
        for (source,bytes) in [("native-v1",native),("localStorage-v1",legacy)] {
            guard let bytes=bytes,bytes.count<=8192,
                  let old=try? decoder.decode(NYCPlayerCheckpoint.self,from:bytes),old.valid else{continue}
            let snapshot=Snapshot(sessionID:sessionID,snapshotTick:0,capturedFrameID:0,wallTime:old.savedAt,
                activeMode:old.activeMode,entities:old.entities,cameraPreset:nil,timeOfDay:nil,simulationSeed:nil,simulationClock:nil)
            if snapshot.valid{return try commit(snapshot,migration:source)}
        }
        return nil
    }
}
