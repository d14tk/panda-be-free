import Foundation

public enum PrinterType: String, CaseIterable, Identifiable, Sendable {
    case auto
    case rtsp
    case tcp

    public var id: String {
        rawValue
    }

    public var displayName: LocalizedStringResource {
        switch self {
        case .auto: "Auto Detect"
        case .rtsp: "X1 / P2S (RTSP)"
        case .tcp: "A1 / P1 (TCP)"
        }
    }
}

public enum SharedSettings {
    /// App Group from the Info.plist.
    private static let configuredSuiteName: String = {
        if let groupId = Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String, !groupId.isEmpty {
            return groupId
        }
        return "group.com.pandabefree.app"
    }()

    /// App Group shared by app and widgets. Sideloading tools may rename the group along with
    /// the bundle ID, so the first one this process may actually access is used.
    public static let suiteName: String = appGroupCandidates(
        configured: configuredSuiteName,
        bundleIdentifier: Bundle.main.bundleIdentifier
    ).first {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) != nil
    } ?? configuredSuiteName

    static func appGroupCandidates(configured: String, bundleIdentifier: String?) -> [String] {
        guard var appID = bundleIdentifier else { return [configured] }
        if appID.hasSuffix(".widgets") { appID.removeLast(".widgets".count) }
        let renamed = "group.\(appID)"
        return renamed == configured ? [configured] : [configured, renamed]
    }

    public static var sharedDefaults: UserDefaults? {
        UserDefaults(suiteName: suiteName)
    }

    public static var printerIP: String {
        get { sharedDefaults?.string(forKey: "printerIP") ?? "" }
        set { sharedDefaults?.set(newValue, forKey: "printerIP") }
    }

    public static var printerAccessCode: String {
        get { sharedDefaults?.string(forKey: "printerAccessCode") ?? "" }
        set { sharedDefaults?.set(newValue, forKey: "printerAccessCode") }
    }

    public static var printerSerial: String {
        get { sharedDefaults?.string(forKey: "printerSerial") ?? "" }
        set { sharedDefaults?.set(newValue, forKey: "printerSerial") }
    }

    public static var printerModel: BambuPrinter? {
        get {
            guard let raw = sharedDefaults?.string(forKey: "printerModel"),
                  let model = BambuPrinter(rawValue: raw) else { return nil }
            return model
        }
        set { sharedDefaults?.set(newValue?.rawValue, forKey: "printerModel") }
    }

    /// Camera protocol derived from the selected printer model.
    /// Falls back to legacy `printerType` UserDefaults value for existing users
    /// who configured before the model picker was introduced.
    public static var printerType: PrinterType {
        get {
            if let model = printerModel {
                return model.cameraProtocol
            }
            guard let raw = sharedDefaults?.string(forKey: "printerType"),
                  let type = PrinterType(rawValue: raw) else { return .auto }
            return type
        }
        set { sharedDefaults?.set(newValue.rawValue, forKey: "printerType") }
    }

    public static var hasConfiguration: Bool {
        !printerIP.isEmpty && !printerAccessCode.isEmpty
    }

    // MARK: - Multiple Printers

    public static var printerStore: PrinterStore? {
        sharedDefaults.map(PrinterStore.init(defaults:))
    }

    public static var printers: [PrinterProfile] {
        printerStore?.printers ?? []
    }

    public static var selectedPrinter: PrinterProfile? {
        printerStore?.selected
    }

    /// Creates the printer list from the single-printer configuration of older installs.
    public static func migrateToPrinterList() {
        printerStore?.migrateLegacyConfiguration()
    }

    /// Adds a printer and makes it the active one.
    public static func addPrinter(_ profile: PrinterProfile) {
        if printerStore?.add(profile) == true { clearCachedPrinterData() }
    }

    /// Makes the printer the active one for dashboard, widgets and Live Activity.
    public static func selectPrinter(id: UUID) {
        if printerStore?.select(id: id) == true { clearCachedPrinterData() }
    }

    public static func updatePrinter(_ profile: PrinterProfile) {
        printerStore?.update(profile)
    }

    public static func removePrinter(id: UUID) {
        if printerStore?.remove(id: id) == true { clearCachedPrinterData() }
    }

    /// Cached state and camera image belong to the previously active printer.
    private static func clearCachedPrinterData() {
        cachedPrinterState = nil
        cachedSnapshotData = nil
        cachedSnapshotDate = nil
    }

    // MARK: - Cached Snapshot

    private static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: suiteName)
    }

    public static var cachedSnapshotData: Data? {
        get {
            guard let url = containerURL?.appendingPathComponent("camera_snapshot.jpg") else { return nil }
            return try? Data(contentsOf: url)
        }
        set {
            guard let url = containerURL?.appendingPathComponent("camera_snapshot.jpg") else { return }
            if let data = newValue {
                try? data.write(to: url, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    public static var cachedSnapshotDate: Date? {
        get { sharedDefaults?.object(forKey: "cachedSnapshotDate") as? Date }
        set { sharedDefaults?.set(newValue, forKey: "cachedSnapshotDate") }
    }

    // MARK: - Cached Printer State

    public static var cachedPrinterState: PrinterStateSnapshot? {
        get {
            guard let url = containerURL?.appendingPathComponent("printer_state.json"),
                  let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(PrinterStateSnapshot.self, from: data)
        }
        set {
            guard let url = containerURL?.appendingPathComponent("printer_state.json") else { return }
            if let snapshot = newValue,
               let data = try? JSONEncoder().encode(snapshot)
            {
                try? data.write(to: url, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    // MARK: - Migration

    /// Installs without App Group access kept the settings in the app's own container.
    /// Takes them over once the shared container is available.
    public static func migrateFromLocalSuite() {
        guard containerURL != nil, let shared = sharedDefaults else { return }
        let file = URL.libraryDirectory
            .appending(path: "Preferences/\(configuredSuiteName).plist")
        importSettings(from: file, into: shared)
    }

    static func importSettings(from file: URL, into defaults: UserDefaults) {
        guard defaults.data(forKey: "printers") == nil,
              (defaults.string(forKey: "printerIP") ?? "").isEmpty,
              let data = try? Data(contentsOf: file),
              let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return }
        for (key, value) in values {
            defaults.set(value, forKey: key)
        }
    }

    public static func migrateFromStandardDefaults() {
        let standard = UserDefaults.standard
        guard let shared = sharedDefaults else { return }
        // Only migrate if shared doesn't already have values
        if shared.string(forKey: "printerIP") == nil,
           let ip = standard.string(forKey: "printerIP"), !ip.isEmpty
        {
            shared.set(ip, forKey: "printerIP")
            shared.set(standard.string(forKey: "printerAccessCode"), forKey: "printerAccessCode")
        }
    }
}
