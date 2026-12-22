import Foundation
import NetworkExtension
import CoreLocation
import Security

/// The hotspot the user picked. The name is kept in settings, the password in the Keychain.
enum SavedHotspot {
    private static let nameKey = "hotspotName"
    private static let service = "com.canakboyraz.hotspotkeeper.hotspot"

    static var name: String { UserDefaults.standard.string(forKey: nameKey) ?? "" }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "password"]
    }

    static var password: String? {
        var q = query
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func save(name: String, password: String) -> Bool {
        SecItemDelete(query as CFDictionary)
        var q = query
        q[kSecValueData as String] = Data(password.utf8)
        // Readable while the phone is locked, never copied to another device.
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { return false }
        UserDefaults.standard.set(name, forKey: nameKey)
        return true
    }

    static func clear() {
        SecItemDelete(query as CFDictionary)
        UserDefaults.standard.removeObject(forKey: nameKey)
    }
}

enum WiFiJoiner {
    enum Outcome { case accepted, declined, failed(String) }

    /// Saves the network with iOS and joins it. Because `joinOnce` is false, iOS also rejoins it by itself
    /// whenever it sees it. "accepted" does not prove there is a link; the connection check decides that.
    static func join(name: String, password: String) async -> Outcome {
        let config = NEHotspotConfiguration(ssid: name, passphrase: password, isWEP: false)
        config.joinOnce = false
        do {
            try await NEHotspotConfigurationManager.shared.apply(config)
            return .accepted
        } catch {
            let e = error as NSError
            if e.domain == NEHotspotConfigurationErrorDomain {
                if e.code == NEHotspotConfigurationError.alreadyAssociated.rawValue { return .accepted }
                if e.code == NEHotspotConfigurationError.userDenied.rawValue { return .declined }
            }
            return .failed(e.localizedDescription)
        }
    }

    static func forget(name: String) {
        NEHotspotConfigurationManager.shared.removeConfiguration(forSSID: name)
    }
}

/// Reads the name of the Wi-Fi network the phone is on. iOS only allows this with location permission,
/// which is asked for when the user taps the button. The location itself is never read.
@MainActor
final class CurrentNetworkReader: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var message: String?
    private let manager = CLLocationManager()
    private var completion: ((String) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
    }

    func read(_ completion: @escaping (String) -> Void) {
        self.completion = completion
        message = nil
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else {
            fetch()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            if self.completion != nil, self.manager.authorizationStatus != .notDetermined { self.fetch() }
        }
    }

    private func fetch() {
        guard let done = completion else { return }
        completion = nil
        guard [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus) else {
            message = "Ağ adını okumak için konum izni gerekiyor. Adı elle de yazabilirsin."
            return
        }
        Task { @MainActor in
            if let network = await NEHotspotNetwork.fetchCurrent() {
                done(network.ssid)
            } else {
                message = "Ağ adı okunamadı. Wi-Fi'a bağlı olduğundan emin ol ya da adı elle yaz."
            }
        }
    }
}
