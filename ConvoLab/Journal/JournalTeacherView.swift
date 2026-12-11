import SwiftUI

struct JournalTeacherView: View {
    let feedback: JournalFeedback?
    let knownKanji: Set<Character>
    @State private var showEnglish = false
    @Environment(\.journalTutorRevision) private var tutorRevision
    @State private var player = JournalAudioPlayer()
    @State private var model: JournalTutorModel

    init(entry: JournalEntryModel, analysis: JournalAnalysis, feedback: JournalFeedback, knownKanji: Set<Character>, savedQuestion: JournalTutorQuestion? = nil) {
        self.feedback = feedback
        self.knownKanji = knownKanji
        _model = State(initialValue: JournalTutorModel(entry: entry, analysis: analysis, savedQuestion: savedQuestion))
    }

    init(question: JournalTutorQuestion, parentID: String, service: JournalService, knownKanji: Set<Character>) {
        feedback = nil; self.knownKanji = knownKanji
        _model = State(initialValue: JournalTutorModel(entryID: parentID, service: service, savedQuestion: question))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.choosing { JournalTutorPicker(model: model) }
            questionRibbon
            if let error = player.errorMessage { Text(error).font(.footnote).foregroundStyle(.red) }
            if let error = model.errorMessage {
                Text(error).font(.footnote).foregroundStyle(.red)
                Button("Retry tutor") { Task { await model.load() } }.font(.footnote)
            }
        }.task { await model.load() }
            .onChange(of: model.question?.id) { player.stop() }
            .onChange(of: tutorRevision) {
                Task { await model.refreshUnassignedTutor() }
            }
    }

    private var questionRibbon: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if let tutor = model.question?.tutor {
                    JournalTutorPortrait(tutor: tutor).frame(width: 88, height: 88).background(.white, in: Circle())
                        .clipShape(Circle()).accessibilityLabel("\(tutor.name), your tutor")
                }
                if let question = model.question, question.tutor != nil {
                    JournalQuestionAudioView(model: model, question: question, player: player).id(question.id)
                }
                Spacer(minLength: 0)
                JournalQuestionControls(showEnglish: $showEnglish)
            }.padding(.horizontal, 10).padding(.vertical, 10).frame(minHeight: 108)
                .background(Color(red: 0.894, green: 0.937, blue: 0.988))
                .overlay(alignment: .bottom) { JournalRibbonProgress(player: player) }
            JournalSentenceText(text: model.question?.reading ?? feedback?.questionReading ?? "", knownKanji: knownKanji, player: player)
                .environment(\.journalTypography, JournalTypography(font: "serif", size: 20))
                .padding(14)
            if showEnglish {
                Text(model.question?.translation ?? feedback?.questionTranslation ?? "")
                    .font(.custom("Georgia", size: 16, relativeTo: .body))
                    .padding(.horizontal, 14).padding(.bottom, 14)
            }
        }.foregroundStyle(Color(uiColor: JournalPopoverStyle.ink))
            .background(.white).clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(uiColor: JournalPopoverStyle.tutorOutline)))
            .environment(\.colorScheme, .light)
    }
}

private struct JournalTutorPicker: View {
    let model: JournalTutorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Choose your tutor").font(JournalDialogStyle.heading)
                Spacer()
                if model.question?.tutor != nil { JournalDialogCloseButton(label: "Cancel") { model.choosing = false }.disabled(model.isBusy) }
            }
            HStack(spacing: 12) {
                ForEach(model.preferences?.tutors ?? []) { tutor in
                    Button { Task { await model.choose(tutor) } } label: {
                        JournalAvatarChoice(url: tutor.avatarUrl, selected: model.preferences?.selectedId == tutor.id)
                    }.buttonStyle(.plain).disabled(model.isBusy)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(tutor.name)
                        .accessibilityAddTraits(model.preferences?.selectedId == tutor.id ? .isSelected : [])
                }
            }
            if model.isBusy { ProgressView("Saving tutor…") }
        }.modifier(JournalDialogCard())
    }
}

private struct JournalTutorPortrait: View {
    let tutor: JournalTutor
    var body: some View {
        JournalAvatar(url: tutor.avatarUrl)
    }
}
