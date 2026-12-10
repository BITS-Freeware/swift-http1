import XCTest
@testable import HTTP1

final class MessageParserTests: XCTestCase {
    func testSimpleRequest() {
        let s = "GET /hello HTTP/1.1\r\nHost: example.com\r\n\r\n"
        let mp = MessageParser(type: .request)
        mp.accept(Array(s.utf8))
        mp.finish()
        let m = mp.message()
        XCTAssertEqual(m.kind, .request)
        XCTAssertEqual(m.method, "GET")
        XCTAssertEqual(m.target, "/hello")
        XCTAssertEqual(m.versionMajor, 1)
        XCTAssertEqual(m.versionMinor, 1)
        XCTAssertEqual(m.headers.first("Host"), "example.com")
        XCTAssertTrue(m.finished)
    }

    func testSimpleResponseWithBody() {
        let s = "HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello"
        let mp = MessageParser(type: .response)
        mp.accept(Array(s.utf8))
        mp.finish()
        let m = mp.message()
        XCTAssertEqual(m.kind, .response)
        XCTAssertEqual(m.status, 200)
        XCTAssertEqual(m.reason, "OK")
        XCTAssertEqual(String(decoding: m.body, as: UTF8.self), "hello")
    }

    func testChunkedWithTrailers() {
        let s = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n0\r\nX-Trailer: yes\r\n\r\n"
        let mp = MessageParser(type: .response)
        mp.accept(Array(s.utf8))
        mp.finish()
        let m = mp.message()
        XCTAssertEqual(String(decoding: m.body, as: UTF8.self), "hello")
        XCTAssertEqual(m.trailers?.first("X-Trailer"), "yes")
        XCTAssertEqual(m.headers.first("Transfer-Encoding"), "chunked")
    }

    func testSplitAcrossChunks() {
        let s = "HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello"
        let bytes = Array(s.utf8)
        let mp = MessageParser(type: .response)
        mp.accept(Array(bytes[..<10]))
        mp.accept(Array(bytes[10...]))
        mp.finish()
        let m = mp.message()
        XCTAssertEqual(String(decoding: m.body, as: UTF8.self), "hello")
        XCTAssertEqual(m.status, 200)
    }

    func testPipelinedRequests() {
        let p = MessageParser(type: .request)
        let bytes = Array("GET /a HTTP/1.1\r\nHost: example.com\r\n\r\nGET /b HTTP/1.1\r\nHost: example.com\r\n\r\n".utf8)
        p.accept(bytes)
        p.finish()
        let first = p.nextMessage()
        let second = p.nextMessage()
        XCTAssertEqual(first?.target, "/a")
        XCTAssertEqual(second?.target, "/b")
        XCTAssertNil(p.nextMessage())
    }
}

final class KeepAliveTests: XCTestCase {
    func testKeepAliveByDefaultHTTP11() {
        let p = MessageParser(type: .request)
        p.accept(Array("GET / HTTP/1.1\r\nHost: example.com\r\n\r\n".utf8))
        p.finish()
        XCTAssertTrue(p.message().shouldKeepAlive)
    }

    func testConnectionCloseRequest() {
        let p = MessageParser(type: .request)
        p.accept(Array("GET / HTTP/1.1\r\nHost: example.com\r\nConnection: close\r\n\r\n".utf8))
        p.finish()
        let m = p.message()
        XCTAssertTrue(m.closeRequested)
        XCTAssertFalse(m.shouldKeepAlive)
    }

    func testHTTP10KeepAlive() {
        let p = MessageParser(type: .request)
        p.accept(Array("GET / HTTP/1.0\r\nHost: example.com\r\nConnection: keep-alive\r\n\r\n".utf8))
        p.finish()
        XCTAssertTrue(p.message().shouldKeepAlive)
    }
}

final class UpgradeTests: XCTestCase {
    func testUpgradeHandoff() {
        let p = MessageParser(type: .request)
        let s = "GET / HTTP/1.1\r\nHost: example.com\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n\r\nRAW-BODY"
        let events = p.accept(Array(s.utf8))
        _ = p.finish()
        XCTAssertTrue(p.upgraded)
        let remaining = p.upgradeRemaining()
        XCTAssertNotNil(remaining)
        XCTAssertEqual(String(decoding: remaining!, as: UTF8.self), "RAW-BODY")
    }
}

final class ExpectTests: XCTestCase {
    func testExpectContinue() {
        let p = MessageParser(type: .request)
        p.accept(Array("POST / HTTP/1.1\r\nHost: example.com\r\nExpect: 100-continue\r\nContent-Length: 10\r\n\r\n".utf8))
        p.finish()
        let m = p.message()
        XCTAssertTrue(m.expectContinue)
    }

    func testNoExpectByDefault() {
        let p = MessageParser(type: .request)
        p.accept(Array("GET / HTTP/1.1\r\nHost: example.com\r\n\r\n".utf8))
        p.finish()
        XCTAssertFalse(p.message().expectContinue)
    }
}

final class PipelinedSplitTests: XCTestCase {
    func testPipelinedSplitEveryByte() {
        let s = "GET /a HTTP/1.1\r\nHost: example.com\r\n\r\nGET /b HTTP/1.1\r\nHost: example.com\r\n\r\n"
        let bytes = Array(s.utf8)
        for split in 1..<bytes.count {
            let p = MessageParser(type: .request)
            p.accept(Array(bytes[..<split]))
            p.accept(Array(bytes[split...]))
            p.finish()
            let first = p.nextMessage()
            let second = p.nextMessage()
            XCTAssertEqual(first?.target, "/a", "split at \(split): first message wrong")
            XCTAssertEqual(second?.target, "/b", "split at \(split): second message wrong")
        }
    }

    /// Feed a pipeline in chunks, then verify every message (target or
    /// status, and body) comes out in order and nothing extra does.
    private func checkPipeline(
        _ s: String, type: ParserType,
        expect: [(target: String?, status: Int?, body: [UInt8])]
    ) {
        let bytes = Array(s.utf8)
        func run(_ chunks: [[UInt8]]) {
            let p = MessageParser(type: type)
            for c in chunks { p.accept(c) }
            p.finish()
            for (i, e) in expect.enumerated() {
                let m = p.nextMessage()
                XCTAssertNotNil(m, "message \(i) missing")
                guard let m else { continue }
                XCTAssertEqual(m.target, e.target, "message \(i) target")
                XCTAssertEqual(m.status, e.status, "message \(i) status")
                XCTAssertEqual(m.body, e.body, "message \(i) body")
            }
            XCTAssertNil(p.nextMessage(), "no extra message")
        }
        // Split at every byte (two chunks).
        for i in 1..<bytes.count {
            run([Array(bytes[..<i]), Array(bytes[i...])])
        }
        // Split at every pair of positions (three chunks).
        for i in 1..<bytes.count {
            for j in (i + 1)..<bytes.count {
                run([Array(bytes[..<i]), Array(bytes[i..<j]), Array(bytes[j...])])
            }
        }
    }

    func testPipelinedThreeCLRequests() {
        let s = "POST /a HTTP/1.1\r\nHost: x\r\nContent-Length: 3\r\n\r\nabc"
               + "POST /b HTTP/1.1\r\nHost: x\r\nContent-Length: 3\r\n\r\nxyz"
               + "POST /c HTTP/1.1\r\nHost: x\r\nContent-Length: 3\r\n\r\n123"
        checkPipeline(s, type: .request, expect: [
            (target: "/a", status: nil, body: Array("abc".utf8)),
            (target: "/b", status: nil, body: Array("xyz".utf8)),
            (target: "/c", status: nil, body: Array("123".utf8)),
        ])
    }

