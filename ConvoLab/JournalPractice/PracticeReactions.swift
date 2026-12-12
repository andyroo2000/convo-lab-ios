/// Match web and Android on reload. The server's random receipt ID is shared across devices.
nonisolated struct PracticeReactions {
    private static let bank = ["💕", "😊", "✨", "💮", "👏", "🌸", "💚", "🙌", "🎉", "❤️"]
    private var recent: [String] = []

    mutating func next(for id: String) -> String {
        let choices = Self.bank.filter { !recent.contains($0) }
        // FNV-1a over UTF-8, with unsigned 32-bit wraparound.
        let hash = id.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
        let reaction = choices[Int(hash) % choices.count]
        recent = Array(recent.suffix(1)) + [reaction]
        return reaction
    }
}
