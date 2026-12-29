import UIKit
import SwiftUI

class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .systemBackground
        view.isOpaque = true

        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        let shareView = ShareView(
            items: items,
            onOpenApp: { [weak self] url in
                self?.openHostApp(url)
            },
            onDone: { [weak self] in
                self?.extensionContext?.completeRequest(returningItems: nil)
            }
        )

        let host = UIHostingController(rootView: shareView)
        host.view.backgroundColor = .systemBackground
        host.view.isOpaque = true
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        host.didMove(toParent: self)
    }

    /// Walks the responder chain to open a custom URL (`linksapp://video/<id>`) in the main Brief4you app.
    /// Waits for the system open call to complete before dismissing the Share Extension so iOS actually switches apps.
    private func openHostApp(_ url: URL) {
        let openSelector = NSSelectorFromString("open:options:completionHandler:")
        let legacySelector = NSSelectorFromString("openURL:")
        let finish: @Sendable () -> Void = { [weak self] in
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(150))
                self?.extensionContext?.completeRequest(returningItems: nil)
            }
        }
        var responder: UIResponder? = self
        while let current = responder {
            if let app = current as? UIApplication {
                if app.responds(to: openSelector) {
                    app.open(url, options: [:]) { _ in finish() }
                    return
                }
            } else if current.responds(to: openSelector) {
                typealias OpenFunc = @convention(c) (AnyObject, Selector, URL, [UIApplication.OpenExternalURLOptionsKey: Any], ((Bool) -> Void)?) -> Void
                if let imp = current.method(for: openSelector) {
                    let fn = unsafeBitCast(imp, to: OpenFunc.self)
                    fn(current, openSelector, url, [:]) { _ in finish() }
                    return
                }
            } else if current.responds(to: legacySelector) {
                _ = current.perform(legacySelector, with: url)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    self.extensionContext?.completeRequest(returningItems: nil)
                }
                return
            }
            responder = current.next
        }
        extensionContext?.open(url) { _ in finish() }
    }
}
