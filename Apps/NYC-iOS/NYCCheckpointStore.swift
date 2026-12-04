import Foundation

/// Private app-sandbox game checkpoint; never exported as part of diagnostic logs.
struct NYCPlayerCheckpoint: Codable {
    struct Entity: Codable {
        let x: Double
        let y: Double
        let z: Double
        let heading: Double
        var valid: Bool { [x,y,z,heading].allSatisfy { $0.isFinite && abs($0) <= 1_000_000 } }
    }
    let version: Int
    let savedAt: Double
    let activeMode: String
    let entities: [String: Entity]
    var valid: Bool {
        let modes = Set(["person","car","cyclist","helicopter"])
        return version == 1 && savedAt.isFinite && savedAt > 0 &&
            modes.contains(activeMode) && Set(entities.keys) == modes && entities.values.allSatisfy { $0.valid }
    }
}
struct NYCCheckpointStore {
    let url: URL
    static var standard: NYCCheckpointStore {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return .init(url: folder.appendingPathComponent("NYCPlayerCheckpoint.json"))
    }
    func load() -> NYCPlayerCheckpoint? {
        guard let data = try? Data(contentsOf: url), data.count <= 8192,
              let value = try? JSONDecoder().decode(NYCPlayerCheckpoint.self, from: data), value.valid else { return nil }
        return value
    }
    @discardableResult func save(_ value: NYCPlayerCheckpoint) throws -> Bool {
        guard value.valid, value.savedAt > (load()?.savedAt ?? 0) else { return false }
        let data = try JSONEncoder().encode(value)
        guard data.count <= 8192 else { return false }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return true
    }
    func restoreJSON() -> String? {
        guard let value = load(), let data = try? JSONEncoder().encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
