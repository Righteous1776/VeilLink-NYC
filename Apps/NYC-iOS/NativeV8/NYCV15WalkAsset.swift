import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

enum V15WalkAsset {
    struct Manifest: Decodable, Equatable {
        let schema: String
        let count: Int
        let bytes: Int
        let sha256: String

        var version: Int? {
            switch schema {
            case "nyc-native-pedestrians.v1": return 1
            case "nyc-native-pedestrians.v2": return 2
            default: return nil
            }
        }

        var valid: Bool {
            version != nil &&
            (2...500_000).contains(count) &&
            (1...64 * 1024 * 1024).contains(bytes) &&
            sha256.utf8.count == 64 &&
            sha256.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
    }

    private struct ActorIndex: Decodable {
        let pedestrians: Manifest?
    }

    static func manifest(index: Data) throws -> Manifest {
        guard !index.isEmpty, index.count <= 64 * 1024 * 1024 else {
            throw V15WalkFault.budget
        }
        let envelope: ActorIndex
        do {
            envelope = try JSONDecoder().decode(ActorIndex.self, from: index)
        } catch {
            throw V15WalkFault.invalidManifest
        }
        guard let manifest = envelope.pedestrians else {
            throw V15WalkFault.missingSource
        }
        guard manifest.valid else {
            throw V15WalkFault.invalidManifest
        }
        return manifest
    }

    static func decode(index: Data, payload: Data, digest: (Data) -> String,
                       limits: V15WalkLimits = .init(),
                       cancellation: V15WalkCancellation? = nil) throws -> V15WalkGraph {
        let manifest = try manifest(index: index)
        try cancellation?.check()
        guard limits.valid, payload.count == manifest.bytes,
              manifest.count <= limits.segments else {
            throw V15WalkFault.incompatibleSource
        }
        guard digest(payload) == manifest.sha256 else {
            throw V15WalkFault.incompatibleSource
        }
        try cancellation?.check()
        let rows: [[Double]]
        do {
            rows = try JSONDecoder().decode([[Double]].self, from: payload)
        } catch {
            throw V15WalkFault.invalidGeometry
        }
        guard rows.count == manifest.count, let version = manifest.version else {
            throw V15WalkFault.incompatibleSource
        }
        try cancellation?.check()
        return try V15WalkGraph(rows: rows, schema: version, limits: limits,
                                cancellation: cancellation)
    }

    private static func boundedRead(_ url: URL, maximum: Int) throws -> Data {
        let values: URLResourceValues
        do {
            values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        } catch {
            throw V15WalkFault.missingSource
        }
        guard values.isRegularFile == true,
              let size = values.fileSize, size > 0, size <= maximum else {
            throw V15WalkFault.budget
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count == size else {
            throw V15WalkFault.incompatibleSource
        }
        return data
    }

    static func load(directory: URL, limits: V15WalkLimits = .init(),
                     cancellation: V15WalkCancellation? = nil) throws -> V15WalkGraph {
        try cancellation?.check()
        let index = try boundedRead(directory.appendingPathComponent("actors.index.json"),
                                    maximum: 64 * 1024 * 1024)
        let manifest = try manifest(index: index)
        guard manifest.count <= limits.segments else {
            throw V15WalkFault.budget
        }
        let payload = try boundedRead(directory.appendingPathComponent("pedestrian-routes.json"),
                                      maximum: manifest.bytes)
        #if canImport(CryptoKit)
        return try decode(index: index, payload: payload,
                          digest: { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() },
                          limits: limits, cancellation: cancellation)
        #else
        // The Linux harness injects a digest checker. No unauthenticated
        // fallback exists in the actual bundle loader.
        throw V15WalkFault.incompatibleSource
        #endif
    }
}
