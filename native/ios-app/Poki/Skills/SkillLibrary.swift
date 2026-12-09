import Foundation
import Observation

struct SkillDocument: Identifiable, Equatable {
    let name: String
    let description: String
    let markdown: String
    var id: String { name }
}

enum SkillLibraryError: Error, LocalizedError, Equatable {
    case wrongFileName
    case tooLarge
    case invalidUTF8
    case malformedFrontMatter
    case missingName
    case missingDescription
    case invalidName
    case descriptionTooLong
    case duplicateName
    case notFound
    case storageUnavailable

    var errorDescription: String? {
        switch self {
        case .wrongFileName: AppLocalization.text(LocalizedStringResource("Choose a single file named SKILL.md."))
        case .tooLarge: AppLocalization.text(LocalizedStringResource("SKILL.md is larger than the 128 KB limit."))
        case .invalidUTF8: AppLocalization.text(LocalizedStringResource("SKILL.md must be valid UTF-8 Markdown."))
        case .malformedFrontMatter: AppLocalization.text(LocalizedStringResource("SKILL.md has malformed YAML front matter."))
        case .missingName: AppLocalization.text(LocalizedStringResource("SKILL.md must include a non-empty name field."))
        case .missingDescription: AppLocalization.text(LocalizedStringResource("SKILL.md must include a non-empty description field."))
        case .invalidName: AppLocalization.text(LocalizedStringResource("The skill name must use lowercase letters, numbers, and single hyphens only."))
        case .descriptionTooLong: AppLocalization.text(LocalizedStringResource("The skill description must be 1,024 characters or fewer."))
        case .duplicateName: AppLocalization.text(LocalizedStringResource("A skill with this name already exists. Choose whether to replace it or keep the existing skill."))
        case .notFound: AppLocalization.text(LocalizedStringResource("That imported skill is no longer available."))
        case .storageUnavailable: AppLocalization.text(LocalizedStringResource("Poki could not access its local skill folder."))
        }
    }
}

/// User-imported, read-only Markdown skill files. They are deliberately separate from RoutineStore.
@MainActor
@Observable
final class SkillLibrary {
    static let shared = SkillLibrary()
    static let maximumFileBytes = 128 * 1024
    static let maximumDescriptionCharacters = 1_024

    static func defaultDirectory(fileManager: FileManager = .default) -> URL {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return support.appendingPathComponent("Poki", isDirectory: true)
            .appendingPathComponent("Skills", isDirectory: true).standardizedFileURL
    }

    private let directory: URL
    private let fileManager: FileManager
    private(set) var skills: [SkillDocument] = []
    private(set) var unavailableSkillNames: [String] = []

    init(directory: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        self.directory = (directory ?? Self.defaultDirectory(fileManager: fileManager)).standardizedFileURL
        reload()
    }

    /// Read and validate one Files-picker URL without retaining its external location.
    func prepareImport(from url: URL) throws -> SkillDocument {
        guard url.lastPathComponent == "SKILL.md" else {
            throw SkillLibraryError.wrongFileName
        }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let data = try Self.readBoundedFile(at: url)
        return try Self.parse(data: data)
    }

    /// Save only into Poki's private skill directory; a duplicate is never replaced implicitly.
    func save(_ document: SkillDocument, replacingExisting: Bool = false) throws {
        let validated = try Self.parse(data: Data(document.markdown.utf8))
        guard validated.name == document.name, validated.description == document.description else {
            throw SkillLibraryError.malformedFrontMatter
        }
        let folder = folderURL(for: validated.name)
        let target = fileURL(for: validated.name)
        let folderExists = fileManager.fileExists(atPath: folder.path)
        guard !folderExists || replacingExisting else { throw SkillLibraryError.duplicateName }
        guard Self.isDirectChild(folder, of: directory),
              Self.isDirectChild(target, of: folder) else { throw SkillLibraryError.invalidName }
        var stagingFolder: URL?
        defer {
            if let stagingFolder { try? fileManager.removeItem(at: stagingFolder) }
        }
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            if folderExists {
                let folderValues = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard folderValues.isDirectory == true, folderValues.isSymbolicLink != true else {
                    throw SkillLibraryError.storageUnavailable
                }
                if fileManager.fileExists(atPath: target.path) {
                    let fileValues = try target.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                    guard fileValues.isRegularFile == true, fileValues.isSymbolicLink != true else {
                        throw SkillLibraryError.storageUnavailable
                    }
                }
                try Data(validated.markdown.utf8).write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } else {
                // Commit a complete skill directory in one same-volume move, so an interrupted
                // import cannot leave a final-name folder that blocks the next import.
                let staging = directory.appendingPathComponent(".skill-import-\(UUID().uuidString)", isDirectory: true).standardizedFileURL
                stagingFolder = staging
                try fileManager.createDirectory(at: staging, withIntermediateDirectories: false)
                let stagedFile = staging.appendingPathComponent("SKILL.md", isDirectory: false)
                try Data(validated.markdown.utf8).write(to: stagedFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                try fileManager.moveItem(at: staging, to: folder)
                stagingFolder = nil
            }
            reload()
        } catch let error as SkillLibraryError {
            throw error
        } catch {
            throw SkillLibraryError.storageUnavailable
        }
    }

