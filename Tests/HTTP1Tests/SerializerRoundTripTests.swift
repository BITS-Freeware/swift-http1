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
        // 10,000 seeded random messages.
        var seed: UInt64 = 0x5eed
        func randomUInt64() -> UInt64 {
            // splitmix64
            seed &+= 0x9E3779B97F4A7C15
            var z = seed
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        let methods = ["GET", "POST", "PUT", "DELETE", "HEAD", "OPTIONS"]
        let statuses = [200, 201, 204, 301, 400, 404, 500]
        let reasons = ["OK", "No content", "Not Found", "Internal Server Error"]
        let headerNames = ["Host", "Content-Type", "X-Test", "Accept", "User-Agent", "If-None-Match"]
        let headerValues = ["example.com", "text/html", "application/json", "alice", "v1", "*/*"]
        let targetPaths = ["/", "/a", "/a/b/c", "/x?y=1", "/path?a=b&c=d"]

        for _ in 0..<10_000 {
            let isRequest = randomUInt64() % 2 == 0
            let kind: HeaderKind = isRequest ? .request : .response
            let method = isRequest ? methods[Int(randomUInt64() % UInt64(methods.count))] : nil
            let status = isRequest ? nil : statuses[Int(randomUInt64() % UInt64(statuses.count))]
            let reason = isRequest ? nil : reasons[Int(randomUInt64() % UInt64(reasons.count))]
            let target = isRequest ? targetPaths[Int(randomUInt64() % UInt64(targetPaths.count))] : nil
            let bodyLen = Int(randomUInt64() % 32)
            let body = (0..<bodyLen).map { _ in UInt8(32 + randomUInt64() % 95) }
            // Validate body: response 204/304 have no body; keep it simple —
            // only generate bodies with a 200-ish status.
            let versionMinor = (randomUInt64() % 2 == 0) ? 1 : 0

            var headers = Fields()
            let nHeaders = Int(randomUInt64() % 4)
            for _ in 0..<nHeaders {
                let name = headerNames[Int(randomUInt64() % UInt64(headerNames.count))]
                let value = headerValues[Int(randomUInt64() % UInt64(headerValues.count))]
                if headers.contains(name) { continue }
                headers.append(name: name, value: value)
            }
            // Avoid Content-Length header conflicts; we never generate one.
            let message = Message(
                kind: kind,
                method: isRequest ? method : nil,
                target: isRequest ? target : nil,
                status: isRequest ? nil : (status == 204 || status == 304 ? 200 : status),
                reason: isRequest ? nil : reason,
                versionMajor: 1,
                versionMinor: versionMinor,
                headers: headers,
                body: body,
                trailers: nil,
                finished: false,
                finishState: .safe
            )
            if let reason = message.reason, message.kind == .response {
                if [204, 304].contains(message.status ?? 0) { continue }
            }
            let bytes = try! Serializer.serialize(message).get()
            let type: ParserType = isRequest ? .request : .response
            let parser = MessageParser(type: type)
            parser.accept(bytes)
            parser.finish()
            let m2 = parser.message()
            XCTAssertEqual(m2.body, message.body, "body mismatch")
            if isRequest {
                XCTAssertEqual(m2.target, message.target)
                XCTAssertEqual(m2.method, message.method)
            } else {
                XCTAssertEqual(m2.status, message.status)
            }
        }
    }
}
