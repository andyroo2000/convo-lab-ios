import SwiftUI

struct PracticeView: View {
    @Bindable var model: PracticeModel
    let knownKanji: Set<Character>
    @Environment(\.dismiss) private var dismiss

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
                        if edges.awayFromLatest, let lesson, !lesson.turns.isEmpty {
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
                .animation(model.arrival == nil ? nil : .easeOut(duration: 0.32), value: model.arrival?.request.requestId)
                .animation(model.arrival?.lateQuestionID == nil ? nil : .easeInOut(duration: 0.52), value: model.arrival?.lateQuestionID)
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
        if session.state.phase == "explanation", let teaching = session.state.lesson?.teaching { explanation(teaching) }
        transcript(session.state.turns, complete: session.state.phase == "complete")
        if let pending = session.pendingText ?? model.draft.pending?.text, model.arrival == nil {
            PracticeBubble(learner: true, avatar: model.narratorAvatar) { PracticeText(text: pending, knownKanji: knownKanji, learner: true) }
        }
        if session.state.phase == "explanation", model.interactive, !model.asking {
            Button("Start exercise") { Task { await model.send("ready") } }
                .buttonStyle(PracticeButtonStyle(compact: true))
                .frame(maxWidth: .infinity)
                .transition(.opacity)
        }
        if session.state.phase == "complete", model.arrival?.holding != true { completion }
    }

    private func transcript(_ turns: [PracticeTurn], complete: Bool = false) -> some View {
        let rows = PracticeTranscriptRow.rows(for: turns, complete: complete)
        return ForEach(model.arrival?.presenting(rows) ?? rows, id: \.bubbleID) { row in
            transcriptBubble(row).id(row.bubbleID)
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: row.turn.role == "learner" ? 56 : 12)), removal: .identity))
        }
    }

    private func transcriptBubble(_ row: PracticeTranscriptRow) -> some View {
        let turn = row.turn
        let learner = turn.role == "learner"
        return PracticeBubble(learner: learner, avatar: learner ? model.narratorAvatar : model.tutorAvatar,
                              reaction: row.reaction, popReaction: row.popReaction, typing: row.typing) {
            VStack(alignment: .leading, spacing: 12) {
                if let note = row.note {
                    Text(verbatim: note).font(.custom("CrimsonPro-Regular", size: 19))
                        .padding(.bottom, turn.isQuestion ? 12 : 0)
                        .overlay(alignment: .bottom) { if turn.isQuestion { Divider().overlay(PracticeStyle.blueBorder) } }
                        .foregroundStyle(Color(uiColor: JournalPopoverStyle.ink))
                }
                if row.needsCue {
                    Text("Now try this one.").font(.custom("CrimsonPro-Regular", size: 19))
                        .foregroundStyle(Color(uiColor: JournalPopoverStyle.ink))
                }
                if row.note == nil || !turn.isConfirmation {
                    PracticeText(text: turn.text, knownKanji: knownKanji, learner: learner, segments: turn.segments)
                }
                if !turn.blocks.isEmpty { PracticeExamples(blocks: turn.blocks, knownKanji: knownKanji) }
            }
        }
    }

    private func explanation(_ teaching: PracticeTeaching) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 16) {
                PracticeText(text: teaching.title, knownKanji: knownKanji)
                PracticeText(text: teaching.explanation, knownKanji: knownKanji)
                PracticeExamples(blocks: teaching.examples, knownKanji: knownKanji)
            }.padding(24).background(PracticeStyle.green, in: .rect(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(PracticeStyle.greenBorder))
            if model.introduction != .reading {
                PracticeBubble(avatar: model.tutorAvatar, typing: model.introduction == .typing) {
                    PracticeText(text: "Does that make sense so far?", knownKanji: knownKanji)
                        .transition(.opacity.combined(with: .offset(y: 12)))
                }.transition(.opacity.combined(with: .offset(y: 12)))
            }
        }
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
