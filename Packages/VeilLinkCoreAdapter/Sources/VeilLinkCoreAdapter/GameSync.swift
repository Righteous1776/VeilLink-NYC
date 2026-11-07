import Foundation

/// Game-specific schema, NOT VeilLink Wire Protocol v4 and NOT an encryption implementation.
/// An authenticated native VeilLink v4 session must process data before receive() is called.
public struct GamePosition: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let z: Double

    public init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public var isValid: Bool {
        [x, y, z].allSatisfy { $0.isFinite && abs($0) <= 200_000 }
    }
}

public enum PlayerMode: String, Codable, Sendable {
    case person, car, cyclist, helicopter
}

/// The peer identity is authenticated by the native session; never trust a JS-supplied identity.
public struct GamePlayerSnapshot: Codable, Equatable, Sendable {
    public let `protocol`: Int
    public let sequence: UInt64
    public let mode: PlayerMode
    public let position: GamePosition
    public let heading: Double
    public let speed: Double

    public init(sequence: UInt64, mode: PlayerMode, position: GamePosition, heading: Double, speed: Double) {
        self.protocol = 1
        self.sequence = sequence
        self.mode = mode
        self.position = position
        self.heading = heading
        self.speed = speed
    }

    public var isValid: Bool {
        self.protocol == 1 && sequence > 0 && position.isValid &&
        heading.isFinite && abs(heading) <= 100 &&
        speed.isFinite && abs(speed) <= 10_000
    }
}

public enum GamePacketPriority: Sendable {
    case realtime
    case reliable
}

/// Implement only as an adapter over a verified, authenticated VeilLink session.
/// Raw, unauthenticated BLE and LAN bytes must not be accepted.
public protocol AuthenticatedGameTransport: Sendable {
    func sendAuthenticated(_ payload: Data, priority: GamePacketPriority) async throws
}

public enum GameSyncError: Error, Equatable {
    case invalidSnapshot
    case payloadTooLarge
    case invalidPeerID
    case peerLimitExceeded
    case replayedOrOutOfOrder
}

public actor GameSyncSession {
    public static let maxPacketBytes = 2_048
    public static let maxPeers = 64

    private let transport: any AuthenticatedGameTransport
    private var lastSequence: [String: UInt64] = [:]

    public init(transport: any AuthenticatedGameTransport) { self.transport = transport }

    public func send(_ snapshot: GamePlayerSnapshot) async throws {
        guard snapshot.isValid else { throw GameSyncError.invalidSnapshot }
        let encoded = try JSONEncoder().encode(snapshot)
        guard encoded.count <= Self.maxPacketBytes else { throw GameSyncError.payloadTooLarge }
        try await transport.sendAuthenticated(encoded, priority: .realtime)
    }

    /// peerID MUST come from the authenticated native v4 session, never the WebView.
    public func receive(_ payload: Data, authenticatedPeerID peerID: String) throws -> GamePlayerSnapshot {
        guard !peerID.isEmpty && peerID.utf8.count <= 96 else { throw GameSyncError.invalidPeerID }
        guard payload.count <= Self.maxPacketBytes else { throw GameSyncError.payloadTooLarge }
        guard lastSequence[peerID] != nil || lastSequence.count < Self.maxPeers else { throw GameSyncError.peerLimitExceeded }
        let snapshot = try JSONDecoder().decode(GamePlayerSnapshot.self, from: payload)
        guard snapshot.isValid else { throw GameSyncError.invalidSnapshot }
        guard snapshot.sequence > (lastSequence[peerID] ?? 0) else { throw GameSyncError.replayedOrOutOfOrder }
        lastSequence[peerID] = snapshot.sequence
        return snapshot
    }

    public func disconnect(_ authenticatedPeerID: String) {
        lastSequence.removeValue(forKey: authenticatedPeerID)
    }

    public func disconnectAll() { lastSequence.removeAll() }
    public func peerCount() -> Int { lastSequence.count }
}
