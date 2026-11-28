//
// Copyright © Agulhas Labs
//

import Foundation
import SiftCore
import SimulatorServices

/// Runs one `sim slim|stock|status` command and records it on the usage log, as the query subcommands record theirs (``SiftCLI/LoggedLookup``).
///
/// The line carries the tool (`sim slim`, `sim stock`, `sim status`), the udid as its target, the milliseconds, whether the exit code was 0 and the first line of the text where it was not, and a `slim` field with the verdict. Only `sim status` of a booted device measures the device's memory, after its read-back: `slim` and `stock` act on a shut-down device, which has none. The measurement is best-effort, and absent where it throws or finds nothing. Logging never changes the outcome the command prints or exits with.
public struct SimUsage {
    /// The memory of a booted device, `nil` where it is not booted.
    public typealias Measure = @Sendable (String) throws -> DeviceMemory?

    /// `outcome`'s own value, after one usage line has been written for it.
    public static func record(
        tool: Command,
        udid: String,
        usage: UsageLog = .standard(),
        root: String = FileManager.default.currentDirectoryPath,
        memory: Measure = { try DeviceMemory.measure(udid: $0) },
        outcome: () -> SingleDeviceSlim.Outcome
    ) -> SingleDeviceSlim.Outcome {
        let started = Date()
        let result = outcome()
        var measured: DeviceMemory?
        if tool == .status, result.verdict.isBooted {
            measured = try? memory(udid)
        }
        usage.record(
            tool: tool.rawValue,
            target: udid,
            root: root,
            milliseconds: Int(Date().timeIntervalSince(started) * 1000),
            succeeded: result.exitCode == 0,
            error: result.exitCode == 0 ? nil : result.text.split(separator: "\n", maxSplits: 1).first.map(String.init),
            via: "cli",
            slim: SimSlim(
                verdict: result.verdict.rawValue,
                processes: measured?.processes,
                footprintMB: measured.map { Int($0.footprintMB.rounded()) }
            )
        )
        return result
    }
}

public extension SimUsage {
    /// The three commands, each with the tool name its line carries.
    enum Command: String, Sendable, CaseIterable {
        case slim = "sim slim"
        case stock = "sim stock"
        case status = "sim status"
    }
}

private extension SingleDeviceSlim.Outcome.Verdict {
    /// The verdicts `sim status` gives a device that is booted.
    var isBooted: Bool {
        switch self {
        case .bootedNoOverride, .slim, .notSlim, .slimUnverified:
            true
        default:
            false
        }
    }
}
