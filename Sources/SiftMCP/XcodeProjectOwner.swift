//
// Copyright © Agulhas Labs
//

import Fieldwork
import Foundation

/// Which Xcode project an edited file belongs to, read from the directories above it and nothing else.
///
/// A file is owned by a project where, walking up from its directory to the repository root, a directory holding an `.xcodeproj` or a `project.yml` is met before one holding a `Package.swift`: a nearer package's file is the package's.
///
/// The root itself is never looked in, so a project beside the root package changes nothing. Only the file system is read; no project is parsed and no command run.
struct XcodeProjectOwner {
    /// For each file under `root` that a project owns, the project's path relative to `root`, preferring the `.xcodeproj` to the `project.yml` where a directory holds both.
    static func projects(of files: [String], under root: URL) -> [String: String] {
        let top = CanonicalPath.of(root.path)
        var owners: [String: String?] = [:]
        var result: [String: String] = [:]
        for file in files {
            var directory = URL(fileURLWithPath: CanonicalPath.of(file)).deletingLastPathComponent().path
            var visited: [String] = []
            var project: String?
            while directory.hasPrefix(top + "/") {
                if let known = owners[directory] {
                    project = known
                    break
                }
                visited.append(directory)
                if FileManager.default.fileExists(atPath: directory + "/Package.swift") {
                    break
                }
                if let found = projectName(in: directory) {
                    project = String((directory + "/" + found).dropFirst(top.count + 1))
                    break
                }
                directory = URL(fileURLWithPath: directory).deletingLastPathComponent().path
            }
            for seen in visited {
                owners[seen] = .some(project)
            }
            if let project {
                result[file] = project
            }
        }
        return result
    }

    /// The name of the `.xcodeproj` in `directory`, else `project.yml` where it holds one, else `nil`.
    private static func projectName(in directory: String) -> String? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
        return names.sorted().first { $0.hasSuffix(".xcodeproj") } ?? names.first { $0 == "project.yml" }
    }
}
