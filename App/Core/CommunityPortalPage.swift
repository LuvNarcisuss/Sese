import UIKit
import WebKit
import SafariServices
import OSLog
import AVFoundation

private extension CommunityWebOrigin {
    init?(_ origin: WKSecurityOrigin) {
        self.init(scheme: origin.protocol, host: origin.host, port: origin.port == 0 ? 443 : origin.port)
    }

    func matches(_ origin: WKSecurityOrigin) -> Bool { self == CommunityWebOrigin(origin) }
}

@MainActor
final class CommunityPortalPage: UIViewController, WKNavigationDelegate, WKUIDelegate {
    let entry: URL
    let origin: CommunityWebOrigin
    var onVisible: (() -> Void)?
    var onDocumentReady: (() -> Void)?
    var onDocumentFailure: (() -> Void)?
    var isCurrent: (() -> Bool)?
    private let browser: WKWebView
#if DEBUG && targetEnvironment(simulator) && SESE_LIVE_AUTH_ACCEPTANCE
    private let walletReadback = UIView(frame: CGRect(x: 1, y: 1, width: 2, height: 2))

    @objc private func updateWalletReadback() {
        let wallet = Wallet.shared
        guard let readback = wallet.verifiedAcceptanceBalance,
              readback.member == wallet.account, readback.member == wallet.api?.memberID,
              let host = wallet.api?.configuration.url.host else {
            walletReadback.accessibilityValue = nil
            return
        }
        walletReadback.accessibilityValue = "\(host)/\(readback.member.uuidString.lowercased())/\(readback.amount)"
    }
#endif
    private let isPopup: Bool
    private weak var popup: CommunityPortalPage?
    private var onPopupWebsite: ((URL) -> Void)?
    private var pendingPopupWebsite: URL?
    private var appeared = false
    private let progress = UIActivityIndicatorView(style: .large)
    private let problem = Theme.stack(spacing: 12)
    private var navigation: WKNavigation?
    private var deadline: Task<Void, Never>?
    private var openingEntry = false
    private var validResponse = false
    private var committed = false
    private var captureInterruption = CommunityCaptureInterruption()
    private let capturePermissions = CommunityCapturePermissions()
    private var awaitingCaptureValidation = false
    #if targetEnvironment(simulator) && arch(x86_64)
    private enum RenderingRetry { case available, loading, finished }
    private let openedAt = ProcessInfo.processInfo.systemUptime
    private var renderingRetry = RenderingRetry.available
    #endif
    private(set) var finished = false
    private var stopped = false

