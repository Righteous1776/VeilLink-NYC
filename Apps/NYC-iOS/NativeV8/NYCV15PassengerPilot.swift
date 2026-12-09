import Foundation

/// Copy-only UI evidence, not an input or traffic ownership handle.
struct V15PassengerViewState:Equatable{
    enum Phase:String{
        case disabled,searching,available,riding,exitReady,waiting,failed
    }
    let phase:Phase
    let bus:UInt32?
    let seat:Int?
    let originLane:Int?
    let destinationLane:Int?
    let speed:Double
    let atDestination:Bool
    let notice:String?
    let rideEvidence:V15JourneyPassengerEvidence?

    static let disabled=Self(phase:.disabled,bus:nil,seat:nil,originLane:nil,
                             destinationLane:nil,speed:0,atDestination:false,notice:nil)
    static let searching=Self(phase:.searching,bus:nil,seat:nil,originLane:nil,
                              destinationLane:nil,speed:0,atDestination:false,notice:nil)

    var enabled:Bool{phase != .disabled}
    var aboard:Bool{seat != nil}
    var canInteract:Bool{phase == .available || phase == .exitReady}

    init(phase:Phase,bus:UInt32?,seat:Int?,originLane:Int?,destinationLane:Int?,
         speed:Double,atDestination:Bool,notice:String?,rideEvidence:V15JourneyPassengerEvidence?=nil){
        self.phase=phase
        self.bus=bus
        self.seat=seat
        self.originLane=originLane
        self.destinationLane=destinationLane
        self.speed=speed
        self.atDestination=atDestination
        self.notice=notice
        self.rideEvidence=rideEvidence
    }
}

/// Opt-in pilot. All mutations occur on the existing simulation owner.
/// Physical attachment and traffic ownership must commit together.
/// An invalid or missing follow snapshot never teleports the player.
final class V15PassengerPilot{
    static let argument="--nyc-v15-passenger-pilot"
    static var enabled:Bool{
        V12RuntimeComposition.candidateEnabled && ProcessInfo.processInfo.arguments.contains(argument)
    }

    private(set) var token:UInt64?
    private(set) var state:V15PassengerViewState = .searching
    private(set) var holdTraffic=false
    private(set) var fatalReason:String?
    private var notice:String?
    private var lastExit:V15JourneyPassengerEvidence?

    var occupied:Bool{token != nil}

    private func makeState(_ phase:V15PassengerViewState.Phase,pose:NYCTransitPassengerPose)->V15PassengerViewState{
        .init(phase:phase,bus:pose.actor,seat:Int(pose.seat),originLane:Int(pose.originLane),
              destinationLane:Int(pose.destinationLane),speed:pose.speed,
              atDestination:pose.atDestination != 0,notice:notice,
              rideEvidence:phase == .riding || phase == .exitReady ?
                .init(kind:.attached,token:pose.token,bus:pose.actor,
                      originLane:Int(pose.originLane),destinationLane:Int(pose.destinationLane),
                      atDestination:pose.atDestination != 0):nil)
    }

    private func clearState(){
        token=nil
        holdTraffic=false
        state = .searching
    }

    private func fail(_ reason:String){
        fatalReason=reason
        holdTraffic=true
        let previous=state
        state = .init(phase:.failed,bus:previous.bus,seat:previous.seat,
                      originLane:previous.originLane,destinationLane:previous.destinationLane,
                      speed:0,atDestination:previous.atDestination,notice:reason)
    }

