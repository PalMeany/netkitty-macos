import Foundation

/// Fields NetKitty keeps in a record's `extraJson`. The core stores that JSON as it is and
/// other clients pass it through, so these need no schema change.
enum ExtraFields {
    /// A trimmed, non-empty string under `key`, or nil.
    static func string(_ key: String, in json: String) -> String? {
        guard let value = object(json)[key] as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The JSON with `key` set, or removed when the value is nil or blank. Other keys stay.
    static func setting(_ key: String, to value: String?, in json: String) -> String {
        var object = object(json)
        let trimmed = value?.trimmingCharacters(in: .whitespaces) ?? ""
        object[key] = trimmed.isEmpty ? nil : trimmed
        guard !object.isEmpty else { return "" }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
            let text = String(data: data, encoding: .utf8)
        else { return json }
        return text
    }

    private static func object(_ json: String) -> [String: Any] {
        guard let data = json.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [:] }
        return object
    }
}

extension HostRecord {
    static let terminalThemeKey = "netkittyTerminalTheme"

    /// The terminal theme this host always opens with, instead of the one in Settings.
    var terminalThemeId: String? {
        get { ExtraFields.string(Self.terminalThemeKey, in: extraJson) }
        set { extraJson = ExtraFields.setting(Self.terminalThemeKey, to: newValue, in: extraJson) }
    }
}
