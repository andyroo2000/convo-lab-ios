import SwiftUI

struct PracticeView: View {
    @Bindable var model: PracticeModel
    let knownKanji: Set<Character>
    @Environment(\.dismiss) private var dismiss
    @Environment(\.journalTypography) private var typography

    @State private var edges = PracticeScrollEdges()

    private var lesson: PracticeState? {
        guard let state = model.session?.state, state.showsLesson, model.preparation == nil else { return nil }
        return state
    }

    var body: some View {
        VStack(spacing: 0) {
            if let lesson {
                PracticeLessonHeader(model: model, state: lesson, scrolled: edges.scrolled)
                    .background(PracticeBackGesture())
                    .zIndex(1)
            }
            ScrollViewReader { reader in
                practice
                    .onScrollGeometryChange(for: PracticeScrollEdges.self, of: { PracticeScrollEdges($0) }) { _, value in
                        edges = value
                    }
                    .modifier(PracticeReplyMotion(model: model, reader: reader))
                    .overlay(alignment: .bottom) {
                        if edges.awayFromLatest, model.introduction == .settled, let lesson,
                           !lesson.turns.isEmpty || !model.history.points.isEmpty {
                            PracticeLatestMessage(reader: reader)
                        }
                    }
                    .modifier(PracticeKeyboardDock(model: model))
            }
        }
        .background(PracticeStyle.paper)
        .navigationTitle("Practice").navigationBarTitleDisplayMode(.inline)
        .toolbar(lesson == nil ? .visible : .hidden, for: .navigationBar)
        .environment(\.colorScheme, .light)
    }

    private var practice: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if let preparation = model.preparation {
                    PracticePreparing(stage: preparation, avatar: model.tutorAvatar)
                } else {
                    if let session = model.session {
                        if !session.state.showsLesson { header(session.state) }
                        content(session)
                    }
                    if model.needsStatus { PracticeStatus(model: model) }
                }
            }.id("practice-start").frame(maxWidth: 900).padding(.horizontal, 18)
                .padding(.top, 24).padding(.bottom, model.showsComposer ? 12 : 24).frame(maxWidth: .infinity)
            Color.clear.frame(height: 1).id("practice-tail")
        }
            // Let the shared model finish opening even if the learner briefly goes back.
            // Only polling belongs to the lifetime of this screen.
            .onAppear { Task { await model.openPractice() } }
            .task(id: model.shouldWatch) { await model.watch() }
            .onDisappear { Task { await model.flush() } }
    }

    private func header(_ state: PracticeState) -> some View {
        Text(state.phase == "complete" ? "Practice finished" : "Journal practice")
            .font(.custom("CrimsonPro-Regular", size: 34, relativeTo: .title).weight(.semibold))
            .foregroundStyle(Color(uiColor: JournalPopoverStyle.ink))
    }

    @ViewBuilder private func content(_ session: PracticeSession) -> some View {
        if session.state.phase == "topics", session.state.topicsReady {
            PracticeTopicsView(model: model, knownKanji: knownKanji) { Task { await model.send("select") } }
        }
        if session.state.showsLesson { points(session.state) }
        transcript(session.state.turns, complete: session.state.phase == "complete")
        if let pending = session.pendingText ?? model.draft.pending?.text, model.arrival == nil {
            PracticeBubble(learner: true, avatar: model.narratorAvatar) { PracticeText(text: pending, knownKanji: knownKanji, learner: true) }
        }
        if session.state.phase == "explanation", !model.asking { startExercise }
        if session.state.phase == "complete", model.arrival?.holding != true { completion }
    }

    @ViewBuilder private var startExercise: some View {
        if model.interactive {
            Button("Start exercise") { Task { await model.send("ready") } }
                .buttonStyle(PracticeButtonStyle(compact: true))
                .frame(maxWidth: .infinity)
                .transition(.opacity)
        } else if model.introduction == .typing || model.introduction == .revealing {
            // Include the action in the scroll measurement as the check-in grows.
            Color.clear.frame(height: 44).accessibilityHidden(true)
        }
    }

    @ViewBuilder private func points(_ current: PracticeState) -> some View {
        let history = model.history.points
        ForEach(history, id: \.topicIndex) { point in
            PracticePointIntro(state: point, avatar: model.tutorAvatar, knownKanji: knownKanji,
                               hasBridge: point.topicIndex != history.first?.topicIndex)
            // Turn identifiers can repeat across points. Only the live transcript
            // has reader targets and participates in reply presentation.
            ForEach(PracticeTranscriptRow.rows(for: point.turns)) { row in transcriptBubble(row) }
        }
        PracticePointIntro(state: current, avatar: model.tutorAvatar, knownKanji: knownKanji,
                           hasBridge: !history.isEmpty, stage: model.introduction)
            .id("practice-intro")
    }

    private func transcript(_ turns: [PracticeTurn], complete: Bool = false) -> some View {
        let rows = PracticeTranscriptRow.rows(for: turns, complete: complete)
        return ForEach(model.arrival?.presenting(rows) ?? rows, id: \.bubbleID) { row in
            transcriptBubble(row).id(row.bubbleID)
                .transition(.identity)
        }
    }

    private func transcriptBubble(_ row: PracticeTranscriptRow) -> some View {
        let turn = row.turn
        let learner = turn.role == "learner"
        return PracticeBubble(learner: learner, avatar: learner ? model.narratorAvatar : model.tutorAvatar,
                              reaction: row.reaction, popReaction: row.popReaction, motion: row.motion) {
            VStack(alignment: .leading, spacing: 12) {
                if let note = row.note {
                    tutorLabel(note)
                        .padding(.bottom, turn.isQuestion ? 12 : 0)
                        .overlay(alignment: .bottom) { if turn.isQuestion { Divider().overlay(PracticeStyle.blueBorder) } }
                        .foregroundStyle(Color(uiColor: JournalPopoverStyle.ink))
                }
                if row.needsCue {
                    tutorLabel("Now try this one.")
                        .foregroundStyle(Color(uiColor: JournalPopoverStyle.ink))
                }
                if row.note == nil || !turn.isConfirmation {
                    PracticeText(text: turn.text, knownKanji: knownKanji, learner: learner, segments: turn.segments)
                }
                if !turn.blocks.isEmpty { PracticeExamples(blocks: turn.blocks, knownKanji: knownKanji) }
            }
        }
    }

    private func tutorLabel(_ text: String) -> Text {
        let label = PracticeText(text: text, knownKanji: knownKanji).attributedText(using: typography)
        return Text(AttributedString(label))
    }

    private var completion: some View {
        VStack(alignment: .leading, spacing: 24) {
            PracticeBubble(avatar: model.tutorAvatar) { PracticeText(text: "We can stop here. You can come back whenever you’d like to practice more.", knownKanji: knownKanji) }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { completionButtons }
                VStack(alignment: .leading, spacing: 16) { completionButtons }
            }
        }
    }

    @ViewBuilder private var completionButtons: some View {
        Button("Back to Journal") { dismiss() }.buttonStyle(PracticeButtonStyle())
        Button("Practice again") { Task { await model.send("restart") } }.buttonStyle(PracticeButtonStyle(secondary: true)).disabled(model.busy)
    }
}
