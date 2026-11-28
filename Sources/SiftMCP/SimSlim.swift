//
// Copyright © Agulhas Labs
//

import Foundation

/// What a `sim slim|stock|status` call found, recorded as the usage line's `slim` field.
///
/// `processes` and `footprintMB` are the booted device's memory where `sim status` measured it, and absent otherwise.
public struct SimSlim: Sendable, Equatable {
    public let verdict: String
    public let processes: Int?
    public let footprintMB: Int?

    public init(verdict: String, processes: Int? = nil, footprintMB: Int? = nil) {
        self.verdict = verdict
        self.processes = processes
        self.footprintMB = footprintMB
    }

    /// The JSON object the line carries, with each absent figure left out.
    var object: [String: Any] {
        var object: [String: Any] = ["verdict": verdict]
        if let processes {
            object["processes"] = processes
        }
        if let footprintMB {
            object["footprintMB"] = footprintMB
        }
        return object
    }

    init?(object: Any?) {
        guard let object = object as? [String: Any], let verdict = object["verdict"] as? String else {
            return nil
        }
        self.init(verdict: verdict, processes: object["processes"] as? Int, footprintMB: object["footprintMB"] as? Int)
    }
}
