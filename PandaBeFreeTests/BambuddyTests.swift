import Foundation
@testable import Networking
import PandaModels
import Testing

@Suite("Bambuddy QR Codes")
struct BambuddyQRCodeTests {
    @Test("API key code contains server and key")
    func serverCode() throws {
        let code = "bambuddy://config?v=1&url=http%3A%2F%2F10.0.0.5%3A8000&key=bb_a%2Bb"
        let url = try #require(URL(string: "http://10.0.0.5:8000"))
        #expect(BambuddyQRCode(code) == .server(BambuddyServer(url: url, apiKey: "bb_a+b")))
    }

    @Test("Spool label contains the spool ID")
    func spoolCode() {
        #expect(BambuddyQRCode("https://bambuddy.example.com/inventory?spool=42") == .spool(42))
    }

    @Test("Other codes are rejected", arguments: [
        "https://example.com", "https://example.com/inventory?spool=0", "https://example.com/shop?spool=3",
        "bambuddy://config?v=2&url=http%3A%2F%2Fa&key=b", "WIFI:S:net;;", "",
    ])
    func otherCodes(code: String) {
        #expect(BambuddyQRCode(code) == nil)
    }

    @Test("Typed addresses are completed", arguments: [
        ("10.0.0.5:8000", "http://10.0.0.5:8000"),
        ("bambuddy.example.com", "https://bambuddy.example.com"),
        ("https://bambuddy.example.com/inventory", "https://bambuddy.example.com"),
    ])
    func addresses(typed: String, expected: String) {
        #expect(BambuddyServer(address: typed, apiKey: "k")?.url.absoluteString == expected)
    }
}

