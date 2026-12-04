import UIKit

final class EntryBackdrop: UIImageView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.ink
        image = Artwork.dialogSkyline
        contentMode = .scaleAspectFill
        clipsToBounds = true
        isAccessibilityElement = false
        accessibilityIgnoresInvertColors = true
        Task { [weak self] in
            if let city = await Artwork.image("background") { self?.image = city }
        }
    }

    required init?(coder: NSCoder) { nil }
}

@MainActor
private let entryAppName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Sese"

@MainActor
func entryBrand(logoSize: CGFloat, nameSize: CGFloat) -> UIStackView {
    let logo = UIImageView(image: UIImage(named: "EntryLogo"))
    logo.contentMode = .scaleAspectFit
    logo.clipsToBounds = true
    logo.layer.cornerCurve = .continuous
    logo.layer.cornerRadius = logoSize * 0.22
    logo.isAccessibilityElement = false
    logo.accessibilityIgnoresInvertColors = true
    let name = Theme.label(entryAppName, size: nameSize, display: true)
    name.textAlignment = .center
    name.accessibilityTraits.insert(.header)
    name.layer.shadowColor = Theme.ink.cgColor
    name.layer.shadowRadius = 4
    name.layer.shadowOpacity = 0.85
    name.layer.shadowOffset = CGSize(width: 0, height: 1)
    let brand = Theme.stack([logo, name], spacing: 8)
    brand.alignment = .center
    NSLayoutConstraint.activate([
        logo.widthAnchor.constraint(equalToConstant: logoSize),
        logo.heightAnchor.constraint(equalTo: logo.widthAnchor)
    ])
    return brand
}

final class EntryBrandView: UIView {
    private let badge = UIButton(type: .custom)

    override init(frame: CGRect) {
        super.init(frame: frame)
        let background = EntryBackdrop(frame: bounds)
        background.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(background)
        let mark = entryBrand(logoSize: 104, nameSize: 36)
        mark.isUserInteractionEnabled = false
        mark.translatesAutoresizingMaskIntoConstraints = false
        badge.addSubview(mark)
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.isAccessibilityElement = true
        badge.accessibilityLabel = entryAppName
        badge.accessibilityTraits = .header
        badge.isUserInteractionEnabled = false
        addSubview(badge)
        NSLayoutConstraint.activate([
            badge.centerXAnchor.constraint(equalTo: safeAreaLayoutGuide.centerXAnchor),
            badge.centerYAnchor.constraint(equalTo: safeAreaLayoutGuide.centerYAnchor),
            badge.widthAnchor.constraint(lessThanOrEqualTo: safeAreaLayoutGuide.widthAnchor, constant: -48),
            mark.leadingAnchor.constraint(equalTo: badge.leadingAnchor, constant: 22),
            mark.trailingAnchor.constraint(equalTo: badge.trailingAnchor, constant: -22),
            mark.topAnchor.constraint(equalTo: badge.topAnchor, constant: 20),
            mark.bottomAnchor.constraint(equalTo: badge.bottomAnchor, constant: -16)
        ])
    }

    required init?(coder: NSCoder) { nil }

    fileprivate func enableEntry(returning: Bool, action: @escaping () -> Void) {
        badge.isUserInteractionEnabled = true
        badge.accessibilityIdentifier = "entry.continue"
#if DEBUG && targetEnvironment(simulator) && SESE_LIVE_AUTH_ACCEPTANCE
        if AcceptanceStorage.scope != nil { badge.accessibilityValue = "Live QA storage isolated" }
#endif
        badge.accessibilityLabel = returning ? "\(entryAppName), Continue" : "\(entryAppName), Log in"
        badge.accessibilityTraits = .button
        badge.configurationUpdateHandler = { button in
            button.alpha = button.isHighlighted ? 0.72 : 1
        }
        badge.addAction(UIAction { _ in action() }, for: .touchUpInside)
    }
}

final class EntryWelcomePage: UIViewController {
    private let returning: Bool
    private let enter: () -> Void
    private let openSignIn: () -> Void
    private let switchAccount: () -> Void

    init(returning: Bool, enter: @escaping () -> Void, openSignIn: @escaping () -> Void, switchAccount: @escaping () -> Void) {
        self.returning = returning
        self.enter = enter
        self.openSignIn = openSignIn
        self.switchAccount = switchAccount
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let brand = EntryBrandView(frame: .zero)
        brand.enableEntry(returning: returning, action: enter)
        view = brand
        let safe = brand.safeAreaLayoutGuide
        let welcome = Theme.button("Welcome to Sese", accent: true, action: openSignIn)
        welcome.configuration?.cornerStyle = .capsule
        welcome.accessibilityIdentifier = "entry.welcomeToSese"
        welcome.translatesAutoresizingMaskIntoConstraints = false
        brand.addSubview(welcome)
        let width = welcome.widthAnchor.constraint(equalToConstant: 320)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            welcome.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            welcome.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, constant: -48),
            width,
            welcome.heightAnchor.constraint(greaterThanOrEqualToConstant: 52),
            welcome.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -32)
        ])
        guard returning else { return }
        let change = Theme.bundledIcon("profile", label: "Switch account", action: switchAccount)
        change.accessibilityIdentifier = "entry.switchAccount"
        change.translatesAutoresizingMaskIntoConstraints = false
        brand.addSubview(change)
        NSLayoutConstraint.activate([
            change.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            change.topAnchor.constraint(equalTo: safe.topAnchor, constant: 8)
        ])
    }
}
