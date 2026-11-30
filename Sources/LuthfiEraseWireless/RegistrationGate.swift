import Foundation
import Combine
import CryptoKit
import IOKit

enum RegistrationState: String {
    case unknown
    case checking
    case authorized
    case notRegistered
    case expired
    case invalid
    case offline
    case serverError
}

final class RegistrationGate: ObservableObject {
    @Published private(set) var state: RegistrationState = .unknown
    @Published private(set) var expiresAt: Date?
    @Published private(set) var isLifetime = false
    @Published private(set) var serialNumber: String?
    @Published private(set) var lastMessage = "Not checked"

    private struct Cache: Codable {
        let serial: String
        let token: String
    }

    private static let cacheKey = "com.luthfi.registration.data.v1"

    private var cachedToken: String?
    private var cachedSerial: String?

    init() {
        loadCache()
    }

    var isCurrentlyValid: Bool {
        guard state == .authorized, let exp = expiresAt else { return false }
        return exp.timeIntervalSinceNow > 0
    }

    var shortText: String {
        if isCurrentlyValid { return isLifetime ? "REGISTERED · LIFETIME" : "REGISTERED" }
        if state == .authorized { return "EXPIRED" }
        switch state {
        case .checking: return "CHECKING"
        case .notRegistered: return "NOT REGISTERED"
        case .expired: return "EXPIRED"
        case .invalid: return "INVALID REGISTRATION"
        case .offline: return "OFFLINE"
        case .serverError: return "SERVER ERROR"
        case .unknown, .authorized: return "REGISTRATION REQUIRED"
        }
    }

    var displayText: String {
        if state == .checking { return "Verifying REGISTRASI..." }
        if isCurrentlyValid {
            if isLifetime { return "REGISTRASI aktif seumur hidup untuk Mac ini" }
            if let exp = expiresAt {
                return "REGISTRASI aktif · berlaku sampai \(Self.shortDate(exp))"
            }
            return "REGISTRASI aktif"
        }
        if state == .authorized { return "REGISTRASI berakhir — hubungi administrator." }
        switch state {
        case .notRegistered:
            if let s = serialNumber { return "Mac belum terdaftar. Serial: \(s). Kirim ke administrator." }
            return "Mac belum terdaftar. Kirim serial Mac ke administrator."
        case .expired:
            return "REGISTRASI berakhir — hubungi administrator."
        case .invalid:
            return "REGISTRASI tidak valid untuk Mac ini."
        case .offline:
            return "Offline. Tidak ada REGISTRASI tersimpan yang valid."
        case .serverError:
            return "Server REGISTRASI error."
        case .checking, .unknown, .authorized:
            return "REGISTRASI belum dicek."
        }
    }

