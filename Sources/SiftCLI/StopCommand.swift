//
// Copyright © Agulhas Labs
//

import ArgumentParser
import Fieldwork
import Foundation
import SiftCore
import SiftMCP

/// `swift-sure stop` — the body of the Claude Code `Stop` and `SubagentStop` hooks, run when a context is about to end its turn.
///
/// One command for both events, reading which one fired from the payload's `hook_event_name`. It holds to the other hooks' invariants: it always exits 0, prints nothing unless it blocks, and gives up in silence past its budget.
struct StopCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "stop",
            abstract: "Send a context that edited Swift back to build it before it stops (Stop and SubagentStop hook).",
            discussion: """
            Reads the hook's payload on stdin. When the stopping context — the session, or the subagent for SubagentStop — made a successful Write, Edit or MultiEdit of a .swift file or another build input (a build setting, a plist, a C source) since its last green `\(ProductName.current.binary) run` build or test, and no green \(ProductName.current.binary) run is on record for the repository's tree as it stands (the record `\(ProductName.current.binary) run --proved` reads), it blocks the stop once with the command to run, always a build, named to run in that checkout without moving your shell: `\(ProductName.current.binary) run --root <checkout> -- swift build` where a Package.swift sits at the root (bare where you already stand there), else `\(ProductName.current.binary) run --root <checkout> -- swift build --package-path <dir>` for the package below a root without one that encloses the edit (one build per package, joined with &&; none where one of them leaves macOS out), else the `\(ProductName.current.binary) run` xcodebuild command as you wrote it with `--root <the directory it ran in>`, or the command alone where the line leaves its directory unknown. A file an Xcode project owns (an .xcodeproj or project.yml in a directory above it, before any Package.swift) is never given swift build: with no xcodebuild of the session, the block names the project and asks for its xcodebuild build. A `\(ProductName.current.binary) run` of that same tree still going (a progress file under \(ProductName.current.directoryName)/progress/ with a heartbeat under 5 s old) lets the stop through; one of an earlier tree makes the block say to run again once it ends.

            Otherwise silent: for a context that edited no build input, with stop_hook_active set, a second time for the same context and tree, where no command can be named, past a one-second budget, and on any error. \(EnvironmentVariable.noAdvice.name) turns it off, as it does the other hooks.
            """
        )
    }

    func run() {
        let disabled = EnvironmentVariable.noAdvice.value(in: ProcessInfo.processInfo.environment) ?? ""
        guard disabled.isEmpty else { return }
        let payload = Self.hookPayload()
        guard !CursorHookPayload.recognises(payload) else { return }
        Self.answer(to: payload, timeBudget: Self.timeBudget())
    }

    /// A test seam, inert unless `SWIFT_SURE_TEST_HOOK_BUDGET` holds a number of seconds: that is the hook's budget in place of ``StopBuildGate/timeBudget``.
    ///
    /// The post-tool-use hook's seam, read the same way, so a test that spawns the built binary on a loaded machine is not answered by a budget the machine's load spent. Nothing outside a test sets the variable; an absent or unparsable value leaves the real budget.
    static func timeBudget(environment: [String: String] = ProcessInfo.processInfo.environment) -> TimeInterval {
        EnvironmentVariable.testHookBudget.value(in: environment).flatMap(Double.init) ?? StopBuildGate.timeBudget
    }

    /// Everything the hook does with one payload: the block, printed to `output`, or nothing.
    ///
    /// Judged off the calling thread and waited on for `timeBudget` at most, so a slow git or a huge transcript lets the stop go through rather than holding the session.
    ///
    /// One ``RootDiscovery`` serves the whole judgement — the one the caller bound, else a fresh one — so the transcript's reading and the repositories it names ask git about each directory once between them, rather than once per directory and again per file.
    static func answer(
        to payload: [String: Any],
        output: CommandOutput = .standard,
        marks: HookMarks = .standard(),
        timeBudget: TimeInterval = StopBuildGate.timeBudget,
        now: Date = Date(),
        processStart: @escaping @Sendable (Int32) -> Date? = StopBuildGate.processStart(of:)
    ) {
        let input = ResultBox<[String: Any]>()
        input.value = payload
        let result = ResultBox<String>()
        let finished = DispatchSemaphore(value: 0)
        // A task-local does not cross onto a dispatch queue, so the discovery is carried across by hand.
        let roots = RootDiscovery.current ?? RootDiscovery()
        DispatchQueue.global().async {
            result.value = RootDiscovery.$current.withValue(roots) {
                input.value.flatMap { StopBuildGate.reason(for: $0, marks: marks, now: now, processStart: processStart) }
            }
            finished.signal()
        }
        guard finished.wait(timeout: .now() + timeBudget) == .success,
              let reason = result.value,
              let json = HookOutput.stopBlock(reason: reason)
        else {
            return
        }
        output.emit(json)
    }

    /// The `Stop` or `SubagentStop` payload Claude Code writes to the hook's stdin.
    ///
    /// Guarded by `isatty` so running this by hand returns immediately instead of blocking on a read that will never be satisfied.
    private static func hookPayload() -> [String: Any] {
        guard isatty(FileHandle.standardInput.fileDescriptor) == 0,
              let data = try? FileHandle.standardInput.readToEnd(), !data.isEmpty,
              let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return [:]
        }
        return payload
    }
}
