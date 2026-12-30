import SwiftUI

enum JournalBetaSupport {
    static let address = "support@convo-lab.com"

    static func report(build: String) -> URL? {
        var link = URLComponents()
        link.scheme = "mailto"
        link.path = address
        link.queryItems = [
            URLQueryItem(name: "subject", value: "Journal beta · iOS · build \(build)"),
            URLQueryItem(name: "body", value: "Steps to reproduce:\nWhat happened:\n\nPlease leave out writing, passwords and invitation codes.")
        ]
        return link.url
    }
}

struct JournalBetaHelp: View {
    @Environment(\.dismiss) private var dismiss

    private var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
    }

    var body: some View {
        NavigationStack {
            List {
                Section("How Journal uses your writing") {
                    Text("Drafts save on this device and sync to your account automatically when online. Use a private device.")
                    Text("Submit sends writing and relevant conversation to AI services for feedback. Voice services can read text for narration and automatically prepare tutor questions. Journal records activity such as submissions and practice.")
                    Text("Other learners can’t browse your entries. The people running Journal and the services processing your writing may have access. Avoid sensitive details.")
                }
                Section("Keeping a copy") {
                    Text("Deleting an entry removes the online conversation and practice. Offline copies and backups may remain. Beta storage isn’t guaranteed. Select and copy Draft and Final separately in their editors.")
                    Text("For help retrieving your entries, email us from your account address.")
                }
                Section("Support") {
                    if let url = JournalBetaSupport.report(build: build) {
                        Link("Report a problem", destination: url)
                    }
                    Text(JournalBetaSupport.address).textSelection(.enabled)
                    Text("iOS build \(build)").font(.footnote)
                }
            }
            .navigationTitle("Journal help")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
