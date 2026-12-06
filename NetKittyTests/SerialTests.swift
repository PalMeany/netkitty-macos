import Foundation
import XCTest

@testable import NetKittyLogic

/// Serial connections, with no port ever opened: ports are listed by a fake, and sessions
/// run on fake terminals.
@MainActor
final class SerialTests: XCTestCase {
    private func port(_ path: String, product: String? = nil, manufacturer: String? = nil) -> SerialPortRecord {
        SerialPortRecord(
            path: path, kind: .usb, vendorId: 0x0403, productId: 0x6001, serialNumber: nil,
            manufacturer: manufacturer, product: product)
    }

    func testFormRoundTripKeepsWhatItDoesNotEdit() {
        var saved = SerialHostRecord(id: "s1", label: "Console", path: "/dev/cu.usbserial-1410")
        saved.tags = ["lab"]
        saved.notes = "rack 3"
        saved.groupId = "g1"
        saved.parity = "mark"
        var form = SerialForm(saved)
        XCTAssertEqual(form.parity, "mark", "a value from a newer version stays")
        form.baudRate = 115_200
        form.localEcho = true
        let record = form.record(updating: saved)
        XCTAssertEqual(record.id, "s1")
        XCTAssertEqual(record.tags, ["lab"])
        XCTAssertEqual(record.notes, "rack 3")
        XCTAssertEqual(record.groupId, "g1")
        XCTAssertEqual(record.baudRate, 115_200)
        XCTAssertTrue(record.localEcho)
        XCTAssertEqual(record.parity, "mark")
        XCTAssertEqual(SerialForm.parityTitle("mark"), "mark (not known here)")
    }

    func testValidationAndLabels() {
        var form = SerialForm()
        XCTAssertFalse(form.isValid, "a port is needed")
        form.path = " /dev/cu.usbmodem101 "
        XCTAssertTrue(form.isValid)
        XCTAssertEqual(form.resolvedLabel, "usbmodem101")
        XCTAssertEqual(form.settings.path, "/dev/cu.usbmodem101")
        form.baudRate = 0
        XCTAssertFalse(form.isValid)
        form.baudRate = 9600
        form.dataBits = 9
        XCTAssertFalse(form.isValid)
        form.dataBits = 7
        form.label = "  Router console "
        XCTAssertEqual(form.record().label, "Router console")
    }

    func testBaudChoicesIncludeTheCurrentRate() {
        XCTAssertEqual(SerialForm.baudChoices(common: [9600, 115_200], current: 74_880), [9600, 74_880, 115_200])
        XCTAssertEqual(SerialForm.baudChoices(common: [], current: 9600), SerialForm.fallbackBaudRates)
        XCTAssertTrue(commonBaudRates().contains(115_200), "the core's list has the usual rates")
    }

    func testLineSummary() {
        var record = SerialHostRecord(id: nil, label: "x", path: "/dev/cu.x", baudRate: 115_200)
        XCTAssertEqual(record.lineSummary, "115200 8N1")
        record.parity = "even"
        record.dataBits = 7
        record.stopBits = 2
        XCTAssertEqual(record.subtitle, "serial, 115200 7E2")
    }

    func testPortNamesAreShortAndPlain() {
        XCTAssertEqual(port("/dev/cu.usbserial-1410").title, "usbserial-1410")
        let named = port("/dev/cu.usbserial-A1", product: "FT232R\nUSB UART", manufacturer: "FTDI")
        XCTAssertEqual(named.title, "FT232R USB UART", "a device's own name is kept to one line")
        XCTAssertEqual(named.detail, "/dev/cu.usbserial-A1 · FTDI · USB")
    }

    func testPortListUsesItsListerAndShowsFailures() {
        var result: Result<[SerialPortRecord], Error> = .success([port("/dev/cu.b"), port("/dev/cu.a")])
        let list = SerialPortList { try result.get() }
        list.refresh()
        XCTAssertEqual(list.ports.map(\.path), ["/dev/cu.a", "/dev/cu.b"])
        XCTAssertNil(list.error)
        result = .failure(CoreError.SerialFailed(reason: "no IOKit"))
        list.refresh()
        XCTAssertTrue(list.ports.isEmpty)
        XCTAssertNotNil(list.error)
    }

    func testSavedSerialConnectionsListAndRoute() async throws {
        let app = try await makeUnlockedApp()
        var group = GroupRecord.draft()
        group.name = "Lab"
        let lab = try app.vault.save(group)
        var form = SerialForm()
        form.path = "/dev/cu.usbserial-1410"
        form.baudRate = 115_200
        form.label = "Switch console"
        var record = form.record()
        record.groupId = lab
        let id = try app.vault.save(record)
        XCTAssertEqual(app.vault.serialHost(id)?.baudRate, 115_200)

        XCTAssertTrue(app.vault.listing(in: nil, search: "").serials.isEmpty, "it sits in its group")
        XCTAssertEqual(app.vault.listing(in: lab, search: "").serials.map(\.itemId), [id])
        XCTAssertEqual(app.vault.listing(in: nil, search: "switch").serials.map(\.itemId), [id], "search looks everywhere")
        XCTAssertEqual(app.vault.listing(in: nil, search: "usbserial").serials.count, 1)
        XCTAssertTrue(app.vault.listing(in: nil, search: "web").serials.isEmpty)

        guard case .stream(let target) = app.pool.route(for: id) else { return XCTFail("not a stream") }
        XCTAssertEqual(target.kind, .serial)
        XCTAssertEqual(target.history.protocolName, "serial")
        XCTAssertEqual(target.history.hostLabel, "Switch console")

        try app.vault.delete(id)
        XCTAssertNil(app.vault.serialHost(id))
    }

    func testCoreRefusesSettingsNoPortTakes() async throws {
        let app = try await makeUnlockedApp()
        let bad = SerialHostRecord(id: nil, label: "bad", path: "/dev/cu.nothing", dataBits: 9)
        XCTAssertThrowsError(try app.vault.save(bad))
    }

    func testQuickSerialRoute() async throws {
        let app = try await makeUnlockedApp()
        var form = SerialForm()
        form.path = "/dev/cu.usbmodem1"
        let id = app.pool.registerSerial(form.settings, label: form.resolvedLabel)
        XCTAssertEqual(app.pool.directLabel(id), "usbmodem1")
        guard case .stream(let target) = app.pool.route(for: id) else { return XCTFail() }
        XCTAssertEqual(target.kind, .serial)
        XCTAssertNil(target.history.quickConnect)
    }

    func testSerialSessionRunsOnAFakePort() async throws {
        let streams = FakeStreams()
        let history = ConnectionHistory(fileURL: nil)
        let pool = ConnectionPool()
        pool.history = history
        let screen = RecordingScreen()
        let model = TerminalSessionModel(hostId: "s1", hostLabel: "Console", pool: pool, screen: screen)
        model.routeOverride = { _ in .stream(streams.target(kind: .serial, hostId: "s1", label: "Console")) }
        await model.start()
        XCTAssertEqual(model.transport, .serial)
        XCTAssertEqual(model.phase, .running)
        XCTAssertEqual(history.records.first?.protocolText, "serial")
        let delegate = try XCTUnwrap(streams.delegate)
        Task.detached { delegate.onClosed(exitStatus: nil) }
        await waitUntil { model.phase == .lost }
        XCTAssertEqual(model.phase, .lost, "pulling the device out drops the session")
        XCTAssertEqual(history.records.first?.outcome, .dropped)
    }
}
