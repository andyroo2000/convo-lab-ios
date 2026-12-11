import SwiftUI

struct PracticeView: View {
    @Bindable var model: PracticeModel
    let knownKanji: Set<Character>
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollViewReader { reader in
            practice.onChange(of: model.session?.state.turns.last?.id) {
                guard let turns = model.session?.state.turns else { return }
                if let target = PracticeTranscriptRow.scrollTarget(for: turns) { reader.scrollTo(target, anchor: .top) }
            }
        }
    }

    private var practice: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if let session = model.session {
                    header(session.state.phase)
                    if session.state.phase == "complete" {
                        transcript(session.state.turns, complete: true)
                        completion
                    } else { content(session) }
                }
                PracticeStatus(model: model)
            }.frame(maxWidth: 900).padding(.horizontal, 18).padding(.vertical, 24).frame(maxWidth: .infinity)
        }.background(PracticeStyle.paper).navigationTitle("Practice").navigationBarTitleDisplayMode(.inline)
            .task { await model.refresh(); await model.portraits() }
            .task(id: model.session?.busy) { await model.watch() }
            .onDisappear { Task { await model.flush() } }
            .environment(\.colorScheme, .light)
            .toolbar(.visible, for: .navigationBar)
            .modifier(PracticeKeyboardDock(model: model))
    }

    private func header(_ phase: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(phase == "complete" ? "Practice finished" : "Exercises").font(.custom("CrimsonPro-SemiBold", size: 34))
            Spacer()
            if !["complete", "topics"].contains(phase) { Button("Finish for now") { Task { await model.send("finish") } }.disabled(model.busy) }
        }.foregroundStyle(Color(uiColor: JournalPopoverStyle.ink))
    }

    @ViewBuilder private func content(_ session: PracticeSession) -> some View {
        if session.state.phase == "topics", session.state.topicsReady {
            PracticeTopicsView(model: model, knownKanji: knownKanji) { Task { await model.send("select") } }
        }
        if session.state.phase == "explanation", let teaching = session.state.lesson?.teaching { explanation(teaching) }
        transcript(session.state.turns)
        if let pending = session.pendingText {
            PracticeBubble(learner: true, avatar: model.narratorAvatar) { PracticeText(text: pending, knownKanji: knownKanji, learner: true) }
        }
        if ["explanation", "exercise", "feedback"].contains(session.state.phase) {
            PracticeActions(model: model)
            if model.showsComposer { PracticeComposerView(model: model) }
        }
    }

    private func transcript(_ turns: [PracticeTurn], complete: Bool = false) -> some View {
        ForEach(PracticeTranscriptRow.rows(for: turns, complete: complete)) { row in
            transcriptBubble(row).id(row.id)
        }
    }

    private func transcriptBubble(_ row: PracticeTranscriptRow) -> some View {
        let turn = row.turn
        let learner = turn.role == "learner"
        return PracticeBubble(learner: learner, avatar: learner ? model.narratorAvatar : model.tutorAvatar, reaction: row.reaction) {
            VStack(alignment: .leading, spacing: 12) {
                if let note = row.note {
                    Text(verbatim: note).font(.custom("CrimsonPro-Regular", size: 19))
                        .foregroundStyle(Color(uiColor: JournalPopoverStyle.ink))
                    if turn.isQuestion {
                        Rectangle().fill(PracticeStyle.blueBorder).frame(height: 1).accessibilityHidden(true)
                        if row.needsCue {
                            Text("Now try this one.").font(.custom("CrimsonPro-Regular", size: 19))
                                .foregroundStyle(Color(uiColor: JournalPopoverStyle.ink))
                        }
                    }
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
            PracticeBubble(avatar: model.tutorAvatar) { PracticeText(text: "Does that make sense so far?", knownKanji: knownKanji) }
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
