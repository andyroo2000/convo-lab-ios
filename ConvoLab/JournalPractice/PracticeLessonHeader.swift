import SwiftUI

nonisolated struct PracticeScrollEdges: Equatable {
    let scrolled: Bool
    let awayFromLatest: Bool

    init(_ geometry: ScrollGeometry? = nil) {
        let visible = geometry?.visibleRect ?? .zero
        scrolled = visible.minY > 1
        awayFromLatest = (geometry?.contentSize.height ?? 0) - visible.maxY > 70
    }
}

struct PracticeLatestMessage: View {
    let reader: ScrollViewProxy
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.28)) {
                reader.scrollTo("practice-tail", anchor: .bottom)
            }
        } label: {
            Label("Latest message", systemImage: "arrow.down")
                .font(.subheadline.weight(.medium)).foregroundStyle(PracticeStyle.accent)
                .padding(.horizontal, 16).frame(minHeight: 44)
                .background(PracticeStyle.paper, in: Capsule())
                .overlay(Capsule().stroke(PracticeStyle.greenBorder))
                .shadow(color: .black.opacity(0.11), radius: 4, y: 2)
        }.padding(.bottom, 8)
    }
}

struct PracticeLessonHeader: View {
    let model: PracticeModel
    let state: PracticeState
    let scrolled: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontal
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var pending: Destination?

    private enum Destination: String, Identifiable {
        case next, finish
        var id: String { rawValue }
        var label: String { self == .next ? "Next point" : "Finish practice" }
    }

    private var compact: Bool { horizontal == .compact }
    private var iconOnly: Bool { typeSize.isAccessibilitySize && (compact || typeSize >= .accessibility3) }
    private var destination: Destination { state.hasNextPoint ? .next : .finish }

    var body: some View {
        VStack(spacing: 5) {
            if typeSize.isAccessibilitySize || (compact && typeSize >= .xxLarge) {
                point
                HStack { back; Spacer(); advance; options }
            } else {
                HStack(spacing: 6) {
                    back
                    point.frame(maxWidth: .infinity)
                    HStack(spacing: 0) { advance; options }
                }
            }
            HStack(spacing: 4) {
                ForEach(state.topicIds.indices, id: \.self) { index in
                    Capsule().fill(index <= state.topicIndex ? PracticeStyle.accent : PracticeStyle.greenBorder)
                        .frame(height: 4)
                }
            }.accessibilityHidden(true)
        }
        .font(.subheadline.weight(.medium)).foregroundStyle(PracticeStyle.accent)
        .padding(.bottom, 10).frame(maxWidth: 900).padding(.horizontal, compact ? 12 : 18)
        .frame(maxWidth: .infinity)
        .background {
            PracticeStyle.paper.shadow(color: .black.opacity(scrolled ? 0.12 : 0), radius: 4, y: 3)
        }
        .overlay(alignment: .bottom) { Rectangle().fill(PracticeStyle.greenBorder).frame(height: 1) }
        .alert(item: $pending) { target in
            Alert(title: Text("Discard this answer?"),
                  message: Text(target == .next ? "Moving to the next point will discard your unsent answer."
                                                : "Finishing practice will discard your unsent answer."),
                  primaryButton: .destructive(Text("Discard answer")) { moveOn(target) },
                  secondaryButton: .cancel(Text("Keep writing")))
        }
    }

    private var point: some View {
        HStack(spacing: 7) {
            Text("\(state.topicIndex + 1) / \(state.topicIds.count)")
                .font(.caption.weight(.medium)).monospacedDigit().fixedSize()
                .padding(.horizontal, 7).padding(.vertical, 4)
                .background(PracticeStyle.green, in: .rect(cornerRadius: 7))
                .accessibilityIdentifier("PracticeLessonPosition")
            Text(verbatim: state.pointTitle)
                .font(.custom("CrimsonPro-Regular", size: 19, relativeTo: .headline).weight(.semibold))
                .foregroundStyle(Color(red: 0.16, green: 0.32, blue: 0.18))
                .lineLimit(2).accessibilityIdentifier("PracticeLessonTitle")
        }
    }

    private var back: some View {
        Button {
            model.dismissKeyboard()
            dismiss()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.left")
                if !iconOnly { Text(compact ? "Entry" : "Back to entry") }
            }.frame(minWidth: 44, minHeight: 44)
        }.accessibilityLabel("Back to entry").fixedSize()
    }

    private var advance: some View {
        let enabled = model.interactive && state.canAdvance && !model.asking
        return Button {
            request(destination)
        } label: {
            HStack(spacing: 4) {
                if !iconOnly { Text(compact ? (state.hasNextPoint ? "Next" : "Finish") : destination.label) }
                Image(systemName: state.hasNextPoint ? "arrow.right" : "checkmark")
            }.frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(destination.label).fixedSize()
        .accessibilityHint(state.canAdvance ? "" : "Available after a correct answer or tutor feedback.")
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.42)
    }

    private var options: some View {
        PracticeOptions(model: model) { request(.finish) }
    }

    private func request(_ target: Destination) {
        model.dismissKeyboard()
        if model.showsComposer && !model.reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pending = target
        } else {
            moveOn(target)
        }
    }

    private func moveOn(_ target: Destination) {
        Task { await model.send(target.rawValue) }
    }
}
