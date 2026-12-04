import UIKit
import OSLog
import SafariServices

@MainActor
final class CommunityPortal {
    private let log = Logger(subsystem: "com.sese.citycommunit", category: "CommunityEntry")
    private weak var window: UIWindow?
    private let api: CommunityAPI
    private let wallet: Wallet
    private let showHome: () -> Void
    private let onExpiry: () -> Void
    private var generation = UUID()
    private var member: UUID?
    private var receiver: CommunityPortalReceiver?
    private var transport: ConfiguredRealtimeClient?
    private var waiter: CheckedContinuation<Void, Error>?
    private var deadline: Task<Void, Never>?
    private var purchase: Task<Void, Never>?
    private var notices: CommunityPortalNotices?
    private var externalRoute = false
    private var verifyOnForeground = false
    private var availabilityCheck: Task<Void, Never>?
    private weak var capturePageAwaitingChannel: CommunityPortalPage?
    private var needsPage = false
    private var homeShown = false
    private var readyDocument = false
    private var entryChannel: String?
    private var pageToRemember: String?
    private var pendingURL: URL?
    private var overlay: UIWindow?
    private var page: CommunityPortalPage?
    private weak var dialog: ThemedDialog?
    private struct PaymentOrder: Equatable {
        let productID: String
        let reference: String?
    }
    private weak var paymentStatus: UIView?
    private var paymentStatusOrder: PaymentOrder?
    private var deferredPaymentStatus: (message: String, offersRetry: Bool)?

    init(window: UIWindow, api: CommunityAPI, wallet: Wallet, showHome: @escaping () -> Void,
         onExpiry: @escaping () -> Void) {
        self.window = window
        self.api = api
        self.wallet = wallet
        self.showHome = showHome
        self.onExpiry = onExpiry
        NotificationCenter.default.addObserver(self, selector: #selector(communityOrderDelivered(_:)),
                                               name: Wallet.communityOrderDelivered, object: wallet)
    }

    @objc private func communityOrderDelivered(_ notice: Notification) {
        guard let account = notice.userInfo?["member"] as? UUID, member == account,
              current(generation), externalRoute, let productID = notice.userInfo?["productID"] as? String else { return }
        let order = PaymentOrder(productID: productID, reference: notice.userInfo?["reference"] as? String)
        if paymentStatusOrder == order { clearPaymentStatus() }
    }

