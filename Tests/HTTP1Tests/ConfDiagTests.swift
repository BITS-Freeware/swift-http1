import XCTest
import Foundation
@testable import HTTP1

/// Diagnostic: prints a pass count and the first differing log lines for
/// every llhttp case that fails. It never fails itself; run it with
/// `swift test --filter ConfDiagTests` to see what the harness is missing.
final class ConfDiagTests: XCTestCase {
    func testPrintDiffs() throws {
        let dir = try ConformanceTests.conformanceDir()
        let index = try JSONDecoder().decode([String].self, from: Data(contentsOf: dir.appendingPathComponent("index.json")))
        var total = 0, pass = 0
        var failures: [(String, String)] = []
        for id in index {
            let data = try Data(contentsOf: dir.appendingPathComponent(id + ".json"))
            let c = try JSONDecoder().decode(ConformanceCase.self, from: data)
            total += 1
            guard let inputBytes = Data(base64Encoded: c.input) else { failures.append((c.id, "bad base64")); continue }
            let parser = Parser(type: c.kind == "response" ? .response : .request, options: ConformanceTests.options(for: c))
            if c.skipBody { parser.skipBody = true }
            if let p = c.pause { parser.pauseCallback = ConformanceTests.callbackName(for: p) }
            var events: [Event] = []
            events.append(contentsOf: parser.accept(Array(inputBytes)))
            if c.finish { events.append(.finish(code: parser.finish().code)) }
            let produced = events.map { LogFormatter.line(for: $0) }.filter { !$0.isEmpty }
            let expected = c.expected.map { $0.value }.filter { !$0.isEmpty }
            if produced == expected { pass += 1; continue }
            var lines: [String] = []
            let n = max(produced.count, expected.count)
            for i in 0..<n {
                let p = i < produced.count ? produced[i] : "<missing>"
                let e = i < expected.count ? expected[i] : "<missing>"
                if p != e { lines.append("  \(i): P=\(p) | E=\(e)"); if lines.count >= 8 { break } }
            }
            if lines.isEmpty { lines.append("  counts P=\(produced.count) E=\(expected.count)") }
            failures.append((c.id, lines.joined(separator: "\n")))
        }
        print("DIAG total=\(total) pass=\(pass) fail=\(failures.count)")
        for (id, d) in failures {
            print("=== \(id) ===")
            print(d)
        }
    }
}
