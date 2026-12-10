import XCTest
@testable import HTTP1

final class ReadmeTests: XCTestCase {
    func testParseResponseOneShot() {
        let message = "HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello"
        let parser = MessageParser(type: .response)
        _ = parser.accept(Array(message.utf8))
        _ = parser.finish()
        let m = parser.message()
        XCTAssertEqual(m.kind, .response)
        XCTAssertEqual(m.status, 200)
        XCTAssertEqual(m.body, Array("hello".utf8))
    }

    func testParseInPieces() {
        let message = "HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello"
        let p = MessageParser(type: .request)
        let bytes = Array(message.utf8)
        _ = p.accept(Array(bytes.prefix(16)))
        _ = p.accept(Array(bytes.suffix(bytes.count - 16)))
        _ = p.finish()
    }

    func testPipelinedNextMessage() {
        let stream = "GET /index.html HTTP/1.1\r\nHost: example.com\r\n\r\nGET /other HTTP/1.1\r\nHost: example.com\r\n\r\n"
        let p = MessageParser(type: .request)
        _ = p.accept(Array(stream.utf8))
        _ = p.finish()
        let first = p.nextMessage()
        let second = p.nextMessage()
        XCTAssertNotNil(first)
        XCTAssertNotNil(second)
        XCTAssertNil(p.nextMessage())
    }

    func testStrictModeAndLimits() {
        let parser = MessageParser(type: .request, options: .strict)
        _ = parser.accept(Array("GET / HTTP/1.1\r\nHost: example.com\r\n\r\n".utf8))
        let _ = parser.finish()
        // Strict mode is enabled; no limit violation on a small request.
        XCTAssertNil(parser.limitReason)
    }

    func testUpgradeRemaining() {
        let parser = MessageParser(type: .response, options: .strict)
        _ = parser.accept(Array("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n\r\nrawbody".utf8))
        _ = parser.finish()
        if parser.upgraded {
            XCTAssertNotNil(parser.upgradeRemaining())
        }
    }

    func testSerializerRoundTrip() {
        var headers = Fields()
        headers.append(name: "Content-Type", value: "text/plain")
        let m = Message(
            kind: .response, method: nil, target: nil,
            status: 200, reason: "OK",
            versionMajor: 1, versionMinor: 1,
            headers: headers, body: Array("hello".utf8),
            trailers: nil, finished: true, finishState: .safe
        )
        let result = Serializer.serialize(m)
        if case .success = result {
            let data = try! result.get()
            let parser = MessageParser(type: .response)
            _ = parser.accept(data)
            _ = parser.finish()
            let parsed = parser.message()
            XCTAssertEqual(parsed.status, 200)
            XCTAssertEqual(parsed.body, Array("hello".utf8))
        }
    }

    func testFineGrainedEvents() {
        let p = Parser(type: .request)
        let events = p.accept(Array("GET / HTTP/1.1\r\nHost: example.com\r\n\r\n".utf8))
        var sawBegin = false
        var sawHeadersComplete = false
        for e in events {
            switch e {
            case .messageBegin: sawBegin = true
            case .headersComplete: sawHeadersComplete = true
            default: break
            }
        }
        XCTAssertTrue(sawBegin)
        XCTAssertTrue(sawHeadersComplete)
    }

    func testVersionBumped() {
        XCTAssertEqual(HTTP1.version, "0.1.1")
    }
}
