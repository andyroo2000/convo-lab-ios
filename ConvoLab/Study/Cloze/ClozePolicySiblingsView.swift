import SwiftUI

struct ClozePolicySiblingsView: View {
    @Bindable var session: ClozePolicySession
    private let roles = [("audio", "Listening"), ("meaning", "Meaning"), ("reading", "Reading"), ("comprehension", "Comprehension")]

    var body: some View {
        Section("Sibling cards") {
            let members = session.target?.cards.filter { $0.kind != "production" } ?? []
            if !members.isEmpty && session.cards.isEmpty {
                Button("Show sibling cards") { Task { await session.showCards() } }
            }
            ForEach(members.filter { member in session.cards.contains { $0.reviewCardID == member.id } }) { member in
                sibling(member)
            }
            Text("Keep practising overrides automatic replacement for that card. Manual suspension and sibling separation still apply.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func sibling(_ member: ClozeTarget.CardAvailability) -> some View {
        let card = session.cards.first { $0.reviewCardID == member.id }
        let role = session.policy.roles[member.id] ?? member.role
        return VStack(alignment: .leading) {
            Text(card?.answer.firstNonEmptyString(for: ["restoredText", "expression"]) ?? card?.prompt["cueText"]?.stringValue ?? "Card")
            if let meaning = card?.answer["meaning"]?.stringValue { Text(meaning).font(.caption) }
            if role == "duplicate_production" { Text("Additional production card").font(.caption) }
            else {
                Picker("Review objective", selection: Binding(get: { role }, set: { session.policy.roles[member.id] = $0 })) {
                    ForEach(roles, id: \.0) { Text($0.1).tag($0.0) }
                }
            }
            Toggle("Keep practising this card", isOn: Binding(
                get: { session.policy.keepCardIds.contains(member.id) },
                set: { session.policy.keep(member.id, enabled: $0) }))
        }.accessibilityElement(children: .contain)
            .accessibilityLabel(card?.answer.firstNonEmptyString(for: ["restoredText", "expression"]) ?? "Sibling card")
    }
}
