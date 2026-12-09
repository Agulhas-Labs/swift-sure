//
// Copyright © Agulhas Labs
//

import Foundation
@testable import SiftCore
import Testing

/// Covers a store row cited in a file changed since the build whose recorded line no longer writes the name: it is neither listed nor counted, and the header says how many were dropped (Docs/Design.md §2).
@Suite(.temporaryDirectories)
struct WhereGoneRowTests {
    /// The file is cut short, so the recorded call is past its end: the caller and the reference sweep drop it, and the header counts it.
    @Test
    func aRowPastTheEndOfAChangedFileIsDropped() async throws {
        let root = try await Self.built()
        try TestSources.write("public func callsHelper() {\n}\n", to: "Sources/Lib/Short.swift", in: root)

        let callers = try await Self.lookup("helper()", in: root)
        let swept = try await Self.lookup("helper()", in: root, options: WhereOptions(includeReferences: true))

        #expect(callers.contains("callers of Lib.helper() (2):"), "\(callers)")
        #expect(swept.contains("references to Lib.helper() (2 in 2 files"), "\(swept)")
        for output in [callers, swept] {
            #expect(!output.contains("Sources/Lib/Short.swift (1)"), "\(output)")
            #expect(!output.contains("Short.swift:5"), "\(output)")
            #expect(output.contains("semantic: stale since last build (1 cited file changed: Sources/Lib/Short.swift; 1 recorded site no longer there)"), "\(output)")
        }
    }

    /// The cited line is rewritten to name something else: the type's use there is dropped from the rows and from the verdict's count.
    @Test
    func aLineThatNoLongerNamesTheTypeIsDropped() async throws {
        let root = try await Self.built()
        try TestSources.write("public func makeGizmo() {\n    _ = 0\n}\n", to: "Sources/Lib/Rewrite.swift", in: root)

        let output = try await Self.lookup("Widget", in: root)

        #expect(!output.contains("Rewrite.swift:2"), "\(output)")
        #expect(!output.contains("makeGizmo"), "\(output)")
        #expect(output.contains("used by Lib.Widget: 2 references in 1 file — 2 production"), "\(output)")
        #expect(output.contains("semantic: stale since last build (1 cited file changed: Sources/Lib/Rewrite.swift; 1 recorded site no longer there)"), "\(output)")
    }

    /// A line written above the call moves it down: the recorded line is dropped, and the call where it now stands is listed as written since the build.
    @Test
    func aUseThatMovedIsListedWhereItIsWritten() async throws {
        let root = try await Self.built()
        try TestSources.write("public func alsoCallsHelper() {\n    // moved down\n    helper()\n}\n", to: "Sources/Lib/Moved.swift", in: root)

        let output = try await Self.lookup("helper()", in: root)

        #expect(!output.contains("Sources/Lib/Moved.swift (1)"), "\(output)")
        #expect(output.contains("written since the build, by name: Sources/Lib/Moved.swift:3"), "\(output)")
        #expect(output.contains("1 recorded site no longer there)"), "\(output)")
    }

    /// A changed file whose recorded line still writes the name keeps its row and its mark, and the header drops nothing.
    @Test
    func aRowWhoseLineStillNamesItIsKept() async throws {
        let root = try await Self.built()
        try TestSources.write("public func alsoCalls() {\n    helper()\n}\n// edited\n", to: "Sources/Lib/Kept.swift", in: root)

        let output = try await Self.lookup("helper()", in: root)

        #expect(output.contains("Sources/Lib/Kept.swift (1):  (file changed since last build)"), "\(output)")
        #expect(output.contains("semantic: stale since last build (1 cited file changed: Sources/Lib/Kept.swift)"), "\(output)")
        #expect(!output.contains("no longer there"), "\(output)")
    }

    /// The store records an init call and a type reference written as `Self`, and an init call written through a typealias, at a token that is not the type's name: a trailing comment moves no line, so each row stays listed and nothing is counted gone.
    @Test
    func rowsWrittenAsSelfOrAnAliasAreKept() async throws {
        let root = try await Self.builtWithSpellings()
        let lookups: [(String, WhereOptions)] = [
            ("Crate.init(size:)", WhereOptions()),
            ("Crate", WhereOptions(includeReferences: true)),
            ("Depot", WhereOptions(includeReferences: true)),
        ]
        var before: [String] = []
        for (symbol, options) in lookups {
            try await before.append(Self.lookup(symbol, in: root, options: options))
        }
        let spelled = try String(contentsOf: root.appendingPathComponent("Sources/Lib/Spelled.swift"), encoding: .utf8)
        try TestSources.write(spelled + "// edited\n", to: "Sources/Lib/Spelled.swift", in: root)

        for ((symbol, options), earlier) in zip(lookups, before) {
            let output = try await Self.lookup(symbol, in: root, options: options)
            let listing = try #require(earlier.split(separator: "\n").first { $0.hasPrefix("  Sources/Lib/Spelled.swift (") })
            #expect(output.contains(listing + "  (file changed since last build)"), "\(symbol): \(output)")
            #expect(output.contains("semantic: stale since last build (1 cited file changed: Sources/Lib/Spelled.swift)"), "\(symbol): \(output)")
            #expect(!output.contains("no longer there"), "\(symbol): \(output)")
        }
    }

