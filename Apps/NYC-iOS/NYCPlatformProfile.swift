import Foundation
import UIKit
import Metal
import Darwin

/// Native capabilities are advisory; WebKit must independently validate its actual backend.
@MainActor
enum NYCPlatformProfile {
    static func current() -> [String: Any] {
        var sys = utsname()
        uname(&sys)
        let machine = withUnsafeBytes(of: &sys.machine) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        let p = ProcessInfo.processInfo
        #if targetEnvironment(simulator)
        let simulator = true
        let model = p.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? machine
        #else
        let simulator = false
        let model = machine
        #endif
        let metal = MTLCreateSystemDefaultDevice()
        let family8: Bool
        if #available(iOS 16.0, *) {
            family8 = metal?.supportsFamily(.apple8) ?? false
        } else {
            family8 = false
        }
        let memory = p.physicalMemory
        // A conservative submission budget, not texture or geometry quality.
        // Never infer the WebKit GPU process's allocation limit from Metal.
        let tile = simulator || memory < 7 * 1024 * 1024 * 1024 ? 64 : 128
        return [
            "schema": 1, "model": model, "machine": machine, "simulator": simulator,
            "iosMajor": p.operatingSystemVersion.majorVersion, "physicalMemoryBytes": memory,
            "metalAvailable": metal != nil, "metalApple8": family8,
            "submissionTile": tile, "maxInFlight": 1, "quality": "original",
            "screenScale": UIScreen.main.scale, "maximumFPS": UIScreen.main.maximumFramesPerSecond,
            "thermalState": p.thermalState.rawValue, "lowPowerMode": p.isLowPowerModeEnabled
        ]
    }
}
