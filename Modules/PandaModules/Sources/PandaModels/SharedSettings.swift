import Foundation
import Synchronization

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

    // MARK: - Installs without App Group

    /// Without an App Group, app and widgets exchange their data through the shared keychain.
    private static let usesKeychain = containerURL == nil
    private static let isExtension = Bundle.main.bundleURL.pathExtension == "appex"
    private static let connectionKeys = ["printerIP", "printerAccessCode", "printerSerial", "printerModel", "printerType"]

    /// Connection setting of the active printer. Widgets can't see the app's defaults without an App Group.
    private static func connectionSetting(_ key: String) -> String? {
        guard usesKeychain, isExtension else { return sharedDefaults?.string(forKey: key) }
        guard let data = SharedKeychain.data(forKey: "connection") else { return nil }
        return try? JSONDecoder().decode([String: String].self, from: data)[key]
    }

    private static func setConnectionSetting(_ value: String?, _ key: String) {
        sharedDefaults?.set(value, forKey: key)
        publishForWidgets()
    }

    private struct PublishedPrinters: Codable {
        var printers: [PrinterProfile]
        var selectedID: UUID?
    }

    /// Printer list as published by the app, only used by widgets without an App Group.
    private static var publishedPrinters: PublishedPrinters? {
        SharedKeychain.data(forKey: "printers").flatMap {
            try? JSONDecoder().decode(PublishedPrinters.self, from: $0)
        }
    }

    /// Makes the saved printers available to the widgets if there is no App Group.
    public static func publishForWidgets() {
        guard usesKeychain, !isExtension, let defaults = sharedDefaults else { return }
        var values: [String: String] = [:]
        for key in connectionKeys {
            values[key] = defaults.string(forKey: key)
        }
        SharedKeychain.set(try? JSONEncoder().encode(values), forKey: "connection")
        let list = PublishedPrinters(printers: printers, selectedID: printerStore?.selectedID)
        SharedKeychain.set(try? JSONEncoder().encode(list), forKey: "printers")
    }

    public static var printerIP: String {
        get { connectionSetting("printerIP") ?? "" }
        set { setConnectionSetting(newValue, "printerIP") }
    }

    public static var printerAccessCode: String {
        get { connectionSetting("printerAccessCode") ?? "" }
        set { setConnectionSetting(newValue, "printerAccessCode") }
    }

    public static var printerSerial: String {
        get { connectionSetting("printerSerial") ?? "" }
        set { setConnectionSetting(newValue, "printerSerial") }
    }

    public static var printerModel: BambuPrinter? {
        get {
            guard let raw = connectionSetting("printerModel"),
                  let model = BambuPrinter(rawValue: raw) else { return nil }
            return model
        }
        set { setConnectionSetting(newValue?.rawValue, "printerModel") }
    }

    /// Camera protocol derived from the selected printer model.
    /// Falls back to legacy `printerType` UserDefaults value for existing users
    /// who configured before the model picker was introduced.
    public static var printerType: PrinterType {
        get {
            if let model = printerModel {
                return model.cameraProtocol
            }
            guard let raw = connectionSetting("printerType"),
                  let type = PrinterType(rawValue: raw) else { return .auto }
            return type
        }
        set { setConnectionSetting(newValue.rawValue, "printerType") }
    }

    public static var hasConfiguration: Bool {
        !printerIP.isEmpty && !printerAccessCode.isEmpty
    }

    // MARK: - Multiple Printers

    public static var printerStore: PrinterStore? {
        sharedDefaults.map(PrinterStore.init(defaults:))
    }

    public static var printers: [PrinterProfile] {
        if usesKeychain, isExtension { return publishedPrinters?.printers ?? [] }
        return printerStore?.printers ?? []
    }

    public static var selectedPrinter: PrinterProfile? {
        if usesKeychain, isExtension {
            let published = publishedPrinters
            return published?.printers.first { $0.id == published?.selectedID }
        }
        return printerStore?.selected
    }

    /// Creates the printer list from the single-printer configuration of older installs.
    public static func migrateToPrinterList() {
        printerStore?.migrateLegacyConfiguration()
        publishForWidgets()
    }

    /// Adds a printer and makes it the active one.
    public static func addPrinter(_ profile: PrinterProfile) {
        if printerStore?.add(profile) == true { clearCachedPrinterData() }
        publishForWidgets()
    }

    /// Makes the printer the active one for dashboard, widgets and Live Activity.
    public static func selectPrinter(id: UUID) {
        if printerStore?.select(id: id) == true { clearCachedPrinterData() }
        publishForWidgets()
    }

    public static func updatePrinter(_ profile: PrinterProfile) {
        printerStore?.update(profile)
        publishForWidgets()
    }

    public static func removePrinter(id: UUID) {
        if printerStore?.remove(id: id) == true { clearCachedPrinterData() }
        publishForWidgets()
    }

    /// Cached state and camera image belong to the previously active printer.
    private static func clearCachedPrinterData() {
        cachedPrinterState = nil
        cachedSnapshotData = nil
        cachedSnapshotDate = nil
    }

    // MARK: - Cached Snapshot

    static var containerURL: URL? {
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

    /// Last state written to the keychain. The app gets an update every second,
    /// so unchanged progress is only written every 30 seconds.
    private static let lastKeychainState = Mutex<(date: Date, state: PrinterAttributes.ContentState)?>(nil)

    private static func writeStateToKeychain(_ snapshot: PrinterStateSnapshot?) {
        let state = snapshot?.contentState
        let isDue = lastKeychainState.withLock { last in
            if let last, let state, Date.now.timeIntervalSince(last.date) < 30,
               last.state.status == state.status,
               last.state.progress == state.progress,
               last.state.remainingMinutes == state.remainingMinutes
            {
                return false
            }
            last = state.map { (Date.now, $0) }
            return true
        }
        guard isDue else { return }
        SharedKeychain.set(snapshot.flatMap { try? JSONEncoder().encode($0) }, forKey: "printerState")
    }

    public static var cachedPrinterState: PrinterStateSnapshot? {
        get {
            if usesKeychain {
                guard let data = SharedKeychain.data(forKey: "printerState") else { return nil }
                return try? JSONDecoder().decode(PrinterStateSnapshot.self, from: data)
            }
            guard let url = containerURL?.appendingPathComponent("printer_state.json"),
                  let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(PrinterStateSnapshot.self, from: data)
        }
        set {
            if usesKeychain {
                writeStateToKeychain(newValue)
                return
            }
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
