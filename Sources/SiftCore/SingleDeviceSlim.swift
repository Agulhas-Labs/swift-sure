//
// Copyright © Agulhas Labs
//

import Fieldwork
import Foundation
import SimulatorServices

/// Slims, restores and reports on **one** device the caller names: what `swift-sure test` does for its shards, for a device any other test run will use.
///
/// The decision is `BootMode.decide`'s and the wording is `BootMode.text`'s, so a device slimmed here and a shard read the same. Everything outside the type (`simctl`, the override directory, the profile lookup, the settings read, the read-back) is injected.
public struct SingleDeviceSlim: Sendable {
    let simctl: @Sendable (String, [String]) throws -> Subprocess.Output
    let overrides: DisabledServicesOverride
    let profile: @Sendable (String) -> ProfileResolution
    let settings: @Sendable ([String]) throws -> TestRunEnvironment.Launched
    let readBack: @Sendable (String) throws -> Set<String>

    /// The real one: `simctl` as a run spawns it, the override under `/private/var/tmp`, the bundled and local profiles, and the settings read bounded as a shard run's is.
    public static func live(workingDirectory: URL) -> SingleDeviceSlim {
        SingleDeviceSlim(
            simctl: TestRunEnvironment.liveSimctl(),
            overrides: DisabledServicesOverride(),
            profile: { ServiceProfiles.resolve(forRuntime: $0) },
            settings: { arguments in
                try TestRunEnvironment.liveProjectSettingsWithin(workingDirectory: workingDirectory)(arguments, TestRunEnvironment.slimSettingsDeadline)
            },
            readBack: { try DisabledServicesOverride.readBack(udid: $0) }
        )
    }

    // MARK: - The commands

    /// `sim slim`: decides for the device and, where the decision is slim, writes the plan's disabled services.
    ///
    /// A stock decision writes nothing and exits 0, since a CI job must not fail because a runtime has no profile; `require` makes it exit 1.
    public func slim(udid: String, project: Project, require: Bool) -> Outcome {
        let device: Device
        switch locate(udid: udid, reason: "launchd reads the switch-off at boot") {
        case let .failure(refusal):
            return refusal
        case let .success(found):
            device = found
        }
        let resolution = profile(device.runtime)
        var unreadable: String?
        if case let .unreadable(url, reason) = resolution {
            unreadable = "the local profile \(url.path) was refused: \(reason)"
        }
        let mode = BootMode.decide(
            stockRequested: false,
            runtimeIdentifier: device.runtime,
            osVersion: Self.osVersion(ofRuntime: device.runtime),
            profileLookup: { _ in resolution.profile },
            declarations: { declarations(project: project, udid: udid) }
        )
        guard case let .slim(boot) = mode, case let .found(_, source) = resolution else {
            let reason = unreadable ?? mode.text.replacingOccurrences(of: "stock: ", with: "", options: .anchored)
            let earlier: String
            do {
                let owned = try overrides.ownedLabels(for: udid).count
                try overrides.restore(for: udid)
                earlier = owned > 0 ? "; put back \(owned) services from an earlier slim" : ""
            } catch {
                return Outcome(exitCode: 1, verdict: .notSlimmed, text: "\(udid): not slimmed: \(reason); an earlier slim could not be put back: \(error)")
            }
            return Outcome(exitCode: require ? 1 : 0, verdict: .notSlimmed, text: "\(udid): not slimmed: \(reason)\(earlier)")
        }
        do {
            try overrides.write(boot.plan.disabled, for: udid)
        } catch {
            return Outcome(exitCode: 1, verdict: .notSlimmed, text: "\(udid): not slimmed: the override could not be written: \(error)")
        }
        let line = mode.text.replacingOccurrences(of: "slim: ", with: "", options: .anchored)
        let withSource = line.replacingOccurrences(of: "), kept", with: ", \(Self.text(of: source))), kept")
        return Outcome(exitCode: 0, verdict: .slimAtNextBoot, text: "\(udid): slim at next boot: \(withSource)")
    }

    /// `sim stock`: puts back exactly what the library switched off.
    public func stock(udid: String) -> Outcome {
        switch locate(udid: udid, reason: "launchd reads it at boot") {
        case let .failure(refusal):
            return refusal
        case .success:
            break
        }
        do {
            let had = try overrides.labels(for: udid)
            try overrides.restore(for: udid)
            let count = had.subtracting((try? overrides.labels(for: udid)) ?? []).count
            return Outcome(exitCode: 0, verdict: .stockAtNextBoot, text: "\(udid): stock at next boot: \(count == 0 ? "nothing to put back" : "put back \(count) services")")
        } catch {
            return Outcome(exitCode: 1, verdict: .notRestored, text: "\(udid): not restored: \(error)")
        }
    }

