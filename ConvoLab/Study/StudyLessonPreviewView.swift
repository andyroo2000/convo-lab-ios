import SwiftUI

struct StudyLessonPreviewView<EndControl: View>: View {
    let store: StudyStore
    let player: StudyAudioPlayer
    let card: StudyCard
    @Binding var index: Int
    let startQuiz: () -> Void
    let editCard: (() -> Void)?
    let editingChanged: (Bool) -> Void
    @ViewBuilder let endControl: () -> EndControl
    @State private var session = ClozeReviewSession()
    @State private var playback = StudyLessonPlayback()
    @Environment(\.horizontalSizeClass) private var widthClass

    private var preview: StudyCard? {
        card.requiresClozeAttempt ? session.prompt?.card : card
    }

    private var ready: Bool {
        !card.requiresClozeAttempt || (session.revealed && !session.busy)
    }

    var body: some View {
        VStack(spacing: 18) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    endControl()
                    Spacer(minLength: 0)
                    controls
                }
                VStack(alignment: .leading, spacing: 0) {
                    endControl()
                    controls.frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            VStack(spacing: 16) {
                header
                if let audioMessage {
                    Text(audioMessage)
                        .font(.callout).foregroundStyle(.secondary)
                        .accessibilityIdentifier("LessonAudioUnavailable")
                }
                GeometryReader { space in
                    ScrollView {
                        lessonContent
                            .frame(maxWidth: .infinity, minHeight: space.size.height)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
                Divider().overlay(StudyWashiStyle.noteRule.opacity(0.65))
                StudyLessonNavigation(index: $index, count: store.cards.count, ready: ready, startQuiz: startQuiz)
            }
            .padding(widthClass == .regular ? 32 : 18)
            .background(Color(red: 1, green: 0.992, blue: 0.957))
            .overlay(alignment: .top) {
                Rectangle().fill(Color(red: 0.51, green: 0.62, blue: 0.53)).frame(height: 4)
            }
            .clipShape(.rect(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(StudyWashiStyle.noteRule.opacity(0.65)) }
        }
        .frame(maxWidth: 820, maxHeight: 660)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: card.id) { if card.requiresClozeAttempt { await begin() } }
        .onChange(of: card.audioURL) { playback.stop(player: player) }
        .onDisappear { session.stop(); playback.stop(player: player) }
    }

    private var header: some View {
        let title = Text("First look")
            .font(.custom("CrimsonPro-Regular", size: widthClass == .regular ? 32 : 26, relativeTo: .title2).bold())
            .foregroundStyle(Color(red: 0.13, green: 0.29, blue: 0.22))
            .accessibilityAddTraits(.isHeader)
        let position = Text("Card \(index + 1) of \(store.cards.count)")
            .font(StudyWashiStyle.actionFont)
            .foregroundStyle(StudyWashiStyle.muted)
        return ViewThatFits(in: .horizontal) {
            HStack { title.fixedSize(); Spacer(); position.fixedSize() }
            VStack(alignment: .leading) { title; position }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var lessonContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let preview {
                StudyLessonText(card: preview, store: store, regular: widthClass == .regular)
            } else if session.busy {
                ProgressView("Preparing lesson…")
            } else {
                Button("Retry lesson") { Task { await begin() } }
            }
            if let error = session.error {
                Text(error).foregroundStyle(.red)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 0) { edit; replay }.fixedSize()
    }

    @ViewBuilder
    private var edit: some View {
        if card.requiresClozeAttempt, ready {
            ClozeReviewEditButton(session: session, store: store, player: player) { editing in
                if editing { playback.stop(player: player) }
                editingChanged(editing)
            }
        } else if let editCard {
            Button {
                playback.stop(player: player)
                editCard()
            } label: {
                Image(systemName: "pencil").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Edit card")
            .accessibilityIdentifier("StudyAnswerEditButton")
        }
    }

    private var trackID: String? {
        if card.requiresClozeAttempt { return session.recording?.trackID }
        return card.audioURL == nil ? nil : StudyLessonPlayback.trackID(for: card)
    }

    private var audioMessage: String? {
        guard trackID != nil else { return nil }
        if player.isBlockedByLongFormAudio { return "Pause Daily Audio to hear this card." }
        if playback.unavailable || session.audioUnavailable { return "Audio unavailable. Tap the speaker to retry." }
        return nil
    }

    @ViewBuilder
    private var replay: some View {
        if let trackID {
            let playing = player.isCurrent(trackID) && player.isPlaying
            Button {
                playback.play(card: card, session: session, store: store, player: player)
            } label: {
                StudyLessonReplayLabel(playing: playing)
                    .opacity(playback.request == nil ? 1 : 0)
                    .overlay { if playback.request != nil { ProgressView() } }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play card audio")
            .accessibilityValue(playing ? "Playing" : "Not playing")
            .accessibilityHint(audioMessage ?? "Play this card’s recording.")
            .accessibilityIdentifier("StudyLessonAudioButton")
            .keyboardShortcut(.space, modifiers: [])
            .disabled(player.isBlockedByLongFormAudio || !ready || playback.request != nil)
        }
    }

    private func begin() async {
        await session.begin(card: card, practice: false, store: store, lesson: true, teaching: true)
    }
}

struct StudyLessonReplayLabel: View {
    let playing: Bool
    @Environment(\.horizontalSizeClass) private var widthClass

    var body: some View {
        HStack(spacing: 8) {
            StudyReplayGlyph(playing: playing)
            if widthClass == .regular { Text("Replay").font(StudyWashiStyle.actionFont) }
        }
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(.rect)
    }
}

private struct StudyLessonText: View {
    let card: StudyCard
    let store: StudyStore
    let regular: Bool

    var body: some View {
        let face = card.presentation.back
        let heading = face.heading ?? card.presentation.front.heading
        let centered = heading.map { StudyReadingSize($0).alignment == .center } ?? false
        VStack(alignment: centered ? .center : .leading, spacing: regular ? 24 : 16) {
            if let heading {
                if centered {
                    StudyReadingHeading(text: heading, knownKanji: store.knownKanji)
                } else {
                    japanese(heading, size: regular ? 30 : 23)
                }
            }
            if let image = face.imageURL {
                StudyCardImage(remoteURL: image, accessibilityLabel: "Answer image", store: store)
            }
            ForEach(face.textBlocks) { block in
                switch block.role {
                case .sentenceJapanese, .restoredText:
                    japanese(block.text, size: regular ? 24 : 20)
                case .meaning, .sentenceEnglish, .note:
                    Text(block.text)
                        .font(.custom("CrimsonPro-Regular", size: regular ? 25 : 21, relativeTo: .body))
                        .multilineTextAlignment(centered ? .center : .leading)
                        .foregroundStyle(Color(red: 0.28, green: 0.33, blue: 0.28))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
        .padding(.vertical, 8)
    }

    private func japanese(_ text: String, size: CGFloat) -> some View {
        StudyRubyText(text, knownKanji: store.knownKanji, pointSize: size, weight: .medium,
                      color: UIColor(red: 0.16, green: 0.23, blue: 0.19, alpha: 1), alignment: .left,
                      extraLineSpacing: 6, readingColor: UIColor(StudyWashiStyle.secondaryInk))
    }
}

private struct StudyLessonNavigation: View {
    @Binding var index: Int
    let count: Int
    let ready: Bool
    let startQuiz: () -> Void
    private let green = Color(red: 0.21, green: 0.40, blue: 0.29)

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack { dots; Spacer(); previous; advance }
            HStack { previous; Spacer(); advance }
            VStack { previous; advance }
        }
        .font(StudyWashiStyle.actionFont.weight(.semibold))
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var dots: some View {
        HStack(spacing: 5) {
            ForEach(0..<count, id: \.self) { position in
                Capsule().fill(position == index ? green : StudyWashiStyle.noteRule.opacity(0.5))
                    .frame(width: position == index ? 21 : 8, height: 8)
            }
        }
        .accessibilityHidden(true)
    }

    private var previous: some View {
        Button {
            index = max(index - 1, 0)
        } label: {
            Label("Previous", systemImage: "arrow.left")
                .foregroundStyle(green)
                .padding(.horizontal, 14).frame(minHeight: 44)
                .overlay { Capsule().strokeBorder(green.opacity(0.55)) }
        }
        .disabled(index == 0)
    }

    private var advance: some View {
        let last = index == count - 1
        return Button {
            if last { startQuiz() } else { index += 1 }
        } label: {
            HStack {
                Text(last ? "Start quiz" : "Next")
                Image(systemName: "arrow.right").accessibilityHidden(true)
            }
            .padding(.horizontal, 19).frame(minHeight: 44)
            .foregroundStyle(.white).background(green, in: Capsule())
        }
        .disabled(!ready)
    }
}
