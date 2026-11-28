//
// Copyright © Agulhas Labs
//

import ArgumentParser
import Foundation
import SiftCore
import SiftMCP

struct SimStockCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(commandName: "stock", abstract: "Put back what `sim slim` switched off, from the device's next boot.")
    }

    @Argument(help: "The device's UDID.")
    var udid: String

    func run() throws {
        let slim = SingleDeviceSlim.live(workingDirectory: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
        try SimCommand.finish(SimUsage.record(tool: .stock, udid: udid) { slim.stock(udid: udid) })
    }
}
