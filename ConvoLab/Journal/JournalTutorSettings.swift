import SwiftUI

extension EnvironmentValues {
    @Entry var journalTutorRevision = 0
}

struct JournalTutorSettings: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model: JournalTutorSettingsModel
    let changed: () -> Void

    init(service: JournalService, changed: @escaping () -> Void) {
        _model = State(initialValue: JournalTutorSettingsModel(service: service))
        self.changed = changed
    }

    var body: some View {
        JournalDialogSheet(compact: true) {
            heading
            if let preferences = model.preferences {
                tutors(preferences)
                Divider()
                JournalFeedbackChoices(selected: preferences.feedbackLevel) { model.select(.feedback($0)) }
            }
            if let message = model.errorMessage {
                Text(message).font(.subheadline).foregroundStyle(JournalDialogStyle.destructive)
                if model.preferences == nil {
                    Button("Retry") { Task { await model.load() } }.buttonStyle(JournalDraftButtonStyle())
                }
            } else if model.preferences == nil {
                ProgressView("Loading tutor preferences…").frame(maxWidth: .infinity)
            }
        }
        .task { await model.load() }
        .onChange(of: model.tutorRevision) { changed() }
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(model.saving != nil)
    }

    private var heading: some View {
        Text("Tutor preferences")
            .font(.custom("CrimsonPro-Regular", size: 25, relativeTo: .title2).weight(.semibold))
            .accessibilityAddTraits(.isHeader)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 38)
            .frame(maxWidth: .infinity, minHeight: 44)
            .overlay(alignment: .trailing) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 15)).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Close tutor preferences")
                .disabled(model.saving != nil)
            }
            .overlay(alignment: .leading) {
                if model.saving != nil { ProgressView().accessibilityLabel("Saving preferences") }
            }
    }

    private func tutors(_ preferences: JournalTutorPreferences) -> some View {
        HStack(spacing: 12) {
            ForEach(preferences.tutors) { tutor in
                let selected = preferences.selectedId == tutor.id
                Button { model.select(.tutor(tutor.id)) } label: {
                    JournalAvatarChoice(url: tutor.avatarUrl, selected: selected)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tutor.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

private struct JournalFeedbackChoices: View {
    let selected: JournalFeedbackLevel
    let select: (JournalFeedbackLevel) -> Void
    private let secondary = Color(red: 100 / 255, green: 110 / 255, blue: 97 / 255)

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Feedback for new entries").textCase(.uppercase)
                .font(.caption2.weight(.semibold)).tracking(1).foregroundStyle(secondary)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(JournalFeedbackLevel.allCases, id: \.self) { level in
                    if level != .gentle { Divider() }
                    choice(level)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(JournalDialogStyle.border) }
        }
    }

    private func choice(_ level: JournalFeedbackLevel) -> some View {
        let active = selected == level
        let title = level.rawValue.capitalized
        return Button { select(level) } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.custom("CrimsonPro-Regular", size: 19, relativeTo: .body).weight(.semibold))
                        .foregroundStyle(active ? JournalDialogStyle.green : JournalDialogStyle.ink)
                    Text(level.detail).font(.footnote).foregroundStyle(secondary)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: active ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(active ? JournalDialogStyle.green : JournalDialogStyle.border)
            }
            .padding(14)
            .background(active ? JournalDialogStyle.sage : .white.opacity(0.4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint(level.detail)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private extension JournalFeedbackLevel {
    var detail: String {
        switch self {
        case .gentle: "Fix mistakes and leave my phrasing alone."
        case .balanced: "Fix mistakes and suggest useful alternatives."
        case .thorough: "Also flag subtle differences in tone and flow."
        }
    }
}