@Suite("Bambuddy Client")
struct BambuddyClientTests {
    private func client(
        status: Int = 200,
        body: String,
        check: @escaping @Sendable (URLRequest) -> Void = { _ in }
    ) -> BambuddyClient {
        BambuddyClient(server: BambuddyServer(url: URL(string: "http://10.0.0.5:8000")!, apiKey: "secret")) { request in
            check(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (Data(body.utf8), response)
        }
    }

    @Test("Spools are requested with the key and decoded")
    func spools() async throws {
        let body = """
        [{"id": 7, "material": "PLA", "subtype": "Matte", "color_name": null, "rgba": "FF0000FF", "brand": "Bambu Lab",
          "label_weight": 1000, "core_weight": 250, "weight_used": 850.5, "location_id": 3, "storage_location": "Regal 1",
          "created_at": "2026-12-01T10:00:00", "updated_at": "2026-12-01T10:00:00", "k_profiles": [], "archived_at": null}]
        """
        let spools = try await client(body: body) { request in
            #expect(request.value(forHTTPHeaderField: "X-API-Key") == "secret")
            #expect(request.url?.absoluteString == "http://10.0.0.5:8000/api/v1/inventory/spools?include_archived=true")
        }.spools(includeArchived: true)

        let spool = try #require(spools.first)
        #expect(spool.materialName == "PLA Matte")
        #expect(spool.remainingWeight == 149.5)
        #expect(spool.remainingPercent == 15)
        #expect(spool.isLow)
        #expect(spool.matches("bambu regal"))
        #expect(!spool.matches("bambu petg"))
    }

    @Test("An update only sends changed fields and clears emptied ones")
    func updateChanges() throws {
        let spool = try decode(#"{"id": 1, "material": "PLA", "brand": "X", "label_weight": 1000, "weight_used": 200, "note": "alt"}"#)
        let original = BambuddySpoolDraft(spool)
        var draft = original
        #expect(draft.changes(from: original).isEmpty)

        draft.note = " "
        draft.remainingWeight = 500
        #expect(draft.changes(from: original) == ["note": .null, "weight_used": .double(500)])
    }

    private func decode(_ json: String) throws -> BambuddySpool {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(BambuddySpool.self, from: Data(json.utf8))
    }

    @Test("AMS 3H slots are named like on the server")
    func rackSlotLabel() {
        #expect(BambuddySlot.label(amsId: 32, trayId: 0) == "3H-1")
        #expect(BambuddySlot.label(amsId: 32, trayId: 8) == "3H-9")
    }

    @Test("Slots of AMS, AMS HT and external spool holder")
    func slots() async throws {
        let body = """
        {"id": 1, "name": "H2C", "connected": true,
         "ams": [{"id": 1, "tray": [{"id": 2, "tray_type": "PETG", "tray_color": "00FF00FF"}]}, {"id": 128, "tray": [{"id": 0}]}],
         "vt_tray": [{"id": 254, "tray_type": ""}, {"id": 255}]}
        """
        let slots = try await client(body: body).status(printerID: 1).slots
        #expect(slots.map(\.label) == ["B3", "HT-A", "Ext", "Ext 2"])
        #expect(slots.map(\.material) == ["PETG", nil, nil, nil])
        #expect(slots.last?.amsId == 255)
        #expect(slots.last?.trayId == 1)
    }

    @Test("Errors of the server", arguments: [
        (401, #"{"detail": "Invalid"}"#, BambuddyError.unauthorized),
        (403, "{}", .forbidden),
        (404, #"{"detail": "Spool not found"}"#, .notFound),
        (400, #"{"detail": "Cannot assign an archived spool"}"#, .server(400, "Cannot assign an archived spool")),
        (422, #"{"detail": [{"msg": "Too long"}]}"#, .server(422, "Too long")),
        (200, "<html></html>", .invalidResponse),
    ])
    func errors(status: Int, body: String, expected: BambuddyError) async {
        await #expect(throws: expected) {
            try await client(status: status, body: body).spool(id: 1)
        }
    }

    @Test("Reprints wait for release unless requested otherwise", arguments: [true, false])
    func enqueue(startAutomatically: Bool) async throws {
        let item = try await client(body: #"{"id": 5, "position": 1, "status": "pending", "manual_start": true}"#) { request in
            let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            #expect(body?["archive_id"] as? Int == 3)
            #expect(body?["printer_id"] as? Int == 2)
            #expect(body?["manual_start"] as? Bool == !startAutomatically)
        }.enqueue(.archive(3), printerID: 2, startAutomatically: startAutomatically)
        #expect(item.needsRelease)
    }

    @Test("A library file is printed with its plate")
    func enqueueFile() async throws {
        _ = try await client(body: #"{"id": 5, "position": 1, "status": "pending", "manual_start": true}"#) { request in
            let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            #expect(body?["library_file_id"] as? Int == 7)
            #expect(body?["plate_id"] as? Int == 2)
            #expect(body?["archive_id"] == nil)
            #expect(body?["manual_start"] as? Bool == true)
        }.enqueue(.file(7), plate: 2, printerID: 1, startAutomatically: false)
    }

    @Test("Only sliced library files are printable")
    func library() async throws {
        let body = """
        [{"id": 1, "filename": "a.stl", "file_size": 10, "print_count": 0, "created_at": "2026-12-30T10:00:00"},
         {"id": 2, "filename": "b.gcode.3mf", "file_size": 10, "print_count": 1, "created_at": "2026-12-30T10:00:00"},
         {"id": 3, "filename": "c.3mf", "file_size": 10, "print_count": 0, "created_at": "2026-12-30T10:00:00", "print_name": "C"},
         {"id": 4, "filename": "d.3mf", "file_size": 10, "print_count": 0, "created_at": "2026-12-30T10:00:00", "print_time_seconds": 60}]
        """
        let files = try await client(body: body).files(folderID: nil)
        #expect(files.map(\.isPrintable) == [false, true, false, true])
        #expect(files.map(\.title) == ["a.stl", "b.gcode.3mf", "C", "d.3mf"])
    }

    @Test("Reordering keeps the used positions")
    func reorder() async throws {
        let items = try await client(body: """
        [{"id": 1, "position": 4, "status": "pending"}, {"id": 2, "position": 9, "status": "pending"}]
        """).queue()
        try await client(body: "{}") { request in
            let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: [[String: Int]]]
            #expect(body == ["items": [["id": 2, "position": 4], ["id": 1, "position": 9]]])
        }.reorderQueue(items.reversed())
    }

    @Test("Archive falls back to file name and estimated time")
    func archive() async throws {
        let body = """
        [{"id": 1, "filename": "a.3mf", "print_name": "", "status": "aborted", "print_time_seconds": 60, "is_favorite": false,
          "created_at": "2026-12-30T10:00:00"}]
        """
        let archives = try await client(body: body).archives(limit: 1, offset: 0)
        let archive = try #require(archives.first)
        #expect(archive.title == "a.3mf")
        #expect(archive.duration == 60)
        #expect(archive.outcome == .cancelled)
        #expect(archive.date != nil)
    }

    @Test("Virtual printers prefer the address slicers use")
    func virtualPrinters() async throws {
        let body = """
        {"printers": [
          {"id": 1, "name": "H2C", "enabled": true, "mode": "proxy", "model_name": "H2C", "serial": "X", "target_printer_id": 2,
           "bind_ip": "10.1.1.141", "remote_interface_ip": null, "access_code_set": true, "status": {"running": true, "pending_files": 0, "proxy": {"a": 1}}},
          {"id": 2, "name": "B", "enabled": false, "mode": "queue", "bind_ip": "10.0.0.1", "remote_interface_ip": "10.0.0.2", "status": {"running": false}}
        ], "models": {"O1C": "H2C"}}
        """
        let printers = try await client(body: body).virtualPrinters()
        #expect(printers.map(\.address) == ["10.1.1.141", "10.0.0.2"])
        #expect(printers.map(\.status.running) == [true, false])
    }

    @Test("Maintenance uses the unit of the task")
    func maintenance() async throws {
        func item(_ id: Int, _ name: String, _ fields: String) -> String {
            """
            {"id": \(id), "printer_id": 1, "maintenance_type_name": "\(name)", "maintenance_type_wiki_url": null, "last_performed_at": null, \(fields)}
            """
        }
        let body = """
        [{"printer_id": 1, "printer_name": "H3C", "total_print_hours": 12.5, "due_count": 1, "warning_count": 0, "maintenance_items": [
          \(item(1, "A", #""enabled": true, "interval_hours": 100, "interval_type": "hours", "hours_until_due": 25, "is_due": false, "is_warning": false"#)),
          \(item(2, "B", #""enabled": true, "interval_hours": 30, "interval_type": "days", "hours_until_due": 0, "days_until_due": -3, "is_due": true, "is_warning": false"#)),
          \(item(3, "C", #""enabled": false, "interval_hours": 10, "interval_type": "prints", "hours_until_due": 0, "count_until_due": 4, "is_due": true, "is_warning": false"#))
        ]}]
        """
        let items = try await client(body: body).maintenance()[0].sortedItems
        #expect(items.map(\.name) == ["B", "A", "C"])
        #expect(items.map(\.remaining) == [-3, 25, 4])
        #expect(items.map(\.progress) == [1, 0.75, 0.6])
    }

    @Test("Statistics name printers and ignore cancelled prints in the success rate")
    func statistics() async throws {
        let body = """
        {"total_prints": 10, "successful_prints": 6, "failed_prints": 2, "cancelled_prints": 2, "total_print_time_hours": 5.5,
         "total_filament_grams": 1200, "total_cost": 24.5, "prints_by_filament_type": {"PLA": 7, "PETG": 3},
         "prints_by_printer": {"1": 4, "2": 6}, "printer_names": {"2": "H2C"}}
        """
        let start = try #require(ISO8601DateFormatter().date(from: "2026-12-30T23:30:00Z"))
        let zone = try #require(TimeZone(identifier: "Europe/Berlin"))
        let statistics = try await client(body: body) { request in
            #expect(request.url?.query()?.contains("date_from=2026-12-31") == true)
        }.statistics(from: start, timeZone: zone)
        #expect(statistics.successRate == 0.75)
        #expect(statistics.filamentTypes.map(\.name) == ["PLA", "PETG"])
        #expect(statistics.printers.map(\.name) == ["H2C", "#1"])
    }

    @Test("Timestamps without a time zone are UTC")
    func dates() {
        let expected = Date(timeIntervalSince1970: 1_798_624_800)
        #expect(BambuddyDate.parse("2026-12-30T10:00:00") == expected)
        #expect(BambuddyDate.parse("2026-12-30T10:00:00Z") == expected)
        #expect(BambuddyDate.parse("2026-12-30T11:00:00+01:00") == expected)
        #expect(BambuddyDate.parse("2026-12-30T10:00:00.500000") != nil)
    }
}
