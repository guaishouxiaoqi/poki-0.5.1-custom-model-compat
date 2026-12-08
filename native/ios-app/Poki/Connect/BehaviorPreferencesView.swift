import SwiftUI

/// Global response-style and default-behavior settings, separate from About You's fact-oriented memory.
struct BehaviorPreferencesView: View {
    @AppStorage(BehaviorPreferences.storageKey) private var preferences = ""

    private var boundedText: Binding<String> {
        Binding(
            get: { preferences },
            set: { preferences = BehaviorPreferences.normalized($0) }
        )
    }

    var body: some View {
        Form {
            Section {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: boundedText)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .accessibilityIdentifier("behaviorPreferences.editor")
                    if preferences.isEmpty {
                        Text("For example: Start with the answer, keep replies concise, and use metric units.")
                            .font(.body)
                            .foregroundStyle(Color(.tertiaryLabel))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 8)
                            .allowsHitTesting(false)
                    }
                }
                .frame(minHeight: 210, maxHeight: 360)
                HStack {
                    Spacer()
                    Text("\(preferences.count) of \(BehaviorPreferences.maximumLength) characters")
                        .font(.allo(.footnote))
                        .foregroundStyle(Color(.secondaryLabel))
                        .accessibilityIdentifier("behaviorPreferences.characterCount")
                }
            } header: {
                Group { Text("How Poki responds") }.settingsHeader()
            } footer: {
                Group {
                    Text("Describe reply style and default behavior. This is separate from About You, which stores facts and memories. Changes save automatically and apply to new tasks. These preferences are guidance only; Poki’s fixed safety rules, required approvals, and your current request always take priority.")
                }
                .settingsFooter()
            }
        }
        .navigationTitle(AppLocalization.text("Behavior Preferences"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
