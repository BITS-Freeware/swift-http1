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

    /// Whether the peer requested that the connection close after this message.
    public var closeRequested: Bool {
        let v = headers.first("connection")?.lowercased() ?? ""
        return v.split(whereSeparator: { $0 == " " || $0 == "," }).contains("close")
    }

    /// Whether the message requests a `100 Continue` from the peer.
    public var expectContinue: Bool {
        kind == .request && (headers.first("expect")?.lowercased().contains("100-continue") ?? false)
    }

    /// The bytes of a `100 Continue` response line a server should send.
    public static var hundredContinueBytes: [UInt8] { Array("HTTP/1.1 100 Continue\r\n\r\n".utf8) }

    /// Whether the connection may be reused for another message after this one.
    /// HTTP/1.1: keep-alive unless `Connection: close`. HTTP/1.0: `Connection: keep-alive`.
    public var shouldKeepAlive: Bool {
        let v = headers.first("connection")?.lowercased() ?? ""
        let tokens = v.split(whereSeparator: { $0 == " " || $0 == "," }).map { String($0) }
        if tokens.contains("close") { return false }
        if versionMajor == 1 && versionMinor >= 1 { return true }
        return tokens.contains("keep-alive")
    }
}

/// High-level parser: feeds bytes to the fine-grained parser and builds
/// a `Message` from the events. Strict mode is the default.
///
/// When the input stream carries several pipelined messages (HTTP keep-alive),
/// the parser resets itself at each `reset` event. Call `nextMessage()` after
/// `accept()` to drain each completed message in order.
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
    private var versionText = ""

    private var completedMessages: [Message] = []
    private var totalBytes: [UInt8] = []
    private var upgradeOffset: Int? = nil

    public let options: ParserOptions
    private var limitChecker: LimitChecker
    private var limitViolation: String? = nil
    private var messageBytes = 0

    public init(type: ParserType = .request, options: ParserOptions = ParserOptions()) {
        self.machine = Parser(type: type, options: options)
        self.kind = type == .request ? .request : .response
        self.options = options
        self.limitChecker = LimitChecker(limits: options.limits)
    }

    /// The first limit violation reason, if any.
    public var limitReason: String? { limitViolation }
    /// Reset the per-message limit state (called when a new message begins).
    private func resetLimitChecker() {
        limitChecker.reset()
        limitViolation = nil
        messageBytes = 0
    }

    public func accept(_ bytes: [UInt8]) -> [Event] {
        totalBytes.append(contentsOf: bytes)
        messageBytes += bytes.count
        let events = machine.accept(bytes)
        for e in events {
            if let reason = limitChecker.feed(e, totalBytes: messageBytes) {
                limitViolation = reason
                return events
            }
            handle(e)
        }
        return events
    }

    /// The bytes left in the stream after the headers of an upgraded
    /// connection (the parser paused at the end of the headers).
    /// Returns nil when the parser did not pause for an upgrade.
    public func upgradeRemaining() -> [UInt8]? {
        guard let off = upgradeOffset else { return nil }
        return Array(totalBytes.dropFirst(off))
    }

    /// True when the parser paused because of an upgrade (CONNECT/Upgrade
    /// or PRI/Upgrade). The connection body begins after the headers.
    public var upgraded: Bool { upgradeOffset != nil }

    public func finish() -> FinishState {
        // `finishState` is the stream state (safe / unsafe / error). It is
        // kept separate from `finished`, which means "this message completed"
        // (set when the machine emits `.messageComplete`). A stream can end
        // mid-body (`.unsafe`) while the last message has not completed.
        finishState = machine.finish()
        return finishState
    }

    /// The next completed message, if any, in the order it was parsed.
    /// Resets the internal state between calls.
    public func nextMessage() -> Message? {
        // Completed messages were pushed by `.reset` handling; the last
        // message may still be in progress.
        if !completedMessages.isEmpty {
            return completedMessages.removeFirst()
        }
        // If the very last message completed before the stream ended, it has
        // not been reset yet — return it and reset for the next call.
        if finished {
            let m = Message(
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
                finished: true,
                finishState: finishState
            )
            reset()
            return m
        }
        return nil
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

    private func reset() {
        kind = machine.type == .request ? .request : .response
        method = ""; target = ""; status = 0; reason = ""
        versionMajor = 0; versionMinor = 0
        headers = Fields(); body = []; trailerFields = Fields()
        inTrailers = false; sawZeroChunk = false
        versionText = ""
        finished = false; finishState = .unsafe
        pendingName = ""; pendingValue = ""; currentName = nil
        resetLimitChecker()
    }

    private func handle(_ e: Event) {
        switch e {
        case .span(_, _, .method, .value, let b):
            method += String(decoding: b, as: UTF8.self)
        case .span(_, _, .url, .value, let b):
            target += String(decoding: b, as: UTF8.self)
        case .span(_, _, .status, .value, let b):
            reason += String(decoding: b, as: UTF8.self)
        case .span(_, _, .version, .value, let b):
            versionText += String(decoding: b, as: UTF8.self)
            let parts = versionText.split(separator: ".")
            if parts.count == 2 {
                versionMajor = Int(parts[0]) ?? 0
                versionMinor = Int(parts[1]) ?? 0
            }
        case .span(_, _, .body, _, let b):
            // Body spans split at CR/LF; accumulate every piece (value, cr, lf).
            body.append(contentsOf: b)
        case .span(_, _, .headerField, .value, let b):
            pendingName += String(decoding: b, as: UTF8.self)
        case .span(_, _, .headerValue, .value, let b):
            pendingValue += String(decoding: b, as: UTF8.self)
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
            if len == 0 { sawZeroChunk = true; inTrailers = true }
        case .headersComplete(_, let kind, _, let s, let major, let minor, _, _):
            self.kind = kind
            if kind == .response {
                status = s
                versionMajor = major
                versionMinor = minor
            }
        case .messageComplete(_):
            finished = true
        case .error(let off, let code, _) where code == 22 || code == 23:
            upgradeOffset = off
            finished = true
        case .reset(_):
            // A new message is being started; the previous one is complete.
            let m = Message(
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
                finished: true,
                finishState: finishState
            )
            completedMessages.append(m)
            reset()
        default:
            break
        }
    }
}
