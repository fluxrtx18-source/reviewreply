import SwiftUI
import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        Task { show(text: await Self.loadText(from: extensionContext)) }
    }

    private func show(text: String) {
        let root = ShareView(
            flow: ShareFlow(text: text, generator: FoundationModelsReplyGenerator()),
            done: { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) },
            cancel: { [weak self] in
                self?.extensionContext?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
            })
        let host = UIHostingController(rootView: root)
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }

    /// First plain-text attachment; empty when none loads (the user can still type or paste).
    private static func loadText(from context: NSExtensionContext?) async -> String {
        let providers = (context?.inputItems as? [NSExtensionItem])?.flatMap { $0.attachments ?? [] } ?? []
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            let s = await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
                _ = p.loadObject(ofClass: String.self) { object, _ in c.resume(returning: object) }
            }
            if let s, !s.isEmpty { return s }
        }
        return ""
    }
}
