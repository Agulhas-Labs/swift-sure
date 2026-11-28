//
// Copyright © Agulhas Labs
//

import Foundation
import SwiftParser
import SwiftSyntax
import Testing

/// Pins the published claim that the tool makes no network calls.
///
/// It checks this package's own sources, token by token, for networking identifiers and imports, and its dependency list against a closed set. It does not read the dependencies' code or what a spawned tool does.
struct NoNetworkCallsTests {
    private static let repository = URL(filePath: #filePath)
        .deletingLastPathComponent() // SiftCoreTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // the repository root

    /// Lowercased identifiers that open or drive a network connection, compared against the lowercased token text.
    ///
    /// Only identifier tokens are compared, so a name inside a string literal or a comment never matches. Lowercase because these are framework names the permit list in `Distribution/example-names.txt` does not carry, and spelled in their own case each would need an entry there.
    private static let deniedIdentifiers: Set<String> = [
        "urlsession", "urlsessionconfiguration", "urlsessiontask", "urlsessiondatatask", "urlsessiondownloadtask",
        "urlsessionuploadtask", "urlsessionwebsockettask", "urlrequest", "nsurlconnection", "nsurlsession",
        "nwconnection", "nwlistener", "nwbrowser", "nwpathmonitor", "nwendpoint", "cfsocket", "cfsocketcreate",
        "cfstreamcreatepairwithsockettohost", "cfhttpmessage", "getaddrinfo", "gethostbyname", "socket", "connect",
        "listen", "sendto", "recvfrom",
    ]

    private static let deniedModules: Set<String> = [
        "network", "foundationnetworking", "cfnetwork", "nio", "niocore", "nioposix", "niohttp1", "asynchttpclient", "webkit",
    ]

    private static let permittedPackages: Set<String> = [
        "https://github.com/apple/swift-argument-parser.git",
        "https://github.com/apple/swift-syntax.git",
        "https://github.com/jpsim/Yams.git",
        "https://github.com/apple/indexstore-db.git",
        "https://github.com/Agulhas-Labs/swift-fieldwork.git",
    ]

    /// Every networking identifier token and networking import in `source`, each as `path:line name`.
    static func violations(in source: String, path: String) -> [String] {
        let tree = Parser.parse(source: source)
        let converter = SourceLocationConverter(fileName: path, tree: tree)
        var found: [String] = []

        for token in tree.tokens(viewMode: .sourceAccurate) {
            let line = converter.location(for: token.positionAfterSkippingLeadingTrivia).line
            if case .identifier = token.tokenKind, deniedIdentifiers.contains(token.text.lowercased()) {
                found.append("\(path):\(line) \(token.text)")
            }
            if let importDecl = token.parent?.as(ImportPathComponentSyntax.self),
               token == importDecl.name,
               importDecl.parent?.parent?.is(ImportDeclSyntax.self) == true,
               importDecl.parent?.as(ImportPathComponentListSyntax.self)?.first == importDecl,
               deniedModules.contains(token.text.lowercased())
            {
                found.append("\(path):\(line) import \(token.text)")
            }
        }
        return found
    }

    @Test
    func `sources hold no networking identifier or import`() throws {
        let files = try ExampleNamesTests.tree(in: Self.repository).filter { $0.hasPrefix("Sources/") && $0.hasSuffix(".swift") }
        var found: [String] = []

        for path in files {
            let source = try String(contentsOf: Self.repository.appending(path: path), encoding: .utf8)
            found += Self.violations(in: source, path: path)
        }

        #expect(files.count > 500, "the walk visited \(files.count) files")
        #expect(found.isEmpty, "\(found)")
    }

    @Test
    func `the scanner flags code and ignores data and comments`() {
        #expect(Self.violations(in: "let s = URLSession.shared", path: "a.swift").count == 1)
        #expect(Self.violations(in: "let names = [\"URLSession\"] // URLSession", path: "a.swift").isEmpty)
        #expect(Self.violations(in: "import Network", path: "a.swift").count == 1)
    }

    @Test
    func `the package depends on no unreviewed package`() throws {
        let manifest = try String(contentsOf: Self.repository.appending(path: "Package.swift"), encoding: .utf8)
        let urls = Set(manifest.matches(of: /\.package\(url:\s*"([^"]+)"/).map { String($0.output.1) })

        #expect(
            urls == Self.permittedPackages,
            "Package.swift names \(urls.sorted()): check the new package makes no network calls, then add it here."
        )
    }
}
