import SwiftUI

struct AppModeToolbarAction: Identifiable, Equatable {
    let id: String
    let title: String
    var icon: String? = nil
    var showsTitle = false
    var isEnabled = true
    var isLoading = false
    var loadSubtitle: (() async -> String?)? = nil
    let perform: () -> Void

    // Actions must read changing state through bindings or reference types.
    // Closures are not comparable, so presentation state drives preference updates.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.title == rhs.title && lhs.icon == rhs.icon
            && lhs.showsTitle == rhs.showsTitle && lhs.isEnabled == rhs.isEnabled && lhs.isLoading == rhs.isLoading
    }
}

struct AppModeToolbar: Equatable {
    var buttons: [AppModeToolbarAction] = []
    var menu: [AppModeToolbarAction] = []
    var menuIdentifier = "AppModeMoreButton"
    var preventsNavigation = false
}

struct AppModeToolbarKey: PreferenceKey {
    static var defaultValue: [AppMode: AppModeToolbar] { [:] }

    static func reduce(value: inout [AppMode: AppModeToolbar], nextValue: () -> [AppMode: AppModeToolbar]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

struct AppModeToolbarView: View {
    let toolbar: AppModeToolbar

    var body: some View {
        HStack(spacing: 4) {
            ForEach(toolbar.buttons) { item in
                Button(action: item.perform) {
                    buttonLabel(item).frame(minWidth: 44, minHeight: 44)
                }
                .disabled(!item.isEnabled)
                .accessibilityLabel(item.title)
                .accessibilityIdentifier(item.id)
            }
            if !toolbar.menu.isEmpty {
                Menu {
                    ForEach(toolbar.menu) { item in
                        Button(item.title, action: item.perform)
                            .disabled(!item.isEnabled)
                            .accessibilityIdentifier(item.id)
                    }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44)
                }
                .accessibilityLabel("More actions")
                .accessibilityIdentifier(toolbar.menuIdentifier)
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func buttonLabel(_ item: AppModeToolbarAction) -> some View {
        if item.isLoading {
            ProgressView().controlSize(.small)
        } else if item.showsTitle {
            Label(item.title, systemImage: item.icon ?? "list.bullet")
                .font(.custom("CrimsonPro-Regular", size: 18, relativeTo: .body)).fontWeight(.medium).lineLimit(1).minimumScaleFactor(0.85)
        } else if let icon = item.icon {
            Image(systemName: icon)
        } else {
            Text(item.title)
        }
    }
}
