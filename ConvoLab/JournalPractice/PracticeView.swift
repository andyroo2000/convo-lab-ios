import SwiftUI

struct PracticeView: View {
    @Bindable var model: PracticeModel
    let knownKanji: Set<Character>
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollViewReader { reader in
            practice.onChange(of: model.session?.state.turns.last?.id) {
                guard let turns = model.session?.state.turns else { return }
                let receipt = turns.last?.kind == "question" ? turns.dropLast().last : turns.last
                if let receipt, receipt.kind == "correct" { reader.scrollTo(receipt.id, anchor: .top) }
            }
        }
    }

    private var practice: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if let session = model.session {
                    header(session.state.phase)
                    if session.state.phase == "complete" { completion }
                    else { content(session) }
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
        ForEach(PracticeTranscriptRow.rows(for: session.state.turns)) { row in
            transcriptBubble(row).id(row.id)
        }
        if let pending = session.pendingText {
            PracticeBubble(learner: true, avatar: model.narratorAvatar) { PracticeText(text: pending, knownKanji: knownKanji, learner: true) }
        }
        if ["explanation", "exercise", "feedback"].contains(session.state.phase) {
            PracticeActions(model: model)
            if model.showsComposer { PracticeComposerView(model: model) }
        }
    }

    private func transcriptBubble(_ row: PracticeTranscriptRow) -> some View {
        let turn = row.turn
        let learner = turn.role == "learner"
        return PracticeBubble(learner: learner, avatar: learner ? model.narratorAvatar : model.tutorAvatar, isCorrect: row.receipt != nil) {
            VStack(alignment: .leading, spacing: 12) {
                PracticeText(text: turn.text, knownKanji: knownKanji, learner: learner, segments: turn.segments)
                if !turn.blocks.isEmpty { PracticeExamples(blocks: turn.blocks, knownKanji: knownKanji) }
                if let note = row.note {
                    Rectangle().fill(PracticeStyle.greenBorder).frame(height: 1).accessibilityHidden(true)
                    Text(verbatim: note).font(.custom("CrimsonPro-Regular", size: 19)).foregroundStyle(PracticeStyle.feedback)
                }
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
