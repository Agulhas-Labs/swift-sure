//
// Copyright © Agulhas Labs
//

import Foundation

/// What a `swift test` run's event stream ended, per test target, read beside what it declared and what the console relayed: the record ``RunBundleCoverage`` judges a missing bundle tally against.
public struct RunStreamEndings: Sendable, Equatable {
    /// How many test functions the stream declared in each test target, by the target its identifiers name.
    public let declared: [String: Int]
    /// How many of those test functions the stream ended in each test target; a target it ended none of is absent.
    public let ended: [String: Int]
    /// Whether every test the stream started also ended, so no test process stopped partway through one.
    public let leftNoneUnfinished: Bool
    /// Whether the stream holds at least as many Swift Testing endings as the console relayed, so no ending the console printed is missing from it.
    public let holdsEveryConsoleEnding: Bool
}

extension RunStreamEndings {
    /// The endings of `stream` beside the console's `outcomes`, or `nil` where it declared no Swift Testing test or held an ending no test could be read for.
    static func of(_ stream: ShardEventStream, console outcomes: RunTestOutcomes) -> RunStreamEndings? {
        guard !stream.declared.isEmpty, stream.unreadable.isEmpty else {
            return nil
        }
        let recorded = stream.attempts.values.reduce(0) { $0 + $1.count }
        let relayed = outcomes.swiftTestingNames.reduce(0) { $0 + (outcomes.attempts[$1]?.count ?? 0) }
        return RunStreamEndings(
            declared: Dictionary(grouping: stream.declared, by: \.target).mapValues(\.count),
            ended: Dictionary(grouping: stream.attempts.keys, by: \.target).mapValues(\.count),
            leftNoneUnfinished: stream.unfinishedSources.isEmpty,
            holdsEveryConsoleEnding: recorded >= relayed
        )
    }
}
