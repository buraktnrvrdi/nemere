import XCTest

final class QuantityTests: XCTestCase {
    func testValidInput() {
        XCTAssertEqual(parseQuantity("2"), 2)
    }
}
