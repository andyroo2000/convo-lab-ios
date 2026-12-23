import PhotosUI
import SwiftUI

struct CardEditorView: View {
    private enum IndependentImageAction: String, Identifiable {
        case save
        case regenerate

        var id: String { rawValue }
    }

    let store: StudyStore
    let player: StudyAudioPlayer
    let card: StudyCard?
    let serverDraft: StudyManualCardDraft?
    let timeStore: StudyTimeStore?
    private let contentOnly: Bool
    private let isRecoveringPendingCreate: Bool
    @Environment(\.scenePhase) private var scenePhase

    @State private var draft: StudyCardDraft
    @State private var inputs: CardEditorInputs
    @State private var clientDraftID: String
    @State private var creationKind: StudyCardCreationKind
    @State private var previewAudio: JSONValue?
    @State private var previewAudioRole: String?
    @State private var previewImage: JSONValue?
    @State private var isSaving = false
    @State private var isRegeneratingAudio = false
    @State private var isRegeneratingImage = false
    @State private var audioRegenerationTask: Task<Void, Never>?
    @State private var imageRegenerationTask: Task<Void, Never>?
    @State private var answerAudioLocalURL: URL?
    @State private var promptImageLocalURL: URL?
    @State private var answerImageLocalURL: URL?
    @State private var sharedImageLocalURL: URL?
    @State private var promptImagePreview: UIImage?
    @State private var answerImagePreview: UIImage?
    @State private var originalPromptImageLocalURL: URL?
    @State private var originalAnswerImageLocalURL: URL?
    @State private var originalPromptImagePreview: UIImage?
    @State private var originalAnswerImagePreview: UIImage?
    @State private var sharedImagePreview: UIImage?
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var stagedPhotoData: Data?
    @State private var stagedPhotoPreview: UIImage?
    @State private var createdPhotoTarget: StudyCard?
    @State private var showingCamera = false
    @State private var errorMessage: String?
    @State private var independentImageAction: IndependentImageAction?
    @Environment(\.dismiss) private var dismiss

    init(
        store: StudyStore,
        player: StudyAudioPlayer,
        card: StudyCard?,
        serverDraft: StudyManualCardDraft?,
        initialCreationKind: StudyCardCreationKind? = nil,
        initialDraft: StudyCardDraft? = nil,
        initialClientDraftID: String? = nil,
        timeStore: StudyTimeStore? = nil,
        contentOnly: Bool = false
    ) {
        self.store = store
        self.player = player
        self.card = card
        self.serverDraft = serverDraft
        self.timeStore = timeStore
        self.contentOnly = contentOnly
        var resolvedInitialDraft = Self.resolveInitialDraft(
            card: card,
            serverDraft: serverDraft,
            initialDraft: initialDraft,
            capabilities: store.capabilities.cardAuthoring
        )
        let advertisedCreationKinds = store.capabilities.cardAuthoring.creationKinds.compactMap(
            StudyCardCreationKind.init(rawValue:)
        )
        let requestedCreationKind = serverDraft?.creationKind
            ?? initialCreationKind
            ?? .practice(for: resolvedInitialDraft)
        let resolvedCreationKind = Self.resolveCreationKind(
            requestedCreationKind,
            isEditingExistingCard: card != nil,
            preservesDraftKind: serverDraft != nil || initialDraft != nil,
            advertisedCreationKinds: advertisedCreationKinds
        )
        if card == nil, serverDraft == nil, initialDraft == nil {
            resolvedInitialDraft.cardType = resolvedCreationKind.cardType
            resolvedInitialDraft.isAudioLedPrompt = resolvedCreationKind == .audioRecognition
            resolvedInitialDraft.isMediaLedPrompt = [.audioRecognition, .productionImage]
                .contains(resolvedCreationKind)
            resolvedInitialDraft.imagePlacement = resolvedCreationKind.defaultImagePlacement
        }
        _draft = State(initialValue: resolvedInitialDraft)
        _inputs = State(initialValue: CardEditorInputs(draft: resolvedInitialDraft, kind: resolvedCreationKind))
        _clientDraftID = State(
            initialValue: serverDraft?.id
                ?? initialClientDraftID
                ?? ClientIdentifier.ulid()
        )
        _creationKind = State(initialValue: resolvedCreationKind)
        _previewAudio = State(initialValue: serverDraft?.previewAudio)
        _previewAudioRole = State(initialValue: serverDraft?.previewAudioRole)
        _previewImage = State(initialValue: serverDraft?.previewImage)
        isRecoveringPendingCreate = card == nil
            && serverDraft == nil
            && initialDraft != nil
            && initialClientDraftID != nil
    }

