#if DEBUG
import SwiftData
import SwiftUI
import Synchronization

struct UITestLessonAudioFixture: View {
    @State private var composition = LessonAudioFixtureComposition()

    var body: some View {
        NavigationStack {
            StudySessionView(store: composition.store, player: composition.player, mode: .lessons)
                .safeAreaInset(edge: .bottom) {
                    Text("Playback probe")
                        .font(.caption2)
                        .foregroundStyle(.clear)
                        .accessibilityIdentifier("LessonFixturePlayback")
                        .accessibilityValue(playbackDescription)
                }
        }
        .modelContainer(composition.container)
    }

    private var playbackDescription: String {
        guard composition.player.isPlaying else { return "idle" }
        let playbacks = composition.store.clozeStudy.outbox.state.playbacks
        if let latest = playbacks.last, composition.player.isCurrent("cloze-\(latest.attemptID)-answer") {
            return "playing:rotating:\(playbacks.count)"
        }
        let card = ["first", "last"].first {
            composition.player.isCurrent("study-lesson-\($0)")
        }
        return "playing:\(card ?? "other")"
    }
}

@MainActor
private final class LessonAudioFixtureComposition {
    // Keep SwiftData alive for the complete fixture presentation.
    let container: ModelContainer
    let store: StudyStore
    let player = StudyAudioPlayer(isLongFormAudioPlaying: { false })

    init() {
        container = try! Persistence.makeContainer(inMemory: true)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LessonAudioFixtureProtocol.self]
        let api = APIClient(
            baseURL: URL(string: "https://lesson-audio.ui-tests.invalid")!,
            session: URLSession(configuration: configuration)
        )
        api.setAccessToken("lesson-audio-fixture")
        let media = MediaCache(initialUserID: -209, api: api, context: container.mainContext)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        store = StudyStore(initialUserID: -209, api: api, context: container.mainContext, mediaCache: media, clozeStorageRoot: root)
        if LessonAudioFixtureProtocol.rotatingQuiz {
            try! LessonAudioFixtureProtocol.prepareRotatingQuiz(store: store)
        }
    }
}

