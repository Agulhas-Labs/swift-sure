//
// Copyright © Agulhas Labs
//

import Foundation
@testable import SiftCore
import Testing

/// Pins the deadline the fixture build helper runs its child under: a child that outlives it is stopped with its whole group, and one that finishes in time is answered as before.
///
/// The stuck build that motivated it waited on a grandchild holding the inherited pipe, so the pipe's read could only end once that grandchild was gone; the first test's child starts exactly such a grandchild. Each call runs on a thread of its own, since the helper blocks for as long as its child runs.
@Suite(.temporaryDirectories)
struct FixtureBuildDeadlineTests {
    /// How long the stuck child's grandchild sleeps: far past the one-second limit, so a return well before it proves the deadline ended it.
    ///
    /// The return is timed on the helper's own thread, from just before the call to just after it. Timing it across the `await` would add however long the test waits for a cooperative thread to resume on, which a loaded suite has withheld for over fourteen seconds while the helper itself returned a few milliseconds after its deadline.
    private static let grandchildSleep = 40

    /// How many stuck children the first test starts before it fails for want of one that started its grandchild before the deadline: on a loaded machine a shell can be stopped before it gets that far.
    private static let attempts = 3

    /// A shell is the stand-in for a build; it finds its commands on this path.
    private static let environment = ["PATH": "/bin:/usr/bin"]

    @Test(.timeLimit(.minutes(1)))
    func aChildOutlivingTheLimitIsStoppedWithItsGrandchild() async throws {
        for attempt in 1 ... Self.attempts {
            let directory = try TemporaryDirectory.make("stuck-build")
            let childFile = directory.appendingPathComponent("child.pid")
            let grandchildFile = directory.appendingPathComponent("grandchild.pid")
            let script = "echo $$ > '\(childFile.path)'; sleep \(Self.grandchildSleep) & echo $! > '\(grandchildFile.path)'; wait"
            let arguments = ["-c", script]

            let (result, elapsed) = await Self.onItsOwnThread {
                let started = ContinuousClock.now
                let result = Result { try TestSources.runBounded(URL(fileURLWithPath: "/bin/sh"), arguments: arguments, environment: Self.environment, within: 1) }
                return (result, ContinuousClock.now - started)
            }

            let pids = [Self.pid(in: childFile), Self.pid(in: grandchildFile)].compactMap(\.self)
            defer { Self.endIfRunning(pids) }
            #expect(elapsed < .seconds(Self.grandchildSleep / 2), "the helper returned after \(elapsed), not at its deadline")
            let error = try #require(Self.failure(of: result), "the helper returned instead of throwing at its deadline")
            #expect(error.contains("did not finish within 1 s in test, and was stopped"))
            #expect(error.contains((["/bin/sh"] + arguments).joined(separator: " ")))
            for pid in pids {
                #expect(Self.isGone(pid), "the script's process \(pid) is still running")
            }
            if pids.count == 2 {
                return
            }
            #expect(attempt < Self.attempts, "no child of \(Self.attempts) attempts started its grandchild before the deadline")
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func aChildFinishingInTimeAnswersWhatItPrinted() async throws {
        let result = await Self.onItsOwnThread {
            Result { try TestSources.runBounded(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "echo built; echo warned >&2"], environment: Self.environment, within: 30) }
        }
        let output = try String(data: result.get(), encoding: .utf8)

        #expect(output == "built\nwarned\n")
    }

    @Test(.timeLimit(.minutes(1)))
    func aChildFailingInTimeThrowsTheFailureNotTheDeadline() async throws {
        let result = await Self.onItsOwnThread {
            Result { try TestSources.runBounded(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "echo broken; exit 3"], environment: Self.environment, within: 30) }
        }
        let error = try #require(Self.failure(of: result), "a child that exited 3 was answered as a success")

        #expect(error == "sh -c failed in test: broken\n")
    }
}

private extension FixtureBuildDeadlineTests {
    /// Runs `body` on a dedicated thread and suspends until it returns, so the blocking helper never parks a cooperative thread.
    static func onItsOwnThread<Value: Sendable>(_ body: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { continuation in
            let thread = Thread {
                continuation.resume(returning: body())
            }
            thread.name = "swift-sure.tests.fixture-build-deadline"
            thread.start()
        }
    }

    /// The message of the error `result` holds, or `nil` where it holds a value.
    static func failure(of result: Result<Data, any Error>) -> String? {
        guard case let .failure(error) = result else { return nil }
        return (error as? GitError)?.message ?? "\(error)"
    }

    /// The pid the script wrote to `file`, if it wrote one.
    static func pid(in file: URL) -> pid_t? {
        (try? String(contentsOf: file, encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    /// Whether `pid` names no process, polled for up to five seconds: an orphaned grandchild is reaped by the system, not by the helper, a moment after it dies.
    static func isGone(_ pid: pid_t) -> Bool {
        let until = Date(timeIntervalSinceNow: 5)
        while true {
            errno = 0
            if kill(pid, 0) == -1, errno == ESRCH {
                return true
            }
            guard Date() < until else { return false }
            usleep(20000)
        }
    }

    /// Kills whichever of `pids` the test's script started and the helper left running.
    static func endIfRunning(_ pids: [pid_t]) {
        for pid in pids where pid > 1 && kill(pid, 0) == 0 {
            kill(pid, SIGKILL)
        }
    }
}
