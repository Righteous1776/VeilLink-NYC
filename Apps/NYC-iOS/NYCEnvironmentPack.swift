import Foundation
import CryptoKit

/// Read only the fixed generated HDR resources inside the application bundle.
enum NYCEnvironmentPack {
    private struct Manifest: Decodable {
        struct Entry: Decodable { let bytes: Int; let sha256: String }
        let schema: Int
        let three: String
        let format: String
        let orientation: String
        let cubeSize: Int
        let mipLevels: Int
        let ggxSamples: Int
        let files: [String: Entry]
    }
    static var available: Bool {
        Bundle.main.url(forResource: "manifest", withExtension: "json", subdirectory: "City/Environment") != nil
    }
    static func read(preset: String, lod: Int, face: Int) throws -> String {
        guard ["golden", "midday", "twilight", "midnight"].contains(preset),
              (0..<6).contains(lod), (0..<6).contains(face),
              let manifestURL = Bundle.main.url(forResource: "manifest", withExtension: "json", subdirectory: "City/Environment")
        else { throw NSError(domain: "NYCEnvironmentPack", code: 1) }
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: manifestURL))
        guard manifest.schema == 1, manifest.three == "187", manifest.format == "rgba16f-le",
              manifest.orientation == "webgl-render-target", manifest.cubeSize == 256,
              manifest.mipLevels == 6, manifest.ggxSamples == 256, manifest.files.count == 144
        else { throw NSError(domain: "NYCEnvironmentPack", code: 2) }
        let filename = "\(preset)-\(lod)-\(face).rgba16f"
        let url = manifestURL.deletingLastPathComponent().appendingPathComponent(filename)
        let data = try Data(contentsOf: url)
        let edge = 256 >> lod
        guard let entry = manifest.files[filename], entry.bytes == edge * edge * 8,
              data.count == entry.bytes,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == entry.sha256
        else { throw NSError(domain: "NYCEnvironmentPack", code: 3) }
        return data.base64EncodedString()
    }
}
