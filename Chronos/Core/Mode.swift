import Foundation

/// How the app gets its data.
/// - `local`: "On this iPhone". A complete calendar stored on the device (LocalBackend). No account, no server.
/// - `sample`: "Explore with sample data". The full app (proposals, planner, insights, booking links) on built-in
///   demo data, read-only in effect. Nothing leaves the device.
/// - `server`: signed in to a Chronos server with a username and password (the owner's self-hosted hub).
enum AppMode: String, Sendable {
    case local, sample, server
}

/// The current mode, persisted in UserDefaults. Read from any thread (URLProtocol routing runs off the main actor).
enum Mode {
    private static let key = "app.mode"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var value: AppMode? = initial()

    private static func initial() -> AppMode? {
        let env = ProcessInfo.processInfo.environment
        if Config.demo {
            // UI tests: CHRONOS_SIGNED_OUT=1 starts on the welcome screen; CHRONOS_MODE picks local or sample.
            if env["CHRONOS_SIGNED_OUT"] == "1" { return nil }
            return AppMode(rawValue: env["CHRONOS_MODE"] ?? "") ?? .sample
        }
        return UserDefaults.standard.string(forKey: key).flatMap(AppMode.init(rawValue:))
    }

    static var current: AppMode? {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set {
            lock.lock(); value = newValue; lock.unlock()
            if Config.demo { return }
            if let newValue { UserDefaults.standard.set(newValue.rawValue, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
    }

    static var isLocal: Bool { current == .local }
    static var isSample: Bool { current == .sample }
    /// Server-only features (proposals from other apps, planner, insights, booking links, Google sync, webhooks).
    static var hasServerFeatures: Bool { current != .local }
}

/// Answers /ui-api requests inside the app when no server is involved: the local calendar (LocalBackend) or the
/// built-in sample data (DemoData). Registered on API's URLSession; claims a request only in those modes.
final class OfflineURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        guard request.url?.path.hasPrefix("/ui-api/") == true else { return false }
        switch Mode.current {
        case .local, .sample: return true
        case .server, nil: return Config.demo
        }
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let path = url.path
        let query = url.query ?? ""
        let method = request.httpMethod ?? "GET"
        let (status, body): (Int, Data)
        if Mode.current == .local {
            (status, body) = LocalBackend.shared.answer(method: method, path: path, query: query, body: OfflineURLProtocol.body(of: request))
        } else {
            (status, body) = DemoData.answer(method: method, path: path, query: query)
        }
        let res = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: res, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    /// URLSession hands a protocol the body as a stream, not `httpBody`.
    static func body(of request: URLRequest) -> Data? {
        if let b = request.httpBody { return b }
        guard let s = request.httpBodyStream else { return nil }
        s.open(); defer { s.close() }
        var out = Data()
        var buf = [UInt8](repeating: 0, count: 16_384)
        while s.hasBytesAvailable {
            let n = s.read(&buf, maxLength: buf.count)
            if n <= 0 { break }
            out.append(buf, count: n)
            if out.count > 1_000_000 { break }
        }
        return out
    }
}

/// Public pages (GitHub Pages of the app's public build repo).
enum Links {
    static let privacy = URL(string: "https://doc3321.github.io/chronos-ios/privacy.html")!
    static let support = URL(string: "https://doc3321.github.io/chronos-ios/support.html")!
}
