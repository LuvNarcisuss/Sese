import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Wallet.shared.recoverQueuedTransactions()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        EntryPush.shared.complete(deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        EntryPush.shared.complete(nil)
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate, UITabBarControllerDelegate {
    var window: UIWindow?
    private var api: CommunityAPI?
    private let wallet = Wallet.shared
    private var portal: CommunityPortal?
    private var attempt = UUID()
    private var entryReady = false
    private var catalogReady = false
    private var showRegistrationConfirmation = false
    private var loading: EntryBrandView?
    private var entryTask: Task<Void, Error>?
    private let consentKey = ExternalOrderConsent.accountKey
    private let revisionKey = "Sese.Entry.AcceptedRevision"
    private let signedOutKey = "Sese.Entry.SignedOut"
    private var sessionDefaults: UserDefaults {
#if DEBUG && targetEnvironment(simulator) && SESE_LIVE_AUTH_ACCEPTANCE
        if let scoped = AcceptanceStorage.defaults { return scoped }
#endif
#if DEBUG && targetEnvironment(simulator) && SESE_SAFETY_ACCEPTANCE
        if ModerationAcceptanceFixture.shared != nil { return UserDefaults(suiteName: "Sese.Acceptance.Entry")! }
#endif
        return .standard
    }

    private let completionKey = "Sese.CommunityEntry.32948410.CompletedAccount"

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.backgroundColor = Theme.ink
        self.window = window
        do {
            let api = try CommunityAPI()
            self.api = api
            wallet.api = api
            portal = CommunityPortal(window: window, api: api, wallet: wallet, showHome: { [weak self] in
                self?.showTabs()
            }, onExpiry: { [weak self] in self?.leaveSession() })
            EntryConnection.shared.onNetworkChange = { [weak self] available in
                self?.portal?.networkChanged(available: available)
                if available, let member = self?.api?.memberID {
                    self?.wallet.retryOrders(for: member, immediately: true)
                    self?.wallet.recover(for: member)
                }
            }

            showWelcome(returning: api.client.auth.currentSession != nil && !sessionDefaults.bool(forKey: signedOutKey))
        } catch {
            window.rootViewController = EntryPage(mode: .unavailable, api: nil) { _, _, _ in }
        }
        window.makeKeyAndVisible()
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        portal?.enteredBackground()
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        portal?.becameActive()
        if let api, let id = api.memberID {
            wallet.recover(for: id)
            Task { await api.reconcileSafety() }
        }
    }

    private func cancelEntry() {
        attempt = UUID()
        showRegistrationConfirmation = false
        loading?.removeFromSuperview()
        loading = nil
        entryTask?.cancel()
        entryTask = nil
        portal?.stop()
        wallet.bind(nil)
    }

    private func showWelcome(returning: Bool = false) {
        guard let api, let window else { return }
        let welcome = EntryWelcomePage(returning: returning, enter: { [weak self] in
            guard let self else { return }
            if returning, let stored = api.client.auth.currentSession?.user.id {
                if let revision = api.agreements?.revision,
                   sessionDefaults.string(forKey: consentKey) == stored.uuidString,
                   sessionDefaults.string(forKey: revisionKey) == revision {
                    resumeAccount()
                } else {
                    openForm(.renewConsent)
                }
            } else {
                openForm(.signIn)
            }
        }, openSignIn: { [weak self] in
            self?.openForm(.signIn)
        }, switchAccount: { [weak self] in
            self?.leaveSession()
            self?.openForm(.signIn, animated: false)
        })
        // Install the signed-out destination before releasing the community window.
        UIView.performWithoutAnimation {
            window.rootViewController = navigation(welcome)
            window.layoutIfNeeded()
            welcome.view.layoutIfNeeded()
            cancelEntry()
        }
        api.endExternalSession()
        guard !returning else { return }
        sessionDefaults.removeObject(forKey: consentKey)
        sessionDefaults.removeObject(forKey: revisionKey)
        sessionDefaults.removeObject(forKey: completionKey)
        sessionDefaults.set(true, forKey: signedOutKey)
#if DEBUG && targetEnvironment(simulator) && SESE_SAFETY_ACCEPTANCE
        if ModerationAcceptanceFixture.shared == nil { EntrySnapshot.clear() }
#else
        EntrySnapshot.clear()
#endif
    }

    private func leaveSession() {
        showWelcome()
        api?.beginSignOut()
    }

    private func openForm(_ mode: EntryPage.Mode, animated: Bool = true) {
        guard let api, let nav = window?.rootViewController as? UINavigationController,
              nav.topViewController is EntryWelcomePage else { return }
        let page = EntryPage(mode: mode, api: api) { [weak self] email, password, action in
            guard let self else { throw CancellationError() }
            try await beginEntry(newCredentials: action == .register) {
                switch action {
                case .signIn: return try await api.signIn(email: email, password: password)
                case .register: return try await api.register(email: email, password: password)
                case .renewConsent: return try await api.restoreSignIn(restoring: true)
                }
            }
            if action == .register {
                showRegistrationConfirmation = true
                finishLoadingIfReady()
            }
        }
        nav.pushViewController(page, animated: animated)
    }

    private func resumeAccount() {
        guard let api, entryTask == nil else { return }
        Task {
            do {
                try await beginEntry { try await api.restoreSignIn(restoring: true) }
            } catch is CancellationError {
                return
            } catch {
                presentEntryNotice("Could not continue", message: (error as? CommunityError)?.errorDescription
                    ?? "Try again or switch accounts to sign in.")
            }
        }
    }

    private func presentEntryNotice(_ title: String, message: String? = nil) {
        let visibleWindow = window?.windowScene?.windows.first(where: { $0.isKeyWindow }) ?? window
        guard var presenter = visibleWindow?.rootViewController else { return }
        while let next = presenter.presentedViewController { presenter = next }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        presenter.present(alert, animated: true)
    }

    private func showLoading() {
        guard let window, loading == nil else { return }
        entryReady = false
        catalogReady = false
        let cover = EntryBrandView(frame: window.bounds)
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cover.isUserInteractionEnabled = true
        cover.isAccessibilityElement = true
        cover.accessibilityViewIsModal = true
        cover.accessibilityIdentifier = "entry.loading"
        cover.accessibilityLabel = "Loading community"
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.color = Theme.mint
        spinner.translatesAutoresizingMaskIntoConstraints = false
        cover.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: cover.centerXAnchor),
            spinner.bottomAnchor.constraint(equalTo: cover.safeAreaLayoutGuide.bottomAnchor, constant: -28)
        ])
        spinner.startAnimating()
        window.addSubview(cover)
        loading = cover
    }

    private func finishLoadingIfReady() {
        guard entryReady && catalogReady else { return }
        loading?.removeFromSuperview()
        loading = nil
        if showRegistrationConfirmation {
            showRegistrationConfirmation = false
            presentEntryNotice("Registration successful")
        }
    }

    private func beginEntry(newCredentials: Bool = false,
                            authenticate: @escaping @MainActor () async throws -> ConfiguredBootstrapContinuation) async throws {
        guard let api, let portal, entryTask == nil else { throw CommunityError.unavailable }
        showLoading()
        let ticket = UUID()
        attempt = ticket
        let job = Task {
            let route = try await authenticate()
            try Task.checkCancellation()
            guard attempt == ticket, let member = api.memberID else { throw CancellationError() }
            let binding: String
            switch route {
            case .external(let origin, let appID):
                binding = [member.uuidString, origin.absoluteString, appID].joined(separator: "|")
            case .nativeSupabase, .standalone:
                binding = member.uuidString
            }
            sessionDefaults.set(member.uuidString, forKey: consentKey)
            sessionDefaults.set(api.agreements?.revision, forKey: revisionKey)
            sessionDefaults.set(false, forKey: signedOutKey)
            wallet.bind(member)
            do {
                try await portal.enter(route)
            } catch {
                try Task.checkCancellation()
                if newCredentials { throw CommunityError.registeredAccountNeedsSignIn }
                throw error
            }
            try Task.checkCancellation()
            guard attempt == ticket, api.memberID == member else { throw CancellationError() }
            entryReady = true
            finishLoadingIfReady()
            sessionDefaults.set(binding, forKey: completionKey)
        }
        entryTask = job
        defer { if attempt == ticket { entryTask = nil } }
        do {
            try await job.value
        } catch {
            guard attempt == ticket else { throw CancellationError() }
            if window?.rootViewController is UITabBarController {
                showWelcome(returning: api.client.auth.currentSession != nil)
                let title = newCredentials ? "Account ready" : "Sign-in could not finish"
                presentEntryNotice(title, message: "Tap the Sese logo to try again.")
                // The original form may have been removed while opening the community.
                throw CancellationError()
            } else {
                portal.stop()
                wallet.bind(nil)
                api.endExternalSession()
                loading?.removeFromSuperview()
                loading = nil
            }
            throw error
        }
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        cancelEntry()
        EntryConnection.shared.onNetworkChange = nil
    }

    private func showTabs() {
        guard let api, let memberID = api.memberID else { return }
        wallet.bind(memberID)
        let tabs = UITabBarController()
        tabs.delegate = self
        let feed = ShortsFeedPage(api: api)
        let generation = attempt
        feed.onInitialCatalog = { [weak self] in
            guard let self, attempt == generation else { return }
            catalogReady = true
            finishLoadingIfReady()
        }
        let pages: [(UIViewController, String, String)] = [
            (feed, "Shorts", "shorts"),
            (DistrictMapPage(memberID: memberID, wallet: wallet, api: api), "Districts", "districts"),
            (CatalogPage(.cosplay, api: api), "Cosplay", "cosplay"),
            (InboxPage(api: api), "Chats", "chats"),
            (ProfilePage(memberID: memberID, api: api, wallet: wallet) { [weak self] in self?.showWelcome() }, "Me", "profile")
        ]
        tabs.viewControllers = pages.map { page, title, icon in
            let navigation = navigation(page)
            let item = UITabBarItem(title: title, image: nil, selectedImage: nil)
            item.accessibilityLabel = title
            item.imageInsets = .zero
            navigation.tabBarItem = item
            Task { [weak item] in
                let image = await Artwork.image(icon)
                item?.image = image
                item?.selectedImage = image
            }
            return navigation
        }
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = Theme.ink
        appearance.shadowColor = Theme.line
        for layout in [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance] {
            layout.normal.titlePositionAdjustment = UIOffset(horizontal: 0, vertical: 2)
            layout.selected.titlePositionAdjustment = UIOffset(horizontal: 0, vertical: 2)
            layout.normal.titleTextAttributes = [.font: Theme.font(11, display: true), .foregroundColor: Theme.secondary]
            layout.selected.titleTextAttributes = [.font: Theme.font(11, display: true), .foregroundColor: Theme.mint]
        }
        tabs.tabBar.standardAppearance = appearance
        tabs.tabBar.scrollEdgeAppearance = appearance
        window?.rootViewController = tabs
        if let loading { window?.bringSubviewToFront(loading) }
        Task { await api.reconcileSafety() }
    }

    func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
        if tabBarController.selectedViewController !== viewController,
           let navigation = viewController as? UINavigationController,
           let shorts = navigation.viewControllers.first as? ShortsFeedPage {
            shorts.returnFromProfileIfNeeded()
        }
        return true
    }

    private func navigation(_ root: UIViewController) -> UINavigationController {
        let controller = UINavigationController(rootViewController: root)
        controller.setNavigationBarHidden(true, animated: false)
        return controller
    }
}
