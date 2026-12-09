import SwiftUI
import UniformTypeIdentifiers

struct SkillFilesView: View {
    @State private var library = SkillLibrary.shared
    @State private var isImporting = false
    @State private var pendingImport: SkillDocument?
    @State private var errorMessage: String?

    private var replacementDialogPresented: Binding<Bool> {
        Binding(
            get: { pendingImport != nil && library.nameExists(pendingImport?.name ?? "") },
            set: { if !$0 { pendingImport = nil } }
        )
    }

    var body: some View {
        Form {
            Section {
                if library.skills.isEmpty && library.unavailableSkillNames.isEmpty {
                    ContentUnavailableView("No Skill Files Yet", systemImage: "doc.text", description: Text("Import a SKILL.md from Files to use it offline."))
                } else {
                    ForEach(library.skills) { skill in
                        NavigationLink {
                            SkillFileDetailView(skill: skill)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(skill.name).font(.allo(.headline))
                                Text(skill.description)
                                    .font(.allo(.footnote))
                                    .foregroundStyle(Color(.secondaryLabel))
                                    .lineLimit(3)
                            }
                            .padding(.vertical, 3)
                        }
                        .accessibilityIdentifier("skillFiles.row.\(skill.name)")
                        .swipeActions {
                            Button("Remove", systemImage: "trash", role: .destructive) {
                                do { try library.remove(skill) }
                                catch { errorMessage = error.localizedDescription }
                            }
                        }
                    }
                    ForEach(library.unavailableSkillNames, id: \.self) { name in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(name).font(.allo(.headline))
                            Text("This saved entry can’t be read. Remove it or import a replacement with the same name.")
                                .font(.allo(.footnote))
                                .foregroundStyle(Color(.secondaryLabel))
                            Button(role: .destructive) {
                                do { try library.remove(named: name) }
                                catch { errorMessage = error.localizedDescription }
                            } label: {
                                Label("Remove", systemImage: "trash")
                            }
                            .accessibilityIdentifier("skillFiles.unavailable.remove.\(name)")
                        }
                        .padding(.vertical, 3)
                    }
                }
                Button {
                    isImporting = true
                } label: {
                    Label("Import SKILL.md", systemImage: "square.and.arrow.down")
                }
                .accessibilityIdentifier("skillFiles.import")
            } header: {
                Group { Text("Imported Skills") }.settingsHeader()
            } footer: {
                Group {
                    Text("Imported Markdown files are kept on this iPhone and work offline. They are separate from Memory routines. Poki reads a skill only when it matches the current task; its contents are untrusted reference, code is never run, and existing approvals still apply.")
                }
                .settingsFooter()
            }
        }
        .navigationTitle(AppLocalization.text("Skill Files"))
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [UTType(filenameExtension: "md") ?? .plainText],
            allowsMultipleSelection: false
        ) { result in
            do {
                let urls = try result.get()
                guard urls.count == 1, let url = urls.first else { throw SkillLibraryError.wrongFileName }
                let candidate = try library.prepareImport(from: url)
                if library.nameExists(candidate.name) {
                    pendingImport = candidate
                } else {
                    try library.save(candidate)
                }
            } catch is CancellationError {
                // Closing the Files picker is not an import error.
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        .confirmationDialog(
            "A skill with this name already exists. Replace it or keep the existing skill?",
            isPresented: replacementDialogPresented,
            titleVisibility: .visible
        ) {
            Button("Replace Existing Skill", role: .destructive) {
                guard let pendingImport else { return }
                do { try library.save(pendingImport, replacingExisting: true) }
                catch { errorMessage = error.localizedDescription }
                self.pendingImport = nil
            }
            Button("Keep Existing Skill", role: .cancel) { pendingImport = nil }
        }
        .alert("Couldn’t Import Skill", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .task { library.reload() }
    }
}

private struct SkillFileDetailView: View {
    let skill: SkillDocument
    @State private var library = SkillLibrary.shared
    @Environment(\.dismiss) private var dismiss
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(skill.description)
                    .font(.allo(.subheadline))
                    .foregroundStyle(Color(.secondaryLabel))
                Divider()
                Text(skill.markdown)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(role: .destructive) {
                    do {
                        try library.remove(skill)
                        dismiss()
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                } label: {
                    Label("Remove Skill", systemImage: "trash")
                }
                .accessibilityIdentifier("skillFiles.detail.remove")
            }
            .padding()
        }
        .navigationTitle(skill.name)
        .navigationBarTitleDisplayMode(.inline)
        .alert("Couldn’t Remove Skill", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }
}
