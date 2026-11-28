//
// Copyright © Agulhas Labs
//

import ArgumentParser
import Foundation
import SiftCore

struct SimCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(
            commandName: "sim",
            abstract: "Slim, restore or report on one simulator you name.",
            discussion: """
            `sim slim` switches off the services the runtime's profile lists and the project does not need, \
            from the device's next boot, with the decision and the wording `\(ProductName.current.binary) test` gives its shards. \
            `sim stock` puts back exactly what that wrote. `sim status` says which the device is. \
            slim and stock refuse a booted device: launchd reads the switch-off at boot.
            """,
            subcommands: [SimSlimCommand.self, SimStockCommand.self, SimStatusCommand.self]
        )
    }
}

extension SimCommand {
    static func finish(_ outcome: SingleDeviceSlim.Outcome) throws {
        StandardStreams.emit(outcome.text)
        guard outcome.exitCode == 0 else {
            throw ExitCode(outcome.exitCode)
        }
    }
}
