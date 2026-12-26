import NYCRoadCore

private func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError(message) }
}

private func run() throws {
    let lanes = [
        NYCLane(x: -150, z: 10, dx: 1, dz: 0, length: 300),
        NYCLane(x: -150, z: 40, dx: 1, dz: 0, length: 300),
    ]
    guard let traffic = lanes.withUnsafeBufferPointer({
        nyc_traffic_create($0.baseAddress, UInt32($0.count))
    }) else { fatalError("native traffic fixture creation") }
    defer { nyc_traffic_destroy(traffic) }

    var meta = NYCTrafficCheckpointMeta(tick: 0, turns: 0, cursor: 0, nextID: 3, junctionCursor: 0, target: 0)
    let cars = [
        NYCTrafficCheckpointCar(slot: 0, id: 1, lane: 0, terminalTicks: 0, link: -1, s: 100, speed: 0, progress: 0),
        NYCTrafficCheckpointCar(slot: 1, id: 2, lane: 1, terminalTicks: 0, link: -1, s: 100, speed: 0, progress: 0),
    ]
    check(cars.withUnsafeBufferPointer {
        nyc_traffic_restore(traffic, &meta, $0.baseAddress, UInt32($0.count)) != 0
    }, "restore two native car identities")
    let pedestrians = try V12PedestrianSimulation(rows: [
        [-50, 10, 0, 10, 2, 1], [0, 10, 120, 10, 1, 2], [120, 10, 0, 10, 1, 1],
        [-50, 40, 0, 40, 2, 4], [0, 40, 120, 40, 1, 5], [120, 40, 0, 40, 1, 4],
    ])
    func checkpoint(secondProgress: Double) -> V12PedestrianCheckpoint {
        .init(people: [
            .init(id: 1, route: 0, s: 50, speed: 0, distance: 50, visits: 1, deferred: 0),
            .init(id: 8, route: 3, s: secondProgress, speed: 0, distance: secondProgress, visits: 1, deferred: 0),
        ], nextID: 9, tick: 4)
    }
    let initial = checkpoint(secondProgress: 0)
    check(pedestrians.restore(initial), "restore occupied crossing entry")
    check(nyc_traffic_try_crossing(traffic, 70, 10, 70, 18) != 0, "seed a previous native lease")
    let rejected = V15ActorCrossings.renew(traffic: traffic, pedestrians: pedestrians)
    check(!rejected.accepted && pedestrians.capture() == initial &&
          nyc_traffic_stats(traffic).tick == 0 && nyc_traffic_crossing_count(traffic) == 1,
          "late conflict preserves both populations and previous lease set")
    check(nyc_traffic_try_crossing(traffic, 70, 10, 70, 18) != 0 &&
          nyc_traffic_crossing_count(traffic) == 1, "exact prior corridor still deduplicates")

    let progressed = checkpoint(secondProgress: 25)
    check(pedestrians.restore(progressed), "restore a traversed prefix")
    let blockedSuffix = [
        cars[0],
        NYCTrafficCheckpointCar(slot: 1, id: 2, lane: 1, terminalTicks: 0, link: -1, s: 135, speed: 0, progress: 0),
    ]
    check(blockedSuffix.withUnsafeBufferPointer {
        nyc_traffic_restore(traffic, &meta, $0.baseAddress, UInt32($0.count)) != 0
    }, "restore second car inside the remaining corridor")
    for _ in 0..<8 {
        let held = V15ActorCrossings.renew(traffic: traffic, pedestrians: pedestrians)
        check(!held.accepted && held.corrected == 0 && !held.shortened,
              "a blocked suffix cannot commit even a valid correction for another actor")
        check(pedestrians.capture() == progressed && pedestrians.crossingCount == 2,
              "repeated rejection leaves both actors at their exact crossing progress")
        check(nyc_traffic_stats(traffic).tick == meta.tick &&
              nyc_traffic_crossing_count(traffic) == 1 &&
              nyc_traffic_try_crossing(traffic, 70, 10, 70, 18) != 0 &&
              nyc_traffic_crossing_count(traffic) == 1,
              "repeated rejection holds the native tick and exact previously leased corridor")
    }
    // Supply an authoritative traffic state with the same car outside the
    // remaining corridor. No actor or traffic tick ran during the conflict.
    check(cars.withUnsafeBufferPointer {
        nyc_traffic_restore(traffic, &meta, $0.baseAddress, UInt32($0.count)) != 0
    }, "restore the same car behind the traversed prefix")

    var occupied = NYCDynamicCircle(x: 0, z: 10, radius: 2)
    check(nyc_traffic_set_obstacles(traffic, &occupied, 1) != 0, "parked circle at exit")
    let parked = V15ActorCrossings.renew(traffic: traffic, pedestrians: pedestrians)
    check(parked.accepted && parked.shortened && parked.corrected == 0 &&
          pedestrians.capture() == progressed && nyc_traffic_crossing_count(traffic) == 2,
          "occupied endpoint retains its actor and suffix lease")

    check(nyc_traffic_set_obstacles(traffic, nil, 0) != 0, "remove parked circle")
    let mixed = V15ActorCrossings.renew(traffic: traffic, pedestrians: pedestrians)
    let recovered = pedestrians.capture()
    check(mixed.accepted && mixed.shortened && mixed.corrected == 1 &&
          recovered.people[0].id == 1 && recovered.people[0].route == 1 &&
          recovered.people[1] == progressed.people[1] && recovered.tick == progressed.tick &&
          nyc_traffic_crossing_count(traffic) == 1, "same-position exit plus native suffix commit")
    check(pedestrians.poses[0].x == 0 && pedestrians.poses[0].z == 10, "exact endpoint retained")
    let fullRoute = V12PedestrianRoute(ax: -50, az: 40, bx: 0, bz: 40,
        length: 50, spawnable: false, crossing: true, links: [4])
    check(!V15ActorCrossings.enter(traffic: traffic, route: fullRoute), "new entry cannot inherit suffix")

    var poses = Array(repeating: NYCTrafficPose(), count: Int(NYC_TRAFFIC_CAPACITY))
    var observedYield = false
    var resumed = false
    for _ in 0..<450 {
        check(V15ActorCrossings.renew(traffic: traffic, pedestrians: pedestrians).accepted,
              "recovered traffic and pedestrians continue sharing the native lease")
        pedestrians.advance(x: 0, z: 25, dt: 0.1, target: 2, reserveCrossing: {
            V15ActorCrossings.enter(traffic: traffic, route: $0)
        })
        nyc_traffic_step(traffic, 0, 25, 0.1)
        let count = poses.withUnsafeMutableBufferPointer {
            nyc_traffic_copy(traffic, $0.baseAddress, UInt32($0.count))
        }
        check(count == 2 && Set(poses.prefix(Int(count)).map(\.id)) == [1, 2],
              "native traffic identities retained")
        check(Set(pedestrians.poses.map(\.id)) == [1, 8], "pedestrian identities retained")
        let trailingCar = poses.first { $0.id == 2 }!
        if pedestrians.crossingCount > 0 {
            let lead = pedestrians.poses.first { $0.id == 8 }!
            let gap = lead.x - Double(trailingCar.x)
            check(gap >= 2.8, "vehicle cannot enter the occupied crossing corridor")
            if gap < 6 && trailingCar.speed < 2.5 && trailingCar.x > -49 { observedYield = true }
        } else if trailingCar.x > 1 && poses.contains(where: { $0.id == 1 && $0.x > 1 }) {
            resumed = true
            break
        }
    }
    check(observedYield && resumed, "traffic yields and then both streams resume")
    print("V15_NATIVE_MIXED_CROSSING PASS rejectedAtomic=true blockedSuffixHeld=true occupiedCurb=true sameIdentity=true fullEntryProtected=true vehicleYieldAndResume=true")
}

try run()
