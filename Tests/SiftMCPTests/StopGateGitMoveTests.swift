//
// Copyright © Agulhas Labs
//

import Foundation
import SiftCore
@testable import SiftMCP
import Testing

/// A `Bash` call that only moves `HEAD` checks files out rather than editing them, so the `Stop` gate does not count what changed while it ran.
@Suite(.temporaryDirectories)
struct StopGateGitMoveTests {
    /// What the hook printed for a transcript whose one `Bash` call ran `command` in the repository while `Depot.swift` changed.
    private func printed(_ command: (StopGateFixture) -> String) async throws -> String {
        let fixture = try StopGateFixture()
        try await Task.sleep(for: .milliseconds(50))
        let now = Date()
        try "struct Depot { var a = 1 }\n".write(toFile: fixture.depot, atomically: true, encoding: .utf8)
        let transcript = try fixture.transcript([
            StopGateFixture.bash("t1", command: command(fixture), cwd: fixture.repo.path, at: now),
            StopGateFixture.result("t1", at: now.addingTimeInterval(5)),
        ])
        return await fixture.hook(["transcript_path": transcript])
    }

    @Test(arguments: [
        "git merge --ff-only origin/main",
        "git pull --rebase",
        "git checkout main",
        "git -C REPO switch main",
        "cd REPO && git reset --hard HEAD~1",
        "git fetch origin && git rebase origin/main",
        "git checkout main Sources/App/Depot.swift",
        "git pull 2>&1",
    ])
    func aCallThatOnlyMovesHeadDoesNotBlock(command: String) async throws {
        let printed = try await printed { command.replacingOccurrences(of: "REPO", with: $0.repo.path) }

        #expect(printed.isEmpty)
    }

    @Test(arguments: [
        "git checkout -- Sources/App/Depot.swift",
        "git checkout main -- Sources/App/Depot.swift",
        "git stash pop",
        "git restore Sources/App/Depot.swift",
        "git pull && sed -i '' s/a/b/ Sources/App/Depot.swift",
        "git merge origin/main | tail -5",
    ])
    func aCallThatAlsoEditsStillBlocks(command: String) async throws {
        let reason = try #require(try await StopGateFixture.blockReason(of: printed { _ in command }))

        #expect(reason.contains("1 Swift file (Depot.swift)"))
    }

    @Test(arguments: [
        "git pull --autostash",
        "git rebase --autostash origin/main",
        "git merge --autostash origin/main",
        "git rebase -x 'swift build' origin/main",
        "git rebase --exec='swift build' origin/main",
        "git checkout -m main",
        "git checkout --merge main",
        "git checkout --ours Sources/App/Depot.swift",
        "git checkout --theirs Sources/App/Depot.swift",
        "git checkout -p main",
        "git checkout --patch main",
        "git switch -m main",
        "git switch --merge main",
        "git switch --conflict=diff3 main",
        "git merge $(git rev-parse origin/main)",
        "git merge `git rev-parse origin/main`",
        "git merge origin/main > merge.log",
    ])
    func aMoveThatAlsoWritesFilesStillBlocks(command: String) async throws {
        let reason = try #require(try await StopGateFixture.blockReason(of: printed { _ in command }))

        #expect(reason.contains("1 Swift file (Depot.swift)"))
    }
}
