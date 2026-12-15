// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Number and date formatting for the capture files.
enum CaptureFormat {
    static func fixed(_ value: Double, _ decimals: Int) -> String {
        String(format: "%.\(decimals)f", value)
    }

    /// Fixed notation without the sign of a negative number that rounds to zero.
    static func num(_ value: Double, _ decimals: Int) -> String {
        let text = fixed(value, decimals)
        if text.hasPrefix("-"), text.dropFirst().allSatisfy({ $0 == "0" || $0 == "." }) {
            return String(text.dropFirst())
        }
        return text
    }

    /// Fixed notation rounded half away from zero, the rule of ANSI/IES TM-30-24 section 4.8 for reported values.
    static func rounded(_ value: Double, _ decimals: Int) -> String {
        let scale = pow(10.0, Double(decimals))
        return num((value * scale).rounded() / scale, decimals)
    }

    /// Six significant digits, as a plain number in running text.
    static func general(_ value: Double) -> String {
        String(format: "%g", value)
    }

    /// The shortest digits that read back as the same double, in exponent form below 1e-4 and from 1e21. The value
    /// must be finite.
    static func shortest(_ value: Double) -> String {
        shortest(value, exponentForm: true)
    }

    /// The shortest digits that read back as the same double, never in exponent form, as xsd:decimal requires. The
    /// value must be finite.
    static func decimal(_ value: Double) -> String {
        shortest(value, exponentForm: false)
    }

    private static func shortest(_ value: Double, exponentForm: Bool) -> String {
        precondition(value.isFinite, "only a finite number has decimal digits")
        if value == 0 {
            return value.sign == .minus ? "-0" : "0"
        }
        var digits = ""
        var exponent = 0
        for precision in 1...17 {
            let text = String(format: "%.\(precision - 1)e", abs(value))
            if precision == 17 || Double(text) == abs(value) {
                let parts = text.split(separator: "e")
                digits = parts[0].filter { $0 != "." }
                while digits.count > 1, digits.hasSuffix("0") {
                    digits.removeLast()
                }
                exponent = Int(parts[1])!
                break
            }
        }
        let sign = value < 0 ? "-" : ""
        let pointPosition = exponent + 1
        if exponentForm && (pointPosition <= -4 || pointPosition > 21) {
            let mantissa = digits.count > 1 ? "\(digits.first!).\(digits.dropFirst())" : digits
            let magnitude = String(format: "%02d", abs(exponent))
            return "\(sign)\(mantissa)e\(exponent < 0 ? "-" : "+")\(magnitude)"
        }
        if pointPosition <= 0 {
            return "\(sign)0.\(String(repeating: "0", count: -pointPosition))\(digits)"
        }
        if digits.count <= pointPosition {
            return "\(sign)\(digits)\(String(repeating: "0", count: pointPosition - digits.count))"
        }
        let whole = digits.prefix(pointPosition)
        return "\(sign)\(whole).\(digits.dropFirst(pointPosition))"
    }

    static func hex(_ color: RGB) -> String {
        String(format: "#%02x%02x%02x", color.red, color.green, color.blue)
    }

    static func htmlEscaped(_ text: String) -> String {
        var result = ""
        for character in text {
            switch character {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            default: result.append(character)
            }
        }
        return result
    }

    /// Text for XML element content: the markup characters escaped, a carriage return written as a character
    /// reference, because a parser reads a literal one as a line feed, and each character that XML 1.0 forbids, such
    /// as a control character from a device ID, replaced with U+FFFD.
    static func xmlEscaped(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\r": result += "&#13;"
            case "\t", "\n": result.unicodeScalars.append(scalar)
            case _ where scalar.value < 0x20 || scalar.value == 0xFFFE || scalar.value == 0xFFFF:
                result += "\u{FFFD}"
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// ISO 8601 in UTC to the second, such as 2026-01-02T03:04:05Z: the XML dateTime form ANSI/IES TM-27-20 shows.
    static func isoSeconds(_ date: Date) -> String {
        let (c, _) = components(date)
        return String(format: "%04d-%02d-%02dT%02d:%02d:%02dZ", c.year!, c.month!, c.day!, c.hour!, c.minute!, c.second!)
    }

    private static func components(_ date: Date) -> (DateComponents, Int) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let milliseconds = Int((date.timeIntervalSince1970 * 1000).rounded(.down)) % 1000
        let whole = Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded(.down) / 1000)
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: whole)
        return (parts, (milliseconds + 1000) % 1000)
    }

    /// ISO 8601 in UTC with milliseconds, such as 2026-01-02T03:04:05.006Z.
    static func iso(_ date: Date) -> String {
        let (c, ms) = components(date)
        return String(
            format: "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ", c.year!, c.month!, c.day!, c.hour!, c.minute!, c.second!, ms)
    }

    /// The date part of a capture folder's name, such as 20260102-030405-006.
    static func folderStamp(_ date: Date) -> String {
        let (c, ms) = components(date)
        return String(
            format: "%04d%02d%02d-%02d%02d%02d-%03d", c.year!, c.month!, c.day!, c.hour!, c.minute!, c.second!, ms)
    }
}

/// A JSON value written with sorted object keys, four spaces per level and a newline after the last brace.
indirect enum CaptureJSON {
    case null
    case bool(Bool)
    case integer(Int)
    case number(Double)
    case string(String)
    case array([CaptureJSON])
    case object([String: CaptureJSON])

    func serialized() -> String {
        var text = ""
        write(into: &text, level: 0)
        return text + "\n"
    }

    private func write(into text: inout String, level: Int) {
        let inner = String(repeating: " ", count: 4 * (level + 1))
        let outer = String(repeating: " ", count: 4 * level)
        switch self {
        case .null:
            text += "null"
        case .bool(let value):
            text += value ? "true" : "false"
        case .integer(let value):
            text += String(value)
        case .number(let value):
            text += value.isFinite ? CaptureFormat.shortest(value) : "null"
        case .string(let value):
            text += Self.quoted(value)
        case .array(let values):
            text += "[\n"
            for (index, value) in values.enumerated() {
                text += inner
                value.write(into: &text, level: level + 1)
                text += index + 1 < values.count ? ",\n" : "\n"
            }
            text += outer + "]"
        case .object(let members):
            text += "{\n"
            let keys = members.keys.sorted { Array($0.utf16).lexicographicallyPrecedes(Array($1.utf16)) }
            for (index, key) in keys.enumerated() {
                text += inner + Self.quoted(key) + ": "
                members[key]!.write(into: &text, level: level + 1)
                text += index + 1 < keys.count ? ",\n" : "\n"
            }
            text += outer + "}"
        }
    }

    private static func quoted(_ value: String) -> String {
        var result = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\u{08}": result += "\\b"
            case "\u{0C}": result += "\\f"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            default:
                if scalar.value < 0x20 {
                    result += String(format: "\\u%04x", scalar.value)
                } else {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result + "\""
    }
}
