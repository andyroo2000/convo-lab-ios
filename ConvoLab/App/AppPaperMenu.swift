import SwiftUI

struct AppPaperMenu<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var idealWidth: CGFloat = 260
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            groups.fixedSize(horizontal: false, vertical: true)
            ScrollView { groups }.accessibilityIdentifier("AppPaperMenuScroll")
        }
        .frame(idealWidth: typeSize.isAccessibilitySize ? 350 : idealWidth)
        .foregroundStyle(ConvoLabTheme.navy)
        .presentationCompactAdaptation(.popover)
        .presentationBackground(ConvoLabTheme.cream)
        .preferredColorScheme(.light)
    }

    private var groups: some View {
        VStack(alignment: .leading, spacing: 8) { content }.padding(14)
    }
}

struct AppPaperMenuGroup<Content: View>: View {
    let title: String
    @ScaledMetric(relativeTo: .caption2) private var headingSize = 10.0
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.system(size: headingSize, weight: .medium)).tracking(1.5)
                .foregroundStyle(ConvoLabTheme.navy.opacity(0.67)).padding(.horizontal, 12)
                .accessibilityAddTraits(.isHeader)
            content
        }
    }
}

struct AppPaperMenuRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String
    let icon: String
    var selected = false
    var loadSubtitle: (() async -> String?)? = nil
    let action: () -> Void
    @State private var subtitle: String?

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if !typeSize.isAccessibilitySize {
                    Image(systemName: icon).frame(width: 24)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.custom("CrimsonPro-Regular", size: 20, relativeTo: .body))
                    if let subtitle {
                        Text(subtitle).font(.caption).foregroundStyle(ConvoLabTheme.navy.opacity(0.8))
                    }
                }.multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark") }
                if loadSubtitle != nil { Image(systemName: "chevron.right").font(.caption) }
            }
            .padding(.horizontal, 12).frame(minHeight: 49)
            .padding(.vertical, loadSubtitle == nil ? 0 : 5)
            .background(rowColor, in: .rect(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .task { await refreshSubtitle() }
        .accessibilityLabel(title)
        .accessibilityValue(subtitle ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var rowColor: Color {
        if selected { return Color(red: 0.906, green: 0.929, blue: 0.812) }
        return loadSubtitle == nil ? .clear : JournalDialogStyle.sage
    }

    private func refreshSubtitle() async {
        guard let loadSubtitle else { return }
        let loaded = await loadSubtitle()
        if !Task.isCancelled { subtitle = loaded }
    }
}
