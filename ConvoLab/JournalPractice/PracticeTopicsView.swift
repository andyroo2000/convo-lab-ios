import SwiftUI

struct PracticeTopicsView: View {
    @Bindable var model: PracticeModel
    let knownKanji: Set<Character>
    let start: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if model.session?.state.topics.isEmpty == true {
                Text("There aren’t any points that need practice from this entry.")
            } else {
                Text("Choose the points you’d like to work on.")
                ForEach(model.session?.state.topics ?? []) { topic in
                    Button { toggle(topic.id) } label: {
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: model.selected.contains(topic.id) ? "checkmark.square.fill" : "square")
                                .font(.title2).foregroundStyle(PracticeStyle.accent).padding(.top, 8)
                            VStack(alignment: .leading, spacing: 6) {
                                PracticeText(text: topic.title, knownKanji: knownKanji)
                                if topic.kind == "optional" { Text("Optional improvement").font(.caption).foregroundStyle(.secondary) }
                                PracticeText(text: topic.reason, knownKanji: knownKanji)
                            }.allowsHitTesting(false)
                        }.padding(16).contentShape(Rectangle()).background(.white, in: .rect(cornerRadius: 10))
                            .overlay(alignment: .leading) { Rectangle().fill(PracticeStyle.accent).frame(width: 3) }
                    }.buttonStyle(.plain).accessibilityAddTraits(model.selected.contains(topic.id) ? .isSelected : [])
                }
                Button("Start practice", action: start).buttonStyle(PracticeButtonStyle()).disabled(model.busy || model.selected.isEmpty)
            }
        }.disabled(model.busy)
    }

    private func toggle(_ id: String) {
        if model.selected.contains(id) { model.selected.remove(id) } else { model.selected.insert(id) }
    }
}