    static func resolveInitialDraft(
        card: StudyCard?,
        serverDraft: StudyManualCardDraft?,
        initialDraft: StudyCardDraft?,
        capabilities: StudyCapabilities.CardAuthoring
    ) -> StudyCardDraft {
        if let card {
            StudyCardDraft(
                card: card,
                defaultAnswerAudioVoiceID: capabilities.defaultAnswerAudioVoiceId
            )
        } else if let serverDraft {
            StudyCardDraft(
                manualDraft: serverDraft,
                defaultAnswerAudioVoiceID: capabilities.defaultAnswerAudioVoiceId
            )
        } else if let initialDraft {
            initialDraft
        } else {
            StudyCardDraft(defaultAnswerAudioVoiceID: capabilities.randomDefaultVoiceId())
        }
    }

    static func resolveCreationKind(
        _ requestedCreationKind: StudyCardCreationKind,
        isEditingExistingCard: Bool,
        preservesDraftKind: Bool,
        advertisedCreationKinds: [StudyCardCreationKind]
    ) -> StudyCardCreationKind {
        let preservesExistingKind = isEditingExistingCard || preservesDraftKind
        let canUseRequestedKind = preservesExistingKind
            || advertisedCreationKinds.isEmpty
            || advertisedCreationKinds.contains(requestedCreationKind)
        return canUseRequestedKind
            ? requestedCreationKind
            : advertisedCreationKinds[0]
    }

