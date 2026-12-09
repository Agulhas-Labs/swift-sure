//
// Copyright © Agulhas Labs
//

import Fieldwork
import Foundation
@testable import SiftCLI
import Testing

/// `swift-sure install` on a machine where only Claude Code has a configuration directory: Cursor (found by its app) and Codex (found by a binary on the PATH) default to no.
@Suite(.temporaryDirectories)
struct InstallUnconfiguredDefaultTests {
    private static let hookFiles: Set<String> = [".claude/settings.json", ".cursor/hooks.json", ".codex/hooks.json"]

    /// `~/.claude` there, `Cursor.app` in the applications directory, `codex` on the PATH.
    private static func claudeConfiguredOnly() throws -> InstallCommandHarness {
        let machine = try InstallCommandHarness(onPath: ["codex"], directories: [".claude"])
        try FileManager.default.createDirectory(at: machine.applications.appendingPathComponent("Cursor.app", isDirectory: true), withIntermediateDirectories: true)
        return machine
    }

    private func installed(_ machine: InstallCommandHarness) throws -> Set<String> {
        try Set(machine.files().keys).intersection(Self.hookFiles)
    }

    @Test
    func enterInstallsOnlyTheAgentWhoseConfigurationDirectoryExists() throws {
        let machine = try Self.claudeConfiguredOnly()

        let run = try machine.run([], answers: ["", "", ""])

        #expect(run.status == 0)
        let questions = Array(run.asked.prefix(3))
        #expect(questions[0] == InstallPrompt.question(.claude, tool: .sift))
        #expect(questions[0].hasSuffix("[Y/n]\u{20}"))
        for (question, name) in [(questions[1], "Cursor"), (questions[2], "Codex")] {
            #expect(question.contains("into \(name) (never set up here; found only "))
            #expect(question.hasSuffix(")? [y/N]\u{20}"))
        }
        #expect(try installed(machine) == [".claude/settings.json"])
    }

    @Test
    func yesToTheUnconfiguredAgentInstallsIt() throws {
        let machine = try Self.claudeConfiguredOnly()

        let run = try machine.run([], answers: ["", "y", ""])

        #expect(run.status == 0)
        #expect(try installed(machine) == [".claude/settings.json", ".cursor/hooks.json"])
    }

    @Test
    func yesFlagStillInstallsEveryAgentFound() throws {
        let machine = try Self.claudeConfiguredOnly()

        let run = try machine.run(["--yes"])

        #expect(run.status == 0)
        #expect(run.asked.isEmpty)
        #expect(try installed(machine) == Self.hookFiles)
    }
}
