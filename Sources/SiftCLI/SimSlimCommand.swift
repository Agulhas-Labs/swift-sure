//
// Copyright © Agulhas Labs
//

import ArgumentParser
import Foundation
import SiftCore
import SiftMCP

struct SimSlimCommand: ParsableCommand {
    static var configuration: CommandConfiguration {
        CommandConfiguration(commandName: "slim", abstract: "Switch off the services the project does not need on a shut-down device, from its next boot.")
    }

    @Argument(help: "The device's UDID.")
    var udid: String

    @Option(name: .customLong("scheme"), help: "The scheme whose app's declarations decide what is kept.")
    var scheme: String

    @Option(name: .customLong("project"), help: "The .xcodeproj the scheme lives in.")
    var project: String?

    @Option(name: .customLong("workspace"), help: "The .xcworkspace the scheme lives in, instead of --project.")
    var workspace: String?

    @Flag(name: .customLong("require"), help: "Exit 1 where the device is left stock, instead of 0.")
    var require = false

    func validate() throws {
        if project != nil, workspace != nil {
            throw ValidationError("--project and --workspace name the same thing: give one.")
        }
    }

    func run() throws {
        let container = project.map(TestInvocation.Container.project) ?? workspace.map(TestInvocation.Container.workspace)
        let slim = SingleDeviceSlim.live(workingDirectory: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
        let project = SingleDeviceSlim.Project(scheme: scheme, container: container)
        try SimCommand.finish(SimUsage.record(tool: .slim, udid: udid) { slim.slim(udid: udid, project: project, require: require) })
    }
}
