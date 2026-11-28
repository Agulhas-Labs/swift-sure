//
// Copyright © Agulhas Labs
//

import Fieldwork
import Foundation
@testable import SiftCore
import SimulatorServices
import Testing

/// Covers `sim slim`, `sim stock` and `sim status` on one device, with `simctl`, the profile lookup, the settings read and the read-back answered from memory and the override written under a temporary root.
struct SingleDeviceSlimTests {
    static var udid: String {
        "11111111-2222-3333-4444-555555555555"
    }

    static var runtime: String {
        "com.apple.CoreSimulator.SimRuntime.iOS-27-0"
    }

    /// The settings of one application target that declares nothing.
    static var settings: TestRunEnvironment.Launched {
        let target = ["target": "Gizmo", "buildSettings": ["PRODUCT_TYPE": "com.apple.product-type.application"]] as [String: Any]
        return TestRunEnvironment.Launched(exitCode: 0, answer: "", output: (try? JSONSerialization.data(withJSONObject: [target])) ?? Data())
    }

    /// Four services: three the profile disables and one the runtime needs.
    static var profile: ServiceProfile {
        func entry(_ label: String, _ disposition: Disposition) -> ServiceEntry {
            ServiceEntry(label: label, domain: .daemon, start: .onDemand, ranAtBoot: true, peakFootprintMB: nil, cpuSeconds: nil, disposition: disposition)
        }
        return ServiceProfile(
            profileVersion: 1,
            runtime: ProfileRuntime(identifier: runtime, version: "27.0", build: "24A000"),
            deviceType: "com.apple.CoreSimulator.SimDeviceType.iPhone-17",
            generated: "2026-10-01",
            method: ProfileMethod(costWindowSeconds: 60, footprintThresholdMB: 1, cpuThresholdSeconds: 1, checks: []),
            services: [entry("com.gizmo.a", .disable), entry("com.gizmo.b", .disable), entry("com.gizmo.c", .disable), entry("com.gizmo.core", .core)],
            capabilities: [:]
        )
    }

    /// A booted device is refused with the command that shuts it down, and nothing is written.
    @Test
    func aBootedDeviceIsRefused() throws {
        let fixture = try Fixture(state: "Booted")
        defer { fixture.remove() }

        let outcome = fixture.slim().slim(udid: Self.udid, project: fixture.project, require: false)

        #expect(outcome == SingleDeviceSlim.Outcome(exitCode: 1, verdict: .refused, text: "refused: \(Self.udid) is booted; launchd reads the switch-off at boot. Shut it down first: xcrun simctl shutdown \(Self.udid)"))
        #expect(try fixture.overrides.labels(for: Self.udid) == [])
    }

    /// A device simctl does not list is refused.
    @Test
    func anUnknownDeviceIsRefused() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let other = "99999999-2222-3333-4444-555555555555"

        let outcome = fixture.slim().slim(udid: other, project: fixture.project, require: false)

