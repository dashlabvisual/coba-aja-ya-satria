import Combine
import Foundation
import Security

@MainActor
final class AppSettings: ObservableObject {
    private let defaults: UserDefaults

    @Published var clientID: String { didSet { defaults.set(clientID, forKey: "clientID") } }
    @Published var allowCellular: Bool { didSet { defaults.set(allowCellular, forKey: "allowCellular") } }
    @Published var cameraSource: CameraSource { didSet { defaults.set(cameraSource.rawValue, forKey: "cameraSource") } }
    @Published var dpi: Int { didSet { defaults.set(dpi, forKey: "dpi") } }
    @Published var printerURL: URL? { didSet { defaults.set(printerURL, forKey: "printerURL") } }
    @Published var printerName: String? { didSet { defaults.set(printerName, forKey: "printerName") } }
    @Published private(set) var hasPIN: Bool

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let bundled = Bundle.main.object(forInfoDictionaryKey: "GOOGLE_CLIENT_ID") as? String ?? ""
        clientID = defaults.string(forKey: "clientID").flatMap { $0.isEmpty ? nil : $0 } ?? bundled
        allowCellular = defaults.object(forKey: "allowCellular") as? Bool ?? true
        cameraSource = CameraSource(rawValue: defaults.string(forKey: "cameraSource") ?? "") ?? .usb
        dpi = defaults.object(forKey: "dpi") as? Int ?? 300
        printerURL = defaults.url(forKey: "printerURL")
        printerName = defaults.string(forKey: "printerName")
        hasPIN = Keychain.read("pin") != nil
    }

    func setPIN(_ pin: String?) {
        if let pin, !pin.isEmpty { Keychain.write(Data(pin.utf8), "pin") } else { Keychain.delete("pin") }
        hasPIN = Keychain.read("pin") != nil
    }

    func checkPIN(_ pin: String) -> Bool { Keychain.read("pin") == Data(pin.utf8) }
}

enum Keychain {
    private static func query(_ key: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "bingkai", kSecAttrAccount: key]
    }

    static func read(_ key: String) -> Data? {
        var request = query(key)
        request[kSecReturnData] = true
        request[kSecMatchLimit] = kSecMatchLimitOne
        var result: AnyObject?
        return SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess ? result as? Data : nil
    }

    @discardableResult
    static func write(_ data: Data, _ key: String) -> Bool {
        delete(key)
        var item = query(key)
        item[kSecValueData] = data
        // Bisa dibaca setelah kunci pertama dibuka, agar upload jalan saat layar mati,
        // dan tidak ikut pindah ke perangkat lain lewat backup.
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ key: String) { SecItemDelete(query(key) as CFDictionary) }
}