    var body: some View {
        let prepared = preparedDraft
        NavigationStack {
            Form {
                Group {
                    practiceSection
                    CardEditorFieldSections(draft: $draft, inputs: $inputs, kind: creationKind)
                    if shouldShowPreview(prepared) {
                        CardEditorFrontPreview(
                            store: store, player: player, card: card, draft: prepared, kind: creationKind,
                            stagedImage: draft.imagePlacement.includesPrompt ? stagedPhotoPreview : nil,
                            audioURL: answerAudioLocalURL, trackID: answerAudioTrackID
                        )
                    }
                    CardEditorOptions(draft: $draft, inputs: $inputs, kind: creationKind)
                    mediaSection
                        .disabled(!canRegenerateMedia(prepared))
                    if card == nil, serverDraft == nil {
                        Section {
                            DisclosureGroup("Source and priority") {
                                StudyBookSourceFields(store: store, source: $draft.bookSource)
                                Toggle("Learn soon", isOn: Binding(get: { draft.learnSoon ?? false }, set: { draft.learnSoon = $0 }))
                            }
                        }
                        .task { await store.refreshPiles() }
                    }

                    if let card, !contentOnly {
                        if let targetID = card.clozeTargetId {
                            Section("Rotating cloze") {
                                NavigationLink("Manage contexts") {
                                    ClozeContextEditorView(store: store, player: player, targetID: targetID)
                                }
                                NavigationLink("Learning settings") {
                                    ClozePolicyView(store: store, targetID: targetID)
                                }
                            }
                        } else {
                            StudyLearningPathEditorSection(store: store, card: card)
                        }
                    }
                }
                .disabled(isDraftCommitPending || createdPhotoTarget != nil || isSaving)

                if card?.rawMediaURLs.isEmpty == false {
                    Section {
                        Label(
                            "Existing media stays offline. Image placement controls which faces show the image.",
                            systemImage: "photo.on.rectangle.angled"
                        )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }
                }

                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("card-editor-error")
                }
                if card != nil, !contentOnly {
                    Section {
                        Button("Delete Card", role: .destructive) {
                            Task { await deleteCard() }
                        }
                        .disabled(isBusy)
                    }
                } else if serverDraft != nil {
                    Section {
                        Button("Delete Draft", role: .destructive) {
                            Task { await deleteServerDraft() }
                        }
                        .disabled(isBusy || isDraftCommitPending)
                        if serverDraft.map({
                            store.hasPendingDraftCommit(for: $0.id)
                        }) == true {
                            Text(
                                isDraftCleanupPending
                                    ? "The card was created. Retry Create Card or sync to finish cleanup."
                                    : isDraftCommitRejected
                                    ? "The previous commit was rejected. Edit and retry with the same card ID, or delete this draft."
                                    : "The commit outcome is unknown. Editing is locked; retry Create Card or sync."
                            )
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle(
                card != nil
                    ? "Edit Card"
                    : serverDraft != nil
                    ? "Review Draft"
                    : isRecoveringPendingCreate ? "Resume Draft" : "New Card"
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saveButtonTitle) {
                        if draft.isReplacingIndependentFaceImages {
                            independentImageAction = .save
                        } else {
                            Task { await save() }
                        }
                    }
                    .disabled(!canSave(prepared) || isBusy)
                }
            }
            .task(id: card?.id) {
                await loadCurrentMedia()
            }
            .onAppear {
                startTimeTracking()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    startTimeTracking()
                } else {
                    timeStore?.stop(activity: .cardCreation, source: .automatic)
                }
            }
            .onChange(of: store.manualDrafts.map(\.id)) { _, draftIDs in
                guard let serverDraft else { return }
                if !draftIDs.contains(serverDraft.id),
                   !store.hasPendingDraftCommit(for: serverDraft.id)
                {
                    dismiss()
                }
            }
            .onDisappear {
                timeStore?.stop(activity: .cardCreation, source: .automatic)
                audioRegenerationTask?.cancel()
                audioRegenerationTask = nil
                imageRegenerationTask?.cancel()
                imageRegenerationTask = nil
                if player.isCurrent(answerAudioTrackID) {
                    player.stop()
                }
            }
            .outsideDismissibleSheet(isPresented: $showingCamera) {
                CameraImagePicker { image in
                    stagePhoto(image)
                }
                .ignoresSafeArea()
            }
            .alert(item: $independentImageAction) { action in
                Alert(
                    title: Text("Replace distinct front and back images?"),
                    message: Text(
                        action == .save
                            ? "Saving this placement converts the card to one image and removes the other face’s distinct image."
                            : "Regenerating converts this card to one generated image using the selected placement."
                    ),
                    primaryButton: .destructive(
                        Text(action == .save ? "Save and Replace" : "Replace Images")
                    ) {
                        if action == .save {
                            Task { await save() }
                        } else {
                            startImageRegeneration()
                        }
                    },
                    secondaryButton: .cancel()
                )
            }
        }
    }

    private var practiceSection: some View {
        Section {
            if card != nil || serverDraft != nil {
                LabeledContent("Practice", value: creationKind.editorTitle)
            } else {
                Picker("Practice", selection: $creationKind) {
                    ForEach(availableCreationKinds) { kind in
                        Text(kind.editorTitle).tag(kind)
                    }
                }
                .accessibilityIdentifier("card-editor-practice")
                .onChange(of: creationKind) { old, kind in
                    inputs.switchPractice(from: old, to: kind, draft: &draft)
                    if stagedPhotoData != nil, draft.imagePlacement == .none {
                        draft.imagePlacement = .answer
                    }
                }
            }
        }
    }

    private var preparedDraft: StudyCardDraft {
        inputs.prepared(draft, kind: creationKind)
    }

    private func shouldShowPreview(_ prepared: StudyCardDraft) -> Bool {
        prepared.isValid || creationKind == .audioRecognition || creationKind == .productionImage
    }

    private func canSave(_ prepared: StudyCardDraft) -> Bool {
        guard stagedPhotoData == nil || (supportsUserPhoto && draft.imagePlacement != .none) else { return false }
        if card == nil, serverDraft == nil {
            return prepared.isValid(for: creationKind, hasStagedPhoto: stagedPhotoData != nil)
        }
        if creationKind == .productionImage, prepared.cueText.nilIfTrimmedEmpty == nil {
            return prepared.isValid && draft.hasImage && draft.imagePlacement.includesPrompt
        }
        return prepared.isValid
    }

