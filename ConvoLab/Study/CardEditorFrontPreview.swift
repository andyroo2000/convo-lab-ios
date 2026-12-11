import SwiftUI

struct CardEditorFrontPreview: View {
    let store: StudyStore
    let player: StudyAudioPlayer
    let card: StudyCard?
    let draft: StudyCardDraft
    let kind: StudyCardCreationKind
    let stagedImage: UIImage?
    let audioURL: URL?
    let trackID: String

    var body: some View {
        let face = Self.front(for: draft, editing: card)
        Section {
            VStack(spacing: 12) {
                Text("Front of card")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(StudyWashiStyle.secondaryInk)
                StudyPromptFace(face: face, store: store, showsReplay: kind == .audioRecognition, stagedImage: stagedImage) {
                    if kind == .audioRecognition {
                        audioPreview
                    } else if kind == .productionImage, face.imageURL == nil, stagedImage == nil {
                        Label("Image needed", systemImage: "photo")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .environment(\.colorScheme, .light)
            .listRowBackground(StudyWashiStyle.paper)
        }
    }

    static func front(for draft: StudyCardDraft, editing card: StudyCard?) -> StudyCardPresentation.Face {
        if let card {
            StudyCardEditorProjection.updating(card, with: draft, at: .now).card.presentation.front
        } else {
            StudyCardEditorProjection.creating(draft, id: "preview", at: .now).card.presentation.front
        }
    }

    private var audioPreview: some View {
        let playing = player.isCurrent(trackID) && player.isPlaying
        return VStack {
            Button {
                if let audioURL {
                    player.play(url: audioURL, trackID: trackID)
                }
            } label: {
                StudySpeakerIcon(playing: playing)
            }
            .buttonStyle(StudyWashiAudioButtonStyle(playing: playing))
            .accessibilityLabel("Play prompt audio")
            .disabled(audioURL == nil || player.isBlockedByLongFormAudio)
            if audioURL == nil {
                Text(card == nil ? "Prepare to generate audio" : "Audio unavailable")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}
