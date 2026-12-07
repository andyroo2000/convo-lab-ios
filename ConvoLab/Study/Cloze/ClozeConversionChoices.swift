import Foundation

struct ClozeConversionChoices {
    var cards: [StudyCard] = []
    var anchorID = ""
    var label = ""
    var reading = ""
    var sense = ""
    var timeZone = TimeZone.autoupdatingCurrent.identifier
    var roles: [String: ClozeConversionRole] = [:]
    var confirmed = false

    var ready: Bool {
        confirmed && !anchorID.isEmpty && [label, reading, sense, timeZone].allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    func definition() throws -> ClozeConversionDefinition {
        guard ready, TimeZone(identifier: timeZone) != nil else { throw ClozeConversionError(message: "Complete the word, reading, meaning, time zone, and confirmation.") }
        try validateCards()
        let production = cards.filter { $0.cardType == "cloze" }
        let recognition = cards.filter { $0.cardType == "recognition" }
        guard production.contains(where: { $0.reviewCardID == anchorID }), production.count <= 30, recognition.count <= 30 else {
            throw ClozeConversionError(message: "Choose one production schedule and at most 30 contexts and 30 recognition cards.")
        }
        return .init(targetId: ClientIdentifier.ulid().lowercased(), productionCardId: anchorID,
            recognitionCardIds: recognition.map(\.reviewCardID),
            retireProductionCardIds: production.map(\.reviewCardID).filter { $0 != anchorID },
            label: label.trimmingCharacters(in: .whitespacesAndNewlines), reading: reading.trimmingCharacters(in: .whitespacesAndNewlines),
            sense: sense.trimmingCharacters(in: .whitespacesAndNewlines), timeZone: timeZone,
            roles: Dictionary(uniqueKeysWithValues: recognition.map { ($0.reviewCardID, roles[$0.reviewCardID] ?? .comprehension) }),
            contexts: try production.map(ClozeConversionSource.context))
    }

    private func validateCards() throws {
        guard cards.allSatisfy({ $0.clozeTargetId == nil && ["cloze", "recognition"].contains($0.cardType) }),
              Set(cards.map(\.reviewCardID)).count == cards.count else {
            throw ClozeConversionError(message: "Choose distinct, unconverted cloze and recognition cards for one word and meaning.")
        }
    }
}
