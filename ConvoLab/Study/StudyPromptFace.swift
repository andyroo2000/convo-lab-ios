import SwiftUI

/// Review and the editor preview use the same image, reading and hint layout.
struct StudyPromptFace<Replay: View>: View {
    let face: StudyCardPresentation.Face
    let store: StudyStore
    var stagedImage: UIImage?
    @ViewBuilder var replay: Replay

    var body: some View {
        VStack(spacing: 18) {
            promptImage()
            replay
            if let heading = face.heading {
                StudyReadingHeading(text: heading, knownKanji: store.knownKanji)
            }
            if let supportingText = face.supportingText {
                Text(supportingText)
                    .font(.custom("CrimsonPro-Regular", size: 24, relativeTo: .title2))
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(StudyWashiStyle.ink)
            }
        }
    }

    @ViewBuilder
    private func promptImage() -> some View {
        if let stagedImage {
            Image(uiImage: stagedImage)
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 280)
                .clipShape(.rect(cornerRadius: 12))
                .accessibilityLabel("Selected photo")
        } else if let imageURL = face.imageURL {
            StudyCardImage(remoteURL: imageURL, accessibilityLabel: face.supportingText ?? "Study prompt image", store: store)
        }
    }
}
