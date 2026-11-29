import Foundation

enum LicenseConfig {
    // Worker lisensi LUTHFI. Bisa diganti lewat Deployment nanti.
    static let defaultEndpoint = "https://luthfi-license.iapro-license-worker.workers.dev"

    // 0 = pilih service otomatis dari Worker.
    static let serviceID = 0

    // Ed25519 public key (raw 32 bytes, base64). Aman ditanam di aplikasi.
    static let publicKeyBase64 = "qVOvWaS7XBK64/7we7sXP4rWIhomghoNYW2qlaa9j0Q="

    private static let endpointKey = "luthfiLicenseEndpoint"

    static var endpointBase: String {
        let saved = UserDefaults.standard.string(forKey: endpointKey)
        let value = (saved?.isEmpty == false ? saved! : defaultEndpoint)
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func setEndpoint(_ value: String) {
        UserDefaults.standard.set(value, forKey: endpointKey)
    }
}
