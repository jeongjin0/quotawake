import XCTest
@testable import QuotaWakeCore

final class SemVerTests: XCTestCase {
    func testStrictVersionsAndNumericOrdering() throws {
        XCTAssertLessThan(try SemVer("1.9.9"), try SemVer("1.10.0"))
        XCTAssertEqual(try SemVer.tag("v1.2.3"), try SemVer("1.2.3"))
        for invalid in ["1.2", "1.2.3-beta", "01.2.3", "-1.2.3", "<script>"] {
            XCTAssertThrowsError(try SemVer(invalid))
        }
    }
}
