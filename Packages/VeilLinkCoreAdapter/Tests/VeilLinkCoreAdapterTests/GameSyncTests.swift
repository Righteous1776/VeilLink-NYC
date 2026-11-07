import XCTest
import Foundation
@testable import VeilLinkCoreAdapter

actor SpyTransport: AuthenticatedGameTransport {
    private(set) var sent: [Data] = []
    func sendAuthenticated(_ payload: Data, priority: GamePacketPriority) async throws {
        sent.append(payload)
    }
    func count() -> Int { sent.count }
}

final class GameSyncTests: XCTestCase {
    func testSendAndAcceptAuthenticatedPacket() async throws {
        let transport = SpyTransport()
        let game = GameSyncSession(transport: transport)
        let packet = GamePlayerSnapshot(sequence: 1, mode: .car, position: .init(x: 10, y: 0, z: 15), heading: 1.2, speed: 3.4)
        try await game.send(packet)
        let received = try await game.receive(JSONEncoder().encode(packet), authenticatedPeerID: "trusted-peer")
        XCTAssertEqual(packet, received)
        let count = await transport.count()
        XCTAssertEqual(count, 1)
        let peers = await game.peerCount()
        XCTAssertEqual(peers, 1)
    }

    func testRejectsReplayAndMalformedCoordinates() async throws {
        let game = GameSyncSession(transport: SpyTransport())
        let packet = GamePlayerSnapshot(sequence: 5, mode: .person, position: .init(x: 0, y: 1, z: 2), heading: 0, speed: 0)
        let bytes = try JSONEncoder().encode(packet)
        _ = try await game.receive(bytes, authenticatedPeerID: "peer")
        do {
            _ = try await game.receive(bytes, authenticatedPeerID: "peer")
            XCTFail("Replay should be rejected")
        } catch let e as GameSyncError { XCTAssertEqual(e, .replayedOrOutOfOrder) }
        let invalid = GamePlayerSnapshot(sequence: 6, mode: .person, position: .init(x: .infinity, y: 0, z: 0), heading: 0, speed: 0)
        do { try await game.send(invalid); XCTFail("Invalid number should be rejected") }
        catch let e as GameSyncError { XCTAssertEqual(e, .invalidSnapshot) }
    }

    func testRejectsUnauthenticatedPeerIDAndOversizedPayload() async throws {
        let game = GameSyncSession(transport: SpyTransport())
        do { _ = try await game.receive(Data("{}".utf8), authenticatedPeerID: "") ; XCTFail() }
        catch let e as GameSyncError { XCTAssertEqual(e, .invalidPeerID) }
        do { _ = try await game.receive(Data(repeating: 0, count: 2_049), authenticatedPeerID: "valid") ; XCTFail() }
        catch let e as GameSyncError { XCTAssertEqual(e, .payloadTooLarge) }
    }
}
