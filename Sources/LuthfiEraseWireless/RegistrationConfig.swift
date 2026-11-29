import Foundation

enum RegistrationConfig {
    static let defaultEndpoint = "https://luthfi-license.mzvalent487.workers.dev"

    // 0 = choose the service automatically from the Worker.
    static let serviceID = 0

    // Ed25519 public key (raw 32 bytes, base64). Safe to embed in the app.
    static let publicKeyBase64 = "qVOvWaS7XBK64/7we7sXP4rWIhomghoNYW2qlaa9j0Q="

    private static let endpointKey = "luthfiRegistrationEndpoint"

    static var endpointBase: String {
        let saved = UserDefaults.standard.string(forKey: endpointKey)
        let value = (saved?.isEmpty == false ? saved! : defaultEndpoint)
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func setEndpoint(_ value: String) {
        UserDefaults.standard.set(value, forKey: endpointKey)
    }
}
