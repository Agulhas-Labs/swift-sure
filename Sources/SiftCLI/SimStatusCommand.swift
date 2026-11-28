//
// Copyright © Agulhas Labs
//

import ArgumentParser
import Foundation
import SiftCore
import SiftMCP

struct SimStatusCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(commandName: "status", abstract: "Say whether a device is slim, and for a booted one whether the runtime applied it.")
    }

    @Argument(help: "The device's UDID.")
    var udid: String

    func run() throws {
        let slim = SingleDeviceSlim.live(workingDirectory: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
        try SimCommand.finish(SimUsage.record(tool: .status, udid: udid) { slim.status(udid: udid) })
    }
}
