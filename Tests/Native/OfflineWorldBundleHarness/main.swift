import Foundation

private struct InvalidEvidence: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw InvalidEvidence(message) }
}

private struct CellReplay: Encodable {
    let pack: String
    let x, z: Int32
    let reservedBytes, decodedBytes: Int
    let firstReadMS, repeatReadMS: Double
    let revision: String
}

private struct PackIndexCensus: Encodable {
    let pack: String
    let indexedCellCount: Int
    let maxReservedBytes, maxDecodedBytes: Int
    let maxReservedCellX, maxReservedCellZ: Int32
    let maxDecodedCellX, maxDecodedCellZ: Int32
}

private struct BundleEvidence: Encodable {
    let schema = "nyc-v15-offline-world-readback.v1"
    let sourceCommit: String?
    let scope: String
    let startupFileCount: Int
    let preflightMS: Double
    let nativePackIndexCensus: [PackIndexCensus]
    let nativeCellReplay: [CellReplay]
    let actualAppLaunch = false
    let physicalDeviceMeasured = false
    let osCachesFlushed = false
}

#if V15_NATIVE_PACK_REPLAY
private func replay(_ directory: URL) throws -> (census: [PackIndexCensus], rows: [CellReplay]) {
    let reservationLimit = 16 * 1024 * 1024
    var census: [PackIndexCensus] = []
    var rows: [CellReplay] = []
    for kind in [V8PackKind.lines, .massing, .skyline, .staticMesh, .scenery, .boroughs, .terrain, .street] {
        let pack = try V8LinePack(directory: directory, kind: kind)
        let cells = pack.indexedCells.sorted { ($0.x, $0.z) < ($1.x, $1.z) }
        try require(!cells.isEmpty, "Missing indexed cells: " + kind.stem)
        let sizes = try cells.map { id in
            let reserved = pack.readReservationBytes(id)
            let decoded = pack.decodedBytes(id)
            try require(decoded > 0 && reserved >= decoded && reserved <= reservationLimit,
                        "Invalid read reservation: \(kind.stem) (\(id.x), \(id.z)) reserved=\(reserved) decoded=\(decoded)")
            return (reserved: reserved, decoded: decoded)
        }
        var largestReservation = 0
        var largestDecoded = 0
        for index in sizes.indices {
            if sizes[index].reserved > sizes[largestReservation].reserved { largestReservation = index }
            if sizes[index].decoded > sizes[largestDecoded].decoded { largestDecoded = index }
        }
        census.append(.init(pack: kind.stem, indexedCellCount: cells.count,
                            maxReservedBytes: sizes[largestReservation].reserved,
                            maxDecodedBytes: sizes[largestDecoded].decoded,
                            maxReservedCellX: cells[largestReservation].x, maxReservedCellZ: cells[largestReservation].z,
                            maxDecodedCellX: cells[largestDecoded].x, maxDecodedCellZ: cells[largestDecoded].z))
        let sample = Set([0, cells.count / 2, cells.count - 1, largestReservation, largestDecoded]).sorted()
        for index in sample {
            let id = cells[index]
            let (reserved, decoded) = sizes[index]
            func read() throws -> (revision: String, milliseconds: Double) {
                let start = ProcessInfo.processInfo.systemUptime
                return try autoreleasepool {
                    let cell = try pack.read(id)
                    try require(cell.id == id && cell.residentBytes == decoded && !cell.vertices.isEmpty,
                                "Native decoded extent differs from index: " + kind.stem)
                    return (cell.revision, (ProcessInfo.processInfo.systemUptime - start) * 1000)
                }
            }
            let first=try read()
            let repeatRead=try read()
            try require(first.revision == repeatRead.revision, "Native replay changed cell identity: " + kind.stem)
            rows.append(.init(pack: kind.stem, x: id.x, z: id.z, reservedBytes: reserved,
                              decodedBytes: decoded, firstReadMS: first.milliseconds,
                              repeatReadMS: repeatRead.milliseconds, revision: first.revision))
        }
    }
    return (census, rows)
}
#endif

private func run(_ args: [String]) throws {
    let directory: URL
    let source: String?
    if args.count == 2 && args[0] == "--staged-input" {
        directory = URL(fileURLWithPath: args[1], isDirectory: true)
        source = nil
    } else if args.count == 3 && args[0] == "--app" {
        let app = URL(fileURLWithPath: args[1], isDirectory: true)
        let expected = args[2]
        try require(expected.utf8.count == 40 && expected.allSatisfy { "0123456789abcdef".contains($0) },
                    "Exact source commit required for app evidence")
        let infoURL = app.appendingPathComponent("Info.plist")
        let metadata = try infoURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        try require(metadata.isRegularFile == true && metadata.isSymbolicLink == false &&
                    (1...65_536).contains(metadata.fileSize ?? 0), "Invalid app Info.plist")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: infoURL),
                                                                 options: [], format: nil)
        try require((plist as? [String: Any])?["NYCBuildCommit"] as? String == expected,
                    "Compiled app does not match expected source")
        directory = app.appendingPathComponent("NativeWorld", isDirectory: true)
        source = expected
    } else {
        throw InvalidEvidence("Usage: --app BUNDLE COMMIT or --staged-input NATIVE_WORLD")
    }
    let start = ProcessInfo.processInfo.systemUptime
    if let issue=V15StartupOfflineGate.issue(directory: directory, surveyOnly: false) {
        throw InvalidEvidence(issue)
    }
    let preflightMS = (ProcessInfo.processInfo.systemUptime - start) * 1000
    #if V15_NATIVE_PACK_REPLAY
    let replayResult = try replay(directory)
    #else
    let replayResult: (census: [PackIndexCensus], rows: [CellReplay]) = ([], [])
    #endif
    let report = BundleEvidence(sourceCommit: source, scope: source == nil ? "staged-input" : "compiled-app-input",
                                startupFileCount: V13OfflineAssets.rules.count + V15StartupOfflineGate.worldFiles.count,
                                preflightMS: preflightMS, nativePackIndexCensus: replayResult.census,
                                nativeCellReplay: replayResult.rows)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    print(String(decoding: try encoder.encode(report), as: UTF8.self))
}

do {
    try run(Array(CommandLine.arguments.dropFirst()))
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
