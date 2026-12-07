import SwiftUI

struct ClozeSourceRetirementView: View {
    @State private var retirement: ClozeSourceRetirement
    @State private var confirmed = false

    init(editor: ClozeContextEditorSession) {
        _retirement = State(initialValue: ClozeSourceRetirement(editor: editor))
    }

    var body: some View {
        Button("Review source retirement…") { Task { confirmed = false; await retirement.preview() } }
        if let plan = retirement.plan {
            Text(plan.source.answer.firstNonEmptyString(for: ["restoredText", "expression"]) ?? plan.source.answerText)
            Text("Publishing will stop separate production reviews of this source. Its history, memory state and manual settings are preserved. Restore its practice in learning settings.")
                .font(.footnote).foregroundStyle(.secondary)
            Toggle("This is the same word and meaning; retire its separate schedule", isOn: $confirmed)
            Button("Publish and retire source") { Task { await retirement.publish() } }.disabled(!confirmed)
        }
    }
}
