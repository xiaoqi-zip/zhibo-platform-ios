import Foundation

extension KeyedDecodingContainer {
    func decodeFlexibleString(forKey key: Key) throws -> String {
        if let value = try? decode(String.self, forKey: key) {
            return value
        }
        if let value = try? decode(Int.self, forKey: key) {
            return String(value)
        }
        if let value = try? decode(Int64.self, forKey: key) {
            return String(value)
        }
        if let value = try? decode(Double.self, forKey: key) {
            return String(value)
        }
        throw DecodingError.typeMismatch(
            String.self,
            .init(codingPath: [key], debugDescription: "需要字符串或可转换为字符串的标识")
        )
    }

    func decodeFlexibleStringIfPresent(forKey key: Key) -> String? {
        guard contains(key), (try? decodeNil(forKey: key)) == false else {
            return nil
        }
        return try? decodeFlexibleString(forKey: key)
    }

    func decodeStringArray(forKey key: Key) throws -> [String] {
        if let values = try? decode([String].self, forKey: key) {
            return values
        }
        if let value = try? decode(String.self, forKey: key) {
            return value
                .split(whereSeparator: { $0 == "\r" || $0 == "\n" || $0 == "；" || $0 == ";" })
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        throw DecodingError.typeMismatch(
            [String].self,
            .init(codingPath: [key], debugDescription: "需要字符串数组或分号分隔文本")
        )
    }

    func decodeMilliseconds(forKey key: Key) throws -> Int64 {
        if let value = try? decode(Int64.self, forKey: key) {
            return value
        }
        if let value = try? decode(Double.self, forKey: key) {
            return Int64(value)
        }
        if let value = try? decode(String.self, forKey: key) {
            if let milliseconds = Int64(value) {
                return milliseconds
            }
            let formatter = ISO8601DateFormatter()
            if let date = formatter.date(from: value) {
                return date.unixMilliseconds
            }
            formatter.formatOptions.insert(.withFractionalSeconds)
            if let date = formatter.date(from: value) {
                return date.unixMilliseconds
            }
        }
        throw DecodingError.typeMismatch(
            Int64.self,
            .init(codingPath: [key], debugDescription: "时间戳必须是 Unix 毫秒或 ISO8601 字符串")
        )
    }

    func decodeMillisecondsIfPresent(forKey key: Key) -> Int64? {
        guard contains(key), (try? decodeNil(forKey: key)) == false else {
            return nil
        }
        return try? decodeMilliseconds(forKey: key)
    }
}

extension Int64 {
    var unixMillisecondsDate: Date {
        Date(timeIntervalSince1970: Double(self) / 1_000)
    }
}

extension Date {
    var unixMilliseconds: Int64 {
        Int64((timeIntervalSince1970 * 1_000).rounded())
    }
}
