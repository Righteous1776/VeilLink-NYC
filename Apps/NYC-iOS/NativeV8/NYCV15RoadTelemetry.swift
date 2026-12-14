import Foundation

/// Copy-only road instrumentation. Values originate with the native
/// simulation owner, not estimated from screen pixels or input gestures.
struct V15RoadTelemetryProfile:Equatable {
    let family:UInt32
    let mass,wheelRadius,forwardLimit,reverseLimit,steeringLimit:Double
    var valid:Bool {
        family<=5 && [mass,wheelRadius,forwardLimit,reverseLimit,steeringLimit].allSatisfy{$0.isFinite && $0>0}
        && mass<=10_000 && wheelRadius<=2 && forwardLimit<=100 && reverseLimit<=20 && steeringLimit<=0.65
    }
    var label:String{
        switch family{
        case 0:return "Sedan"
        case 1:return "Electric GT"
        case 2:return "Muscle"
        case 3:return "Supercar"
        case 4:return "Formula"
        case 5:return "Electric pickup"
        default:return "Unavailable"
        }
    }
    var chinese:String{
        switch family{
        case 0:return "轿车"
        case 1:return "电动 GT"
        case 2:return "肌肉车"
        case 3:return "超级跑车"
        case 4:return "方程式"
        case 5:return "电动皮卡"
        default:return "不可用"
        }
    }
}

struct V15RoadWheelTelemetry:Equatable{
    // Native load, longitudinal and lateral force divided by vehicle mass.
    // Load is in m/s², not a normalized 0...1 axle fraction.
    let load,longitudinal,lateral,utilization:Double
    var valid:Bool{
        [load,longitudinal,lateral,utilization].allSatisfy(\.isFinite)
        && (0...20).contains(load) && abs(longitudinal)<=100 && abs(lateral)<=100
        && utilization>=0 && utilization<=1.00001
    }
    var forceUse:Double{min(1,max(0,utilization))}
}

enum V15RoadContactState:UInt32,Equatable{
    case clear=0,streaming=1,collision=2,missingGround=3
}

struct V15RoadTelemetrySample:Equatable{
    let profile:V15RoadTelemetryProfile
    let tick:UInt64
    let seconds,x,y,z,heading,speed:Double
    let steering,wheelPhase,pitch,roll,heave,grip,slip,wetness:Double
    let contacts:UInt32
    let blocked:V15RoadContactState
    let reverse:Bool
    let ready:Bool
    /// Native order: front -X, front +X, rear -X, rear +X.
    let wheels:[V15RoadWheelTelemetry]

    var valid:Bool{
        guard profile.valid,seconds.isFinite,seconds>=0,
              [x,y,z,heading,speed,steering,wheelPhase,pitch,roll,heave,grip,slip,wetness].allSatisfy(\.isFinite),
              abs(x)<=1e7,abs(z)<=1e7,abs(y)<=1e4,abs(heading)<=Double.pi+0.001,
              speed>=(-profile.reverseLimit-0.001),speed<=profile.forwardLimit+0.001,
              abs(steering)<=profile.steeringLimit+0.001,abs(wheelPhase)<=Double.pi+0.001,
              abs(pitch)<=0.201,abs(roll)<=0.221,abs(heave)<=0.141,
              grip>=0,grip<=4,slip>=0,slip<=1.00001,(0...1).contains(wetness),
              contacts & ~UInt32(15)==0,wheels.count==4,wheels.allSatisfy(\.valid)
        else{return false}
        return true
    }
    var absoluteSpeed:Double{abs(speed)}
    var speedKPH:Double{absoluteSpeed*3.6}
    var speedMPH:Double{absoluteSpeed*2.2369362920544}
    var selectedLimit:Double{reverse ? profile.reverseLimit:profile.forwardLimit}
    var speedFraction:Double{min(1,absoluteSpeed/selectedLimit)}
    var steeringDegrees:Double{steering*180/Double.pi}
    var pitchDegrees:Double{pitch*180/Double.pi}
    var rollDegrees:Double{roll*180/Double.pi}
    var contactCount:Int{contacts.nonzeroBitCount}
    var fullContact:Bool{contacts==15 && ready}
    func touching(_ index:Int)->Bool{
        (0..<4).contains(index) && (contacts & (1<<UInt32(index))) != 0
    }
    /// Forces are normalized by mass in the C ABI. Preserve sign.
    var longitudinalAcceleration:Double{wheels.reduce(0){$0+$1.longitudinal}}
    var lateralAcceleration:Double{wheels.reduce(0){$0+$1.lateral}}
    var totalLoad:Double{wheels.reduce(0){$0+$1.load}}
    var maxUtilization:Double{wheels.map(\.forceUse).max() ?? 0}
    func loadShare(_ index:Int)->Double?{
        guard wheels.indices.contains(index),totalLoad>0.00001 else{return nil}
        return wheels[index].load/totalLoad
    }
    var normalForce:Double{totalLoad*profile.mass}
    var longitudinalForce:Double{longitudinalAcceleration*profile.mass}
    var lateralForce:Double{lateralAcceleration*profile.mass}
}