private nonisolated final class LessonAudioFixtureProtocol: URLProtocol, @unchecked Sendable {
    private static let recordingPath = "/api/study/media/01hk153x00rw3z4vz2qn1qejvr"
    private static let recordingRequested = Mutex(false)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let payload: Data
        let mime: String
        var status = 200
        switch url.path {
        case "/api/study/cloze-pilot/fixture-target/contexts":
            payload = Data("""
            {"target":{"id":"fixture-target","label":"元気","sense":"well"},
             "contexts":[{"id":"context","targetId":"fixture-target","revision":1,"editorVersion":1,
              "published":{"sentence":"犬は元気です。","reading":"犬は元気です。","translation":"The dog is well.",
                "blank_start":2,"blank_length":2,"audio_asset_id":"01hk153x00rw3z4vz2qn1qejvr","audio_text":"犬は元気です。"}}]}
            """.utf8)
            mime = "application/json"
        case "/api/study/lessons/start":
            if ProcessInfo.processInfo.arguments.contains("-ui-test-hold-lesson-loading") { return }
            payload = Self.lessonResponse
            mime = "application/json"
        case "/audio/first.wav", "/audio/last.wav", "/audio/rotating.wav":
            payload = Self.silentWave
            mime = "audio/wav"
        case "/api/study/media/batch":
            // Leave the imported clip uncached until the learner asks to hear it.
            payload = Data()
            mime = "application/json"
            status = 404
        case Self.recordingPath:
            let retry = Self.recordingRequested.withLock { requested in
                defer { requested = true }
                return requested
            }
            guard retry else {
                client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
                return
            }
            payload = Self.silentWave
            mime = "audio/wav"
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": mime]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: payload)
        client?.urlProtocolDidFinishLoading(self)
    }

    static var rotatingQuiz: Bool { ProcessInfo.processInfo.arguments.contains("-ui-test-rotating-quiz") }

    private static var firstCard: [String: Any] {
        if ProcessInfo.processInfo.arguments.contains("-ui-test-lesson-retry") { return importedCard }
        var first = card(id: "first", type: "production", audio: "first.wav")
        if rotatingQuiz {
            first["clozeTargetId"] = "fixture-target"
            first["cardType"] = "cloze"
            first["requiredReviewCapability"] = "rotating_cloze_online_v1"
        }
        return first
    }

    private static var importedCard: [String: Any] {
        let audio = ["url": recordingPath, "source": "imported", "mediaKind": "audio"]
        var result = card(id: "first", type: "recognition", audio: nil)
        result["prompt"] = ["cueAudio": audio]
        result["answerAudioSource"] = "imported"
        let answer: [String: Any] = [
            "heading": "日本語", "meaning": "Imported recording", "audio": audio,
            "sentences": ["japanese": [:], "english": [:]], "media": [:], "notes": [],
        ]
        let front: [String: Any] = ["mode": "media", "media": ["audio": audio], "autoplayAudio": true]
        result["presentation"] = ["version": 2, "front": front, "answer": answer] as [String: Any]
        return result
    }

    @MainActor
    static func prepareRotatingQuiz(store: StudyStore) throws {
        let item = try StorageCodec.decoder.decode(StudyCard.self, from: JSONSerialization.data(withJSONObject: firstCard))
        let at = ISO8601Milliseconds.canonicalDate(Date.now.addingTimeInterval(-60))
        let run = try StorageCodec.decoder.decode(JSONValue.self, from: StorageCodec.encoder.encode(ClozeProductionRun()))
        let target = ClozeTarget(id: "fixture-target", label: "元気", sense: "well", timeZone: "UTC",
            policy: .object([:]), policyVersion: 1, evidence: .object(["productionRun": run]),
            cards: [.init(id: item.id, kind: "production", dueAt: nil, role: "production", policyReason: nil, availableAt: at)])
        let context = ClozePreparedSnapshot.Context(id: "context", revision: 1, evidenceVersion: 1,
            bundle: .init(prompt: .object(["clozeText": .string("犬は{{c1::元気}}です。")]),
                          answer: .object([
                              "expression": .string("犬は元気です。"),
                              "answerAudio": .object(["url": .string("https://lesson-audio.ui-tests.invalid/audio/rotating.wav")]),
                          ])))
        let lease = ClozePreparedLease(id: "fixture-lease", issuedAt: at, expiresAt: at.addingTimeInterval(86400),
            snapshot: .init(version: 1, target: target, productionCardId: item.id,
                rotation: .init(cycle: 1, remainingContextIds: [context.id], lastContextId: nil),
                cards: [.init(id: item.id, card: item, schedule: .object([:]), contentRevision: 1)],
                contexts: [context], exposures: []))
        let box = store.clozeStudy.outbox
        try box.cache(lease)
        var progress = try ClozeLocalProgress(lease: lease)
        progress.introductions[item.id] = at
        try box.update { $0.progress[lease.id] = progress }
    }

    private static var lessonResponse: Data {
        let cards = [
            firstCard,
            card(id: "silent", type: "recognition", audio: nil),
            card(id: "unavailable", type: "cloze", audio: "unavailable.wav"),
            card(id: "last", type: "cloze", audio: "last.wav"),
        ]
        let session: [String: Any] = [
            "overview": ["dueCount": 0, "newCount": 4, "reviewCount": 0,
                         "newCardsPerDay": 10, "newCardsAvailableToday": 4, "lessonBatchSize": 4],
            "cards": cards,
        ]
        return try! JSONSerialization.data(withJSONObject: ["data": session])
    }

    private static func card(id: String, type: String, audio: String?) -> [String: Any] {
        var answer: [String: Any] = ["expression": "日本語", "meaning": "Fixture \(id)"]
        var cloze = "犬は{{c1::元気}}です。"
        if id == "last" {
            cloze = "日本は{{c1::やはり}}東京が一番おもしろいと思います。"
            answer["restoredText"] = "日本はやはり東京が一番おもしろいと思います。"
            answer["meaning"] = "I think Tokyo really is the most interesting place in Japan."
        }
        if let audio {
            answer["answerAudio"] = ["url": "https://lesson-audio.ui-tests.invalid/audio/\(audio)"]
        }
        return [
            "id": id, "cardType": type,
            "prompt": ["cueText": "Preview \(id)", "clozeText": cloze],
            "answer": answer,
            "state": ["queueState": "new", "scheduler": [:], "source": [:]],
            "answerAudioSource": audio == nil ? "missing" : "imported",
            "createdAt": "2026-10-21T00:00:00Z", "updatedAt": "2026-10-21T00:00:00Z",
        ]
    }

    // A real two-minute, mono 8 kHz PCM file keeps AVPlayer active long enough
    // for native UI assertions, without depending on network audio or speakers.
    private static var silentWave: Data {
        let byteCount: UInt32 = 8_000 * 120 * 2
        var data = Data("RIFF".utf8)
        append(byteCount + 36, to: &data)
        data.append(Data("WAVEfmt ".utf8))
        append(UInt32(16), to: &data)
        append(UInt16(1), to: &data)
        append(UInt16(1), to: &data)
        append(UInt32(8_000), to: &data)
        append(UInt32(16_000), to: &data)
        append(UInt16(2), to: &data)
        append(UInt16(16), to: &data)
        data.append(Data("data".utf8))
        append(byteCount, to: &data)
        data.append(Data(repeating: 0, count: Int(byteCount)))
        return data
    }

    private static func append<Value: FixedWidthInteger>(_ value: Value, to data: inout Data) {
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
    }
}
#endif
