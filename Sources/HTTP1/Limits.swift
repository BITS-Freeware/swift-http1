import Foundation

/// Configurable safety limits for the parser. All byte limits are in bytes,
/// counts in fields/chunks. `nil` means unlimited.
///
/// The default `strict` is a reasonable cap that blocks request-smuggling-
/// style abuse without rejecting legitimate messages. The `unlimited`
/// escape hatch is for embedding when the caller enforces limits itself.
public struct Limits: Equatable {
    /// Maximum start-line length in bytes (method + target + version + CRLF).
    public var maxStartLine: Int?
    /// Maximum number of header fields per message.
    public var maxHeaderCount: Int?
    /// Maximum total header block size in bytes (all fields, name+value+CRLF).
    public var maxHeaderSize: Int?
    /// Maximum size of an individual chunk's extensions in bytes.
    public var maxChunkExtension: Int?
    /// Maximum total message size in bytes (start line + headers + body + trailers).
    public var maxTotal: Int?

    public init(maxStartLine: Int? = nil,
                maxHeaderCount: Int? = nil,
                maxHeaderSize: Int? = nil,
                maxChunkExtension: Int? = nil,
                maxTotal: Int? = nil) {
        self.maxStartLine = maxStartLine
        self.maxHeaderCount = maxHeaderCount
        self.maxHeaderSize = maxHeaderSize
        self.maxChunkExtension = maxChunkExtension
        self.maxTotal = maxTotal
    }

    /// Strict defaults: reasonable caps, explicit in the docs.
    public static let strict = Limits(
        maxStartLine: 8192,
        maxHeaderCount: 100,
        maxHeaderSize: 32 * 1024,
        maxChunkExtension: 1024,
        maxTotal: 16 * 1024 * 1024
    )

    /// No limits.
    public static let unlimited = Limits()
}

/// Tracks the limits across a stream of events for one message.
/// Feed every event in order; the returned reason is the first violation.
struct LimitChecker {
    let limits: Limits
    private var startLineBytes = 0
    private var headerBytes = 0
    private var headerCount = 0
    private var chunkExtBytes = 0
    private var inBody = false
    private var violation: String? = nil

    init(limits: Limits) {
        self.limits = limits
    }

    mutating func feed(_ event: Event, totalBytes: Int) -> String? {
        if violation != nil { return violation }

        switch event {
        case .error:
            return nil  // let the error propagate on its own
        case .span(_, let len, let span, _, _):
            switch span {
            case .method, .url, .protocolName, .version:
                startLineBytes += len
            case .headerField, .headerValue:
                headerBytes += len
            case .chunkExtensionName, .chunkExtensionValue:
                chunkExtBytes += len
            default:
                break
            }
        case .headersComplete:
            if let cap = limits.maxStartLine, startLineBytes > cap {
                violation = "start line exceeds limit of \(cap) bytes"
            } else if let cap = limits.maxHeaderSize, headerBytes > cap {
                violation = "header block exceeds limit of \(cap) bytes"
            }
        case .headerFieldComplete:
            headerCount += 1
            if let cap = limits.maxHeaderCount, headerCount > cap {
                violation = "header count exceeds limit of \(cap)"
            }
        case .chunkComplete:
            if let cap = limits.maxChunkExtension, chunkExtBytes > cap {
                violation = "chunk extension size exceeds limit of \(cap) bytes"
            }
            chunkExtBytes = 0
            inBody = false
        case .chunkHeader:
            inBody = true
        case .messageComplete:
            if let cap = limits.maxTotal, totalBytes > cap {
                violation = "message exceeds total size limit of \(cap) bytes"
            }
        default:
            break
        }

        // Total-size check on any event (body bytes are not in events, so
        // totalBytes is tracked by the caller).
        if violation == nil, let cap = limits.maxTotal, totalBytes > cap {
            violation = "message exceeds total size limit of \(cap) bytes"
        }

        return violation
    }

    mutating func reset() {
        startLineBytes = 0
        headerBytes = 0
        headerCount = 0
        chunkExtBytes = 0
        inBody = false
        violation = nil
    }
}
