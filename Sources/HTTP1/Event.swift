import Foundation

/// A byte span of a message, as reported by the parser.
public enum Span: Equatable {
    case method
    case url
    case protocolName
    case version
    case status
    case headerField
    case headerValue
    case chunkExtensionName
    case chunkExtensionValue
    case body

    /// The name used in llhttp's log line (`span[name]`).
    var logName: String {
        switch self {
        case .method: return "method"
        case .url: return "url"
        case .protocolName: return "protocol"
        case .version: return "version"
        case .status: return "status"
        case .headerField: return "header_field"
        case .headerValue: return "header_value"
        case .chunkExtensionName: return "chunk_extension_name"
        case .chunkExtensionValue: return "chunk_extension_value"
        case .body: return "body"
        }
    }
}

/// Whether a `headersComplete` event is for a request (logs `method=`) or a
/// response (logs `status=`), matching llhttp's fixture callback.
public enum HeaderKind: Equatable {
    case request
    case response
}

/// How a span's bytes are rendered in the log line.
///
/// llhttp's `llparse__print_span` splits a span at CR/LF: each run of other
/// bytes is logged quoted (`span[name]="..."`), and each CR or LF byte is
/// logged on its own unquoted line (`span[name]=cr` / `span[name]=lf`).
public enum SpanKind: Equatable {
    case value
    case cr
    case lf
}

/// A single parser event, matching one line of llhttp's test log.
///
/// Offsets count from the first byte ever fed to the parser, across every
/// `accept(_:)` call, so the events are the same however the input is split.
/// Each event carries the byte offset (`off`) at which it occurs, matching
/// llhttp's convention:
/// - `message begin`: offset of the first byte of the message.
/// - `span`: offset of the first byte of the span.
/// - `* complete`: offset of the byte just after the span.
/// - `headers complete` / `message complete`: offset of the final CRLF.
/// - `pause` / `reset` / `skip body` / `error`: offset of the triggering byte.
/// - `finish`: no offset (`off=NULL`).
public enum Event: Equatable {
    case messageBegin(off: Int)
    case span(off: Int, len: Int, Span, SpanKind, [UInt8])
    case methodComplete(off: Int)
    case urlComplete(off: Int)
    case protocolComplete(off: Int)
    case versionComplete(off: Int)
    case statusComplete(off: Int)
    case headerFieldComplete(off: Int)
    case headerValueComplete(off: Int)
    case headersComplete(off: Int, kind: HeaderKind, method: Int, status: Int, versionMajor: Int, versionMinor: Int, flags: Int, contentLength: UInt64)
    case messageComplete(off: Int)
    case chunkHeader(off: Int, len: UInt64)
    case chunkExtensionNameComplete(off: Int)
    case chunkExtensionValueComplete(off: Int)
    case chunkComplete(off: Int)
    case pause(off: Int)
    case reset(off: Int)
    case skipBody(off: Int)
    case finish(code: Int)
    case error(off: Int, code: Int, reason: String)
}

/// The state of a parser when `finish()` is called, matching llhttp's `s->finish`.
public enum FinishState: Equatable {
    case safe
    case safeWithCallback
    case unsafe
    case error

    var code: Int {
        switch self {
        case .safe: return 0
        case .safeWithCallback: return 1
        case .unsafe: return 2
        case .error: return 3
        }
    }
}

/// Options for the parser. Strict mode is the default; each lenient option
/// relaxes one specific rule.
public struct ParserOptions: Equatable {
    public var lenientHeaders = false
    public var lenientHeaderValueRelaxed = false
    public var lenientVersion = false
    public var lenientKeepAlive = false
    public var lenientChunkedLength = false
    public var lenientTransferEncoding = false
    public var lenientOptionalCrBeforeLf = false
    public var lenientOptionalLfAfterCr = false
    public var lenientOptionalCrlfAfterChunk = false
    public var lenientSpacesAfterChunkSize = false
    public var lenientDataAfterClose = false

    /// Safety limits enforced while parsing. Default is unlimited so
    /// existing callers are unchanged; pass `.strict` for the recommended
    /// caps, or `var limits: Limits(...)` for custom values.
    public var limits: Limits = .unlimited

    /// Strict defaults: reject everything llhttp rejects, plus
    /// `.limits = .strict`. Use `ParserOptions()` for unlimited lenient.
    public static let `strict` = ParserOptions(limits: .strict)

    public init(limits: Limits = .unlimited) {
        self.limits = limits
    }
}

/// A push parser for HTTP/1.1 messages. Bytes are fed with `accept(_:)` in
/// chunks of any size; events are emitted as they are recognized.
public final class Parser {
    public let type: ParserType
    public let options: ParserOptions

    private let machine: LLMachine
    private var paused = false
    /// Bytes fed by earlier `accept(_:)` calls; added to every event offset.
    private var consumed = 0
    private var errorState: (code: Int, reason: String)? = nil

