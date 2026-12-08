import XCTest
@testable import HTTP1

final class FuzzTests: XCTestCase {
    private func splitmix64(_ state: inout UInt64) -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    // Size of the fuzz corpus depends on whether we're running the full or
    // the quick suite. Call scripts/check.sh: 5,000. Default: 100,000.
    private var inputCount: Int {
        if ProcessInfo.processInfo.environment["HTTP1_FUZZ_INPUTS"].map(Int.init) != nil {
            return Int(ProcessInfo.processInfo.environment["HTTP1_FUZZ_INPUTS"]!)!
        }
        return 100_000
    }

    func testFuzzNeverCrashes() throws {
        var state: UInt64 = 0x1234_5678_9abc_def1
        let options = ParserOptions.strict
        for i in 0..<inputCount {
            let len = Int(splitmix64(&state) % 96)
            let bytes = (0..<len).map { _ in UInt8(splitmix64(&state) % 256) }
            let p = MessageParser(options: options)
            // Never crash, never hang — the call either returns or traps.
            let _ = p.accept(bytes)
            let _ = p.finish()
            _ = p.limitReason // read it; we don't require a reason
            if i == 0 { XCTAssertTrue(true) }
        }
    }
}
