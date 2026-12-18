/// One server-sent event.
struct SSEEvent: Sendable, Hashable {
    /// The `event:` name, if the event had one.
    let name: String?
    /// The `data:` lines, joined with newlines.
    let data: String
}

/// Turns the lines of a server-sent event stream into events.
///
/// Feed it one line at a time, with the line break already removed. A blank line ends an event. Lines that
/// start with a colon are comments, and fields it doesn't use (`id`, `retry`) are ignored.
struct SSEParser: Sendable {
    private var name: String?
    private var dataLines: [String] = []

    /// Reads one line, and returns the event it completes, if any.
    mutating func feed(_ rawLine: String) -> SSEEvent? {
        let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
        if line.isEmpty { return dispatch() }
        if line.hasPrefix(":") { return nil }
        let field: Substring
        var value: Substring
        if let colon = line.firstIndex(of: ":") {
            field = line[..<colon]
            value = line[line.index(after: colon)...]
            if value.hasPrefix(" ") { value = value.dropFirst() }
        } else {
            field = line[...]
            value = ""
        }
        switch field {
        case "event": name = String(value)
        case "data": dataLines.append(String(value))
        default: break
        }
        return nil
    }

    /// Returns the event still being built when the stream ends without a closing blank line.
    mutating func finish() -> SSEEvent? { dispatch() }

    private mutating func dispatch() -> SSEEvent? {
        defer {
            name = nil
            dataLines = []
        }
        guard !dataLines.isEmpty else { return nil }
        return SSEEvent(name: name, data: dataLines.joined(separator: "\n"))
    }
}
