import AppKit
import Foundation
import Metal

struct SystemSnapshot: Sendable {
    let chipName: String
    let gpuName: String
    let memoryGB: Int
    let coreCount: Int
    let macOSVersion: String
    let displayRefreshHz: Int
    let displayScale: CGFloat

    @MainActor
    static func current() -> SystemSnapshot {
        let chip = sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
        let gpu = MTLCreateSystemDefaultDevice()?.name ?? chip
        let memBytes = ProcessInfo.processInfo.physicalMemory
        let memGB = Int((Double(memBytes) / 1_073_741_824.0).rounded())
        let cores = ProcessInfo.processInfo.activeProcessorCount
        let ver = ProcessInfo.processInfo.operatingSystemVersion
        let osStr = "macOS \(ver.majorVersion).\(ver.minorVersion)" + (ver.patchVersion > 0 ? ".\(ver.patchVersion)" : "")
        let screen = NSScreen.main ?? NSScreen.screens.first
        let hz = max(screen?.maximumFramesPerSecond ?? 60, 60)
        let scale = screen?.backingScaleFactor ?? 2.0
        return SystemSnapshot(
            chipName: chip,
            gpuName: gpu,
            memoryGB: memGB,
            coreCount: cores,
            macOSVersion: osStr,
            displayRefreshHz: hz,
            displayScale: scale
        )
    }

    private static func sysctlString(_ name: String) -> String? {
        var size: size_t = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