    static func systemSerial() -> String? {
        let service = IOServiceGetMatchingService(
            kIOMasterPortDefault,
            IOServiceMatching("IOPlatformExpertDevice")
        )
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let property = IORegistryEntryCreateCFProperty(
            service,
            "IOPlatformSerialNumber" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else { return nil }
        let serial = (property as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return serial.isEmpty ? nil : serial.uppercased()
    }

    /// Deterministic server key derived from the Mac Serial.
    /// The live Worker accepts UUID-shaped keys; this is NOT the BLE target UUID.
    static func registrationKey(for serial: String) -> String {
        let normalized = serial.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let digest = SHA256.hash(data: Data("luthfi-registration-v1:\(normalized)".utf8))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x40
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        return [
            String(hex.prefix(8)),
            String(hex.dropFirst(8).prefix(4)),
            String(hex.dropFirst(12).prefix(4)),
            String(hex.dropFirst(16).prefix(4)),
            String(hex.dropFirst(20))
        ].joined(separator: "-")
    }

    func check(server: String, serviceID: Int, completion: ((String) -> Void)? = nil) {
        guard let serial = Self.systemSerial() else {
            finish(.invalid, message: "Serial Mac tidak dapat dibaca.", completion: completion)
            return
        }
        serialNumber = serial
        let registrationKey = Self.registrationKey(for: serial)
        let base = server.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        guard !base.isEmpty, let root = URL(string: base), root.scheme != nil else {
            finish(.serverError, message: "Server REGISTRASI tidak tersedia.", completion: completion)
            return
        }

        var components = URLComponents(url: root, resolvingAgainstBaseURL: false)
        components?.path = "/check.php"
        components?.queryItems = [
            URLQueryItem(name: "Service", value: String(serviceID)),
            URLQueryItem(name: "serial", value: serial),
            URLQueryItem(name: "uuid", value: registrationKey),
            URLQueryItem(name: "t", value: String(Int(Date().timeIntervalSince1970)))
        ]
        guard let url = components?.url else {
            finish(.serverError, message: "URL REGISTRASI tidak dapat dibuat.", completion: completion)
            return
        }

        DispatchQueue.main.async {
            self.state = .checking
            self.lastMessage = "Verifying REGISTRASI..."
            completion?("Verifying REGISTRASI...")
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.httpMethod = "GET"
        request.setValue("LUTHFI/1.1 (macOS)", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: request) { data, response, error in
            let http = (response as? HTTPURLResponse)?.statusCode ?? 0
            if error != nil || http < 200 || http >= 300 {
                if self.isCurrentlyValid {
                    DispatchQueue.main.async {
                        self.state = .authorized
                        self.lastMessage = "Offline — using cached REGISTRASI."
                        completion?("Offline — using cached REGISTRASI.")
                    }
                } else {
                    self.finish(.offline, message: "Cannot reach registration server.", completion: completion)
                }
                return
            }

            guard let data = data,
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                self.finish(.serverError, message: "Registration server returned invalid data.", completion: completion)
                return
            }

            let status = object["status"] as? String ?? ""

            if status == "AUTHORIZED" {
                guard let token = object["token"] as? String,
                      let verified = Self.verify(token: token, expectedSerial: serial) else {
                    self.clearCache()
                    self.finish(.invalid, message: "Invalid registration signature.", completion: completion)
                    return
                }
                self.clearCache()
                self.cachedToken = token
                self.cachedSerial = serial
                self.saveCache(serial: serial, token: token)
                DispatchQueue.main.async {
                    self.expiresAt = verified.exp
                    self.isLifetime = verified.lifetime
                    self.state = .authorized
                    self.lastMessage = verified.lifetime ? "Lifetime REGISTRASI verified" : "Mac registered"
                    completion?(self.lastMessage)
                }
                return
            }

            self.clearCache()
            if status == "EXPIRED" {
                self.finish(.expired, message: "REGISTRASI berakhir — hubungi administrator.", completion: completion)
            } else if status == "INVALID_SERIAL" || status == "INVALID_UUID" {
                self.finish(.invalid, message: "Serial Mac tidak valid.", completion: completion)
            } else {
                self.finish(.notRegistered, message: "Mac belum terdaftar. Serial: \(serial). Kirim ke administrator.", completion: completion)
            }
        }.resume()
    }

    private func finish(_ state: RegistrationState, message: String, completion: ((String) -> Void)?) {
        DispatchQueue.main.async {
            self.state = state
            self.lastMessage = message
            if state != .authorized {
                self.expiresAt = nil
                self.isLifetime = false
            }
            completion?(message)
        }
    }

    private func loadCache() {
        guard let data = UserDefaults.standard.data(forKey: Self.cacheKey),
              let cache = try? JSONDecoder().decode(Cache.self, from: data),
              let verified = Self.verify(token: cache.token, expectedSerial: cache.serial) else {
            clearCache()
            return
        }
        cachedToken = cache.token
        cachedSerial = cache.serial
        serialNumber = cache.serial
        expiresAt = verified.exp
        isLifetime = verified.lifetime
        state = .authorized
        lastMessage = verified.lifetime ? "Lifetime REGISTRASI verified (cached)" : "Mac registered (cached)"
    }

    private func saveCache(serial: String, token: String) {
        let cache = Cache(serial: serial, token: token)
        guard let data = try? JSONEncoder().encode(cache) else { return }
        UserDefaults.standard.set(data, forKey: Self.cacheKey)
    }

    private func clearCache() {
        cachedToken = nil
        cachedSerial = nil
        UserDefaults.standard.removeObject(forKey: Self.cacheKey)
    }

    private static func verify(token: String, expectedSerial: String) -> (exp: Date, lifetime: Bool)? {
        guard let dot = token.firstIndex(of: ".") else { return nil }
        let payloadPart = String(token[..<dot])
        let signaturePart = String(token[token.index(after: dot)...])
        guard let payload = base64UrlDecode(payloadPart),
              let signature = base64UrlDecode(signaturePart),
              let rawKey = Data(base64Encoded: RegistrationConfig.publicKeyBase64) else { return nil }

        do {
            let key = try Curve25519.Signing.PublicKey(rawRepresentation: rawKey)
            guard key.isValidSignature(signature, for: payload) else { return nil }
            guard let object = try JSONSerialization.jsonObject(with: payload) as? [String: Any] else { return nil }
            let expectedReal = expectedSerial.uppercased()
            let expectedKey = Self.registrationKey(for: expectedSerial).lowercased()
            let tokenSerial = (object["serial"] as? String ?? "").uppercased()
            let tokenUDID = (object["udid"] as? String ?? "").lowercased()
            let matches = tokenSerial == expectedReal
                || tokenUDID == expectedKey
                || tokenUDID.uppercased() == expectedReal
            guard matches, let expValue = object["exp"] as? Int else { return nil }
            let exp = Date(timeIntervalSince1970: TimeInterval(expValue))
            guard exp.timeIntervalSinceNow > 0 else { return nil }
            let lifetime = (object["lifetime"] as? Bool) == true || exp.timeIntervalSinceNow > 20 * 365 * 24 * 3600
            return (exp, lifetime)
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
        return f.string(from: date)
    }
}
