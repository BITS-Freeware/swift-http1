import XCTest
@testable import HTTP1

final class SerializerTests: XCTestCase {
    private func request() -> Message {
        Message(kind: .request, method: "GET", target: "/path?x=1", status: nil,
                reason: nil, versionMajor: 1, versionMinor: 1,
                headers: makeHeaders(["Host": "example.com"]),
                body: Array("body".utf8), trailers: nil,
                finished: false, finishState: .safe)
    }

    private func response() -> Message {
        Message(kind: .response, method: nil, target: nil, status: 200,
                reason: "OK", versionMajor: 1, versionMinor: 1,
                headers: makeHeaders(["Content-Type": "text/html"]),
                body: Array("hi".utf8), trailers: nil,
                finished: false, finishState: .safe)
    }

    private func makeHeaders(_ dict: [String: String]) -> Fields {
        var f = Fields()
        for (k, v) in dict { f.append(name: k, value: v) }
        return f
    }

    private func roundTrip(_ message: Message) -> Message {
        let data = try! Serializer.serialize(message).get()
        let type: ParserType = message.kind == .request ? .request : .response
        let parser = MessageParser(type: type)
        parser.accept(data)
        parser.finish()
        return parser.message()
    }

    func testSerializeRequestLineAndHeaders() {
        let bytes = try! Serializer.serialize(request()).get()
        let text = String(decoding: bytes, as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("GET /path?x=1 HTTP/1.1\r\n"))
        XCTAssertTrue(text.contains("Host: example.com\r\n"))
    }

    func testSerializeResponseLine() {
        let bytes = try! Serializer.serialize(response()).get()
        let text = String(decoding: bytes, as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("HTTP/1.1 200 OK\r\n"))
    }

    func testRoundTripRequest() {
        let m = request()
        let bytes = try! Serializer.serialize(m).get()
        let back = roundTrip(m)
        XCTAssertEqual(back.method, m.method)
        XCTAssertEqual(back.target, m.target)
        XCTAssertEqual(back.body, m.body)
        XCTAssertEqual(back.headers.first("host"), "example.com")
    }

    func testRoundTripResponse() {
        let m = response()
        let bytes = try! Serializer.serialize(m).get()
        let back = roundTrip(m)
        XCTAssertEqual(back.status, m.status)
        XCTAssertEqual(back.reason, m.reason)
        XCTAssertEqual(back.body, m.body)
    }

    func testRoundTripWithTrailers() {
        var f = Fields()
        f.append(name: "X-Trailer", value: "yes")
        var m = response()
        m = Message(kind: m.kind, method: nil, target: nil, status: m.status,
                    reason: m.reason, versionMajor: m.versionMajor, versionMinor: m.versionMinor,
                    headers: m.headers, body: Array("body".utf8), trailers: f,
                    finished: false, finishState: .safe)
        let bytes = try! Serializer.serialize(m).get()
        let back = roundTrip(m)
        XCTAssertEqual(back.body, m.body)
        XCTAssertEqual(back.trailers?.first("x-trailer"), "yes")
    }

    func testBadMethodRefused() {
        var m = request()
        m = Message(kind: m.kind, method: "G E T", target: m.target, status: nil,
                    reason: nil, versionMajor: m.versionMajor, versionMinor: m.versionMinor,
                    headers: m.headers, body: m.body, trailers: nil,
                    finished: false, finishState: .safe)
        XCTAssertThrowsError(try Serializer.serialize(m).get())
    }

    func testBadTargetRefused() {
        var m = request()
        m = Message(kind: m.kind, method: m.method, target: "not a valid target", status: nil,
                    reason: nil, versionMajor: m.versionMajor, versionMinor: m.versionMinor,
                    headers: m.headers, body: m.body, trailers: nil,
                    finished: false, finishState: .safe)
        XCTAssertThrowsError(try Serializer.serialize(m).get())
    }

    func testBadStatusRefused() {
        var m = response()
        m = Message(kind: m.kind, method: nil, target: nil, status: 9,
                    reason: m.reason, versionMajor: m.versionMajor, versionMinor: m.versionMinor,
                    headers: m.headers, body: m.body, trailers: nil,
                    finished: false, finishState: .safe)
        XCTAssertThrowsError(try Serializer.serialize(m).get())
    }

    func testContentLengthMismatchRefused() {
        var f = Fields()
        f.append(name: "Content-Length", value: "999")
        var m = response()
        m = Message(kind: m.kind, method: nil, target: nil, status: m.status,
                    reason: m.reason, versionMajor: m.versionMajor, versionMinor: m.versionMinor,
                    headers: f, body: m.body, trailers: nil,
                    finished: false, finishState: .safe)
        XCTAssertThrowsError(try Serializer.serialize(m).get())
    }

    func testConflictingFramingRefused() {
        var f = Fields()
        f.append(name: "Content-Length", value: "2")
        f.append(name: "Transfer-Encoding", value: "chunked")
        var m = response()
        m = Message(kind: m.kind, method: nil, target: nil, status: m.status,
                    reason: m.reason, versionMajor: m.versionMajor, versionMinor: m.versionMinor,
                    headers: f, body: m.body, trailers: nil,
                    finished: false, finishState: .safe)
        XCTAssertThrowsError(try Serializer.serialize(m).get())
    }

    func testBadHeaderNameRefused() {
        var f = Fields()
        f.append(name: "Bad Name", value: "x")
        var m = response()
        m = Message(kind: m.kind, method: nil, target: nil, status: m.status,
                    reason: m.reason, versionMajor: m.versionMajor, versionMinor: m.versionMinor,
                    headers: f, body: m.body, trailers: nil,
                    finished: false, finishState: .safe)
        XCTAssertThrowsError(try Serializer.serialize(m).get())
    }

    func testEmptyBodyWithLength() {
        var m = response()
        m = Message(kind: m.kind, method: nil, target: nil, status: m.status,
                    reason: m.reason, versionMajor: m.versionMajor, versionMinor: m.versionMinor,
                    headers: m.headers, body: [], trailers: nil,
                    finished: false, finishState: .safe)
        let bytes = try! Serializer.serialize(m).get()
        let back = roundTrip(m)
        XCTAssertEqual(back.body, [])
        XCTAssertTrue(back.headers.first("content-length") == "0")
    }

    // The strict parser treats the body as chunked when "chunked" is the last
    // transfer-encoding; the serializer must accept and round-trip it.
    func testTransferEncodingChunkedLastAccepted() {
        var f = Fields()
        f.append(name: "Transfer-Encoding", value: "deflate, chunked")
        var m = request()
        m = Message(kind: m.kind, method: m.method, target: m.target, status: nil,
                    reason: nil, versionMajor: m.versionMajor, versionMinor: m.versionMinor,
                    headers: f, body: Array("World".utf8), trailers: nil,
                    finished: false, finishState: .safe)
        let bytes = try! Serializer.serialize(m).get()
        let back = roundTrip(m)
        XCTAssertEqual(back.body, m.body)
        XCTAssertEqual(back.headers.first("transfer-encoding"), "chunked")
    }

    // Multiple Transfer-Encoding headers are allowed by the strict parser; the
    // body is chunked when the last token of the last header is "chunked".
    func testMultipleTransferEncodingHeadersAccepted() {
        var f = Fields()
        f.append(name: "Transfer-Encoding", value: "deflate")
        f.append(name: "Transfer-Encoding", value: "chunked")
        var m = request()
        m = Message(kind: m.kind, method: m.method, target: m.target, status: nil,
                    reason: nil, versionMajor: m.versionMajor, versionMinor: m.versionMinor,
                    headers: f, body: Array("World".utf8), trailers: nil,
                    finished: false, finishState: .safe)
        let bytes = try! Serializer.serialize(m).get()
        let back = roundTrip(m)
        XCTAssertEqual(back.body, m.body)
    }

    // A Transfer-Encoding whose last token is not "chunked" is not
    // representable by this serializer.
    func testTransferEncodingIdentityRefused() {
        var f = Fields()
        f.append(name: "Transfer-Encoding", value: "identity")
        var m = request()
        m = Message(kind: m.kind, method: m.method, target: m.target, status: nil,
                    reason: nil, versionMajor: m.versionMajor, versionMinor: m.versionMinor,
                    headers: f, body: Array("World".utf8), trailers: nil,
                    finished: false, finishState: .safe)
        XCTAssertThrowsError(try Serializer.serialize(m).get())
    }

    // An empty Transfer-Encoding value is an error in the strict parser.
    func testEmptyTransferEncodingRefused() {
        var f = Fields()
        f.append(name: "Transfer-Encoding", value: "")
        var m = request()
        m = Message(kind: m.kind, method: m.method, target: m.target, status: nil,
                    reason: nil, versionMajor: m.versionMajor, versionMinor: m.versionMinor,
                    headers: f, body: Array("World".utf8), trailers: nil,
                    finished: false, finishState: .safe)
        XCTAssertThrowsError(try Serializer.serialize(m).get())
    }

    // 304 carries no body; the strict parser skips it and ignores
    // Content-Length, so the serializer accepts it and emits no body.
    func testStatus304WithContentLengthAccepted() {
        var f = Fields()
        f.append(name: "Content-Length", value: "10")
        var m = response()
        m = Message(kind: m.kind, method: nil, target: nil, status: 304,
                    reason: "Not Modified", versionMajor: m.versionMajor, versionMinor: m.versionMinor,
                    headers: f, body: [], trailers: nil,
                    finished: false, finishState: .safe)
        let bytes = try! Serializer.serialize(m).get()
        let back = roundTrip(m)
        XCTAssertEqual(back.status, 304)
        XCTAssertEqual(back.body, [])
    }

    // 204 carries no body either.
    func testStatus204WithContentLengthAccepted() {
        var f = Fields()
        f.append(name: "Content-Length", value: "10")
        var m = response()
        m = Message(kind: m.kind, method: nil, target: nil, status: 204,
                    reason: "No Content", versionMajor: m.versionMajor, versionMinor: m.versionMinor,
                    headers: f, body: [], trailers: nil,
                    finished: false, finishState: .safe)
        let bytes = try! Serializer.serialize(m).get()
        let back = roundTrip(m)
        XCTAssertEqual(back.status, 204)
        XCTAssertEqual(back.body, [])
    }

    // A 1xx informational response carries no body.
    func testStatus103WithContentLengthAccepted() {
        var f = Fields()
        f.append(name: "Content-Length", value: "10")
        var m = response()
        m = Message(kind: m.kind, method: nil, target: nil, status: 103,
                    reason: "Early Hints", versionMajor: m.versionMajor, versionMinor: m.versionMinor,
                    headers: f, body: [], trailers: nil,
                    finished: false, finishState: .safe)
        let bytes = try! Serializer.serialize(m).get()
        let back = roundTrip(m)
        XCTAssertEqual(back.status, 103)
        XCTAssertEqual(back.body, [])
    }

    // A non-bodiless status still enforces Content-Length.
    func testStatus200ContentLengthMismatchRefused() {
        var f = Fields()
        f.append(name: "Content-Length", value: "10")
        var m = response()
        m = Message(kind: m.kind, method: nil, target: nil, status: 200,
                    reason: "OK", versionMajor: m.versionMajor, versionMinor: m.versionMinor,
                    headers: f, body: Array("hi".utf8), trailers: nil,
                    finished: false, finishState: .safe)
        XCTAssertThrowsError(try Serializer.serialize(m).get())
    }
}
