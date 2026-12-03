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
    private var loading: EntryLoadingView?
    private var entryTask: Task<Void, Error>?
    private let consentKey = ExternalOrderConsent.accountKey
    private var sessionDefaults: UserDefaults {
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

            if let stored = api.client.auth.currentSession?.user.id,
               sessionDefaults.string(forKey: consentKey) == stored.uuidString {
                restore()
            } else {
                showWelcome()
            }
        } catch {
            window.rootViewController = EntryPage(mode: .unavailable, api: nil) {}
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
        loading?.removeFromSuperview()
        loading = nil
        entryTask?.cancel()
        entryTask = nil
        portal?.stop()
        wallet.bind(nil)
    }

    private func showWelcome(errorMessage: String? = nil) {
        guard let api, let window else { return }
        let welcome = EntryPage(mode: .welcome, api: api) { [weak self] in
            guard let self else { throw CancellationError() }
            try await self.beginEntry(cold: false)
        }
        if let errorMessage { welcome.showEntryError(errorMessage) }
        // Prepare the destination underneath the community window before releasing it.
        UIView.performWithoutAnimation {
            window.rootViewController = navigation(welcome)
            window.layoutIfNeeded()
            welcome.view.layoutIfNeeded()
            cancelEntry()
        }
        sessionDefaults.removeObject(forKey: consentKey)
        sessionDefaults.removeObject(forKey: completionKey)
#if DEBUG && targetEnvironment(simulator) && SESE_SAFETY_ACCEPTANCE
        if ModerationAcceptanceFixture.shared == nil { EntrySnapshot.clear() }
#else
        EntrySnapshot.clear()
#endif
        api.endExternalSession()
    }

    private func leaveSession() {
        showWelcome()
        api?.beginSignOut()
    }

    private func showLoading() {
        guard let window, loading == nil else { return }
        entryReady = false
        catalogReady = false
        let cover = EntryLoadingView(frame: window.bounds)
        window.addSubview(cover)
        loading = cover
    }

    private func finishLoadingIfReady() {
        guard entryReady && catalogReady else { return }
        loading?.removeFromSuperview()
        loading = nil
    }

    private func restore(renew: Bool = false) {
        let gate = EntryRestorePage()
        gate.retry = { [weak self] in self?.restore(renew: true) }
        gate.back = { [weak self] in self?.showWelcome() }
        window?.rootViewController = gate
        showLoading()
        Task { [weak self] in
            guard let self, window?.rootViewController === gate else { return }
            do { try await beginEntry(cold: true, renew: renew) }
            catch is CancellationError { return }
            catch {
                guard window?.rootViewController === gate else { return }
                gate.showError()
            }
        }
    }

    private func beginEntry(cold: Bool, renew: Bool = false) async throws {
        guard let api, let portal, entryTask == nil else { throw CommunityError.unavailable }
        showLoading()
        let ticket = UUID()
        attempt = ticket
        let job = Task {
            let route = try await api.signIn(restoring: cold && !renew)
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
            wallet.bind(member)
            try await portal.enter(route)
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
            if !cold, window?.rootViewController is UITabBarController {
                showWelcome(errorMessage: (error as? CommunityError)?.errorDescription ?? "Sign-in could not finish. Please try again.")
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

private final class EntryRestorePage: UIViewController {
    var retry: (() -> Void)?
    var back: (() -> Void)?
    private let spinner = UIActivityIndicatorView(style: .large)
    private let status = Theme.label("Signing in…", size: 18)
    private lazy var again = Theme.button("Try again", accent: true) { [weak self] in self?.retry?() }
    private lazy var exitButton = Theme.button("Back to sign in") { [weak self] in self?.back?() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.ink
        spinner.color = Theme.mint
        spinner.startAnimating()
        again.isHidden = true
        exitButton.isHidden = true
        status.textAlignment = .center
        let stack = Theme.stack([spinner, status, again, exitButton], spacing: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -28),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    func showError() {
        loadViewIfNeeded()
        spinner.stopAnimating()
        status.text = "Sese could not finish signing in."
        again.isHidden = false
        exitButton.isHidden = false
    }
}

private final class EntryLoadingView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "entry.loading"
        isAccessibilityElement = true
        accessibilityLabel = "Loading community"
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backgroundColor = Theme.ink
        let bars = UIStackView()
        bars.axis = .vertical
        bars.spacing = 18
        bars.alignment = .leading
        bars.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bars)
        NSLayoutConstraint.activate([
            bars.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 24),
            bars.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -24),
            bars.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -56)
        ])
        for (width, height) in [(0.45, 22.0), (0.88, 14.0), (0.68, 14.0)] {
            let bar = UIView()
            bar.layer.cornerRadius = CGFloat(height / 2)
            bar.backgroundColor = Theme.panel
            bars.addArrangedSubview(bar)
            bar.widthAnchor.constraint(equalTo: bars.widthAnchor, multiplier: CGFloat(width)).isActive = true
            bar.heightAnchor.constraint(equalToConstant: CGFloat(height)).isActive = true
        }
        if !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.85, delay: 0, options: [.autoreverse, .repeat, .allowUserInteraction]) { bars.alpha = 0.45 }
        }
    }
    required init?(coder: NSCoder) { nil }
}
