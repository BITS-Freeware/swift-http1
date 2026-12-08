import XCTest
import Foundation
@testable import HTTP1

/// A body is not UTF-8 and a multibyte character may be split across chunks;
/// spans carry bytes, and each byte surfaces exactly once.
final class SpanBytesTests: XCTestCase {
    func testBinaryBodyBytes() throws {
        let body: [UInt8] = [0x00, 0xff, 0xfe, 0x7f, 0x80]
        let head = Array("HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\n".utf8)
        let parser = Parser(type: .response)
        let events = parser.accept(head + body)
        let bodyBytes = events.compactMap { e -> [UInt8]? in
            if case .span(_, _, .body, .value, let b) = e { return b }
            return nil
        }.flatMap { $0 }
        XCTAssertEqual(bodyBytes, body)
    }

    func testMultibyteCharacterSplitAcrossChunks() throws {
        let s = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nü"
        let bytes = Array(s.utf8)
        let split = s.utf8.count - 1  // split the ü in the middle
        let parser = Parser(type: .response)
        var events = parser.accept(Array(bytes[..<split]))
        events += parser.accept(Array(bytes[split...]))
        let bodyBytes = events.compactMap { e -> [UInt8]? in
            if case .span(_, _, .body, .value, let b) = e { return b }
            return nil
        }.flatMap { $0 }
        XCTAssertEqual(bodyBytes, Array("ü".utf8))
    }
}
