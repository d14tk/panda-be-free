import Foundation
@testable import PandaModels
import Testing

@Suite("Widget Printer Cache")
struct WidgetPrinterCacheTests {
    @Test("State and camera image are kept per printer")
    func separatesPrinters() {
        let a = WidgetPrinterCache(printerID: UUID())
        let b = WidgetPrinterCache(printerID: UUID())

        a.state = PrinterStateSnapshot(from: PrinterState())
        a.storeCameraImage(Data([1, 2, 3]))

        #expect(a.state != nil)
        #expect(a.cameraImage?.data == Data([1, 2, 3]))
        #expect(b.state == nil)
        #expect(b.cameraImage == nil)

        a.state = nil
        #expect(a.state == nil)
    }
}
