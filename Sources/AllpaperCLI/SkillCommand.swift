// SPDX-License-Identifier: LicenseRef-KPLNC-1.0

import Darwin
import Foundation

enum SkillAction: String, CaseIterable {
    case install, uninstall, print
}

enum SkillCommand {
    private static let skillDirectoryName = "allpaper"
    private static let skillFileName = "SKILL.md"
    private static let defaultRelativeDirectory = ".agents/skills"

    static func run(_ arguments: ArraySlice<String>, appURL: URL) throws {
        guard let rawAction = arguments.first, let action = SkillAction(rawValue: rawAction) else {
            throw CLIError.message("Run allpaper skill <install|uninstall|print>.")
        }
        let rest = arguments.dropFirst()
        switch action {
        case .print:
            guard rest.isEmpty else { throw CLIError.usage }
            try printSkill(appURL: appURL)
        case .install:
            let options = try parseOptions(rest)
            let data = try bundledSkillData(appURL: appURL)
            try install(data, into: options.directory, force: options.force)
        case .uninstall:
            let options = try parseOptions(rest)
            try uninstall(from: options.directory, force: options.force)
        }
    }

    static func printSkill(appURL: URL) throws {
        try FileHandle.standardOutput.write(contentsOf: bundledSkillData(appURL: appURL))
    }

    private struct Options {
        let directory: URL
        let force: Bool
    }

    private static func parseOptions(_ arguments: ArraySlice<String>) throws -> Options {
        var customDirectory: String?
        var force = false
        var index = arguments.startIndex

        while index < arguments.endIndex {
            let argument = arguments[index]
            switch argument {
            case "--force":
                force = true
                index = arguments.index(after: index)
            case "--dir":
                guard customDirectory == nil else { throw CLIError.usage }
                let valueIndex = arguments.index(after: index)
                guard valueIndex < arguments.endIndex else {
                    throw CLIError.message("Pass a directory path after --dir.")
                }
                let value = arguments[valueIndex]
                guard !value.isEmpty else {
                    throw CLIError.message("The --dir path cannot be empty.")
                }
                customDirectory = value
                index = arguments.index(after: valueIndex)
            default:
                throw CLIError.usage
            }
        }

        let directory: URL
        if let customDirectory {
            let expanded = (customDirectory as NSString).expandingTildeInPath
            directory = URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
        } else {
            directory = homeDirectory().appendingPathComponent(defaultRelativeDirectory, isDirectory: true)
        }
        return Options(directory: directory, force: force)
    }

    private static func homeDirectory() -> URL {
        if let home = ProcessInfo.processInfo.environment["HOME"], !home.isEmpty {
            return URL(fileURLWithPath: home, isDirectory: true).standardizedFileURL
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    private static func bundledSkillData(appURL: URL) throws -> Data {
        // ASVS 2.2.1. Read the fixed bundled skill file without user-supplied paths.
        guard let bundle = Bundle(url: appURL),
              let url = bundle.url(forResource: "SKILL", withExtension: "md", subdirectory: "skills/allpaper"),
              let data = try? Data(contentsOf: url)
        else {
            throw CLIError.message("The bundled agent skill file is missing from Allpaper.app.")
        }
        return data
    }

    private static func install(_ data: Data, into baseDirectory: URL, force: Bool) throws {
        let fileManager = FileManager.default
        var baseIsDirectory: ObjCBool = false
        // Follow symlinks on baseDirectory so stowed folders like ~/.agents/skills work.
        if fileManager.fileExists(atPath: baseDirectory.path, isDirectory: &baseIsDirectory), !baseIsDirectory.boolValue {
            throw CLIError.message("Cannot install skill into \(baseDirectory.path): a file exists there.")
        }

        let skillDirectory = baseDirectory.appendingPathComponent(skillDirectoryName, isDirectory: true)
        let skillFile = skillDirectory.appendingPathComponent(skillFileName, isDirectory: false)

        if let directoryType = itemType(at: skillDirectory) {
            if directoryType == .typeSymbolicLink {
                throw CLIError.message("Refusing to write through symlink at \(skillDirectory.path). Remove it or pass another --dir.")
            }
            if directoryType != .typeDirectory {
                throw CLIError.message("Cannot create directory at \(skillDirectory.path): a file exists there.")
            }
        } else {
            try fileManager.createDirectory(at: skillDirectory, withIntermediateDirectories: true)
        }

        var replaced = false
        if let fileType = itemType(at: skillFile) {
            if fileType == .typeDirectory {
                throw CLIError.message("Cannot write skill at \(skillFile.path): a directory exists there.")
            }
            if fileType == .typeSymbolicLink {
                guard force else {
                    throw CLIError.message("A symlink already exists at \(skillFile.path). Pass --force to replace it.")
                }
                // Remove only the symlink itself so its target is never modified.
                try fileManager.removeItem(at: skillFile)
                replaced = true
            } else {
                if let existing = try? Data(contentsOf: skillFile), existing == data {
                    print("Allpaper skill is already up to date at \(skillFile.path).")
                    return
                }
                guard force else {
                    throw CLIError.message("A different file already exists at \(skillFile.path). Pass --force to replace it.")
                }
                replaced = true
            }
        }

        try data.write(to: skillFile, options: .atomic)
        print(replaced ? "Updated Allpaper skill at \(skillFile.path)." : "Installed Allpaper skill to \(skillFile.path).")
    }

    private static func uninstall(from baseDirectory: URL, force: Bool) throws {
        let skillDirectory = baseDirectory.appendingPathComponent(skillDirectoryName, isDirectory: true)
        let skillFile = skillDirectory.appendingPathComponent(skillFileName, isDirectory: false)

        if itemType(at: skillDirectory) == .typeSymbolicLink {
            throw CLIError.message("Refusing to modify symlink at \(skillDirectory.path). Remove it manually.")
        }

        guard let fileType = itemType(at: skillFile) else {
            print("Allpaper skill is not installed at \(skillFile.path).")
            return
        }
        if fileType == .typeDirectory {
            throw CLIError.message("Expected a file at \(skillFile.path), found a directory.")
        }
        if fileType == .typeSymbolicLink, !force {
            throw CLIError.message("A symlink exists at \(skillFile.path). Pass --force to remove the symlink.")
        }

        try FileManager.default.removeItem(at: skillFile)

        // rmdir only succeeds if skillDirectory is completely empty.
        if Darwin.rmdir(skillDirectory.path) == 0 {
            print("Removed Allpaper skill from \(skillDirectory.path).")
        } else if errno == ENOTEMPTY || errno == EEXIST {
            print("Removed \(skillFile.path). Left non-empty directory \(skillDirectory.path).")
        } else {
            print("Removed \(skillFile.path).")
        }
    }

    private static func itemType(at url: URL) -> FileAttributeType? {
        // attributesOfItem does not follow symlinks and detects dangling links.
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.type]) as? FileAttributeType
    }
}
