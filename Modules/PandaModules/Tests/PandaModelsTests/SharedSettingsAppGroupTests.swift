import Foundation
@testable import PandaModels
import Testing

@Suite("Shared Settings App Group")
struct SharedSettingsAppGroupTests {
    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "AppGroupTests-\(UUID().uuidString)")!
    }

    private func writePlist(_ values: [String: Any]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).plist")
        try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0).write(to: url)
        return url
    }

    @Test("App and widget look for the same groups")
    func candidates() {
        let configured = "group.com.pandabefree.app"
        let renamed = "group.com.pandabefree.app.TEAM"
        let app = SharedSettings.appGroupCandidates(configured: configured, bundleIdentifier: "com.pandabefree.app.TEAM")
        let widget = SharedSettings.appGroupCandidates(configured: configured, bundleIdentifier: "com.pandabefree.app.TEAM.widgets")
        #expect(app == [configured, renamed])
        #expect(widget == app)
        #expect(SharedSettings.appGroupCandidates(configured: configured, bundleIdentifier: "com.pandabefree.app") == [configured])
    }

    @Test("Printer list of an install without App Group is taken over")
    func importsPrinters() throws {
        let source = makeDefaults()
        let printer = PrinterProfile(ip: "10.0.0.1", accessCode: "aaaa", serial: "SA", model: .h2c)
        PrinterStore(defaults: source).add(printer)
        let keys = ["printers", "selectedPrinterID", "printerIP", "printerAccessCode", "printerSerial", "printerModel"]
        let file = try writePlist(source.dictionaryWithValues(forKeys: keys))

        let target = makeDefaults()
        SharedSettings.importSettings(from: file, into: target)

        #expect(PrinterStore(defaults: target).selected == printer)
        #expect(target.string(forKey: "printerIP") == "10.0.0.1")
    }

    @Test("Existing shared settings are not overwritten")
    func keepsExisting() throws {
        let file = try writePlist(["printerIP": "10.0.0.9"])
        let target = makeDefaults()
        target.set("10.0.0.1", forKey: "printerIP")

        SharedSettings.importSettings(from: file, into: target)

        #expect(target.string(forKey: "printerIP") == "10.0.0.1")
    }
}