        #expect(outcome == SingleDeviceSlim.Outcome(exitCode: 1, verdict: .refused, text: "refused: \(other) is not a device simctl lists"))
    }

    /// A slim decision writes the plan's disabled services and prints the shard wording with the profile's source.
    @Test
    func aSlimDecisionWritesThePlanAndSaysBundled() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }

        let outcome = fixture.slim().slim(udid: Self.udid, project: fixture.project, require: false)

        #expect(outcome == SingleDeviceSlim.Outcome(exitCode: 0, verdict: .slimAtNextBoot, text: "\(Self.udid): slim at next boot: 3 of 4 services off (iOS 27.0, profile v1, bundled), kept for the project: nothing"))
        #expect(try fixture.overrides.labels(for: Self.udid) == ["com.gizmo.a", "com.gizmo.b", "com.gizmo.c"])
    }

    /// A local profile is named by its path.
    @Test
    func aLocalProfileNamesItsPath() throws {
        var fixture = try Fixture()
        defer { fixture.remove() }
        fixture.resolution = .found(SingleDeviceSlimTests.profile, .local(URL(fileURLWithPath: "/tmp/p/runtime.json")))

        let outcome = fixture.slim().slim(udid: Self.udid, project: fixture.project, require: false)

        #expect(outcome.text == "\(Self.udid): slim at next boot: 3 of 4 services off (iOS 27.0, profile v1, local /tmp/p/runtime.json), kept for the project: nothing")
    }

    /// No profile leaves the device stock, writes nothing and still exits 0.
    @Test
    func noProfileIsNotSlimmedAndExitsZero() throws {
        var fixture = try Fixture()
        defer { fixture.remove() }
        fixture.resolution = .none

        let outcome = fixture.slim().slim(udid: Self.udid, project: fixture.project, require: false)

        #expect(outcome == SingleDeviceSlim.Outcome(exitCode: 0, verdict: .notSlimmed, text: "\(Self.udid): not slimmed: no service profile for iOS 27.0"))
        #expect(try fixture.overrides.labels(for: Self.udid) == [])
    }

    /// An unreadable local profile says why.
    @Test
    func anUnreadableLocalProfileSaysWhy() throws {
        var fixture = try Fixture()
        defer { fixture.remove() }
        fixture.resolution = .unreadable(URL(fileURLWithPath: "/tmp/p/runtime.json"), "it is in a newer format")

        let outcome = fixture.slim().slim(udid: Self.udid, project: fixture.project, require: false)

        #expect(outcome == SingleDeviceSlim.Outcome(exitCode: 0, verdict: .notSlimmed, text: "\(Self.udid): not slimmed: the local profile /tmp/p/runtime.json was refused: it is in a newer format"))
    }

    /// `--require` makes the stock decision exit 1.
    @Test
    func requireMakesAStockDecisionFail() throws {
        var fixture = try Fixture()
        defer { fixture.remove() }
        fixture.resolution = .none

        let outcome = fixture.slim().slim(udid: Self.udid, project: fixture.project, require: true)

        #expect(outcome == SingleDeviceSlim.Outcome(exitCode: 1, verdict: .notSlimmed, text: "\(Self.udid): not slimmed: no service profile for iOS 27.0"))
    }

    /// Unreadable declarations leave the device stock and name the reason.
    @Test
    func unreadableDeclarationsAreNotSlimmed() throws {
        var fixture = try Fixture()
        defer { fixture.remove() }
        fixture.settings = TestRunEnvironment.Launched(exitCode: 1, answer: "xcodebuild: error: no scheme", output: Data())

        let outcome = fixture.slim().slim(udid: Self.udid, project: fixture.project, require: false)

        #expect(outcome == SingleDeviceSlim.Outcome(exitCode: 0, verdict: .notSlimmed, text: "\(Self.udid): not slimmed: the project's declarations could not be read (the build settings could not be read: xcodebuild: error: no scheme)"))
        #expect(try fixture.overrides.labels(for: Self.udid) == [])
    }

    /// `stock` puts back what `slim` wrote, keeps a foreign entry, and counts what it put back.
    @Test
    func stockRestoresWhatSlimWroteAndKeepsForeignEntries() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let directory = try fixture.overrides.directory(for: Self.udid)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["com.foreign": true], format: .xml, options: 0).write(to: directory.appendingPathComponent("disabled.plist"))
        _ = fixture.slim().slim(udid: Self.udid, project: fixture.project, require: false)
        #expect(try fixture.overrides.labels(for: Self.udid).count == 4)

        let outcome = fixture.slim().stock(udid: Self.udid)

        #expect(outcome == SingleDeviceSlim.Outcome(exitCode: 0, verdict: .stockAtNextBoot, text: "\(Self.udid): stock at next boot: put back 3 services"))
        #expect(try fixture.overrides.labels(for: Self.udid) == ["com.foreign"])
        #expect(fixture.slim().stock(udid: Self.udid).text == "\(Self.udid): stock at next boot: nothing to put back")
    }

    /// `stock` refuses a booted device in the words `slim` does.
    @Test
    func stockRefusesABootedDevice() throws {
        let fixture = try Fixture(state: "Booted")
        defer { fixture.remove() }

        let outcome = fixture.slim().stock(udid: Self.udid)

        #expect(outcome == SingleDeviceSlim.Outcome(exitCode: 1, verdict: .refused, text: "refused: \(Self.udid) is booted; launchd reads it at boot. Shut it down first: xcrun simctl shutdown \(Self.udid)"))
    }

    /// A shut-down device is `stock` or `slim at next boot`.
    @Test
    func statusOfAShutDownDevice() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        #expect(fixture.slim().status(udid: Self.udid).text == "\(Self.udid): stock")

        _ = fixture.slim().slim(udid: Self.udid, project: fixture.project, require: false)

        #expect(fixture.slim().status(udid: Self.udid) == SingleDeviceSlim.Outcome(exitCode: 0, verdict: .slimAtNextBoot, text: "\(Self.udid): slim at next boot: 3 services"))
    }

    /// A stock decision after an earlier slim puts that slim back, and says how many services it put back.
    @Test
    func aLaterStockDecisionPutsAnEarlierSlimBack() throws {
        var fixture = try Fixture()
        defer { fixture.remove() }
        _ = fixture.slim().slim(udid: Self.udid, project: fixture.project, require: false)
        #expect(try fixture.overrides.ownedLabels(for: Self.udid).count == 3)
        fixture.resolution = .none

        let outcome = fixture.slim().slim(udid: Self.udid, project: fixture.project, require: false)

        #expect(outcome == SingleDeviceSlim.Outcome(exitCode: 0, verdict: .notSlimmed, text: "\(Self.udid): not slimmed: no service profile for iOS 27.0; put back 3 services from an earlier slim"))
        #expect(try fixture.overrides.ownedLabels(for: Self.udid) == [])
    }

    /// `status` counts only what this library switched off, not a foreign entry in the same file.
    @Test
    func statusIgnoresAForeignEntry() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let directory = try fixture.overrides.directory(for: Self.udid)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["com.foreign": true], format: .xml, options: 0).write(to: directory.appendingPathComponent("disabled.plist"))
        #expect(fixture.slim().status(udid: Self.udid).text == "\(Self.udid): stock")

        _ = fixture.slim().slim(udid: Self.udid, project: fixture.project, require: false)

        #expect(fixture.slim().status(udid: Self.udid).text == "\(Self.udid): slim at next boot: 3 services")
    }

    /// A udid given in lowercase finds the device simctl lists in uppercase.
    @Test
    func aLowercaseUDIDFindsTheDevice() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let upper = "AAAAAAAA-2222-3333-4444-555555555555"

        #expect(fixture.slim(udid: upper).status(udid: upper.lowercased()).text == "\(upper.lowercased()): stock")
    }

    /// A booted device whose runtime lists every written label is slim, read back.
    @Test
    func statusOfABootedDeviceFullyReadBack() throws {
        var fixture = try Fixture(state: "Booted")
        defer { fixture.remove() }
        try fixture.overrides.write(["com.gizmo.a", "com.gizmo.b", "com.gizmo.c"], for: Self.udid)
        fixture.readBack = ["com.gizmo.a", "com.gizmo.b", "com.gizmo.c", "com.other"]

        #expect(fixture.slim().status(udid: Self.udid).text == "\(Self.udid): slim: 3 of 3 switched off (read back)")
    }

    /// A booted device whose runtime lists fewer is not slim, and a failed read-back is unverified.
    @Test
    func statusOfABootedDevicePartlyReadBack() throws {
        var fixture = try Fixture(state: "Booted")
        defer { fixture.remove() }
        try fixture.overrides.write(["com.gizmo.a", "com.gizmo.b", "com.gizmo.c"], for: Self.udid)
        fixture.readBack = ["com.gizmo.a"]

        #expect(fixture.slim().status(udid: Self.udid).text == "\(Self.udid): not slim: the runtime did not apply the override (1 of 3 read back)")

        fixture.readBack = nil
        #expect(fixture.slim().status(udid: Self.udid).text.hasPrefix("\(Self.udid): slim, unverified: "))
    }

    /// Every status path names its verdict, and the booted ones are told apart by what the read-back found.
    @Test
    func statusNamesItsVerdictOnEveryPath() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        #expect(fixture.slim().status(udid: Self.udid).verdict == .stock)
        try fixture.overrides.write(["com.gizmo.a", "com.gizmo.b", "com.gizmo.c"], for: Self.udid)
        #expect(fixture.slim().status(udid: Self.udid).verdict == .slimAtNextBoot)

        var booted = try Fixture(state: "Booted")
        defer { booted.remove() }
        #expect(booted.slim().status(udid: Self.udid).verdict == .bootedNoOverride)
        try booted.overrides.write(["com.gizmo.a", "com.gizmo.b", "com.gizmo.c"], for: Self.udid)
        booted.readBack = ["com.gizmo.a", "com.gizmo.b", "com.gizmo.c"]
        #expect(booted.slim().status(udid: Self.udid).verdict == .slim)
        booted.readBack = ["com.gizmo.a"]
        #expect(booted.slim().status(udid: Self.udid).verdict == .notSlim)
        booted.readBack = nil
        #expect(booted.slim().status(udid: Self.udid).verdict == .slimUnverified)
    }

    /// An override file that cannot be read as one is told apart from every slim decision: status says `unreadable`, stock `notRestored`, and a slim that cannot write or put back says the not-slimmed verdict with exit 1.
    @Test
    func anUnreadableOverrideNamesItsVerdictOnEveryCommand() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let directory = try fixture.overrides.directory(for: Self.udid)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not a property list".utf8).write(to: directory.appendingPathComponent("fieldwork-disabled.plist"))

        let status = fixture.slim().status(udid: Self.udid)
        #expect(status.verdict == .unreadable)
        #expect(status.exitCode == 1)
        let stock = fixture.slim().stock(udid: Self.udid)
        #expect(stock.verdict == .notRestored)
        #expect(stock.exitCode == 1)
        let slim = fixture.slim().slim(udid: Self.udid, project: fixture.project, require: false)
        #expect(slim.verdict == .notSlimmed)
        #expect(slim.exitCode == 1)
        #expect(slim.text.contains("the override could not be written"))

        var stockDecision = fixture
        stockDecision.resolution = .none
        let earlier = stockDecision.slim().slim(udid: Self.udid, project: fixture.project, require: false)
        #expect(earlier.verdict == .notSlimmed)
        #expect(earlier.exitCode == 1)
        #expect(earlier.text.contains("an earlier slim could not be put back"))
    }

    /// A stock decision on a shut-down device says it is stock at the next boot, and an unknown device is refused.
    @Test
    func stockAndAnUnknownStatusNameTheirVerdicts() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }

        #expect(fixture.slim().stock(udid: Self.udid).verdict == .stockAtNextBoot)
        #expect(fixture.slim().status(udid: "99999999-2222-3333-4444-555555555555").verdict == .refused)
    }
}

