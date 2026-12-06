import Foundation
import XCTest
@testable import VeilLinkCoreAdapter

final class RoomStateTests: XCTestCase {
    private let digest=String(repeating:"a",count:64)
    private func packet(room:UUID,seq:UInt64,x:Double,heading:Double=0,mode:PlayerMode = .car,speed:Double=10)throws->Data {
        try JSONEncoder().encode(GameRoomPacket(room:room,pose:GamePlayerSnapshot(sequence:seq,mode:mode,position:.init(x:x,y:0,z:0),heading:heading,speed:speed)))
    }
    func testRoomAdmissionAndReplayAcrossExpiry()throws{
        var state=GameRoomState()
        let room=GameRoomDescriptor(id:UUID(),worldDigest:digest)
        let peer=GameRoomPeer(identity:"peer",connection:UUID())
        let replacement=GameRoomPeer(identity:"peer",connection:UUID())
        XCTAssertThrowsError(try state.admit(peer,authenticatedWorldDigest:digest))
        try state.enter(room)
        XCTAssertThrowsError(try state.admit(peer,authenticatedWorldDigest:String(repeating:"b",count:64)))
        try state.admit(peer,authenticatedWorldDigest:digest)
        let first=try packet(room:room.id,seq:1,x:0)
        try state.receive(first,from:peer,now:10)
        try state.enter(room)
        XCTAssertThrowsError(try state.enter(.init(id:UUID(),worldDigest:digest)))
        try state.admit(peer,authenticatedWorldDigest:digest)
        XCTAssertThrowsError(try state.receive(first,from:peer,now:11))
        XCTAssertThrowsError(try state.admit(replacement,authenticatedWorldDigest:digest))
        XCTAssertTrue(state.snapshots(now:14).isEmpty)
        XCTAssertEqual(state.peerCount,1)
        XCTAssertThrowsError(try state.receive(first,from:peer,now:14))
        state.remove(replacement)
        XCTAssertEqual(state.peerCount,1)
        state.remove(peer)
        try state.admit(replacement,authenticatedWorldDigest:digest)
        XCTAssertThrowsError(try state.receive(first,from:peer,now:15))
        try state.receive(first,from:replacement,now:15)
        XCTAssertEqual(state.snapshots(now:15).count,1)
        state.leave()
        XCTAssertTrue(state.snapshots(now:15).isEmpty)
        XCTAssertThrowsError(try state.receive(first,from:replacement,now:16))
    }
    func testInterpolationAndDiscontinuity()throws{
        var state=GameRoomState()
        let room=GameRoomDescriptor(id:UUID(),worldDigest:digest),peer=GameRoomPeer(identity:"p",connection:UUID())
        try state.enter(room);try state.admit(peer,authenticatedWorldDigest:digest)
        try state.receive(packet(room:room.id,seq:1,x:0,heading:3.1),from:peer,now:1)
        try state.receive(packet(room:room.id,seq:2,x:10,heading:-3.1),from:peer,now:1.2)
        let pose=try XCTUnwrap(state.snapshots(now:1.25).first)
        XCTAssertEqual(pose.position.x,5,accuracy:0.00001)
        XCTAssertEqual(abs(pose.heading),Double.pi,accuracy:0.00001)
        XCTAssertEqual(state.snapshots(now:2).first?.position.x,10)
        try state.receive(packet(room:room.id,seq:3,x:1000,mode:.person),from:peer,now:2)
        XCTAssertEqual(state.snapshots(now:2).first?.position.x,1000)
        XCTAssertThrowsError(try state.receive(packet(room:room.id,seq:4,x:1001),from:peer,now:1.9))
        XCTAssertThrowsError(try state.receive(packet(room:UUID(),seq:4,x:1001),from:peer,now:2.1))
        XCTAssertThrowsError(try state.receive(packet(room:room.id,seq:4,x:1001,speed:200),from:peer,now:2.1))
        XCTAssertThrowsError(try state.receive(Data(repeating:0,count:2049),from:peer,now:2.1))
        XCTAssertEqual(state.snapshots(now:2.1).first?.position.x,1000)
    }
    func testPeerCapacity()throws{
        var state=GameRoomState()
        try state.enter(.init(id:UUID(),worldDigest:digest))
        for i in 0..<GameRoomState.maxPeers{
            try state.admit(.init(identity:String(i),connection:UUID()),authenticatedWorldDigest:digest)
        }
        XCTAssertThrowsError(try state.admit(.init(identity:"extra",connection:UUID()),authenticatedWorldDigest:digest))
        XCTAssertEqual(state.peerCount,GameRoomState.maxPeers)
    }
}
