import SwiftUI
import UIKit

/// Test-only app: shows the share extension's screen for the URL given with `-shareURL`.
@main
struct ShareHostApp: App {
    init() {
        AppGroup.defaults.set(UserDefaults.standard.string(forKey: "apiBaseURL"), forKey: "apiBaseURL")
    }

    var body: some Scene {
        WindowGroup {
            ShareView(items: Self.items) {}
        }
    }

    private static var items: [NSExtensionItem] {
        let item = NSExtensionItem()
        // Sent as plain text, like the YouTube app does.
        if let text = UserDefaults.standard.string(forKey: "shareURL") {
            item.attachments = [NSItemProvider(item: text as NSString, typeIdentifier: "public.plain-text")]
        }
        return [item]
    }
}