    /// Called with the latest copied traffic state before accepting movement.
    func refresh(world:OpaquePointer,actors:V12ActorSimulation?,walking:Bool,outdoors:Bool){
        guard fatalReason==nil else{return}
        if let token{
            guard let actors,let pose=actors.currentPlayerPassenger(token:token),
                  nyc_world_passenger_token(world)==token else{
                fail("Passenger ownership lost")
                return
            }
            var value=pose
            let result=nyc_world_passenger_follow(world,&value,1)
            if result==NYC_DRIVE_CLEAR{
                if holdTraffic{notice=nil}
                holdTraffic=false
                let open=actors.playerPassengerExit(token:token,apply:false) != nil
                state=makeState(open ? .exitReady:.riding,pose:pose)
            }else if result==NYC_DRIVE_WAITING || result==NYC_DRIVE_NO_GROUND{
                // Keep the support alive and stop actor progression while
                // the existing stream scheduler acquires contact data.
                holdTraffic=true
                notice="Waiting for cabin ground data"
                state=makeState(.waiting,pose:pose)
            }else{
                fail("Passenger follow rejected")
            }
            return
        }
        guard nyc_world_passenger_token(world)==0 else{
            fail("Unexpected world passenger token")
            return
        }
        holdTraffic=false
        let p=nyc_world_stats(world)
        let walk=nyc_world_walk_stats(world)
        guard walking,outdoors,walk.ready != 0,walk.speed<=1.5,
              let candidate=actors?.playerBoardCandidate(x:p.x,z:p.z) else{
            state = .init(phase:.searching,bus:nil,seat:nil,originLane:nil,
                          destinationLane:nil,speed:0,atDestination:false,notice:notice,rideEvidence:lastExit)
            return
        }
        state = .init(phase:.available,bus:candidate.id,seat:nil,originLane:candidate.originLane,
                      destinationLane:candidate.destinationLane,speed:0,atDestination:false,notice:notice,rideEvidence:lastExit)
    }

    /// The model has already claimed the input generation. No async work or
    /// actor step occurs between probe, world commit and lease release.
    @discardableResult
    func interact(world:OpaquePointer,actors:V12ActorSimulation?,walking:Bool,outdoors:Bool)->Bool{
        guard fatalReason==nil,walking,outdoors,let actors else{return false}
        notice=nil
        if let token{
            guard !holdTraffic,let pose=actors.playerPassengerExit(token:token,apply:false) else{
                notice="Wait for the bus to stop and open its doors"
                refresh(world:world,actors:actors,walking:walking,outdoors:outdoors)
                return false
            }
            var value=pose
            var waiting=false
            for point in actors.passengerExitCandidates(pose){
                let status=nyc_world_passenger_exit(world,&value,point.x,point.y,0)
                if status==NYC_DRIVE_WAITING{waiting=true}
                guard status==NYC_DRIVE_CLEAR else{continue}
                guard nyc_world_passenger_exit(world,&value,point.x,point.y,1)==NYC_DRIVE_CLEAR else{
                    fail("Passenger exit commit mismatch")
                    return false
                }
                guard actors.playerPassengerExit(token:token,apply:true) != nil else{
                    fail("Passenger traffic release mismatch")
                    return false
                }
                // Both the world exit and traffic release have committed.
                lastExit = .init(kind:.exited,token:pose.token,bus:pose.actor,
                                 originLane:Int(pose.originLane),destinationLane:Int(pose.destinationLane),
                                 atDestination:pose.atDestination != 0)
                clearState()
                notice="Passenger left at an admitted sidewalk"
                refresh(world:world,actors:actors,walking:walking,outdoors:outdoors)
                return true
            }
            notice=waiting ? "Exit waiting for streamed collision":"No clear sidewalk exit"
            state=makeState(.exitReady,pose:pose)
            return false
        }
        let p=nyc_world_stats(world),walk=nyc_world_walk_stats(world)
        guard walk.ready != 0,walk.speed<=1.5,
              let candidate=actors.playerBoardCandidate(x:p.x,z:p.z),
              let lease=actors.leasePlayerPassenger(candidate:candidate,x:p.x,z:p.z) else{
            notice="No stopped service with an available cabin slot"
            refresh(world:world,actors:actors,walking:walking,outdoors:outdoors)
            return false
        }
        var pose=lease
        let probe=nyc_world_passenger_attach(world,&pose,0)
        guard probe==NYC_DRIVE_CLEAR else{
            if !actors.abortPlayerPassenger(lease){
                fail("Passenger boarding rollback mismatch")
                return false
            }
            notice=probe==NYC_DRIVE_WAITING ? "Cabin data not ready":"Boarding path blocked"
            refresh(world:world,actors:actors,walking:walking,outdoors:outdoors)
            return false
        }
        guard nyc_world_passenger_attach(world,&pose,1)==NYC_DRIVE_CLEAR else{
            _=actors.abortPlayerPassenger(lease)
            fail("Passenger attach commit mismatch")
            return false
        }
        lastExit=nil
        token=lease.token
        state=makeState(.riding,pose:lease)
        refresh(world:world,actors:actors,walking:walking,outdoors:outdoors)
        return true
    }
}
