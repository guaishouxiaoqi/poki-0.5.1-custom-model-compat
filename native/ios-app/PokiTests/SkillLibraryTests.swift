import Foundation
import XCTest
@testable import Poki

@MainActor
final class SkillLibraryTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PokiSkillLibraryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        try await super.tearDown()
    }

    private func library() -> SkillLibrary {
        SkillLibrary(directory: root.appendingPathComponent("library", isDirectory: true))
    }

    private func source(_ markdown: String, filename: String = "SKILL.md") throws -> URL {
        let folder = root.appendingPathComponent("imports/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(filename)
        try Data(markdown.utf8).write(to: url)
        return url
    }

    private func skill(_ name: String = "pdf", description: String = "Read and prepare PDF files.", body: String = "# PDF\nPrivate workflow body.") -> String {
        """
        ---
        name: \(name)
        description: \(description)
        ---

        \(body)
        """
    }

    func testImportParsesRequiredFrontMatterAndKeepsWholeMarkdown() throws {
        let document = try library().prepareImport(from: source(skill()))

        XCTAssertEqual(document.name, "pdf")
        XCTAssertEqual(document.description, "Read and prepare PDF files.")
        XCTAssertTrue(document.markdown.contains("# PDF"))
        XCTAssertTrue(document.markdown.contains("Private workflow body."))
    }

    func testImportRejectsMissingFieldsMalformedFrontMatterAndUnsafeNames() throws {
        let lib = library()
        let malformed = try source("---\nname: pdf\ndescription: missing closing fence\n# not front matter")
        XCTAssertThrowsError(try lib.prepareImport(from: malformed)) {
            XCTAssertEqual($0 as? SkillLibraryError, .malformedFrontMatter)
        }

        let missingDescription = try source("---\nname: pdf\n---\nBody")
        XCTAssertThrowsError(try lib.prepareImport(from: missingDescription)) {
            XCTAssertEqual($0 as? SkillLibraryError, .missingDescription)
        }

        let unsafe = try source(skill("../outside"))
        XCTAssertThrowsError(try lib.prepareImport(from: unsafe)) {
            XCTAssertEqual($0 as? SkillLibraryError, .invalidName)
        }
    }

    func testImportRequiresTheExpectedFilenameAndRejectsOversizedMarkdown() throws {
        let lib = library()
        let wrongName = try source(skill(), filename: "README.md")
        XCTAssertThrowsError(try lib.prepareImport(from: wrongName)) {
            XCTAssertEqual($0 as? SkillLibraryError, .wrongFileName)
        }

        let oversized = try source(String(repeating: "x", count: SkillLibrary.maximumFileBytes + 1))
        XCTAssertThrowsError(try lib.prepareImport(from: oversized)) {
            XCTAssertEqual($0 as? SkillLibraryError, .tooLarge)
        }
    }

    func testSaveIsOfflinePersistentAndDuplicateDoesNotReplaceSilently() throws {
        let lib = library()
        let first = try lib.prepareImport(from: source(skill(body: "# First version")))
        try lib.save(first)

        let second = try lib.prepareImport(from: source(skill(description: "Updated description.", body: "# Second version")))
        XCTAssertThrowsError(try lib.save(second)) {
            XCTAssertEqual($0 as? SkillLibraryError, .duplicateName)
        }
        XCTAssertEqual(lib.skill(named: "pdf")?.markdown, first.markdown)

        let reopened = SkillLibrary(directory: root.appendingPathComponent("library", isDirectory: true))
        XCTAssertEqual(reopened.skill(named: "pdf")?.markdown, first.markdown)

        try lib.save(second, replacingExisting: true)
        let afterReplacement = SkillLibrary(directory: root.appendingPathComponent("library", isDirectory: true))
        XCTAssertEqual(afterReplacement.skill(named: "pdf")?.description, "Updated description.")
        XCTAssertEqual(afterReplacement.skill(named: "pdf")?.markdown, second.markdown)
    }

    func testCatalogueContainsOnlyNameAndDescriptionAndLoadRejectsPaths() throws {
        let lib = library()
        try lib.save(lib.prepareImport(from: source(skill(body: "# Secret body that must not be listed"))))

        let json = lib.catalogueJSON()
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: String]])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(Set(try XCTUnwrap(rows.first).keys), Set(["name", "description"]))
        XCTAssertFalse(json.contains("Secret body"))

        XCTAssertThrowsError(try lib.load(named: "../outside")) {
            XCTAssertEqual($0 as? SkillLibraryError, .notFound)
        }
        XCTAssertTrue(try lib.load(named: "pdf").markdown.contains("Secret body"))
    }

    func testChatToolCatalogueExposesSkillsOnlyWhenRequested() {
        let enabled = Harness.toolSpecs(inSplitView: false, includeScreenHistory: false, includeSkillFiles: true)
        XCTAssertTrue(enabled.contains { $0.name == "skill_list" })
        XCTAssertTrue(enabled.contains { $0.name == "skill_load" })

        let disabled = Harness.toolSpecs(inSplitView: false, includeScreenHistory: false, includeSkillFiles: false)
        XCTAssertFalse(disabled.contains { $0.name == "skill_list" || $0.name == "skill_load" })
    }

    func testRestoredSessionDoesNotCarrySkillMarkdownIntoAnotherTask() {
        let body = "Sensitive imported workflow body that must not carry over."
        let now = Date()
        let session = SavedSession(
            id: "skill-boundary-test", kind: .poki, client: nil, title: "Old task",
            started: now, updated: now, live: false, outcome: .done, entries: [],
            calls: [CallRecord(name: "skill_load", arguments: "{\"name\":\"pdf\"}", answer: body, ms: 1, ok: true)]
        )

        XCTAssertFalse(session.modelContext.contains(body))
        XCTAssertTrue(session.modelContext.contains("Skill Markdown omitted"))
    }
}
