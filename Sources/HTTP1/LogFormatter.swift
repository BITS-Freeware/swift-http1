import Foundation

/// Formats parser events into llhttp-style log lines, so the conformance
/// harness can compare them line-for-line against the converted llhttp cases.
///
/// The exact line formats are derived from llhttp's test fixtures
/// (test/fixtures/extra.c) and the converted expected logs. Every line
/// carries an `off=N` prefix; `finish` uses `off=NULL`.
public enum LogFormatter {
    /// Format a single event as a log line.
    public static func line(for event: Event) -> String {
        switch event {
        case .messageBegin(let off):
            return "off=\(off) message begin"
        case .span(let off, let len, let span, let kind, let bytes):
            switch kind {
            case .value:
                return "off=\(off) len=\(len) span[\(span.logName)]=\"\(String(decoding: bytes, as: UTF8.self))\""
            case .cr:
                return "off=\(off) len=1 span[\(span.logName)]=cr"
            case .lf:
                return "off=\(off) len=1 span[\(span.logName)]=lf"
            }
        case .methodComplete(let off):
            return "off=\(off) method complete"
        case .urlComplete(let off):
            return "off=\(off) url complete"
        case .protocolComplete(let off):
            return "off=\(off) protocol complete"
        case .versionComplete(let off):
            return "off=\(off) version complete"
        case .statusComplete(let off):
            return "off=\(off) status complete"
        case .headerFieldComplete(let off):
            return "off=\(off) header_field complete"
        case .headerValueComplete(let off):
            return "off=\(off) header_value complete"
        case .headersComplete(let off, let kind, let method, let status, let major, let minor, let flags, let contentLength):
            let first: String
            switch kind {
            case .request:
                first = "method=\(method)"
            case .response:
                first = "status=\(status)"
            }
            return "off=\(off) headers complete \(first) v=\(major)/\(minor) flags=\(flagsHex(flags)) content_length=\(contentLength)"
        case .messageComplete(let off):
            return "off=\(off) message complete"
        case .chunkHeader(let off, let len):
            return "off=\(off) chunk header len=\(len)"
        case .chunkExtensionNameComplete(let off):
            return "off=\(off) chunk_extension_name complete"
        case .chunkExtensionValueComplete(let off):
            return "off=\(off) chunk_extension_value complete"
        case .chunkComplete(let off):
            return "off=\(off) chunk complete"
        case .pause(let off):
            return "off=\(off) pause"
        case .reset(let off):
            return "off=\(off) reset"
        case .skipBody(let off):
            return "off=\(off) skip body"
        case .finish(let code):
            return "off=NULL finish=\(code)"
        case .error(let off, let code, let reason):
            return "off=\(off) error code=\(code) reason=\"\(reason)\""
        }
    }

    private static func flagsHex(_ flags: Int) -> String {
        String(flags, radix: 16)
    }
}
