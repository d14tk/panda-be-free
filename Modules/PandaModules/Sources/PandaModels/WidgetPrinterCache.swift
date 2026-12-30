import Foundation

/// Last known state and camera image of one printer, shown by widgets when it can't be reached.
/// Kept per printer, so a widget never falls back to the data of another one.
public struct WidgetPrinterCache: Sendable {
    private let id: UUID

    public init(printerID: UUID) {
        id = printerID
    }

    /// Without an App Group the widgets use their own cache folder.
    private static let directory = SharedSettings.containerURL ?? .cachesDirectory

    private var stateURL: URL {
        Self.directory.appending(path: "widget_state-\(id.uuidString).json")
    }

    private var imageURL: URL {
        Self.directory.appending(path: "widget_camera-\(id.uuidString).jpg")
    }

    /// The app keeps the state of the active printer up to date, so that one is shared with it.
    public var isActivePrinter: Bool {
        SharedSettings.selectedPrinter?.id == id
    }

    public var state: PrinterStateSnapshot? {
        get {
            if isActivePrinter { return SharedSettings.cachedPrinterState }
            guard let data = try? Data(contentsOf: stateURL) else { return nil }
            return try? JSONDecoder().decode(PrinterStateSnapshot.self, from: data)
        }
        nonmutating set {
            if isActivePrinter {
                SharedSettings.cachedPrinterState = newValue
            } else if let newValue, let data = try? JSONEncoder().encode(newValue) {
                try? data.write(to: stateURL, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: stateURL)
            }
        }
    }

    public var cameraImage: (data: Data, date: Date)? {
        guard let data = try? Data(contentsOf: imageURL),
              let date = try? imageURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        else { return nil }
        return (data, date)
    }

    public func storeCameraImage(_ data: Data) {
        try? data.write(to: imageURL, options: .atomic)
    }
}
