import Foundation
import CryptoKit

enum LicenseState: String {
    case unknown
    case checking
    case authorized
    case notRegistered
    case expired
    case invalid
    case offline
    case serverError
}

final class LicenseGate: ObservableObject {
    @Published private(set) var state: LicenseState = .unknown
    @Published private(set) var expiresAt: Date?
    @Published private(set) var lastMessage = "Not checked"

    private struct Cache: Codable {
        let uuid: String
        let token: String
    }

    private var cachedToken: String?
    private var cachedUUID: String?

    init() {
        loadCache()
    }

    var isCurrentlyValid: Bool {
        guard state == .authorized, let exp = expiresAt else { return false }
        return exp.timeIntervalSinceNow > 0
    }

    var shortText: String {
        if isCurrentlyValid { return "AUTHORIZED" }
        if state == .authorized { return "EXPIRED" }
        switch state {
        case .checking: return "CHECKING"
        case .notRegistered: return "NOT REGISTERED"
        case .expired: return "EXPIRED"
        case .invalid: return "INVALID TOKEN"
        case .offline: return "OFFLINE"
        case .serverError: return "SERVER ERROR"
        case .unknown, .authorized: return "LICENSE REQUIRED"
        }
    }

    var displayText: String {
        if state == .checking { return "Checking device authorization..." }
        if state == .authorized && !isCurrentlyValid {
            return "LICENSE EXPIRED — contact the administrator."
        }
        if isCurrentlyValid {
            if let exp = expiresAt {
                return "Device authorized · valid until \(Self.shortDate(exp))"
            }
            return "Device authorized"
        }
        switch state {
        case .notRegistered:
            return "This device is not registered. Send this UUID to the administrator."
        case .expired:
            return "LICENSE EXPIRED — contact the administrator."
        case .invalid:
            return "Invalid license token. Contact the administrator."
        case .offline:
            return "Offline. No valid cached license."
        case .serverError:
            return "License server error."
        case .checking, .unknown, .authorized:
            return "License not checked yet."
        }
    }

    func check(uuid: String, server: String, serviceID: Int, completion: ((String) -> Void)? = nil) {
        let cleanUUID = uuid.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = server.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/+$", with: "", options: .regularExpression)

        guard !base.isEmpty, let root = URL(string: base), root.scheme != nil else {
            finish(.serverError, message: "License service is unavailable.", completion: completion)
            return
        }

        var components = URLComponents(url: root, resolvingAgainstBaseURL: false)
        components?.path = "/check.php"
        components?.queryItems = [
            URLQueryItem(name: "Service", value: String(serviceID)),
            URLQueryItem(name: "uuid", value: cleanUUID),
            URLQueryItem(name: "t", value: String(Int(Date().timeIntervalSince1970)))
        ]
        guard let url = components?.url else {
            finish(.serverError, message: "Could not build license URL.", completion: completion)
            return
        }

        DispatchQueue.main.async {
            self.state = .checking
            self.lastMessage = "Checking device authorization..."
            completion?("Checking device authorization...")
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.httpMethod = "GET"
        request.setValue("LUTHFI/1.1", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: request) { data, response, error in
            let http = (response as? HTTPURLResponse)?.statusCode ?? 0
            if error != nil || http < 200 || http >= 300 {
                if self.isCurrentlyValid {
                    DispatchQueue.main.async {
                        self.state = .authorized
                        self.lastMessage = "Offline — using cached authorization."
                        completion?("Offline — using cached authorization.")
                    }
                } else {
                    self.finish(.offline, message: "Cannot reach license server.", completion: completion)
                }
                return
            }

            guard let data = data,
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                self.finish(.serverError, message: "License server returned invalid data.", completion: completion)
                return
            }

            let status = object["status"] as? String ?? ""

            if status == "AUTHORIZED" {
                guard let token = object["token"] as? String,
                      let exp = Self.verify(token: token, expectedUUID: cleanUUID) else {
                    self.clearCache()
                    self.finish(.invalid, message: "Invalid license token signature.", completion: completion)
                    return
                }
                self.clearCache()
                self.cachedToken = token
                self.cachedUUID = cleanUUID
                self.saveCache(uuid: cleanUUID, token: token)
                DispatchQueue.main.async {
                    self.expiresAt = exp
                    self.state = .authorized
                    self.lastMessage = "Device authorized"
                    completion?("Device authorized")
                }
                return
            }

            self.clearCache()
            if status == "EXPIRED" {
                self.finish(.expired, message: "LICENSE EXPIRED — contact the administrator.", completion: completion)
            } else if status == "INVALID_UUID" {
                self.finish(.invalid, message: "Invalid UUID.", completion: completion)
            } else {
                self.finish(.notRegistered, message: "This device is not registered. Send this UUID to the administrator.", completion: completion)
            }
        }.resume()
    }

