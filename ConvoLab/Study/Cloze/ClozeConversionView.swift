import SwiftUI

struct ClozeConversionView: View {
    let store: StudyStore
    let player: StudyAudioPlayer
    @State private var session: ClozeConversionSession?
    @State private var error: String?
    @State private var confirmingRecovery = false

    var body: some View {
        Form {
            if let error { Text(error).foregroundStyle(.red) }
            if let session {
                content(session)
                if let error = session.error { Section { Text(error).foregroundStyle(.red) } }
            }
        }
        .navigationTitle("Convert existing cards")
        .disabled(session?.busy == true)
        .task {
            guard session == nil else { return }
            do {
                let created = try ClozeConversionSession(store: store)
                session = created
                await created.load()
            } catch { self.error = error.localizedDescription }
        }
        .onDisappear {
            if let track = session?.previewTrackID, player.isCurrent(track) { player.stop() }
        }
        .confirmationDialog("Preserve unreadable conversion data and start again?", isPresented: $confirmingRecovery) {
            Button("Back up and recover") { Task { await session?.recover() } }
        } message: { Text("The original file will be kept for recovery. Check your converted words before making another conversion.") }
    }

    @ViewBuilder
    private func content(_ session: ClozeConversionSession) -> some View {
        if session.needsRecovery {
            Button("Recover saved conversions…") { confirmingRecovery = true }
        } else if let target = session.completedTargetID {
            Section("Converted") {
                Text("Your cards now share rotating contexts.")
                NavigationLink("Manage contexts") { ClozeContextEditorView(store: store, player: player, targetID: target) }
            }
        } else if let pending = session.pending {
            pendingContent(session, pending: pending)
        } else {
            ClozeConversionForm(session: session)
        }
    }

    @ViewBuilder
    private func pendingContent(_ session: ClozeConversionSession, pending: ClozePendingConversion) -> some View {
        if let plan = session.plan {
            ClozeConversionPreview(session: session, plan: plan, player: player)
        } else if !pending.rejected {
            Section {
                Text("Your conversion request is saved. Retry to confirm its result.")
                Button("Retry saved conversion") { Task { await session.retry() } }
            }
        }
        if pending.receipt == nil || pending.rejected {
            Section { Button("Change choices") { Task { await session.reset() } } }
        }
    }
}
