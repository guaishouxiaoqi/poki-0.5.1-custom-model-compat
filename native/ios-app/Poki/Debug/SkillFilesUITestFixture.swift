#if DEBUG
import Foundation

/// Disposable Skill Files data for the explicit UI-test launch flag only.
@MainActor
enum SkillFilesUITestFixture {
    static let validName = "uitest-valid"
    static let orphanName = "uitest-orphan"

    static func installIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("-pokiUITestSkillFiles") else { return }
        let library = SkillLibrary.shared
        for name in [validName, orphanName] where library.nameExists(name) {
            try? library.remove(named: name)
        }

        let markdown = """
        ---
        name: \(validName)
        description: A disposable skill for list and removal UI tests.
        ---

        # UI test skill
        This fixture verifies the real Skill Files list and detail actions.
        """
        do {
            try library.save(SkillDocument(
                name: validName,
                description: "A disposable skill for list and removal UI tests.",
                markdown: markdown
            ))
            let orphan = SkillLibrary.defaultDirectory().appendingPathComponent(orphanName, isDirectory: true)
            try FileManager.default.createDirectory(at: orphan, withIntermediateDirectories: true)
            library.reload()
        } catch {
            assertionFailure("Skill Files UI fixture failed to seed: \(error)")
        }
    }
}
#endif
