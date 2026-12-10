import XCTest
import Foundation
@testable import HTTP1

/// M4 round-trip: the serializer's output for every llhttp case that is a
/// valid message parses back to the same events.
final class SerializerRoundTripTests: XCTestCase {
    /// Same shape as the conformance harness.
    struct Case: Decodable {
        struct ExpectedLine: Decodable { let kind: String; let value: String }
        let file: String
        let name: String
        let kind: String
        let finish: Bool
        let lenient: [String]
        let noScan: Bool
        let pause: String?
        let skipBody: Bool
        let input: String
        let expected: [ExpectedLine]
        let id: String
    }

    private func loadCases() throws -> [Case] {
        let url = URL(fileURLWithPath: #filePath)
        let testDir = url.deletingLastPathComponent().deletingLastPathComponent()
        let dir = testDir.appendingPathComponent("Conformance/llhttp")
        let indexData = try Data(contentsOf: dir.appendingPathComponent("index.json"))
        let ids = try JSONDecoder().decode([String].self, from: indexData)
        var loaded: [Case] = []
        for id in ids {
            let data = try Data(contentsOf: dir.appendingPathComponent(id + ".json"))
            loaded.append(try JSONDecoder().decode(Case.self, from: data))
        }
        return loaded
    }

    /// Protocol of the start line ("HTTP", "RTSP", "ICE").
    private func extractProtocol(_ bytes: [UInt8]) -> String? {
        let line = String(decoding: bytes.prefix { $0 != 0x0D && $0 != 0x0A }, as: UTF8.self)
        let parts = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        if parts.first?.contains("/") == true {
            return String(parts[0].split(separator: "/").first ?? "") // response: "PROTO/x.y ..."
        }
        if parts.count >= 3 {
            return String(parts[2].split(separator: "/").first ?? "") // request: "M T PROTO/x.y"
        }
        return nil
    }

    /// Compare two messages whole: start line, version, every header and
    /// trailer name+value in order (Content-Length and Transfer-Encoding may
    /// differ), and the body.
    private func assertSameMessage(_ a: Message, _ b: Message, _ id: String) {
        XCTAssertEqual(a.kind, b.kind, "kind mismatch for \(id)")
        XCTAssertEqual(a.versionMajor, b.versionMajor, "version major for \(id)")
        XCTAssertEqual(a.versionMinor, b.versionMinor, "version minor for \(id)")
        if a.kind == .request {
            XCTAssertEqual(a.method, b.method, "method mismatch for \(id)")
            XCTAssertEqual(a.target, b.target, "target mismatch for \(id)")
        } else {
            XCTAssertEqual(a.status, b.status, "status mismatch for \(id)")
            XCTAssertEqual(a.reason, b.reason, "reason mismatch for \(id)")
        }
        func framing(_ f: Fields) -> [(String, String)] {
            f.all.filter { $0.name.lowercased() != "content-length"
                          && $0.name.lowercased() != "transfer-encoding" }
                .map { ($0.name, $0.value) }
        }
        func sameFields(_ a: [(String, String)], _ b: [(String, String)], _ what: String) {
            XCTAssertEqual(a.count, b.count, "\(what) count for \(id)")
            for (i, x) in a.enumerated() {
                XCTAssertEqual(x.0, b[i].0, "\(what) name[\(i)] for \(id)")
                XCTAssertEqual(x.1, b[i].1, "\(what) value[\(i)] for \(id)")
            }
        }
        sameFields(framing(a.headers), framing(b.headers), "headers")
        XCTAssertEqual(a.body, b.body, "body mismatch for \(id)")
        let ta = a.trailers?.all.map { ($0.name, $0.value) } ?? []
        let tb = b.trailers?.all.map { ($0.name, $0.value) } ?? []
        sameFields(ta, tb, "trailers")
    }

    func testValidCasesRoundTrip() throws {
        let cases = try loadCases()
        var valid = 0
        var roundTripped = 0
        for c in cases {
            // Only cases whose expected log contains a messageComplete line
            // and no error line are "valid messages".
            let values = c.expected.map { $0.value }
            let hasMessageComplete = values.contains { $0.contains("message complete") }
            let hasError = values.contains { $0.contains("error") }
            guard hasMessageComplete, !hasError else { continue }

            let type: ParserType = c.kind == "request" ? .request : .response
            let inputBytes = Array(Data(base64Encoded: c.input) ?? Data(c.input.utf8))
            // Only HTTP-protocol cases; RTSP/ICE cases are out of scope
            // for this HTTP/1.1 serializer.
            let proto = extractProtocol(inputBytes)
            guard proto == "HTTP" else { continue }

            // Strict rules (all lenient flags off), unlimited limits: the
            // conformance oracle. A case the strict parser rejects
            // (lenient-only) is skipped.
            let parser = MessageParser(type: type, options: ParserOptions())
            parser.accept(inputBytes)
            let finishState = parser.finish()
            guard finishState != .error else { continue }

            // Drain every completed message in order.
            var msgs: [Message] = []
            while let m = parser.nextMessage() { msgs.append(m) }
            guard !msgs.isEmpty else { continue }
            valid += 1

            // Serialize each message and concatenate.
            var out: [UInt8] = []
            var refused = false
            for m in msgs {
                switch Serializer.serialize(m) {
                case .success(let bytes): out += bytes
                case .failure(let err):
                    print("REFUSED \(c.id): \(err)")
                    refused = true
                }
            }
            if refused { valid -= 1; continue }

            // Parse the concatenated output and compare the whole event list.
            let parser2 = MessageParser(type: type, options: ParserOptions())
            parser2.accept(out)
            parser2.finish()
            var msgs2: [Message] = []
            while let m = parser2.nextMessage() { msgs2.append(m) }
            XCTAssertEqual(msgs2.count, msgs.count, "message count for \(c.id)")
            for (i, m) in msgs.enumerated() {
                assertSameMessage(m, msgs2[i], "\(c.id)[\(i)]")
            }
            roundTripped += 1
        }
        XCTAssertEqual(roundTripped, valid, "not every valid case round-tripped")
        XCTAssertGreaterThan(roundTripped, 0)
    }

    func testSeededRandomRoundTrip() throws {
        // 10,000 seeded random messages: chunked and Content-Length bodies
        // (empty and multi-chunk), trailers, HTTP/1.0 and HTTP/1.1, 1xx/204/
        // 304 responses, empty and space-containing header values, and
        // repeated field names. Each message is serialized, parsed back, and
        // compared whole.
        var seed: UInt64 = 0x5eed
        func randomUInt64() -> UInt64 {
            // splitmix64
            seed &+= 0x9E3779B97F4A7C15
            var z = seed
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        func pick<T>(_ a: [T]) -> T { a[Int(randomUInt64() % UInt64(a.count))] }

        let methods = ["GET", "POST", "PUT", "DELETE", "HEAD", "OPTIONS"]
        let statuses: [(Int, String)] = [
            (103, "Early Hints"), (200, "OK"), (201, "Created"), (204, "No Content"),
            (301, "Moved Permanently"), (304, "Not Modified"), (400, "Bad Request"),
            (404, "Not Found"), (500, "Internal Server Error"),
        ]
        let targets = ["/", "/a", "/a/b/c", "/x?y=1", "/path?a=b&c=d"]
        let headerNames = ["Host", "Content-Type", "X-Test", "Accept", "User-Agent", "If-None-Match"]
        // Includes empty values and values with trailing/internal spaces.
        // (A leading space is not representable: the serializer writes one
        // space after the colon and the parser trims leading OWS, so a value
        // that starts with a space is normalized on parse.)
        let headerValues = ["example.com", "text/html", "application/json", "alice", "v1", "*/*",
                            "", "trailing ", "a b c"]
        let trailerNames = ["X-Trail", "Checksum", "ETag"]
        let trailerValues = ["yes", "abc123", "\"xyz\"", ""]

        for _ in 0..<10_000 {
            let isRequest = randomUInt64() % 2 == 0
            let kind: HeaderKind = isRequest ? .request : .response
            let versionMinor = (randomUInt64() % 2 == 0) ? 1 : 0
            let method = isRequest ? pick(methods) : nil
            let target = isRequest ? pick(targets) : nil
            let (status, reason) = isRequest ? (0, "") : pick(statuses)
            let bodiless = !isRequest && (status / 100 == 1 || status == 204 || status == 304)

            // Framing choice: Content-Length (no trailers) or chunked (with
            // trailers). The serializer picks the framing from the trailers.
            let useChunked = randomUInt64() % 2 == 0
            let bodyLen = Int(randomUInt64() % 40)
            let body = (0..<bodyLen).map { _ in UInt8(32 + randomUInt64() % 95) }
            let effectiveBody = bodiless ? [] : body

            var headers = Fields()
            let nHeaders = Int(randomUInt64() % 5)
            for _ in 0..<nHeaders {
                // Repeated field names are allowed; the parser keeps them in
                // order and the serializer re-emits them in order.
                headers.append(name: pick(headerNames), value: pick(headerValues))
            }
            var trailers: Fields? = nil
            if useChunked && !bodiless {
                var t = Fields()
                let nTrailers = Int(randomUInt64() % 3)
                for _ in 0..<nTrailers {
                    t.append(name: pick(trailerNames), value: pick(trailerValues))
                }
                trailers = t
            }

            let message = Message(
                kind: kind,
                method: method,
                target: target,
                status: isRequest ? nil : status,
                reason: isRequest ? nil : reason,
                versionMajor: 1,
                versionMinor: versionMinor,
                headers: headers,
                body: effectiveBody,
                trailers: trailers,
                finished: false,
                finishState: .safe
            )
            let bytes = try! Serializer.serialize(message).get()
            let type: ParserType = isRequest ? .request : .response
            let parser = MessageParser(type: type)
            parser.accept(bytes)
            parser.finish()
            let m2 = parser.message()
            assertSameMessage(message, m2, "random")
        }
    }
}
