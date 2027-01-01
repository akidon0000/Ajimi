import Foundation

/// plist の値。UserDefaults と Keychain の属性の表示に使う。
public indirect enum PlistValue: Sendable, Hashable, Codable {
    case string(String)
    case integer(Int64)
    case double(Double)
    case bool(Bool)
    case date(Date)
    case data(Data)
    case array([PlistValue])
    case dictionary([String: PlistValue])
    case null

    /// ヘルパーとエージェントが出す型付きの JSON（{"type": ..., "value": ...}）から作る。
    init(tagged object: Any) {
        guard let dictionary = object as? [String: Any], let type = dictionary["type"] as? String else {
            self = .null
            return
        }
        let value = dictionary["value"]
        switch type {
        case "string":
            self = .string(value as? String ?? "")
        case "bool":
            self = .bool((value as? NSNumber)?.boolValue ?? false)
        case "number":
            let number = value as? NSNumber ?? 0
            self = (dictionary["integer"] as? Bool ?? false) ? .integer(number.int64Value) : .double(number.doubleValue)
        case "date":
            self = .date(Date(timeIntervalSince1970: (value as? NSNumber)?.doubleValue ?? 0))
        case "data":
            self = .data(Data(base64Encoded: value as? String ?? "") ?? Data())
        case "array":
            self = .array((value as? [Any] ?? []).map(PlistValue.init(tagged:)))
        case "dictionary":
            self = .dictionary((value as? [String: Any] ?? [:]).mapValues(PlistValue.init(tagged:)))
        default:
            self = .null
        }
    }

    /// plist ファイルから読んだ値から作る。
    init(plist object: Any) {
        switch object {
        case let value as String: self = .string(value)
        case let value as Date: self = .date(value)
        case let value as Data: self = .data(value)
        case let value as [Any]: self = .array(value.map(PlistValue.init(plist:)))
        case let value as [String: Any]: self = .dictionary(value.mapValues(PlistValue.init(plist:)))
        case let value as NSNumber:
            if CFGetTypeID(value) == CFBooleanGetTypeID() {
                self = .bool(value.boolValue)
            } else if CFNumberIsFloatType(value) {
                self = .double(value.doubleValue)
            } else {
                self = .integer(value.int64Value)
            }
        default: self = .null
        }
    }

    public var typeName: String {
        switch self {
        case .string: "String"
        case .integer: "Integer"
        case .double: "Double"
        case .bool: "Boolean"
        case .date: "Date"
        case .data: "Data"
        case .array: "Array"
        case .dictionary: "Dictionary"
        case .null: "Null"
        }
    }

    /// 一行の要約。
    public var summary: String {
        switch self {
        case let .string(value): value
        case let .integer(value): String(value)
        case let .double(value): String(value)
        case let .bool(value): value ? "true" : "false"
        case let .date(value): value.formatted(date: .numeric, time: .standard)
        case let .data(value): Self.describe(data: value)
        case let .array(values): "\(values.count) items"
        case let .dictionary(values): "\(values.count) keys"
        case .null: "null"
        }
    }

    public var children: [(key: String, value: PlistValue)]? {
        switch self {
        case let .array(values): values.enumerated().map { ("[\($0.offset)]", $0.element) }
        case let .dictionary(values): values.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        default: nil
        }
    }

    /// データが UTF-8 の文字列や plist なら中身を見せる。
    static func describe(data: Data) -> String {
        if let text = String(data: data, encoding: .utf8), !text.isEmpty, text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) || $0 == "\n" }) {
            return text
        }
        let hex = data.prefix(32).map { String(format: "%02x", $0) }.joined(separator: " ")
        return "\(data.count) bytes \(hex)\(data.count > 32 ? " …" : "")"
    }

    /// JSON にできる素の値（MCP の出力用）。
    public var jsonObject: Any {
        switch self {
        case let .string(value): value
        case let .integer(value): value
        case let .double(value): value
        case let .bool(value): value
        case let .date(value): ISO8601DateFormatter().string(from: value)
        case let .data(value): Self.describe(data: value)
        case let .array(values): values.map(\.jsonObject)
        case let .dictionary(values): values.mapValues(\.jsonObject)
        case .null: NSNull()
        }
    }
}
