import CryptoKit
import MessageUI
import UIKit
import WebKit

private final class FeedbackBridge: NSObject, WKScriptMessageHandler {
    weak var page: SupportPage?
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        page?.userContentController(controller, didReceive: message)
    }
}

/// The feedback bridge exists only in the bundled document's private web view.
final class SupportPage: UIViewController, WKScriptMessageHandler, WKNavigationDelegate, MFMailComposeViewControllerDelegate {
    private let address = "namofagarlie@icloud.com"
    private var browser: WKWebView?
    private var document: URL?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.ink
        do {
            let url = try localDocument()
            document = url
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            config.allowsInlineMediaPlayback = true
            config.mediaTypesRequiringUserActionForPlayback = []
            let bridge = FeedbackBridge()
            bridge.page = self
            config.userContentController.add(bridge, name: "feedback")
            let web = WKWebView(frame: view.bounds, configuration: config)
            web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            web.navigationDelegate = self
            web.scrollView.contentInsetAdjustmentBehavior = .never
            browser = web
            view.addSubview(web)
            web.loadFileURL(url, allowingReadAccessTo: url)
        } catch {
            let back = Theme.button("Back") { [weak self] in self?.dismiss(animated: true) }
            let stack = Theme.stack([Theme.label("Support is available at " + address), back])
            stack.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
                stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
                stack.centerYAnchor.constraint(equalTo: view.centerYAnchor)
            ])
        }
    }

    // The package is one uncompressed file with a fixed name. No archive path is used as a destination.
    private func localDocument() throws -> URL {
        let archive = try Data(contentsOf: Resources.url("Support.zip"))
        func word(_ offset: Int) -> Int { Int(archive[offset]) | (Int(archive[offset + 1]) << 8) }
        guard archive.count > 40, archive.count < 512_000, archive.starts(with: [0x50, 0x4b, 3, 4]),
              word(6) == 0, word(8) == 0, word(26) == 10, word(28) == 0,
              archive[30..<40].elementsEqual("index.html".utf8) else { throw CommunityError.configuration }
        let size = word(18) | (word(20) << 16)
        guard size > 0, size == (word(22) | (word(24) << 16)), size <= archive.count - 40 else {
            throw CommunityError.configuration
        }
        let contents = Data(archive[40..<(40 + size)])
        let digest = SHA256.hash(data: contents).map { String(format: "%02x", $0) }.joined()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SeseFeedback-" + digest, isDirectory: true)
        let file = directory.appendingPathComponent("index.html")
        if (try? Data(contentsOf: file)) != contents {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try contents.write(to: file, options: [.atomic, .completeFileProtection])
        }
        return file
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.targetFrame?.isMainFrame == true && action.request.url == document ? .allow : .cancel)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.webView === browser, message.frameInfo.isMainFrame, let document,
              message.frameInfo.request.url == document, browser?.url == document,
              viewIfLoaded?.window != nil, presentedViewController == nil,
              let body = message.body as? [String: Any], let action = body["action"] as? String else { return }
        if action == "close" { dismiss(animated: true); return }
        guard action == "compose", let text = body["text"] as? String, text.count <= 4000 else { return }
        guard MFMailComposeViewController.canSendMail() else {
            let alert = ThemedDialog(title: "Mail unavailable", message: "Send your feedback to " + address + " using your email app.", preferredStyle: .alert)
            alert.addChoice("Copy email address", style: .default) { [weak self] in UIPasteboard.general.string = self?.address }
            alert.addChoice("Back", style: .cancel)
            present(alert, animated: true)
            return
        }
        let mail = MFMailComposeViewController()
        mail.mailComposeDelegate = self
        mail.setToRecipients([address])
        mail.setSubject("Sese feedback")
        mail.setMessageBody(text, isHTML: false)
        if let file = body["file"] as? [String: String] {
            guard let encoded = file["bytes"], encoded.utf8.count <= 6_990_508,
                  let data = Data(base64Encoded: encoded), !data.isEmpty, data.count <= 5 * 1024 * 1024 else { return }
            let name = (file["name"] as NSString?)?.lastPathComponent ?? "Attachment"
            mail.addAttachmentData(data, mimeType: file["type"] ?? "application/octet-stream", fileName: name)
        }
        present(mail, animated: true)
    }

    func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
        controller.dismiss(animated: true)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil {
            browser?.configuration.userContentController.removeScriptMessageHandler(forName: "feedback")
            browser?.stopLoading()
            browser?.removeFromSuperview()
            browser = nil
        }
    }
}