    private var mediaSection: some View {
        Section {
            if creationKind == .productionImage, card == nil, serverDraft == nil {
                imageControls
            } else {
                DisclosureGroup("Image") { imageControls }
            }
            DisclosureGroup(creationKind == .audioRecognition ? "Audio" : "Answer audio") {
                audioControls
            }
            if !supportsUserPhoto, stagedPhotoData != nil {
                Text("Remove the selected photo or switch practice modes to keep it.")
                Button("Remove Selected Photo", role: .destructive) { removePhoto() }
            }
        }
    }

    private func removePhoto() {
        stagedPhotoData = nil
        stagedPhotoPreview = nil
        selectedPhotoItem = nil
    }

    private var imageControls: some View {
        CardEditorImageSection(
            draft: $draft,
            selectedPhotoItem: $selectedPhotoItem,
            stagedPhotoPreview: stagedPhotoPreview,
            hasStagedPhoto: stagedPhotoData != nil,
            promptImagePreview: promptImagePreview,
            answerImagePreview: answerImagePreview,
            promptImageLocalURL: promptImageLocalURL,
            answerImageLocalURL: answerImageLocalURL,
            hasExistingMediaTarget: card != nil || serverDraft != nil,
            showsMissingCurrentImage: card != nil,
            supportsUserPhoto: supportsUserPhoto,
            creationKind: creationKind,
            maximumPromptCharacters: store.capabilities.cardAuthoring.limits
                .imagePromptCharacters,
            availablePlacements: availableImagePlacements,
            isRegeneratingImage: isRegeneratingImage,
            isBusy: isBusy,
            onStagePhoto: stagePhoto,
            onPhotoLoadError: {
                errorMessage = "The selected photo could not be loaded."
            },
            onRemovePhoto: removePhoto,
            onTakePhoto: { showingCamera = true },
            onPlacementChange: applyImagePlacementPreview,
            onRegenerate: {
                if draft.hasIndependentFaceImages {
                    independentImageAction = .regenerate
                } else {
                    startImageRegeneration()
                }
            }
        )
    }

    private var audioControls: some View {
        CardEditorAnswerAudioSection(
            draft: $draft,
            player: player,
            answerAudioLocalURL: answerAudioLocalURL,
            answerAudioTrackID: answerAudioTrackID,
            hasExistingMediaTarget: card != nil || serverDraft != nil,
            creationKind: creationKind,
            isRegeneratingAudio: isRegeneratingAudio,
            isBusy: isBusy,
            onRegenerate: {
                audioRegenerationTask?.cancel()
                audioRegenerationTask = Task {
                    await regenerateAnswerAudio()
                }
            }
        )
    }

    private var availableCreationKinds: [StudyCardCreationKind] {
        let advertised = store.capabilities.cardAuthoring.creationKinds.compactMap(
            StudyCardCreationKind.init(rawValue:)
        )
        return advertised.isEmpty ? StudyCardCreationKind.allCases : advertised
    }

    private var availableImagePlacements: [StudyCardDraft.ImagePlacement] {
        let advertised = store.capabilities.cardAuthoring.imagePlacements.compactMap(
            StudyCardDraft.ImagePlacement.init(rawValue:)
        )
        let choices = advertised.isEmpty ? StudyCardDraft.ImagePlacement.allCases : advertised
        if creationKind == .productionImage, card == nil, serverDraft == nil {
            return choices.filter(\.includesPrompt)
        }
        return choices
    }

    private var isBusy: Bool {
        isSaving || isRegeneratingAudio || isRegeneratingImage
    }

    private func startTimeTracking() {
        timeStore?.start(
            activity: .cardCreation,
            source: .automatic,
            name: "Card creator"
        )
    }

    private var isDraftCommitPending: Bool {
        serverDraft.map {
            let state = store.draftCommitRecoveryState(for: $0.id)
            return state == .outcomeUnknown || state == .cleanupPending
        } == true
    }

    private var isDraftCleanupPending: Bool {
        serverDraft.map {
            store.draftCommitRecoveryState(for: $0.id) == .cleanupPending
        } == true
    }

