import Foundation

actor PracticePersistence {
    private let storage: PracticeStorage
    private var recovery = false
    init(storage: PracticeStorage) { self.storage = storage }
    func read() throws -> PracticeDraft {
        do { return try storage.read() }
        catch { recovery = true; throw error }
    }
    func write(_ draft: PracticeDraft) throws {
        try storage.write(draft, preserveUnreadable: recovery)
        recovery = false
    }
}
