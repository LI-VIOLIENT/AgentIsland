import Foundation

public struct FileSignature: Equatable {
    public let fileSize: UInt64
    public let modifiedAt: Date

    public static func of(path: String) -> FileSignature? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let fileSize = attrs[.size] as? UInt64,
              let modifiedAt = attrs[.modificationDate] as? Date else {
            return nil
        }
        return FileSignature(fileSize: fileSize, modifiedAt: modifiedAt)
    }
}

public final class ParsedFileCache<Value> {
    private struct Entry {
        let signature: FileSignature
        let value: Value
        var lastAccessed: UInt64
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var clock: UInt64 = 0
    private let maxEntries: Int

    public init(maxEntries: Int = 128) {
        self.maxEntries = maxEntries
    }

    public func getIfUnchanged(path: String, signature: FileSignature) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        guard var existing = entries[path], existing.signature == signature else {
            return nil
        }
        clock &+= 1
        existing.lastAccessed = clock
        entries[path] = existing
        return existing.value
    }

    public func set(_ value: Value, path: String, signature: FileSignature) {
        lock.lock()
        defer { lock.unlock() }
        clock &+= 1
        entries[path] = Entry(signature: signature, value: value, lastAccessed: clock)
        if entries.count > maxEntries {
            let overflow = entries.count - maxEntries
            let sortedKeys = entries.sorted { $0.value.lastAccessed < $1.value.lastAccessed }.prefix(overflow).map(\.key)
            for k in sortedKeys {
                entries.removeValue(forKey: k)
            }
        }
    }
}

public struct FileHeadTailSnapshot {
    public let headLines: [String]
    public let tailLines: [String]
    public let fileSize: UInt64
    public let modifiedAt: Date?
}

public enum FileTailReader {
    public static func readHeadAndTail(
        path: String,
        headBytes: Int = 16_384,
        tailBytes: Int = 131_072
    ) -> FileHeadTailSnapshot? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let fileSize = attrs[.size] as? UInt64,
              let handle = FileHandle(forReadingAtPath: path) else {
            return nil
        }
        defer { try? handle.close() }
        let modifiedAt = attrs[.modificationDate] as? Date

        if fileSize == 0 {
            return FileHeadTailSnapshot(headLines: [], tailLines: [], fileSize: 0, modifiedAt: modifiedAt)
        }

        if fileSize <= UInt64(headBytes + tailBytes) {
            let data = (try? handle.readToEnd()) ?? Data()
            let lines = splitLines(data, dropLeadingPartial: false, dropTrailingPartial: false)
            return FileHeadTailSnapshot(
                headLines: lines,
                tailLines: lines,
                fileSize: fileSize,
                modifiedAt: modifiedAt
            )
        }

        let headData = (try? handle.read(upToCount: headBytes)) ?? Data()
        let headLines = splitLines(headData, dropLeadingPartial: false, dropTrailingPartial: true)

        let tailOffset = fileSize - UInt64(tailBytes)
        do {
            try handle.seek(toOffset: tailOffset)
        } catch {
            return FileHeadTailSnapshot(
                headLines: headLines,
                tailLines: [],
                fileSize: fileSize,
                modifiedAt: modifiedAt
            )
        }
        let tailData = (try? handle.readToEnd()) ?? Data()
        let tailLines = splitLines(tailData, dropLeadingPartial: tailOffset > 0, dropTrailingPartial: false)

        return FileHeadTailSnapshot(
            headLines: headLines,
            tailLines: tailLines,
            fileSize: fileSize,
            modifiedAt: modifiedAt
        )
    }

    public static func readTailLines(path: String, maxBytes: Int = 131_072) -> (lines: [String], modifiedAt: Date?)? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let fileSize = attrs[.size] as? UInt64,
              let handle = FileHandle(forReadingAtPath: path) else {
            return nil
        }
        defer { try? handle.close() }
        let modifiedAt = attrs[.modificationDate] as? Date
        if fileSize == 0 {
            return ([], modifiedAt)
        }
        let offset = fileSize > UInt64(maxBytes) ? (fileSize - UInt64(maxBytes)) : 0
        if offset > 0 {
            try? handle.seek(toOffset: offset)
        }
        let data = (try? handle.readToEnd()) ?? Data()
        let lines = splitLines(data, dropLeadingPartial: offset > 0, dropTrailingPartial: false)
        return (lines, modifiedAt)
    }

    private static func splitLines(
        _ data: Data,
        dropLeadingPartial: Bool,
        dropTrailingPartial: Bool
    ) -> [String] {
        guard !data.isEmpty else { return [] }
        let text = String(decoding: data, as: UTF8.self)
        var lines = text.components(separatedBy: .newlines)
        if dropLeadingPartial, !lines.isEmpty {
            lines.removeFirst()
        }
        if dropTrailingPartial, !lines.isEmpty {
            lines.removeLast()
        }
        return lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }
}

public enum DateParser {
    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoStandard: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let sqliteTimestampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSXXXXX"
        return f
    }()

    private static let sqliteTimestampFormatterShort: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd HH:mm:ssXXXXX"
        return f
    }()

    public static func parse(_ raw: String?) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if let d = isoFractional.date(from: raw) { return d }
        if let d = isoStandard.date(from: raw) { return d }
        if let d = sqliteTimestampFormatter.date(from: raw) { return d }
        if let d = sqliteTimestampFormatterShort.date(from: raw) { return d }
        if raw.contains(" ") {
            let isoCandidate = raw.replacingOccurrences(of: " ", with: "T")
            if let d = isoFractional.date(from: isoCandidate) { return d }
            if let d = isoStandard.date(from: isoCandidate) { return d }
        }
        return nil
    }
}
