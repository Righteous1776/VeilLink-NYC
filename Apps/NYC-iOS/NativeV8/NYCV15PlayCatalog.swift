import Foundation

enum V15PlayError: Error, Equatable {
    case invalidCatalog
    case invalidProfile
    case incompatibleActivity
    case unavailable
    case protectedSave
    case oversizedSave
    case revisionLimit
}

struct V15PlayLandmark: Equatable {
    let sourceID: String
    let title: String
    let x: Double
    let z: Double
    var valid: Bool {
        V13PlayerProfile.validID(sourceID) &&
        !title.isEmpty && title.utf8.count <= 256 &&
        x.isFinite && z.isFinite &&
        abs(x) <= 1e6 && abs(z) <= 1e6
    }
    init(_ landmark: V13Landmark) {
        sourceID = landmark.id
        title = landmark.title
        x = landmark.x
        z = landmark.z
    }
    var stableKey: String {
        // Stable across processes; not Swift's randomized hashValue.
        var hash: UInt64 = 14695981039346656037
        for byte in sourceID.utf8 {
            hash = (hash ^ UInt64(byte)) &* 1099511628211
        }
        return String(hash, radix: 16)
    }
    func distance(to other: V15PlayLandmark) -> Double {
        hypot(x - other.x, z - other.z)
    }
}

struct V15PlayTour: Identifiable, Equatable {
    let id: String
    let title: String
    let landmarks: [V15PlayLandmark]
    let reward: Int
    var definition: V15ActivityDefinition {
        .init(id: id, kind: .sightseeing,
              points: landmarks.map {
                  .init(id: "site-" + $0.stableKey, domain: "city",
                        x: $0.x, z: $0.z, radius: 35)
              }, reward: reward)
    }
    var distance: Double {
        zip(landmarks, landmarks.dropFirst()).reduce(0) {
            $0 + $1.0.distance(to: $1.1)
        }
    }
}

struct V15PlayCatalog {
    let tours: [V15PlayTour]
    let activities: V15ActivityCatalog
    let signature: String

    init(landmarks: [V13Landmark]) throws {
        let landmarks = landmarks.map(V15PlayLandmark.init)
        guard landmarks.count <= 4096,
              landmarks.allSatisfy({ $0.valid }),
              Set(landmarks.map { $0.sourceID }).count == landmarks.count,
              Set(landmarks.map { $0.stableKey }).count == landmarks.count else {
            throw V15PlayError.invalidCatalog
        }
        let ordered = landmarks.sorted { $0.sourceID < $1.sourceID }
        var candidates: [V15PlayTour] = []
        for landmark in ordered.prefix(48) {
            candidates.append(.init(id: "visit-" + landmark.stableKey,
                                    title: landmark.title, landmarks: [landmark], reward: 20))
        }
        // Walkable exploration targets, not a claim of door or sidewalk access.
        // Select separated authored centers; navigation remains the existing router's job.
        var seenPaths = Set<String>()
        for start in ordered.prefix(32) {
            guard candidates.count < 64 else { break }
            var path = [start]
            while path.count < 3 {
                guard let last = path.last else { break }
                let choices = ordered.filter { candidate in
                    !path.contains(candidate) &&
                    path.allSatisfy { candidate.distance(to: $0) >= 100 } &&
                    last.distance(to: candidate) <= 1800
                }.sorted {
                    let a = $0.distance(to: last)
                    let b = $1.distance(to: last)
                    return a == b ? $0.sourceID < $1.sourceID : a < b
                }
                guard let next = choices.first else { break }
                path.append(next)
            }
            guard path.count == 3 else { continue }
            let key = path.map { $0.stableKey }.joined(separator: "-")
            let canonical = path.map { $0.stableKey }.sorted().joined(separator: "-")
            guard seenPaths.insert(canonical).inserted else { continue }
            candidates.append(.init(id: "tour-" + key,
                                    title: start.title + " / " + path[2].title,
                                    landmarks: path, reward: 80))
        }
        tours = candidates
        activities = try V15ActivityCatalog(candidates.map { $0.definition })
        // Compatibility witness includes exact centers, order and rewards.
        // It is not an authentication mechanism.
        var hash: UInt64 = 14695981039346656037
        for tour in candidates {
            let row = tour.id + ":" + String(tour.reward) + ":" +
                tour.landmarks.map {
                    $0.sourceID + ":" + String($0.x.bitPattern) + ":" + String($0.z.bitPattern)
                }.joined(separator: ";")
            for byte in row.utf8 {
                hash = (hash ^ UInt64(byte)) &* 1099511628211
            }
        }
        signature = String(hash, radix: 16)
    }

