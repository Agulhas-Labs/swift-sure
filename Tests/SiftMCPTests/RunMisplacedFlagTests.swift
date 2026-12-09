//
// Copyright © Agulhas Labs
//

import Foundation
@testable import SiftCLI
import Testing

/// Covers a `run` flag written after the `--` of a `swift` or `xcodebuild` command.
@Suite(.temporaryDirectories)
struct RunMisplacedFlagTests {
    typealias Fixture = RunWithoutCommandTests.Fixture

    @Test
    func aGuardAfterTheDashesIsRefusedWithWhereItGoes() throws {
        let fixture = try Fixture()
        let result = try fixture.sift(["run", "--without", "Sources", "--since", "HEAD", "--", "swift", "test", "--filter", "WidgetTests", "--guard", "theGridReflows"])

        #expect(result.status == 64)
        #expect(result.stderr.contains("run: --guard is swift-sure run's own flag, and after the -- it goes to swift: put it before the --: swift-sure run --guard <test> -- swift …"), "\(result.stderr)")
        #expect(!FileManager.default.fileExists(atPath: fixture.runLog.path), "nothing ran")
    }

    @Test
    func aValuedFormAndAFlagAfterAnXcodebuildCommandAreRefused() throws {
        let fixture = try Fixture()
        let valued = try fixture.sift(["run", "--", "xcodebuild", "test", "--proved=yes"])
        #expect(valued.status == 64)
        #expect(valued.stderr.contains("run: --proved is swift-sure run's own flag, and after the -- it goes to xcodebuild: put it before the --: swift-sure run --proved -- xcodebuild …"), "\(valued.stderr)")
        let flag = try fixture.sift(["run", "--", "/usr/bin/xcodebuild", "test", "--coverage"])
        #expect(flag.status == 64)
        #expect(flag.stderr.contains("run: --coverage is swift-sure run's own flag, and after the -- it goes to xcodebuild"), "\(flag.stderr)")
    }

    @Test
    func anotherCommandKeepsItsOwnWordsOfTheSameName() throws {
        let fixture = try Fixture()
        let result = try fixture.sift(["run", "--", "/bin/echo", "--since", "yesterday"])

        #expect(result.status == 0, "\(result.stdout)\(result.stderr)")
    }

    @Test
    func aSwiftRunProgramKeepsItsOwnWordsOfTheSameName() {
        #expect(RunMisplacedFlag.message(for: ["swift", "run", "gizmo", "--since", "yesterday"]) == nil)
        #expect(RunMisplacedFlag.message(for: ["swift", "test", "--since", "yesterday"]) != nil)
    }

    @Test
    func theTableNamesEveryOptionTheUsageLineDoes() {
        let usage = RunCommand.configuration.usage ?? ""
        var found = Set<String>()
        for word in usage.split(whereSeparator: { !($0.isLetter || $0 == "-") }) where word.hasPrefix("--") {
            found.insert(String(word))
        }

        #expect(!found.isEmpty)
        #expect(Set(RunMisplacedFlag.options.map(\.name)) == found)
    }
}
