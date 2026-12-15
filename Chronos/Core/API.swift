import Foundation
import Security

/// Where Chronos lives (Info.plist ChronosBaseURL, from the CHRONOS_HOST build setting) and whether the app
/// runs on demo data (UI tests / screenshots). The host is never hard-coded in source.
enum Config {
    static var baseURL: URL {
        if let saved = UserDefaults.standard.string(forKey: "serverURL"), let u = URL(string: saved), u.host != nil { return u }
        if let s = Bundle.main.object(forInfoDictionaryKey: "ChronosBaseURL") as? String,
           let u = URL(string: s), let h = u.host, !h.isEmpty, !h.contains("$") { return u }
        return URL(string: "https://chronos.invalid")!
    }
    static var hasServer: Bool { demo || baseURL.host != "chronos.invalid" }

    /// Lets the owner point a build without CHRONOS_HOST at the server (https only).
    @discardableResult
    static func setServer(_ raw: String) -> Bool {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { UserDefaults.standard.removeObject(forKey: "serverURL"); return true }
        if !s.contains("://") { s = "https://" + s }
        guard let u = URL(string: s), u.scheme == "https", let h = u.host, h.contains(".") else { return false }
        UserDefaults.standard.set("https://" + h + (u.port.map { ":\($0)" } ?? ""), forKey: "serverURL")
        return true
    }

    /// The web origin as a browser would send it. The server's CSRF check compares Origin to Host.
    static var origin: String {
        let u = baseURL
        return "\(u.scheme ?? "https")://\(u.host ?? "")" + (u.port.map { ":\($0)" } ?? "")
    }

    static let demo = ProcessInfo.processInfo.arguments.contains("-demo")
}

/// The session cookie (`chronos_session`). "Remember me" keeps it in the keychain (this device only);
/// otherwise it lives only in memory until the app is closed.
final class SessionVault: @unchecked Sendable {
    static let shared = SessionVault()
    private let lock = NSLock()
    private var memory: String?
    private let service = "com.doc3321.chronos.session"
    private let account = "chronos_session"

    private init() { memory = readKeychain() }

    var token: String? { lock.lock(); defer { lock.unlock() }; return memory }
    var hasSession: Bool { token != nil }
    var remembered: Bool { readKeychain() != nil }

    func store(_ token: String, remember: Bool) {
        lock.lock(); memory = token; lock.unlock()
        if remember { writeKeychain(token) } else { deleteKeychain() }
    }

    /// The server renewed the cookie (remembered sessions are re-issued when they get old).
    func renew(_ token: String) {
        lock.lock(); memory = token; lock.unlock()
        if readKeychain() != nil { writeKeychain(token) }
    }

