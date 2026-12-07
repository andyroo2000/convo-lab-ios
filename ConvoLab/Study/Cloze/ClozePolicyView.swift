import SwiftUI

struct ClozePolicyView: View {
    let store: StudyStore
    let targetID: String
    @State private var session: ClozePolicySession?
    @State private var openingError: String?
    @State private var confirmsReload = false

    var body: some View {
        Form {
            if let session {
                if session.target != nil { settings(session) }
                if session.busy { ProgressView() }
                if let error = session.error { Text(error).foregroundStyle(.red) }
                if session.saved { Text("Learning settings saved.").foregroundStyle(.secondary) }
                Button("Reload server settings…") { confirmsReload = true }.disabled(session.busy)
            } else if let openingError { Text(openingError).foregroundStyle(.red) }
            else { ProgressView("Loading learning settings…") }
        }
        .navigationTitle("Learning settings")
        .task(id: store.accountActivationGeneration) {
            session = nil
            do {
                let opened = try ClozePolicySession(store: store, targetID: targetID)
                session = opened
                await opened.load()
            } catch { openingError = error.localizedDescription }
        }
        .onDisappear { Task { try? await store.flushClozeReviews() } }
        .confirmationDialog("Replace unsaved settings with the server version?", isPresented: $confirmsReload, titleVisibility: .visible) {
            Button("Reload settings", role: .destructive) { Task { await session?.load() } }
        }
    }

    private func settings(_ session: ClozePolicySession) -> some View {
        @Bindable var session = session
        return Group {
            Section {
                if let target = session.target { Text("\(target.label) — \(target.sense)") }
                Toggle("Use learning settings", isOn: $session.policy.enabled)
                Picker("Learning path", selection: $session.policy.path) {
                    ForEach(ClozeLearningPolicy.Path.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Unlock the next objective after", selection: $session.policy.unlockAfter) {
                    ForEach(ClozeLearningPolicy.Unlock.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Stepper("Sibling separation: \(session.policy.separationHours) hours", value: $session.policy.separationHours, in: 24...168)
            }
            Section("Recognition practice") {
                Toggle("Replace meaning reviews when ready", isOn: $session.policy.replaceMeaning)
                Toggle("Replace listening reviews when ready", isOn: $session.policy.replaceAudio)
                Toggle("Keep listening practice", isOn: $session.policy.keepListening)
                Toggle("Keep meaning practice", isOn: $session.policy.keepMeaning)
                Text("Keep practice takes priority over automatic replacement.").font(.footnote).foregroundStyle(.secondary)
                Text("Reading cards are optional. WaniKani and native reading can cover most reading practice; keep targeted cards where helpful.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ClozePolicySiblingsView(session: session)
            Button("Save learning settings") { Task { await session.save() } }
        }.disabled(session.busy)
    }
}