struct V15RoadTrip:Equatable{
    private(set) var distance=0.0
    private(set) var driveSeconds=0.0
    private(set) var stoppedSeconds=0.0
    private(set) var reverseDistance=0.0
    private(set) var maximumSpeed=0.0
    private(set) var acceptedSegments=0
    private(set) var discontinuities=0
    private(set) var slipSeconds=0.0
    private(set) var blockedSeconds=0.0
    var movingSeconds:Double{max(0,driveSeconds-stoppedSeconds)}
    var averageMovingSpeed:Double?{
        movingSeconds>0 ? distance/movingSeconds:nil
    }
    mutating func markDiscontinuity(){discontinuities+=1}
    mutating func append(distance:Double,seconds:Double,sample:V15RoadTelemetrySample){
        self.distance+=distance
        driveSeconds+=seconds
        maximumSpeed=max(maximumSpeed,sample.absoluteSpeed)
        if sample.absoluteSpeed<0.10{stoppedSeconds+=seconds}
        if sample.speed<(-0.01){reverseDistance+=distance}
        if sample.slip>0.10{slipSeconds+=seconds}
        if sample.blocked != .clear{blockedSeconds+=seconds}
        acceptedSegments+=1
    }
}

struct V15RoadTelemetryReading:Equatable{
    let sample:V15RoadTelemetrySample
    let trip:V15RoadTrip
    let measuredAcceleration:Double?
    let segmentAccepted:Bool
    let session:UInt64
}

/// The trip is local to the current active vehicle session. No save schema
/// changes. No distance is attributed across mode transitions, teleports,
/// missing coverage, stale ticks or a checkpoint replacement.
struct V15RoadTripAccumulator{
    private var last:V15RoadTelemetrySample?
    private var trip=V15RoadTrip()
    private(set) var session:UInt64=0
    private(set) var reading:V15RoadTelemetryReading?

    mutating func clear(){
        if last != nil || reading != nil{
            if session<UInt64.max{session+=1}
            last=nil
            trip=V15RoadTrip()
            reading=nil
        }
    }
    @discardableResult
    mutating func observe(_ sample:V15RoadTelemetrySample?)->V15RoadTelemetryReading?{
        guard let sample,sample.valid else{
            clear()
            return nil
        }
        if let previous=last,previous.profile != sample.profile{
            clear()
        }
        guard let previous=last else{
            last=sample
            let result=V15RoadTelemetryReading(sample:sample,trip:trip,measuredAcceleration:nil,
                segmentAccepted:false,session:session)
            reading=result
            return result
        }
        guard sample.tick>=previous.tick,sample.seconds>=previous.seconds else{
            return nil
        }
        if sample.tick==previous.tick || sample.seconds==previous.seconds{
            // Same native step can be presented repeatedly; never integrate
            // distance or time twice or replace its original anchor.
            return reading
        }
        let dt=sample.seconds-previous.seconds
        let dx=sample.x-previous.x
        let dz=sample.z-previous.z
        let dy=sample.y-previous.y
        let distance=hypot(hypot(dx,dz),dy)
        let maxMotion=max(previous.absoluteSpeed,sample.absoluteSpeed)*dt+0.6
        let maxProfile=max(sample.profile.forwardLimit,sample.profile.reverseLimit)*dt+0.6
        let continuous=dt>0 && dt<=0.5 && sample.tick-previous.tick<=30 &&
            distance.isFinite && distance<=min(maxMotion,maxProfile) &&
            previous.ready && sample.ready &&
            previous.blocked != .streaming && previous.blocked != .missingGround &&
            sample.blocked != .streaming && sample.blocked != .missingGround
        var acceleration:Double?
        if continuous{
            let measured=(sample.speed-previous.speed)/dt
            if measured.isFinite && abs(measured)<=100{acceleration=measured}
            trip.append(distance:distance,seconds:dt,sample:sample)
        }else{
            trip.markDiscontinuity()
        }
        last=sample
        let result=V15RoadTelemetryReading(sample:sample,trip:trip,measuredAcceleration:acceleration,
            segmentAccepted:continuous,session:session)
        reading=result
        return result
    }
}

struct V15RoadTelemetryReceipt:Equatable{
    let epoch,frame:UInt64
    let observedAt:Double
    let reading:V15RoadTelemetryReading?
}

/// Main UI lane: only qualified GPU completion can publish this state.
/// A newer nil receipt clears the previous car; a stale receipt cannot
/// restore the old vehicle after a mode or epoch transition.
struct V15RoadTelemetryGate{
    private(set) var receipt:V15RoadTelemetryReceipt?
    private var epoch:UInt64?
    private var frame:UInt64=0
    private var timestamp:Double=0

    @discardableResult
    mutating func accept(_ next:V15RoadTelemetryReceipt,currentEpoch:UInt64)->Bool{
        guard next.epoch==currentEpoch,next.frame>0,next.observedAt.isFinite,next.observedAt>=0,
              next.reading?.sample.valid != false else{return false}
        if let epoch{
            guard next.epoch>=epoch else{return false}
            if next.epoch==epoch{
                guard next.frame>frame,next.observedAt>=timestamp else{return false}
                if let old=receipt?.reading,let new=next.reading,old.session==new.session{
                    guard new.sample.tick>=old.sample.tick else{return false}
                }
            }
        }
        epoch=next.epoch
        frame=next.frame
        timestamp=next.observedAt
        receipt=next
        return true
    }
    func visible(now:Double,currentEpoch:UInt64,family:UInt32?,eligible:Bool,
                 timeout:Double=1.5)->V15RoadTelemetryReading?{
        guard eligible,let receipt,receipt.epoch==currentEpoch,
              now.isFinite,timeout.isFinite,timeout>0,now>=receipt.observedAt,
              now-receipt.observedAt<=timeout,
              let reading=receipt.reading,family==reading.sample.profile.family else{return nil}
        return reading
    }
}
