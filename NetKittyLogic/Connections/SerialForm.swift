import Foundation

extension SerialHostRecord: VaultItem {}

/// The Serial sheet's settings, as typed. Values a newer version wrote for parity or flow
/// control are kept as they are.
struct SerialForm: Equatable, Sendable {
    var label = ""
    var path = ""
    var baudRate: UInt32 = 9600
    var dataBits: UInt8 = 8
    var parity = "none"
    var stopBits: UInt8 = 1
    var flowControl = "none"
    var localEcho = false

    static let dataBitsChoices: [UInt8] = [5, 6, 7, 8]
    static let stopBitsChoices: [UInt8] = [1, 2]
    static let parityChoices: [(String, String)] = [("none", "None"), ("odd", "Odd"), ("even", "Even")]
    static let flowChoices: [(String, String)] = [
        ("none", "None"), ("software", "XON/XOFF"), ("hardware", "RTS/CTS"),
    ]
    /// What a picker offers when the core can't say.
    static let fallbackBaudRates: [UInt32] = [300, 1200, 2400, 4800, 9600, 19200, 38400, 57600, 115200, 230400]

    init() {}

    init(_ record: SerialHostRecord) {
        label = record.label
        path = record.path
        baudRate = record.baudRate
        dataBits = record.dataBits
        parity = record.parity
        stopBits = record.stopBits
        flowControl = record.flowControl
        localEcho = record.localEcho
    }

    var isValid: Bool {
        !path.trimmingCharacters(in: .whitespaces).isEmpty && baudRate > 0
            && Self.dataBitsChoices.contains(dataBits) && Self.stopBitsChoices.contains(stopBits)
    }

    /// For opening the port without saving it.
    var settings: SerialSettings {
        SerialSettings(
            path: path.trimmingCharacters(in: .whitespaces), baudRate: baudRate, dataBits: dataBits,
            parity: parity, stopBits: stopBits, flowControl: flowControl, localEcho: localEcho)
    }

    /// The label to save under: the one typed, else the device's short name.
    var resolvedLabel: String {
        let typed = label.trimmingCharacters(in: .whitespaces)
        return typed.isEmpty ? SerialPortRecord.shortName(path.trimmingCharacters(in: .whitespaces)) : typed
    }

    /// A record to save: `existing` with these settings, so its group, tags, notes and
    /// anything a newer version wrote stay, or a new one.
    func record(updating existing: SerialHostRecord? = nil) -> SerialHostRecord {
        var record = existing ?? SerialHostRecord(id: nil, label: "", path: "")
        record.label = resolvedLabel
        record.path = path.trimmingCharacters(in: .whitespaces)
        record.baudRate = baudRate
        record.dataBits = dataBits
        record.parity = parity
        record.stopBits = stopBits
        record.flowControl = flowControl
        record.localEcho = localEcho
        return record
    }

    /// The baud rates to offer: the core's list, with the current rate if it is another.
    static func baudChoices(common: [UInt32], current: UInt32) -> [UInt32] {
        var rates = common.isEmpty ? fallbackBaudRates : common
        if current > 0, !rates.contains(current) { rates.append(current) }
        return rates.sorted()
    }

    static func parityTitle(_ value: String) -> String {
        parityChoices.first { $0.0 == value }?.1 ?? "\(value) (not known here)"
    }

    static func flowTitle(_ value: String) -> String {
        flowChoices.first { $0.0 == value }?.1 ?? "\(value) (not known here)"
    }
}

extension SerialHostRecord {
    /// "115200 8N1", as serial settings are usually written.
    var lineSummary: String {
        let parityLetter: String
        switch parity {
        case "none": parityLetter = "N"
        case "odd": parityLetter = "O"
        case "even": parityLetter = "E"
        default: parityLetter = "?"
        }
        return "\(baudRate) \(dataBits)\(parityLetter)\(stopBits)"
    }

    /// The card's second line.
    var subtitle: String { "serial, \(lineSummary)" }
}

extension SerialPortRecord {
    /// `usbserial-1410` for `/dev/cu.usbserial-1410`.
    static func shortName(_ path: String) -> String {
        let name = (path as NSString).lastPathComponent
        return name.hasPrefix("cu.") ? String(name.dropFirst(3)) : name
    }

    /// What the list shows first: the product, else the device's short name.
    var title: String {
        if let product, !product.trimmingCharacters(in: .whitespaces).isEmpty {
            return UntrustedText.singleLine(product, limit: 60)
        }
        return Self.shortName(path)
    }

    /// The path, then who made it and its kind.
    var detail: String {
        var parts = [path]
        if let manufacturer, !manufacturer.trimmingCharacters(in: .whitespaces).isEmpty {
            parts.append(UntrustedText.singleLine(manufacturer, limit: 60))
        }
        switch kind {
        case .usb: parts.append("USB")
        case .bluetooth: parts.append("Bluetooth")
        case .pci: parts.append("PCI")
        case .unknown: break
        }
        return parts.joined(separator: " · ")
    }
}

/// The serial ports on this Mac, for the sheet. Listing opens nothing.
@MainActor
@Observable
final class SerialPortList {
    private(set) var ports: [SerialPortRecord] = []
    private(set) var error: String?
    @ObservationIgnored private let lister: () throws -> [SerialPortRecord]

    init(lister: @escaping () throws -> [SerialPortRecord] = { try listSerialPorts() }) {
        self.lister = lister
    }

    func refresh() {
        do {
            ports = try lister().sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            error = nil
        } catch {
            ports = []
            self.error = error.displayMessage
        }
    }
}
