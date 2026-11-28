//
// Copyright © Agulhas Labs
//

import Foundation

/// The statements of a shell line of several, each with the directory it runs in, for the hook to judge one by one and amend the line where a statement is answered alone.
///
/// Only a plain sequence is read: statements joined by `;`, `&&` or line breaks, with nothing after the last. A substitution or backtick, a subshell or brace group, a compound opener, a statement that replaces or ends the shell, any other join (`||`, `&`), a `cd` this cannot follow and a line the shell would not run as written are no sequence, and the line keeps the reading it always had.
public struct CompoundLineLegs {
    /// The legs of `command` run from `directory` — every statement but a `cd`, which moves where the ones after it run — or `nil` where `command` is no plain sequence of two statements or more.
    public static func legs(of command: String, in directory: String?) -> [Leg]? {
        guard !command.contains("$("), !command.contains("`"), !ShellSyntax.isIncomplete(command) else { return nil }
        let statements = ShellSyntax.statementRanges(of: command)
        guard statements.count > 1, let last = statements.last,
              command[last.range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !statements.contains(where: { InPlaceShape.isCompoundMarker($0.statement) || InPlaceShape.replacesTheShell($0.statement) }),
              InPlaceShape.joints(of: command, between: statements).allSatisfy(InPlaceShape.sequences)
        else {
            return nil
        }
        var directory = directory
        var legs: [Leg] = []
        for statement in statements {
            if InPlaceShape.movesDirectory(statement.statement) {
                guard let moved = InPlaceShape.changeOfDirectory(statement.statement), let resolved = InPlaceShape.resolve(moved, against: directory),
                      CompoundLine.isDirectory(resolved)
                else {
                    return nil
                }
                directory = resolved
                continue
            }
            // The statement without the blanks around it, so a replacement keeps the spacing the line was written with.
            let text = command[statement.range]
            guard let start = text.firstIndex(where: { !$0.isWhitespace }), let end = text.lastIndex(where: { !$0.isWhitespace }) else { continue }
            let range = start ..< text.index(after: end)
            legs.append(Leg(statement: String(command[range]), range: range, directory: InPlaceShape.operandDirectory(directory, reading: String(command[range]))))
        }
        return legs
    }

    /// `command` with the text of each leg in `replacements` put in place of that leg, every other byte kept as written.
    public static func line(_ command: String, replacing replacements: [(leg: Leg, with: String)]) -> String {
        var line = ""
        var cursor = command.startIndex
        for (leg, text) in replacements.sorted(by: { $0.leg.range.lowerBound < $1.leg.range.lowerBound }) {
            line += command[cursor ..< leg.range.lowerBound] + text
            cursor = leg.range.upperBound
        }
        return line + command[cursor...]
    }
}

public extension CompoundLineLegs {
    /// One statement of a line: its text, where it sits in the line, and the directory its relative operands resolve against.
    struct Leg: Sendable {
        /// The statement as the line spells it.
        public let statement: String
        /// Where the statement sits in the line it was read from.
        public let range: Range<String.Index>
        /// The directory the statement runs in: the line's own, or the one a `cd` before it moved to.
        public let directory: String?
    }
}