    private func finish(_ state: LicenseState, message: String, completion: ((String) -> Void)?) {
        DispatchQueue.main.async {
            self.state = state
            self.lastMessage = message
            if state != .authorized { self.expiresAt = nil }
            completion?(message)
        }
    }

    private func loadCache() {
        guard let data = try? Data(contentsOf: Self.cacheURL()),
              let cache = try? JSONDecoder().decode(Cache.self, from: data) else {
            return
        }
        if let exp = Self.verify(token: cache.token, expectedUUID: cache.uuid) {
            cachedToken = cache.token
            cachedUUID = cache.uuid
            expiresAt = exp
            state = .authorized
            lastMessage = "Device authorized (cached)"
            return
        }

        clearCache()
        let expired = (Self.payloadExpiration(from: cache.token)?.timeIntervalSinceNow ?? 1) <= 0
        state = expired ? .expired : .invalid
        lastMessage = expired
            ? "LICENSE EXPIRED — contact the administrator."
            : "Invalid cached license token."
    }

    private static func payloadExpiration(from token: String) -> Date? {
        guard let dot = token.firstIndex(of: ".") else { return nil }
        let payloadPart = String(token[..<dot])
        guard let payload = base64UrlDecode(payloadPart),
              let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let exp = object["exp"] as? Int else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(exp))
    }

    private func saveCache(uuid: String, token: String) {
        let cache = Cache(uuid: uuid, token: token)
        guard let data = try? JSONEncoder().encode(cache) else { return }
        let url = Self.cacheURL()
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true,
                                                 attributes: nil)
        try? data.write(to: url, options: .atomic)
    }

    private func clearCache() {
        cachedToken = nil
        cachedUUID = nil
        try? FileManager.default.removeItem(at: Self.cacheURL())
    }

    private static func cacheURL() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return support
            .appendingPathComponent("LUTHFI", isDirectory: true)
            .appendingPathComponent("license.json", isDirectory: false)
    }

    private static func verify(token: String, expectedUUID: String) -> Date? {
        guard let dot = token.firstIndex(of: ".") else { return nil }
        let payloadPart = String(token[..<dot])
        let signaturePart = String(token[token.index(after: dot)...])
        guard let payload = base64UrlDecode(payloadPart),
              let signature = base64UrlDecode(signaturePart),
              let rawKey = Data(base64Encoded: LicenseConfig.publicKeyBase64) else { return nil }

        do {
            let key = try Curve25519.Signing.PublicKey(rawRepresentation: rawKey)
            guard key.isValidSignature(signature, for: payload) else { return nil }
            guard let object = try JSONSerialization.jsonObject(with: payload) as? [String: Any],
                  let udid = object["udid"] as? String,
                  udid.lowercased() == expectedUUID.lowercased(),
                  let exp = object["exp"] as? Int else { return nil }
            let date = Date(timeIntervalSince1970: TimeInterval(exp))
            guard date.timeIntervalSinceNow > 0 else { return nil }
            return date
        } catch {
            return nil
        }
    }

    private static func base64UrlDecode(_ value: String) -> Data? {
        var s = value
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        return Data(base64Encoded: s)
    }

    private static func shortDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: date)
    }
}
