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
    case span(off: Int, len: Int, Span, SpanKind, String)
    case methodComplete(off: Int)
    case urlComplete(off: Int)
    case protocolComplete(off: Int)
    case versionComplete(off: Int)
    case statusComplete(off: Int)
    case headerFieldComplete(off: Int)
    case headerValueComplete(off: Int)
    case headersComplete(off: Int, kind: HeaderKind, method: Int, status: Int, versionMajor: Int, versionMinor: Int, flags: Int, contentLength: Int)
    case messageComplete(off: Int)
    case chunkHeader(off: Int, len: Int)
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

    public init() {}
}

/// A push parser for HTTP/1.1 messages. Bytes are fed with `accept(_:)` in
/// chunks of any size; events are emitted as they are recognized.
public final class Parser {
    public let type: ParserType
    public let options: ParserOptions

    public init(type: ParserType, options: ParserOptions = ParserOptions()) {
        self.type = type
        self.options = options
    }

    /// Feed a chunk of bytes to the parser. Returns the events produced.
    public func accept(_ bytes: [UInt8]) -> [Event] {
        // M0 stub: no parser yet. Emits nothing.
        _ = bytes
        return []
    }

    /// Report the finish state. Call after the input is complete.
    public func finish() -> FinishState {
        // M0 stub: no parser yet. Always unsafe.
        .unsafe
    }
}

/// The kind of message a parser is configured to parse.
public enum ParserType: Equatable {
    case request
    case response
}
