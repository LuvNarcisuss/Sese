import PDFKit
import UIKit

final class EntryPage: UIViewController, UITextFieldDelegate {
    enum Mode { case signIn, renewConsent, unavailable }
    enum Action { case signIn, register, renewConsent }

    private let mode: Mode
    private let api: CommunityAPI?
    private let entered: (String, String, Action) async throws -> Void
    private var action: Action
    private var working = false
    private let scroll = ContentScrollView()
    private let form = Theme.stack(spacing: 10)
    private let email = Theme.field("Email address")
    private let password = Theme.field("Password")
    private let confirmation = Theme.field("Confirm password")
    private let consent = UIButton(type: .custom)
    private let agreementLinks = Theme.stack(spacing: 4, axis: .horizontal)
    private lazy var submit = Theme.button("Sign in", accent: true) { [weak self] in self?.validate() }
    private lazy var toggle = Theme.button("Sign up") { [weak self] in
        guard let self else { return }
        select(action == .signIn ? .register : .signIn)
    }
    private weak var editingAlertPassword: UITextField?

    init(mode: Mode, api: CommunityAPI?, entered: @escaping (String, String, Action) async throws -> Void) {
        self.mode = mode
        self.api = api
        self.entered = entered
        action = mode == .renewConsent ? .renewConsent : .signIn
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        let backdrop = EntryBackdrop(frame: view.bounds)
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(backdrop)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.keyboardDismissMode = .interactive
        view.addSubview(scroll)

        let brand = entryBrand(logoSize: 76, nameSize: 32)
        brand.isUserInteractionEnabled = true
        brand.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard)))
        let content = Theme.stack([brand], spacing: 24)
        content.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(content)
        if mode == .unavailable {
            let status = Theme.label(CommunityError.configuration.localizedDescription)
            status.textAlignment = .center
            content.addArrangedSubview(status)
        } else {
            configureForm()
            let card = Theme.card([form])
            card.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 18, leading: 16, bottom: 16, trailing: 16)
            content.addArrangedSubview(card)
        }

        let safe = view.safeAreaLayoutGuide
        let frame = scroll.frameLayoutGuide
        let guide = scroll.contentLayoutGuide
        let preferredHeight = guide.heightAnchor.constraint(equalTo: frame.heightAnchor)
        preferredHeight.priority = .defaultLow
        let preferredWidth = content.widthAnchor.constraint(equalTo: frame.widthAnchor, constant: -32)
        preferredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            guide.widthAnchor.constraint(equalTo: frame.widthAnchor),
            guide.heightAnchor.constraint(greaterThanOrEqualTo: frame.heightAnchor), preferredHeight,
            content.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            content.centerYAnchor.constraint(equalTo: guide.centerYAnchor),
            content.widthAnchor.constraint(lessThanOrEqualTo: frame.widthAnchor, constant: -32),
            content.widthAnchor.constraint(lessThanOrEqualToConstant: 440), preferredWidth,
            content.topAnchor.constraint(greaterThanOrEqualTo: guide.topAnchor, constant: 12),
            content.bottomAnchor.constraint(lessThanOrEqualTo: guide.bottomAnchor, constant: -12)
        ])
        if mode == .unavailable {
            scroll.topAnchor.constraint(equalTo: safe.topAnchor).isActive = true
        } else {
            let back = Theme.bundledIcon("back", label: "Back") { [weak self] in
                self?.navigationController?.popViewController(animated: true)
            }
            back.accessibilityIdentifier = "entry.back"
            back.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(back)
            NSLayoutConstraint.activate([
                back.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
                back.topAnchor.constraint(equalTo: safe.topAnchor, constant: 4),
                scroll.topAnchor.constraint(equalTo: back.bottomAnchor)
            ])
        }
        NotificationCenter.default.addObserver(self, selector: #selector(revealActiveField),
                                               name: UIResponder.keyboardDidShowNotification, object: nil)
    }

    private func configureForm() {
        for (field, id) in [(email, "email"), (password, "password"), (confirmation, "confirmPassword")] {
            field.accessibilityIdentifier = "entry." + id
            field.adjustsFontForContentSizeCategory = true
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
            field.spellCheckingType = .no
            field.delegate = self
            field.heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
            form.addArrangedSubview(field)
        }
        email.keyboardType = .emailAddress
        email.textContentType = .username
        email.returnKeyType = .next
        password.isSecureTextEntry = true
        password.clearsOnBeginEditing = false
        confirmation.isSecureTextEntry = true
        confirmation.clearsOnBeginEditing = false
        confirmation.textContentType = .newPassword
        confirmation.returnKeyType = .done
        form.addArrangedSubview(makeConsentRow())
        submit.heightAnchor.constraint(greaterThanOrEqualToConstant: 50).isActive = true
        form.addArrangedSubview(submit)
        form.addArrangedSubview(toggle)
        toggle.accessibilityIdentifier = "entry.toggleMode"
        refreshForm()
    }

    private func select(_ next: Action, keepingPassword: Bool = false) {
        dismissKeyboard()
        action = next
        if !keepingPassword { password.text = "" }
        confirmation.text = ""
        refreshForm()
    }

    private func refreshForm() {
        let creating = action == .register
        email.isHidden = action == .renewConsent
        password.isHidden = email.isHidden
        confirmation.isHidden = !creating
        password.textContentType = creating ? .newPassword : .password
        password.returnKeyType = creating ? .next : .done
        toggle.isHidden = action == .renewConsent
        updateAccountPrompt()
        switch action {
        case .signIn:
            setTitle("Sign in", on: submit)
            submit.accessibilityIdentifier = "entry.signIn"
#if DEBUG && targetEnvironment(simulator) && SESE_SAFETY_ACCEPTANCE
            if ModerationAcceptanceFixture.shared != nil { submit.accessibilityIdentifier = "entry.moderationAcceptance" }
#endif
        case .register:
            setTitle("Sign up", on: submit)
            submit.accessibilityIdentifier = "entry.signUp"
        case .renewConsent:
            setTitle("Continue", on: submit)
            submit.accessibilityIdentifier = "entry.renewConsent"
        }
    }

    private func canOfferRegistration() -> Bool {
        guard api?.legacyAccountAvailability == .unreadable else { return true }
        showLegacyReadError()
        return false
    }

    private func showLegacyReadError() {
        notice("Previous account unavailable", CommunityError.legacyCredentialUnavailable.localizedDescription)
    }

    private func updateAccountPrompt() {
        let question = action == .signIn ? "Don’t have an account?" : "Have an account?"
        let actionTitle = action == .signIn ? "Sign up" : "Sign in"
        var prompt = AttributedString(question + " ")
        prompt.font = Theme.font(16)
        prompt.foregroundColor = Theme.secondary
        var link = AttributedString(actionTitle)
        link.font = Theme.font(16, display: true)
        link.foregroundColor = Theme.mint
        link.underlineStyle = .single
        toggle.configuration?.attributedTitle = prompt + link
        toggle.configuration?.titleAlignment = .center
        toggle.accessibilityLabel = question + " " + actionTitle
    }

    private func setTitle(_ title: String, on button: UIButton) {
        var attributes = AttributeContainer()
        attributes.font = Theme.font(17, display: true)
        button.configuration?.attributedTitle = AttributedString(title, attributes: attributes)
    }

    private func makeConsentRow() -> UIStackView {
        consent.accessibilityIdentifier = "entry.consent"
        consent.accessibilityLabel = "Accept the Terms of Service and Privacy Policy"
        consent.accessibilityValue = "Unchecked"
        consent.setImage(Artwork.iconImage("consent-unchecked"), for: .normal)
        consent.setImage(Artwork.iconImage("consent-checked"), for: .selected)
        consent.widthAnchor.constraint(equalToConstant: Theme.iconTouchSize).isActive = true
        consent.heightAnchor.constraint(equalToConstant: Theme.iconTouchSize).isActive = true
        consent.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            consent.isSelected.toggle()
            consent.accessibilityValue = consent.isSelected ? "Checked" : "Unchecked"
        }, for: .touchUpInside)
        let footnote = Theme.font(13, textStyle: .footnote)
        for (prefix, kind) in [("I accept the ", AgreementKind.terms), ("and ", .privacy)] {
            let button = UIButton(type: .system)
            button.titleLabel?.numberOfLines = 0
            button.titleLabel?.lineBreakMode = .byWordWrapping
            button.contentHorizontalAlignment = .leading
            button.accessibilityLabel = kind.title
            button.accessibilityTraits = .link
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                dismissKeyboard()
                AgreementPage(kind: kind, agreement: api?.agreements?.document(kind)).open(from: self)
            }, for: .touchUpInside)
            let title = NSMutableAttributedString(string: prefix, attributes: [
                .font: footnote, .foregroundColor: Theme.secondary
            ])
            title.append(NSAttributedString(string: kind.title, attributes: [
                .font: footnote, .foregroundColor: Theme.mint,
                .underlineStyle: NSUnderlineStyle.single.rawValue
            ]))
            button.setAttributedTitle(title, for: .normal)
            button.titleLabel?.adjustsFontForContentSizeCategory = true
            agreementLinks.addArrangedSubview(button)
        }
        let trailingSpace = UIView()
        trailingSpace.setContentHuggingPriority(.defaultLow, for: .horizontal)
        agreementLinks.setContentHuggingPriority(.required, for: .horizontal)
        let row = Theme.stack([consent, agreementLinks, trailingSpace], spacing: 0, axis: .horizontal)
        row.setCustomSpacing(8, after: consent)
        row.alignment = .center
        return row
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let availableWidth = form.bounds.width - Theme.iconTouchSize - 8
        guard availableWidth > 0 else { return }
        let naturalWidth = agreementLinks.arrangedSubviews.reduce(CGFloat(4)) {
            $0 + ceil($1.intrinsicContentSize.width)
        }
        let axis: NSLayoutConstraint.Axis = naturalWidth <= availableWidth ? .horizontal : .vertical
        if agreementLinks.axis != axis {
            agreementLinks.axis = axis
            agreementLinks.alignment = axis == .horizontal ? .center : .leading
            agreementLinks.spacing = axis == .horizontal ? 4 : 0
        }
    }

    @objc private func dismissKeyboard() { view.endEditing(true) }

    @objc private func revealActiveField() {
        guard let field = [email, password, confirmation].first(where: { $0.isFirstResponder }) else { return }
        scroll.scrollRectToVisible(field.convert(field.bounds, to: scroll).insetBy(dx: 0, dy: -12), animated: false)
    }

    func textFieldDidBeginEditing(_ textField: UITextField) {
        revealActiveField()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField === editingAlertPassword, let alert = presentedViewController as? UIAlertController {
            alert.textFields?.last?.becomeFirstResponder()
        } else if textField == email { password.becomeFirstResponder() }
        else if textField == password, !confirmation.isHidden { confirmation.becomeFirstResponder() }
        else { textField.resignFirstResponder() }
        return false
    }

    private func validate() {
        guard !working else { return }
        dismissKeyboard()
        let address = (email.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let secret = password.text ?? ""
        if action != .renewConsent {
            guard address.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil else {
                notice("Check your email", "Enter a valid email address.")
                return
            }
            guard !secret.isEmpty else { notice("Enter a password"); return }
            if action != .signIn, let issue = passwordIssue(secret, confirmation.text ?? "") { notice(issue); return }
        }
        guard consent.isSelected else {
            notice("Agreement required", "Accept the Terms of Service and Privacy Policy to continue.")
            return
        }
        guard api?.agreements != nil else { notice("Agreements unavailable", CommunityError.agreements.localizedDescription); return }
        authenticate(address, secret, action)
    }

    private func passwordIssue(_ secret: String, _ repeated: String) -> String? {
        if let issue = CommunityAPI.newPasswordIssue(secret) { return issue }
        if secret != repeated { return "Passwords do not match" }
        return nil
    }

    private func authenticate(_ address: String, _ secret: String, _ requested: Action) {
        guard !working else { return }
        working = true
        form.isUserInteractionEnabled = false
        submit.configuration?.showsActivityIndicator = true
        Task {
            defer {
                working = false
                form.isUserInteractionEnabled = true
                submit.configuration?.showsActivityIndicator = false
            }
            do {
                try await entered(address, secret, requested)
            } catch is CancellationError {
                return
            } catch CommunityError.registrationAvailable where requested == .signIn {
                if canOfferRegistration() { offerRegistration(address, password: secret) }
            } catch CommunityError.legacyCredentialUnavailable {
                showLegacyReadError()
            } catch CommunityError.registeredAccountNeedsSignIn {
                email.text = address
                select(.signIn, keepingPassword: true)
                password.text = secret
                notice("Account created", "Sign in to finish opening Sese.")
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? "Check your connection and try again."
                notice("Could not continue", message)
            }
        }
    }

    private func offerRegistration(_ address: String, password: String) {
        let alert = UIAlertController(title: "Sign up with this email?", message: address, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Sign up", style: .default) { [weak self] _ in
            self?.confirmRegistration(address, password: password)
        })
        show(alert)
    }

    private func confirmRegistration(_ address: String, password: String) {
        let alert = UIAlertController(title: "Confirm your password", message: address, preferredStyle: .alert)
        for (index, input) in [("Password", password), ("Confirm password", "")].enumerated() {
            alert.addTextField { field in
                field.placeholder = input.0
                field.accessibilityLabel = input.0
                field.isSecureTextEntry = true
                field.textContentType = .newPassword
                field.autocapitalizationType = .none
                field.autocorrectionType = .no
                field.clearsOnBeginEditing = false
                field.returnKeyType = index == 0 ? .next : .done
                field.text = input.1
            }
        }
        editingAlertPassword = alert.textFields?.first
        editingAlertPassword?.delegate = self
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Confirm", style: .default) { [weak self, weak alert] _ in
            guard let self, let fields = alert?.textFields else { return }
            let secret = fields[0].text ?? ""
            if let issue = passwordIssue(secret, fields[1].text ?? "") {
                notice(issue) { [weak self] in self?.confirmRegistration(address, password: secret) }
            } else {
                authenticate(address, secret, .register)
            }
        })
        show(alert)
    }

    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        // Apply the selected edit without UIKit replacing the entire secure field after a focus change.
        let creating = action == .register
        let editsNewPassword = creating && (textField === password || textField === confirmation)
        guard textField === editingAlertPassword || editsNewPassword else { return true }
        let original = (textField.text ?? "") as NSString
        guard NSMaxRange(range) <= original.length else { return false }
        textField.text = original.replacingCharacters(in: range, with: string)
        if let caret = textField.position(from: textField.beginningOfDocument, offset: range.location + (string as NSString).length) {
            textField.selectedTextRange = textField.textRange(from: caret, to: caret)
        }
        textField.sendActions(for: .editingChanged)
        return false
    }

    private func notice(_ title: String, _ message: String? = nil, onDismiss: (() -> Void)? = nil) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in onDismiss?() })
        show(alert)
    }

    private func show(_ alert: UIAlertController) {
        DispatchQueue.main.async { [weak self] in
            guard let self, viewIfLoaded?.window != nil else { return }
            let presentAlert: () -> Void = { [weak self] in self?.present(alert, animated: true) }
            if let previous = presentedViewController as? UIAlertController {
                if previous.isBeingDismissed, let transition = previous.transitionCoordinator,
                   transition.animate(alongsideTransition: nil, completion: { _ in presentAlert() }) { return }
                previous.dismiss(animated: false) { presentAlert() }
            } else if presentedViewController == nil {
                presentAlert()
            }
        }
    }
}