    func remove(_ document: SkillDocument) throws {
        try remove(named: document.name)
    }

    /// Remove a valid skill or a same-name local entry that could not be loaded.
    func remove(named name: String) throws {
        guard Self.isSafeName(name) else { throw SkillLibraryError.invalidName }
        let targetFolder = folderURL(for: name)
        guard Self.isDirectChild(targetFolder, of: directory) else { throw SkillLibraryError.storageUnavailable }
        guard fileManager.fileExists(atPath: targetFolder.path) else { throw SkillLibraryError.notFound }
        do {
            let values = try targetFolder.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
            // Removing a symlink unlinks only the link; it never traverses its destination.
            guard values.isSymbolicLink == true || values.isDirectory == true || values.isRegularFile == true else {
                throw SkillLibraryError.storageUnavailable
            }
            try fileManager.removeItem(at: targetFolder)
            reload()
        } catch let error as SkillLibraryError {
            throw error
        } catch {
            throw SkillLibraryError.storageUnavailable
        }
    }

    func skill(named name: String) -> SkillDocument? {
        guard Self.isSafeName(name) else { return nil }
        return skills.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Includes an on-disk but invalid folder so a new import cannot silently overwrite it.
    func nameExists(_ name: String) -> Bool {
        guard Self.isSafeName(name) else { return false }
        return fileManager.fileExists(atPath: folderURL(for: name).path)
    }

    /// Reload from only direct skill subfolders and their one expected Markdown file.
    func reload() {
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let folders = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])
            var loaded: [SkillDocument] = []
            var unavailable: [String] = []
            for folder in folders {
                let name = folder.lastPathComponent
                guard Self.isSafeName(name) else { continue }
                guard let folderValues = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                      folderValues.isDirectory == true, folderValues.isSymbolicLink != true else {
                    unavailable.append(name)
                    continue
                }
                let file = folder.appendingPathComponent("SKILL.md", isDirectory: false).standardizedFileURL
                guard Self.isDirectChild(file, of: folder),
                      let fileValues = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                      fileValues.isRegularFile == true, fileValues.isSymbolicLink != true,
                      let data = try? Self.readBoundedFile(at: file),
                      let document = try? Self.parse(data: data),
                      document.name.caseInsensitiveCompare(name) == .orderedSame else {
                    unavailable.append(name)
                    continue
                }
                loaded.append(document)
            }
            skills = loaded.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            unavailableSkillNames = unavailable.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        } catch {
            skills = []
            unavailableSkillNames = []
        }
    }

    /// The model-facing catalogue contains exactly name and description, never Markdown content.
    func catalogueJSON() -> String {
        let rows = skills.map { ["name": $0.name, "description": $0.description] }
        guard let data = try? JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else { return "[]" }
        return json
    }

    /// Load by a validated skill name only; callers cannot provide paths or URLs.
    func load(named name: String) throws -> SkillDocument {
        reload()
        guard Self.isSafeName(name), let entry = skill(named: name) else { throw SkillLibraryError.notFound }
        let folder = folderURL(for: entry.name)
        let file = fileURL(for: entry.name)
        guard Self.isDirectChild(folder, of: directory), Self.isDirectChild(file, of: folder) else {
            throw SkillLibraryError.storageUnavailable
        }
        do {
            let folderValues = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            let fileValues = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard folderValues.isDirectory == true, folderValues.isSymbolicLink != true,
                  fileValues.isRegularFile == true, fileValues.isSymbolicLink != true else {
                throw SkillLibraryError.storageUnavailable
            }
            let loaded = try Self.parse(data: Self.readBoundedFile(at: file))
            guard loaded.name == entry.name else { throw SkillLibraryError.notFound }
            return loaded
        } catch let error as SkillLibraryError {
            throw error
        } catch {
            throw SkillLibraryError.storageUnavailable
        }
    }

    private func folderURL(for name: String) -> URL {
        directory.appendingPathComponent(name, isDirectory: true).standardizedFileURL
    }

    private func fileURL(for name: String) -> URL {
        folderURL(for: name).appendingPathComponent("SKILL.md", isDirectory: false).standardizedFileURL
    }

    private static func isDirectChild(_ candidate: URL, of parent: URL) -> Bool {
        candidate.standardizedFileURL.deletingLastPathComponent().path == parent.standardizedFileURL.path
    }

    private static func isSafeName(_ name: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= 64 else { return false }
        return name.range(of: #"^[a-z0-9]+(?:-[a-z0-9]+)*$"#, options: .regularExpression) != nil
    }

    private static func readBoundedFile(at url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maximumFileBytes + 1) ?? Data()
        guard data.count <= maximumFileBytes else { throw SkillLibraryError.tooLarge }
        return data
    }

    private static func parse(data: Data) throws -> SkillDocument {
        guard data.count <= maximumFileBytes else { throw SkillLibraryError.tooLarge }
        guard let markdown = String(data: data, encoding: .utf8) else { throw SkillLibraryError.invalidUTF8 }
        var source = markdown
        if source.hasPrefix("\u{FEFF}") { source.removeFirst() }
        let lines = source.components(separatedBy: .newlines)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.indices.dropFirst().first(where: { lines[$0].trimmingCharacters(in: .whitespaces) == "---" }) else {
            throw SkillLibraryError.malformedFrontMatter
        }
        let frontMatter = Array(lines[1..<end])
        var values: [String: String] = [:]
        var index = 0
        while index < frontMatter.count {
            let raw = frontMatter[index]
            index += 1
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            guard let first = raw.first, !first.isWhitespace, let colon = raw.firstIndex(of: ":") else {
                throw SkillLibraryError.malformedFrontMatter
            }
            let key = String(raw[..<colon]).trimmingCharacters(in: .whitespaces)
            guard key.range(of: #"^[A-Za-z][A-Za-z0-9_-]*$"#, options: .regularExpression) != nil,
                  values[key] == nil else { throw SkillLibraryError.malformedFrontMatter }
            var rawValue = String(raw[raw.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if rawValue == "|" || rawValue == "|-" || rawValue == ">" || rawValue == ">-" {
                var block: [String] = []
                while index < frontMatter.count {
                    let next = frontMatter[index]
                    if !next.isEmpty, let first = next.first, !first.isWhitespace { break }
                    block.append(next.trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                rawValue = (rawValue.hasPrefix(">") ? block.joined(separator: " ") : block.joined(separator: "\n"))
            } else {
                // Nested values on nonessential YAML keys are ignored; the required fields remain scalars.
                while index < frontMatter.count {
                    let next = frontMatter[index]
                    if !next.isEmpty, let first = next.first, !first.isWhitespace { break }
                    if key == "name" || key == "description" { throw SkillLibraryError.malformedFrontMatter }
                    index += 1
                }
                rawValue = try scalar(rawValue)
            }
            values[key] = rawValue
        }
        guard let name = values["name"], !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SkillLibraryError.missingName
        }
        guard isSafeName(name), name == name.trimmingCharacters(in: .whitespacesAndNewlines) else {
            throw SkillLibraryError.invalidName
        }
        guard let description = values["description"], !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SkillLibraryError.missingDescription
        }
        guard description.count <= maximumDescriptionCharacters else { throw SkillLibraryError.descriptionTooLong }
        return SkillDocument(name: name, description: description, markdown: markdown)
    }

    private static func scalar(_ value: String) throws -> String {
        let value = value.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("\"") || value.hasSuffix("\"") {
            guard value.count >= 2, value.first == "\"", value.last == "\"",
                  let decoded = try? JSONDecoder().decode(String.self, from: Data(value.utf8)) else {
                throw SkillLibraryError.malformedFrontMatter
            }
            return decoded
        }
        if value.hasPrefix("'") || value.hasSuffix("'") {
            guard value.count >= 2, value.first == "'", value.last == "'" else { throw SkillLibraryError.malformedFrontMatter }
            return String(value.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        if let comment = value.range(of: #"\s+#"#, options: .regularExpression) {
            return String(value[..<comment.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        return value
    }
}
