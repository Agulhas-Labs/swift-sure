//
// Copyright © Agulhas Labs
//

import Foundation
@testable import SiftMCP
import Testing

/// The Stop block never names `swift build` for a file an Xcode project owns, and names it as before for the package's files.
@Suite(.temporaryDirectories)
struct StopGateXcodeProjectTests {
    private static var build: String {
        "swift-sure run -- xcodebuild -scheme Gizmo -destination 'generic/platform=iOS Simulator' build"
    }

    private func directory(_ path: String, in fixture: StopGateFixture) throws {
        try FileManager.default.createDirectory(at: fixture.repo.appendingPathComponent(path), withIntermediateDirectories: true)
    }

    private func write(_ path: String, in fixture: StopGateFixture, _ text: String = "") throws {
        let url = fixture.repo.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    /// The block's reason after the session edited `paths` (repository-relative), with an xcodebuild of its own first where `session`.
    private func block(_ fixture: StopGateFixture, edited paths: [String], session: Bool = false) async throws -> String? {
        var lines: [[String: Any]] = []
        if session {
            lines += [StopGateFixture.bash("t0", command: Self.build, cwd: fixture.repo.path), StopGateFixture.result("t0", failed: true)]
        }
        for (index, path) in paths.enumerated() {
            let file = try fixture.file(path)
            lines += [StopGateFixture.edit("t\(index + 1)", path: file), StopGateFixture.result("t\(index + 1)")]
        }
        let transcript = try fixture.transcript(lines)
        return try await StopGateFixture.blockReason(of: fixture.hook(["transcript_path": transcript]))
    }

    @Test
    func anEditUnderAnXcodeprojNamesTheProjectAndNotSwiftBuild() async throws {
        let fixture = try StopGateFixture()
        try directory("Fixtures/Gizmo/Gizmo.xcodeproj", in: fixture)

        let reason = try #require(try await block(fixture, edited: ["Fixtures/Gizmo/Gizmo/Tabs.swift"]))

        #expect(reason.contains("Tabs.swift belongs to the Xcode project Fixtures/Gizmo/Gizmo.xcodeproj, which `swift build` does not compile."))
        #expect(reason.contains("does not compile"))
        #expect(!reason.contains("run -- swift build"))
    }

    @Test
    func anEditUnderAProjectYmlNamesTheProjectFile() async throws {
        let fixture = try StopGateFixture()
        try write("Fixtures/Gizmo/project.yml", in: fixture, "name: Gizmo\n")

        let reason = try #require(try await block(fixture, edited: ["Fixtures/Gizmo/Gizmo/Tabs.swift"]))

        #expect(reason.contains("Tabs.swift belongs to the Xcode project Fixtures/Gizmo/project.yml, which `swift build` does not compile."))
        #expect(!reason.contains("run -- swift build"))
    }

    @Test
    func aMixedEditNamesSwiftBuildForThePackageFileAndTheProjectForTheOther() async throws {
        let fixture = try StopGateFixture()
        try directory("Fixtures/Gizmo/Gizmo.xcodeproj", in: fixture)

        let reason = try #require(try await block(fixture, edited: ["Sources/Depot/Probe.swift", "Fixtures/Gizmo/Gizmo/Tabs.swift"]))

        #expect(reason.contains("-- swift build` and fix what it reports. Tabs.swift belongs"))
        #expect(reason.contains("Tabs.swift belongs to the Xcode project Fixtures/Gizmo/Gizmo.xcodeproj, which `swift build` does not compile."))
    }

    @Test
    func severalOwnedFilesReadBelongInOneSentence() async throws {
        let fixture = try StopGateFixture()
        try directory("Fixtures/Gizmo/Gizmo.xcodeproj", in: fixture)

        let reason = try #require(try await block(fixture, edited: ["Fixtures/Gizmo/Gizmo/Tabs.swift", "Fixtures/Gizmo/Gizmo/More.swift"]))

        #expect(reason.contains("Tabs.swift, More.swift belong to the Xcode project Fixtures/Gizmo/Gizmo.xcodeproj, which"))
    }

    @Test
    func aRepositoryWithoutARootManifestStaysSilentForAnEditUnderAProject() async throws {
        let fixture = try StopGateFixture(package: false)
        try directory("App/App.xcodeproj", in: fixture)

        let reason = try await block(fixture, edited: ["App/App/Tabs.swift"])

        #expect(reason == nil)
    }

    @Test
    func aSessionXcodebuildStillWinsForAProjectOwnedEdit() async throws {
        let fixture = try StopGateFixture()
        try directory("Fixtures/Gizmo/Gizmo.xcodeproj", in: fixture)

        let reason = try #require(try await block(fixture, edited: ["Fixtures/Gizmo/Gizmo/Tabs.swift"], session: true))

        #expect(reason.contains("`\(Self.build)` and"))
        #expect(!reason.contains("belongs to the Xcode project"))
    }

    @Test
    func aNearerPackageInsideTheProjectDirectoryKeepsSwiftBuild() async throws {
        let fixture = try StopGateFixture()
        try directory("Fixtures/Gizmo/Gizmo.xcodeproj", in: fixture)
        try write("Fixtures/Gizmo/Kit/Package.swift", in: fixture, "// swift-tools-version:6.0\n")

        let reason = try #require(try await block(fixture, edited: ["Fixtures/Gizmo/Kit/Sources/Kit/Tabs.swift"]))

        #expect(reason.contains("-- swift build`"))
        #expect(!reason.contains("belongs to the Xcode project"))
    }

    @Test
    func anXcodeprojAtTheRepositoryRootChangesNothing() async throws {
        let fixture = try StopGateFixture()
        try directory("Depot.xcodeproj", in: fixture)

        let reason = try #require(try await block(fixture, edited: ["Sources/Depot/Probe.swift"]))

        #expect(reason.contains("-- swift build`"))
        #expect(!reason.contains("belongs to the Xcode project"))
    }

    @Test
    func aPlainPackageEditStillNamesSwiftBuild() async throws {
        let fixture = try StopGateFixture()

        let reason = try #require(try await block(fixture, edited: ["Sources/Depot/Probe.swift"]))

        #expect(reason.contains("-- swift build` and fix what it reports before reporting done."))
    }
}
