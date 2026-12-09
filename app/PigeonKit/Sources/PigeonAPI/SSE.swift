import Foundation

/// One dispatched Server-Sent Event.
struct SSEMessage: Sendable, Equatable {
    var event: String?
    var data: String
    var id: String?
}

/// Splits a byte stream into lines on `\n`, stripping a trailing `\r`, and keeps empty lines.
/// `URLSession.AsyncBytes.lines` drops empty lines, which are the SSE dispatch markers, so it cannot be used here.
struct SSELineSplitter: Sendable {
    private var buffer: [UInt8] = []

    mutating func feed(_ byte: UInt8) -> String? {
        guard byte == UInt8(ascii: "\n") else {
            buffer.append(byte)
            return nil
        }
        if buffer.last == UInt8(ascii: "\r") { buffer.removeLast() }
        defer { buffer.removeAll(keepingCapacity: true) }
        return String(decoding: buffer, as: UTF8.self)
    }

    /// Remaining partial line at end of stream.
    mutating func flush() -> String? {
        guard !buffer.isEmpty else { return nil }
        defer { buffer.removeAll() }
        return String(decoding: buffer, as: UTF8.self)
    }
}

/// Line-level SSE parser (WHATWG event-stream rules): fields `event`, `data`, `id`; `:` comments; blank line dispatches.
struct SSEParser: Sendable {
    private var event: String?
    private var dataLines: [String] = []
    private var id: String?

    mutating func feed(line: String) -> SSEMessage? {
        if line.isEmpty { return dispatch() }
        if line.hasPrefix(":") { return nil }

        let field: Substring
        var value: Substring
        if let colon = line.firstIndex(of: ":") {
            field = line[..<colon]
            value = line[line.index(after: colon)...]
            if value.first == " " { value = value.dropFirst() }
        } else {
            field = Substring(line)
            value = ""
        }
        switch field {
        case "event": event = String(value)
        case "data": dataLines.append(String(value))
        case "id": id = String(value)
        default: break // `retry` and unknown fields are ignored
        }
        return nil
    }

    /// Dispatches a pending event at end of stream.
    mutating func finish() -> SSEMessage? { dispatch() }

    private mutating func dispatch() -> SSEMessage? {
        defer { event = nil; dataLines = [] }
        guard event != nil || !dataLines.isEmpty else { return nil }
        return SSEMessage(event: event, data: dataLines.joined(separator: "\n"), id: id)
    }
}