    /// A conformance-only file is left to the conformers block, never paged; its clause moving makes its row gone, and the cursor still pages no file for it, so the second page starts where the first ended.
    @Test
    func aMovedConformanceClauseDoesNotShiftTheNextPage() async throws {
        let total = WhereRenderer.listCap + 5
        let root = try await Self.builtWithConformance(usingFiles: total)
        let firstPage = try await Self.lookup("Stackable", in: root, options: WhereOptions(includeReferences: true))
        try TestSources.write("// moved\npublic struct Bin: Stackable {}\n", to: "Sources/Lib/Use010conf.swift", in: root)

        let secondPage = try await Self.lookup("Stackable", in: root, options: WhereOptions(includeReferences: true, offset: WhereRenderer.listCap))

        let served = Self.listedFiles(in: firstPage) + Self.listedFiles(in: secondPage)

        #expect(Set(served).count == served.count, "\(secondPage)")
        #expect(Set(served).count == total, "\(firstPage)\n\(secondPage)")
    }

    /// A package with one call of `helper()` or use of `Widget` in each file an edit then changes, built and indexed.
    private static func built() async throws -> URL {
        let root = try TestSources.makeTempRepo()
        try TestSources.write(
            """
            // swift-tools-version: 6.0
            import PackageDescription

            let package = Package(
                name: "Lib",
                targets: [.target(name: "Lib")]
            )
            """,
            to: "Package.swift",
            in: root
        )
        try TestSources.write("public struct Widget {\n    public init() {}\n}\n\npublic func helper() {}\n", to: "Sources/Lib/Core.swift", in: root)
        try TestSources.write("public func callsHelper() {\n    let first = 1\n    let second = 2\n    _ = first + second\n    helper()\n}\n", to: "Sources/Lib/Short.swift", in: root)
        try TestSources.write("public func makeGizmo() {\n    _ = Widget()\n}\n", to: "Sources/Lib/Rewrite.swift", in: root)
        try TestSources.write("public func alsoCallsHelper() {\n    helper()\n}\n", to: "Sources/Lib/Moved.swift", in: root)
        try TestSources.write("public func alsoCalls() {\n    helper()\n}\n", to: "Sources/Lib/Kept.swift", in: root)
        try TestSources.write("public func usesWidgetDirectly() -> Widget {\n    Widget()\n}\n", to: "Sources/Lib/Live.swift", in: root)
        try TestSources.commitAll(in: root, message: "gone row fixture")
        try await TestSources.swiftBuild(packageAt: root)
        _ = try await SiftEngine(directory: root).ensureFresh()
        return root
    }

    /// A package whose changed file calls `Crate.init(size:)` as `Self(size:)`, `Self.init(size:)` and through `typealias Pallet`, and uses `Depot` as `Self.north` inside its extension, each on a line of its own.
    private static func builtWithSpellings() async throws -> URL {
        let root = try TestSources.makeTempRepo()
        try writeManifest(in: root)
        try TestSources.write(
            "public struct Crate {\n    public let size: Int\n    public init(size: Int) {\n        self.size = size\n    }\n}\n\npublic typealias Pallet = Crate\n\npublic enum Depot {\n    case north\n    case south\n}\n",
            to: "Sources/Lib/Core.swift",
            in: root
        )
        try TestSources.write(
            """
            extension Crate {
                static func twin() -> Crate {
                    Self(size: 5)
                }

                static func copy() -> Crate {
                    Self.init(size: 6)
                }
            }

            extension Depot {
                static var first: Depot {
                    Self.north
                }
            }

            func load() -> Crate {
                Pallet(size: 4)
            }

            """,
            to: "Sources/Lib/Spelled.swift",
            in: root
        )
        try TestSources.commitAll(in: root, message: "spelled fixture")
        try await TestSources.swiftBuild(packageAt: root)
        _ = try await SiftEngine(directory: root).ensureFresh()
        return root
    }

    /// A package with a protocol used in `count` files, one file each, and one file holding only a conformance to it, which sorts inside the first page.
    private static func builtWithConformance(usingFiles count: Int) async throws -> URL {
        let root = try TestSources.makeTempRepo()
        try writeManifest(in: root)
        try TestSources.write("public protocol Stackable {}\n", to: "Sources/Lib/Core.swift", in: root)
        for index in 0 ..< count {
            try TestSources.write("public func use\(index)(_ value: any Stackable) {}\n", to: "Sources/Lib/\(String(format: "Use%03d", index)).swift", in: root)
        }
        try TestSources.write("public struct Bin: Stackable {}\n", to: "Sources/Lib/Use010conf.swift", in: root)
        try TestSources.commitAll(in: root, message: "conformance fixture")
        try await TestSources.swiftBuild(packageAt: root)
        _ = try await SiftEngine(directory: root).ensureFresh()
        return root
    }

    private static func writeManifest(in root: URL) throws {
        try TestSources.write(
            """
            // swift-tools-version: 6.0
            import PackageDescription

            let package = Package(
                name: "Lib",
                targets: [.target(name: "Lib")]
            )
            """,
            to: "Package.swift",
            in: root
        )
    }

    /// The files a `--refs` page lists, in its order.
    private static func listedFiles(in output: String) -> [String] {
        output.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("  Sources/Lib/"), let paren = line.range(of: " (") else { return nil }
            return String(line[line.startIndex ..< paren.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
    }

    private static func lookup(_ symbol: String, in root: URL, options: WhereOptions = WhereOptions()) async throws -> String {
        let engine = try SiftEngine(directory: root)
        TestSources.raiseOpenBudgetForAColdStore(engine)
        try await engine.awaitSemanticStore()
        return try await engine.lookup(symbol: symbol, freshness: engine.ensureFresh(), options: options)
    }
}
