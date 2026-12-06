import Foundation

// This is an application-layer contract over a trusted transport, not a
// pairing or cryptography implementation. Admission metadata must be
// supplied by the verified native transport, not by payload JSON.
public struct GameRoomDescriptor: Equatable, Sendable {
    public let id: UUID
    public let worldDigest: String
    public init(id: UUID, worldDigest: String) {
        self.id = id; self.worldDigest = worldDigest
    }
    public var isValid: Bool {
        worldDigest.utf8.count == 64 && worldDigest.allSatisfy { "0123456789abcdef".contains($0) }
    }
}
public struct GameRoomPeer: Equatable, Sendable {
    public let identity: String
    public let connection: UUID // fresh authenticated connection generation
    public init(identity: String, connection: UUID) {
        self.identity = identity; self.connection = connection
    }
    public var isValid: Bool {
        !identity.isEmpty && identity.utf8.count <= 96 &&
        !identity.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
}
public struct GameRoomPacket: Codable, Equatable, Sendable {
    public let room: UUID
    public let pose: GamePlayerSnapshot
    public init(room: UUID, pose: GamePlayerSnapshot) {
        self.room = room; self.pose = pose
    }
}
public struct GameRemotePose: Equatable, Sendable {
    public let peer: GameRoomPeer
    public let position: GamePosition
    public let mode: PlayerMode
    public let heading, speed: Double
}
public enum GameRoomError: Error, Equatable {
    case invalidRoom, incompatibleWorld, invalidPeer, peerLimit, inactive, staleConnection
    case invalidPacket, wrongRoom, replay, invalidTime
}

/// Value-only receiver, owned by a serial network executor. No renderer,
/// C++ pointer, transport key or local physics mutation crosses this boundary.
public struct GameRoomState: Sendable {
    public static let maxPeers = 8
    public static let maxPacketBytes = 2048
    public static let expiry: Double = 3
    public static let interpolationDelay: Double = 0.15
    private struct Timed: Sendable {
        let pose: GamePlayerSnapshot
        let time: Double
    }
    private struct Entry: Sendable {
        let peer: GameRoomPeer
        var previous: Timed?
        var latest: Timed?
        var sequence: UInt64 = 0
    }
    public private(set) var room: GameRoomDescriptor?
    private var entries: [String: Entry] = [:]
    public init() {}
    public var peerCount: Int { entries.count }
    public mutating func enter(_ descriptor: GameRoomDescriptor) throws {
        guard descriptor.isValid else { throw GameRoomError.invalidRoom }
        // A duplicated room notification must not clear peer watermarks.
        if room == descriptor { return }
        guard room == nil else { throw GameRoomError.invalidRoom }
        entries.removeAll(); room = descriptor
    }
    public mutating func leave() { entries.removeAll(); room = nil }
    public mutating func admit(_ peer: GameRoomPeer, authenticatedWorldDigest: String) throws {
        guard let room else { throw GameRoomError.inactive }
        guard peer.isValid else { throw GameRoomError.invalidPeer }
        guard authenticatedWorldDigest == room.worldDigest else { throw GameRoomError.incompatibleWorld }
        if let old = entries[peer.identity] {
            guard old.peer == peer else { throw GameRoomError.staleConnection }
            return // duplicate admission must not reset replay protection
        }
        guard entries.count < Self.maxPeers else { throw GameRoomError.peerLimit }
        entries[peer.identity] = Entry(peer: peer)
    }
    public mutating func remove(_ peer: GameRoomPeer) {
        if entries[peer.identity]?.peer == peer { entries.removeValue(forKey: peer.identity) }
    }
    public mutating func receive(_ data: Data, from peer: GameRoomPeer, now: Double) throws {
        guard let room else { throw GameRoomError.inactive }
        guard now.isFinite, now >= 0 else { throw GameRoomError.invalidTime }
        guard var entry = entries[peer.identity], entry.peer == peer else { throw GameRoomError.staleConnection }
        guard !data.isEmpty, data.count <= Self.maxPacketBytes,
              let packet = try? JSONDecoder().decode(GameRoomPacket.self, from: data),
              packet.pose.isValid, abs(packet.pose.speed) <= 150 else { throw GameRoomError.invalidPacket }
        guard packet.room == room.id else { throw GameRoomError.wrongRoom }
        guard packet.pose.sequence > entry.sequence else { throw GameRoomError.replay }
        if let latest = entry.latest, now < latest.time { throw GameRoomError.invalidTime }
        entry.previous = entry.latest; entry.latest = Timed(pose: packet.pose, time: now)
        entry.sequence = packet.pose.sequence
        entries[peer.identity] = entry
    }
    // Expired presentation disappears without deleting connection replay
    // watermarks. Only a verified disconnect removes a peer admission.
    public func snapshots(now: Double) -> [GameRemotePose] {
        guard room != nil, now.isFinite, now >= 0 else { return [] }
        return entries.keys.sorted().compactMap { key in
            guard let entry = entries[key], let b = entry.latest,
                  now >= b.time, now - b.time <= Self.expiry else { return nil }
            let a = entry.previous ?? b
            let interval = b.time - a.time
            let jump = hypot(hypot(b.pose.position.x-a.pose.position.x,b.pose.position.z-a.pose.position.z),b.pose.position.y-a.pose.position.y)
            // Discontinuities and mode changes snap. Never extrapolate
            // unbounded motion or bridge two different mobility domains.
            let t = interval > 0 && interval <= 1 && a.pose.mode == b.pose.mode && jump <= 150
                ? max(0,min(1,(now-Self.interpolationDelay-a.time)/interval)) : 1
            func mix(_ x: Double,_ y: Double) -> Double { x+(y-x)*t }
            let delta = atan2(sin(b.pose.heading-a.pose.heading),cos(b.pose.heading-a.pose.heading))
            let angle = a.pose.heading+delta*t
            return GameRemotePose(peer:entry.peer,position:.init(x:mix(a.pose.position.x,b.pose.position.x),
                y:mix(a.pose.position.y,b.pose.position.y),z:mix(a.pose.position.z,b.pose.position.z)),
                mode:b.pose.mode,heading:atan2(sin(angle),cos(angle)),speed:mix(a.pose.speed,b.pose.speed))
        }
    }
}
