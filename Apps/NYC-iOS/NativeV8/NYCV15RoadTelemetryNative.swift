import Foundation
#if canImport(NYCRoadCore)
import NYCRoadCore
#endif

/// The same C ABI adapter is compiled into the iOS application and the
/// portable native regression. It copies values on the simulation owner;
/// the returned reading never carries a native pointer.
enum V15RoadTelemetryNative{
    static func profile(family:UInt32)->V15RoadTelemetryProfile?{
        var value=NYCRoadDriveProfile()
        guard nyc_road_drive_profile(family,&value) != 0,value.id==family else{return nil}
        let profile=V15RoadTelemetryProfile(family:family,mass:value.mass,
            wheelRadius:value.wheelRadius,forwardLimit:value.forwardLimit,
            reverseLimit:value.reverseLimit,steeringLimit:value.steeringLimit)
        return profile.valid ? profile:nil
    }

    static func capture(world:OpaquePointer,tick:UInt64,seconds:Double,
                        wetness:Double,reverse:Bool)->V15RoadTelemetrySample?{
        let family=nyc_world_drive_family(world)
        guard let profile=profile(family:family),
              wetness.isFinite,(0...1).contains(wetness) else{return nil}
        let stats=nyc_world_stats(world)
        let drive=nyc_world_drive_stats(world)
        let dynamics=nyc_world_drive_dynamics(world)
        guard let blocked=V15RoadContactState(rawValue:drive.blocked) else{return nil}
        var wheels=[V15RoadWheelTelemetry]()
        wheels.reserveCapacity(4)
        for index:UInt32 in 0..<4{
            let force=nyc_world_drive_wheel_force(world,index)
            wheels.append(.init(load:force.load,longitudinal:force.longitudinal,
                                lateral:force.lateral,utilization:force.utilization))
        }
        let sample=V15RoadTelemetrySample(profile:profile,tick:tick,seconds:seconds,
            x:stats.x,y:drive.groundY,z:stats.z,heading:drive.heading,speed:drive.speed,
            steering:dynamics.steering,wheelPhase:dynamics.wheel,pitch:dynamics.pitch,
            roll:dynamics.roll,heave:dynamics.heave,grip:dynamics.grip,slip:dynamics.slip,
            wetness:wetness,contacts:dynamics.contacts,blocked:blocked,reverse:reverse,
            ready:drive.ready != 0,wheels:wheels)
        return sample.valid ? sample:nil
    }
}
