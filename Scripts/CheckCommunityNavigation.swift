import Foundation

@main
struct CheckCommunityNavigation {
    @MainActor static func main() {
        let pageURL = URL(string: "https://community.example/profile")!
        let providerURL = URL(string: "https://provider.example/checkout")!
        let community = CommunityWebOrigin(pageURL)!
        let provider = CommunityWebOrigin(providerURL)!
        var passed = 0
        func check(_ condition: Bool, _ description: String) {
            precondition(condition, description)
            passed += 1
        }

        var form = URLRequest(url: pageURL)
        form.httpMethod = "POST"
        form.httpBody = Data("field=value".utf8)
        check(community.popupDestination(form) == .community, "Same-origin popup preserves the POST")
        form.url = providerURL
        check(community.popupDestination(form) == .unsupported, "Cross-origin form cannot be replayed as a GET")
        check(community.popupDestination(URLRequest(url: URL(string: "about:blank")!)) == .empty, "Script can get a new empty window")
        check(community.popupDestination(URLRequest(url: providerURL)) == .safari(providerURL), "An external popup GET belongs to Safari")
        let insecure = URL(string: "http://provider.example/checkout")!
        check(community.popupDestination(URLRequest(url: insecure)) == .unsupported, "Unencrypted external destination is rejected")
        let credentials = URL(string: "https://alice:password@provider.example")!
        check(community.popupDestination(URLRequest(url: credentials)) == .unsupported, "Embedded URL credentials are rejected")

        for address in ["https://cashier.haipay.top/pay", "https://CASHIER.HAIPAY.TOP:443/"] {
            check(CommunityWebOrigin(URL(string: address))?.isUPICashier == true, "The provider's HTTPS cashier origin is recognized")
        }
        for address in ["http://cashier.haipay.top", "https://cashier.haipay.top:444/",
                        "https://cashier.haipay.top.example/", "https://cashier.haipay.top@other.example/"] {
            check(CommunityWebOrigin(URL(string: address))?.isUPICashier != true, "Only the exact cashier origin qualifies")
        }

        check(community.permitsEmbeddedPage(providerURL, document: community, committed: true, mainFrame: false), "HTTPS checkout and video iframe")
        check(!community.permitsEmbeddedPage(providerURL, document: community, committed: true, mainFrame: true), "A provider cannot replace the community document")
        check(!community.permitsEmbeddedPage(providerURL, document: provider, committed: true, mainFrame: false), "Unauthenticated document cannot embed a provider")
        check(!community.permitsEmbeddedPage(providerURL, document: community, committed: false, mainFrame: false), "Uncommitted document cannot embed a provider")
        check(!community.permitsEmbeddedPage(insecure, document: community, committed: true, mainFrame: false), "No HTTP provider frame")
        check(community.isLocalFrame(URL(string: "blob:https://community.example/image-id")), "Same-origin image preview")
        check(!community.isLocalFrame(URL(string: "blob:https://provider.example/image-id")), "External blob is outside the community origin")
        check(community.permitsCapture(visible: true, requesting: community, frame: community), "Visible trusted community can prompt for capture")
        check(!community.permitsCapture(visible: true, requesting: provider, frame: provider), "Provider frame cannot request native capture")
        check(!community.permitsCapture(visible: true, requesting: community, frame: provider), "Frame must match the requesting community")
        check(!community.permitsCapture(visible: false, requesting: community, frame: community), "Hidden or inactive document cannot capture")
        var interrupted = CommunityCaptureInterruption()
        let firstMute = interrupted.suspend(active: [.camera])
        check(Set(firstMute.keys) == [.camera], "Only a device that was active is muted by the scene")
        interrupted.didMute(.camera, request: firstMute[.camera]!)
        check(interrupted.takeResumable(muted: [.camera, .microphone], visible: true).isEmpty, "Await foreground route validation")
        interrupted.confirmForeground()
        check(interrupted.takeResumable(muted: [.camera, .microphone], visible: false).isEmpty, "Do not resume behind another document")
        check(interrupted.takeResumable(muted: [.camera, .microphone], visible: true) == [.camera], "Preserve a microphone the user had already muted")
        check(interrupted.takeResumable(muted: [.camera], visible: true).isEmpty, "An interruption resumes only once")

        let delayedMute = interrupted.suspend(active: [.camera, .microphone])
        interrupted.confirmForeground()
        check(interrupted.takeResumable(muted: [.camera, .microphone], visible: true).isEmpty, "Wait for WebKit to acknowledge the mute")
        _ = interrupted.suspend(active: [])
        interrupted.didMute(.microphone, request: delayedMute[.microphone]!)
        check(interrupted.takeResumable(muted: [.microphone], visible: true).isEmpty, "A second background invalidates the preceding confirmation")
        interrupted.confirmForeground()
        check(interrupted.takeResumable(muted: [.microphone], visible: true) == [.microphone], "An outstanding interruption survives a second background")
        interrupted.didMute(.camera, request: delayedMute[.camera]!)
        check(interrupted.takeResumable(muted: [], visible: true).isEmpty, "Do not restart an ended camera track")
        let obsolete = interrupted.suspend(active: [.camera])
        interrupted = CommunityCaptureInterruption()
        interrupted.confirmForeground()
        interrupted.didMute(.camera, request: obsolete[.camera]!)
        check(interrupted.takeResumable(muted: [.camera], visible: true).isEmpty, "Ignore mute callbacks after replacing the document")
        check(CommunityWebOrigin.telephoneURL(URL(string: "tel:+1-212-555-0100")!)?.absoluteString == "tel:+12125550100", "Normalize a telephone link")
        check(CommunityWebOrigin.telephoneURL(URL(string: "tel:%2A%2321%23")!) == nil, "Reject dialer control characters")
        let permissions = CommunityCapturePermissions()
        var access: [CommunityCapturePermissions.Device: CommunityCapturePermissions.Access] = [:]
        func advance(_ visibility: CommunityCapturePermissions.Visibility) -> CommunityCapturePermissions.Device? {
            permissions.nextPrompt(visibility: visibility) { access[$0] ?? .undetermined }
        }
        var combined: [Bool] = []
        var microphone: [Bool] = []
        permissions.enqueue([.camera, .microphone]) { combined.append($0) }
        permissions.enqueue([.microphone]) { microphone.append($0) }
        check(advance(.ready) == .camera && advance(.ready) == nil, "Present exactly one first-use camera prompt")
        access[.camera] = .authorized
        permissions.systemReplied(for: .camera, authorized: true)
        check(advance(.interrupted) == nil && combined.isEmpty, "A transient system alert preserves the original request")
        check(advance(.ready) == .microphone && advance(.ready) == nil, "Concurrent requests share the microphone prompt")
        access[.microphone] = .authorized
        permissions.systemReplied(for: .microphone, authorized: true)
        check(advance(.interrupted) == nil && microphone.isEmpty && combined.isEmpty, "Wait until the calling document is visible")
        check(advance(.ready) == nil && combined == [true] && microphone == [true], "Grant once after both system permissions")
        check(advance(.ready) == nil && combined.count == 1 && microphone.count == 1, "Repeated activation cannot resolve twice")
        access = [.camera: .denied]
        permissions.enqueue([.camera, .microphone]) { combined.append($0) }
        check(advance(.ready) == nil && combined.last == false, "Reject a denied camera without requesting the microphone")
        access = [:]
        permissions.enqueue([.microphone]) { microphone.append($0) }
        check(advance(.ready) == .microphone, "Start a new microphone request")
        permissions.enqueue([.microphone]) { microphone.append($0) }
        check(advance(.unavailable) == nil && microphone == [true, false, false], "Background or replacement denies all pending requests")
        permissions.systemReplied(for: .microphone, authorized: true)
        check(advance(.ready) == nil && microphone.count == 3, "A late OS reply cannot grant a closed document")
        permissions.enqueue([.camera]) { combined.append($0) }
        check(advance(.ready) == .camera, "Prompt for an undetermined camera")
        permissions.systemReplied(for: .camera, authorized: false)
        check(advance(.ready) == nil && combined == [true, false, false], "A refusal completes exactly once even if the device is unavailable")
        print("\(passed) community navigation and capture checks passed.")
    }
}