    func enter(_ config: ConfiguredBootstrapContinuation) async throws {
        stop()
        guard let member = api.memberID, let scene = window?.windowScene else { throw CommunityError.unavailable }
        self.member = member
        let attempt = generation
        if case .external = config { externalRoute = true }
        switch config {
        case .standalone:
            try Task.checkCancellation()
            revealHome()
        case .external, .nativeSupabase:
            guard let saved = try api.entrySnapshot?.configuration(),
                  let status = saved.status, let body = saved.response else { throw CommunityError.invalidResponse }
            let origin = EntryConnection.externalOrigin
            try Task.checkCancellation()
            guard current(attempt) else { throw CancellationError() }
            let route = try Self.route(status: status, body: body)
            needsPage = route.needsPage
            log.info("Entry configuration restored=\(self.api.restoredEntry) community=\(route.needsPage) socket=\(route.ticket != nil)")
            guard let ticket = route.ticket else { revealHome(); return }
            entryChannel = ticket.channel
            try prepareTransport(origin: origin, ticket: ticket, sceneID: scene.session.persistentIdentifier, attempt: attempt)
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    if Task.isCancelled || !current(attempt) {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        self.waiter = continuation
                        self.transport?.connect(ticket: ticket)
                    }
                }
            } onCancel: {
                Task { @MainActor [weak self] in
                    if self?.generation == attempt { self?.stop() }
                }
            }
        }
    }

    private static func route(status: Int, body: [String: Any]) throws -> (needsPage: Bool, ticket: ConfiguredRealtimeTicket?) {
        let successfulHTTP = (200..<300).contains(status)
        guard successfulHTTP || status == 401,
              let code = ConfiguredRealtimeJSON.integer(body[ConfiguredWireFields.code]),
              let mode = ConfiguredAuthContinuation.parse(data: body[ConfiguredWireFields.data]) else {
            throw CommunityError.invalidResponse
        }
        let needsPage = !successfulHTTP || code != 0 || mode == .realtimeRequired
        guard let value = ConfiguredCoreEvent.value(in: body, path: IntegrationContract.realtimeConnectionValuePath) else {
            guard !needsPage else { throw CommunityError.invalidResponse }
            return (false, nil)
        }
        let fields = ConfiguredRealtimeFieldNames(url: IntegrationContract.realtimeURLField,
            attach: IntegrationContract.realtimeAttachField, action: IntegrationContract.realtimeAttachActionField,
            channel: IntegrationContract.realtimeAttachChannelField, expiresAt: IntegrationContract.realtimeExpiryField)
        var ticket = try ConfiguredRealtimeTicket.parseConnectionValue(value, fields: fields,
            expectedClientID: IntegrationContract.realtimeClientID)
        if needsPage, let data = body[ConfiguredWireFields.data] as? [String: Any],
           let address = data[ConfiguredWireFields.communityPage] as? String,
           !address.contains(where: { $0.isWhitespace }), ConfiguredCoreEvent.webURL(address) != nil {
            ticket.authenticatedEntryAddress = address
        }
        return (needsPage, ticket)
    }

    private func prepareTransport(origin: URL, ticket: ConfiguredRealtimeTicket, sceneID: String, attempt: UUID) throws {
        guard let member else { throw CommunityError.unavailable }
        notices = try CommunityPortalNotices(member: member, origin: origin, channel: ticket.channel,
            current: { [weak self] in self?.current(attempt) == true },
            isReady: { [weak self] in self?.transport?.state == .ready },
            apply: { [weak self] signal in
                guard let self, current(attempt) else { throw CancellationError() }
                try await refresh(signal, attempt: attempt)
            },
            publish: { [weak self] signal, completion in
                guard let self, current(attempt), let transport else {
                    completion(.failure(ConfiguredRealtimeError.notReady))
                    return
                }
                transport.publish(name: signal.name, data: signal.data, completion: completion)
            })
        receiver = CommunityPortalReceiver(generation: attempt, sceneID: sceneID, accepts: { [weak self] in
            guard let self else { return false }
            return current(attempt) && window?.windowScene?.session.persistentIdentifier == sceneID && transport?.state == .ready
        }, authenticatedEntryAddress: { [weak self] channel in
            guard let self, needsPage, pendingURL == nil, page == nil, current(attempt) else { return nil }
            return transport?.authenticatedEntryAddress(for: channel)
        }, exhausted: { [weak self] in
            guard let self, current(attempt) else { return }
            onExpiry()
        }, receive: { [weak self] in self?.handle($0) })
        var callbacks = ConfiguredRealtimeClient.Callbacks()
        callbacks.onState = { [weak self] state in
            guard let self, current(attempt), state == .closed || state == .failed else { return }
            if waiter != nil && pendingURL == nil && page == nil { stop(error: CommunityError.entryConnectionClosed) }
        }
        callbacks.onReady = { [weak self] first in
            guard let self, current(attempt) else { return }
            resumeVerifiedCapture()
            notices?.connected()
            guard first else { return }
            log.info("Community subscription attached")
            if needsPage && page == nil && pendingURL == nil {
                startActiveDeadline(seconds: 15)
                if api.restoredEntry, let snapshot = api.entrySnapshot, api.matchesEntrySession(snapshot),
                   let address = transport?.authenticatedEntryAddress(for: ticket.channel),
                   snapshot.displayedPageProof == snapshot.pageProof(channel: ticket.channel, address: address),
                   let url = ConfiguredCoreEvent.webURL(address), CommunityWebOrigin(url) != nil {
                    log.info("Resuming previously displayed community page on its attached channel")
                    pendingURL = url
                    presentPendingPage()
                }
            }
            if !needsPage {
                revealHome()
                let waiting = waiter
                waiter = nil
                waiting?.resume()
            }
        }
        callbacks.onMessage = { [weak self] message in
            self?.receiver?.post(message, generation: attempt, sceneID: sceneID)
        }
        transport = ConfiguredRealtimeClient(callbacks: callbacks) { completion in
            // Reconnect this subscription with its own ticket. A new login response can name another channel.
            completion(.success(ticket))
            return {}
        }
    }

    private func current(_ attempt: UUID) -> Bool {
        generation == attempt && member != nil && api.memberID == member
    }

    func enteredBackground() {
        verifyOnForeground = externalRoute
        capturePageAwaitingChannel = nil
        availabilityCheck?.cancel()
        availabilityCheck = nil
    }

    private func resumeVerifiedCapture() {
        guard let screen = capturePageAwaitingChannel, page === screen, current(generation),
              let original = api.entrySnapshot, api.matchesEntrySession(original),
              window?.windowScene?.activationState == .foregroundActive,
              let channel = entryChannel, transport?.isAttached(to: channel) == true else { return }
        capturePageAwaitingChannel = nil
        screen.resumeCaptureAfterAvailabilityCheck()
    }

    private func refreshedForegroundEntry() async throws -> EntrySnapshot {
        do {
            return try await api.refreshEntry()
        } catch {
            let transient: Bool
            if let failure = error as? URLError {
                transient = [.timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost,
                             .cannotFindHost, .dnsLookupFailed].contains(failure.code)
            } else if let failure = error as? EdgeCallError {
                transient = [502, 503, 504].contains(failure.status)
            } else {
                transient = false
            }
            guard transient else { throw error }
            try await Task.sleep(nanoseconds: 750_000_000)
            return try await api.refreshEntry()
        }
    }

    private func verifyAvailability() {
        let attempt = generation
        availabilityCheck = Task { [weak self, weak returningPage = page] in
            guard let self else { return }
            defer {
                if current(attempt) && !Task.isCancelled { availabilityCheck = nil }
            }
            var nativeTicket: ConfiguredRealtimeTicket?
            do {
                let fresh = try await refreshedForegroundEntry()
                try Task.checkCancellation()
                guard current(attempt), api.matchesEntrySession(fresh) else { return }
                let configuration = try fresh.configuration()
                if case .external = configuration.route {
                    guard let returningPage, page === returningPage,
                          let original = api.entrySnapshot, api.matchesEntrySession(original),
                          let status = configuration.status, let body = configuration.response,
                          let ticket = try Self.route(status: status, body: body).ticket,
                          let address = ticket.authenticatedEntryAddress,
                          CommunityWebOrigin(ConfiguredCoreEvent.webURL(address)) == returningPage.origin else { return }
                    // A foreground probe may issue a new channel. The visible page still owns its original subscription.
                    capturePageAwaitingChannel = returningPage
                    resumeVerifiedCapture()
                    return
                }
                api.adoptNativeEntry(fresh)
                if let status = configuration.status, let body = configuration.response {
                    nativeTicket = try Self.route(status: status, body: body).ticket
                }
                log.info("The entry service selected the native home")
            } catch {
                guard !Task.isCancelled, current(attempt) else { return }
                if let failure = error as? EdgeCallError, failure.status == 401 {
                    onExpiry()
                    return
                }
                log.info("Community availability could not be confirmed after returning to the foreground")
            }
            let alreadyHome = homeShown
            let waiting = waiter
            waiter = nil
            stop()
            homeShown = alreadyHome
            member = api.memberID
            revealHome()
            waiting?.resume()
            if let nativeTicket, let scene = window?.windowScene {
                do {
                    entryChannel = nativeTicket.channel
                    try prepareTransport(origin: EntryConnection.externalOrigin, ticket: nativeTicket,
                                         sceneID: scene.session.persistentIdentifier, attempt: generation)
                    transport?.connect(ticket: nativeTicket)
                } catch { log.error("Could not attach the native home subscription") }
            }
        }
    }

    func becameActive() {
        guard current(generation) else { return }
        if let status = deferredPaymentStatus {
            showPaymentStatus(status.message, order: paymentStatusOrder, offersRetry: status.offersRetry)
        }
        if verifyOnForeground {
            verifyOnForeground = false
            if externalRoute { verifyAvailability() }
        }
        transport?.applicationDidBecomeActive()
        resumeVerifiedCapture()
        notices?.foreground()
        presentPendingPage()
        settle()
    }

    func networkChanged(available: Bool) {
        if available { transport?.networkBecameAvailable() } else { transport?.networkBecameUnavailable() }
    }

    func stop() { stop(error: CancellationError()) }

    private func stop(error: Error) {
        generation = UUID()
        availabilityCheck?.cancel()
        availabilityCheck = nil
        externalRoute = false
        verifyOnForeground = false
        capturePageAwaitingChannel = nil
        member = nil
        entryChannel = nil
        pageToRemember = nil
        transport?.stop()
        transport = nil
        receiver?.stop()
        receiver = nil
        deadline?.cancel()
        deadline = nil
        purchase?.cancel()
        purchase = nil
        clearPaymentStatus()
        notices?.stop()
        notices = nil
        dialog?.dismiss(animated: false)
        dialog = nil
        closeOverlay()
        needsPage = false
        homeShown = false
        let waiting = waiter
        waiter = nil
        waiting?.resume(throwing: error)
    }

    private func revealHome() {
        guard !homeShown else { return }
        homeShown = true
        showHome()
    }

    private func handle(_ event: ConfiguredIncomingEvent) {
        switch event {
        case .theme(let notice):
            notices?.receive(notice)
        case .core(let command):
            switch command.kind {
            case .expire:
                onExpiry()
            case .page:
                guard externalRoute, let url = command.pageURL else { return }
                guard let channel = entryChannel else { return }
                let raw = ConfiguredCoreEvent.value(in: command.fields, path: IntegrationContract.pageAddressPath) as? String
                let expected = transport?.authenticatedEntryAddress(for: channel)
                let matches = raw.flatMap { value in expected.map { value.utf8.elementsEqual($0.utf8) } } == true
                if !matches {
                    do { try api.rememberDisplayedPage(channel: channel, address: nil) }
                    catch { EntrySnapshot.clear() }
                }
                pageToRemember = matches ? raw : nil
                // A reattached channel can announce the same entry while its web app is on the recharge screen.
                if page?.isPresentingEntry(url) == true {
                    pendingURL = nil
                    readyDocument = page?.finished == true
                    settle()
                    return
                }
                if pendingURL?.absoluteString.utf8.elementsEqual(url.absoluteString.utf8) == true { return }
                log.info("Verified community page event")
                pendingURL = url
                readyDocument = false
                startActiveDeadline(seconds: 15)
                presentPendingPage()
            case .externalOpen:
                if let url = command.externalURL { openDestination(url) }
            case .purchase:
                if let order = command.purchase { beginPurchase(order.sku, reference: order.reference) }
            }
        }
    }

    private func startActiveDeadline(seconds: Int) {
        deadline?.cancel()
        let attempt = generation
        deadline = Task { [weak self] in
            var remaining = TimeInterval(seconds)
            var lastTick = ProcessInfo.processInfo.systemUptime
            while remaining > 0 {
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard !Task.isCancelled, let self, current(attempt) else { return }
                let now = ProcessInfo.processInfo.systemUptime
                if window?.windowScene?.activationState == .foregroundActive {
                    remaining -= min(now - lastTick, 0.25)
                    presentPendingPage()
                    settle()
                }
                lastTick = now
            }
            guard !Task.isCancelled, let self, current(attempt) else { return }
            if waiter != nil { stop(error: CommunityError.entryPageMissing) }
            else { closeOverlay() }
        }
    }

    private func presentPendingPage() {
        guard let url = pendingURL, let trusted = CommunityWebOrigin(url), let window,
              let scene = window.windowScene, scene.activationState == .foregroundActive,
              !window.isHidden, !window.bounds.isEmpty else { return }
        pendingURL = nil
        page?.stop()
        let screen = CommunityPortalPage(entry: url, origin: trusted)
        let attempt = generation
        page = screen
        readyDocument = false
        screen.isCurrent = { [weak self, weak screen] in
            guard let self, let screen else { return false }
            return current(attempt) && page === screen
        }
        screen.onVisible = { [weak self] in self?.settle() }
        screen.onDocumentReady = { [weak self, weak screen] in
            guard let self, let screen, page === screen, current(attempt) else { return }
            readyDocument = true
            log.info("Community document ready")
            settle()
        }
        screen.onDocumentFailure = { [weak self, weak screen] in
            guard let self, let screen, page === screen, current(attempt) else { return }
            readyDocument = false
            if waiter != nil { stop(error: CommunityError.entryPageLoadFailed) }
        }
        let cover = overlay ?? UIWindow(windowScene: scene)
        cover.windowLevel = UIWindow.Level(rawValue: window.windowLevel.rawValue + 1)
        cover.frame = window.frame
        cover.backgroundColor = Theme.ink
        overlay = cover
        cover.rootViewController = screen
        guard current(attempt), page === screen, overlay === cover else { return }
        cover.makeKeyAndVisible()
        screen.view.layoutIfNeeded()
        settle()
    }

    private func settle() {
        guard pendingURL == nil, let page, let overlay, let window, !overlay.isHidden, overlay.isKeyWindow,
              overlay.windowScene === window.windowScene, overlay.windowScene?.activationState == .foregroundActive,
              overlay.rootViewController === page, page.viewIfLoaded?.window === overlay, page.view.isOpaque,
              !window.bounds.isEmpty, overlay.bounds.equalTo(window.bounds),
              page.view.convert(page.view.bounds, to: overlay).contains(overlay.bounds) else { return }
        deadline?.cancel()
        deadline = nil
        if readyDocument && page.finished {
            // Only prepare the underlying tabs once the community document covers them.
            revealHome()
            if let address = pageToRemember, let channel = entryChannel {
                pageToRemember = nil
                do { try api.rememberDisplayedPage(channel: channel, address: address) }
                catch { log.error("Could not save community page restoration state") }
            }
            needsPage = false
            let waiting = waiter
            waiter = nil
            waiting?.resume()
        }
    }

    private func closeOverlay() {
        pendingURL = nil
        readyDocument = false
        page?.stop()
        page = nil
        if let overlay {
            overlay.isHidden = true
            overlay.rootViewController = nil
            self.overlay = nil
            if window?.isHidden == false { window?.makeKey() }
        }
    }

    private func beginPurchase(_ productID: String, reference: String?) {
        guard purchase == nil, let member, let scene = window?.windowScene,
              scene.activationState == .foregroundActive else { return }
        let attempt = generation
        let order = PaymentOrder(productID: productID, reference: reference)
        clearPaymentStatus()
        paymentStatusOrder = order
        purchase = Task { [weak self] in
            guard let self, current(attempt), !Task.isCancelled else { return }
            defer { if current(attempt) { purchase = nil } }
            do {
                let message = try await wallet.purchaseOrder(productID: productID, reference: reference, member: member, in: scene)
                guard current(attempt), !Task.isCancelled, paymentStatusOrder == order else { return }
                if let message { showPaymentStatus(message, order: order) }
                else { clearPaymentStatus() }
            } catch {
                guard current(attempt), !Task.isCancelled, paymentStatusOrder == order else { return }
                switch error {
                case WalletError.evidenceRequired:
                    showPaymentStatus("The App Store receipt is not available yet.", order: order, offersRetry: true)
                case WalletError.deliveryPending:
                    showPaymentStatus("Apple completed your purchase. The community has not confirmed delivery yet.", order: order, offersRetry: true)
                case WalletError.previousPurchasePending, WalletError.sandboxBindingPending:
                    showPaymentStatus(wallet.message(for: error), order: order, offersRetry: true)
                case let failure as EdgeCallError where failure.reason == "transaction_review":
                    showPaymentStatus(wallet.message(for: failure), order: order, offersRetry: true)
                default:
                    showPaymentStatus(wallet.message(for: error), order: order)
                }
            }
        }
    }

    private func checkPurchase(for order: PaymentOrder) {
        guard purchase == nil, let member, current(generation) else { return }
        let attempt = generation
        showPaymentStatus("Checking your purchase…", order: order)
        purchase = Task { [weak self] in
            guard let self else { return }
            defer { if current(attempt) { purchase = nil } }
            do {
                let status = try await wallet.checkPurchase(for: member, productID: order.productID, reference: order.reference)
                guard current(attempt), !Task.isCancelled, paymentStatusOrder == order else { return }
                if let status { showPaymentStatus(status, order: order) }
                else { clearPaymentStatus() }
            } catch {
                guard current(attempt), !Task.isCancelled, paymentStatusOrder == order else { return }
                showPaymentStatus(wallet.message(for: error), order: order, offersRetry: true)
            }
        }
    }

    private func clearPaymentStatus() {
        deferredPaymentStatus = nil
        paymentStatus?.removeFromSuperview()
        paymentStatus = nil
        paymentStatusOrder = nil
    }

    private func showPaymentStatus(_ message: String, order: PaymentOrder? = nil, offersRetry: Bool = false) {
        clearPaymentStatus()
        paymentStatusOrder = order
        guard let host = overlay ?? window, host.windowScene?.activationState == .foregroundActive else {
            deferredPaymentStatus = (message, offersRetry)
            return
        }
        let label = Theme.label(message, size: 16)
        label.accessibilityIdentifier = "community.paymentStatus"
        var rows: [UIView] = [label]
        if offersRetry, let order {
            rows.append(Theme.button("Check purchase") { [weak self] in self?.checkPurchase(for: order) })
        }
        let banner = Theme.card(rows)
        banner.isUserInteractionEnabled = offersRetry
        banner.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(banner)
        let safeArea = host.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            banner.topAnchor.constraint(equalTo: safeArea.topAnchor, constant: 8),
            banner.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: 16),
            banner.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -16)
        ])
        paymentStatus = banner
        UIAccessibility.post(notification: .announcement, argument: message)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak banner] in banner?.removeFromSuperview() }
    }

    private func openDestination(_ url: URL) {
        let attempt = generation
        let open = { [weak self] in
            guard let self, current(attempt), window?.windowScene?.activationState == .foregroundActive else { return }
            UIApplication.shared.open(url, options: [:]) { [weak self] opened in
                guard let self, current(attempt), !opened else { return }
                if ["upi", "gpay"].contains(url.scheme?.lowercased() ?? "") || CommunityWebOrigin(url)?.isUPICashier == true {
                    showPaymentStatus("This iPhone could not open the payment link.")
                } else {
                    alert(title: "Link unavailable", message: "This iPhone could not open the link.")
                }
            }
        }
        if ConfiguredCoreEvent.directHandoff(url) { open(); return }
        guard let origin = CommunityWebOrigin(url) else { return }
        if origin.isUPICashier {
            guard externalRoute, readyDocument, overlay?.isKeyWindow == true else { return }
            open()
            return
        }
        if origin.port == 443 && ["apps.apple.com", "itunes.apple.com"].contains(origin.host) {
            // Apple also issues storefront and review URLs outside the product-page format.
            UIApplication.shared.open(url, options: [.universalLinksOnly: true]) { [weak self] handled in
                guard !handled, let self, current(attempt), window?.windowScene?.activationState == .foregroundActive,
                      var top = (overlay ?? window)?.rootViewController else { return }
                while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
                guard top.viewIfLoaded?.window != nil, !top.isBeingDismissed else { return }
                top.present(SFSafariViewController(url: url), animated: true)
            }
            return
        }
        alert(title: "Open website?", message: origin.display, action: ("Open", open))
    }

    private func alert(title: String, message: String, action: (String, () -> Void)? = nil) {
        guard dialog == nil, window?.windowScene?.activationState == .foregroundActive,
              var top = (overlay ?? window)?.rootViewController else { return }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        guard top.viewIfLoaded?.window != nil, !top.isBeingDismissed else { return }
        let box = ThemedDialog(title: title, message: message, preferredStyle: .alert)
        if let action { box.addChoice(action.0, style: .default, handler: action.1) }
        box.addChoice(action == nil ? "OK" : "Cancel", style: .cancel)
        dialog = box
        top.present(box, animated: true)
    }

    private func refresh(_ signal: ConfiguredThemeContract.Signal, attempt: UUID) async throws {
        guard homeShown, let tabs = window?.rootViewController as? UITabBarController else { throw CommunityError.unavailable }
        let pages = tabs.viewControllers?.compactMap { ($0 as? UINavigationController)?.viewControllers.first } ?? []
        let revision = api.safetyRevision
        switch signal {
        case .inboxChanged:
            guard let page = pages.compactMap({ $0 as? InboxPage }).first else { throw CommunityError.unavailable }
            async let rows = api.inbox()
            async let contacts = api.chatFriends()
            let (inbox, friends) = try await (rows, contacts)
            try Task.checkCancellation()
            guard current(attempt), revision == api.safetyRevision else { throw CancellationError() }
            page.applyCommunityInbox(inbox, friends: friends)
        case .shortsChanged:
            guard let page = pages.compactMap({ $0 as? ShortsFeedPage }).first else { throw CommunityError.unavailable }
            async let catalog = api.catalog()
            async let engagement = api.reactions()
            let (rows, reactions) = try await (catalog, engagement)
            try Task.checkCancellation()
            guard current(attempt), revision == api.safetyRevision else { throw CancellationError() }
            _ = try await api.shortCounts(rows.filter(\.isVideo).map(\.id))
            try Task.checkCancellation()
            guard current(attempt), revision == api.safetyRevision else { throw CancellationError() }
            try page.applyCommunityShorts(rows, reactions: reactions)
        case .noticeReceipt, .receiptAcknowledged, .noticeSync:
            throw CommunityError.invalidResponse
        }
    }
}