extension SingleDeviceSlimTests {
    struct Fixture {
        let root: URL
        let state: String
        var resolution: ProfileResolution = .found(SingleDeviceSlimTests.profile, .bundled)
        var settings = SingleDeviceSlimTests.settings
        var readBack: Set<String>?

        var overrides: DisabledServicesOverride {
            DisabledServicesOverride(root: root)
        }

        var project: SingleDeviceSlim.Project {
            SingleDeviceSlim.Project(scheme: "Gizmo", container: nil)
        }

        init(state: String = "Shutdown") throws {
            self.state = state
            root = FileManager.default.temporaryDirectory.appendingPathComponent("single-device-slim-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }

        func remove() {
            try? FileManager.default.removeItem(at: root)
        }

        func slim(udid: String = SingleDeviceSlimTests.udid) -> SingleDeviceSlim {
            let listing = """
            { "devices": { "\(SingleDeviceSlimTests.runtime)": [{ "udid": "\(udid)", "state": "\(state)", "name": "iPhone 17" }] } }
            """
            let resolution = resolution
            let settings = settings
            let readBack = readBack
            return SingleDeviceSlim(
                simctl: { _, _ in Subprocess.Output(succeeded: true, standardOutput: listing) },
                overrides: overrides,
                profile: { _ in resolution },
                settings: { _ in settings },
                readBack: { _ in
                    guard let readBack else {
                        throw SimulatorServicesError.invalidUDID("read-back refused")
                    }
                    return readBack
                }
            )
        }
    }
}