    init(entry: URL, origin: CommunityWebOrigin, popupConfiguration: WKWebViewConfiguration? = nil) {
        self.entry = entry
        self.origin = origin
        isPopup = popupConfiguration != nil
        let configuration = popupConfiguration ?? WKWebViewConfiguration()
        if popupConfiguration == nil {
            configuration.websiteDataStore = .nonPersistent()
            configuration.allowsInlineMediaPlayback = true
            configuration.allowsAirPlayForMediaPlayback = true
            configuration.mediaTypesRequiringUserActionForPlayback = []
            configuration.preferences.isElementFullscreenEnabled = true
            configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        }
        browser = WKWebView(frame: .zero, configuration: configuration)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.ink
        view.isOpaque = true
        view.accessibilityViewIsModal = true
        NotificationCenter.default.addObserver(self, selector: #selector(sceneEnteredBackground(_:)),
            name: UIScene.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(advanceCapturePermissions),
            name: UIScene.didActivateNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(advanceCapturePermissions),
            name: UIWindow.didBecomeKeyNotification, object: nil)
        let material = UIVisualEffectView(effect: UIAccessibility.isReduceTransparencyEnabled ? nil :
                                            UIBlurEffect(style: .systemThinMaterialDark))
        material.frame = view.bounds
        material.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(material)
        browser.accessibilityIdentifier = "community.web"
        browser.isOpaque = false
        browser.backgroundColor = Theme.ink
        browser.scrollView.backgroundColor = Theme.ink
        browser.underPageBackgroundColor = Theme.ink
        browser.navigationDelegate = self
        browser.uiDelegate = self
        browser.allowsLinkPreview = false
        browser.scrollView.contentInsetAdjustmentBehavior = .never
        progress.color = Theme.mint
        progress.accessibilityLabel = "Loading website"
        problem.addArrangedSubview(Theme.label("The website could not be loaded.", size: 18))
        if isPopup {
            problem.addArrangedSubview(Theme.button("Back to community") { [weak self] in self?.closePopup() })
        } else {
            problem.addArrangedSubview(Theme.button("Try again") { [weak self] in self?.loadEntry() })
        }
        problem.isHidden = true
        for item in [browser, progress, problem] as [UIView] {
            item.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(item)
        }
#if DEBUG && targetEnvironment(simulator) && SESE_LIVE_AUTH_ACCEPTANCE
        if AcceptanceStorage.scope != nil && !isPopup {
            walletReadback.isUserInteractionEnabled = false
            walletReadback.isAccessibilityElement = true
            walletReadback.accessibilityLabel = "Cloud wallet response"
            walletReadback.accessibilityIdentifier = "qa.walletResponse"
            walletReadback.accessibilityTraits = .staticText
            view.addSubview(walletReadback)
            NotificationCenter.default.addObserver(self, selector: #selector(updateWalletReadback),
                                                   name: Wallet.didChange, object: Wallet.shared)
            updateWalletReadback()
        }
#endif
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            browser.topAnchor.constraint(equalTo: view.topAnchor), browser.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            browser.trailingAnchor.constraint(equalTo: view.trailingAnchor), browser.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            progress.centerXAnchor.constraint(equalTo: safe.centerXAnchor), progress.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            problem.centerYAnchor.constraint(equalTo: safe.centerYAnchor), problem.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 24),
            problem.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -24)
        ])
        if isPopup {
            openingEntry = true
            displayProgress()
        } else {
            loadEntry()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        appeared = true
        presentPendingPopupWebsite()
        advanceCapturePermissions()
        resumeInterruptedCaptureIfVisible()
        onVisible?()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        appeared = false
        capturePermissions.cancel()
        if isPopup && isBeingDismissed { stop() }
    }
    override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); onVisible?() }

    func isPresentingEntry(_ url: URL) -> Bool {
        !stopped && navigation != nil && entry.absoluteString.utf8.elementsEqual(url.absoluteString.utf8)
    }

    private func loadEntry() {
        guard !stopped else { return }
        browser.stopLoading()
        openingEntry = true
        displayProgress()
        guard let load = browser.load(URLRequest(url: entry, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)) else {
            fail()
            return
        }
        navigation = load
        startDeadline(for: load)
    }

    private func displayProgress() {
        capturePermissions.cancel()
        captureInterruption = CommunityCaptureInterruption()
        committed = false
        validResponse = false
        finished = false
        browser.isHidden = true
        problem.isHidden = true
        progress.startAnimating()
    }

    private func startDeadline(for load: WKNavigation) {
        deadline?.cancel()
        deadline = Task { [weak self, weak load] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard !Task.isCancelled, let self, let load, navigation === load, !finished else { return }
            fail()
        }
    }

    private func finishEntryNavigation() {
        openingEntry = false
        #if targetEnvironment(simulator) && arch(x86_64)
        if renderingRetry == .loading { renderingRetry = .finished }
        #endif
    }

    private func fail() {
        guard !stopped else { return }
        deadline?.cancel()
        finishEntryNavigation()
        navigation = nil
        committed = false
        finished = false
        validResponse = false
        browser.stopLoading()
        stopCapture()
        browser.isHidden = true
        progress.stopAnimating()
        problem.isHidden = false
        onDocumentFailure?()
    }

    @objc private func sceneEnteredBackground(_ notification: Notification) {
        guard let scene = notification.object as? UIWindowScene, viewIfLoaded?.window?.windowScene === scene else { return }
        awaitingCaptureValidation = true
        capturePermissions.cancel()
        let requests = captureInterruption.suspend(active: captureDevices(in: .active))
        for (device, request) in requests {
            setCapture(.muted, for: device) { [weak self] in
                guard let self else { return }
                captureInterruption.didMute(device, request: request)
                resumeInterruptedCaptureIfVisible()
            }
        }
    }

    func resumeCaptureAfterAvailabilityCheck() {
        awaitingCaptureValidation = false
        popup?.resumeCaptureAfterAvailabilityCheck()
        captureInterruption.confirmForeground()
        resumeInterruptedCaptureIfVisible()
    }

    private func resumeInterruptedCaptureIfVisible() {
        let devices = captureInterruption.takeResumable(muted: captureDevices(in: .muted), visible: isVisibleDocument)
        for device in devices { setCapture(.active, for: device, completion: nil) }
    }

    private func captureDevices(in state: WKMediaCaptureState) -> Set<CommunityCaptureInterruption.Device> {
        var devices: Set<CommunityCaptureInterruption.Device> = []
        if browser.cameraCaptureState == state { devices.insert(.camera) }
        if browser.microphoneCaptureState == state { devices.insert(.microphone) }
        return devices
    }

    private func setCapture(_ state: WKMediaCaptureState, for device: CommunityCaptureInterruption.Device,
                            completion: (@MainActor @Sendable () -> Void)?) {
        switch device {
        case .camera: browser.setCameraCaptureState(state, completionHandler: completion)
        case .microphone: browser.setMicrophoneCaptureState(state, completionHandler: completion)
        }
    }

    private func stopCapture() {
        capturePermissions.cancel()
        captureInterruption = CommunityCaptureInterruption()
        browser.setCameraCaptureState(.none, completionHandler: nil)
        browser.setMicrophoneCaptureState(.none, completionHandler: nil)
    }

    func stop() {
        stopped = true
        onPopupWebsite = nil
        pendingPopupWebsite = nil
        popup?.stop()
        if presentedViewController != nil { dismiss(animated: false) }
        finishEntryNavigation()
        NotificationCenter.default.removeObserver(self)
        deadline?.cancel()
        onVisible = nil
        onDocumentReady = nil
        onDocumentFailure = nil
        isCurrent = nil
        browser.navigationDelegate = nil
        browser.uiDelegate = nil
        browser.stopLoading()
        stopCapture()
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard !stopped, isCurrent?() == true, let url = action.request.url else {
            decisionHandler(.cancel)
            return
        }
        let trustedSource = action.sourceFrame.isMainFrame && origin.matches(action.sourceFrame.securityOrigin) &&
            isVisibleDocument
        guard let target = action.targetFrame else {
            // WebKit blocks script-created windows without a user gesture before invoking the UI delegate.
            decisionHandler(!isPopup && trustedSource ? .allow : .cancel)
            return
        }
        if target.isMainFrame && trustedSource && action.navigationType == .linkActivated,
           let destination = externalDestination(for: action) {
            decisionHandler(.cancel)
            open(destination)
            return
        }
        if target.isMainFrame && trustedSource && action.navigationType == .formSubmitted,
           let destination = CommunityWebOrigin(url), destination != origin {
            decisionHandler(.cancel)
            showLinkProblem()
            return
        }
        // The authenticated document may embed its payment or video provider.
        // WebKit keeps the frame isolated. Native handoffs and capture have their own origin checks.
        if origin.permitsEmbeddedPage(url, document: CommunityWebOrigin(browser.url), committed: committed,
                                      mainFrame: target.isMainFrame) {
            decisionHandler(.allow)
            return
        }
        if !target.isMainFrame && committed && origin.matches(action.sourceFrame.securityOrigin) && origin.isLocalFrame(url) {
            decisionHandler(.allow)
            return
        }
        if isPopup && openingEntry && url.absoluteString == "about:blank" && target.isMainFrame {
            decisionHandler(.allow)
            return
        }
        if isPopup && openingEntry && entry.absoluteString == "about:blank" && target.isMainFrame &&
            action.sourceFrame.isMainFrame, case .safari(let site) = origin.popupDestination(action.request) {
            finishEntryNavigation()
            decisionHandler(.cancel)
            pendingPopupWebsite = site
            presentPendingPopupWebsite()
            return
        }
        // WebKit can normalize the first URL while the source document still has an opaque origin.
        // Allow the app's main-frame GET chain or the exact same-origin request WebKit created for a popup.
        let entryRequest = openingEntry && action.sourceFrame.isMainFrame && target.isMainFrame &&
            ((action.navigationType == .other && action.request.httpMethod == "GET") || (isPopup && url == entry))
        let allowed = CommunityWebOrigin(url) == origin &&
            (entryRequest || origin.matches(action.sourceFrame.securityOrigin))
        decisionHandler(allowed ? .allow : .cancel)
        if !allowed && target.isMainFrame && !finished { fail() }
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let url = response.response.url
        let localFrame = !response.isForMainFrame && committed && origin.isLocalFrame(url)
        let emptyPopup = response.isForMainFrame && isPopup && openingEntry && url?.absoluteString == "about:blank"
        if !stopped && isCurrent?() == true && (emptyPopup || localFrame) {
            decisionHandler(response.canShowMIMEType ? .allow : .cancel)
            return
        }
        let http = response.response as? HTTPURLResponse
        let embedded = origin.permitsEmbeddedPage(url, document: CommunityWebOrigin(browser.url), committed: committed,
                                                 mainFrame: response.isForMainFrame)
        let allowed = !stopped && isCurrent?() == true && (CommunityWebOrigin(url) == origin || embedded) &&
            response.canShowMIMEType && http.map { (200..<400).contains($0.statusCode) } == true
        if response.isForMainFrame { validResponse = allowed }
        decisionHandler(allowed ? .allow : .cancel)
        if response.isForMainFrame && !allowed { fail() }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation load: WKNavigation!) {
        guard !stopped, let load else { return }
        navigation = load
        displayProgress()
        startDeadline(for: load)
    }

    func webView(_ webView: WKWebView, didCommit load: WKNavigation!) {
        guard !stopped, let load, navigation === load else { return }
        if isPopup && openingEntry && browser.url?.absoluteString == "about:blank" { return }
        finishEntryNavigation()
        committed = validResponse && CommunityWebOrigin(browser.url) == origin
        if committed {
            progress.stopAnimating()
            browser.isHidden = false
        }
    }

    func webView(_ webView: WKWebView, didFinish load: WKNavigation!) {
        guard !stopped, let load, navigation === load else { return }
        if isPopup && openingEntry && browser.url?.absoluteString == "about:blank" { return }
        guard committed, validResponse, CommunityWebOrigin(browser.url) == origin else { fail(); return }
        finished = true
        deadline?.cancel()
        progress.stopAnimating()
        problem.isHidden = true
        browser.isHidden = false
        onDocumentReady?()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation load: WKNavigation!, withError error: Error) {
        if let load, navigation === load { fail() }
    }

    func webView(_ webView: WKWebView, didFail load: WKNavigation!, withError error: Error) {
        if let load, navigation === load { fail() }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        #if targetEnvironment(simulator) && arch(x86_64)
        if !isPopup, !stopped, isCurrent?() == true, renderingRetry == .available,
           ProcessInfo.processInfo.systemUptime - openedAt < 30, origin.host == "center.hkguimao.com", origin.port == 443 {
            // This directory has terminated the Intel simulator's WebContent process during startup.
            renderingRetry = .loading
            Logger(subsystem: "com.sese.citycommunit", category: "CommunityEntry")
                .notice("Retrying early Intel simulator page termination with restricted rendering")
            loadEntry()
            return
        }
        #endif
        fail()
    }

    #if targetEnvironment(simulator) && arch(x86_64)
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, preferences: WKWebpagePreferences,
                 decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        if renderingRetry == .loading, openingEntry, action.targetFrame?.isMainFrame == true,
           CommunityWebOrigin(action.request.url) == origin {
            preferences.isLockdownModeEnabled = true
        }
        self.webView(webView, decidePolicyFor: action) { decisionHandler($0, preferences) }
    }
    #endif

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor requestedOrigin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        guard webView === browser, frame.webView === browser, let document = navigation,
              origin.permitsCapture(visible: captureVisibility != .unavailable,
                                    requesting: CommunityWebOrigin(requestedOrigin),
                                    frame: CommunityWebOrigin(frame.securityOrigin)) else {
            decisionHandler(.deny)
            return
        }
        guard origin.host == "center.hkguimao.com", origin.port == 443 else {
            decisionHandler(isVisibleDocument ? .prompt : .deny)
            return
        }
        let devices: [CommunityCapturePermissions.Device]
        switch type {
        case .camera: devices = [.camera]
        case .microphone: devices = [.microphone]
        case .cameraAndMicrophone: devices = [.camera, .microphone]
        @unknown default: decisionHandler(.deny); return
        }
        capturePermissions.enqueue(devices) { [weak self] allowed in
            guard let self, allowed, navigation === document, captureVisibility == .ready else {
                decisionHandler(.deny)
                return
            }
            decisionHandler(.grant)
        }
        advanceCapturePermissions()
    }

    private var captureVisibility: CommunityCapturePermissions.Visibility {
        guard !stopped, !awaitingCaptureValidation, isCurrent?() == true, committed, !browser.isHidden,
              presentedViewController == nil, CommunityWebOrigin(browser.url) == origin,
              let window = viewIfLoaded?.window, !window.isHidden, let scene = window.windowScene else { return .unavailable }
        switch scene.activationState {
        case .foregroundActive: return window.isKeyWindow ? .ready : .interrupted
        case .foregroundInactive: return .interrupted
        default: return .unavailable
        }
    }

    private func deviceAccess(_ device: CommunityCapturePermissions.Device) -> CommunityCapturePermissions.Access {
        switch AVCaptureDevice.authorizationStatus(for: device == .camera ? .video : .audio) {
        case .authorized: return .authorized
        case .notDetermined: return .undetermined
        default: return .denied
        }
    }

    @objc private func advanceCapturePermissions() {
        guard let device = capturePermissions.nextPrompt(visibility: captureVisibility, access: deviceAccess) else { return }
        let media: AVMediaType = device == .camera ? .video : .audio
        AVCaptureDevice.requestAccess(for: media) { [weak self] granted in
            Task { @MainActor in
                guard let self else { return }
                self.capturePermissions.systemReplied(for: device, authorized: granted && self.deviceAccess(device) == .authorized)
                self.advanceCapturePermissions()
            }
        }
    }

    private var isVisibleDocument: Bool {
        !stopped && isCurrent?() == true && committed && !browser.isHidden && presentedViewController == nil &&
            viewIfLoaded?.window?.isKeyWindow == true && view.window?.windowScene?.activationState == .foregroundActive &&
            CommunityWebOrigin(browser.url) == origin
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard !isPopup, action.targetFrame == nil, isVisibleDocument, action.sourceFrame.isMainFrame,
              origin.matches(action.sourceFrame.securityOrigin), let url = action.request.url else { return nil }
        if let destination = externalDestination(for: action) {
            open(destination)
            return nil
        }
        switch origin.popupDestination(action.request) {
        case .community, .empty: break
        case .safari, .unsupported:
            showLinkProblem()
            return nil
        }
        let child = CommunityPortalPage(entry: url, origin: origin, popupConfiguration: configuration)
        child.awaitingCaptureValidation = awaitingCaptureValidation
        child.isCurrent = { [weak self, weak child] in
            guard let self, let child else { return false }
            return !stopped && isCurrent?() == true && popup === child
        }
        popup = child
        child.onPopupWebsite = { [weak self] site in
            guard let self, isVisibleDocument else { return }
            open(.website(site))
        }
        child.modalPresentationStyle = .pageSheet
        child.sheetPresentationController?.prefersGrabberVisible = true
        child.loadViewIfNeeded()
        present(child, animated: true)
        return child.browser
    }

    private func closePopup() {
        guard isPopup else { return }
        stop()
        dismiss(animated: true)
    }

    override func accessibilityPerformEscape() -> Bool {
        guard isPopup else { return super.accessibilityPerformEscape() }
        closePopup()
        return true
    }

    func webViewDidClose(_ webView: WKWebView) { closePopup() }

    private func presentPendingPopupWebsite() {
        guard appeared, !stopped, isCurrent?() == true, let site = pendingPopupWebsite, let onPopupWebsite else { return }
        stop()
        dismiss(animated: true) { onPopupWebsite(site) }
    }

    private enum Destination {
        case application(URL), website(URL)
    }

    private func externalDestination(for action: WKNavigationAction) -> Destination? {
        guard let url = action.request.url, action.request.httpMethod == "GET",
              action.request.httpBody == nil, action.request.httpBodyStream == nil else { return nil }
        if ConfiguredCoreEvent.directHandoff(url) { return .application(url) }
        if let number = CommunityWebOrigin.telephoneURL(url) { return .application(number) }
        if case .safari(let site) = origin.popupDestination(action.request) { return .website(site) }
        return nil
    }

    private func showLinkProblem() {
        let notice = ThemedDialog(title: "Link unavailable", message: "This device could not open the requested page or app.", preferredStyle: .alert)
        notice.addChoice("OK", style: .cancel)
        present(notice, animated: true)
    }

    private func open(_ destination: Destination) {
        switch destination {
        case .application(let url):
            UIApplication.shared.open(url) { [weak self] opened in
                guard let self, !opened, isVisibleDocument else { return }
                showLinkProblem()
            }
        case .website(let url):
            present(SFSafariViewController(url: url), animated: true)
        }
    }
}
