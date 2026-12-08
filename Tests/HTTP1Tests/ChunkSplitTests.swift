import XCTest
import Foundation
@testable import HTTP1

/// The chunk-split property (ROADMAP M2): the events are the same however the
/// input is split into chunks. Checked on every llhttp case that llhttp itself
/// scans (`noScan` false), at every single split point and one byte at a time.
///
/// A span that crosses a chunk boundary is reported in pieces, as llhttp does,
/// so adjacent pieces of the same span are joined before comparing.
final class ChunkSplitTests: XCTestCase {
    func testEverySplitPointGivesTheSameEvents() throws {
        var failures: [String] = []
        var checked = 0
        // llhttp marks these noScan; they still pass the split property,
        // so they run too. The other noScan cases end in an error and are
        // left out.
        let noScanIncluded = ["130-extended-characters", "131-255-ascii-in-header-value", "250-non-ascii-in-status-line"]
        for c in try Self.cases() where !c.noScan || noScanIncluded.contains(c.id) {
            guard let input = Data(base64Encoded: c.input).map(Array.init) else {
                failures.append("\(c.id): input is not valid base64")
                continue
            }
            checked += 1
            let whole = Self.lines(c, chunks: [input[...]])
            var splits: [[ArraySlice<UInt8>]] = []
            if input.count > 1 {
                for k in 1..<input.count { splits.append([input[..<k], input[k...]]) }
            }
            splits.append(input.indices.map { input[$0...$0] })
            for chunks in splits {
                let got = Self.lines(c, chunks: chunks)
                if got != whole {
                    let i = (0..<min(got.count, whole.count)).first(where: { got[$0] != whole[$0] })
                        ?? min(got.count, whole.count)
                    let g = i < got.count ? got[i] : "<none>"
                    let w = i < whole.count ? whole[i] : "<none>"
                    failures.append("\(c.id) (\(chunks.count) chunks, first \(chunks[0].count) bytes): line \(i) is \(g), whole input gives \(w)")
                    break
                }
            }
        }
        XCTAssertGreaterThan(checked, 200)
        XCTAssertTrue(failures.isEmpty, "\(failures.count) case(s) break the chunk-split property:\n" + failures.joined(separator: "\n"))
    }

    private static func cases() throws -> [ConformanceCase] {
        let dir = try ConformanceTests.conformanceDir()
        let index = try JSONDecoder().decode([String].self, from: Data(contentsOf: dir.appendingPathComponent("index.json")))
        return try index.map {
            try JSONDecoder().decode(ConformanceCase.self, from: Data(contentsOf: dir.appendingPathComponent($0 + ".json")))
        }
    }

    private static func lines(_ c: ConformanceCase, chunks: [ArraySlice<UInt8>]) -> [String] {
        let parser = Parser(type: c.kind == "response" ? .response : .request, options: ConformanceTests.options(for: c))
        if c.skipBody { parser.skipBody = true }
        if let pause = c.pause { parser.pauseCallback = ConformanceTests.callbackName(for: pause) }
        var events: [Event] = []
        for chunk in chunks { events += parser.accept(Array(chunk)) }
        if c.finish { events.append(.finish(code: parser.finish().code)) }
        return joinSpanPieces(events).map { LogFormatter.line(for: $0) }.filter { !$0.isEmpty }
    }

    /// Join adjacent value pieces of the same span. An empty piece (a span
    /// that ends on the first byte of a chunk) joins as nothing.
    private static func joinSpanPieces(_ events: [Event]) -> [Event] {
        var out: [Event] = []
        for e in events {
            if case .span(let o2, let l2, let s2, .value, let b2) = e, let last = out.last,
               case .span(let o1, let l1, let s1, .value, let b1) = last, s1 == s2, o1 + l1 == o2 {
                out[out.count - 1] = .span(off: o1, len: l1 + l2, s1, .value, b1 + b2)
                continue
            }
            out.append(e)
        }
        return out
    }
}
