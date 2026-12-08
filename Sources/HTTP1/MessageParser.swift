import Foundation

/// The result of parsing one HTTP/1.1 message.
public struct Message: Equatable {
    public let kind: HeaderKind
    public let method: String?
    public let target: String?
    public let status: Int?
    public let reason: String?
    public let versionMajor: Int
    public let versionMinor: Int
    public let headers: Fields
    public let body: [UInt8]
    public let trailers: Fields?
    public let finished: Bool
    public let finishState: FinishState
}

/// High-level parser: feeds bytes to the fine-grained parser and builds
/// a `Message` from the events. Strict mode is the default.
public final class MessageParser {
    private let machine: Parser
    private var kind: HeaderKind
    private var method = ""
    private var target = ""
    private var status = 0
    private var reason = ""
    private var versionMajor = 0
    private var versionMinor = 0
    private var headers = Fields()
    private var body: [UInt8] = []
    private var trailerFields = Fields()
    private var inTrailers = false
    private var sawZeroChunk = false
    private var finished = false
    private var finishState: FinishState = .unsafe

    // Pending header field pieces (name then value within one field)
    private var pendingName = ""
    private var pendingValue = ""
    private var currentName: String? = nil

    public init(type: ParserType = .request, options: ParserOptions = ParserOptions()) {
        self.machine = Parser(type: type, options: options)
        self.kind = type == .request ? .request : .response
    }

    public func accept(_ bytes: [UInt8]) -> [Event] {
        let events = machine.accept(bytes)
        for e in events { handle(e) }
        return events
    }

    public func finish() -> FinishState {
        finishState = machine.finish()
        finished = true
        return finishState
    }

    public func message() -> Message {
        Message(
            kind: kind,
            method: kind == .request ? method : nil,
            target: kind == .request ? target : nil,
            status: kind == .response ? status : nil,
            reason: kind == .response ? reason : nil,
            versionMajor: versionMajor,
            versionMinor: versionMinor,
            headers: headers,
            body: body,
            trailers: inTrailers ? trailerFields : nil,
            finished: finished,
            finishState: finishState
        )
    }

    private func handle(_ e: Event) {
        switch e {
        case .span(_, _, .method, .value, let b):
            method = String(decoding: b, as: UTF8.self)
        case .span(_, _, .url, .value, let b):
            target = String(decoding: b, as: UTF8.self)
        case .span(_, _, .status, .value, let b):
            reason = String(decoding: b, as: UTF8.self)
        case .span(_, _, .version, .value, let b):
            let s = String(decoding: b, as: UTF8.self)
            let parts = s.split(separator: ".")
            if parts.count == 2 {
                versionMajor = Int(parts[0]) ?? 0
                versionMinor = Int(parts[1]) ?? 0
            }
        case .span(_, _, .body, .value, let b):
            body.append(contentsOf: b)
        case .span(_, _, .headerField, .value, let b):
            pendingName = String(decoding: b, as: UTF8.self)
        case .span(_, _, .headerValue, .value, let b):
            pendingValue = String(decoding: b, as: UTF8.self)
        case .headerFieldComplete(_):
            currentName = pendingName
            pendingName = ""
        case .headerValueComplete(_):
            if let name = currentName, !name.isEmpty {
                if inTrailers {
                    trailerFields.append(name: name, value: pendingValue)
                } else {
                    headers.append(name: name, value: pendingValue)
                }
                currentName = nil
                pendingValue = ""
            }
        case .chunkHeader(_, let len):
            // Chunk with zero length = final chunk. Trailers follow.
            if len == 0 { sawZeroChunk = true; inTrailers = true }
        case .headersComplete(_, let kind, _, let s, let major, let minor, _, _):
            self.kind = kind
            if kind == .response {
                status = s
                versionMajor = major
                versionMinor = minor
            } else {
                // Request: version came from version span; keep.
            }
        case .messageComplete(_):
            finished = true
        default:
            break
        }
    }
}