    func clear() {
        lock.lock(); memory = nil; lock.unlock()
        deleteKeychain()
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    private func readKeychain() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    private func writeKeychain(_ token: String) {
        let data = Data(token.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    private func deleteKeychain() { SecItemDelete(query as CFDictionary) }
}

struct APIError: LocalizedError, Sendable {
    let status: Int
    let message: String
    var errorDescription: String? { message }
    var isUnauthorized: Bool { status == 401 }
}

extension Notification.Name {
    /// Posted when the server says the session is gone; the app shows the sign-in screen.
    static let chronosSignedOut = Notification.Name("chronos.signedOut")
}

/// JSON over HTTPS to the web's /ui-api (the same endpoints the Midnight web app uses), authenticated with
/// the owner's session cookie. Cookies are handled by hand so the token can live in the keychain.
/// On this iPhone and with sample data every request is answered in-process, so nothing touches a server.
final class API: Sendable {
    static let shared = API()
    let session: URLSession

    static let decoder = JSONDecoder()
    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.withoutEscapingSlashes]
        return e
    }()

    private init() {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.timeoutIntervalForRequest = 30
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        // On this iPhone / sample data / UI tests: answered in-process (OfflineURLProtocol decides per request).
        c.protocolClasses = [OfflineURLProtocol.self]
        session = URLSession(configuration: c)
    }

    func url(_ path: String) -> URL { URL(string: path, relativeTo: Config.baseURL)!.absoluteURL }

    func request(_ method: String, _ path: String, json: Data? = nil) -> URLRequest {
        var r = URLRequest(url: url(path))
        r.httpMethod = method
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.setValue("ChronosiOS/1", forHTTPHeaderField: "X-Chronos-Client")
        if method != "GET" { r.setValue(Config.origin, forHTTPHeaderField: "Origin") }
        if let token = SessionVault.shared.token { r.setValue("chronos_session=\(token)", forHTTPHeaderField: "Cookie") }
        if let json {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = json
        }
        return r
    }

    /// Picks up a re-issued session cookie from any response.
    private func absorbCookie(_ res: HTTPURLResponse) -> String? {
        var fields: [String: String] = [:]
        for (k, v) in res.allHeaderFields { if let k = k as? String, let v = v as? String { fields[k] = v } }
        guard let u = res.url else { return nil }
        return HTTPCookie.cookies(withResponseHeaderFields: fields, for: u).first(where: { $0.name == "chronos_session" })?.value
    }

    @discardableResult
    func send(_ req: URLRequest, signOutOn401: Bool = true) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw APIError(status: 0, message: L("Can't reach Chronos. Check your connection."))
        }
        guard let http = response as? HTTPURLResponse else { throw APIError(status: 0, message: L("Unexpected response")) }
        if let fresh = absorbCookie(http), !fresh.isEmpty, signOutOn401 { SessionVault.shared.renew(fresh) }
        if http.statusCode == 401 && signOutOn401 {
            SessionVault.shared.clear()
            await MainActor.run { NotificationCenter.default.post(name: .chronosSignedOut, object: nil) }
            throw APIError(status: 401, message: L("Signed out. Sign in again."))
        }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError(status: http.statusCode, message: API.errorMessage(data, status: http.statusCode))
        }
        return (data, http)
    }

    static func errorMessage(_ data: Data, status: Int) -> String {
        if let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            let raw = j["error"] ?? j["message"]
            if let s = raw as? String, !s.isEmpty { return s }
            if let a = raw as? [String], !a.isEmpty { return a.joined(separator: ", ") }
        }
        return String(format: L("Request failed (%lld)"), status)
    }

    func get<T: Decodable>(_ path: String, as: T.Type = T.self) async throws -> T {
        let (data, _) = try await send(request("GET", path))
        return try decode(T.self, data)
    }

    func call<T: Decodable>(_ method: String, _ path: String, body: [String: Any]? = nil, as: T.Type = T.self) async throws -> T {
        let json = try body.map { try JSONSerialization.data(withJSONObject: $0) }
        let (data, _) = try await send(request(method, path, json: json ?? (method == "GET" ? nil : Data("{}".utf8))))
        return try decode(T.self, data)
    }

    func callVoid(_ method: String, _ path: String, body: [String: Any]? = nil) async throws {
        let json = try body.map { try JSONSerialization.data(withJSONObject: $0) }
        _ = try await send(request(method, path, json: json ?? Data("{}".utf8)))
    }

    func callEncodable<T: Decodable, B: Encodable>(_ method: String, _ path: String, _ body: B, as: T.Type = T.self) async throws -> T {
        let (data, _) = try await send(request(method, path, json: try API.encoder.encode(body)))
        return try decode(T.self, data)
    }

    private func decode<T: Decodable>(_ t: T.Type, _ data: Data) throws -> T {
        let src = data.isEmpty ? Data("null".utf8) : data
        do {
            return try API.decoder.decode(T.self, from: src)
        } catch {
            throw APIError(status: 0, message: L("Chronos sent something this app can't read yet."))
        }
    }

    // MARK: sign-in

    /// POST /ui-api/auth/login. 204 + Set-Cookie on success.
    func signIn(username: String, password: String, remember: Bool) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["username": username, "password": password, "remember": remember])
        var req = request("POST", "/ui-api/auth/login", json: body)
        req.setValue(nil, forHTTPHeaderField: "Cookie")
        let (_, http) = try await send(req, signOutOn401: false)
        if Config.demo { SessionVault.shared.store("demo", remember: remember); return }
        guard let token = absorbCookie(http), !token.isEmpty else {
            throw APIError(status: http.statusCode, message: L("Signed in, but the server sent no session."))
        }
        SessionVault.shared.store(token, remember: remember)
    }

    func signOut() async {
        _ = try? await send(request("POST", "/ui-api/auth/logout", json: Data("{}".utf8)), signOutOn401: false)
        SessionVault.shared.clear()
    }
}

/// Localized string lookup for non-Text places (en keys; Hebrew in he.lproj).
func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }
