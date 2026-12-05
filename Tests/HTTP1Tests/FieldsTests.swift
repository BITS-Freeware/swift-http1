import XCTest
@testable import HTTP1

/// M1 unit tests for the `Fields` collection, keyed to RFC 9110 §5.2
/// (combined field values) and §5.3 (field order).
final class FieldsTests: XCTestCase {

    // MARK: - RFC 9110 §5.3 field order

    func test_9110_5_3_order_preserved() {
        var f = Fields()
        f.append(name: "A", value: "1")
        f.append(name: "B", value: "2")
        f.append(name: "C", value: "3")
        f.append(name: "A", value: "4")
        XCTAssertEqual(f.all.map { $0.name }, ["A", "B", "C", "A"])
        XCTAssertEqual(f.all.map { $0.value }, ["1", "2", "3", "4"])
        XCTAssertEqual(f.count, 4)
    }

    func test_9110_5_3_duplicates_preserved() {
        var f = Fields()
        f.append(name: "Set-Cookie", value: "a=1")
        f.append(name: "Set-Cookie", value: "b=2")
        XCTAssertEqual(f.all("Set-Cookie"), ["a=1", "b=2"])
        XCTAssertEqual(f.count, 2)
    }

    // MARK: - RFC 9110 §5.2 combined field values

    func test_9110_5_2_combined_comma_join() {
        var f = Fields()
        f.append(name: "Accept", value: "text/html")
        f.append(name: "Accept", value: "application/json")
        XCTAssertEqual(f.combined("Accept"), "text/html,application/json")
    }

    func test_9110_5_2_combined_single_value() {
        var f = Fields()
        f.append(name: "Host", value: "example.com")
        XCTAssertEqual(f.combined("Host"), "example.com")
    }

    func test_9110_5_2_combined_absent_is_nil() {
        let f = Fields()
        XCTAssertNil(f.combined("X-Missing"))
    }

    // MARK: - Case-insensitive field-name lookup

    func test_9110_5_1_name_case_insensitive() {
        var f = Fields()
        f.append(name: "Content-Type", value: "text/plain")
        XCTAssertEqual(f.first("content-type"), "text/plain")
        XCTAssertEqual(f.first("CONTENT-TYPE"), "text/plain")
        XCTAssertEqual(f.first("Content-Type"), "text/plain")
        XCTAssertTrue(f.contains("CONTENT-TYPE"))
        XCTAssertTrue(f.contains("content-type"))
    }

    func test_9110_5_1_first_returns_first_in_order() {
        var f = Fields()
        f.append(name: "X", value: "first")
        f.append(name: "x", value: "second")
        XCTAssertEqual(f.first("X"), "first")
    }

    func test_9110_5_1_all_returns_all_in_order() {
        var f = Fields()
        f.append(name: "X", value: "1")
        f.append(name: "x", value: "2")
        f.append(name: "X", value: "3")
        XCTAssertEqual(f.all("x"), ["1", "2", "3"])
    }

    // MARK: - Empty collection

    func test_empty() {
        let f = Fields()
        XCTAssertEqual(f.count, 0)
        XCTAssertTrue(f.all.isEmpty)
        XCTAssertNil(f.first("A"))
        XCTAssertTrue(f.all("A").isEmpty)
        XCTAssertNil(f.combined("A"))
        XCTAssertFalse(f.contains("A"))
    }
}
