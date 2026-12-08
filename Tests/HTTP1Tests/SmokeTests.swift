import XCTest
@testable import HTTP1

final class SmokeTests: XCTestCase {
    func testSmoke() {
        XCTAssertEqual(HTTP1.version, "0.1.0")
    }
}
