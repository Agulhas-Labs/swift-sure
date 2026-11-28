//
// Copyright © Agulhas Labs
//

import Foundation
import Testing

/// The answer that ends after a run without the change that could not fetch its dependencies closes on the one `totals:` line, as every proof answer does.
@Suite(.temporaryDirectories)
struct RunWithoutUnresolvedTotalsTests {
    typealias Fixture = RunWithoutCommandTests.Fixture

    @Test
    func anUnresolvedAnswerEndsOnItsTotalsLine() throws {
        let fixture = try Fixture()

        let result = try fixture.sift(Fixture.proof, environment: ["SWIFT_SURE_TEST_BUILDS": "1", "SWIFT_SURE_TEST_UNRESOLVED": "1"])

        #expect(result.status == 1, "\(result.stdout)\(result.stderr)")
        let lines = result.stdout.split(separator: "\n").map(String.init)
        #expect(lines.count { $0.hasPrefix("totals: ") } == 1, "\(result.stdout)")
        #expect(lines.last == "totals: ✘ not proved · without the change: did not build (no test ran) · with it: not run", "\(result.stdout)")
    }
}