    func tour(_ id: String) -> V15PlayTour? {
        tours.first { $0.id == id }
    }
}


/// Presentation-only query; never changes the catalog signature or saved activity IDs.
enum V15TourFilter: String, CaseIterable {
    case all, available, completed, multiStop
}

enum V15TourOrder: String, CaseIterable {
    case catalog, shortest, mostStops, reward
}

struct V15TourBrowse {
    let filter: V15TourFilter
    let order: V15TourOrder
    let search: String

    func results(in catalog: V15PlayCatalog, completed: Set<String>) -> [V15PlayTour] {
        // Limit query processing even if an external keyboard pastes a large string.
        let query = String(search.prefix(128)).trimmingCharacters(in: .whitespacesAndNewlines)
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        let rows = catalog.tours.filter { tour in
            switch filter {
            case .all: break
            case .available: guard !completed.contains(tour.id) else { return false }
            case .completed: guard completed.contains(tour.id) else { return false }
            case .multiStop: guard tour.landmarks.count > 1 else { return false }
            }
            guard !query.isEmpty else { return true }
            return ([tour.title] + tour.landmarks.flatMap { [$0.title, $0.sourceID] }).contains {
                $0.range(of: query, options: options, locale: Locale(identifier: "en_US_POSIX")) != nil
            }
        }
        switch order {
        case .catalog: return rows
        case .shortest:
            return rows.sorted {
                if $0.distance != $1.distance { return $0.distance < $1.distance }
                return $0.id < $1.id
            }
        case .mostStops:
            return rows.sorted {
                if $0.landmarks.count != $1.landmarks.count {
                    return $0.landmarks.count > $1.landmarks.count
                }
                return $0.id < $1.id
            }
        case .reward:
            return rows.sorted {
                if $0.reward != $1.reward { return $0.reward > $1.reward }
                return $0.id < $1.id
            }
        }
    }
}


// Modal controller commands are intentionally independent of gameplay mappings.
enum V15TourPadKey: Hashable {
    case up, down, left, right, lb, rb, confirm, back, details, walk, rail, aerospace
}

struct V15TourPadPulse: Equatable {
    var serial: UInt64 = 0
    var key: V15TourPadKey? = nil
}

struct V15TourPadGate {
    private var armed = false
    private var held = Set<V15TourPadKey>()

    mutating func reset() {
        armed = false
        held.removeAll(keepingCapacity: true)
    }

    mutating func poll(_ buttons: Set<V15TourPadKey>, neutral: Bool, eligible: Bool) -> V15TourPadKey? {
        guard eligible else { reset(); return nil }
        if buttons.isEmpty {
            held.removeAll(keepingCapacity: true)
            if neutral { armed = true }
            return nil
        }
        guard armed else { return nil }
        let edges = buttons.subtracting(held)
        held = buttons
        // Reject contradictory or simultaneous commands rather than choosing
        // a potentially destructive action from an ambiguous chord.
        guard buttons.count == 1, edges.count == 1 else { return nil }
        return edges.first
    }
}

struct V15TourPadFocus {
    private(set) var id: String?

    mutating func reconcile(_ rows: [V15PlayTour]) {
        if let id, rows.contains(where: { $0.id == id }) { return }
        id = rows.first?.id
    }

    mutating func move(_ delta: Int, rows: [V15PlayTour]) {
        reconcile(rows)
        guard delta == -1 || delta == 1, let id,
              let index = rows.firstIndex(where: { $0.id == id }), !rows.isEmpty else { return }
        self.id = rows[(index + delta + rows.count) % rows.count].id
    }

    func selected(_ rows: [V15PlayTour]) -> V15PlayTour? {
        rows.first { $0.id == id }
    }
}
