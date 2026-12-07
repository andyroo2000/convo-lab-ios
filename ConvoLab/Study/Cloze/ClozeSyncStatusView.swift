import SwiftUI

struct ClozeSyncStatusView: View {
    let store: StudyStore
    @State private var busy = false
    @State private var error: String?
    @State private var confirmsRecovery = false

    private var outbox: ClozeOfflineOutbox { store.clozeStudy.outbox }
    private var failures: [String] {
        outbox.state.pending.compactMap(\.rejection) + outbox.state.playbacks.compactMap(\.rejection)
            + outbox.state.reports.compactMap(\.rejection) + outbox.state.undos.compactMap(\.rejection)
    }

    var body: some View {
        if !outbox.pendingTargetIDs.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Rotating reviews waiting to sync").font(.headline)
                Text("\(outbox.pendingTargetIDs.count) words have saved local activity. They may be unavailable until sync finishes.").font(.callout)
                if let message = error ?? failures.first { Text(message).foregroundStyle(.red) }
                HStack {
                    Button("Retry sync") { perform { try await store.retryClozeWork() } }
                    Button("Recovery options…") { confirmsRecovery = true }
                }
                if busy { ProgressView() }
            }
            .padding().background(.thinMaterial, in: .rect(cornerRadius: 12))
            .disabled(busy)
            .confirmationDialog("Recover stored reviews?", isPresented: $confirmsRecovery, titleVisibility: .visible) {
                Button("Preserve local copy and reload", role: .destructive) { perform { try await store.recoverClozeReviews() } }
            } message: {
                Text("A backup of all local cloze reviews will be kept. Unsynced activity in that backup needs manual recovery. Your server history stays intact.")
            }
        }
    }

    private func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        busy = true
        error = nil
        Task { @MainActor in
            defer { busy = false }
            do { try await operation() } catch { self.error = error.localizedDescription }
        }
    }
}
