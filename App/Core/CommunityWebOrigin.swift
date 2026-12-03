import Foundation

@MainActor
final class CommunityCapturePermissions {
    typealias Device = CommunityCaptureInterruption.Device
    enum Access { case authorized, denied, undetermined }
    enum Visibility { case ready, interrupted, unavailable }
    private struct Request {
        let devices: [Device]
        let complete: (Bool) -> Void
    }
    private var requests: [Request] = []
    private var prompting: Device?

    func enqueue(_ devices: [Device], completion: @escaping (Bool) -> Void) {
        requests.append(Request(devices: devices, complete: completion))
    }

    func nextPrompt(visibility: Visibility, access: (Device) -> Access) -> Device? {
        guard visibility != .unavailable else { cancel(); return nil }
        guard visibility == .ready else { return nil }
        while let first = requests.first {
            if first.devices.contains(where: { access($0) == .denied }) {
                requests.removeFirst().complete(false)
            } else if let missing = first.devices.first(where: { access($0) == .undetermined }) {
                guard prompting == nil else { return nil }
                prompting = missing
                return missing
            } else {
                requests.removeFirst().complete(true)
            }
        }
        return nil
    }

    func systemReplied(for device: Device, authorized: Bool) {
        guard prompting == device else { return }
        prompting = nil
        if !authorized {
            let denied = requests.filter { $0.devices.contains(device) }
            requests.removeAll { $0.devices.contains(device) }
            denied.forEach { $0.complete(false) }
        }
    }

    func cancel() {
        let cancelled = requests
        requests.removeAll()
        cancelled.forEach { $0.complete(false) }
    }
}

/// Tracks only the devices this document muted when its scene entered the background.
struct CommunityCaptureInterruption {
    enum Device { case camera, microphone }
    private var awaitingMute: [Device: UUID] = [:]
    private var mutedByScene: Set<Device> = []
    private var foregroundConfirmed = false

    mutating func suspend(active: Set<Device>) -> [Device: UUID] {
        foregroundConfirmed = false
        var requests: [Device: UUID] = [:]
        for device in active where awaitingMute[device] == nil {
            let request = UUID()
            awaitingMute[device] = request
            mutedByScene.remove(device)
            requests[device] = request
        }
        return requests
    }

    mutating func didMute(_ device: Device, request: UUID) {
        guard awaitingMute[device] == request else { return }
        awaitingMute.removeValue(forKey: device)
        mutedByScene.insert(device)
    }

    mutating func confirmForeground() { foregroundConfirmed = true }

    mutating func takeResumable(muted: Set<Device>, visible: Bool) -> Set<Device> {
        guard visible, foregroundConfirmed else { return [] }
        defer { mutedByScene.removeAll() }
        return mutedByScene.intersection(muted)
    }
}

struct CommunityWebOrigin: Equatable {
    let host: String
    let port: Int

    init?(_ url: URL?) {
        guard let url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil else { return nil }
        self.init(scheme: parts.scheme, host: parts.encodedHost, port: parts.port ?? 443)
    }

    init?(scheme: String?, host: String?, port: Int) {
        guard scheme?.lowercased() == "https", let host, !host.isEmpty, (1...65535).contains(port) else { return nil }
        self.host = host.lowercased()
        self.port = port
    }

    var display: String { "https://" + host + (port == 443 ? "" : ":\(port)") }
    var isUPICashier: Bool { host == "cashier.haipay.top" && port == 443 }

    func permitsCapture(visible: Bool, requesting: CommunityWebOrigin?, frame: CommunityWebOrigin?) -> Bool {
        visible && requesting == self && frame == self
    }

    func permitsEmbeddedPage(_ url: URL?, document: CommunityWebOrigin?, committed: Bool, mainFrame: Bool) -> Bool {
        !mainFrame && committed && document == self && CommunityWebOrigin(url) != nil
    }

    enum PopupDestination: Equatable {
        case community, empty, safari(URL), unsupported
    }

    func popupDestination(_ request: URLRequest) -> PopupDestination {
        guard let url = request.url else { return .unsupported }
        if url.absoluteString == "about:blank" { return .empty }
        guard let destination = CommunityWebOrigin(url) else { return .unsupported }
        if destination == self { return .community }
        guard request.httpMethod == "GET", request.httpBody == nil, request.httpBodyStream == nil else { return .unsupported }
        return .safari(url)
    }

    func isLocalFrame(_ url: URL?) -> Bool {
        guard let url else { return false }
        if ["about:blank", "about:srcdoc"].contains(url.absoluteString) { return true }
        guard url.scheme?.lowercased() == "blob" else { return false }
        return CommunityWebOrigin(URL(string: String(url.absoluteString.dropFirst(5)))) == self
    }

    static func telephoneURL(_ url: URL) -> URL? {
        guard url.scheme?.lowercased() == "tel", let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.host == nil, parts.query == nil, parts.fragment == nil else { return nil }
        let number = parts.path.filter { !" ()-.".contains($0) }
        guard number.range(of: #"^\+?[0-9]{1,15}$"#, options: .regularExpression) != nil else { return nil }
        return URL(string: "tel:" + number)
    }
}