    /// `sim status`: what the device's override says, and for a booted device what the runtime reports.
    public func status(udid: String) -> Outcome {
        let device: Device
        switch locate(udid: udid, reason: nil) {
        case let .failure(refusal):
            return refusal
        case let .success(found):
            device = found
        }
        let written: Set<String>
        do {
            written = try overrides.ownedLabels(for: udid)
        } catch {
            return Outcome(exitCode: 1, verdict: .unreadable, text: "\(udid): the override could not be read: \(error)")
        }
        guard device.state == "Booted" else {
            return Outcome(
                exitCode: 0,
                verdict: written.isEmpty ? .stock : .slimAtNextBoot,
                text: "\(udid): " + (written.isEmpty ? "stock" : "slim at next boot: \(written.count) services")
            )
        }
        guard !written.isEmpty else {
            return Outcome(exitCode: 0, verdict: .bootedNoOverride, text: "\(udid): booted, no override written")
        }
        do {
            let applied = try written.intersection(readBack(udid)).count
            let verdict = applied == written.count ? "slim: \(applied) of \(written.count) switched off (read back)" : "not slim: the runtime did not apply the override (\(applied) of \(written.count) read back)"
            return Outcome(exitCode: 0, verdict: applied == written.count ? .slim : .notSlim, text: "\(udid): \(verdict)")
        } catch {
            return Outcome(exitCode: 0, verdict: .slimUnverified, text: "\(udid): slim, unverified: the read-back failed: \(error)")
        }
    }

    // MARK: - Parts

    /// The device `simctl` lists under this udid, or the one line refusing it; `reason` names why the device must not be booted, and `nil` accepts any state.
    private func locate(udid: String, reason: String?) -> Result<Device, Outcome> {
        let output: Subprocess.Output
        do {
            output = try simctl(SimulatorAccessibility.xcrunPath, ["simctl", "list", "devices", "-j"])
        } catch {
            return .failure(Outcome(exitCode: 1, verdict: .refused, text: "refused: simctl could not list the devices: \(error)"))
        }
        guard output.succeeded, let listing = try? JSONDecoder().decode(Listing.self, from: Data(output.standardOutput.utf8)) else {
            return .failure(Outcome(exitCode: 1, verdict: .refused, text: "refused: simctl could not list the devices: \(ShardDevices.detail(of: output))"))
        }
        for (runtime, entries) in listing.devices {
            if let entry = entries.first(where: { $0.udid.uppercased() == udid.uppercased() }) {
                if let reason, entry.state != "Shutdown" {
                    return .failure(Outcome(exitCode: 1, verdict: .refused, text: "refused: \(udid) is \(entry.state.lowercased()); \(reason). Shut it down first: \(SimulatorAccessibility.xcrunName) simctl shutdown \(udid)"))
                }
                return .success(Device(runtime: runtime, state: entry.state))
            }
        }
        return .failure(Outcome(exitCode: 1, verdict: .refused, text: "refused: \(udid) is not a device simctl lists"))
    }

    private func declarations(project: Project, udid: String) -> Result<ProjectDeclarations, UnreadableDeclarations> {
        var arguments = ["xcodebuild", "-showBuildSettings", "-json"]
        switch project.container {
        case let .project(path):
            arguments += ["-project", path]
        case let .workspace(path):
            arguments += ["-workspace", path]
        case nil:
            break
        }
        arguments += ["-scheme", project.scheme, "-destination", TestInvocation.destination(ofDevice: udid)]
        let read: TestRunEnvironment.Launched
        do {
            read = try settings(arguments)
        } catch {
            return .failure(UnreadableDeclarations("the build settings could not be read: \(SlimProvisioning.errorLine(of: "\(error)"))"))
        }
        guard read.exitCode == 0 else {
            return .failure(UnreadableDeclarations("the build settings could not be read: \(SlimProvisioning.errorLine(of: read.answer))"))
        }
        let files = ProjectSettings.schemeFiles(container: project.container, scheme: project.scheme, inBuildSettings: read.output)
        return ProjectSettings.declarations(inBuildSettings: read.output, schemeFiles: files)
    }

    /// `27.2` from `com.apple.CoreSimulator.SimRuntime.iOS-27-2`.
    static func osVersion(ofRuntime identifier: String) -> String {
        let tail = identifier.split(separator: ".").last.map(String.init) ?? identifier
        let parts = tail.split(separator: "-").dropFirst()
        return parts.isEmpty ? identifier : parts.joined(separator: ".")
    }

    private static func text(of source: ProfileSource) -> String {
        switch source {
        case .bundled:
            "bundled"
        case let .local(url):
            "local \(url.path)"
        }
    }
}

public extension SingleDeviceSlim {
    /// What a command prints and the exit code it ends with.
    struct Outcome: Error, Sendable, Equatable {
        public let exitCode: Int32
        public let verdict: Verdict
        public let text: String

        public init(exitCode: Int32, verdict: Verdict, text: String) {
            self.exitCode = exitCode
            self.verdict = verdict
            self.text = text
        }
    }

    /// The project the decision reads the declarations of.
    struct Project: Sendable, Equatable {
        public let scheme: String
        public let container: TestInvocation.Container?

        public init(scheme: String, container: TestInvocation.Container?) {
            self.scheme = scheme
            self.container = container
        }
    }
}

public extension SingleDeviceSlim.Outcome {
    /// The verdict as a word, for the usage log; `text` stays what the command prints.
    enum Verdict: String, Sendable, Codable, Equatable {
        case refused, notSlimmed, slimAtNextBoot, stockAtNextBoot, notRestored
        case stock, bootedNoOverride, slim, notSlim, slimUnverified, unreadable
    }
}

private extension SingleDeviceSlim {
    private struct Device {
        let runtime: String
        let state: String
    }

    struct Listing: Decodable {
        let devices: [String: [Entry]]
    }
}

private extension SingleDeviceSlim.Listing {
    struct Entry: Decodable {
        let udid: String
        let state: String
    }
}