    private var isDraftCommitRejected: Bool {
        serverDraft.map {
            store.draftCommitRecoveryState(for: $0.id) == .rejected
        } == true
    }

    private var saveButtonTitle: String {
        if createdPhotoTarget != nil { return "Retry Upload" }
        if serverDraft != nil {
            return "Create Card"
        }
        if card == nil, creationKind.needsPreparation(hasPhoto: stagedPhotoData != nil) {
            return "Prepare"
        }
        return "Save"
    }

    private func save() async {
        guard !isBusy, canSave(preparedDraft) else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            let (didCreateCard, photoTarget) = try await saveCardContent()
            if let stagedPhotoData, let photoTarget {
                _ = try await store.uploadImage(
                    for: photoTarget,
                    jpegData: stagedPhotoData,
                    placement: draft.imagePlacement
                )
            }
            if didCreateCard {
                timeStore?.addCreatedCards()
            }
            dismiss()
        } catch {
            let prefix = createdPhotoTarget == nil ? "" : "Card saved. Photo upload failed. "
            errorMessage = prefix + error.localizedDescription
        }
    }

    private func saveCardContent() async throws -> (Bool, StudyCard?) {
        var didCreateCard = false
        var photoTarget = createdPhotoTarget
        if let card {
            try await store.updateCard(card, draft: preparedDraft)
            photoTarget = card
        } else if createdPhotoTarget != nil {
            // Card creation already succeeded on an earlier save attempt.
            // Retry only the photo upload so a transient failure cannot
            // create a second card with a new client identifier.
        } else if let serverDraft {
            try await store.createCard(
                from: serverDraft,
                draft: preparedDraft,
                previewAudio: previewAudio,
                previewAudioRole: previewAudioRole,
                previewImage: previewImage
            )
            didCreateCard = true
        } else if creationKind.needsPreparation(hasPhoto: stagedPhotoData != nil) {
            try await store.queueManualDraft(
                creationKind: creationKind,
                draft: preparedDraft,
                id: clientDraftID
            )
        } else {
            photoTarget = try await store.createCard(preparedDraft)
            createdPhotoTarget = photoTarget
            didCreateCard = true
        }
        return (didCreateCard, photoTarget)
    }

    private var supportsUserPhoto: Bool {
        serverDraft == nil && (card != nil || creationKind != .audioRecognition)
    }

    private func stagePhoto(_ image: UIImage) {
        let maxDimension: CGFloat = 2_048
        let scale = min(1, maxDimension / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let normalized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let data = normalized.jpegData(compressionQuality: 0.85) else {
            errorMessage = "The selected photo could not be prepared."
            return
        }
        stagedPhotoData = data
        stagedPhotoPreview = normalized
        if draft.imagePlacement == .none {
            draft.imagePlacement = .answer
        }
        errorMessage = nil
    }

    private func deleteCard() async {
        guard let card else { return }
        do {
            try await store.deleteCard(card)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteServerDraft() async {
        guard let serverDraft else { return }
        do {
            try await store.deleteManualDraft(serverDraft)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private var answerAudioTrackID: String {
        "card-editor-answer-\(card?.id ?? serverDraft?.id ?? "new")"
    }

    private func loadCurrentAnswerAudio() async {
        let remoteURL = card?.rawAudioURL ?? previewAudio?.mediaURLs.first
        guard let remoteURL else {
            answerAudioLocalURL = nil
            return
        }
        answerAudioLocalURL = await store.playableMediaURL(for: remoteURL)
    }

    private func loadCurrentMedia() async {
        await loadCurrentAnswerAudio()
        let draftImageURL = previewImage?.mediaURLs.first
        let promptURL = card?.rawPromptImageURL
            ?? (draft.imagePlacement.includesPrompt ? draftImageURL : nil)
        let answerURL = card?.rawAnswerImageURL
            ?? (draft.imagePlacement.includesAnswer ? draftImageURL : nil)
        if let promptURL {
            promptImageLocalURL = await store.playableMediaURL(for: promptURL)
            promptImagePreview = promptImageLocalURL.flatMap {
                UIImage(contentsOfFile: $0.path)
            }
        } else {
            promptImageLocalURL = nil
            promptImagePreview = nil
        }
        originalPromptImageLocalURL = promptImageLocalURL
        originalPromptImagePreview = promptImagePreview
        if let answerURL {
            answerImageLocalURL = await store.playableMediaURL(for: answerURL)
            answerImagePreview = if answerImageLocalURL == promptImageLocalURL {
                promptImagePreview
            } else {
                answerImageLocalURL.flatMap {
                    UIImage(contentsOfFile: $0.path)
                }
            }
        } else {
            answerImageLocalURL = nil
            answerImagePreview = nil
        }
        originalAnswerImageLocalURL = answerImageLocalURL
        originalAnswerImagePreview = answerImagePreview
        sharedImageLocalURL = promptImageLocalURL ?? answerImageLocalURL
        sharedImagePreview = promptImagePreview ?? answerImagePreview
    }

    private func applyImagePlacementPreview(
        _ placement: StudyCardDraft.ImagePlacement
    ) {
        if draft.hasIndependentFaceImages {
            switch placement {
            case .answer:
                sharedImageLocalURL =
                    originalAnswerImageLocalURL ?? originalPromptImageLocalURL
                sharedImagePreview =
                    originalAnswerImagePreview ?? originalPromptImagePreview
            case .none, .prompt, .both:
                sharedImageLocalURL =
                    originalPromptImageLocalURL ?? originalAnswerImageLocalURL
                sharedImagePreview =
                    originalPromptImagePreview ?? originalAnswerImagePreview
            }
        }
        switch placement {
        case .none:
            promptImageLocalURL = nil
            answerImageLocalURL = nil
            promptImagePreview = nil
            answerImagePreview = nil
        case .prompt:
            promptImageLocalURL = sharedImageLocalURL
            answerImageLocalURL = nil
            promptImagePreview = sharedImagePreview
            answerImagePreview = nil
        case .answer:
            promptImageLocalURL = nil
            answerImageLocalURL = sharedImageLocalURL
            promptImagePreview = nil
            answerImagePreview = sharedImagePreview
        case .both:
            promptImageLocalURL = sharedImageLocalURL
            answerImageLocalURL = sharedImageLocalURL
            promptImagePreview = sharedImagePreview
            answerImagePreview = sharedImagePreview
        }
    }

    private func startImageRegeneration() {
        imageRegenerationTask?.cancel()
        imageRegenerationTask = Task {
            await regenerateImage()
        }
    }

    private func regenerateAnswerAudio() async {
        guard canRegenerateMedia(preparedDraft) else { return }
        isRegeneratingAudio = true
        errorMessage = nil
        defer { isRegeneratingAudio = false }
        do {
            if let serverDraft {
                let result = try await store.generateManualDraftPreviewAudio(
                    serverDraft,
                    draft: preparedDraft,
                    previewImage: previewImage
                )
                try Task.checkCancellation()
                previewAudio = result.draft.previewAudio
                previewAudioRole = result.draft.previewAudioRole
                if let localURL = result.localURL {
                    answerAudioLocalURL = localURL
                    player.stop()
                    player.play(url: localURL, trackID: answerAudioTrackID)
                }
                return
            }
            guard let card else { return }
            let result = try await store.regenerateAnswerAudio(
                for: card,
                voiceID: draft.answerAudioVoiceId,
                textOverride: draft.answerAudioTextOverride
            )
            try Task.checkCancellation()
            answerAudioLocalURL = result.localURL
            player.stop()
            player.play(url: result.localURL, trackID: answerAudioTrackID)
        } catch is CancellationError {
            // The store still reconciles completed server/cache side effects,
            // but a dismissed editor must not update UI or begin playback.
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func canRegenerateMedia(_ prepared: StudyCardDraft) -> Bool {
        // Draft generation first PATCHes the current fields. Never send a
        // partially bracketed sentence in place of a saved cloze.
        serverDraft == nil || creationKind != .cloze || prepared.isValid
    }

    private func regenerateImage() async {
        guard canRegenerateMedia(preparedDraft) else { return }
        isRegeneratingImage = true
        errorMessage = nil
        defer { isRegeneratingImage = false }
        do {
            if let serverDraft {
                try await regenerateServerDraftImage(serverDraft)
            } else if let card {
                try await regenerateCardImage(card)
            }
        } catch is CancellationError {
            // Completed server/cache work is reconciled by StudyStore.
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func regenerateServerDraftImage(
        _ serverDraft: StudyManualCardDraft
    ) async throws {
        let result = try await store.generateManualDraftPreviewImage(
            serverDraft,
            draft: preparedDraft,
            previewAudio: previewAudio,
            previewAudioRole: previewAudioRole
        )
        try Task.checkCancellation()
        previewImage = result.draft.previewImage
        draft.imagePrompt = result.draft.imagePrompt ?? draft.imagePrompt
        draft.reconcileImages(
            promptImage: result.draft.imagePlacement.includesPrompt
                ? result.draft.previewImage : nil,
            answerImage: result.draft.imagePlacement.includesAnswer
                ? result.draft.previewImage : nil
        )
        let generatedImagePreview = UIImage(contentsOfFile: result.localURL.path)
        sharedImageLocalURL = result.localURL
        sharedImagePreview = generatedImagePreview
        applyImagePlacementPreview(result.draft.imagePlacement)
        originalPromptImageLocalURL = promptImageLocalURL
        originalPromptImagePreview = promptImagePreview
        originalAnswerImageLocalURL = answerImageLocalURL
        originalAnswerImagePreview = answerImagePreview
    }

    private func regenerateCardImage(_ card: StudyCard) async throws {
        let result = try await store.regenerateImage(
            for: card,
            prompt: draft.imagePrompt,
            placement: draft.imagePlacement
        )
        try Task.checkCancellation()
        let requestedPlacement = draft.imagePlacement
        let nextPromptImageLocalURL = await regeneratedImageLocalURL(
            for: result.card.rawPromptImageURL,
            usesGeneratedImage: requestedPlacement.includesPrompt,
            generatedURL: result.localURL
        )
        let nextAnswerImageLocalURL = await regeneratedImageLocalURL(
            for: result.card.rawAnswerImageURL,
            usesGeneratedImage: requestedPlacement.includesAnswer,
            generatedURL: result.localURL
        )
        try Task.checkCancellation()
        let generatedImagePreview = UIImage(contentsOfFile: result.localURL.path)
        let nextPromptImagePreview = regeneratedImagePreview(
            at: nextPromptImageLocalURL,
            generatedURL: result.localURL,
            generatedPreview: generatedImagePreview
        )
        let nextAnswerImagePreview = regeneratedImagePreview(
            at: nextAnswerImageLocalURL,
            generatedURL: result.localURL,
            generatedPreview: generatedImagePreview,
            reusableURL: nextPromptImageLocalURL,
            reusablePreview: nextPromptImagePreview
        )
        draft.reconcileImages(
            promptImage: result.card.prompt["cueImage"],
            answerImage: result.card.answer["answerImage"]
        )
        sharedImageLocalURL = result.localURL
        sharedImagePreview = generatedImagePreview
        promptImageLocalURL = nextPromptImageLocalURL
        promptImagePreview = nextPromptImagePreview
        answerImageLocalURL = nextAnswerImageLocalURL
        answerImagePreview = nextAnswerImagePreview
        originalPromptImageLocalURL = promptImageLocalURL
        originalPromptImagePreview = promptImagePreview
        originalAnswerImageLocalURL = answerImageLocalURL
        originalAnswerImagePreview = answerImagePreview
    }

    private func regeneratedImageLocalURL(
        for remoteURL: URL?,
        usesGeneratedImage: Bool,
        generatedURL: URL
    ) async -> URL? {
        guard let remoteURL else { return nil }
        guard !usesGeneratedImage else { return generatedURL }
        return await store.playableMediaURL(for: remoteURL)
    }

    private func regeneratedImagePreview(
        at localURL: URL?,
        generatedURL: URL,
        generatedPreview: UIImage?,
        reusableURL: URL? = nil,
        reusablePreview: UIImage? = nil
    ) -> UIImage? {
        if localURL == generatedURL {
            return generatedPreview
        }
        if localURL == reusableURL {
            return reusablePreview
        }
        return localURL.flatMap {
            UIImage(contentsOfFile: $0.path)
        }
    }
}
