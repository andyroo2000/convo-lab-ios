import SwiftUI

struct StudyReviewHeader<Navigation: View, Actions: View>: View {
    let progress: StudyCardProgress
    let queueCounts: StudyQueueCountsView
    @ViewBuilder var navigation: Navigation
    @ViewBuilder var actions: Actions

    var body: some View {
        StudyCardProgressView(progress: progress)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                navigation.fixedSize()
                queueCounts.fixedSize()
                Spacer(minLength: 0)
                controls
            }
            VStack(alignment: .leading, spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        navigation.fixedSize()
                        Spacer(minLength: 0)
                        controls
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        navigation
                        controls.frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                queueCounts
            }
        }
        .padding(.top, 4)
        .padding(.horizontal, 12)
    }

    private var controls: some View {
        HStack(spacing: 0) { actions }.fixedSize()
    }
}

struct StudyAnswerReplayButton: View {
    let player: StudyAudioPlayer
    let trackID: String
    let unavailable: Bool
    let replay: () -> Void

    var body: some View {
        let playing = player.isPlaying(trackID: trackID)
        Button(action: replay) {
            StudyReplayGlyph(playing: playing)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play answer audio")
        .accessibilityValue(playing ? "Playing" : "Not playing")
        .accessibilityIdentifier("StudyAnswerAudioButton")
        .accessibilityHint(hint)
        .disabled(player.isBlockedByLongFormAudio)
    }

    private var hint: String {
        if player.isBlockedByLongFormAudio { return "Pause Daily Audio before playing a study card." }
        if unavailable { return "Retry loading the recording." }
        return "Plays downloaded study audio."
    }
}

struct StudyPromptReplayButton: View {
    let player: StudyAudioPlayer
    let trackID: String
    let replay: () -> Void

    var body: some View {
        let playing = player.isPlaying(trackID: trackID)
        Button(action: replay) {
            StudySpeakerIcon(playing: playing)
        }
        .accessibilityLabel("Play prompt audio")
        .accessibilityValue(playing ? "Playing" : "Not playing")
        .disabled(player.isBlockedByLongFormAudio)
        .buttonStyle(StudyWashiAudioButtonStyle(playing: playing))
    }
}

private extension StudyAudioPlayer {
    func isPlaying(trackID: String) -> Bool {
        isCurrent(trackID) && isPlaying
    }
}
