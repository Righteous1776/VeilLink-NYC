import Foundation

func require(_ value: Bool, _ label: String) throws {
    if !value { throw V15RoadPackInventory.Fault.invalid(label) }
}

func sha(_ data: Data) -> String {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    do {
        try data.write(to: url)
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sha256sum")
        process.arguments = [url.path]
        process.standardOutput = pipe
        try process.run()
        let raw = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return "" }
        return String(String(decoding: raw, as: UTF8.self).split(separator: " ").first ?? "")
    } catch { return "" }
}

func reject(_ operation: () throws -> Void) throws {
    do { try operation() } catch { return }
    throw V15RoadPackInventory.Fault.invalid("mutated road pack was admitted")
}

let arguments = CommandLine.arguments
precondition(arguments.count == 4, "pack, exact producer commit and run required")
let root = URL(fileURLWithPath: arguments[1], isDirectory: true)
let run = Int(arguments[3])!
let qualified = try V15RoadPackInventory.inspect(root: root, digest: sha)
try require(qualified.schema == 2 && qualified.bindingRun == run &&
    qualified.producerCommit == arguments[2] &&
    Set(qualified.rows.map(\.family)) == Set([1, 2, 3, 4]), "rebuilt runtime receipt")
let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: scratch) }
try FileManager.default.copyItem(at: root, to: scratch)
let receiptURL = scratch.appendingPathComponent("ROAD_RUNTIME.json")
let original = try Data(contentsOf: receiptURL)
let receipt = try JSONSerialization.jsonObject(with: original) as! [String: Any]
let mutations: [(String, Any)] = [
    ("schema", 3), ("sourceCommit", String(repeating: "0", count: 40)),
    ("conversionRun", run + 1), ("bindingRun", 0),
    ("producerCommit", "not-a-commit"), ("recipeSHA256", "bad"),
    ("sourceLockSHA256", String(repeating: "0", count: 64)),
    ("rows", Array((receipt["rows"] as! [[String: Any]]).dropLast()))
]
for (key, value) in mutations {
    var changed = receipt
    changed[key] = value
    try JSONSerialization.data(withJSONObject: changed).write(to: receiptURL)
    try reject { _ = try V15RoadPackInventory.inspect(root: scratch, digest: sha) }
    try original.write(to: receiptURL)
    _ = try V15RoadPackInventory.inspect(root: scratch, digest: sha)
}
let unexpected = scratch.appendingPathComponent("unqualified.txt")
try Data([0]).write(to: unexpected)
try reject { _ = try V15RoadPackInventory.inspect(root: scratch, digest: sha) }
try FileManager.default.removeItem(at: unexpected)
_ = try V15RoadPackInventory.inspect(root: scratch, digest: sha)
print("V15_ROAD_REBUILD_RUNTIME PASS 4 families, 9 negative and recovery cases")