final class AgreementPage: UIViewController {
    private let kind: AgreementKind
    private let agreement: AgreementDocument?

    init(kind: AgreementKind, agreement: AgreementDocument?) {
        self.kind = kind
        self.agreement = agreement
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { return nil }

    func open(from presenter: UIViewController) {
        guard presenter.presentedViewController == nil else { return }
        if kind == .privacy {
            modalPresentationStyle = .pageSheet
            sheetPresentationController?.detents = [.medium(), .large()]
            sheetPresentationController?.prefersGrabberVisible = true
            presenter.present(self, animated: true)
        } else {
            presenter.navigationController?.pushViewController(self, animated: true)
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.ink
        let title = Theme.label(kind.title, size: 27, display: true)
        let back = Theme.icon("back", label: kind == .privacy ? "Close" : "Back") { [weak self] in
            guard let self else { return }
            if presentingViewController != nil { dismiss(animated: true) }
            else { navigationController?.popViewController(animated: true) }
        }
        let header = Theme.stack([back, title], axis: .horizontal)
        header.alignment = .center
        let pdf = PDFView()
        pdf.backgroundColor = Theme.panel
        pdf.autoScales = true
        let data = agreement?.data ?? kind.bundledData()
        pdf.document = data.flatMap { PDFDocument(data: $0) }
        let status = Theme.label(pdf.document == nil ? "This document is unavailable." : "", color: Theme.secondary)
        status.isHidden = pdf.document != nil
        let stack = Theme.stack([header, status, pdf])
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: safe.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -12)
        ])
        if let agreement {
            Task {
                guard let data = await agreement.publishedData(), let document = PDFDocument(data: data) else { return }
                pdf.document = document
                status.isHidden = true
            }
        }
    }
}
