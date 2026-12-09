//
// Copyright © Agulhas Labs
//

import ArgumentParser
import Foundation
import SiftCore

/// Finds a `run` flag written after the `--` of a `swift` or `xcodebuild` command, where the wrapped tool would receive it.
struct RunMisplacedFlag {
    /// Each long option of `run` with the name of its value, or nil for a flag.
    static let options: [(name: String, value: String?)] = [
        ("--without", "<pathspec>"),
        ("--without-line", "<file:line>"),
        ("--since", "<since>"),
        ("--guard", "<test>"),
        ("--keep-without-build", nil),
        ("--restore", nil),
        ("--proved", nil),
        ("--require-inventory", nil),
        ("--coverage", nil),
        ("--from", "<from>"),
        ("--root", "<dir>"),
    ]

    /// Throws the refusal when the wrapped command carries a misplaced `run` flag.
    static func refuse(_ arguments: [String]) throws {
        if let misplaced = message(for: arguments) {
            throw ValidationError(misplaced)
        }
    }

    /// The refusal for the first misplaced word of a wrapped `swift build`, `swift test` or `xcodebuild` command, or nil when there is none.
    ///
    /// `swift run` is left alone: the words after its product go to the user's program, which may take a flag of the same name.
    static func message(for arguments: [String]) -> String? {
        guard let first = arguments.first else { return nil }
        let tool = (first as NSString).lastPathComponent
        let checked = tool == "xcodebuild" || (tool == "swift" && ["build", "test"].contains(arguments.dropFirst().first ?? ""))
        guard checked else { return nil }
        let binary = ProductName.current.binary
        for word in arguments.dropFirst() {
            guard let option = options.first(where: { word == $0.name || word.hasPrefix($0.name + "=") }) else { continue }
            let example = option.value.map { " \(option.name) \($0)" } ?? " \(option.name)"
            return "\(binary) run: \(option.name) is \(binary) run's own flag, and after the -- it goes to \(tool): put it before the --: \(binary) run\(example) -- \(tool) …"
        }
        return nil
    }
}