    func testPipelinedThreeChunkedRequests() {
        let s = "POST /a HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n0\r\n\r\n"
              + "POST /b HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nxyz\r\n0\r\n\r\n"
              + "POST /c HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\n\r\n3\r\n123\r\n0\r\n\r\n"
        checkPipeline(s, type: .request, expect: [
            (target: "/a", status: nil, body: Array("abc".utf8)),
            (target: "/b", status: nil, body: Array("xyz".utf8)),
            (target: "/c", status: nil, body: Array("123".utf8)),
        ])
    }

    func testPipelinedThreeCLResponses() {
        let s = "HTTP/1.1 200 OK\r\nContent-Length: 3\r\n\r\nabc"
              + "HTTP/1.1 201 Created\r\nContent-Length: 3\r\n\r\nxyz"
              + "HTTP/1.1 500 Internal Server Error\r\nContent-Length: 3\r\n\r\n123"
        checkPipeline(s, type: .response, expect: [
            (target: nil, status: 200, body: Array("abc".utf8)),
            (target: nil, status: 201, body: Array("xyz".utf8)),
            (target: nil, status: 500, body: Array("123".utf8)),
        ])
    }

    func testPipelinedThreeChunkedResponses() {
        let s = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n0\r\n\r\n"
              + "HTTP/1.1 201 Created\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nxyz\r\n0\r\n\r\n"
              + "HTTP/1.1 500 Internal Server Error\r\nTransfer-Encoding: chunked\r\n\r\n3\r\n123\r\n0\r\n\r\n"
        checkPipeline(s, type: .response, expect: [
            (target: nil, status: 200, body: Array("abc".utf8)),
            (target: nil, status: 201, body: Array("xyz".utf8)),
            (target: nil, status: 500, body: Array("123".utf8)),
        ])
    }
}

/// `Message.finished` means "this message completed"; the stream state
/// (`finishState`) is separate. A stream can end mid-body (`.unsafe`) while
/// the last message has not completed.
final class MessageFinishedTests: XCTestCase {
    func testCompleteMessageFinishedTrue() {
        let p = MessageParser(type: .request)
        p.accept(Array("GET /a HTTP/1.1\r\nHost: x\r\n\r\n".utf8))
        let fs = p.finish()
        let m = p.message()
        XCTAssertTrue(m.finished)
        XCTAssertEqual(fs, .safe)
    }

    func testIncompleteMessageFinishedFalse() {
        // Content-Length says 100 but only 3 body bytes are present.
        let p = MessageParser(type: .request)
        p.accept(Array("POST /a HTTP/1.1\r\nHost: x\r\nContent-Length: 100\r\n\r\nabc".utf8))
        let fs = p.finish()
        let m = p.message()
        XCTAssertFalse(m.finished, "a message that stopped mid-body must not be finished")
        XCTAssertEqual(fs, .unsafe, "the stream state is separate from finished")
    }

    func testNextMessageSkipsIncompleteLastMessage() {
        // Two completed messages then a third that is cut off mid-body.
        let s = "GET /a HTTP/1.1\r\nHost: x\r\n\r\nGET /b HTTP/1.1\r\nHost: x\r\n\r\nPOST /c HTTP/1.1\r\nHost: x\r\nContent-Length: 5\r\n\r\nab"
        let p = MessageParser(type: .request)
        p.accept(Array(s.utf8))
        _ = p.finish()
        XCTAssertEqual(p.nextMessage()?.target, "/a")
        XCTAssertEqual(p.nextMessage()?.target, "/b")
        XCTAssertNil(p.nextMessage(), "the incomplete third message must not be returned")
    }

    func testPipelinedCompletedMessagesAllFinished() {
        let s = "GET /a HTTP/1.1\r\nHost: x\r\n\r\nGET /b HTTP/1.1\r\nHost: x\r\n\r\n"
        let p = MessageParser(type: .request)
        p.accept(Array(s.utf8))
        _ = p.finish()
        let first = p.nextMessage()
        let second = p.nextMessage()
        XCTAssertEqual(first?.target, "/a")
        XCTAssertEqual(second?.target, "/b")
        XCTAssertTrue(first?.finished ?? false)
        XCTAssertTrue(second?.finished ?? false)
        XCTAssertNil(p.nextMessage())
    }
}
