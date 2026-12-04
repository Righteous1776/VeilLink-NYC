import Foundation
import UIKit
import Darwin

/// App-sandbox-only crash-tolerant journal. No network or private-device identifiers.
@MainActor
final class NYCBlackBox {
    private let fm = FileManager.default
    private let folder: URL
    private let file: URL
    private let session = UUID().uuidString
    private let start = ProcessInfo.processInfo.systemUptime
    private var sequence = 0
    private var fallback: [Data] = []
    private(set) var storageError: String?
    private let maxBytes = 2 * 1024 * 1024

    init() {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        folder = root.appendingPathComponent("NYCBlackBox", isDirectory: true)
        file = folder.appendingPathComponent("session-" + UUID().uuidString + ".jsonl")
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            var noBackup = folder
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? noBackup.setResourceValues(values)
            for old in sessionFiles().dropFirst(4) { try? fm.removeItem(at: old) }
        } catch { storageError = error.localizedDescription }
        var sys = utsname()
        uname(&sys)
        let model = withUnsafeBytes(of: &sys.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        let p = ProcessInfo.processInfo
        record("native", "launch", [
            "schema": 1, "model": model, "os": p.operatingSystemVersionString,
            "appVersion": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
            "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
            "physicalMemoryBytes": p.physicalMemory, "cpuCount": p.processorCount,
            "screenWidth": UIScreen.main.bounds.width, "screenHeight": UIScreen.main.bounds.height,
            "screenScale": UIScreen.main.scale, "maximumFPS": UIScreen.main.maximumFramesPerSecond
        ])
    }

    private func sessionFiles() -> [URL] {
        let urls = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return urls.filter { $0.lastPathComponent.hasPrefix("session-") && $0.pathExtension == "jsonl" }
            .sorted {
                let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return a > b
            }
    }

    func snapshot(_ event: String, _ fields: [String: Any] = [:]) {
        var data = fields
        let p = ProcessInfo.processInfo
        data["thermalState"] = p.thermalState.rawValue
        data["lowPowerMode"] = p.isLowPowerModeEnabled
        data["applicationState"] = UIApplication.shared.applicationState.rawValue
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        if result == KERN_SUCCESS {
            data["appResidentBytes"] = info.resident_size
            data["appVirtualBytes"] = info.virtual_size
        }
        record("native", event, data)
    }

    func record(_ source: String, _ event: String, _ fields: [String: Any] = [:]) {
        sequence += 1
        let row: [String: Any] = [
            "session": session, "sequence": sequence, "timestamp": Date().timeIntervalSince1970,
            "elapsedMs": Int((ProcessInfo.processInfo.systemUptime - start) * 1000),
            "source": source, "event": event, "fields": fields
        ]
        guard JSONSerialization.isValidJSONObject(row),
              var data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]),
              data.count <= 24 * 1024 else { return }
        data.append(10)
        do {
            if !fm.fileExists(atPath: file.path) { try data.write(to: file, options: .atomic); return }
            let size = (try fm.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 0
            if size + data.count > maxBytes {
                // Keep the newest complete records, then append the new event.
                let old = try Data(contentsOf: file)
                let tail = Data(old.suffix(maxBytes / 2))
                let cut = tail.firstIndex(of: 10).map { tail.index(after: $0) } ?? tail.endIndex
                var recent = Data(tail[cut...])
                recent.append(data)
                try recent.write(to: file, options: .atomic)
            } else {
                let handle = try FileHandle(forWritingTo: file)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
                // Native failure/stage records must outlive a WebKit crash.
                if source == "native" || event.contains("error") || event.contains("failure") || event.hasPrefix("first-frame") {
                    try handle.synchronize()
                }
            }
        } catch {
            storageError = error.localizedDescription
            fallback.append(data)
            if fallback.count > 128 { fallback.removeFirst(fallback.count - 128) }
        }
    }

    func export() throws -> URL {
        snapshot("export-requested")
        var result = Data()
        let header = ["schema": "NYCBlackBox/1", "scope": "game sandbox only; not OS/GPU process crash logs",
                      "storageError": storageError ?? "none", "retention": "five launches, rolling 2 MiB/session"]
        result.append(try JSONSerialization.data(withJSONObject: header, options: [.sortedKeys]))
        result.append(10)
        // A process kill may leave a partially written last record. Export the
        // other records anyway, preserving malformed fragments as base64 evidence.
        func appendJournal(_ bytes: Data) throws {
            for fragment in bytes.split(separator: 10) {
                let line = Data(fragment)
                if (try? JSONSerialization.jsonObject(with: line)) != nil {
                    result.append(line)
                } else {
                    result.append(try JSONSerialization.data(withJSONObject: [
                        "event": "export-malformed-record", "rawBase64": line.base64EncodedString()
                    ], options: [.sortedKeys]))
                }
                result.append(10)
            }
        }
        for url in sessionFiles().reversed() {
            do { try appendJournal(Data(contentsOf: url)) }
            catch {
                result.append(try JSONSerialization.data(withJSONObject: [
                    "event": "export-read-error", "detail": error.localizedDescription
                ], options: [.sortedKeys]))
                result.append(10)
            }
        }
        for line in fallback { try appendJournal(line) }
        let target = fm.temporaryDirectory.appendingPathComponent("NYC-BlackBox-" + UUID().uuidString + ".jsonl")
        try result.write(to: target, options: .atomic)
        return target
    }
}