    /// When set, the parser emits a `skipBody` event after the headers
    /// complete and treats the body as skipped, matching llhttp's test
    /// fixture's skip-body mode.
    public var skipBody: Bool = false {
        didSet { machine.skipBody = skipBody }
    }

    /// When set, the named callback returns the pause code (21) instead of
    /// its normal result, matching llhttp's test fixture's pause mode.
    var pauseCallback: String? = nil {
        didSet { machine.pauseCallback = pauseCallback }
    }

    public init(type: ParserType, options: ParserOptions = ParserOptions()) {
        self.type = type
        self.options = options
        self.machine = LLMachine(type: type == .request ? 1 : 2, lenientFlags: options.lenientFlags)
    }

    /// Feed a chunk of bytes to the parser. Returns the events produced.
    ///
    /// A paused parser (one whose callback returned the pause code) resumes
    /// from the pause point, matching llhttp's test fixture: the pause is
    /// reported once, then parsing continues from the same byte.
    public func accept(_ bytes: [UInt8]) -> [Event] {
        var events: [Event] = []
        let base = consumed
        consumed += bytes.count
        machine.emit = { events.append(base == 0 ? $0 : $0.shifted(by: base)) }
        machine.bytes = bytes
        var start = 0
        let end = bytes.count
        // After a pause, execute again even with no bytes left: llhttp runs
        // the states that consume no input (such as `on_message_complete`
        // after the final chunk) on resume.
        var resumed = false
        while start < end || resumed {
            resumed = false
            let code = machine.execute(start, end)
            if code == 0 {
                break
            }
            if code == 21 {
                // HPE_PAUSED: report the pause, then resume from the pause
                // point. The machine re-enters the paused state and reports
                // again; the fixture's progress check stops that loop.
                let pos = machine.errorPos
                if self.paused && pos == start {
                    break
                }
                self.paused = true
                machine.error = 0
                start = pos
                resumed = true
                continue
            }
            self.errorState = (code, machine.reason)
            break
        }
        return events
    }

    /// Report the finish state. Call after the input is complete.
    public func finish() -> FinishState {
        if self.errorState != nil {
            return .error
        }
        return FinishState(code: machine.finish) ?? .unsafe
    }
}

/// The kind of message a parser is configured to parse.
public enum ParserType: Equatable {
    case request
    case response
}

extension FinishState {
    init?(code: Int) {
        switch code {
        case 0: self = .safe
        case 1: self = .safeWithCallback
        case 2: self = .unsafe
        default: return nil
        }
    }
}

extension ParserOptions {
    /// The llhttp lenient-flags bitmask for these options.
    var lenientFlags: Int {
        var f = 0
        if lenientHeaders { f |= 1 }
        if lenientChunkedLength { f |= 2 }
        if lenientKeepAlive { f |= 4 }
        if lenientTransferEncoding { f |= 8 }
        if lenientVersion { f |= 16 }
        if lenientDataAfterClose { f |= 32 }
        if lenientOptionalLfAfterCr { f |= 64 }
        if lenientOptionalCrlfAfterChunk { f |= 128 }
        if lenientOptionalCrBeforeLf { f |= 256 }
        if lenientSpacesAfterChunkSize { f |= 512 }
        if lenientHeaderValueRelaxed { f |= 1024 }
        return f
    }
}

extension Event {
    /// The same event with its offset moved `k` bytes later.
    func shifted(by k: Int) -> Event {
        switch self {
        case .messageBegin(let o): return .messageBegin(off: o + k)
        case .span(let o, let l, let s, let kind, let bytes): return .span(off: o + k, len: l, s, kind, bytes)
        case .methodComplete(let o): return .methodComplete(off: o + k)
        case .urlComplete(let o): return .urlComplete(off: o + k)
        case .protocolComplete(let o): return .protocolComplete(off: o + k)
        case .versionComplete(let o): return .versionComplete(off: o + k)
        case .statusComplete(let o): return .statusComplete(off: o + k)
        case .headerFieldComplete(let o): return .headerFieldComplete(off: o + k)
        case .headerValueComplete(let o): return .headerValueComplete(off: o + k)
        case .headersComplete(let o, let kind, let method, let status, let major, let minor, let flags, let length):
            return .headersComplete(off: o + k, kind: kind, method: method, status: status, versionMajor: major,
                                    versionMinor: minor, flags: flags, contentLength: length)
        case .messageComplete(let o): return .messageComplete(off: o + k)
        case .chunkHeader(let o, let l): return .chunkHeader(off: o + k, len: l)
        case .chunkExtensionNameComplete(let o): return .chunkExtensionNameComplete(off: o + k)
        case .chunkExtensionValueComplete(let o): return .chunkExtensionValueComplete(off: o + k)
        case .chunkComplete(let o): return .chunkComplete(off: o + k)
        case .pause(let o): return .pause(off: o + k)
        case .reset(let o): return .reset(off: o + k)
        case .skipBody(let o): return .skipBody(off: o + k)
        case .finish: return self
        case .error(let o, let c, let r): return .error(off: o + k, code: c, reason: r)
        }
    }
}
